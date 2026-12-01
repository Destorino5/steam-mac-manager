import Darwin
import Foundation

func checkHoloCureSaves(in root: URL) throws {
    let library = root.appendingPathComponent("HoloCure external/steamapps/compatdata")
    let state = DefaultState(root: library.appendingPathComponent(HoloCureSaves.appID))
    let sharing = HoloCureSaves(game: state)
    let users = state.root.appendingPathComponent("pfx/drive_c/users")
    let source = users.appendingPathComponent("crossover/AppData/Local/HoloCure")
    let hadron = state.root.appendingPathComponent("smm-hadron/pfx")
    let managed = hadron.appendingPathComponent("drive_c/users/steamuser/AppData/Local/HoloCure")
    let progress = "save_n.dat"
    func write(_ text: String, _ file: URL) throws {
        let directory = file.deletingLastPathComponent()
        if !files.fileExists(atPath: directory.path) { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data(text.utf8).write(to: file, options: .atomic)
    }
    func read(_ folder: URL) throws -> String {
        do { return try String(contentsOf: folder.appendingPathComponent(progress), encoding: .utf8) }
        catch {
            let link = (try? files.destinationOfSymbolicLink(atPath: folder.path)) ?? "real or absent"
            throw ManagerError("Could not read fixture progress at \(folder.path), link = \(link), error = \(error)")
        }
    }
    try write("A-CrossOver", source.appendingPathComponent(progress))
    try files.createSymbolicLink(atPath: users.appendingPathComponent("steamuser").path, withDestinationPath: "crossover")
    try write("config", source.appendingPathComponent("config/settings.ini"))
    try write("unrelated", source.deletingLastPathComponent().appendingPathComponent("OtherGame/data"))
    try check(rejects { _ = try sharing.enable() }, "require the managed Hadron prefix before sharing")
    try write("", hadron.appendingPathComponent(".hadron-prefix-ready"))
    try files.createDirectory(at: managed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try check(sharing.report().contains(where: { $0.contains("no independent save") }), "report reproduces missing Hadron save")

    let fd = open(state.root.appendingPathComponent("smm-hadron/.hadron-prefix-lock").path, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { throw ManagerError("Could not create Hadron lock fixture") }
    defer { close(fd) }
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0, "hold upstream Hadron lock")
    try check(rejects { _ = try sharing.enable() }, "a Hadron launch blocks sharing")
    flock(fd, LOCK_UN)
    guard let first = try sharing.enable() else { throw ManagerError("Missing first HoloCure backup") }
    try check(try read(first.appendingPathComponent("Default")) == "A-CrossOver", "first Default backup contains A")
    try check(try DefaultState.type(first.appendingPathComponent("Hadron")) == nil, "no fake backup for a missing Hadron folder")
    let history = LocalGameSaves(game: state, support: root)
    let early = try history.previousSaves()
    try check(early.count == 1 && early[0].family == .crossover && (try read(early[0].folder)) == "A-CrossOver" && (try DefaultState.type(history.store)) == nil, "old HoloCure saves appear before modern sharing creates its directory")
    try check(try read(managed) == "A-CrossOver", "first Hadron open sees A even with no save staged for it")
    try check(try sharing.enable() == nil, "enabling an existing share is idempotent")
    try check(try !files.destinationOfSymbolicLink(atPath: managed.path).hasPrefix("/"), "link remains relative to this Steam library")
    try check(!files.fileExists(atPath: managed.deletingLastPathComponent().appendingPathComponent("OtherGame/data").path), "no other game or AppData directory shared")
    try write("B-Hadron", managed.appendingPathComponent(progress))
    try write("new-unlock", managed.appendingPathComponent("save-backup.dat"))
    try files.removeItem(at: managed.appendingPathComponent("config/settings.ini"))
    try check(try read(source) == "B-Hadron", "Hadron atomic save replacement reaches CrossOver")
    try check(files.fileExists(atPath: source.appendingPathComponent("save-backup.dat").path) && !files.fileExists(atPath: source.appendingPathComponent("config/settings.ini").path), "new files and deletions visible on both sides")

    let prefix = GamePrefix(appID: state.id, family: .hadron, url: hadron, state: state)
    let copies = root.appendingPathComponent("HoloCure backups")
    try files.createDirectory(at: copies, withIntermediateDirectories: true)
    let backup = try prefix.backup(to: copies).appendingPathComponent("drive_c/users/steamuser/AppData/Local/HoloCure")
    try check(try DefaultState.type(backup) == .typeDirectory, "managed prefix backup contains a standalone physical save directory")
    try write("C-CrossOver", source.appendingPathComponent(progress))
    try check(try read(managed) == "C-CrossOver" && read(backup) == "B-Hadron", "reverse handoff and standalone backup")
    try check(try sharing.disable(), "stop sharing materialises the latest progress")
    try check(try !sharing.disable(), "repeat stop is harmless")
    try write("D-Hadron", managed.appendingPathComponent(progress))
    try check(try read(source) == "C-CrossOver" && read(managed) == "D-Hadron", "detached saves are independent")

    guard let second = try sharing.enable() else { throw ManagerError("Missing second HoloCure backup") }
    try check(try read(second.appendingPathComponent("Hadron")) == "D-Hadron", "previous divergent Hadron progress retained")
    try check(try read(second.appendingPathComponent("Default")) == "C-CrossOver", "previous CrossOver progress retained")
    let archive = try state.startFresh()
    try check(try DefaultState.type(managed) == .typeDirectory && read(managed) == "C-CrossOver", "archiving Default preserves playable independent Hadron save")
    try state.resumeOrRestore(archive)
    try check(try read(source) == "C-CrossOver" && read(first.appendingPathComponent("Default")) == "A-CrossOver", "restore preserves live and original copies")

    let alternate = users.appendingPathComponent("other/AppData/LocalLow/HoloCure")
    try write("second-source", alternate.appendingPathComponent(progress))
    try check(rejects { _ = try sharing.enable() }, "an ambiguous second Default save blocks sharing")
    try files.removeItem(at: alternate)
    try files.removeItem(at: managed)
    try files.createSymbolicLink(at: managed, withDestinationURL: copies)
    try check(rejects { _ = try sharing.enable() } && rejects { _ = try sharing.disable() }, "foreign Hadron save links are preserved")
    try check(try files.destinationOfSymbolicLink(atPath: managed.path) == copies.path, "foreign link remains unchanged")
    try files.removeItem(at: managed)
    try files.createSymbolicLink(at: source.appendingPathComponent("foreign"), withDestinationURL: copies)
    try check(rejects { _ = try sharing.enable() }, "foreign file inside save cannot enter a backup or share")
    try files.removeItem(at: source.appendingPathComponent("foreign"))
    try files.removeItem(at: source)
    try check(rejects { _ = try sharing.enable() }, "a missing source is never treated as an empty game")
    try write("LocalLow", alternate.appendingPathComponent(progress))
    _ = try sharing.enable()
    let low = hadron.appendingPathComponent("drive_c/users/steamuser/AppData/LocalLow/HoloCure")
    try check(try read(low) == "LocalLow", "matches the source scope and handles missing LocalLow")
    _ = try sharing.disable()
    try files.removeItem(at: low.deletingLastPathComponent())
    try files.createSymbolicLink(at: low.deletingLastPathComponent(), withDestinationURL: copies)
    try check(rejects { _ = try sharing.enable() }, "linked managed AppData parent is rejected")
    let other = HoloCureSaves(game: DefaultState(root: library.appendingPathComponent("3590560")))
    try check(rejects { _ = try other.enable() }, "sharing accepts only the HoloCure App ID")
    print("HoloCure bidirectional progress, backups, conflicts, locks and recovery passed")
}

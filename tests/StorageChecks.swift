import Darwin
import Foundation

private func storageExpect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw ManagerError("FAIL storage: " + message) }
}

func checkStorage(in original: URL) throws {
    try files.createDirectory(at: original, withIntermediateDirectories: true)
    let root = original.resolvingSymlinksInPath().standardizedFileURL
    func put(_ text: String, _ url: URL, executable: Bool = false) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        if executable { try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }
    func refused(_ label: String, _ action: () throws -> Void) throws {
        var rejected = false
        do { try action() } catch { rejected = true }
        try storageExpect(rejected, label)
    }
    let support = root.appendingPathComponent("Support"), steam = support.appendingPathComponent("Steam")
    let owned = support.appendingPathComponent("Steam Mac Manager")
    let mapping = steam.appendingPathComponent("config/config.vdf")
    let config = Integration(support: support, resources: root.appendingPathComponent("resources"),
                             steamApp: root.appendingPathComponent("Steam.app"), notProtonApp: root.appendingPathComponent("NotProton.app"),
                             hadronApp: root.appendingPathComponent("Hadron.app"))
    let catalog = StorageCatalog(config: config)
    let emptyMapping = #""root" { "CompatToolMapping" {} }"#
    try put(emptyMapping, mapping)
    try files.createDirectory(at: owned, withIntermediateDirectories: true)
    let trash = root.appendingPathComponent("Test Trash")
    try files.createDirectory(at: trash, withIntermediateDirectories: true)
    var moved = [URL]()
    func remove(_ item: StorageItem) throws {
        try catalog.moveToTrash(item, requireSteamQuit: {}) { source in
            // Fixture destination only: never use the user's Trash from tests.
            try files.moveItem(at: source, to: trash.appendingPathComponent(UUID().uuidString))
            moved.append(source)
        }
    }
    func item(_ url: URL) throws -> StorageItem {
        let snapshot = catalog.inventory(), expected = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard let item = snapshot.items.first(where: { $0.url.standardizedFileURL.path == expected }) else {
            throw ManagerError("Missing fixture item: " + expected + " · " + snapshot.notices.joined(separator: "; ") +
                               " · Available: " + snapshot.items.map { $0.url.path }.joined(separator: "; "))
        }
        return item
    }

    // A Wine Z: link must never count the host filesystem. Hard links within one item count once.
    let measurement = root.appendingPathComponent("Measure"), payload = measurement.appendingPathComponent("payload")
    try put("1234567", payload)
    try files.linkItem(at: payload, to: measurement.appendingPathComponent("hardlink"))
    try files.createSymbolicLink(at: measurement.appendingPathComponent("z:"), withDestinationURL: URL(fileURLWithPath: "/"))
    var size = StorageItem(url: measurement, anchor: root, category: .games, title: "Fixture", detail: "", protection: "Live")
    StorageCatalog.measure(&size)
    try storageExpect(size.bytes == 7 && size.measurementIssue == nil, "skip link targets and count hardlinked file once")
    StorageCatalog.measure(&size)
    try storageExpect(size.bytes == 7, "refresh does not accumulate bytes")

    let installer = owned.appendingPathComponent("Downloads/Hadron/0.4.0/" + Engine.hadron.package(version: "0.4.0"))
    try put("installer", installer)
    let cached = try item(installer)
    try storageExpect(cached.canTrash && cached.bytes == 9, "recognised cached installer is removable")
    try refused("Steam-running guard") {
        try catalog.moveToTrash(cached, requireSteamQuit: { throw ManagerError("Steam open") }) { _ in throw ManagerError("must not run") }
    }
    try storageExpect(files.fileExists(atPath: installer.path), "Steam-running guard preserves installer")
    let handle = try FileHandle(forReadingFrom: installer)
    try refused("an installer open by another process cannot be cleaned") { try remove(cached) }
    try handle.close()
    try put("replacement installer", installer)
    try refused("replaced installer invalidates snapshot") { try remove(cached) }
    let replacement = try item(installer)
    let parent = installer.deletingLastPathComponent(), parked = parent.appendingPathExtension("parked")
    try files.moveItem(at: parent, to: parked)
    try files.createSymbolicLink(at: parent, withDestinationURL: parked)
    try refused("replaced parent symlink cannot be cleaned") { try remove(replacement) }
    try storageExpect(files.fileExists(atPath: parked.appendingPathComponent(installer.lastPathComponent).path), "linked target preserved")
    try files.removeItem(at: parent); try files.moveItem(at: parked, to: parent)
    let cleanupLock = try DefaultState.lock(owned.appendingPathComponent("storage-cleanup.lock"), owner: "fixture")
    try refused("concurrent cleanup is rejected") { try remove(try item(installer)) }
    close(cleanupLock)
    try remove(try item(installer))
    try storageExpect(!files.fileExists(atPath: installer.path) && moved.count == 1, "installer moves only to injected fixture trash")

    let hadron = HadronVersions(config: config), oldID = "0.4.0-11111111", newID = "0.4.1-22222222"
    for id in [oldID, newID] {
        let record = ["buildID": id, "entryDigest": "fixture", "sealDigest": "fixture"]
        let receipt = hadron.builds.appendingPathComponent(id + "/receipt.json")
        try files.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: record).write(to: receipt)
    }
    let old = hadron.builds.appendingPathComponent(oldID), newest = hadron.builds.appendingPathComponent(newID)
    try storageExpect(try item(old).canTrash && !item(newest).canTrash, "Hadron Latest kept, old unselected build removable")
    let oldSnapshot = try item(old), pin = "smm-proton-hadron-" + oldID
    let selectedMapping = "\"root\" { \"CompatToolMapping\" { \"0\" { \"name\" \"\(pin)\" } } }"
    try put(selectedMapping, mapping)
    try storageExpect(try SteamMigration.mappedTools(Data(selectedMapping.utf8)) == [pin], "default Steam mapping recognised")
    try refused("mapping changed after scan protects runtime") { try remove(oldSnapshot) }
    try put(emptyMapping, mapping)
    let account = steam.appendingPathComponent("userdata/123/config/localconfig.vdf")
    try put(selectedMapping.replacingOccurrences(of: "\"0\"", with: "\"2420510\""), account)
    try storageExpect(try !item(old).canTrash, "per-account selected pin protected")
    try files.removeItem(at: account)
    try put("\"root\" {", mapping)
    try storageExpect(try !item(old).canTrash, "malformed mapping prevents runtime cleanup")
    try put(emptyMapping, mapping)
    try put(old.path + "\n" + newID + "\n", hadron.pointer)
    try storageExpect(try !item(old).canTrash && !item(newest).canTrash, "legacy selection and rollback kept")
    try files.removeItem(at: hadron.pointer)
    let launchLock = try DefaultState.lock(hadron.root.appendingPathComponent("launch.lock"), owner: "fixture")
    try refused("Hadron launch lock protects runtime") { try remove(try item(old)) }
    close(launchLock)
    try remove(try item(old))
    try storageExpect(files.fileExists(atPath: newest.path), "Hadron Latest survives old-runtime removal")

    let bpStore = BridgeplayBuild.store(in: support)
    for build in BridgeplayBuild.allCases {
        let dir = build.folder(in: bpStore)
        try put(build.receipt, dir.appendingPathComponent("smm-build"))
        try put("", dir.appendingPathComponent("use.lock"))
        try put("fixture", dir.appendingPathComponent("tool/run"), executable: true)
        try put("fixture", build.runner(in: dir).appendingPathComponent("lib/wine/x86_64-unix/wine"), executable: true)
        try put("fixture", dir.appendingPathComponent("bridge/steam.exe"))
    }
    let bpOld = BridgeplayBuild.previous.folder(in: bpStore)
    let useLock = try DefaultState.lock(bpOld.appendingPathComponent("use.lock"), owner: "fixture")
    try refused("Bridgeplay use lock protects runtime") { try remove(try item(bpOld)) }
    close(useLock)
    let disabled = BridgeplayBuild.previous.folder(in: bpStore, archived: true)
    try files.createDirectory(at: disabled.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.moveItem(at: bpOld, to: disabled)
    try storageExpect(try item(disabled).canTrash && !item(BridgeplayBuild.current.folder(in: bpStore)).canTrash, "disabled WineCX removable, enabled Latest protected")
    try remove(try item(disabled))

    let protium = ProtiumVersions(support: support), hash = "sha256:" + String(repeating: "a", count: 64)
    for version in ["0.6.2", "0.7.0"] {
        let record = ProtiumVersions.Receipt(version: version, imageDigest: hash, sealDigest: hash,
                                            clientDigests: Dictionary(uniqueKeysWithValues: ProtiumVersions.clientFiles.map { ($0, hash) }))
        let receipt = protium.builds.appendingPathComponent(version + "/receipt.json")
        try files.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: receipt)
    }
    try storageExpect(try item(protium.builds.appendingPathComponent("0.6.2")).canTrash && !item(protium.builds.appendingPathComponent("0.7.0")).canTrash, "highest receipted Protium protected even if damaged")

    let game = steam.appendingPathComponent("steamapps/compatdata/2420510"), state = DefaultState(root: game)
    try put("live save", game.appendingPathComponent("pfx/drive_c/save.dat"))
    try put("shared save", game.appendingPathComponent("smm-local-saves/Objects/current"))
    try put("history", game.appendingPathComponent("smm-local-saves/Backups/old"))
    try put("template", steam.appendingPathComponent("steamapps/compatdata/notproton-template/pfx/a"))
    let npShared = support.appendingPathComponent("notproton")
    try put("shared runtime", npShared.appendingPathComponent("runners/a"))
    try put(#""AppState" { "appid" "2420510" "name" "HoloCure" }"#, steam.appendingPathComponent("steamapps/appmanifest_2420510.acf"))
    let external = root.appendingPathComponent("External Steam Library")
    try put("external save", external.appendingPathComponent("steamapps/compatdata/2420510/pfx/save.dat"))
    try put("\"libraryfolders\" { \"1\" { \"path\" \"\(external.path)\" } }", steam.appendingPathComponent("steamapps/libraryfolders.vdf"))
    let snapshot = catalog.inventory()
    try storageExpect(snapshot.items.contains { $0.title == "HoloCure · CrossOver" && !$0.canTrash }, "named active prefix protected")
    try storageExpect(try !item(game).canTrash && item(game).bytes == 18, "shared checkpoint and previous saves kept, active prefix excluded from total")
    try storageExpect(snapshot.items.filter { $0.url.lastPathComponent == "pfx" && $0.category == .games }.count == 2, "same app in external library tracked separately")
    try storageExpect(try !item(npShared).canTrash, "shared NotProton runtime is read-only")
    try refused("live prefix cannot be trashed") { try remove(try item(game.appendingPathComponent("pfx"))) }
    let managed = game.appendingPathComponent("smm-hadron-archives/" + UUID().uuidString)
    try put("archived save", managed.appendingPathComponent("pfx/save.dat"))
    let archive = state.archiveRoot.appendingPathComponent("Default-fixture")
    try put("old save", archive.appendingPathComponent("pfx/save.dat"))
    try DefaultState.Archive(phase: .archiving, appID: state.id, names: ["pfx"]).save(in: archive)
    try storageExpect(try !item(archive).canTrash, "incomplete archive recovery protected")
    try DefaultState.Archive(phase: .archived, appID: state.id, names: ["pfx"]).save(in: archive)
    let completed = try item(archive)
    try DefaultState.Archive(phase: .restoring, appID: state.id, names: ["pfx"]).save(in: archive)
    try refused("archive phase changed after scan") { try remove(completed) }
    try DefaultState.Archive(phase: .archived, appID: state.id, names: ["pfx"]).save(in: archive)
    let sharing = LocalGameSaves(game: state, support: support)
    try sharing.locked { try refused("save operation blocks archive cleanup") { try remove(try item(managed)) } }
    try remove(try item(managed))
    try remove(try item(archive))
    try storageExpect(try String(contentsOf: game.appendingPathComponent("pfx/drive_c/save.dat"), encoding: .utf8) == "live save", "archive cleanup leaves live save unchanged")
    try storageExpect(try String(contentsOf: game.appendingPathComponent("smm-local-saves/Backups/old"), encoding: .utf8) == "history", "archive cleanup leaves save history unchanged")
    let liveProtium = game.appendingPathComponent("smm-protium")
    try put("prefix", liveProtium.appendingPathComponent("pfx/a"))
    let protiumLock = try ProtiumVersions.lockPrefix(liveProtium)
    try refused("Protium active prefix lock prevents runtime cleanup") { try remove(try item(protium.builds.appendingPathComponent("0.6.2"))) }
    close(protiumLock)
    try remove(try item(protium.builds.appendingPathComponent("0.6.2")))

    let archiveOnly = DefaultState(root: steam.appendingPathComponent("steamapps/compatdata/999"))
    let lastCopy = archiveOnly.archiveRoot.appendingPathComponent("Default-only")
    try put("save", lastCopy.appendingPathComponent("pfx/save.dat"))
    try DefaultState.Archive(phase: .archived, appID: "999", names: ["pfx"]).save(in: lastCopy)
    try remove(try item(lastCopy))
    try storageExpect(!files.fileExists(atPath: lastCopy.path), "completed archive-only game can be cleaned")
    print("PASS: storage sizes, library isolation, selection/latest protection, archive recovery, process locks and revalidated cleanup")
}

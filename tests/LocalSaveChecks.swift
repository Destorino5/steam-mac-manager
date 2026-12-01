import Foundation

func checkLocalSaveSharing(in root: URL) throws {
    let support = root.appendingPathComponent("Support")
    let catalog = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("Resources/adapter")
    try SaveLocations.install(from: catalog, in: support)
    func make(_ label: String, _ id: String = HoloCureSaves.appID) -> LocalGameSaves {
        let base = root.appendingPathComponent(label + " library/steamapps/compatdata/" + id)
        return LocalGameSaves(game: DefaultState(root: base), support: support)
    }
    func user(_ s: LocalGameSaves, _ f: SaveFamily) -> URL {
        f.prefix(s.game.root).appendingPathComponent("drive_c/users/" + (f == .crossover ? "crossover" : "steamuser"))
    }
    func progress(_ s: LocalGameSaves, _ f: SaveFamily) -> URL { user(s, f).appendingPathComponent("AppData/Local/HoloCure/save_n.dat") }
    func write(_ t: String, _ file: URL) throws {
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(t.utf8).write(to: file, options: .atomic)
    }
    func read(_ u: URL) throws -> String { try String(contentsOf: u, encoding: .utf8) }
    func launch(_ s: LocalGameSaves, _ family: SaveFamily, _ body: () throws -> Void) throws {
        let status = try s.launch(family, bootstrap: {
            try files.createDirectory(at: user(s, family), withIntermediateDirectories: true)
            try write("registry", family.prefix(s.game.root).appendingPathComponent(family == .hadron ? ".hadron-prefix-ready" : "system.reg"))
            return 0
        }, play: { try body(); return 0 })
        try check(status == 0, "game returned successfully")
    }

    for (index, first) in SaveFamily.allCases.enumerated() {
        let s = make("first-" + first.rawValue)
        let second = SaveFamily.allCases[(index + 1) % 3], third = SaveFamily.allCases[(index + 2) % 3]
        try launch(s, first) { try write("checkpoint A", progress(s, first)) }
        try write("some older progress", progress(s, second))
        try launch(s, second) {
            try check(try read(progress(s, second)) == "checkpoint A", "the first-used tool wins regardless of family")
            try write("checkpoint B", progress(s, second))
            try write("slot", progress(s, second).deletingLastPathComponent().appendingPathComponent("slot2.dat"))
        }
        let backups = try files.contentsOfDirectory(at: s.backupRoot, includingPropertiesForKeys: nil)
        try check(!backups.isEmpty && (try read(backups[0].appendingPathComponent("AppData/Local/HoloCure/save_n.dat"))) == "some older progress", "existing competing checkpoint is recoverable")
        try launch(s, third) {
            try check(try read(progress(s, third)) == "checkpoint B", "new prefix bootstraps before the first game read")
            try files.removeItem(at: progress(s, third).deletingLastPathComponent().appendingPathComponent("slot2.dat"))
            try write("checkpoint C", progress(s, third))
        }
        try launch(s, first) {
            try check(try read(progress(s, first)) == "checkpoint C", "progress returns to the first tool")
            try check(!files.fileExists(atPath: progress(s, first).deletingLastPathComponent().appendingPathComponent("slot2.dat").path), "deleted save slot stays deleted")
        }
        try s.setSharing(from: first, enabled: false)
        for f in SaveFamily.allCases {
            try check(try read(progress(s, f)) == "checkpoint C" && DefaultState.type(progress(s, f)) == .typeRegular, "Stop leaves physical independent checkpoints")
        }
        try write("independent", progress(s, first))
        try LocalGameSaves.setAutomatic(false, in: support)
        try LocalGameSaves.setAutomatic(true, in: support)
        try launch(s, second) { try check(try read(progress(s, second)) == "checkpoint C", "persistent per-game opt-out overrides global on") }
        try s.setSharing(from: first, enabled: true)
        try launch(s, third) { try check(try read(progress(s, third)) == "independent", "manual re-enable selects the requested source") }
    }

    let empty = make("no progress yet")
    try launch(empty, .bridgeplay) { try write("preferences", user(empty, .bridgeplay).appendingPathComponent("AppData/Local/HoloCure/config.ini")) }
    try write("later discovered", progress(empty, .hadron))
    try launch(empty, .crossover) {
        try check(try read(progress(empty, .crossover)) == "later discovered", "an empty first session cannot overwrite the first real save")
    }
    try check(rejects { try empty.locked { try empty.setSharing(from: .crossover, enabled: false) } }, "a second writer cannot stop sharing during the game")

    let existing = make("sole save")
    try write("existing Hadron", progress(existing, .hadron))
    try write("settings", progress(existing, .bridgeplay).deletingLastPathComponent().appendingPathComponent("config.ini"))
    try launch(existing, .bridgeplay) {
        try check(try read(progress(existing, .bridgeplay)) == "existing Hadron", "settings alone cannot supersede progress")
    }
    // Steam Cloud or another program updated both sides independently after sharing.
    try launch(existing, .hadron) { try write("new Hadron", progress(existing, .hadron)) }
    try write("different Cloud update", progress(existing, .bridgeplay))
    try check(rejects { try launch(existing, .bridgeplay) {} }, "independent concurrent changes require a source choice")
    try existing.setSharing(from: .bridgeplay, enabled: true)
    try check(try read(progress(existing, .hadron)) == "different Cloud update", "explicit conflict resolution")

    let low = make("older low prefix")
    let alt = user(low, .crossover).appendingPathComponent("AppData/LocalLow/HoloCure/save_n.dat")
    try write("Low", alt)
    try launch(low, .bridgeplay) { try check(try read(progress(low, .bridgeplay)) == "Low", "LocalLow migrates to the normal HoloCure location"); try write("back", progress(low, .bridgeplay)) }
    try launch(low, .crossover) { try check(try read(alt) == "back", "existing LocalLow spelling survives a round trip") }

    let old = make("alpha12-link")
    try write("legacy", progress(old, .crossover))
    try write("", SaveFamily.hadron.prefix(old.game.root).appendingPathComponent(".hadron-prefix-ready"))
    try files.createDirectory(at: user(old, .hadron).appendingPathComponent("AppData"), withIntermediateDirectories: true)
    _ = try HoloCureSaves(game: old.game).enable()
    try launch(old, .bridgeplay) {
        try check(try read(progress(old, .bridgeplay)) == "legacy", "alpha.12 shared checkpoint migrated on first launch")
        try check(try DefaultState.type(progress(old, .hadron).deletingLastPathComponent()) == .typeDirectory, "legacy link became a physical copy")
    }

    let off = make("global disabled")
    try LocalGameSaves.setAutomatic(false, in: support)
    try launch(off, .bridgeplay) { try write("private", progress(off, .bridgeplay)) }
    try launch(off, .hadron) { try check(!files.fileExists(atPath: progress(off, .hadron).path), "globally disabled default leaves new games independent") }
    try LocalGameSaves.setAutomatic(true, in: support)

    let generic = make("user-added", "987654321")
    let custom = user(generic, .hadron).appendingPathComponent("Documents/My Games/FixtureGame")
    try write("custom", custom.appendingPathComponent("slot.sav"))
    try generic.addFolder(custom, family: .hadron)
    try launch(generic, .crossover) {
        try check(try read(user(generic, .crossover).appendingPathComponent("Documents/My Games/FixtureGame/slot.sav")) == "custom", "custom path on an uncatalogued Steam ID")
    }
    try check(rejects { try generic.addFolder(root, family: .hadron) }, "a folder outside the profile cannot be added")
    try check(try SaveLocations.patterns("867990", support: support).contains("AppData/Local/anyway"), "Ludusavi additional Steam ID indexed")
    print("PASS local sharing from each family, fresh destination, divergent and external saves, LocalLow, legacy migration, opt-outs, explicit source and custom game")
}

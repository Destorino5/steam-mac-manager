import Darwin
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

    // Keep this in the build kit checks as well as CI. Every file is under a temporary Steam library.
    for (family, lockName) in [(SaveFamily.hadron, ".hadron-prefix-lock"), (.protium, ".smm-protium.lock"), (.bridgeplay, ".notproton-prefix.lock")] {
        let sample = make("archive-" + family.rawValue)
        let state = sample.game, prefix = family.prefix(state.root), data = prefix.deletingLastPathComponent()
        let library = state.root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let row = GamePrefix(appID: state.id, family: family, url: prefix, state: state)
        try launch(sample, family) { try write("shared before closing", progress(sample, family)) }
        try write("arrived offline", progress(sample, family))
        try write("runtime state", data.appendingPathComponent("outside-pfx.log"))
        try write("another prefix", state.root.appendingPathComponent("pfx/untouched"))
        let busyLock = try DefaultState.lock(data.appendingPathComponent(lockName), owner: family.title)
        let refusedWhileBusy = rejects { try row.changeManagedArchive(using: sample) }
        close(busyLock)
        try check(refusedWhileBusy && (try read(data.appendingPathComponent("outside-pfx.log"))) == "runtime state", "runtime lock prevents partial archive")
        try sample.locked { try check(rejects { try row.changeManagedArchive(using: sample) }, "active save handover prevents archive") }
        try row.changeManagedArchive(using: sample)
        guard let first = GamePrefix.list(in: library).first(where: { $0.family == family && $0.isManagedArchive }) else { throw ManagerError("Missing managed archive") }
        try check(try DefaultState.type(data) == nil && read(first.url.appendingPathComponent("outside-pfx.log")) == "runtime state"
                  && read(state.root.appendingPathComponent("pfx/untouched")) == "another prefix", "archive moves sidecars and retains siblings")
        let archivedSave = first.url.appendingPathComponent("pfx/drive_c/users/steamuser/AppData/Local/HoloCure/save_n.dat")
        try check(try read(archivedSave) == "arrived offline", "archive retains actual local save")
        try launch(sample, family) {
            try check(try read(progress(sample, family)) == "arrived offline", "fresh prefix receives the last offline shared save")
            try write("advanced in fresh prefix", progress(sample, family))
        }
        try check(rejects { try first.changeManagedArchive(using: sample) }, "restore refuses an occupied live directory")
        try row.changeManagedArchive(using: sample)
        try check(GamePrefix.list(in: library).filter { $0.family == family && $0.isManagedArchive }.count == 2, "both archives discoverable after restart")
        try first.changeManagedArchive(using: sample)
        try check(try read(progress(sample, family)) == "arrived offline" && read(data.appendingPathComponent("outside-pfx.log")) == "runtime state", "selected archive is restored intact")
        try launch(sample, family) {
            try check(try read(progress(sample, family)) == "advanced in fresh prefix", "restoring older local files preserves newer shared checkpoint")
        }
        try sample.setSharing(from: family, enabled: false)
        try write("private checkpoint", progress(sample, family))
        try row.changeManagedArchive(using: sample)
        let copies = GamePrefix.list(in: library).filter { $0.family == family && $0.isManagedArchive }
        guard let privateCopy = try copies.first(where: { try DefaultState.type($0.url.appendingPathComponent("outside-pfx.log")) == .typeRegular }) else {
            throw ManagerError("Missing opted-out archive")
        }
        try privateCopy.changeManagedArchive(using: sample)
        try launch(sample, family) { try check(try read(progress(sample, family)) == "private checkpoint", "opted-out restore retains private save") }
        if family == .bridgeplay, let earlier = copies.first(where: { $0.url != privateCopy.url }) {
            let uuidOnly = earlier.url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try DefaultState.move(earlier.url, to: uuidOnly)
            try check(GamePrefix.list(in: library).contains(where: { $0.url.path == uuidOnly.path && $0.isManagedArchive }), "pre-alpha.18 Bridgeplay archives are discoverable")
        }
        let alias = data.deletingLastPathComponent().appendingPathComponent("smm-" + family.rawValue + "-archives")
        let kept = alias.deletingLastPathComponent().appendingPathComponent("kept archives")
        try DefaultState.move(alias, to: kept)
        try files.createSymbolicLink(at: alias, withDestinationURL: kept)
        try check(rejects { try row.changeManagedArchive(using: sample) }, "archive destination cannot be a symlink")
    }

    let linkedArchive = make("legacy-archive")
    try write("legacy linked save", progress(linkedArchive, .crossover))
    try write("", SaveFamily.hadron.prefix(linkedArchive.game.root).appendingPathComponent(".hadron-prefix-ready"))
    try files.createDirectory(at: user(linkedArchive, .hadron).appendingPathComponent("AppData"), withIntermediateDirectories: true)
    _ = try HoloCureSaves(game: linkedArchive.game).enable()
    let linkedRow = GamePrefix(appID: linkedArchive.game.id, family: .hadron, url: SaveFamily.hadron.prefix(linkedArchive.game.root), state: linkedArchive.game)
    try linkedRow.changeManagedArchive(using: linkedArchive)
    let linkedLibrary = linkedArchive.game.root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let detached = GamePrefix.list(in: linkedLibrary).first(where: { $0.family == .hadron && $0.isManagedArchive }) else { throw ManagerError("Missing legacy Hadron archive") }
    try write("new CrossOver save", progress(linkedArchive, .crossover))
    try detached.changeManagedArchive(using: linkedArchive)
    try check(try !HoloCureSaves(game: linkedArchive.game).isShared() && read(progress(linkedArchive, .hadron)) == "legacy linked save", "legacy Hadron archive is self-contained")

    print("PASS managed archive, fresh launch, busy and occupied refusal, restore, sharing and legacy archives")

    do {
        let history = make("history"), active = progress(history, .crossover)
        let other = progress(history, .hadron), marker = other.deletingLastPathComponent().appendingPathComponent("steam_autocloud.vdf")
        let path = "AppData/Local/HoloCure/save_n.dat"
        try launch(history, .crossover) { try write("first", active) }
        try launch(history, .crossover) { try write("second", active) }
        try launch(history, .crossover) {}
        let earlier = try history.previousSaves()
        guard earlier.count == 1, let first = earlier.first else { throw ManagerError("Missing prior session") }
        try check(try read(first.folder.appendingPathComponent(path)) == "first", "different sessions get history, identical ones do not")
        try launch(history, .hadron) {}
        try write("steam", marker)
        let plan = try history.previewRestore(first, to: .hadron)
        try check(plan.shared && plan.destinations == [.hadron, .crossover] && plan.bytes == 5 && plan.incoming.count == 1, "restore preview covers initialized destinations")
        try history.locked { try check(rejects { try history.restoreSave(plan) }, "no restore during a live session") }
        try write("third", other)
        try check(rejects { try history.restoreSave(plan) }, "an arriving Cloud save invalidates the plan")
        try check(try read(active) == "second" && read(other) == "third", "stale review did not affect either save")
        let fresh = try history.previewRestore(first, to: .crossover)
        try history.restoreSave(fresh)
        try check(try read(active) == "first" && read(other) == "first" && read(marker) == "steam", "shared restore and marker protection")
        let copies = try history.previousSaves().map { try read($0.folder.appendingPathComponent(path)) }
        try check(copies.count == 3 && Set(copies) == Set(["first", "second", "third"]), "original backup and both safety copies retained")
        try check(try history.read().mode == .automatic, "restoring does not force on sharing")
        try launch(history, .protium) { try check(try read(progress(history, .protium)) == "first", "restored save is the next shared checkpoint") }
        try history.setSharing(from: .hadron, enabled: false)
        try write("independent", other)
        let beforeManual = try history.previousSaves().count
        try history.backUpSave(from: .hadron)
        try history.backUpSave(from: .hadron)
        let manual = try history.previousSaves()
        try check(manual.count == beforeManual + 1 && manual.contains { (try? read($0.folder.appendingPathComponent(path))) == "independent" },
                  "manual save is available when sharing is off and deduplicated")
        try write("private", active)
        let one = try history.previewRestore(first, to: .hadron)
        try check(!one.shared && one.destinations == [.hadron], "independent preview")
        try history.restoreSave(one)
        try check(try read(active) == "private" && read(other) == "first" && history.read().mode == .off, "restore with sharing off is isolated")
        let stale = try history.previewRestore(first, to: .hadron)
        try write("edited", first.folder.appendingPathComponent(path))
        try check(rejects { try history.restoreSave(stale) } && rejects { _ = try history.previewRestore(first, to: .hadron) }, "edited backup is refused")
        try files.removeItem(at: first.folder.appendingPathComponent(path))
        try files.createSymbolicLink(at: first.folder.appendingPathComponent(path), withDestinationURL: active)
        try check(rejects { _ = try history.previewRestore(first, to: .hadron) }, "no linked save source")
        try check(try read(other) == "first" && read(active) == "private", "invalid backups leave both tools untouched")

        let oldGame = make("old archive")
        let older = oldGame.game.archiveRoot.appendingPathComponent("HoloCure-2026-11-30-" + UUID().uuidString + "/Default/SAVE_N.DAT")
        let destination = user(oldGame, .hadron).appendingPathComponent("AppData/LocalLow/HoloCure")
        try write("legacy", older)
        try write("new", destination.appendingPathComponent("save_n.dat"))
        try write("other slot", destination.appendingPathComponent("slot.dat"))
        let oldSave = try oldGame.previousSaves()[0]
        try oldGame.restoreSave(oldGame.previewRestore(oldSave, to: .hadron))
        try check(try read(destination.appendingPathComponent("save_n.dat")) == "legacy" &&
            read(destination.appendingPathComponent("slot.dat")) == "other slot" && read(older) == "legacy", "legacy restore respects LocalLow and other files")
        print("PASS automatic and manual save history, stale and unsafe restores, locking, safety copies, shared, isolated and legacy recovery")
    }

    let untouched = make("unplayed")
    try check(try untouched.previousSaves().isEmpty && DefaultState.type(untouched.game.root) == nil, "opening empty history creates no folders")

    for (index, first) in SaveFamily.allCases.enumerated() {
        let s = make("first-" + first.rawValue)
        let second = SaveFamily.allCases[(index + 1) % SaveFamily.allCases.count], third = SaveFamily.allCases[(index + 2) % SaveFamily.allCases.count]
        try launch(s, first) { try write("checkpoint A", progress(s, first)) }
        try write("some older progress", progress(s, second))
        try launch(s, second) {
            try check(try read(progress(s, second)) == "checkpoint A", "the first-used tool wins regardless of family")
            try write("checkpoint B", progress(s, second))
            try write("slot", progress(s, second).deletingLastPathComponent().appendingPathComponent("slot2.dat"))
        }
        let backups = try s.previousSaves()
        try check(backups.count == 2 && backups.contains { $0.family == second && (try? read($0.folder.appendingPathComponent("AppData/Local/HoloCure/save_n.dat"))) == "some older progress" }, "history opens the displaced checkpoint from each family")
        try launch(s, third) {
            try check(try read(progress(s, third)) == "checkpoint B", "new prefix bootstraps before the first game read")
            try files.removeItem(at: progress(s, third).deletingLastPathComponent().appendingPathComponent("slot2.dat"))
            try write("checkpoint C", progress(s, third))
        }
        try launch(s, first) {
            try check(try read(progress(s, first)) == "checkpoint C", "progress returns to the first tool")
            try check(!files.fileExists(atPath: progress(s, first).deletingLastPathComponent().appendingPathComponent("slot2.dat").path), "deleted save slot stays deleted")
        }
        let fourth = SaveFamily.allCases[(index + 3) % SaveFamily.allCases.count]
        try launch(s, fourth) { try check(try read(progress(s, fourth)) == "checkpoint C", "the fourth family receives the shared save") }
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
    try launch(existing, .bridgeplay) {
        try check(try read(progress(existing, .bridgeplay)) == "new Hadron", "an independent Cloud restore cannot prevent the chosen game from launching")
    }
    let competing = try files.contentsOfDirectory(at: existing.backupRoot, includingPropertiesForKeys: nil)
    try check(competing.contains { (try? read($0.appendingPathComponent("AppData/Local/HoloCure/save_n.dat"))) == "different Cloud update" }, "divergent Cloud restore is recoverable")
    try write("explicit Bridgeplay progress", progress(existing, .bridgeplay))
    try existing.setSharing(from: .bridgeplay, enabled: true)
    try check(try read(progress(existing, .hadron)) == "explicit Bridgeplay progress", "explicit source choice")

    // Hardware regression: Steam creates its marker in both declared roots.
    // Both the source and the destination may also have a real alternate save.
    let split = make("CrossOver FEX Preview to Hadron 0.4.1")
    let local = "AppData/Local/HoloCure", lowRoot = "AppData/LocalLow/HoloCure"
    func file(_ f: SaveFamily, _ folder: String, _ name: String) -> URL { user(split, f).appendingPathComponent(folder + "/" + name) }
    for f in [SaveFamily.crossover, .hadron] {
        for folder in [local, lowRoot] { try write(f.rawValue + folder, file(f, folder, "steam_autocloud.vdf")) }
    }
    try write("50 coins", file(.crossover, local, "save_n.dat"))
    try write("old Low save", file(.crossover, lowRoot, "save_n.dat"))
    try write("20 coins", file(.hadron, local, "save_n.dat"))
    try write("separate Low save", file(.hadron, lowRoot, "save_n.dat"))
    let shadow = SaveFamily.crossover.prefix(split.game.root).appendingPathComponent("drive_c/users/steamuser/" + local)
    try write("Steam's physical user", shadow.appendingPathComponent("save_n.dat"))
    try launch(split, .crossover) { try check(try read(progress(split, .crossover)) == "50 coins", "an old real crossover profile supplies the running game's checkpoint") }
    try launch(split, .hadron) {
        try check(try read(progress(split, .hadron)) == "50 coins", "second runtime starts with the first runtime's checkpoint")
        try write("51 coins", progress(split, .hadron))
    }
    try launch(split, .crossover) { try check(try read(progress(split, .crossover)) == "51 coins", "Hadron changes return to CrossOver FEX") }
    let legacyArchive = split.game.archiveRoot.appendingPathComponent("HoloCure-2026-11-30T10-00-00Z-" + UUID().uuidString)
    try write("legacy", legacyArchive.appendingPathComponent("Default/SAVE_N.DAT"))
    try write("marker", legacyArchive.appendingPathComponent("Hadron/steam_autocloud.vdf"))
    try write("unpublished", split.backupRoot.appendingPathComponent(".new-pending/save_n.dat"))
    try write("registry backup", split.game.archiveRoot.appendingPathComponent("FEX-registry-backup/system.reg"))
    try files.createSymbolicLink(at: split.backupRoot.appendingPathComponent("Hadron-" + UUID().uuidString), withDestinationURL: legacyArchive)
    let originals = try split.previousSaves()
    try check(originals.count == 3 && originals.contains { $0.family == .hadron && (try? read($0.folder.appendingPathComponent(local + "/save_n.dat"))) == "20 coins" }
              && originals.contains { $0.family == .crossover && (try? read($0.folder.appendingPathComponent("SAVE_N.DAT"))) == "legacy" }, "history finds the 20-coin backup and earlier Crossover save and skips unrelated, incomplete or linked folders")
    let library = split.game.root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    try files.createDirectory(at: SaveFamily.bridgeplay.prefix(split.game.root), withIntermediateDirectories: true)
    try files.createDirectory(at: SaveFamily.protium.prefix(split.game.root), withIntermediateDirectories: true)
    let rows = GamePrefix.list(in: library).filter { $0.saveFamily != nil }
    try check(rows.map(\.label) == ["Crossover", "Hadron (managed)", "Bridgeplay (managed)", "Protium (managed)"] && rows.map(\.family) == SaveFamily.allCases, "each live prefix displays its tool name")
    for row in rows {
        try check(try LocalGameSaves(game: row.state, support: support).previousSaves().map(\.id) == originals.map(\.id), "every live row can reach the same previous saves")
    }
    try check(try read(file(.crossover, lowRoot, "save_n.dat")) == "old Low save" && read(file(.hadron, lowRoot, "save_n.dat")) == "separate Low save", "alternative Cloud roots retain their independent progress")
    try check(try read(shadow.appendingPathComponent("save_n.dat")) == "Steam's physical user", "Cloud's separate user stays intact")
    for f in [SaveFamily.crossover, .hadron] {
        for folder in [local, lowRoot] { try check(try read(file(f, folder, "steam_autocloud.vdf")) == f.rawValue + folder, "Steam retains its own marker in each directory") }
    }
    try check(split.report().contains(where: { $0.contains("Hadron AppData/Local/HoloCure/save_n.dat") && $0.contains("(selected)") }), "switch report identifies the physical HoloCure root")

    let restored = make("legacy cloud-only profile")
    try files.createDirectory(at: user(restored, .crossover), withIntermediateDirectories: true)
    let cloudSave = SaveFamily.crossover.prefix(restored.game.root).appendingPathComponent("drive_c/users/steamuser/" + local + "/save_n.dat")
    try write("restored by Steam", cloudSave)
    try launch(restored, .crossover) { try check(try read(progress(restored, .crossover)) == "restored by Steam", "a sole Cloud save reaches the active Wine user") }

    // Upgrade records written by alpha.13, including an interrupted marker copy.
    let upgrading = make("upgrade with a pending Cloud marker")
    let mark = local + "/STEAM_AUTOCLOUD.VDF", saveKey = local + "/save_n.dat"
    try write("saved", progress(upgrading, .crossover))
    try launch(upgrading, .crossover) {}
    try write("live Steam metadata", user(upgrading, .hadron).appendingPathComponent(mark))
    var record = try upgrading.read()
    let digest = try Release.digest(progress(upgrading, .crossover))
    record.current?[mark] = digest
    record.seen[SaveFamily.crossover.rawValue]?[mark] = digest
    record.pending = LocalGameSaves.Pending(family: .hadron, before: [:], wanted: [mark: digest, saveKey: digest])
    try JSONEncoder().encode(record).write(to: upgrading.recordURL)
    try launch(upgrading, .hadron) {
        try check(try read(progress(upgrading, .hadron)) == "saved" && read(user(upgrading, .hadron).appendingPathComponent(mark)) == "live Steam metadata", "old journal replays only game files")
    }

    let low = make("older low prefix")
    let alt = user(low, .crossover).appendingPathComponent("AppData/LocalLow/HoloCure/save_n.dat")
    try write("Low", alt)
    try write("only a Steam marker", user(low, .crossover).appendingPathComponent(local + "/steam_autocloud.vdf"))
    try launch(low, .bridgeplay) { try check(try read(progress(low, .bridgeplay)) == "Low", "LocalLow migrates to the normal HoloCure location"); try write("back", progress(low, .bridgeplay)) }
    try launch(low, .crossover) { try check(try read(alt) == "back", "existing LocalLow spelling survives a round trip") }

    let old = make("alpha12-link")
    try write("legacy", progress(old, .crossover))
    try write("", SaveFamily.hadron.prefix(old.game.root).appendingPathComponent(".hadron-prefix-ready"))
    try files.createDirectory(at: user(old, .hadron).appendingPathComponent("AppData"), withIntermediateDirectories: true)
    _ = try HoloCureSaves(game: old.game).enable()
    try write("also in Cloud", user(old, .crossover).appendingPathComponent(lowRoot + "/save_n.dat"))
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

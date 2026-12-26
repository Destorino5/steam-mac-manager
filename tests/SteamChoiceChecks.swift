import Foundation

// Start from the signed 0.4.0/0.4.1 fixture used by the original upgrade checks.
func checkSteamChoices(config: Integration, first: String, second: String, stageNewHadron: () throws -> String) throws {
    let binary = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/fex-runner")
    let registration = SteamChoiceRegistration(config: config, binary: binary)
    let tools = registration.tools, support = config.support
    let upstreamTools = config.tool.deletingLastPathComponent()
    let list = support.appendingPathComponent("notproton/tools"), original = try Data(contentsOf: list)
    let mapping = support.appendingPathComponent("Steam/config/config.vdf")
    let oldMapping = #""root" { "CompatToolMapping" { "2420510" { "name" "smm-proton-hadron" "priority" "250" } } "other" { "name" "smm-proton-hadron" } }"#
    try Data(oldMapping.utf8).write(to: mapping)
    let alpha7 = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/alpha7/Resources/adapter")
    try Data(contentsOf: alpha7.appendingPathComponent("tool/run")).write(to: config.tool.appendingPathComponent("run"))
    try Data(contentsOf: alpha7.appendingPathComponent("plugins/" + Integration.descriptor)).write(to: config.plugin)
    let base = support.appendingPathComponent("Steam/steamapps/compatdata")
    let gameA = base.appendingPathComponent("2420510"), gameB = base.appendingPathComponent("3590560")
    try files.createDirectory(at: gameB, withIntermediateDirectories: true)
    var table = ""
    func write(_ text: String, _ url: URL, exec: Bool = false) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if exec { try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }
    let script = """
        #!/bin/sh
        set -eu
        dir=$(dirname "$0")
        if [ "$1" = getcompatpath ]; then printf '%s\\n' "$STEAM_COMPAT_DATA_PATH"; exit 0; fi
        printf '%s\\n' "$(cat "$dir/build")" "$(cat "$dir/flavor")" "$SMM_TEST_SETTING" "$@" > "$STEAM_COMPAT_DATA_PATH/selected-cross"
        exit 29
        """
    try testSteamLauncher(config, prior: true, runner: script + "\n")
    let previousPlist = try Data(contentsOf: config.steamApp.appendingPathComponent("Contents/Info.plist"))
    func deploy(_ source: String, _ build: String, _ flavor: String, _ display: String) throws {
        let row = [source, build, flavor, display].joined(separator: "\t") + "\n"
        table = row + table
        try write(table, list)
        let dir = upstreamTools.appendingPathComponent(source)
        try write(build + "\n", dir.appendingPathComponent("build"))
        try write(flavor + "\n", dir.appendingPathComponent("flavor"))
        let cx = support.appendingPathComponent("notproton/runners/crossover-" + build + "/CrossOver")
        let wine = flavor == "fex" ? "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine" : "lib/wine/x86_64-unix/wine"
        let server = flavor == "fex" ? "bin/wineserver-arm64" : "bin/wineserver"
        for path in [wine, server] { try write("fixture", cx.appendingPathComponent(path), exec: true) }
        try write(script + "\n", dir.appendingPathComponent("run"), exec: true)
    }
    func launch(_ id: String, _ game: URL, _ args: [String] = ["waitforexitandrun", "menu", "two words"]) throws -> (Int32, String) {
        let p = Process(), out = Pipe()
        p.executableURL = tools.appendingPathComponent(id + "/run")
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(["STEAM_COMPAT_DATA_PATH": game.path, "SMM_TEST_SETTING": "per game", "STEAM_COMPAT_APP_ID": game.lastPathComponent]) { _, new in new }
        p.standardOutput = out
        try p.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: output, as: UTF8.self))
    }
    let fx = "27.0.0.41303-fex", stable = "26.3.0.39832"
    try deploy("notproton-fex-41303", fx, "fex", "CrossOver 2026 11 11-ARM64 - FEX")
    try deploy("notproton-fex-rosetta-41303", fx, "rosetta", "CrossOver 2026 11 11-ARM64 - Rosetta")
    try deploy("notproton-26.3", stable, "rosetta", "CrossOver 26.3")
    let stockFEX = upstreamTools.appendingPathComponent("notproton-fex-41303")
    let stockVdf = stockFEX.appendingPathComponent("compatibilitytool.vdf")
    let parked = stockFEX.appendingPathComponent("compatibilitytool.vdf.smm-parked")
    let stockText = #""compatibilitytools" { "compat_tools" { "notproton-fex-41303" { "from_oslist" "windows" "to_oslist" "macos" } } }"#
    try write(stockText, stockVdf)
    try write("#!/bin/sh\n# notproton CrossOver compatibility tool shim\nexit 99\n", stockFEX.appendingPathComponent("run"), exec: true)
    try check(rejects { _ = try registration.sync { throw ManagerError("Steam open") } }, "registration respects running Steam")
    try check(try registration.sync(installProvider: true) {} == 9 && registration.sync {} == 9, "sync and repeat from alpha.7")
    try check(config.host == .manager && !files.fileExists(atPath: config.tool.path), "SMM installed and legacy registration retired")
    let mapped = try String(contentsOf: mapping, encoding: .utf8)
    try check(mapped.contains("smm-proton-hadron-" + first) && mapped.contains(#""other" { "name" "smm-proton-hadron""#), "only the old game mapping migrated")
    try check(!files.fileExists(atPath: stockVdf.path) && (try String(contentsOf: parked, encoding: .utf8)) == stockText,
              "recognized stock declaration parked and intact")
    let migration = SteamMigration(config: config)
    try migration.stockDeclarations(restore: true)
    try check(try String(contentsOf: stockVdf, encoding: .utf8) == stockText, "stock declaration restores exactly")
    try migration.stockDeclarations(restore: false)
    let expected: Set<String> = ["SMM Hadron 0.4.0", "SMM Hadron 0.4.1", "SMM Hadron Latest", "SMM CrossOver FEX Preview 20261111",
                                 "SMM CrossOver Rosetta Preview 20261111", "SMM CrossOver Rosetta 26.3", "SMM CrossOver FEX Preview Latest",
                                 "SMM CrossOver Rosetta Preview Latest", "SMM CrossOver Rosetta Latest"]
    let choices = try registration.desired()
    try check(Set(choices.map(\.title)) == expected, "all nine distinct Steam labels")
    for choice in choices {
        let dir = tools.appendingPathComponent(choice.id)
        try check(try SteamChoiceRegistration.Receipt.read(dir, verify: true).choice == choice, "complete registered entry")
        let vdf = try String(contentsOf: dir.appendingPathComponent("compatibilitytool.vdf"), encoding: .utf8)
        try check(vdf.contains("\"display_name\" \"\(choice.title)\"") && vdf.contains("\"\(choice.id)\""), "published VDF identity")
    }
    func checkPanelInventory(_ entries: [SteamChoice]) throws {
        var args = [tools.deletingLastPathComponent().appendingPathComponent("steam-tools.tsv").path, tools.path]
        let bridgeplay = entries.filter { $0.engine == .bridgeplay }
        args += [String(bridgeplay.count)] + bridgeplay.map(\.id)
        for entry in entries where entry.engine.isCrossOver {
            guard let build = entry.panelBuild else { throw ManagerError("Missing panel metadata") }
            args += [entry.id, build, entry.engine == .fex ? "aarch64" : "x86_64", try entry.crossOverTarget(in: support).source]
        }
        try runProcess(URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/steam-tool-inventory").path, args)
    }
    try checkPanelInventory(choices)
    try check(try Data(contentsOf: config.plugin) == Data(contentsOf: config.pluginSource), "alpha.7 settings upgraded in place")
    let hadronPrefix = "smm-proton-hadron-", latest = hadronPrefix + "latest"
    func hadron(_ id: String, _ game: URL, _ build: String) throws {
        let get = try launch(id, game, ["getcompatpath"])
        try check(get.0 == 0 && get.1 == game.path + "/smm-hadron\n", "Hadron resolves isolated compatdata")
        try check(try launch(id, game).0 == 23, "Hadron child status")
        let dispatch = try String(contentsOf: game.appendingPathComponent("smm-hadron/actual-launch"), encoding: .utf8)
        try check(dispatch == [build, "waitforexitandrun", "menu", "two words", ""].joined(separator: "\n"), "Steam entry launched expected Hadron and arguments")
    }
    func cross(_ family: String, _ build: String, _ flavor: String) throws {
        let id = "smm-proton-cx-" + family
        try check(try launch(id, gameA, ["getcompatpath"]).1 == gameA.path + "\n", "CrossOver keeps Default")
        try check(try launch(id, gameA).0 == 29, "CrossOver child status")
        let output = try String(contentsOf: gameA.appendingPathComponent("selected-cross"), encoding: .utf8)
        try check(output == [build, flavor, "per game", "waitforexitandrun", "menu", "two words", ""].joined(separator: "\n"), "stock build, flavor, environment and argument boundaries")
    }
    try hadron(hadronPrefix + first, gameA, first)
    try hadron(latest, gameB, second)
    let oldRuntime = support.appendingPathComponent("Steam Mac Manager/Hadron/Builds/" + first)
    let parkedRuntime = support.appendingPathComponent("Parked Hadron fixture")
    try files.moveItem(at: oldRuntime, to: parkedRuntime)
    _ = try registration.sync {}
    try check(!files.fileExists(atPath: tools.appendingPathComponent(hadronPrefix + first).path) &&
              files.fileExists(atPath: tools.appendingPathComponent(latest).path), "sync retires a removed Hadron pin and retains Latest")
    try files.moveItem(at: parkedRuntime, to: oldRuntime)
    _ = try registration.sync {}
    try cross("fex-preview-" + fx, fx, "fex")
    try cross("rosetta-preview-" + fx, fx, "rosetta")
    try cross("rosetta-stable-" + stable, stable, "rosetta")
    let bpStore = BridgeplayBuild.store(in: support)
    let bpScript = """
        #!/bin/sh
        if [ "$1" = getcompatpath ]; then printf '%s\\n' "$STEAM_COMPAT_DATA_PATH"; exit 0; fi
        if [ "$2" = smm-save-fixture ]; then
            save="$STEAM_COMPAT_DATA_PATH/pfx/drive_c/users/steamuser/AppData/Local/HoloCure/save_n.dat"
            [ "$(cat "$save")" = "Hadron first" ] || exit 51
            printf 'Bridgeplay second' > "$save"
        fi
        printf '%s\\n' "$(basename "$SMM_BRIDGEPLAY_SUPPORT")" "$NOTPROTON_BACKEND" "$MTL_HUD_ENABLED" "$NOTPROTON_RETINA" "$@" > "$STEAM_COMPAT_DATA_PATH/result"
        """
    for build in BridgeplayBuild.allCases {
        let dir = build.folder(in: bpStore)
        try write(build.receipt, dir.appendingPathComponent("smm-build"))
        try write("", dir.appendingPathComponent("use.lock"))
        try write("engine", build.runner(in: dir).appendingPathComponent("lib/wine/x86_64-unix/wine"), exec: true)
        try write("bridge", dir.appendingPathComponent("bridge/steam.exe"))
        try write(bpScript, dir.appendingPathComponent("tool/run"), exec: true)
    }
    _ = try registration.sync {}
    let bp = "smm-proton-bridgeplay-", managed = gameB.appendingPathComponent("smm-bridgeplay")
    try check(try registration.desired().filter { $0.engine == .bridgeplay }.count == 3, "two WineCX pins and Latest")
    try checkPanelInventory(registration.desired())
    let options = ["waitforexitandrun", "game with spaces.exe", "SMM_BRIDGEPLAY_BACKEND=dxvk", "two words", "SMM_BRIDGEPLAY_RETINA=1", "SMM_BRIDGEPLAY_HUD=1", "SMM_HADRON_HUD=1"]
    for (id, version) in [("11.15", "11.15"), ("11.17", "11.17"), ("latest", "11.17")] {
        try check(try launch(bp + id, gameB, ["getcompatpath"]).1 == managed.path + "\n", "Steam queries the Bridgeplay save location")
        try check(try launch(bp + id, gameB, options).0 == 0, "Bridgeplay registered launch")
        let result = try String(contentsOf: managed.appendingPathComponent("result"), encoding: .utf8)
        try check(result == ["winecx-" + version, "dxvk", "1", "1", options[0], options[1], "two words", ""].joined(separator: "\n"), "Bridgeplay selection, graphics settings and argument boundaries")
    }
    let cxID = "smm-proton-cx-rosetta-stable-latest"
    let saveGame = support.appendingPathComponent("Save fixture volume/steamapps/compatdata/2420510")
    let saveName = "drive_c/users/steamuser/AppData/Local/HoloCure/save_n.dat"
    for family in SaveFamily.allCases {
        let prefix = family.prefix(saveGame)
        try write("ready", prefix.appendingPathComponent(family == .hadron ? ".hadron-prefix-ready" : "system.reg"))
        try files.createDirectory(at: prefix.appendingPathComponent("drive_c/users/steamuser"), withIntermediateDirectories: true)
    }
    try write("Hadron first", SaveFamily.hadron.prefix(saveGame).appendingPathComponent(saveName))
    try check(try launch(hadronPrefix + first, saveGame).0 == 23, "Hadron selects the first shared checkpoint through Steam")
    try check(try launch(bp + "latest", saveGame, ["waitforexitandrun", "smm-save-fixture"]).0 == 0, "Bridgeplay sees and advances the incoming checkpoint")
    try check(try launch(cxID, saveGame).0 == 29, "registered CrossOver receives the checkpoint")
    try check(try String(contentsOf: SaveFamily.crossover.prefix(saveGame).appendingPathComponent(saveName), encoding: .utf8) == "Bridgeplay second", "manager-free Hadron to Bridgeplay to CrossOver round trip")

    let cloudGame = support.appendingPathComponent("Cloud fixture/steamapps/compatdata/2420510")
    for family in [SaveFamily.crossover, .hadron] {
        let prefix = family.prefix(cloudGame)
        try write("ready", prefix.appendingPathComponent(family == .hadron ? ".hadron-prefix-ready" : "system.reg"))
        for scope in ["Local", "LocalLow"] {
            try write("Steam " + scope, prefix.appendingPathComponent("drive_c/users/steamuser/AppData/" + scope + "/HoloCure/steam_autocloud.vdf"))
        }
        try write(family == .crossover ? "50 coins" : "20 coins", prefix.appendingPathComponent(saveName))
    }
    try check(try launch("smm-proton-cx-fex-preview-" + fx, cloudGame).0 == 29, "FEX Preview starts with both Auto-Cloud roots")
    try check(try launch(hadronPrefix + second, cloudGame).0 == 23, "the Hadron 0.4.1 game process starts after the FEX switch")
    try check(try String(contentsOf: SaveFamily.hadron.prefix(cloudGame).appendingPathComponent(saveName), encoding: .utf8) == "50 coins", "Hadron sees CrossOver's 50-coin fixture")

    try check(try launch(cxID, gameB, options).0 == 29, "switch back to CrossOver")
    let crossArgs = try String(contentsOf: gameB.appendingPathComponent("selected-cross"), encoding: .utf8)
    try check(!crossArgs.contains("SMM_BRIDGEPLAY_") && crossArgs.contains("two words"), "Bridgeplay options stay out of CrossOver")
    try write("checkpoint", managed.appendingPathComponent("pfx/checkpoint"))
    let allPrefixes = GamePrefix.list(in: gameB.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
    guard let bpPrefix = allPrefixes.first(where: { $0.appID == gameB.lastPathComponent && $0.label == "Bridgeplay (managed)" }) else { throw ManagerError("Missing Bridgeplay prefix") }
    let backup = try bpPrefix.backup(to: bpStore)
    try check(try String(contentsOf: backup.appendingPathComponent("checkpoint"), encoding: .utf8) == "checkpoint", "independent Bridgeplay backup")
    let bpSaves = LocalGameSaves(game: bpPrefix.state, support: support)
    try bpPrefix.changeManagedArchive(using: bpSaves)
    let bpLibrary = gameB.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let archived = GamePrefix.list(in: bpLibrary).first(where: { $0.family == .bridgeplay && $0.isManagedArchive }) else { throw ManagerError("Missing Bridgeplay archive") }
    try write("new data", managed.appendingPathComponent("pfx/new"))
    try check(rejects { try archived.changeManagedArchive(using: bpSaves) }, "existing Bridgeplay prefix kept on restore")
    try files.removeItem(at: managed)
    try archived.changeManagedArchive(using: bpSaves)
    try check(try String(contentsOf: managed.appendingPathComponent("pfx/checkpoint"), encoding: .utf8) == "checkpoint", "archived Bridgeplay save restored")
    for build in BridgeplayBuild.allCases {
        let archive = build.folder(in: bpStore, archived: true)
        try files.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: build.folder(in: bpStore), to: archive)
        _ = try registration.sync {}
        try check(!files.fileExists(atPath: tools.appendingPathComponent(bp + build.rawValue).path), "disabled pin removed")
        if build == .current {
            try check(try launch(bp + "latest", gameB, options).0 == 0, "Latest rolls back offline")
            try check(try String(contentsOf: managed.appendingPathComponent("result"), encoding: .utf8).hasPrefix("winecx-11.15\n"), "Latest now uses 11.15")
        }
    }
    try check(!files.fileExists(atPath: tools.appendingPathComponent(bp + "latest").path) && files.fileExists(atPath: managed.appendingPathComponent("pfx/checkpoint").path), "disabled last engine retains game data")
    print("PASS registered Bridgeplay pins, Latest, settings, isolated prefixes, backup, rollback and clean removal")
    let third = try stageNewHadron()
    try hadron(latest, gameB, third)
    try registration.afterHadronStage()
    try hadron(hadronPrefix + first, gameA, first)
    try hadron(hadronPrefix + third, gameB, third)
    try check(!files.fileExists(atPath: config.tool.path), "no global runtime entry")

    // Independent dates per translator. A numeric stable version never enters either preview family.
    let dec11 = "27.0.0.41428-fex"
    try deploy("notproton-fex-41428", dec11, "fex", "CrossOver 2026 12 11-ARM64 - FEX")
    try deploy("notproton-x86", "27.0.0.41303", "rosetta", "CrossOver 2026 11 11-X86 - Rosetta")
    try deploy("notproton-stable10", "26.10.0.5", "rosetta", "CrossOver 26.10")
    try deploy("notproton-stable9", "26.9.0.90", "rosetta", "CrossOver 26.9")
    try cross("fex-preview-latest", dec11, "fex")
    try cross("rosetta-preview-latest", fx, "rosetta")
    try cross("rosetta-stable-latest", "26.10.0.5", "rosetta")
    try deploy("notproton-fex-rosetta-41428", dec11, "rosetta", "CrossOver 2026 12 11-ARM64 - Rosetta")
    try deploy("notproton-preview-41428", "27.0.0.41428", "rosetta", "CrossOver 2026 12 11-X86 - Rosetta")
    try cross("rosetta-preview-latest", dec11, "rosetta")
    let dec23 = "27.0.0.41531-fex"
    try deploy("notproton-fex-41531", dec23, "fex", "CrossOver 2026 12 23 - ARM64")
    try cross("fex-preview-latest", dec23, "fex")
    try cross("rosetta-preview-latest", dec11, "rosetta")
    try deploy("notproton-fex-rosetta-41531", dec23, "rosetta", "CrossOver 2026 12 23 - ARM64 - Rosetta")
    try deploy("notproton-preview-41531", "27.0.0.41531", "rosetta", "CrossOver 2026 12 23 - X86 - Rosetta")
    try cross("rosetta-preview-latest", dec23, "rosetta")
    try cross("fex-preview-" + fx, fx, "fex")
    try check(!files.fileExists(atPath: tools.appendingPathComponent("smm-proton-cx-fex-stable-latest").path), "stable FEX absent before deployment")
    try deploy("notproton-stable-fex", "27.1.0.5", "fex", "CrossOver 27.1 - FEX")
    let diagnostic = "runner: build \(fx) (CrossOver 2026 11 11-ARM64 - Rosetta) at /private/example\n"
    try write(diagnostic, gameB.appendingPathComponent("notproton-run.log"))
    let report = FEXCheck(game: DefaultState(root: gameB), support: support).report()
    try check(report.contains("CrossOver runner = \(fx) (CrossOver 2026 11 11-ARM64 - Rosetta)") && !report.contains("/private/example"), "report identifies the dispatched translator")
    let beforeSync = try Data(contentsOf: list)
    _ = try registration.sync {}
    try check(try Data(contentsOf: list) == beforeSync, "NotProton tool list untouched")
    try checkPanelInventory(registration.desired())
    try cross("fex-stable-latest", "27.1.0.5", "fex")
    try cross("fex-stable-27.1.0.5", "27.1.0.5", "fex")
    try cross("fex-preview-" + dec23, dec23, "fex")
    try cross("rosetta-preview-" + dec23, dec23, "rosetta")
    try cross("rosetta-preview-27.0.0.41531", "27.0.0.41531", "rosetta")
    try cross("fex-preview-" + dec11, dec11, "fex")
    try cross("rosetta-preview-" + dec11, dec11, "rosetta")
    try cross("rosetta-preview-27.0.0.41428", "27.0.0.41428", "rosetta")
    try cross("rosetta-preview-27.0.0.41303", "27.0.0.41303", "rosetta")
    let panelDir = tools.appendingPathComponent("smm-proton-cx-fex-preview-latest")
    try check(try String(contentsOf: panelDir.appendingPathComponent("build"), encoding: .utf8) == dec23 + "\n", "Latest panel metadata updated on sync")
    // Loss of the exact pin must fail closed, while the surviving Latest keeps its own family.
    // Remove every stock tool. The licensed deployments and their TSV remain.
    for entry in try files.contentsOfDirectory(at: upstreamTools, includingPropertiesForKeys: nil) where entry.lastPathComponent.hasPrefix("notproton") {
        try files.removeItem(at: entry)
    }
    let parkedApp = config.notProtonApp.deletingLastPathComponent().appendingPathComponent("Previous NotProton.app")
    try files.moveItem(at: config.notProtonApp, to: parkedApp)
    let receipts = CrossOverRelease.importReceipts(in: support)
    let groups = Dictionary(grouping: table.split(whereSeparator: \.isNewline), by: { String($0.split(separator: "\t")[1]) })
    for (id, rows) in groups { try write(rows.joined(separator: "\n") + "\n", receipts.appendingPathComponent(id + ".tsv")) }
    let before = try registration.desired()
    let steamFiles = ["Contents/Info.plist", "Contents/MacOS/notproton.dylib", "Contents/_CodeSignature/CodeResources"]
    let steamHashes = try steamFiles.map { try Release.digest(config.steamApp.appendingPathComponent($0)) }
    try files.removeItem(at: list)
    try check(try registration.afterCrossOverImport {} && before == registration.desired(), "private receipts publish all pins with no stock inventory, application or entries")
    try check(try steamHashes == steamFiles.map { try Release.digest(config.steamApp.appendingPathComponent($0)) }, "import does not replace or re-sign Steam")
    try check(!files.fileExists(atPath: list.path) && !files.fileExists(atPath: stockVdf.path), "no stock table or manifest created")
    try cross("fex-preview-" + fx, fx, "fex")
    try cross("rosetta-preview-" + fx, fx, "rosetta")
    let shipped = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/steam-provider/crossover-run")
    try CrossOverRelease.installLauncher(shipped, in: support)
    for flavor in ["fex", "rosetta"] {
        let result = try launch("smm-proton-cx-" + flavor + "-preview-" + fx, gameA, ["getcompatpath"])
        try check(result.0 == 0 && result.1 == gameA.path + "\n", "bundled CrossOver script resolves Default with just the deployment")
    }
    try CrossOverRelease.installLauncher(SteamProvider(config: config).payload.appendingPathComponent("crossover-run"), in: support)
    try files.moveItem(at: parkedApp, to: config.notProtonApp)
    try files.removeItem(at: support.appendingPathComponent("notproton/runners/crossover-" + fx + "/CrossOver/bin/wineserver-arm64"))
    try check(try launch("smm-proton-cx-fex-preview-" + fx, gameA).0 != 0, "missing pin cannot silently launch Rosetta or another FEX build")
    _ = try registration.sync {}
    try check(try launch("smm-proton-cx-fex-preview-" + fx, gameA).0 != 0, "unavailable pin keeps its Steam identity after sync")
    try cross("fex-preview-latest", dec23, "fex")
    let foreign = tools.appendingPathComponent("another-authors-tool/note")
    try write("mine", foreign)
    let extra = panelDir.appendingPathComponent("personal")
    try write("keep", extra)
    try check(rejects { _ = try registration.sync(remove: true) {} } && (try String(contentsOf: extra, encoding: .utf8)) == "keep", "user-edited choice kept")
    try files.removeItem(at: extra)
    _ = try registration.sync(remove: true) {}
    try check(!registration.enabled && !files.fileExists(atPath: panelDir.path) && (try String(contentsOf: foreign, encoding: .utf8)) == "mine", "scoped removal")
    try check(config.host == .notProton && !files.fileExists(atPath: config.tool.path), "previous launcher restored without re-registering legacy SMM")
    try check(try Data(contentsOf: config.steamApp.appendingPathComponent("Contents/Info.plist")) == previousPlist, "exact prior launcher restored")
    try original.write(to: list)
    print("PASS nine Steam choices, native dispatch, per-game pins and Latest, independent Preview dates and stable numeric versions, future stable FEX, panel refresh, old registration and scoped removal")
}

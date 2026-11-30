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
        for entry in entries where entry.engine != .hadron {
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
    try cross("fex-preview-" + fx, fx, "fex")
    try cross("rosetta-preview-" + fx, fx, "rosetta")
    try cross("rosetta-stable-" + stable, stable, "rosetta")
    let third = try stageNewHadron()
    try hadron(latest, gameB, third)
    try registration.afterHadronStage()
    try hadron(hadronPrefix + first, gameA, first)
    try hadron(hadronPrefix + third, gameB, third)
    try check(!files.fileExists(atPath: config.tool.path), "no global runtime entry")

    // Independent dates per translator. A numeric stable version never enters either preview family.
    let newer = "27.0.0.40900-fex"
    try deploy("notproton-new", newer, "fex", "CrossOver 2026 11 25-ARM64 - FEX")
    try deploy("notproton-x86", "27.0.0.41303", "rosetta", "CrossOver 2026 11 11-X86 - Rosetta")
    try deploy("notproton-stable10", "26.10.0.5", "rosetta", "CrossOver 26.10")
    try deploy("notproton-stable9", "26.9.0.90", "rosetta", "CrossOver 26.9")
    try cross("fex-preview-latest", newer, "fex")
    try cross("rosetta-preview-latest", fx, "rosetta")
    try cross("rosetta-stable-latest", "26.10.0.5", "rosetta")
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
    try cross("rosetta-preview-27.0.0.41303", "27.0.0.41303", "rosetta")
    let panelDir = tools.appendingPathComponent("smm-proton-cx-fex-preview-latest")
    try check(try String(contentsOf: panelDir.appendingPathComponent("build"), encoding: .utf8) == newer + "\n", "Latest panel metadata updated on sync")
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
    try cross("fex-preview-latest", newer, "fex")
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

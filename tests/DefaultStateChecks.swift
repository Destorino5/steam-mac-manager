import Darwin
import Foundation

func checkDefaultRecovery(in root: URL) throws {
    let library = root.appendingPathComponent("Recovery Library")
    let game = DefaultState(root: library.appendingPathComponent("steamapps/compatdata/3590560"))
    let checkFEX = FEXCheck(game: game, support: root.appendingPathComponent("Recovery Support"))
    func put(_ value: String, at url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
    }
    let build = "27.0.0.41303-fex", display = "CrossOver 2026 11 11-ARM64 - FEX"
    let record = game.root.appendingPathComponent("notproton-build")
    let log = game.root.appendingPathComponent("notproton-run.log")
    let held = game.root.appendingPathComponent("smm-hadron/pfx/save")
    let local = game.root.appendingPathComponent("pfx/save")
    let other = game.root.appendingPathComponent("third-party-setting")
    let template = game.root.deletingLastPathComponent().appendingPathComponent("notproton-template/crossover-\(build)-aarch64-unix")
    let reference = template.appendingPathComponent("pfx/" + FEXCheck.system32)
    let deployed = checkFEX.support.appendingPathComponent("notproton/runners/crossover-\(build)/CrossOver/lib/wine/aarch64-windows/" + FEXCheck.module)
    let variant = game.root.appendingPathComponent("notproton-variant")
    let system32 = checkFEX.target.deletingLastPathComponent()
    try put("\(build)\n\(display)\n", at: record)
    try put("notproton-fex-41303\t\(build)\tfex\t\(display)\n", at: checkFEX.support.appendingPathComponent("notproton/tools"))
    try put("=== notproton run Mon Nov 30 16:21:50 GMT 2026 ===\nSTEAM_COMPAT_DATA_PATH=\(game.root.path)\nprivate user arguments\n00ff:err:module:load_arm64ec_module could not load libarm64ecfex.dll, status c0000135\n=== helper exited status=53 ===\n=== game exited status=53, killing wine prefix ===\n=== session health: healthy after 1s ===\n", at: log)
    try put("default save", at: local); try put("managed save", at: held); try put("unrelated", at: other)
    let registryFile = game.root.appendingPathComponent("pfx/system.reg")
    let templateFile = template.appendingPathComponent("pfx/system.reg")
    func hive(_ amd64: String, _ x86: String) -> Data {
        let text = ["WINE REGISTRY Version 2", ";; All keys relative to \\Machine", "#arch=win64", "",
                    #"[Software\\Microsoft\\Wow64\\amd64] 1796033141"#, "#time=1da111100000000", "@=\"\(amd64)\"",
                    #"[Software\\Microsoft\\Wow64\\x86] 1796033141"#, "@=\"\(x86)\"", "",
                    #"[Software\\Game\\Options] 1796055040"#, #"@="libarm64ecfex.dll""#, #""unrelated"="saved""#].joined(separator: "\r\n")
        return Data(text.utf8) + Data([13, 10, 59, 255, 10])
    }
    let broken = hive("libarm64ecfex.dll", "libwow64fex.dll"), healthy = hive("xtajit64.dll", "xtajit.dll")
    try broken.write(to: registryFile)
    try files.createDirectory(at: templateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try broken.write(to: templateFile)
    try put("fixture", at: template.appendingPathComponent("ready"))
    try put("ntdll", at: reference.appendingPathComponent("ntdll.dll"))
    try put("ntdll", at: system32.appendingPathComponent("ntdll.dll"))
    var module = Data(repeating: 0, count: 88)
    module.replaceSubrange(0..<2, with: [0x4d, 0x5a])
    module[60] = 64
    module.replaceSubrange(64..<70, with: [0x50, 0x45, 0, 0, 0x41, 0xa6])
    module[87] = 0x20
    try module.write(to: reference.appendingPathComponent(FEXCheck.module))
    try files.createDirectory(at: deployed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try module.write(to: deployed)
    let report = checkFEX.report()
    try check(report.contains("Crossover FEX module = absent") && report.contains("Stock template FEX module = sha256:") && report.contains("game exited status=53") && report.contains("c0000135") && !report.contains(root.path) && !report.contains("private user") && !report.contains("healthy after"), "switch report recognises the supplied error and prints only selected fields")
    try put("alternate", at: variant)
    try check(rejects { _ = try checkFEX.repair() }, "custom variant blocked")
    try files.removeItem(at: variant)
    try put("different build", at: deployed)
    try check(rejects { _ = try checkFEX.repair() }, "mismatched source refused")
    try module.write(to: deployed)
    try files.createSymbolicLink(at: checkFEX.target, withDestinationURL: root.appendingPathComponent("missing"))
    try check(rejects { _ = try checkFEX.repair() }, "dangling destination protected")
    try files.removeItem(at: checkFEX.target)
    _ = try checkFEX.repair()
    try check(try Data(contentsOf: checkFEX.target) == module && rejects { _ = try checkFEX.repair() }, "only the missing file was restored")
    try check(try String(contentsOf: local) == "default save", "repair preserves local progress")
    // Recreate the Mac capture: both xtajit DLLs exist while the failed registry names the other pair.
    try files.removeItem(at: checkFEX.target)
    try healthy.write(to: templateFile)
    for cpu in FEXRegistry.CPU.allCases {
        try module.write(to: reference.appendingPathComponent(cpu.stock))
        try module.write(to: system32.appendingPathComponent(cpu.stock))
    }
    try check(checkFEX.report().contains("amd64=libarm64ecfex.dll (xtajit64.dll present)"), "report differentiates wrong selector from absent translator")
    let originalMode = try files.attributesOfItem(atPath: registryFile.path)[.posixPermissions] as? NSNumber
    guard case .settings(let backup) = try checkFEX.repair() else { throw ManagerError("expected two selector edits") }
    let backupBytes = try Data(contentsOf: backup), repairedBytes = try Data(contentsOf: registryFile)
    try check(backupBytes == broken && repairedBytes == healthy, "only unnamed values changed, original bytes retained including non-UTF8, other keys, CRLF and timestamps")
    try check(try files.attributesOfItem(atPath: registryFile.path)[.posixPermissions] as? NSNumber == originalMode, "registry permissions retained")
    guard case .alreadyMatches = try checkFEX.repair() else { throw ManagerError("repair must be idempotent") }
    try check(!files.fileExists(atPath: checkFEX.target.path), "the xtajit build never receives a DLL under the other name")
    let mixed = hive("libarm64ecfex.dll", "xtajit.dll")
    try mixed.write(to: registryFile)
    guard case .settings = try checkFEX.repair() else { throw ManagerError("one affected selector should be repairable") }
    try check(try Data(contentsOf: registryFile) == healthy, "one differing selector")
    for unsafe in [hive("user-emulator.dll", "libwow64fex.dll"), broken + Data(#"[Software\\Microsoft\\Wow64\\amd64] 12"#.utf8), Data("malformed".utf8)] {
        try unsafe.write(to: registryFile)
        try check(rejects { _ = try checkFEX.repair() } && (try? Data(contentsOf: registryFile)) == unsafe, "custom or ambiguous registry preserved")
    }
    try broken.write(to: registryFile)
    try put("modded DLL", at: system32.appendingPathComponent("xtajit64.dll"))
    try check(rejects { _ = try checkFEX.repair() } && (try? Data(contentsOf: registryFile)) == broken, "unexpected translator files preserved")
    try module.write(to: system32.appendingPathComponent("xtajit64.dll"))
    let mark = game.root.appendingPathComponent("pfx/.hadron-prefix-ready")
    try put("", at: mark)
    try check(rejects { _ = try checkFEX.repair() }, "Default occupied by Hadron is outside the repair")
    try files.removeItem(at: mark)
    let fd = open(game.root.appendingPathComponent(".notproton-prefix.lock").path, O_RDWR)
    guard fd >= 0 else { throw ManagerError("missing lock fixture") }
    defer { close(fd) }
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0 && rejects { _ = try game.startFresh() }, "upstream lock held")
    flock(fd, LOCK_UN)
    // Use the installed, signed entry point and the same path shape Steam supplies.
    // The fixture runner writes the observed alternate pair on exit. It accepts a
    // subsequent launch only when the actual native wrapper has repaired the hive.
    let tools = checkFEX.support.appendingPathComponent("Steam/compatibilitytools.d")
    let sourceID = "notproton-fex-41303"
    let stock = tools.appendingPathComponent(sourceID)
    try put(build + "\n", at: stock.appendingPathComponent("build"))
    try put("fex\n", at: stock.appendingPathComponent("flavor"))
    let stockRun = stock.appendingPathComponent("run")
    try put("""
    #!/bin/sh
    if [ "$1" = getcompatpath ]; then printf '%s\\n' "$STEAM_COMPAT_DATA_PATH"; exit 0; fi
    [ "$2" = "two 'quoted' words" ] && [ "$3" = "" ] && [ "$FEX_OPTION" = "value with spaces" ] || exit 61
    if [ "$FEX_MODEL" = 1 ]; then
        cmp -s "$STEAM_COMPAT_DATA_PATH/pfx/system.reg" "$FEX_HEALTHY" || exit 53
        cp "$FEX_CLOSED" "$STEAM_COMPAT_DATA_PATH/pfx/system.reg" || exit 62
    fi
    exit 37
    """, at: stockRun)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stockRun.path)
    let stockBytes = try Data(contentsOf: stockRun)
    let receiptTable = checkFEX.support.appendingPathComponent("notproton/tools")
    let tableBytes = try Data(contentsOf: receiptTable)
    let binary = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/fex-runner")
    let cx = checkFEX.support.appendingPathComponent("notproton/runners/crossover-" + build + "/CrossOver")
    for name in ["lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine", "bin/wineserver-arm64"] {
        let program = cx.appendingPathComponent(name)
        try put("fixture", at: program)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }
    let resources = root.appendingPathComponent("recovery-resources")
    try files.copyItem(at: URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("Resources/adapter"), to: resources)
    let config = Integration(support: checkFEX.support, resources: resources, steamApp: root.appendingPathComponent("Recovery Steam.app"),
                             notProtonApp: root.appendingPathComponent("Missing NotProton.app"), hadronApp: root.appendingPathComponent("Missing Hadron.app"))
    try testSteamLauncher(config, runner: String(decoding: stockBytes, as: UTF8.self))
    let integration = SteamChoiceRegistration(config: config, binary: binary)
    _ = try integration.sync(installProvider: true) {}
    let entryDir = integration.tools.appendingPathComponent("smm-proton-cx-fex-preview-" + build)
    let reset = root.appendingPathComponent("shutdown.reg")
    try broken.write(to: reset)
    func launch(_ verb: String, model: Bool = true, environment: [String:String] = [:]) throws -> (Int32, String) {
        let proc = Process(), pipe = Pipe()
        proc.executableURL = entryDir.appendingPathComponent("run")
        proc.arguments = [verb, "two 'quoted' words", ""]
        proc.standardOutput = pipe
        proc.environment = ProcessInfo.processInfo.environment.merging(
            ["STEAM_COMPAT_DATA_PATH": game.root.path, "STEAM_COMPAT_APP_ID": game.id, "FEX_OPTION": "value with spaces",
             "FEX_CLOSED": reset.path, "FEX_HEALTHY": templateFile.path, "FEX_MODEL": model ? "1" : "0"], uniquingKeysWith: { _, v in v })
            .merging(environment, uniquingKeysWith: { _, v in v })
        try proc.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, String(decoding: output, as: UTF8.self))
    }
    try check(try launch("getcompatpath").1 == game.root.path + "\n" && Data(contentsOf: registryFile) == broken, "Steam Cloud path query is read-only and delegates to the stock tool")
    for verb in ["run", "waitforexitandrun", "waitforexitandrun"] {
        try check(try launch(verb).0 == 37 && Data(contentsOf: registryFile) == broken, "first installer, game and subsequent game each see the healthy registry and propagate the stock exit status")
    }
    let boundedBackup = game.archiveRoot.appendingPathComponent("FEX-preflight/system.reg")
    try check(try Data(contentsOf: boundedBackup) == broken && String(contentsOf: local) == "default save" && String(contentsOf: held) == "managed save", "automatic repair preserves both saves and a bounded backup")
    try check(checkFEX.report().contains("FEX preflight waitforexitandrun = repaired"), "switch report exposes the preflight for the game")
    try healthy.write(to: registryFile)
    try check(try launch("run", model: false).0 == 37 && checkFEX.report().contains("FEX preflight run = matched"), "matching selectors are left alone")
    try broken.write(to: registryFile)
    try check(try launch("run", model: false, environment: ["NOTPROTON_RUNNER_VARIANT": "custom"]).0 == 37 && Data(contentsOf: registryFile) == broken, "requested variant bypasses automatic edits")
    let crossArch = checkFEX.support.appendingPathComponent("notproton/runners/crossover-\(build)/CrossOver/lib/apple_crossarchitecture/wine/aarch64-windows/libcrossarchitecture.dll")
    try put("runtime chooses its emulator", at: crossArch)
    try check(try launch("run", model: false).0 == 37 && Data(contentsOf: registryFile) == broken, "CrossArch-capable builds keep their translator choice")
    try files.removeItem(at: crossArch)
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0, "hold the stock prep lock")
    try check(try launch("run", model: false).0 == 37 && Data(contentsOf: registryFile) == broken && checkFEX.report().contains("FEX preflight run = deferred"), "busy prefix defers and still forwards the launch")
    flock(fd, LOCK_UN)
    let extra = entryDir.appendingPathComponent("user-file")
    try put("saved", at: extra)
    try check(rejects { _ = try integration.sync(remove: true) {} } && rejects { _ = try integration.sync {} }, "foreign changes survive registration/removal")
    try files.removeItem(at: extra)
    _ = try integration.sync(remove: true) {}
    try check(try Data(contentsOf: stockRun) == stockBytes && Data(contentsOf: receiptTable) == tableBytes && !files.fileExists(atPath: entryDir.path), "removal preserves the stock runner, stock tool list and prefixes")
    let archive = try game.startFresh()
    try check(try game.archive(at: archive).phase == .archived && !files.fileExists(atPath: record.path) && !files.fileExists(atPath: local.path) && !files.fileExists(atPath: log.path), "fresh Default includes game prefix and NotProton metadata")
    try check(try String(contentsOf: held) == "managed save" && String(contentsOf: other) == "unrelated" && String(contentsOf: archive.appendingPathComponent("notproton-run.log")).contains("c0000135"), "Hadron, foreign files and failure evidence survive")
    try check(checkFEX.report(archive: archive).contains("Archived Crossover translator settings = amd64=libarm64ecfex.dll"), "archived broken state visible without restoring it")
    try check(GamePrefix.list(in: library).contains(where: { $0.archivePhase == .archived }), "archive accessible without Default")
    try put("new save", at: local)
    try check(rejects { try game.resumeOrRestore(archive) }, "restore cannot overwrite a fresh prefix")
    let second = try game.startFresh()
    try game.resumeOrRestore(archive)
    try check(try String(contentsOf: local) == "default save" && String(contentsOf: second.appendingPathComponent("pfx/save")) == "new save", "both generations recoverable")
    // Simulate the app stopping after the prefix moved and before its metadata moved.
    let interrupted = try game.startFresh()
    var partial = try game.archive(at: interrupted)
    partial.phase = .archiving; try partial.save(in: interrupted)
    try DefaultState.move(interrupted.appendingPathComponent("notproton-build"), to: record)
    try check(rejects { _ = try game.startFresh() }, "overlapping archive refused")
    try put("other copy", at: interrupted.appendingPathComponent("notproton-build"))
    try check(rejects { try game.resumeOrRestore(interrupted) }, "conflicting files both kept")
    try files.removeItem(at: interrupted.appendingPathComponent("notproton-build"))
    try game.resumeOrRestore(interrupted)
    partial.phase = .restoring; try partial.save(in: interrupted)
    try DefaultState.move(interrupted.appendingPathComponent("notproton-build"), to: record)
    try game.resumeOrRestore(interrupted)
    try check(try String(contentsOf: local) == "default save" && String(contentsOf: held) == "managed save", "interrupted archive and restore can resume")
    try files.removeItem(at: log); try files.createSymbolicLink(at: log, withDestinationURL: other)
    try check(rejects { _ = try game.startFresh() } && files.fileExists(atPath: local.path), "unexpected sidecar symlink blocks the whole plan before a move")
    let moved = root.appendingPathComponent("offline game folder")
    try files.moveItem(at: game.root, to: moved)
    try check(GamePrefix.list(in: library).contains(where: { $0.url.standardizedFileURL.path == second.standardizedFileURL.path }), "archive discoverable after the entire app-ID folder was removed")
    try game.resumeOrRestore(second)
    try check(try String(contentsOf: local) == "new save" && String(contentsOf: moved.appendingPathComponent("pfx/save")) == "default save", "archive can restore a missing game folder")
    print("PASS FEX failure recognition, exact local repair, archive and restore, duplicate state, interruption and locks")
}

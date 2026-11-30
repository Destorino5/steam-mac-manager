import Foundation
import Darwin

func checkHadronVersions(in root: URL) throws {
    let base = root.appendingPathComponent("runtime-update")
    let resources = base.appendingPathComponent("resources")
    try files.createDirectory(at: base, withIntermediateDirectories: true)
    try files.copyItem(at: URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("Resources/adapter"), to: resources)
    let helper = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/hadron-entry")
    try files.copyItem(at: helper, to: resources.appendingPathComponent("hadron-entry"))
    let config = Integration(support: base.appendingPathComponent("Library/Application Support"), resources: resources,
                             steamApp: base.appendingPathComponent("Steam.app"), notProtonApp: base.appendingPathComponent("NotProton.app"),
                             hadronApp: base.appendingPathComponent("Hadron.app"))
    let versions = HadronVersions(config: config)
    func put(_ bytes: Data, _ url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
    }
    func write(_ text: String, _ url: URL) throws { try put(Data(text.utf8), url) }
    func executable(_ text: String, _ url: URL) throws {
        try write(text, url)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let bridge = config.support.appendingPathComponent("Hadron/valve/bridge")
    let dlls = ["steamclient.dll", "steamclient64.dll", "tier0_s64.dll", "vstdlib_s64.dll"]
    for name in dlls { try write("bridge", bridge.appendingPathComponent(name)) }
    let digest = try Release.digest(bridge.appendingPathComponent(dlls[0])).dropFirst(7)
    func app(_ url: URL, version: String, id: String) throws {
        let metadata = ["CFBundleIdentifier": "com.broyojo.hadron", "CFBundleName": "Hadron",
                        "CFBundlePackageType": "APPL", "CFBundleExecutable": "Hadron",
                        "CFBundleVersion": "1", "CFBundleShortVersionString": version]
        try put(PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0),
                url.appendingPathComponent("Contents/Info.plist"))
        try write("release resource", url.appendingPathComponent("Contents/Resources/sealed.txt"))
        let binary = url.appendingPathComponent("Contents/MacOS/Hadron")
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: helper, to: binary)
        let run = url.appendingPathComponent("Contents/SharedSupport/runtime")
        try write(version + "\n", run.appendingPathComponent("VERSION"))
        try write(id + "\n", run.appendingPathComponent("BUILD-ID"))
        for name in ["dist/bin/wine", "dist/bin/wineserver"] { try executable("#!/bin/sh\nexit 0\n", run.appendingPathComponent(name)) }
        try executable("""
        #!/bin/sh
        set -eu
        [ "$HADRON_RUNTIME_CHOSEN" = 1 ]
        [ "$(cat "$HADRON_SUPPORT/valve/bridge/steamclient.dll")" = bridge ]
        [ "$(cat "$HADRON_SUPPORT/games.conf")" = settings ]
        printf '%s\\n' "\(id)" "$@" > "$STEAM_COMPAT_DATA_PATH/actual-launch"
        if [ "$2" = hold ]; then
            touch "$STEAM_COMPAT_DATA_PATH/held"
            while [ ! -f "$STEAM_COMPAT_DATA_PATH/continue" ]; do sleep 0.1; done
        fi
        exit 23
        """ + "\n", run.appendingPathComponent("scripts/steam-run"))
        try write(dlls.map { "file \($0) fixture \($0) \(digest)" }.joined(separator: "\n"), run.appendingPathComponent("steam/valve-packages.manifest"))
        try executable("""
        #!/bin/sh
        set -eu
        [ "$1" = --install ]
        mkdir -p "$BRIDGE_DIR"
        for file in steamclient.dll steamclient64.dll tier0_s64.dll vstdlib_s64.dll; do
            printf bridge > "$BRIDGE_DIR/$file"
        done
        """ + "\n", run.appendingPathComponent("steam/fetch-valve.sh"))
        try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", url.path])
    }
    let installed = config.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
    try put(image(7), installed)
    try put(image(7), config.notProtonApp.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib"))
    try put(PropertyListSerialization.data(fromPropertyList: ["LSEnvironment": ["DYLD_INSERT_LIBRARIES": installed.path]], format: .xml, options: 0),
            config.steamApp.appendingPathComponent("Contents/Info.plist"))
    let a = "0.4.0-000000aa", b = "0.4.1-000000bb", c = "0.4.2-000000cc"
    let second = base.appendingPathComponent("B/Hadron.app"), third = base.appendingPathComponent("C/Hadron.app")
    try app(config.hadronApp, version: "0.4.0", id: a)
    try app(second, version: "0.4.1", id: b)
    try app(third, version: "0.4.2", id: c)
    try config.install {}
    let pointer = config.tool.appendingPathComponent("runtime-path")
    let original = try Data(contentsOf: pointer)
    let steam = config.support.appendingPathComponent("Steam")
    let game = steam.appendingPathComponent("steamapps/compatdata/2420510")
    let inputs = [config.support.appendingPathComponent("notproton/tools"), steam.appendingPathComponent("config/config.vdf"),
                  steam.appendingPathComponent("steamapps/appmanifest_999.acf"), game.appendingPathComponent("pfx/save"),
                  game.appendingPathComponent("smm-hadron/pfx/save")]
    for f in inputs { try write("preserved", f) }
    try write("settings", config.support.appendingPathComponent("Hadron/games.conf"))
    try check(try versions.stageApp(second, version: "0.4.1").id == b, "stage B")
    try check(try versions.stageApp(second, version: "0.4.1").id == b, "repeat staged package")
    try check(try Data(contentsOf: pointer) == original, "staging does not change the live app registration")
    try check(rejects { try versions.activate(b) { throw ManagerError("Steam running") } }, "a live Steam session blocks switching")
    try check(rejects { _ = try versions.stageApp(second, version: "0.4.2") }, "wrong package version rejected")
    try check(rejects { try versions.activate("../bogus") {} }, "reject invalid selection")
    try versions.activate(b) {}
    try check(try versions.selection().current == b && versions.selection().previous == a, "capture the legacy app before activation")
    try config.install {}
    try check(try versions.selection().current == b && versions.selection().previous == a, "refresh preserves selection and rollback")
    let managed = game.appendingPathComponent("smm-hadron")
    func launch(_ value: String) throws -> Process {
        let proc = Process()
        proc.executableURL = config.tool.appendingPathComponent("run")
        proc.arguments = ["waitforexitandrun", value, "two words"]
        proc.environment = ProcessInfo.processInfo.environment.merging(["STEAM_COMPAT_DATA_PATH": game.path]) { _, new in new }
        try proc.run()
        return proc
    }
    let process = try launch("hold")
    defer { if process.isRunning { process.terminate() } }
    for _ in 0..<100 where !files.fileExists(atPath: managed.appendingPathComponent("held").path) { usleep(50000) }
    try check(files.fileExists(atPath: managed.appendingPathComponent("held").path), "registered Steam entry reached selected upstream B")
    _ = try versions.stageApp(third, version: "0.4.2")
    try check(rejects { try versions.activate(a, rollback: true) {} }, "live game lock blocks rollback even if Steam is closed")
    try write("", managed.appendingPathComponent("continue"))
    process.waitUntilExit()
    try check(process.terminationStatus == 23, "child status forwarded")
    try check(try String(contentsOf: managed.appendingPathComponent("actual-launch")) == "\(b)\nwaitforexitandrun\nhold\ntwo words\n", "build, verb and argument boundaries reached the selected code")
    let stagedC = versions.builds.appendingPathComponent(c)
    try write("tampered", stagedC.appendingPathComponent("Hadron.app/Contents/Resources/sealed.txt"))
    try check(rejects { try versions.activate(c) {} }, "corrupt staged app blocked before pointer update")
    try check(try versions.selection().current == b, "failed activation kept working B")
    try check(rejects { _ = try versions.stageApp(third, version: "0.4.2") { throw ManagerError("Steam running") } }, "repair requires an idle machine")
    _ = try versions.stageApp(third, version: "0.4.2") {}
    try check(try versions.staged().contains(where: { $0.id == c }), "a damaged staged build can be repaired from verified media")
    try check(try files.contentsOfDirectory(atPath: versions.builds.path).contains(where: { $0.hasPrefix(".recovered-" + c) }), "repair kept the former copy")
    try write("damaged Valve file", stagedC.appendingPathComponent("Support/valve/bridge/steamclient.dll"))
    try check(rejects { try versions.activate(c) {} }, "a changed retained Valve bridge blocks an offline activation")
    _ = try versions.stageApp(third, version: "0.4.2") {}
    try files.removeItem(at: config.hadronApp)
    try files.removeItem(at: bridge)
    try config.install { throw ManagerError("Selected builds must refresh without the upstream app or a network fetch") }
    try versions.activate(a, rollback: true) {}
    let reverted = try launch("offline")
    reverted.waitUntilExit()
    try check(reverted.terminationStatus == 23 && (try? String(contentsOf: managed.appendingPathComponent("actual-launch")))?.hasPrefix(a + "\n") == true, "offline rollback reached original runtime without the installed app or shared Valve cache")
    try check(try versions.selection().previous == b, "rollback retains B for a return")
    try check(FEXCheck(game: DefaultState(root: game), support: config.support).report().contains("Last managed Hadron launch = \(a) (waitforexitandrun)"), "actual invocation build appears in the report")
    for f in inputs { try check(try String(contentsOf: f) == "preserved", "unrelated state survived: \(f.lastPathComponent)") }
    let cached = base.appendingPathComponent("cached"), temp = base.appendingPathComponent("partial")
    try write("bad cached package", cached); try write("incomplete", temp)
    try check(rejects { try Release.publishDownload(temp, to: cached, digest: "sha256:wrong") }, "interrupted download cannot publish")
    try check(try String(contentsOf: cached) == "bad cached package", "prior cached bytes preserved on failure")
    try write("complete", temp); let hash = try Release.digest(temp)
    try Release.publishDownload(temp, to: cached, digest: hash)
    try check(try Release.digest(cached) == hash, "new verified download recovers a corrupted cache")
    try files.moveItem(at: stagedC, to: base.appendingPathComponent("earlier-stage-C"))
    try checkSteamChoices(config: config, first: a, second: b) {
        let newer = base.appendingPathComponent("D/Hadron.app")
        try app(newer, version: "0.4.10", id: "0.4.10-000000dd")
        let id = try versions.stageApp(newer, version: "0.4.10").id
        _ = try versions.stageApp(third, version: "0.4.2")
        try check(try HadronVersions.launchDirectory(in: config.support, pin: nil).lastPathComponent == "0.4.10-000000dd", "0.4.10 stays Latest after staging 0.4.2")
        return id
    }
    print("PASS Hadron stage during play, legacy capture, real Steam entry dispatch, offline rollback, corrupt inputs and preserved Steam data")
}

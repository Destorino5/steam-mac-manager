import Foundation

func testSteamLauncher(_ config: Integration, prior: Bool = false, runner: String? = nil) throws {
    let disk = URL(fileURLWithPath: files.currentDirectoryPath)
    let resources = SteamProvider(config: config).payload
    if try DefaultState.type(resources) == nil {
        try files.copyItem(at: disk.appendingPathComponent(".build/steam-provider"), to: resources)
    }
    if let runner { try Data(runner.utf8).write(to: resources.appendingPathComponent("crossover-run")) }
    let executable = config.steamApp.appendingPathComponent("Contents/MacOS/steam_osx")
    try files.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: disk.appendingPathComponent(".build/hadron-entry"), to: executable)
    var env = ["USER_SETTING": "kept"]
    if prior {
        let deployed = config.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
        if try DefaultState.type(deployed) != nil { try files.removeItem(at: deployed) }
        let source = config.notProtonApp.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib")
        try files.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        if try DefaultState.type(source) != nil { try files.removeItem(at: source) }
        for url in [deployed, source] { try files.copyItem(at: resources.appendingPathComponent("notproton.dylib"), to: url) }
        env["DYLD_INSERT_LIBRARIES"] = deployed.path
    }
    let info: [String: Any] = ["CFBundleIdentifier": "com.valvesoftware.steam", "CFBundleName": "Steam",
        "CFBundlePackageType": "APPL", "CFBundleExecutable": "steam_osx", "CFBundleVersion": "999", "LSEnvironment": env]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: config.steamApp.appendingPathComponent("Contents/Info.plist"), options: .atomic)
    try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", config.steamApp.path])
}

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

// Exercise setup and restoration against a verified copy from Valve's installer.
// No Steam login or live application is used on hosted runners.
func testValveLauncher(_ root: URL) throws {
    let disk = URL(fileURLWithPath: files.currentDirectoryPath)
    let source = disk.appendingPathComponent(".build/Valve-Steam.app")
    let config = Integration(support: root.appendingPathComponent("Application Support"),
        resources: root.appendingPathComponent("resources"), steamApp: root.appendingPathComponent("Steam.app"),
        notProtonApp: root.appendingPathComponent("absent NotProton.app"), hadronApp: root.appendingPathComponent("absent Hadron.app"))
    try files.createDirectory(at: config.resources, withIntermediateDirectories: true)
    try files.copyItem(at: disk.appendingPathComponent(".build/steam-provider"), to: SteamProvider(config: config).payload)
    try runProcess("/usr/bin/ditto", [source.path, config.steamApp.path])
    let provider = SteamProvider(config: config)
    try provider.install {}
    guard config.host == .manager else { throw ManagerError("Valve launcher failed to recognize SMM.") }
    try provider.install {}
    // Reproduce an upstream takeover both when its installer preserves our receipt
    // and when it replaces the whole launcher bundle and removes that receipt.
    let installedReceipt = config.steamApp.appendingPathComponent("Contents/Resources/SMM-Integration.json")
    let firstBackup = try JSONDecoder().decode(SteamProvider.Record.self, from: Data(contentsOf: installedReceipt)).backup
    for retainsReceipt in [true, false] {
        let liveLib = config.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
        let stockLib = config.notProtonApp.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib")
        if try DefaultState.type(stockLib) == nil {
            try files.createDirectory(at: stockLib.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Host detection deliberately fingerprints the arm64 slice, even when
            // the test executable runs on an Intel build runner.
            let stub = root.appendingPathComponent("stock-provider.c")
            try Data("int smm_stock_provider_fixture(void) { return 0; }\n".utf8).write(to: stub)
            try runProcess("/usr/bin/xcrun", ["clang", "-arch", "arm64", "-dynamiclib", stub.path, "-o", stockLib.path])
            try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", stockLib.path])
        }
        try files.removeItem(at: liveLib)
        try files.copyItem(at: stockLib, to: liveLib)
        let infoURL = config.steamApp.appendingPathComponent("Contents/Info.plist")
        var info = plist(infoURL)
        info["LSEnvironment"] = ["DYLD_INSERT_LIBRARIES": liveLib.path]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoURL, options: .atomic)
        if !retainsReceipt { try files.removeItem(at: installedReceipt) }
        try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", config.steamApp.path])
        guard config.host == .notProton else { throw ManagerError("Fixture did not replace the SMM host.") }
        try provider.install {}
        let recovered = try JSONDecoder().decode(SteamProvider.Record.self, from: Data(contentsOf: installedReceipt))
        guard config.host == .manager, recovered.backup == firstBackup else { throw ManagerError("Provider takeover recovery lost the original backup.") }
    }
    try provider.restore {}
    guard config.host == .absent else { throw ManagerError("The clean launcher was not restored.") }
    try runProcess("/usr/bin/codesign", ["--verify", "--strict", config.steamApp.path])
    for file in ["Contents/Info.plist", "Contents/MacOS/steam_osx", "Contents/_CodeSignature/CodeResources"] {
        guard try Release.digest(source.appendingPathComponent(file)) == Release.digest(config.steamApp.appendingPathComponent(file)) else {
            throw ManagerError("Restoring the Valve launcher changed " + file)
        }
    }
    print("PASS installed, resynced and restored a Valve-signed Steam launcher without NotProton or CrossOver")
}

import Foundation

func check(_ ok: Bool, _ expectation: String) throws {
    if !ok { throw ManagerError("FAILED — \(expectation)") }
}
func rejects(_ action: () throws -> Void) -> Bool { do { try action(); return false } catch { return true } }

#if SMM_CHECK_LOCAL_SAVES
@main struct SaveCheckRunner {
    static func main() throws {
        let root = files.temporaryDirectory.appendingPathComponent("smm-save-checks-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        try checkHoloCureSaves(in: root)
        try checkLocalSaveSharing(in: root)
        print("PASS HoloCure CrossOver 50 / Hadron 20, both Cloud roots, backup and return switch")
    }
}
#else
func image(_ fill: UInt8) -> Data {
    var bytes = Data()
    for var n: UInt32 in [0xfeedfacf, 0x0100000c, 0, 6, 1, 24, 0, 0, 0x1b, 24] {
        withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
    }
    bytes.append(Data(repeating: fill, count: 16))
    return bytes
}

@main struct CoreChecks {
    static func main() async throws {
        try await checkNotProtonUpdates()
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }

        func write(_ bytes: Data, _ url: URL) throws {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        func string(_ s: String, _ url: URL) throws { try write(Data(s.utf8), url) }
        let config = Integration(support: root.appendingPathComponent("Application Support"),
                                 resources: URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("Resources/adapter"),
                                 steamApp: root.appendingPathComponent("Steam.app"), notProtonApp: root.appendingPathComponent("NotProton.app"),
                                 hadronApp: root.appendingPathComponent("Hadron.app"))
        let installed = config.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
        let toolList = config.support.appendingPathComponent("notproton/tools")
        let stock = config.support.appendingPathComponent("Steam/compatibilitytools.d/notproton/run")
        let settings = "notproton-fex\tbuild\tfex\tCrossOver Preview FEX\nnotproton-26.3\tbuild2\trosetta\tCrossOver Rosetta\n"
        try string(settings, toolList)
        try string("original", stock)
        try check(config.host == .absent, "clean Steam")
        let np = image(1), hadron = image(2)
        try write(np, config.notProtonApp.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib"))
        try write(hadron, config.runtime.appendingPathComponent("steam/notproton.dylib"))
        try write(hadron, installed)
        let info = try PropertyListSerialization.data(fromPropertyList: ["LSEnvironment": ["DYLD_INSERT_LIBRARIES": installed.path]], format: .binary, options: 0)
        try write(info, config.steamApp.appendingPathComponent("Contents/Info.plist"))
        try check(config.host == .hadron && rejects { try config.install {} }, "Hadron-last detection and refusal to register before handover")
        try write(np, installed)
        try check(config.host == .notProton, "matching host build")
        try check(armUUID(Data(np.prefix(32))) == nil, "malformed Mach-O rejected")
        // A fat arm64 image is common in distribution bundles.
        var fat = Data()
        for number: UInt32 in [0xcafebabe, 1, 0x0100000c, 0, 28, UInt32(np.count), 0] {
            var big = number.bigEndian
            withUnsafeBytes(of: &big) { fat.append(contentsOf: $0) }
        }
        fat.append(np)
        try check(armUUID(fat) == armUUID(np), "universal and thin files identify the same arm64 hook")
        let runner = config.runtime.appendingPathComponent("scripts/steam-run")
        try string("#!/bin/sh\nexit 0\n", runner)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runner.path)
        try check(rejects { try config.install { throw ManagerError("fixture download failure") } }, "setup failure")
        try check(!files.fileExists(atPath: config.tool.path) && !files.fileExists(atPath: config.plugin.path), "no partial tool on preparation failure")
        try config.install {}
        try config.install {}
        try check(config.launches == ["CrossOver Preview FEX", "CrossOver Rosetta"], "all listed CrossOver options preserved")
        let state = try config.validateOwnedFiles()
        try check(state.tool && state.plugin && files.isExecutableFile(atPath: config.tool.appendingPathComponent("run").path), "idempotent install")
        try string("someone else's change", config.plugin)
        try check(rejects { try config.install {} } && rejects { try config.remove() }, "foreign descriptor preserved on install and removal")
        try files.removeItem(at: config.plugin)
        try config.install {}
        try string("unrelated", config.tool.appendingPathComponent("personal"))
        try check(rejects { try config.remove() }, "unexpected file blocks removal")
        try files.removeItem(at: config.tool.appendingPathComponent("personal"))
        try config.remove()
        try config.remove()
        try check(try String(contentsOf: stock, encoding: .utf8) == "original", "stock tool untouched")
        try check(try String(contentsOf: toolList, encoding: .utf8) == settings, "tool list byte-identical after removal")
        try files.createSymbolicLink(at: config.plugin, withDestinationURL: stock)
        try check(rejects { try config.install {} } && rejects { try config.remove() }, "foreign symlink preserved")

        let required = ["steamclient.dll", "steamclient64.dll", "tier0_s64.dll", "vstdlib_s64.dll"]
        let bridge = config.support.appendingPathComponent("Hadron/valve/bridge")
        let sample = root.appendingPathComponent("dll-fixture")
        try string("fixture", sample)
        let checksum = try Release.digest(sample).dropFirst(7)
        let manifest = required.map { "file \($0) package \($0) \(checksum)" }.joined(separator: "\n")
        try string(manifest, config.runtime.appendingPathComponent("steam/valve-packages.manifest"))
        let fetch = config.runtime.appendingPathComponent("steam/fetch-valve.sh")
        try string("set -eu\nmkdir -p \"$BRIDGE_DIR\"\nfor dll in \(required.joined(separator: " ")); do printf fixture > \"$BRIDGE_DIR/$dll\"; done\n", fetch)
        try config.prepareBridge()
        try string("corrupted", bridge.appendingPathComponent(required[0]))
        try config.prepareBridge()
        try check(try String(contentsOf: bridge.appendingPathComponent(required[0])) == "fixture", "damaged Valve payload recovered")
        try files.removeItem(at: fetch)
        try config.prepareBridge() // Verified cached files need no download.

        let steam = root.appendingPathComponent("Steam")
        let external = root.appendingPathComponent("External Library")
        try string("\"libraryfolders\" { \"0\" { \"path\" \"\(steam.path)\" } \"1\" { \"path\" \"\(external.path)\" } }", steam.appendingPathComponent("steamapps/libraryfolders.vdf"))
        for x in ["pfx", "smm-hadron/pfx"] {
            try string("save \(x)", external.appendingPathComponent("steamapps/compatdata/42/\(x)/save"))
        }
        try check(GamePrefix.libraries(in: steam).map(\.path) == [steam.path, external.path], "external library discovery")
        let prefixes = GamePrefix.list(in: external)
        try check(prefixes.map(\.label) == ["Crossover", "Hadron (managed)"], "prefix enumeration")
        let backup = try prefixes[1].backup(to: root)
        try check(try String(contentsOf: backup.appendingPathComponent("save"), encoding: .utf8) == "save smm-hadron/pfx", "backup contents")
        try check(rejects { _ = try prefixes[0].backup(to: prefixes[0].url) }, "recursive backup refused")

        try checkDefaultRecovery(in: root)
        try checkHoloCureSaves(in: root)
        try checkLocalSaveSharing(in: root)
        try checkHadronVersions(in: root)
        try testValveLauncher(root.appendingPathComponent("valve-launcher"))

        for engine in Engine.allCases {
            let name = engine.package(version: "1.2.3")
            let asset = Release.Asset(name: name, browser_download_url: URL(string: "https://github.com/\(engine.repository)/releases/download/v1.2.3/\(name)")!, digest: "sha256:" + String(repeating: "0", count: 64))
            try check(try Release(tag_name: "v1.2.3", assets: [asset]).package(for: engine).name == name, "correct upstream asset")
            try check(rejects { _ = try Release(tag_name: "../1", assets: [asset]).package(for: engine) }, "invalid release path refused")
        }
        let empty = root.appendingPathComponent("empty")
        try write(Data(), empty)
        try check(try Release.digest(empty) == "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "published SHA-256 calculation")
        print("PASS host handover, registration, rollback, collision handling, CrossOver enumeration, external prefixes, backup and catalog")
    }
}
#endif

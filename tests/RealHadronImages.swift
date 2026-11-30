import Foundation

@main struct RealHadronImages {
    static func main() async throws {
        let root = files.temporaryDirectory.appendingPathComponent("smm-official-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let disk = URL(fileURLWithPath: files.currentDirectoryPath)
        let resources = root.appendingPathComponent("adapter")
        try files.copyItem(at: disk.appendingPathComponent("Resources/adapter"), to: resources)
        try files.copyItem(at: disk.appendingPathComponent(".build/hadron-entry"), to: resources.appendingPathComponent("hadron-entry"))
        let steam = root.appendingPathComponent("Fixture Steam.app"), np = root.appendingPathComponent("Fixture NotProton.app")
        let config = Integration(support: root, resources: resources, steamApp: steam, notProtonApp: np,
                                 hadronApp: root.appendingPathComponent("Hadron.app"))
        let versions = HadronVersions(config: config)
        var staged = [String: HadronBuild]()
        for version in ["0.4.1", "0.4.0"] {
            let data = try Data(contentsOf: disk.appendingPathComponent(".build/hadron-\(version).json"))
            let release = try JSONDecoder().decode(Release.self, from: data)
            let asset = try release.package(for: .hadron)
            guard release.version == version else { throw ManagerError("Unexpected official tag.") }
            let image = try await release.download(.hadron, into: root.appendingPathComponent("Downloads"))
            let build = try versions.stageImage(image, release: release)
            staged[version] = build
            print("PASS official Hadron \(build.id), disk image \(asset.digest ?? ""), verified staged app and Valve files")
        }
        guard try Set(versions.staged().map(\.version)) == ["0.4.0", "0.4.1"] else { throw ManagerError("Missing real release after staging.") }
        // Real staged applications, real manager registration and pointer; the Steam host is a fixture.
        guard let first = staged["0.4.0"]?.id, let second = staged["0.4.1"]?.id else { throw ManagerError("Missing build ID.") }
        let original = versions.builds.appendingPathComponent(first + "/Hadron.app")
        let registered = Integration(support: root, resources: resources, steamApp: steam, notProtonApp: np, hadronApp: original)
        let hook = original.appendingPathComponent("Contents/SharedSupport/runtime/steam/notproton.dylib")
        let installed = steam.appendingPathComponent("Contents/MacOS/notproton.dylib")
        let provider = np.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib")
        for target in [installed, provider] {
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: hook, to: target)
        }
        try PropertyListSerialization.data(fromPropertyList: ["LSEnvironment": ["DYLD_INSERT_LIBRARIES": installed.path]],
                                           format: .xml, options: 0).write(to: steam.appendingPathComponent("Contents/Info.plist"))
        let managed = HadronVersions(config: registered)
        try registered.install {}
        try managed.activate(second) {}
        guard try managed.selection().current == second, try managed.selection().previous == first else { throw ManagerError("Real activation selected the wrong build.") }
        try files.removeItem(at: root.appendingPathComponent("Downloads"))
        try managed.activate(first, rollback: true) {}
        guard try managed.selection().current == first, try managed.selection().previous == second else { throw ManagerError("Real rollback selected the wrong build.") }
        print("PASS real signed Hadron builds activated and rolled back using staged Valve files after removing the downloaded packages")

    }
}

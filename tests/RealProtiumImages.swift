import Foundation

@main struct RealProtiumImages {
    static func main() async throws {
        let root = files.temporaryDirectory.appendingPathComponent("smm-protium-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let store = ProtiumVersions(support: root)
        for version in ["0.7.0", "0.6.2"] {
            let metadata = URL(fileURLWithPath: ".build/protium-" + version + ".json")
            let release = try JSONDecoder().decode(Release.self, from: Data(contentsOf: metadata))
            guard release.version == version else { throw ManagerError("Unexpected upstream release.") }
            let image = try await release.download(.protium, into: root.appendingPathComponent("Downloads"))
            try store.stage(image, release: release)
            try store.stage(image, release: release)
            guard try store.target(version).lastPathComponent == version else { throw ManagerError("Wrong staged pin.") }
        }
        guard store.staged() == ["0.7.0", "0.6.2"], try store.target(nil).lastPathComponent == "0.7.0",
              SteamChoice.protium(store.staged()).map(\.id) == ["smm-proton-protium-0.7.0", "smm-proton-protium-0.6.2", "smm-proton-protium-latest"] else {
            throw ManagerError("Protium selection differs from the staged versions.")
        }
        print("PASS both signed Protium releases, Valve client files, repeat staging, both pins and Latest")
    }
}

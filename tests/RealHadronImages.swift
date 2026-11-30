import Foundation

@main struct RealHadronImages {
    static func main() async throws {
        let root = files.temporaryDirectory.appendingPathComponent("smm-official-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let disk = URL(fileURLWithPath: files.currentDirectoryPath)
        let config = Integration(support: root, resources: disk.appendingPathComponent(".build"),
                                 steamApp: root, notProtonApp: root, hadronApp: root)
        let versions = HadronVersions(config: config)
        for version in ["0.4.0", "0.4.1"] {
            let data = try Data(contentsOf: disk.appendingPathComponent(".build/hadron-\(version).json"))
            let release = try JSONDecoder().decode(Release.self, from: data)
            let asset = try release.package(for: .hadron)
            guard release.version == version else { throw ManagerError("Unexpected official tag.") }
            let image = try await release.download(.hadron, into: root.appendingPathComponent("Downloads"))
            let build = try versions.stageImage(image, release: release)
            print("PASS official Hadron \(build.id), disk image \(asset.digest ?? ""), verified staged app and Valve files")
        }
        guard try Set(versions.staged().map(\.version)) == ["0.4.0", "0.4.1"] else { throw ManagerError("Missing real release after staging.") }
    }
}

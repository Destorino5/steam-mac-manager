import Foundation
import CryptoKit
import Darwin

enum Engine: String, CaseIterable, Identifiable {
    case notProton = "NotProton", hadron = "Hadron", bridgeplay = "Bridgeplay", protium = "Protium"
    var id: String { rawValue }
    var repository: String {
        switch self {
        case .notProton: return "NotProtonNot/NotProton"
        case .hadron: return "Broyojo/hadron"
        case .bridgeplay: return "raymondchins/Bridgeplay"
        case .protium: return "0xLeathery/protium"
        }
    }
    var role: String {
        switch self {
        case .notProton: return "Import an activated CrossOver or CrossOver Preview app. SMM downloads the required runner components."
        case .hadron: return "Windows games on Apple Silicon"
        case .bridgeplay, .protium: return "Download only in this alpha"
        }
    }

    // The upstreams publish appcasts, helper installers and source archives alongside apps.
    func package(version: String) -> String {
        switch self {
        case .notProton: return "NotProton.zip"
        case .hadron: return "Hadron-\(version).dmg"
        case .bridgeplay: return "Bridgeplay.dmg"
        case .protium: return "Protium-\(version).dmg"
        }
    }
}

struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
        let digest: String?
    }
    let tag_name: String
    let assets: [Asset]
    var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }

    func package(for engine: Engine) throws -> Asset {
        guard version.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil,
              let asset = assets.first(where: { $0.name == engine.package(version: version) }),
              asset.browser_download_url.absoluteString == "https://github.com/\(engine.repository)/releases/download/\(tag_name)/\(asset.name)",
              let digest = asset.digest, digest.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
            throw ManagerError("The release format or published SHA-256 changed. Check the upstream release.")
        }
        return asset
    }

    // Keep the public runtime payload paired with the importer and its upstream build definitions.
    static let crossOverComponents = Release(tag_name: "v1.2.9", assets: [
        Asset(name: "NotProton.zip", browser_download_url: URL(string: "https://github.com/NotProtonNot/NotProton/releases/download/v1.2.9/NotProton.zip")!,
              digest: "sha256:6837e38327e904dd60ef6dbeb06afa8e0c48233c8632e0a60365c88928237a69")
    ])

    static func latest(_ engine: Engine) async throws -> Release {
        let bytes = try await metadata(engine, endpoint: "releases/latest")
        return try JSONDecoder().decode(Release.self, from: bytes)
    }

    static func hadronReleases() async throws -> [Release] {
        struct Published: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool; let assets: [Asset] }
        let bytes = try await metadata(.hadron, endpoint: "releases?per_page=20")
        let entries = try JSONDecoder().decode([Published].self, from: bytes)
        let releases = entries.filter { !$0.draft && !$0.prerelease }.map { Release(tag_name: $0.tag_name, assets: $0.assets) }
        return releases.filter {
            $0.version.compare("0.4.0", options: .numeric) != .orderedAscending && (try? $0.package(for: .hadron)) != nil
        }.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    private static func metadata(_ engine: Engine, endpoint: String) async throws -> Data {
        let url = URL(string: "https://api.github.com/repos/\(engine.repository)/\(endpoint)")!
        var request = URLRequest(url: url)
        request.setValue("SteamMacManager", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ManagerError("GitHub release check failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        return bytes
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty { hash.update(data: block) }
        return "sha256:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func download(_ engine: Engine, into root: URL) async throws -> URL {
        let asset = try package(for: engine)
        guard let expected = asset.digest else { throw ManagerError("The upstream package has no SHA-256.") }
        let folder = root.appendingPathComponent(engine.rawValue).appendingPathComponent(version)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(asset.name)
        if let type = try DefaultState.type(destination) {
            guard type == .typeRegular else { throw ManagerError("The saved package path is occupied.") }
            if try Self.digest(destination) == expected { return destination }
        }
        var request = URLRequest(url: asset.browser_download_url)
        request.timeoutInterval = 90
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        defer { try? files.removeItem(at: downloaded) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ManagerError("GitHub could not download this release package.") }
        // Publish only verified bytes. A failed replacement leaves the original cached file available for inspection.
        let staged = folder.appendingPathComponent(".download-" + UUID().uuidString)
        defer { try? files.removeItem(at: staged) }
        try files.moveItem(at: downloaded, to: staged)
        try Self.publishDownload(staged, to: destination, digest: expected)
        return destination
    }

    static func publishDownload(_ staged: URL, to destination: URL, digest: String) throws {
        guard try DefaultState.type(staged) == .typeRegular, try Self.digest(staged) == digest else {
            throw ManagerError("The staged package failed its SHA-256 check.")
        }
        let type = try DefaultState.type(destination)
        guard type == nil || type == .typeRegular else { throw ManagerError("The saved package path is occupied.") }
        guard rename(staged.path, destination.path) == 0 else { throw ManagerError("Could not publish the verified package.") }
    }
}

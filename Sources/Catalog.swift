import Foundation
import CryptoKit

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
        case .notProton: return "Steam settings and CrossOver runners"
        case .hadron: return "Managed Steam compatibility tool"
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

    static func latest(_ engine: Engine) async throws -> Release {
        let url = URL(string: "https://api.github.com/repos/\(engine.repository)/releases/latest")!
        var request = URLRequest(url: url)
        request.setValue("SteamMacManager", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ManagerError("GitHub release check failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        return try JSONDecoder().decode(Release.self, from: bytes)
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
        let folder = root.appendingPathComponent(engine.rawValue).appendingPathComponent(version)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(asset.name)
        if files.fileExists(atPath: destination.path) {
            guard try Self.digest(destination) == asset.digest else {
                throw ManagerError("The saved package failed verification. Move it aside in Finder and retry.")
            }
            return destination
        }
        var request = URLRequest(url: asset.browser_download_url)
        request.timeoutInterval = 90
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        defer { try? files.removeItem(at: downloaded) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try Self.digest(downloaded) == asset.digest else {
            throw ManagerError("The download failed or its SHA-256 differed from GitHub's release metadata.")
        }
        do { try files.moveItem(at: downloaded, to: destination) }
        catch {
            guard (try? Self.digest(destination)) == asset.digest else { throw error }
        }
        return destination
    }
}

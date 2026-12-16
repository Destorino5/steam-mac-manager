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
        case .notProton: return "Use an activated CodeWeavers CrossOver or Preview app with the NotProton project’s game launcher and runtime files."
        case .hadron: return "Windows games on Apple Silicon"
        case .bridgeplay: return "Free WineCX engines for Apple Silicon. Choose a version or Latest in Steam."
        case .protium: return "Proton with FEX for Apple Silicon. Requires macOS 27 or later."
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

    func package(for engine: Engine, bridgeplayZIP: Bool = false) throws -> Asset {
        let name = engine == .bridgeplay && bridgeplayZIP ? "Bridgeplay.zip" : engine.package(version: version)
        guard version.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil,
              let asset = assets.first(where: { $0.name == name }),
              asset.browser_download_url.absoluteString == "https://github.com/\(engine.repository)/releases/download/\(tag_name)/\(asset.name)",
              let digest = asset.digest, digest.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
            throw ManagerError("The release format or published SHA-256 changed. Check the upstream release.")
        }
        return asset
    }

    // Known-compatible fallback for first use when newer releases cannot be prepared.
    static let crossOverComponents = Release(tag_name: "v1.3.1", assets: [
        Asset(name: "NotProton.zip", browser_download_url: URL(string: "https://github.com/NotProtonNot/NotProton/releases/download/v1.3.1/NotProton.zip")!,
              digest: "sha256:b07813a4a9f354003c2ad76c82855fb4f08b025e8c71862f7392db32b790161e")
    ])

    static let bridgeplayRuntime = Release(tag_name: "v" + BridgeplayBuild.upstream, assets: [
        Asset(name: "Bridgeplay.zip", browser_download_url: URL(string: "https://github.com/raymondchins/Bridgeplay/releases/download/v" + BridgeplayBuild.upstream + "/Bridgeplay.zip")!,
              digest: "sha256:" + BridgeplayBuild.packageDigest)
    ])

    static func latest(_ engine: Engine) async throws -> Release {
        let bytes = try await metadata(engine, endpoint: "releases/latest")
        return try JSONDecoder().decode(Release.self, from: bytes)
    }

    var componentID: NotProtonComponents? {
        guard let asset = try? package(for: .notProton), let hash = asset.digest else { return nil }
        return NotProtonComponents(version: version, digest: String(hash.dropFirst("sha256:".count)))
    }

    static func notProtonHistory(since floor: String) async throws -> [Release] {
        struct Published: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool; let assets: [Asset] }
        var recent = [Release](), page = 1
        while true {
            let bytes = try await metadata(.notProton, endpoint: "releases?per_page=100&page=" + String(page))
            let rows = try JSONDecoder().decode([Published].self, from: bytes)
            let stable = rows.filter { !$0.draft && !$0.prerelease }.map { Release(tag_name: $0.tag_name, assets: $0.assets) }
            recent += stable.filter { $0.version.compare(floor, options: .numeric) == .orderedDescending }
            if rows.count < 100 || stable.contains(where: { $0.version.compare(floor, options: .numeric) != .orderedDescending }) { break }
            page += 1
        }
        return recent.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    static func stageableReleases(_ engine: Engine = .hadron) async throws -> [Release] {
        struct Published: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool; let assets: [Asset] }
        let bytes = try await metadata(engine, endpoint: "releases?per_page=20")
        let entries = try JSONDecoder().decode([Published].self, from: bytes)
        let releases = entries.filter { !$0.draft && !$0.prerelease }.map { Release(tag_name: $0.tag_name, assets: $0.assets) }
        return releases.filter {
            $0.version.compare(engine == .protium ? ProtiumVersions.minimum : "0.4.0", options: .numeric) != .orderedAscending && (try? $0.package(for: engine)) != nil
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

    func download(_ engine: Engine, into root: URL, bridgeplayZIP: Bool = false) async throws -> URL {
        let asset = try package(for: engine, bridgeplayZIP: bridgeplayZIP)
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

enum NotProtonUpdates {
    struct Prepared { let release: NotProtonComponents; let note: String? }

    // Only fetch release history if the preferred release cannot be used. An offline import
    // still has its verified selection, local baseline app or previously downloaded ZIP.
    static func resolve(latest: Release?, lookupError: String?, current: NotProtonComponents?,
                        history: () async throws -> [Release],
                        activate: (Release) async throws -> NotProtonComponents) async throws -> Prepared {
        var attempted = Set<String>(), reasons = [String]()
        if let lookupError { reasons.append("Could not check GitHub. " + lookupError) }
        func attempt(_ release: Release) async -> NotProtonComponents? {
            let key = release.tag_name + " " + (release.componentID?.digest ?? "?")
            guard attempted.insert(key).inserted else { return nil }
            guard release.version.compare(NotProtonComponents.baseline.version, options: .numeric) != .orderedAscending else { return nil }
            let minimum = current ?? .baseline
            guard release.version.compare(minimum.version, options: .numeric) != .orderedAscending else { return nil }
            do {
                guard let identity = release.componentID else { throw ManagerError("The official package or digest format changed.") }
                if (identity.version == minimum.version && identity != minimum) ||
                   (identity.version == NotProtonComponents.baseline.version && identity != .baseline) {
                    throw ManagerError("The published digest for an existing version changed.")
                }
                return try await activate(release)
            } catch { reasons.append("Could not prepare NotProton \(release.version). " + error.localizedDescription); return nil }
        }
        func result(_ release: NotProtonComponents) -> Prepared {
            Prepared(release: release, note: reasons.isEmpty ? nil : reasons.joined(separator: "\n"))
        }
        if let latest {
            if let id = await attempt(latest) { return result(id) }
            if latest.version.compare((current ?? .baseline).version, options: .numeric) == .orderedDescending {
                do {
                    for candidate in try await history() {
                        if let id = await attempt(candidate) { return result(id) }
                    }
                } catch { reasons.append("Could not check earlier releases. " + error.localizedDescription) }
            }
        }
        if let current {
            let tag = "v" + current.version
            let url = URL(string: "https://github.com/NotProtonNot/NotProton/releases/download/\(tag)/NotProton.zip")!
            let cached = Release(tag_name: tag, assets: [.init(name: "NotProton.zip", browser_download_url: url, digest: "sha256:" + current.digest)])
            if let id = await attempt(cached) { return result(id) }
        }
        if let id = await attempt(.crossOverComponents) { return result(id) }
        throw ManagerError(reasons.joined(separator: "\n"))
    }

    static func prepare(in support: URL, downloads: URL, local: URL, helper: String, lastSeen: Release?) async throws -> (selection: Prepared, latest: Release?, lookupError: String?) {
        let latest: Release?, lookupError: String?
        do { latest = try await Release.latest(.notProton); lookupError = nil }
        catch { latest = lastSeen; lookupError = error.localizedDescription }
        let current = NotProtonComponents.selected(in: support)
        let selection = try await resolve(latest: latest, lookupError: lookupError, current: current, history: {
            try await Release.notProtonHistory(since: (current ?? .baseline).version)
        }) { release in
            guard let id = release.componentID else { throw ManagerError("Missing NotProton package identity.") }
            if current == id, (try? runProcess(helper, ["check-selected"])) != nil { return id }
            let source: URL
            if id == .baseline, files.fileExists(atPath: local.path), (try? runProcess(helper, ["check-local", local.path])) != nil {
                source = local
            } else {
                source = try await release.download(.notProton, into: downloads)
            }
            try runProcess(helper, ["select", id.version, id.digest, source.path])
            return id
        }
        return (selection, latest, lookupError)
    }
}

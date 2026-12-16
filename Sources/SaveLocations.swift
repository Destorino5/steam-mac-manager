import Darwin
import Foundation

enum SaveFamily: String, Codable, CaseIterable {
    case crossover, hadron, bridgeplay, protium

    init(_ engine: SteamEngine) {
        switch engine {
        case .fex, .rosetta: self = .crossover
        case .hadron: self = .hadron
        case .bridgeplay: self = .bridgeplay
        case .protium: self = .protium
        }
    }

    var title: String {
        switch self { case .crossover: return "CrossOver"; case .hadron: return "Hadron"; case .bridgeplay: return "Bridgeplay"; case .protium: return "Protium" }
    }

    func prefix(_ root: URL) -> URL {
        switch self {
        case .crossover: return root.appendingPathComponent("pfx")
        case .hadron: return root.appendingPathComponent("smm-hadron/pfx")
        case .bridgeplay: return root.appendingPathComponent("smm-bridgeplay/pfx")
        case .protium: return root.appendingPathComponent("smm-protium/pfx")
        }
    }
}

enum SaveLocations {
    struct UnsupportedProfile: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static let revision = "d175aa02c064ec43f444bed427cc83c1e39e481f"
    static func registrationMarker(_ support: URL) -> URL {
        support.appendingPathComponent("Steam Mac Manager/local-save-runner-v3.ready")
    }

    static func catalog(_ support: URL) -> URL {
        support.appendingPathComponent("Steam Mac Manager/Save Catalogs/" + revision)
    }

    static func install(from resources: URL, in support: URL) throws {
        let dest = catalog(support)
        let parent = dest.deletingLastPathComponent()
        try ensureDirectory(parent)
        if try DefaultState.type(dest) == .typeDirectory { return }
        let stage = parent.appendingPathComponent(".index-" + UUID().uuidString)
        defer { try? files.removeItem(at: stage) }
        let source = resources.appendingPathComponent("save-locations")
        try files.copyItem(at: source, to: stage)
        for i in 0..<16 where try DefaultState.type(stage.appendingPathComponent("\(i).tsv")) != .typeRegular {
            throw ManagerError("The bundled save catalog is incomplete.")
        }
        try DefaultState.move(stage, to: dest)
    }

    static func patterns(_ appID: String, support: URL) throws -> [String] {
        // Older HoloCure prefixes have also been observed under LocalLow.
        if appID == HoloCureSaves.appID { return ["AppData/Local/HoloCure", "AppData/LocalLow/HoloCure"] }
        guard let id = UInt64(appID) else { return [] }
        let shard = catalog(support).appendingPathComponent("\(id % 16).tsv")
        guard try DefaultState.type(shard) == .typeRegular else { return [] }
        let rows = try String(contentsOf: shard, encoding: .utf8)
        let prefix = appID + "\t"
        return rows.split(separator: "\n").compactMap { row in
            guard row.hasPrefix(prefix) else { return nil }
            let pattern = String(row.dropFirst(prefix.count))
            return valid(pattern, pattern: true) ? pattern : nil
        }
    }

    static func valid(_ path: String, pattern: Bool = false) -> Bool {
        let parts = path.components(separatedBy: "/")
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\\") ||
            $0.contains(":") || $0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }),
              pattern || !path.contains(where: { "*?[".contains($0) }) else { return false }
        let roots = ["AppData/Local/", "AppData/LocalLow/", "AppData/Roaming/", "Documents/", "Saved Games/"]
        guard let root = roots.first(where: { path.lowercased().hasPrefix($0.lowercased()) }) else { return false }
        let rest = path.dropFirst(root.count).split(separator: "/")
        guard let first = rest.first, !first.contains(where: { "*?[".contains($0) }),
              !["microsoft","windows","temp","packages","nvidia","d3dscache","crashdumps"].contains(first.lowercased()) else { return false }
        return !["my games","games","saved games"].contains(first.lowercased()) ||
            (rest.count > 1 && !rest[1].contains(where: { "*?[".contains($0) }))
    }

    static func ensureDirectory(_ url: URL) throws {
        if let type = try DefaultState.type(url) {
            guard type == .typeDirectory else { throw ManagerError("The save location \(url.lastPathComponent) points elsewhere or is occupied.") }
        } else {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static func profile(_ family: SaveFamily, game: DefaultState) throws -> URL? {
        let pfx = family.prefix(game.root)
        var folder = game.root
        for part in (family == .crossover ? ["pfx"] : [pfx.deletingLastPathComponent().lastPathComponent,"pfx"]) + ["drive_c","users"] {
            folder.appendPathComponent(part)
            guard let type = try DefaultState.type(folder) else { return nil }
            guard type == .typeDirectory else { throw UnsupportedProfile("The \(family.title) profile path points outside its prefix.") }
        }
        let directories = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            if ["public","default","default user","all users"].contains($0.lastPathComponent.lowercased()) { return false }
            return try DefaultState.type($0) == .typeDirectory
        }
        // An old CrossOver prefix can use crossover as its physical profile and steamuser as an alias.
        let steam = folder.appendingPathComponent("steamuser")
        if try DefaultState.type(steam) == .typeSymbolicLink {
            let real = steam.resolvingSymlinksInPath().standardizedFileURL.path
            guard let local = directories.first(where: { $0.resolvingSymlinksInPath().standardizedFileURL.path == real }) else {
                throw UnsupportedProfile("The steamuser profile is outside this prefix.")
            }
            return local
        }
        // Older WineCX prefixes keep their actual Windows user in crossover even if
        // Steam has separately created a real steamuser directory for Auto-Cloud.
        let preferred = (family == .hadron || family == .protium) ? ["steamuser", "crossover"] : ["crossover", "steamuser"]
        for name in preferred {
            if let dir = directories.first(where: { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) { return dir }
        }
        guard directories.count <= 1 else { throw UnsupportedProfile("This prefix has several Windows profiles. Select the profile used by the game before sharing.") }
        return directories.first
    }

    struct File {
        let url: URL
        let hash: String
    }

    // Valve writes this bookkeeping file into every configured Auto-Cloud root.
    // It belongs to that particular Steam account and directory.
    static func isSteamMarker(_ key: String) -> Bool {
        key.split(separator: "/").last?.lowercased() == "steam_autocloud.vdf"
    }

    static func scan(_ profile: URL?, patterns: [String]) throws -> [String: File] {
        guard let profile else { return [:] }
        var result = [String: File](), spellings = [String: String]()
        func visit(_ item: URL, _ parts: ArraySlice<Substring>, _ relative: String) throws {
            if isSteamMarker(relative) || item.lastPathComponent == ".DS_Store" { return }
            guard let type = try DefaultState.type(item) else { return }
            if type == .typeSymbolicLink {
                throw UnsupportedProfile("The save path \(relative) points elsewhere. Choose a physical save folder or stop sharing this game.")
            }
            if parts.isEmpty, type == .typeRegular {
                guard result[relative] == nil, valid(relative) else { return }
                let key = relative.lowercased()
                if let other = spellings[key], other != relative { throw ManagerError("The save contains two names that differ only by case.") }
                spellings[key] = relative
                result[relative] = File(url: item, hash: try Release.digest(item))
                return
            }
            guard type == .typeDirectory else { return }
            let component = parts.first.map(String.init)
            let tail = parts.dropFirst()
            for child in try files.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                let name = child.lastPathComponent
                if let component, fnmatch(component.lowercased(), name.lowercased(), FNM_PERIOD) != 0 { continue }
                try visit(child, tail, relative.isEmpty ? name : relative + "/" + name)
            }
        }
        for pattern in Set(patterns) where valid(pattern, pattern: true) {
            try visit(profile, pattern.split(separator: "/")[...], "")
        }
        return result
    }

    // Resolve every existing component before writing. A macOS Documents alias or escaped
    // user path must never receive writes intended for a Wine prefix.
    static func destination(_ key: String, in profile: URL, createParents: Bool) throws -> URL {
        guard valid(key) else { throw ManagerError("Invalid local save path.") }
        var dir = profile
        let parts = key.components(separatedBy: "/")
        for (index, component) in parts.enumerated() {
            var next = dir.appendingPathComponent(component)
            if try DefaultState.type(next) == nil, try DefaultState.type(dir) == .typeDirectory {
                let equivalents = try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter {
                    $0.lastPathComponent.caseInsensitiveCompare(component) == .orderedSame
                }
                guard equivalents.count <= 1 else { throw ManagerError("Ambiguous spelling of \(component) in the save folder.") }
                if let existing = equivalents.first { next = existing }
            }
            if index == parts.count - 1 { return next }
            if let type = try DefaultState.type(next) {
                guard type == .typeDirectory else { throw ManagerError("The save parent \(component) points elsewhere.") }
            } else if createParents { try files.createDirectory(at: next, withIntermediateDirectories: false) }
            dir = next
        }
        throw ManagerError("Empty save path.")
    }
}

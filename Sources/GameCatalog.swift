import Foundation

// Steam's local manifests are sufficient for names; this never queries a user's account.
enum SteamManifest {
    private indirect enum Value { case text(String), object([String: Value]) }
    private enum Token { case text(String), open, close }

    static func name(in text: String, appID: String) -> String? {
        guard text.utf8.count <= 262_144 else { return nil }
        let chars = Array(text)
        var tokens = [Token](), i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace || c == "\u{feff}" { i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count && chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "{" { tokens.append(.open); i += 1; continue }
            if c == "}" { tokens.append(.close); i += 1; continue }
            guard c == "\"" else { return nil }
            i += 1
            var value = "", closed = false
            while i < chars.count {
                let next = chars[i]; i += 1
                if next == "\"" { closed = true; break }
                if next == "\\" {
                    guard i < chars.count else { return nil }
                    let escaped = chars[i]; i += 1
                    switch escaped {
                    case "\"", "\\": value.append(escaped)
                    case "n": value.append("\n")
                    case "r": value.append("\r")
                    case "t": value.append("\t")
                    default: value.append("\\"); value.append(escaped)
                    }
                } else { value.append(next) }
            }
            guard closed else { return nil }
            tokens.append(.text(value))
        }
        var index = 0
        func object(_ depth: Int) -> [String: Value]? {
            guard depth < 24 else { return nil }
            var result = [String: Value]()
            while index < tokens.count {
                if case .close = tokens[index] {
                    guard depth > 0 else { return nil }
                    index += 1; return result
                }
                guard case .text(let key) = tokens[index] else { return nil }
                index += 1
                guard index < tokens.count, result[key.lowercased()] == nil else { return nil }
                let token = tokens[index]; index += 1
                switch token {
                case .text(let value): result[key.lowercased()] = .text(value)
                case .open:
                    guard let children = object(depth + 1) else { return nil }
                    result[key.lowercased()] = .object(children)
                case .close: return nil
                }
            }
            return depth == 0 ? result : nil
        }
        guard let root = object(0), index == tokens.count,
              case .object(let state) = root["appstate"],
              case .text(let id) = state["appid"], id == appID,
              case .text(let raw) = state["name"] else { return nil }
        let name = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(300))
    }

    static func name(appID: String, library: URL) -> String? {
        let file = library.appendingPathComponent("steamapps/appmanifest_\(appID).acf")
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({ $0.isRegularFile == true && $0.isSymbolicLink != true }) == true,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 262_145), data.count <= 262_144,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return name(in: text, appID: appID)
    }
}

struct PrefixGame: Identifiable {
    let appID: String
    let root: URL
    let library: URL
    let title: String
    let prefixes: [GamePrefix]
    var id: String { root.standardizedFileURL.path }
    var live: [GamePrefix] { prefixes.filter { $0.archivePhase == nil } }
    var archived: [GamePrefix] { prefixes.filter { $0.archivePhase != nil } }
    var libraryLabel: String { library.path }

    func matches(_ query: String, libraryPath: String = "") -> Bool {
        guard libraryPath.isEmpty || library.standardizedFileURL.path == libraryPath else { return false }
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || title.localizedStandardContains(value) || appID.contains(value)
    }

    static func group(_ prefixes: [GamePrefix]) -> [Self] {
        Dictionary(grouping: prefixes, by: { $0.state.root.standardizedFileURL.path }).values.compactMap { entries in
            guard let first = entries.first else { return nil }
            let root = first.state.root.standardizedFileURL
            let library = root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            return Self(appID: first.appID, root: root, library: library,
                        title: SteamManifest.name(appID: first.appID, library: library) ?? "App \(first.appID)",
                        prefixes: entries.sorted {
                            if $0.family != $1.family { return $0.family.rawValue < $1.family.rawValue }
                            return $0.url.path < $1.url.path
                        })
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

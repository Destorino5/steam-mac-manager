import Foundation

struct SteamMigration {
    let config: Integration
    var stock: URL { config.tool.deletingLastPathComponent() }

    func registrations() throws -> [URL] {
        guard try DefaultState.type(stock) == .typeDirectory else { return [] }
        let entries = try files.contentsOfDirectory(at: stock, includingPropertiesForKeys: nil)
        var result = [URL]()
        for entry in entries {
            let id = entry.lastPathComponent
            if id == Integration.toolID {
                _ = try config.validateOwnedFiles()
            } else if SteamChoice.ownsName(id), try DefaultState.type(entry.appendingPathComponent("smm-choice.json")) != nil {
                _ = try SteamChoiceRegistration.Receipt.read(entry, verify: true)
            } else if id.hasPrefix("smm-proton-"), try DefaultState.type(entry.appendingPathComponent("smm-fex.json")) != nil {
                _ = try FEXTool.read(at: entry, verify: true)
            } else { continue }
            result.append(entry)
        }
        return result
    }

    func retire(_ entries: [URL]) throws {
        guard !entries.isEmpty else { return }
        let dir = config.support.appendingPathComponent("Steam Mac Manager/Retired tools/" + UUID().uuidString)
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        for item in entries { try DefaultState.move(item, to: dir.appendingPathComponent(item.lastPathComponent)) }
    }

    // Park just the Steam declaration. The upstream app, deployed runner, and
    // all user data stay available. A later upstream repair may recreate it.
    func stockDeclarations(restore: Bool) throws {
        guard try DefaultState.type(stock) == .typeDirectory else { return }
        for dir in try files.contentsOfDirectory(at: stock, includingPropertiesForKeys: nil) {
            let id = dir.lastPathComponent
            guard (id == "hadron" || id.range(of: #"^notproton[A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil),
                  try DefaultState.type(dir) == .typeDirectory else { continue }
            let active = dir.appendingPathComponent("compatibilitytool.vdf")
            let parked = dir.appendingPathComponent("compatibilitytool.vdf.smm-parked")
            let input = restore ? parked : active
            guard try DefaultState.type(input) == .typeRegular else { continue }
            let runner = dir.appendingPathComponent("run")
            guard try DefaultState.type(runner) == .typeRegular else { continue }
            let fd = try FileHandle(forReadingFrom: runner)
            let head = String(decoding: try fd.read(upToCount: 350) ?? Data(), as: UTF8.self)
            try fd.close()
            let declaration = try String(contentsOf: input, encoding: .utf8)
            guard (head.contains("# notproton CrossOver compatibility tool shim") || head.contains("# Hadron compatibility tool:")),
                  declaration.contains("\"\(id)\""), declaration.contains("\"windows\""), declaration.contains("\"macos\"") else { continue }
            if restore {
                if try DefaultState.type(active) == nil { try DefaultState.move(parked, to: active) }
            } else {
                if let type = try DefaultState.type(parked) {
                    guard type == .typeRegular else { throw ManagerError("The saved Steam declaration is occupied in " + dir.path) }
                    let other = dir.appendingPathComponent("compatibilitytool.vdf.smm-previous-" + UUID().uuidString)
                    try DefaultState.move(parked, to: other)
                }
                try DefaultState.move(active, to: parked)
            }
        }
    }

    func replacements(choices: [SteamChoice], deployed: [CrossOverRelease], oldHost: SteamHost) throws -> [String: String] {
        let ids = Set(choices.map(\.id))
        var map = [String: String]()
        let prev = try HadronVersions(config: config).selection().current
        if let h = choices.first(where: { $0.engine == .hadron && $0.pin == prev }) ??
            choices.first(where: { $0.engine == .hadron && $0.pin == nil }) {
            map[Integration.toolID] = h.id
            if oldHost == .hadron { map["notproton"] = h.id }
        }
        for r in deployed {
            if let choice = choices.first(where: { $0.engine == r.engine && $0.preview == r.preview && $0.pin == r.build }) {
                if map[r.source] == nil { map[r.source] = choice.id }
                if r.engine == .fex { map["smm-proton-" + r.build] = choice.id }
            }
        }
        return map.filter { ids.contains($0.value) }
    }

    func migrateMappings(_ replacements: [String: String]) throws {
        let file = config.support.appendingPathComponent("Steam/config/config.vdf")
        guard !replacements.isEmpty, let type = try DefaultState.type(file) else { return }
        guard type == .typeRegular else { throw ManagerError("Steam’s config.vdf points elsewhere.") }
        let old = try Data(contentsOf: file)
        let new = try Self.rewriteMappings(old, replacements)
        guard new != old else { return }
        let backup = config.support.appendingPathComponent("Steam Mac Manager/Mapping Backups/" + UUID().uuidString + ".vdf")
        try files.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try old.write(to: backup, options: .withoutOverwriting)
        guard try Data(contentsOf: file) == old else { throw ManagerError("Steam’s settings changed during sync. Quit Steam and retry.") }
        try new.write(to: file, options: .atomic)
    }

    // Rewrite only the name value of a numeric CompatToolMapping entry.
    // The rest of the KeyValues document, including quotes and comments, is byte-preserved.
    static func mappedTools(_ data: Data) throws -> Set<String> {
        var names = Set<String>()
        _ = try rewriteMappings(data, [:], observe: { names.insert($0) })
        return names
    }

    static func rewriteMappings(_ data: Data, _ replacements: [String: String], observe: ((String) -> Void)? = nil) throws -> Data {
        var changes = [(Range<Int>, [UInt8])]()
        try SteamKeyValues.scan(data) { stack, field, word, range, _ in
            if field == "name", stack.count >= 2, stack[stack.count-2] == "compattoolmapping",
               let app = stack.last, !app.isEmpty, app.utf8.allSatisfy({ (48...57).contains($0) }) {
                observe?(word)
                if let next = replacements[word], word != next { changes.append((range, Array(next.utf8))) }
            }
        }
        var result = data
        for (range, replacement) in changes.reversed() { result.replaceSubrange(range, with: replacement) }
        return result
    }
}

// Shared read-only scanner. Offsets refer to the original bytes, including
// the BOM. Callers can edit one value without reformatting other Steam data.
enum SteamKeyValues {
    static func scan(_ data: Data, objectEnd: (([String], Int) throws -> Void)? = nil,
                     value: ([String], String, String, Range<Int>, Bool) throws -> Void) throws {
        let bytes = Array(data)
        var i = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0, stack = [String](), key: String?
        func invalid() -> ManagerError { ManagerError("A Steam settings file could not be parsed. Its contents were kept.") }
        while i < bytes.count {
            let c = bytes[i]
            if [9,10,13,32].contains(c) { i += 1; continue }
            if c == 47, i + 1 < bytes.count, bytes[i+1] == 47 {
                while i < bytes.count && bytes[i] != 10 { i += 1 }
                continue
            }
            if c == 123 {
                guard let parent = key, stack.count < 96 else { throw invalid() }
                stack.append(parent.lowercased()); key = nil; i += 1; continue
            }
            if c == 125 {
                guard !stack.isEmpty, key == nil else { throw invalid() }
                if let objectEnd { try objectEnd(stack, i) }
                stack.removeLast(); i += 1; continue
            }
            let quoted = c == 34
            if quoted { i += 1 }
            let start = i
            if quoted {
                while i < bytes.count && bytes[i] != 34 {
                    if bytes[i] == 92 { i += 1 }
                    i += 1
                }
                guard i < bytes.count else { throw invalid() }
            } else {
                while i < bytes.count && ![9,10,13,32,34,123,125].contains(bytes[i]) { i += 1 }
                guard start < i else { throw invalid() }
            }
            let range = start..<i
            if quoted { i += 1 }
            let word = String(decoding: bytes[range], as: UTF8.self)
            if let field = key {
                try value(stack, field.lowercased(), word, range, quoted)
                key = nil
            } else { key = word }
        }
        guard key == nil, stack.isEmpty else { throw invalid() }
    }
}

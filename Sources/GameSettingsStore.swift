import Darwin
import Foundation

/// Locate a single quoted value in Steam's KeyValues files. Keep all unrelated
/// bytes (other games, comments, formatting and account information) untouched.
private struct GameField {
    let original: Data
    let current: String
    let range: Range<Int>
    let prefix: String
    let suffix: String

    init(_ data: Data, appID: String, mapping: Bool) throws {
        let base = [mapping ? "installconfigstore" : "userlocalconfigstore", "software", "valve", "steam",
                    mapping ? "compattoolmapping" : "apps"]
        let target = base + [appID]
        let key = mapping ? "name" : "LaunchOptions"
        let invalid = ManagerError("Steam’s settings for this game could not be identified safely. Open the game’s Compatibility page in Steam, choose an SMM tool, then quit Steam and retry.")
        var ends = [Int: Int]()
        var found: (String, Range<Int>)?
        try SteamKeyValues.scan(data, objectEnd: { path, offset in
            if target.starts(with: path) {
                guard ends[path.count] == nil else { throw invalid }
                ends[path.count] = offset
            } else if path == target + [key.lowercased()] { throw invalid }
        }) { path, field, raw, range, quoted in
            if path.count < target.count && target.starts(with: path) && target[path.count] == field { throw invalid }
            guard path == target, field == key.lowercased() else { return }
            guard quoted, found == nil, range.count <= 32_768, data[range].elementsEqual(raw.utf8) else { throw invalid }
            var plain = "", escape = false
            for c in raw {
                if escape {
                    guard c == "\\" || c == "\"" else { throw invalid }
                    plain.append(c)
                    escape = false
                } else if c == "\\" { escape = true }
                else { plain.append(c) }
            }
            guard !escape else { throw invalid }
            found = (plain, range)
        }
        original = data
        if let found {
            current = found.0
            range = found.1
            prefix = ""
            suffix = ""
        } else {
            guard let parent = ends[base.count] else { throw invalid }
            let insert = ends[target.count] ?? parent
            current = ""
            range = insert..<insert
            let newEntry = ends[target.count] == nil
            let extra = newEntry && mapping ? " \"config\" \"\" \"priority\" \"250\"" : ""
            prefix = "\n" + (newEntry ? "\"\(appID)\" { " : "") + "\"\(key)\" \""
            suffix = "\"" + extra + (newEntry ? " }" : "") + "\n"
        }
    }

    func setting(_ value: String) -> Data {
        if current == value { return original }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var result = original
        result.replaceSubrange(range, with: (prefix + escaped + suffix).utf8)
        return result
    }
}

struct GameSettingsStore {
    let support: URL
    let appID: String
    let account: String

    private static func validID(_ id: String) -> Bool {
        guard let n = UInt32(id) else { return false }
        return n > 0 && String(n) == id
    }

    static func accounts(in support: URL) throws -> [String] {
        let steam = support.appendingPathComponent("Steam")
        let users = steam.appendingPathComponent("userdata")
        guard try DefaultState.type(steam) == .typeDirectory, try DefaultState.type(users) == .typeDirectory else { return [] }
        return try files.contentsOfDirectory(atPath: users.path).filter { id in
            guard validID(id) else { return false }
            let user = users.appendingPathComponent(id)
            guard try DefaultState.type(user) == .typeDirectory,
                  try DefaultState.type(user.appendingPathComponent("config")) == .typeDirectory else { return false }
            return try DefaultState.type(user.appendingPathComponent("config/localconfig.vdf")) == .typeRegular
        }.sorted()
    }

    private var config: URL { support.appendingPathComponent("Steam/config/config.vdf") }
    private var local: URL { support.appendingPathComponent("Steam/userdata/\(account)/config/localconfig.vdf") }

    static func readFile(_ file: URL, max: Int = 32 * 1024 * 1024) throws -> Data {
        guard try DefaultState.type(file) == .typeRegular,
              let handle = FileHandle(forReadingAtPath: file.path) else {
            throw ManagerError("The file \(file.lastPathComponent) is missing, unreadable or linked elsewhere.")
        }
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: max + 1), !bytes.isEmpty, bytes.count <= max else {
            throw ManagerError("The file \(file.lastPathComponent) is empty or too large.")
        }
        return bytes
    }

    private func fields() throws -> (GameField, GameField) {
        guard Self.validID(appID), Self.validID(account), try Self.accounts(in: support).contains(account),
              try DefaultState.type(config.deletingLastPathComponent()) == .typeDirectory else {
            throw ManagerError("Choose a local Steam account and a game with a valid Steam App ID.")
        }
        return try (GameField(Self.readFile(config), appID: appID, mapping: true),
                    GameField(Self.readFile(local), appID: appID, mapping: false))
    }

    typealias Resolver = (String) throws -> SteamChoice

    func export(resolve: Resolver) throws -> (GameProfile, SteamChoice, Bool) {
        let (mapping, options) = try fields()
        guard SteamChoice.ownsName(mapping.current) else {
            throw ManagerError("Choose an explicit SMM compatibility tool in Steam for this game, then quit Steam before exporting.")
        }
        let choice = try resolve(mapping.current)
        let parsed = try ProfileLaunch(options.current)
        let settings = parsed.controls.filter { ProfileControl.accepts($0.key, $0.value, for: choice.engine) }
        let profile = GameProfile(schema: 1, appID: appID, toolID: mapping.current, settings: settings)
        try profile.validate(for: choice)
        return (profile, choice, parsed.omitted || settings != parsed.controls)
    }

    struct Edit {
        let file: URL
        let before: Data
        let after: Data
    }

    struct Review {
        let account: String
        let profile: GameProfile
        let tool: SteamChoice
        let previousTool: String
        let current: [String: String]
        let edits: [Edit]
        var changedKeys: [String] {
            Set(current.keys).union(profile.settings.keys).filter { current[$0] != profile.settings[$0] }.sorted()
        }
        var changed: Bool { edits.contains { $0.before != $0.after } }
    }

    func review(_ data: Data, resolve: Resolver) throws -> Review {
        let profile = try GameProfile.decode(data, for: appID)
        let choice = try resolve(profile.toolID)
        try profile.validate(for: choice)
        let (mapping, options) = try fields()
        guard mapping.current.isEmpty || SteamChoice.ownsName(mapping.current) else {
            throw ManagerError("Another compatibility tool is selected. Choose an SMM tool in Steam before importing.")
        }
        let parsed = try ProfileLaunch(options.current)
        let new = try parsed.replacing(with: profile, tool: choice)
        let next = parsed.controls == profile.settings && mapping.current == choice.id ? options.current : new
        let global = mapping.setting(choice.id)
        let perUser = options.setting(next)
        guard try GameField(global, appID: appID, mapping: true).current == profile.toolID,
              try GameField(perUser, appID: appID, mapping: false).current == next else {
            throw ManagerError("Could not verify the proposed changes. Steam’s files were kept.")
        }
        return Review(account: account, profile: profile, tool: choice, previousTool: mapping.current, current: parsed.controls,
                      edits: [Edit(file: config, before: mapping.original, after: global),
                              Edit(file: local, before: options.original, after: perUser)])
    }

    /// Retain a private backup before either write. Recheck both snapshots,
    /// including the unchanged one. Only roll back data we actually wrote.
    func apply(_ review: Review, resolve: Resolver, requireClosed: () throws -> Void) throws -> URL? {
        try requireClosed()
        let stale = ManagerError("Steam’s settings or the selected runtime changed. Review the import again.")
        guard review.account == account, review.profile.appID == appID,
              review.edits.map(\.file) == [config, local],
              try resolve(review.profile.toolID) == review.tool else { throw stale }
        guard review.changed else { return nil }
        let home = support.appendingPathComponent("Steam Mac Manager")
        let backups = home.appendingPathComponent("Game Settings Backups")
        try SaveLocations.ensureDirectory(home)
        try SaveLocations.ensureDirectory(backups)
        let fd = try DefaultState.lock(backups.appendingPathComponent("lock"), owner: "Another import")
        defer { close(fd) }
        func check(_ done: Int) throws {
            try requireClosed()
            guard try Self.accounts(in: support).contains(account),
                  try DefaultState.type(config.deletingLastPathComponent()) == .typeDirectory else { throw stale }
            for (index, edit) in review.edits.enumerated() {
                guard try Self.readFile(edit.file) == (index < done ? edit.after : edit.before) else { throw stale }
            }
        }
        try check(0)
        let backup = backups.appendingPathComponent(appID + "-" + UUID().uuidString)
        try files.createDirectory(at: backup, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for edit in review.edits where edit.before != edit.after {
            let copy = backup.appendingPathComponent(edit.file.lastPathComponent)
            try edit.before.write(to: copy, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            guard try Self.readFile(copy) == edit.before else { throw ManagerError("Could not verify the settings backup.") }
        }
        var written = [Edit]()
        do {
            for (index, edit) in review.edits.enumerated() where edit.before != edit.after {
                try check(index)
                try edit.after.write(to: edit.file, options: .atomic)
                written.append(edit)
            }
            try check(review.edits.count)
        } catch {
            var restored = true
            for edit in written.reversed() {
                do {
                    guard try Self.readFile(edit.file) == edit.after else { restored = false; continue }
                    try edit.before.write(to: edit.file, options: .atomic)
                    if try Self.readFile(edit.file) != edit.before { restored = false }
                } catch { restored = false }
            }
            if !restored { throw ManagerError("Steam’s files changed during import. Check the originals in \(backup.path) before reopening Steam.") }
            throw error
        }
        return backup
    }
}

extension SteamChoiceRegistration {
    func profileTool(_ id: String) throws -> SteamChoice {
        guard enabled, config.host == .manager, let choice = try desired().first(where: { $0.id == id }) else {
            throw ManagerError("Required tool unavailable — \(GameProfile.toolLabel(id)). Install the matching runtime in Runtimes, then sync Steam Compatibility Tools. SMM keeps exact pins and never substitutes Latest.")
        }
        let record = try Receipt.read(tools.appendingPathComponent(choice.id), verify: true)
        guard record.choice == choice else { throw ManagerError("Sync Steam Compatibility Tools to refresh \(choice.title), then try again.") }
        return choice
    }
}

import CryptoKit
import Darwin
import Foundation

// Every Wine runtime retains its own prefix and real save files. The most recent local
// checkpoint lives beside the prefixes, so archiving or replacing one cannot strand it.
struct LocalGameSaves {
    let game: DefaultState
    let support: URL
    typealias Snapshot = [String: String]
    typealias Contents = [String: SaveLocations.File]

    enum Mode: String, Codable { case automatic, on, off }
    struct Pending: Codable {
        let family: SaveFamily
        let before: Snapshot
        let wanted: Snapshot
        var holoFolder: String? = nil
    }
    struct Record: Codable {
        var mode = Mode.automatic
        var folders = [String]()
        var current: Snapshot?
        var last: SaveFamily?
        var seen = [String: Snapshot]()
        var pending: Pending?
    }
    var store: URL { game.root.appendingPathComponent("smm-local-saves") }
    var recordURL: URL { store.appendingPathComponent("state.json") }
    var objects: URL { store.appendingPathComponent("Objects") }
    var backupRoot: URL { store.appendingPathComponent("Backups") }

    struct PreviousSave: Identifiable {
        let family: SaveFamily
        let folder: URL
        let date: Date?
        var id: URL { folder }
    }

    func previousSaves() throws -> [PreviousSave] {
        var result = [PreviousSave]()
        func append(_ family: SaveFamily, _ folder: URL) throws {
            let attributes = try files.attributesOfItem(atPath: folder.path)
            result.append(PreviousSave(family: family, folder: folder, date: attributes[.creationDate] as? Date ?? attributes[.modificationDate] as? Date))
        }
        if try DefaultState.type(game.root) == .typeDirectory, try DefaultState.type(store) == .typeDirectory,
           try DefaultState.type(backupRoot) == .typeDirectory {
            for folder in try files.contentsOfDirectory(at: backupRoot, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                let parts = folder.lastPathComponent.split(separator: "-", maxSplits: 1)
                guard parts.count == 2, let family = SaveFamily.allCases.first(where: { $0.title == String(parts[0]) }),
                      (parts[1].count == 16 && parts[1].allSatisfy({ $0.isHexDigit })) || UUID(uuidString: String(parts[1])) != nil,
                      try DefaultState.type(folder) == .typeDirectory else { continue }
                try append(family, folder)
            }
        }
        // Earlier HoloCure sharing kept each tool's save directly in a dated archive.
        if game.id == HoloCureSaves.appID, try DefaultState.type(game.archiveLibrary) == .typeDirectory,
           try DefaultState.type(game.archiveRoot) == .typeDirectory {
            for archive in try files.contentsOfDirectory(at: game.archiveRoot, includingPropertiesForKeys: nil) {
                guard archive.lastPathComponent.hasPrefix("HoloCure-"), UUID(uuidString: String(archive.lastPathComponent.suffix(36))) != nil,
                      try DefaultState.type(archive) == .typeDirectory else { continue }
                for (family, name) in [(SaveFamily.crossover, "Default"), (.hadron, "Hadron")] {
                    let folder = archive.appendingPathComponent(name)
                    guard try DefaultState.type(folder) == .typeDirectory else { continue }
                    let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    guard let save = entries.first(where: { $0.lastPathComponent.caseInsensitiveCompare("save_n.dat") == .orderedSame }),
                          try DefaultState.type(save) == .typeRegular,
                          ((try files.attributesOfItem(atPath: save.path)[.size] as? NSNumber)?.uint64Value ?? 0) > 0 else { continue }
                    try append(family, folder)
                }
            }
        }
        return result.sorted {
            let a = $0.date ?? .distantPast, b = $1.date ?? .distantPast
            return a == b ? $0.folder.path < $1.folder.path : a > b
        }
    }

    private static func defaultsFile(_ support: URL) -> URL {
        support.appendingPathComponent("Steam Mac Manager/disable-default-save-sharing")
    }
    static func automatic(in support: URL) -> Bool { !files.fileExists(atPath: defaultsFile(support).path) }
    static func setAutomatic(_ enabled: Bool, in support: URL) throws {
        let marker = defaultsFile(support)
        try SaveLocations.ensureDirectory(marker.deletingLastPathComponent())
        if enabled {
            if try DefaultState.type(marker) == .typeRegular { try files.removeItem(at: marker) }
        } else { try Data("off\n".utf8).write(to: marker, options: .atomic) }
    }

    func read() throws -> Record {
        if let type = try DefaultState.type(store), type != .typeDirectory { throw ManagerError("The save-sharing directory points elsewhere.") }
        guard let type = try DefaultState.type(recordURL) else { return Record() }
        guard type == .typeRegular else { throw ManagerError("The save-sharing record is not a regular file.") }
        var r = try JSONDecoder().decode(Record.self, from: Data(contentsOf: recordURL))
        for snapshot in [r.current, r.pending?.before, r.pending?.wanted].compactMap({ $0 }) + Array(r.seen.values) {
            guard snapshot.allSatisfy({ SaveLocations.valid($0.key) && validHash($0.value) }) else {
                throw ManagerError("The saved checkpoint has an unrecognised path or fingerprint.")
            }
        }
        // Alpha.13 could have included Steam's per-directory marker even in an
        // interrupted copy. Never replay or remove that file on upgrade.
        func gameFiles(_ snapshot: Snapshot) -> Snapshot { snapshot.filter { !SaveLocations.isSteamMarker($0.key) } }
        if let old = r.current {
            let clean = gameFiles(old)
            r.current = !old.isEmpty && clean.isEmpty ? nil : clean
        }
        r.seen = r.seen.mapValues(gameFiles)
        if let pending = r.pending {
            if let folder = pending.holoFolder, !Self.holoFolders.contains(folder) {
                throw ManagerError("The saved HoloCure destination is unrecognised.")
            }
            r.pending = Pending(family: pending.family, before: gameFiles(pending.before), wanted: gameFiles(pending.wanted), holoFolder: pending.holoFolder)
        }
        return r
    }
    func report() -> [String] {
        do {
            let r = try read()
            guard try !patterns(r).isEmpty || r.current != nil else { return [] }
            let policy = r.mode == .automatic ? (Self.automatic(in: support) ? "default on" : "default off") :
                (r.mode == .on ? "enabled for this game" : "stopped for this game")
            var lines = ["Local save sharing = " + policy]
            if let last = r.last { lines.append("Last shared save tool = " + last.title) }
            if let checkpoint = r.current { lines.append("Local checkpoint files = " + String(checkpoint.count)) }
            if game.id == HoloCureSaves.appID {
                for family in SaveFamily.allCases {
                    guard let profile = try SaveLocations.profile(family, game: game) else { continue }
                    let used = try holoFolder(in: profile)
                    for root in Self.holoFolders {
                        let candidate = try SaveLocations.destination(root + "/save_n.dat", in: profile, createParents: false)
                        if try DefaultState.type(candidate) == .typeRegular {
                            let hash = try Release.digest(candidate)
                            lines.append("\(family.title) \(root)/save_n.dat = \(hash.prefix(19))" + (root == used ? " (selected)" : " (kept separately)"))
                        }
                    }
                }
            }
            if r.pending != nil { lines.append("Local checkpoint handover = pending") }
            if let problem = lastError() { lines.append("Last save-sharing message = " + problem) }
            return lines
        } catch { return ["Local save sharing record could not be read."] }
    }

    func recordError(_ message: String) {
        guard (try? DefaultState.type(game.root)) == .typeDirectory, (try? DefaultState.type(store)) == .typeDirectory else { return }
        try? Data(message.utf8).write(to: store.appendingPathComponent("last-error"), options: .atomic)
    }

    func lastError() -> String? {
        let path = store.appendingPathComponent("last-error")
        guard (try? DefaultState.type(store)) == .typeDirectory, (try? DefaultState.type(path)) == .typeRegular else { return nil }
        return try? String(contentsOf: path, encoding: .utf8)
    }

    private func clearError() { try? files.removeItem(at: store.appendingPathComponent("last-error")) }

    private func validHash(_ hash: String) -> Bool {
        hash.hasPrefix("sha256:") && hash.count == 71 && hash.dropFirst(7).utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    private func save(_ r: Record) throws { try JSONEncoder().encode(r).write(to: recordURL, options: .atomic) }
    private func object(_ hash: String) -> URL { objects.appendingPathComponent(String(hash.dropFirst(7))) }

    func locked<T>(_ action: () throws -> T) throws -> T {
        guard !game.id.isEmpty, game.id.utf8.allSatisfy({ (48...57).contains($0) }),
              game.root.deletingLastPathComponent().lastPathComponent == "compatdata",
              game.root.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "steamapps" else {
            throw ManagerError("Expected a game in a Steam library.")
        }
        try SaveLocations.ensureDirectory(game.root)
        try SaveLocations.ensureDirectory(store)
        let fd = open(store.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the local save lock.") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw ManagerError("This game is already running or its local saves are being updated.")
        }
        return try action()
    }

    func patterns(_ r: Record) throws -> [String] { try SaveLocations.patterns(game.id, support: support) + r.folders }
    private static let holoLocal = "AppData/Local/HoloCure"
    private static let holoLow = "AppData/LocalLow/HoloCure"
    private static let holoFolders = [holoLocal, holoLow]

    // The Windows game normally uses Local. Some older prefixes have their only
    // checkpoint in LocalLow. Pick a whole save set so its backups stay together.
    private func holoFolder(in profile: URL?) throws -> String? {
        guard game.id == HoloCureSaves.appID, let profile else { return nil }
        for folder in Self.holoFolders {
            let file = try SaveLocations.destination(folder + "/save_n.dat", in: profile, createParents: false)
            if try DefaultState.type(file) == .typeRegular,
               ((try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0) > 0 { return folder }
        }
        return Self.holoLocal
    }

    private func contents(in profile: URL?, rules: [String], folder: String?) throws -> Contents {
        guard let folder else { return try SaveLocations.scan(profile, patterns: rules) }
        // The unselected Auto-Cloud root stays independent, including when an
        // alpha.13 installation added it again as a custom folder with another case.
        let extra = rules.filter { path in
            !Self.holoFolders.contains { root in path.caseInsensitiveCompare(root) == .orderedSame || path.lowercased().hasPrefix(root.lowercased() + "/") }
        }
        let found = try SaveLocations.scan(profile, patterns: [folder] + extra)
        var result = Contents()
        for (key, file) in found {
            let isHolo = key.lowercased().hasPrefix(folder.lowercased() + "/")
            result[isHolo ? Self.holoLocal + key.dropFirst(folder.count) : key] = file
        }
        return result
    }

    private func contents(_ family: SaveFamily, _ rules: [String]) throws -> Contents {
        let profile = try SaveLocations.profile(family, game: game)
        return try contents(in: profile, rules: rules, folder: holoFolder(in: profile))
    }

    private func sourceContents(_ family: SaveFamily, _ rules: [String]) throws -> Contents {
        let profile = try SaveLocations.profile(family, game: game)
        let local = try contents(in: profile, rules: rules, folder: holoFolder(in: profile))
        guard game.id == HoloCureSaves.appID, (family == .crossover || family == .bridgeplay), !hasProgress(local),
              let profile, profile.lastPathComponent.caseInsensitiveCompare("crossover") == .orderedSame else { return local }
        // An old WineCX profile can be empty while Steam already restored progress
        // to its separate physical steamuser directory. Import that copy read-only.
        let cloud = profile.deletingLastPathComponent().appendingPathComponent("steamuser")
        guard try DefaultState.type(cloud) == .typeDirectory else { return local }
        let restored = try contents(in: cloud, rules: rules, folder: holoFolder(in: cloud))
        return hasProgress(restored) ? restored : local
    }
    private func hasProgress(_ data: Contents) -> Bool {
        if game.id != HoloCureSaves.appID { return !data.isEmpty }
        return data.values.contains { file in
            file.url.lastPathComponent.caseInsensitiveCompare("save_n.dat") == .orderedSame &&
                ((try? files.attributesOfItem(atPath: file.url.path)[.size] as? NSNumber)?.intValue ?? 0) > 0
        }
    }

    private func snapshot(_ contents: Contents) -> Snapshot { contents.mapValues(\.hash) }
    private func copy(_ source: URL, to dest: URL, expected: String) throws {
        try files.copyItem(at: source, to: dest)
        guard try DefaultState.type(dest) == .typeRegular, try Release.digest(dest) == expected else {
            throw ManagerError("A save changed while it was being copied. Close the game and retry.")
        }
    }

    private func capture(_ source: Contents) throws -> Snapshot {
        try SaveLocations.ensureDirectory(objects)
        for file in source.values {
            let dest = object(file.hash)
            if let type = try DefaultState.type(dest) {
                guard type == .typeRegular, try Release.digest(dest) == file.hash else { throw ManagerError("A stored save failed verification.") }
            } else {
                let tmp = objects.appendingPathComponent(".new-" + UUID().uuidString)
                defer { try? files.removeItem(at: tmp) }
                try copy(file.url, to: tmp, expected: file.hash)
                try DefaultState.move(tmp, to: dest)
            }
        }
        return snapshot(source)
    }

    private func preserve(_ source: Contents, family: SaveFamily) throws {
        guard !source.isEmpty else { return }
        try SaveLocations.ensureDirectory(backupRoot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let identity = SHA256.hash(data: try encoder.encode(snapshot(source))).map { String(format: "%02x", $0) }.joined()
        var dest = backupRoot.appendingPathComponent(family.title + "-" + String(identity.prefix(16)))
        if try DefaultState.type(dest) == .typeDirectory {
            let matches = try source.allSatisfy { key, item in
                let file = try SaveLocations.destination(key, in: dest, createParents: false)
                return try DefaultState.type(file) == .typeRegular && Release.digest(file) == item.hash
            }
            if matches { return }
            dest = backupRoot.appendingPathComponent(family.title + "-" + UUID().uuidString)
        }
        let tmp = backupRoot.appendingPathComponent(".new-" + UUID().uuidString)
        try SaveLocations.ensureDirectory(tmp)
        defer { try? files.removeItem(at: tmp) }
        for (key, file) in source {
            let dest = try SaveLocations.destination(key, in: tmp, createParents: true)
            try copy(file.url, to: dest, expected: file.hash)
        }
        try DefaultState.move(tmp, to: dest)
    }

    // Each replayed file must still contain either the recorded old bytes or the intended
    // new bytes. A third value belongs to the player or Steam Cloud and is never replaced.
    private func replay(_ r: inout Record) throws {
        guard let p = r.pending else { return }
        guard let profile = try SaveLocations.profile(p.family, game: game) else { throw ManagerError("The destination Windows profile is missing.") }
        var folder = p.holoFolder
        if folder == nil && game.id == HoloCureSaves.appID {
            // Resume an alpha.13 transaction in the directory that version used.
            let local = try SaveLocations.destination(Self.holoLocal, in: profile, createParents: false)
            let low = try SaveLocations.destination(Self.holoLow, in: profile, createParents: false)
            folder = try DefaultState.type(local) == nil && DefaultState.type(low) == .typeDirectory ? Self.holoLow : Self.holoLocal
        }
        for key in Set(p.before.keys).union(p.wanted.keys).sorted() {
            let wanted = p.wanted[key]
            let physicalKey: String
            if let folder, key.lowercased().hasPrefix(Self.holoLocal.lowercased() + "/") {
                physicalKey = folder + key.dropFirst(Self.holoLocal.count)
            } else { physicalKey = key }
            let dest = try SaveLocations.destination(physicalKey, in: profile, createParents: wanted != nil)
            let type = try DefaultState.type(dest)
            guard type == nil || type == .typeRegular else { throw ManagerError("The local save \(key) points elsewhere.") }
            let actual = try type == nil ? nil : Release.digest(dest)
            if actual == wanted { continue }
            guard actual == p.before[key] else { throw ManagerError("A save changed during handover. The current files and checkpoint were preserved.") }
            let tmp = dest.deletingLastPathComponent().appendingPathComponent(".smm-save-" + UUID().uuidString)
            var discardTemporary = true
            defer { if discardTemporary { try? files.removeItem(at: tmp) } }
            if let wanted {
                try copy(object(wanted), to: tmp, expected: wanted)
                if actual == nil { try DefaultState.move(tmp, to: dest) }
                else {
                    guard renamex_np(tmp.path, dest.path, UInt32(RENAME_SWAP)) == 0 else { throw ManagerError("Could not exchange the saved game file.") }
                    if try Release.digest(tmp) != actual {
                        guard renamex_np(tmp.path, dest.path, UInt32(RENAME_SWAP)) == 0 else {
                            discardTemporary = false
                            throw ManagerError("The save changed during replacement. Both versions were kept at " + tmp.path + " and " + dest.path)

                        }
                        throw ManagerError("The game or Steam changed the destination while sharing.")
                    }
                }
            } else {
                try DefaultState.move(dest, to: tmp)
                if try Release.digest(tmp) != actual {
                    discardTemporary = false
                    try DefaultState.move(tmp, to: dest)
                    throw ManagerError("The game or Steam changed the destination while sharing.")
                }
            }
        }
        r.seen[p.family.rawValue] = p.wanted
        r.pending = nil
        try save(r)
    }

    private func apply(_ wanted: Snapshot, to family: SaveFamily, rules: [String], record r: inout Record, explicit: Bool = false) throws {
        let profile = try SaveLocations.profile(family, game: game), folder = try holoFolder(in: profile)
        let local = try contents(in: profile, rules: rules, folder: folder)
        var wantedSpelling = [String: String]()
        for key in wanted.keys {
            guard wantedSpelling.updateValue(key, forKey: key.lowercased()) == nil else { throw ManagerError("Ambiguous save names in the shared checkpoint.") }
        }
        var before = Snapshot()
        for (key, file) in local {
            let name = wantedSpelling[key.lowercased()] ?? key
            guard before.updateValue(file.hash, forKey: name) == nil else { throw ManagerError("Ambiguous local save names.") }
        }
        if before == wanted { r.seen[family.rawValue] = wanted; return }
        // A prior copy from SMM can be replaced. A distinct independent checkpoint gets
        // a readable backup before the first write, including when the player picks a source.
        if explicit || before != r.seen[family.rawValue] { try preserve(local, family: family) }
        _ = try capture(local)
        r.pending = Pending(family: family, before: before, wanted: wanted, holoFolder: folder)
        try save(r)
        try replay(&r)
    }

    private func migrateLegacy() throws -> Bool {
        guard game.id == HoloCureSaves.appID else { return false }
        let old = HoloCureSaves(game: game)
        return try old.isShared() && old.disable()
    }

    private func seed(_ selected: SaveFamily, rules: [String], record r: inout Record) throws {
        guard r.current == nil else { return }
        let selectedData = try sourceContents(selected, rules)
        if hasProgress(selectedData) { r.current = try capture(selectedData); return }
        var candidate: Contents?
        for family in SaveFamily.allCases where family != selected {
            let other = try sourceContents(family, rules)
            if !hasProgress(other) { continue }
            if let candidate, snapshot(candidate) != snapshot(other) {
                throw ManagerError("Two existing tools have different saves. In Prefixes choose Share From This Tool on the checkpoint you want.")
            }
            candidate = other
        }
        if let candidate { r.current = try capture(candidate) }
    }

    // A terminated game or an offline/manual update can leave newer data in the last
    // active prefix. A missing/archived prefix must not erase the durable checkpoint.
    private func refreshLast(_ r: inout Record, rules: [String]) throws {
        guard let last = r.last, try SaveLocations.profile(last, game: game) != nil else { return }
        let live = try contents(last, rules), current = snapshot(live)
        if !current.isEmpty, hasProgress(live) || (game.id != HoloCureSaves.appID && r.current != nil), current != r.seen[last.rawValue] {
            r.current = try capture(live)
            r.seen[last.rawValue] = current
        }
    }

    // Called under the game lock just before an archive or restore. A differently aged
    // prefix must not appear to have advanced since the last launch of this family.
    func prepareForPrefixMove(_ family: SaveFamily, archiving: Bool) throws {
        var record = try read()
        if record.pending?.family == family { try replay(&record) }
        guard record.last == family || record.seen[family.rawValue] != nil else { return }
        if record.last == family {
            let sharing = record.mode == .on || (record.mode == .automatic && Self.automatic(in: support))
            if archiving && sharing { try refreshLast(&record, rules: patterns(record)) }
            record.last = nil
        }
        record.seen.removeValue(forKey: family.rawValue)
        try save(record)
    }

    private func collect(_ r: Record) throws {
        guard r.pending == nil, try DefaultState.type(objects) == .typeDirectory else { return }
        let keep = Set((r.current ?? [:]).values)
        for url in try files.contentsOfDirectory(at: objects, includingPropertiesForKeys: nil) {
            let hash = "sha256:" + url.lastPathComponent
            if validHash(hash), !keep.contains(hash), try DefaultState.type(url) == .typeRegular { try files.removeItem(at: url) }
        }
    }

    private func distribute(_ r: inout Record, rules: [String], explicit: Bool = false) throws {
        guard let wanted = r.current else { return }
        for family in SaveFamily.allCases where try SaveLocations.profile(family, game: game) != nil {
            try apply(wanted, to: family, rules: rules, record: &r, explicit: explicit)
        }
        try save(r)
    }

    func setSharing(from family: SaveFamily, enabled: Bool) throws {
        try locked {
            var r = try read()
            let rules = try patterns(r)
            if !enabled { r.mode = .off; try save(r) }
            for tool in SaveFamily.allCases where try SaveLocations.profile(tool, game: game) != nil {
                try DefaultState.requireIdleWine(tool.prefix(game.root))
            }
            let migrated = try migrateLegacy()
            if migrated && r.current == nil { try seed(.crossover, rules: rules, record: &r) }
            if enabled && rules.isEmpty { throw ManagerError("Choose Add Save Folder first for this game.") }
            if enabled, let pending = r.pending {
                do { try replay(&r) } catch {
                    // The player explicitly picked a source after an interrupted handover.
                    // Materialise both journal snapshots before accepting the new choice.
                    for saved in [pending.before, pending.wanted] where !saved.isEmpty {
                        try preserve(saved.mapValues { SaveLocations.File(url: object($0), hash: $0) }, family: pending.family)
                    }
                    r.pending = nil
                    try save(r)
                }
            } else { try replay(&r) }
            if enabled {
                let source = try sourceContents(family, rules)
                guard hasProgress(source) else { throw ManagerError("This tool has no checkpoint in the selected locations yet.") }
                // The user has explicitly chosen this tool's copy.
                if let previous = r.current, previous != snapshot(source), !previous.isEmpty {
                    let snapshotFiles = previous.mapValues { SaveLocations.File(url: object($0), hash: $0) }
                    try preserve(snapshotFiles, family: r.last ?? family)
                }
                r.current = try capture(source); r.last = family; r.mode = .on
                r.seen[family.rawValue] = r.current
            } else {
                try refreshLast(&r, rules: rules)
            }
            try distribute(&r, rules: rules, explicit: enabled)
            if !enabled { r.mode = .off; r.last = nil; r.current = nil; r.seen = [:] }
            try save(r)
            try collect(r)
            clearError()
        }
    }

    func addFolder(_ folder: URL, family: SaveFamily) throws {
        try locked {
            guard let profile = try SaveLocations.profile(family, game: game) else { throw ManagerError("Start the game once with this tool first.") }
            let base = profile.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let target = folder.resolvingSymlinksInPath().standardizedFileURL.path
            guard target.hasPrefix(base), try DefaultState.type(folder) == .typeDirectory else { throw ManagerError("Choose the game's own save folder inside this Windows profile.") }
            let key = String(target.dropFirst(base.count))
            guard SaveLocations.valid(key) else { throw ManagerError("Choose a game-specific folder under AppData, Documents or Saved Games.") }
            var r = try read()
            if !r.folders.contains(key) { r.folders.append(key); try save(r) }
        }
    }

    func launch(_ family: SaveFamily, bootstrap: () throws -> Int32, play: () throws -> Int32) throws -> Int32 {
        let initial = try read()
        let rules = try patterns(initial)
        guard !rules.isEmpty else { return try play() }
        let enabled = initial.mode == .on || (initial.mode == .automatic && Self.automatic(in: support))
        let legacy = game.id == HoloCureSaves.appID && (try? HoloCureSaves(game: game).isShared()) == true
        if !enabled && !legacy && (initial.mode == .off || initial.current == nil) { return try play() }
        return try locked {
            var r = try read()
            let rules = try patterns(r)
            let migrated = try migrateLegacy()
            if migrated && r.current == nil { try seed(.crossover, rules: rules, record: &r) }
            let enabled = r.mode == .on || (r.mode == .automatic && Self.automatic(in: support))
            if !enabled {
                if r.mode == .off && !migrated { return try play() }
                if r.current != nil {
                    try replay(&r)
                    try refreshLast(&r, rules: rules)
                    try distribute(&r, rules: rules)
                    r.current = nil; r.last = nil; r.seen = [:]
                    try save(r); try collect(r)
                }
                return try play()
            }
            try replay(&r)
            try refreshLast(&r, rules: rules)
            do { try seed(family, rules: rules, record: &r) }
            catch let reason as SaveLocations.UnsupportedProfile {
                // On first use there is no agreed checkpoint to deliver. A legacy host
                // Documents link can keep working locally while the player chooses a folder.
                recordError("This game is using its existing local save. " + reason.localizedDescription)
                return try play()
            }
            let wanted = r.current ?? [:]
            let profile = try SaveLocations.profile(family, game: game)
            let readyFile = family == .hadron ? ".hadron-prefix-ready" : "system.reg"
            if !wanted.isEmpty, try profile == nil || DefaultState.type(family.prefix(game.root).appendingPathComponent(readyFile)) != .typeRegular {
                // Steam Cloud may have created user folders before Wine's first boot.
                // Save any incoming files before handing the prefix to its own initializer.
                let preboot = try contents(family, rules)
                if !preboot.isEmpty && snapshot(preboot) != wanted { try preserve(preboot, family: family) }
                try save(r)
                let status = try bootstrap()
                guard status == 0 else { throw ManagerError("The \(family.title) prefix could not be initialized for sharing (exit \(status)).") }
            }
            if try SaveLocations.profile(family, game: game) != nil {
                let local = try contents(family, rules)
                let value = snapshot(local)
                if let known = r.seen[family.rawValue], value != known, wanted == known, hasProgress(local) {
                    // Only this prefix advanced while the game was closed. If both
                    // sides changed, apply keeps this independent copy in Backups
                    // before delivering the active shared checkpoint.
                    r.current = try capture(local)
                }
                if let checkpoint = r.current { try apply(checkpoint, to: family, rules: rules, record: &r) }
            } else if !wanted.isEmpty { throw ManagerError("The runtime did not create a Windows profile. The shared checkpoint was kept.") }
            r.last = family
            try save(r)
            clearError()
            let status = try play()
            do {
                if try SaveLocations.profile(family, game: game) != nil {
                    let live = try contents(family, rules)
                    if (status == 0 || !live.isEmpty) && (hasProgress(live) || (game.id != HoloCureSaves.appID && r.current != nil)) {
                        r.current = try capture(live)
                        r.seen[family.rawValue] = r.current
                        try save(r); try collect(r)
                    }
                }
            } catch { recordError("The game exited. Its local save is still in " + family.title + ". " + error.localizedDescription) }
            return status
        }
    }
}

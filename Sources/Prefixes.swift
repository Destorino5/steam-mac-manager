import Darwin
import Foundation

struct GamePrefix: Identifiable {
    let appID: String
    let family: SaveFamily
    let url: URL
    let state: DefaultState
    var archivePhase: DefaultState.Phase? = nil
    var id: String { url.path }
    var saveFamily: SaveFamily? { archivePhase == nil ? family : nil }
    var isManagedArchive: Bool { family != .crossover && archivePhase == .archived }
    private static func archiveDate(_ name: String) -> Date? {
        let parts = name.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil else { return nil }
        return ISO8601DateFormatter().date(from: String(parts[0]).replacingOccurrences(of: ".", with: ":"))
    }
    private static func isArchiveName(_ name: String) -> Bool {
        // Bridgeplay archives created before alpha.18 used the UUID alone.
        UUID(uuidString: name) != nil || archiveDate(name) != nil
    }
    var label: String {
        let name = family == .crossover ? "Crossover" : family.title
        if isManagedArchive, let date = Self.archiveDate(url.lastPathComponent) {
            return "Archived " + name + " · " + date.formatted(date: .abbreviated, time: .standard)
        }
        if archivePhase != nil { return "Archived " + name }
        return family == .crossover ? name : name + " (managed)"
    }

    static func libraries(in steam: URL) -> [URL] {
        var urls = [steam]
        let vdf = steam.appendingPathComponent("steamapps/libraryfolders.vdf")
        if let text = try? String(contentsOf: vdf, encoding: .utf8),
           let regex = try? NSRegularExpression(pattern: #""path"\s+"((?:\\.|[^"\\])*)""#) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let path = String(text[range]).replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
                if path.hasPrefix("/") { urls.append(URL(fileURLWithPath: path)) }
            }
        }
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func list(in library: URL) -> [GamePrefix] {
        let root = library.appendingPathComponent("steamapps/compatdata")
        let live = (try? files.contentsOfDirectory(atPath: root.path)) ?? []
        let archives = root.appendingPathComponent("smm-default-archives")
        let archived = (try? DefaultState.type(archives)) == .typeDirectory ? (try? files.contentsOfDirectory(atPath: archives.path)) ?? [] : []
        return Set(live + archived).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { appID -> [GamePrefix] in
            guard !appID.isEmpty, appID.utf8.allSatisfy({ (48...57).contains($0) }) else { return [] }
            let dir = root.appendingPathComponent(appID)
            let state = DefaultState(root: dir)
            var entries = SaveFamily.allCases.compactMap { family -> GamePrefix? in
                let url = family.prefix(dir)
                var directory: ObjCBool = false
                let hasPrefix = files.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
                let hasState = family == .crossover && DefaultState.names.dropFirst().contains { files.fileExists(atPath: dir.appendingPathComponent($0).path) }
                guard hasPrefix || hasState else { return nil }
                return GamePrefix(appID: appID, family: family, url: url, state: state)
            }
            for family in SaveFamily.allCases where family != .crossover {
                let folder = managedArchives(family, in: state.root)
                guard (try? DefaultState.type(dir)) == .typeDirectory,
                      (try? DefaultState.type(folder)) == .typeDirectory else { continue }
                let stored = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                for archive in stored.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) where isArchiveName(archive.lastPathComponent) {
                    if (try? DefaultState.type(archive)) == .typeDirectory,
                       (try? DefaultState.type(archive.appendingPathComponent("pfx"))) == .typeDirectory {
                        entries.append(GamePrefix(appID: appID, family: family, url: archive, state: state, archivePhase: .archived))
                    }
                }
            }
            for (folder, archive) in (try? state.archives()) ?? [] {
                entries.append(GamePrefix(appID: appID, family: .crossover, url: folder, state: state, archivePhase: archive.phase))
            }
            return entries
        }
    }

    private static func managedArchives(_ family: SaveFamily, in root: URL) -> URL {
        root.appendingPathComponent("smm-" + family.rawValue + "-archives")
    }

    private func withManagedOffline<T>(_ action: () throws -> T) throws -> T {
        let data = url.deletingLastPathComponent()
        guard saveFamily != nil, family != .crossover,
              url.standardizedFileURL.path == family.prefix(state.root).standardizedFileURL.path,
              try DefaultState.type(state.root) == .typeDirectory, try DefaultState.type(data) == .typeDirectory,
              try DefaultState.type(url) == .typeDirectory else { throw ManagerError("The " + family.title + " prefix moved or points elsewhere.") }

        // Old HoloCure installations may link Hadron directly to a CrossOver save.
        if family == .hadron, appID == HoloCureSaves.appID, try HoloCureSaves(game: state).isShared() {
            return try state.offline(includeHadron: true, action)
        }
        let fd: Int32
        switch family {
        case .hadron: fd = try DefaultState.lock(data.appendingPathComponent(".hadron-prefix-lock"), owner: family.title)
        case .protium: fd = try ProtiumVersions.lockPrefix(data)
        case .bridgeplay: fd = try DefaultState.lock(data.appendingPathComponent(".notproton-prefix.lock"), owner: family.title)
        case .crossover: throw ManagerError("Use Crossover game recovery for this prefix.")
        }
        defer { close(fd) }
        try DefaultState.requireIdleWine(url)
        return try action()
    }

    func changeManagedArchive(using sharing: LocalGameSaves) throws {
        guard family != .crossover, appID == state.id, sharing.game.root.standardizedFileURL.path == state.root.standardizedFileURL.path else { throw ManagerError("Select a managed game prefix.") }
        let archives = Self.managedArchives(family, in: state.root)
        let live = family.prefix(state.root).deletingLastPathComponent()
        try sharing.locked {
            if isManagedArchive {
                guard url.deletingLastPathComponent().standardizedFileURL.path == archives.standardizedFileURL.path,
                      Self.isArchiveName(url.lastPathComponent), try DefaultState.type(archives) == .typeDirectory,
                      try DefaultState.type(url) == .typeDirectory, try DefaultState.type(url.appendingPathComponent("pfx")) == .typeDirectory else {
                    throw ManagerError("Unrecognised " + family.title + " archive.")
                }
                guard try DefaultState.type(live) == nil else { throw ManagerError("Archive the current " + family.title + " prefix first, then restore this one.") }
                try sharing.prepareForPrefixMove(family, archiving: false)
                try DefaultState.move(url, to: live)
            } else {
                try withManagedOffline {
                    if let type = try DefaultState.type(archives) {
                        guard type == .typeDirectory else { throw ManagerError("The " + family.title + " archive folder is occupied.") }
                    } else { try files.createDirectory(at: archives, withIntermediateDirectories: false) }
                    if family == .hadron, appID == HoloCureSaves.appID {
                        try HoloCureSaves(game: state).detachIfShared()
                    }
                    try sharing.prepareForPrefixMove(family, archiving: true)
                    let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: ".")
                    // Move all runtime state and local saves in one same-volume, no-overwrite rename.
                    try DefaultState.move(live, to: archives.appendingPathComponent(stamp + "_" + UUID().uuidString))
                }
            }
        }
    }

    func backup(to folder: URL) throws -> URL {
        if let live = saveFamily, live != .crossover {
            return try withManagedOffline { try copyPrefix(to: folder, materialiseSave: live == .hadron && appID == HoloCureSaves.appID) }
        }
        if appID == HoloCureSaves.appID, archivePhase == nil {
            return try state.offline(includeHadron: true) {
                return try copyPrefix(to: folder, materialiseSave: false)
            }
        }
        return try copyPrefix(to: folder, materialiseSave: false)
    }

    private func copyPrefix(to folder: URL, materialiseSave: Bool) throws -> URL {
        let source = url.resolvingSymlinksInPath().standardizedFileURL
        let parent = folder.resolvingSymlinksInPath().standardizedFileURL
        let excluded = appID == HoloCureSaves.appID && (saveFamily == .hadron || saveFamily == .crossover) ? state.root.resolvingSymlinksInPath().standardizedFileURL : source
        guard parent.path != excluded.path, !parent.path.hasPrefix(excluded.path + "/") else {
            throw ManagerError("Choose a backup folder outside the prefix.")
        }
        let name = "\(appID)-\(family.rawValue)-" + UUID().uuidString
        let staging = parent.appendingPathComponent("." + name)
        let destination = parent.appendingPathComponent(name)
        defer { try? files.removeItem(at: staging) }
        try runProcess("/usr/bin/ditto", [source.path, staging.path])
        if materialiseSave { try HoloCureSaves(game: state).materialiseBackup(in: staging) }
        try files.moveItem(at: staging, to: destination)
        return destination
    }
}

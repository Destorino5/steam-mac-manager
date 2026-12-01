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
    var isBridgeplayArchive: Bool { family == .bridgeplay && archivePhase == .archived }
    var label: String {
        let name = family == .crossover ? "Crossover" : family.title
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
            let bpArchives = dir.appendingPathComponent("smm-bridgeplay-archives")
            if (try? DefaultState.type(bpArchives)) == .typeDirectory {
                let stored = (try? files.contentsOfDirectory(at: bpArchives, includingPropertiesForKeys: nil)) ?? []
                for archive in stored.sorted(by: { $0.path < $1.path }) where UUID(uuidString: archive.lastPathComponent) != nil {
                    if (try? DefaultState.type(archive)) == .typeDirectory {
                        entries.append(GamePrefix(appID: appID, family: .bridgeplay, url: archive, state: state, archivePhase: .archived))
                    }
                }
            }
            for (folder, archive) in (try? state.archives()) ?? [] {
                entries.append(GamePrefix(appID: appID, family: .crossover, url: folder, state: state, archivePhase: archive.phase))
            }
            return entries
        }
    }

    private func withBridgeplayOffline<T>(_ action: () throws -> T) throws -> T {
        let parent = url.deletingLastPathComponent()
        guard try DefaultState.type(state.root) == .typeDirectory, try DefaultState.type(parent) == .typeDirectory,
              try DefaultState.type(url) == .typeDirectory, parent.lastPathComponent == "smm-bridgeplay" else { throw ManagerError("The Bridgeplay prefix moved or points elsewhere.") }
        let fd = open(parent.appendingPathComponent(".notproton-prefix.lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the Bridgeplay prefix lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ManagerError("Quit the Bridgeplay game before changing this prefix.") }
        try DefaultState.requireIdleWine(url)
        return try action()
    }

    func archiveBridgeplay() throws {
        try withBridgeplayOffline {
            let archives = state.root.appendingPathComponent("smm-bridgeplay-archives")
            if let type = try DefaultState.type(archives) {
                guard type == .typeDirectory else { throw ManagerError("The Bridgeplay archive folder is occupied.") }
            } else { try files.createDirectory(at: archives, withIntermediateDirectories: false) }
            // One exclusive rename keeps the Wine prefix, sidecars and local saves together.
            try DefaultState.move(url.deletingLastPathComponent(), to: archives.appendingPathComponent(UUID().uuidString))
        }
    }

    func restoreBridgeplay() throws {
        let archives = state.root.appendingPathComponent("smm-bridgeplay-archives")
        guard isBridgeplayArchive, url.deletingLastPathComponent().standardizedFileURL.path == archives.standardizedFileURL.path,
              try DefaultState.type(state.root) == .typeDirectory, try DefaultState.type(archives) == .typeDirectory,
              try DefaultState.type(url) == .typeDirectory, UUID(uuidString: url.lastPathComponent) != nil else { throw ManagerError("Unrecognised Bridgeplay archive.") }
        let target = state.root.appendingPathComponent("smm-bridgeplay")
        guard try DefaultState.type(target) == nil else { throw ManagerError("Archive the current Bridgeplay prefix first, then restore this one.") }
        try DefaultState.move(url, to: target)
    }

    func backup(to folder: URL) throws -> URL {
        if saveFamily == .protium {
            let data = url.deletingLastPathComponent()
            guard try DefaultState.type(data) == .typeDirectory, try DefaultState.type(url) == .typeDirectory else {
                throw ManagerError("The managed Protium prefix moved or points elsewhere.")
            }
            let fd = try ProtiumVersions.lockPrefix(data)
            defer { close(fd) }
            try DefaultState.requireIdleWine(url)
            return try copyPrefix(to: folder, materialiseSave: false)
        }
        if saveFamily == .bridgeplay { return try withBridgeplayOffline { try copyPrefix(to: folder, materialiseSave: false) } }
        if appID == HoloCureSaves.appID, archivePhase == nil {
            return try state.offline(includeHadron: true) {
                let parent = folder.resolvingSymlinksInPath().standardizedFileURL.path
                let live = state.root.resolvingSymlinksInPath().standardizedFileURL.path
                guard parent != live, !parent.hasPrefix(live + "/") else { throw ManagerError("Choose a backup folder outside both HoloCure prefixes.") }
                return try copyPrefix(to: folder, materialiseSave: saveFamily == .hadron)
            }
        }
        return try copyPrefix(to: folder, materialiseSave: false)
    }

    private func copyPrefix(to folder: URL, materialiseSave: Bool) throws -> URL {
        let source = url.resolvingSymlinksInPath().standardizedFileURL
        let parent = folder.resolvingSymlinksInPath().standardizedFileURL
        guard parent.path != source.path, !parent.path.hasPrefix(source.path + "/") else {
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

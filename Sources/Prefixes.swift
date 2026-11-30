import Foundation

struct GamePrefix: Identifiable {
    let appID: String
    let label: String
    let url: URL
    let state: DefaultState
    var archivePhase: DefaultState.Phase? = nil
    var id: String { url.path }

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
            var entries = [("Default", "pfx"), ("Hadron (managed)", "smm-hadron/pfx")].compactMap { label, path -> GamePrefix? in
                let url = dir.appendingPathComponent(path)
                var directory: ObjCBool = false
                let hasPrefix = files.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
                let hasState = label == "Default" && DefaultState.names.dropFirst().contains { files.fileExists(atPath: dir.appendingPathComponent($0).path) }
                guard hasPrefix || hasState else { return nil }
                return GamePrefix(appID: appID, label: label, url: url, state: state)
            }
            for (folder, archive) in (try? state.archives()) ?? [] {
                entries.append(GamePrefix(appID: appID, label: "Archived Default", url: folder, state: state, archivePhase: archive.phase))
            }
            return entries
        }
    }

    func backup(to folder: URL) throws -> URL {
        if appID == HoloCureSaves.appID, archivePhase == nil {
            return try state.offline(includeHadron: true) {
                let parent = folder.resolvingSymlinksInPath().standardizedFileURL.path
                let live = state.root.resolvingSymlinksInPath().standardizedFileURL.path
                guard parent != live, !parent.hasPrefix(live + "/") else { throw ManagerError("Choose a backup folder outside both HoloCure prefixes.") }
                return try copyPrefix(to: folder, materialiseSave: label == "Hadron (managed)")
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
        let name = "\(appID)-\(label == "Default" ? "default" : "hadron")-" + UUID().uuidString
        let staging = parent.appendingPathComponent("." + name)
        let destination = parent.appendingPathComponent(name)
        defer { try? files.removeItem(at: staging) }
        try runProcess("/usr/bin/ditto", [source.path, staging.path])
        if materialiseSave { try HoloCureSaves(game: state).materialiseBackup(in: staging) }
        try files.moveItem(at: staging, to: destination)
        return destination
    }
}

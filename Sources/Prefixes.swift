import Foundation

struct GamePrefix: Identifiable {
    let appID: String
    let label: String
    let url: URL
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
        let dirs = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.flatMap { dir -> [GamePrefix] in
            let appID = dir.lastPathComponent
            guard !appID.isEmpty, appID.utf8.allSatisfy({ (48...57).contains($0) }) else { return [] }
            return [("Default", "pfx"), ("Hadron (managed)", "smm-hadron/pfx")].compactMap { label, path in
                let url = dir.appendingPathComponent(path)
                var directory: ObjCBool = false
                guard files.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else { return nil }
                return GamePrefix(appID: appID, label: label, url: url)
            }
        }
    }

    func backup(to folder: URL) throws -> URL {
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
        try files.moveItem(at: staging, to: destination)
        return destination
    }
}

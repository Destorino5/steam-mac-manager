import Darwin
import Foundation

// Only the game folder and the state files used by the supported NotProton launcher are moved.
// In particular, its lock inodes must stay in place while they are held.
struct DefaultState {
    let root: URL
    var id: String { root.lastPathComponent }
    var archiveLibrary: URL { root.deletingLastPathComponent().appendingPathComponent("smm-default-archives") }
    var archiveRoot: URL { archiveLibrary.appendingPathComponent(id) }
    static let names = ["pfx", "notproton-build", "notproton-disable-hidraw", "notproton-drive-letters",
                        "notproton-game-drive", "notproton-healthy", "notproton-hidden-controllers",
                        "notproton-msync", "notproton-rebuild", "notproton-rebuild-exit", "notproton-run.log",
                        "notproton-switch", "notproton-variant"]

    static func type(_ url: URL) throws -> FileAttributeType? {
        do { return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
    }

    enum Phase: String, Codable { case archiving, archived, restoring, restored }
    struct Archive: Codable {
        var phase: Phase
        let appID: String
        let names: [String]
        func save(in folder: URL) throws {
            try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("state.json"), options: .atomic)
        }
    }

    func archive(at folder: URL) throws -> Archive {
        let record = folder.appendingPathComponent("state.json")
        guard folder.deletingLastPathComponent().standardizedFileURL.path == archiveRoot.standardizedFileURL.path,
              try Self.type(archiveLibrary) == .typeDirectory, try Self.type(archiveRoot) == .typeDirectory,
              try Self.type(folder) == .typeDirectory,
              try Self.type(record) == .typeRegular else { throw ManagerError("Unrecognised archive folder.") }
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: record))
        guard archive.appID == id, !archive.names.isEmpty, Set(archive.names).count == archive.names.count,
              Set(archive.names).isSubset(of: Set(Self.names)) else { throw ManagerError("Unrecognised archive record.") }
        return archive
    }

    func archives() throws -> [(URL, Archive)] {
        guard let libraryType = try Self.type(archiveLibrary) else { return [] }
        guard libraryType == .typeDirectory else { throw ManagerError("The library's archive location points elsewhere or is occupied.") }
        guard let type = try Self.type(archiveRoot) else { return [] }
        guard type == .typeDirectory else { throw ManagerError("The archive location is occupied.") }
        let folders = try files.contentsOfDirectory(at: archiveRoot, includingPropertiesForKeys: nil)
        return try folders.sorted { $0.lastPathComponent > $1.lastPathComponent }.filter {
            $0.lastPathComponent.hasPrefix("Default-")
        }.compactMap { folder in
            let record = try archive(at: folder)
            return record.phase == .restored ? nil : (folder, record)
        }
    }

    private func has(_ name: String, in folder: URL) throws -> Bool {
        guard let type = try Self.type(folder.appendingPathComponent(name)) else { return false }
        guard type == (name == "pfx" ? .typeDirectory : .typeRegular) else {
            throw ManagerError("\(name) points elsewhere or has an unexpected type. Its contents were kept in place.")
        }
        return true
    }

    func offline<T>(createRootIfMissing: Bool = false, includeHadron: Bool = false, _ action: () throws -> T) throws -> T {
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }),
              root.deletingLastPathComponent().lastPathComponent == "compatdata" else { throw ManagerError("Select a game in a Steam library first.") }
        if createRootIfMissing, try Self.type(root) == nil {
            do { try files.createDirectory(at: root, withIntermediateDirectories: false) }
            catch { guard try Self.type(root) == .typeDirectory else { throw error } }
        }
        guard try Self.type(root) == .typeDirectory else { throw ManagerError("This game's data folder is missing or points elsewhere.") }
        var locks = [Int32]()
        defer { for fd in locks { close(fd) } }
        var locksToTake = [(".notproton-rebuild.lock", "NotProton"), (".notproton-prefix.lock", "NotProton")]
        var prefixRoots = [root]
        let hadron = root.appendingPathComponent("smm-hadron")
        if includeHadron, let type = try Self.type(hadron) {
            guard type == .typeDirectory else { throw ManagerError("The managed Hadron data folder points elsewhere.") }
            locksToTake.append(("smm-hadron/.hadron-prefix-lock", "Hadron"))
            prefixRoots.append(hadron)
        }
        for (name, owner) in locksToTake {
            locks.append(try Self.lock(root.appendingPathComponent(name), owner: owner))
        }
        for base in prefixRoots {
            guard try has("pfx", in: base) else { continue }
            let prefix = base.appendingPathComponent("pfx")
            try Self.requireIdleWine(prefix)
        }
        return try action()
    }

    static func lock(_ file: URL, owner: String) throws -> Int32 {
        let fd = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open this game's " + owner + " lock.") }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw ManagerError(owner + " is using this game's prefix. Quit the game and wait for setup to finish.")
        }
        return fd
    }

    static func requireIdleWine(_ prefix: URL) throws {
        let attrs = try files.attributesOfItem(atPath: prefix.path)
        guard let dev = attrs[.systemNumber] as? NSNumber, let ino = attrs[.systemFileNumber] as? NSNumber else {
            throw ManagerError("Could not determine which Wine session owns the prefix.")
        }
        let server = "/tmp/.wine-\(getuid())/server-\(String(dev.uint64Value, radix: 16))-\(String(ino.uint64Value, radix: 16))"
        if files.fileExists(atPath: server) {
            let task = Process(), output = Pipe()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            task.arguments = ["-t", "+D", server]
            task.standardOutput = output; task.standardError = output
            try task.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard bytes.isEmpty, task.terminationStatus == 1 else {
                throw ManagerError("Wine may still be using this prefix. Close the game and its Wine tools, then retry.")
            }
        }
    }

    func startFresh() throws -> URL {
        try offline(includeHadron: id == HoloCureSaves.appID) {
            guard try !files.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix("pfx.replaced.") }) else {
                throw ManagerError("NotProton has an interrupted rebuild for this game. Complete its prefix recovery first.")
            }
            guard try !archives().contains(where: { $0.1.phase != .archived }) else {
                throw ManagerError("Finish the pending prefix operation in Prefixes first.")
            }
            let names = try Self.names.filter { try has($0, in: root) }
            guard !names.isEmpty else { throw ManagerError("There is no Crossover state to archive.") }
            try HoloCureSaves(game: self).detachIfShared()
            try files.createDirectory(at: archiveRoot, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let folder = archiveRoot.appendingPathComponent("Default-\(stamp)-\(UUID().uuidString.prefix(8))")
            let stage = archiveRoot.appendingPathComponent(".new-" + UUID().uuidString)
            try files.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: stage) }
            let record = Archive(phase: .archiving, appID: id, names: names)
            try record.save(in: stage)
            try Self.move(stage, to: folder)
            try finish(record, in: folder)
            return folder
        }
    }

    func resumeOrRestore(_ folder: URL) throws {
        _ = try archive(at: folder)
        try offline(createRootIfMissing: true) {
            var record = try archive(at: folder)
            if record.phase == .archived {
                guard try !archives().contains(where: { $0.1.phase != .archived }) else {
                    throw ManagerError("Finish the pending prefix operation first.")
                }
                guard try !Self.names.contains(where: { try has($0, in: root) }) else {
                    throw ManagerError("Archive the current Crossover state first. Both copies can then be kept.")
                }
                record.phase = .restoring
                try record.save(in: folder)
            }
            try finish(record, in: folder)
        }
    }

    static func move(_ source: URL, to destination: URL) throws {
        // Same volume. An unexpected new file at the destination must survive the move.
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw ManagerError("Could not move \(source.lastPathComponent). \(String(cString: strerror(errno)))")
        }
    }

    private func finish(_ record: Archive, in folder: URL) throws {
        guard record.phase == .archiving || record.phase == .restoring else { throw ManagerError("This operation already finished.") }
        let source = record.phase == .archiving ? root : folder
        let destination = record.phase == .archiving ? folder : root
        // Validate the whole plan before proceeding. After an interruption each entry must exist on exactly one side.
        var remaining = [String]()
        for name in record.names {
            let here = try has(name, in: source), there = try has(name, in: destination)
            guard here != there else { throw ManagerError("The interrupted operation found conflicting or missing copies of \(name). Reveal the archive to inspect it. Existing files were kept.") }
            if here { remaining.append(name) }
        }
        for name in remaining { try Self.move(source.appendingPathComponent(name), to: destination.appendingPathComponent(name)) }
        var finished = record
        finished.phase = record.phase == .archiving ? .archived : .restored
        try finished.save(in: folder)
    }
}

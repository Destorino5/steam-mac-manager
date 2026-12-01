import Darwin
import Foundation

struct HoloCureSaves {
    static let appID = "2420510"
    let game: DefaultState
    private let scopes = ["Local", "LocalLow"]
    private let hadronProfile = ["smm-hadron", "pfx", "drive_c", "users", "steamuser", "AppData"]

    private struct Save {
        let folder: URL
        let scope: String
        let profile: String
        let file: URL
    }

    private func requireGame() throws {
        guard game.id == Self.appID else { throw ManagerError("Save sharing is available for HoloCure (2420510).") }
    }

    // Inspect every prefix component before traversing it. The upstream profile aliases may
    // point at the same physical user, so only physical profiles participate in discovery.
    private func directory(_ parts: [String], from base: URL) throws -> URL? {
        var current = base
        for part in parts {
            current = current.appendingPathComponent(part)
            guard let type = try DefaultState.type(current) else { return nil }
            guard type == .typeDirectory else { throw ManagerError("The \(part) directory points elsewhere or has an unexpected type.") }
        }
        return current
    }

    private func named(_ name: String, in parent: URL) throws -> URL? {
        let matches = try files.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame
        }
        guard matches.count <= 1 else { throw ManagerError("More than one spelling of \(name) exists in the same folder. Reveal the prefix to inspect it.") }
        return matches.first
    }

    private func source(for link: URL? = nil) throws -> Save {
        var matches = [Save]()
        if let users = try directory(["pfx", "drive_c", "users"], from: game.root) {
            for user in try files.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) {
                guard try DefaultState.type(user) == .typeDirectory else { continue }
                for scope in scopes {
                    if let link, scope != link.deletingLastPathComponent().lastPathComponent { continue }
                    guard let parent = try directory(["AppData", scope], from: user),
                          let folder = try named("HoloCure", in: parent) else { continue }
                    guard try DefaultState.type(folder) == .typeDirectory else { throw ManagerError("The Crossover HoloCure folder points elsewhere or has an unexpected type.") }
                    guard let file = try named("save_n.dat", in: folder) else { continue }
                    guard try DefaultState.type(file) == .typeRegular,
                          ((try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0) > 0 else {
                        throw ManagerError("The Crossover save_n.dat is empty or has an unexpected type.")
                    }
                    let candidate = Save(folder: folder, scope: scope, profile: user.lastPathComponent, file: file)
                    if let link, try files.destinationOfSymbolicLink(atPath: link.path) != target(for: candidate) { continue }
                    matches.append(candidate)
                }
            }
        }
        guard matches.count == 1, let save = matches.first else {
            throw ManagerError(matches.isEmpty ? "No nonempty HoloCure save_n.dat was found in the Crossover prefix under AppData/Local or LocalLow." : "Multiple Crossover HoloCure saves were found. Reveal the Crossover prefix to identify the profile you play.")
        }
        return save
    }

    private func target(for save: Save) -> String {
        // Build from the known layout. Foundation can enumerate the same volume using
        // a different absolute spelling (for example /private/var and /var).
        let up = Array(repeating: "..", count: hadronProfile.count + 1)
        let down = ["pfx", "drive_c", "users", save.profile, "AppData", save.scope, save.folder.lastPathComponent]
        return (up + down).joined(separator: "/")
    }

    private func sameDirectory(_ a: URL, _ b: URL) -> Bool {
        var first = stat(), second = stat()
        return stat(a.path, &first) == 0 && stat(b.path, &second) == 0 &&
            first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    private func managedFolders() throws -> [URL] {
        var result = [URL]()
        for scope in scopes {
            if let parent = try directory(hadronProfile + [scope], from: game.root),
               let folder = try named("HoloCure", in: parent) { result.append(folder) }
        }
        return result
    }

    private func shared() throws -> (save: Save, link: URL)? {
        let links = try managedFolders().filter { try DefaultState.type($0) == .typeSymbolicLink }
        guard !links.isEmpty else { return nil }
        guard links.count == 1, let link = links.first else {
            throw ManagerError("Several managed HoloCure folder links exist. Reveal the prefix to inspect them.")
        }
        let save = try source(for: link)
        guard sameDirectory(link, save.folder) else {
            throw ManagerError("The managed HoloCure folder has an unrecognised link. Reveal the prefix to inspect it.")
        }
        return (save, link)
    }

    // Include every normal file and empty subdirectory. A link or special file is outside
    // the supported game layout. Verify bytes in both snapshots before publishing a copy.
    private func manifest(_ folder: URL) throws -> [String: String] {
        guard try DefaultState.type(folder) == .typeDirectory else { throw ManagerError("The HoloCure folder must be a real directory.") }
        var result = [String: String]()
        func walk(_ directory: URL, key: String) throws {
            for item in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let path = key + item.lastPathComponent
                switch try DefaultState.type(item) {
                case .typeDirectory:
                    result[path] = "directory"
                    try walk(item, key: path + "/")
                case .typeRegular: result[path] = try Release.digest(item)
                default: throw ManagerError("A HoloCure folder contains a link or special file. Its contents were kept in place.")
                }
            }
        }
        try walk(folder, key: "")
        return result
    }

    private func verifiedCopy(_ folder: URL, to copy: URL) throws {
        let original = try manifest(folder)
        try files.copyItem(at: folder, to: copy)
        guard try manifest(copy) == original, try manifest(folder) == original else {
            throw ManagerError("HoloCure files changed during the backup. Close the game and Steam, then retry.")
        }
    }

    private func exchange(_ stage: URL, _ live: URL) throws {
        guard renamex_np(stage.path, live.path, UInt32(RENAME_SWAP)) == 0 else {
            throw ManagerError("The library could not exchange these folders atomically. \(String(cString: strerror(errno)))")
        }
    }

    func enable() throws -> URL? {
        try requireGame()
        return try game.offline(includeHadron: true) {
            guard try !game.archives().contains(where: { $0.1.phase != .archived }) else {
                throw ManagerError("Finish the pending Crossover archive operation first.")
            }
            guard let appData = try directory(hadronProfile, from: game.root),
                  try DefaultState.type(game.root.appendingPathComponent("smm-hadron/pfx/.hadron-prefix-ready")) == .typeRegular else {
                throw ManagerError("Open HoloCure once with managed Hadron to initialise its profile, then quit the game and Steam.")
            }
            if try shared() != nil { return nil }
            let save = try source()
            let existing = try managedFolders()
            guard existing.allSatisfy({ $0.deletingLastPathComponent().lastPathComponent == save.scope }) else {
                throw ManagerError("Hadron has a HoloCure folder at a different AppData location. Reveal both prefixes before choosing which progress to use.")
            }
            let parent = appData.appendingPathComponent(save.scope)
            let live = existing.first ?? parent.appendingPathComponent(save.folder.lastPathComponent)
            if let old = existing.first { _ = try manifest(old) }

            try files.createDirectory(at: game.archiveRoot, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = game.archiveRoot.appendingPathComponent("HoloCure-\(stamp)-\(UUID().uuidString)")
            try files.createDirectory(at: backup, withIntermediateDirectories: false)
            try verifiedCopy(save.folder, to: backup.appendingPathComponent("Default"))
            if try DefaultState.type(parent) == nil { try files.createDirectory(at: parent, withIntermediateDirectories: false) }

            // The live CrossOver directory never moves. On exchange the old Hadron
            // directory becomes the backup, including any independent progress.
            let stage = backup.appendingPathComponent("Hadron")
            let relative = target(for: save)
            guard symlink(relative, stage.path) == 0 else {
                throw ManagerError("The library could not create the HoloCure folder link. \(String(cString: strerror(errno)))")
            }
            do {
                if existing.isEmpty { try DefaultState.move(stage, to: live) }
                else { try exchange(stage, live) }
            } catch {
                try? files.removeItem(at: stage)
                throw error
            }
            guard sameDirectory(live, save.folder) else {
                if existing.isEmpty { try DefaultState.move(live, to: stage) }
                else { try exchange(stage, live) }
                try? files.removeItem(at: stage)
                throw ManagerError("The managed path could not open the original HoloCure folder. The previous layout was restored.")
            }
            return backup
        }
    }

    // The caller holds both engines' locks. Replace the live link in a single operation.
    @discardableResult func detachIfShared() throws -> Bool {
        guard game.id == Self.appID, let (save, link) = try shared() else { return false }
        let stage = link.deletingLastPathComponent().appendingPathComponent(".smm-holocure-" + UUID().uuidString)
        defer { try? files.removeItem(at: stage) }
        try verifiedCopy(save.folder, to: stage)
        try exchange(stage, link)
        return true
    }

    func isShared() throws -> Bool {
        let appData = game.root.appendingPathComponent(hadronProfile.joined(separator: "/"))
        for scope in scopes {
            let parent = appData.appendingPathComponent(scope)
            if (try? DefaultState.type(parent)) == .typeDirectory,
               let folder = try named("HoloCure", in: parent), try DefaultState.type(folder) == .typeSymbolicLink {
                return try shared() != nil
            }
        }
        return false
    }

    func disable() throws -> Bool {
        try requireGame()
        return try game.offline(includeHadron: true) { try detachIfShared() }
    }

    // ditto preserves symlinks. Materialise the shared folder in the unpublished copy
    // so the resulting backup works independently of the live installation.
    func materialiseBackup(in staging: URL) throws {
        guard let (save, link) = try shared() else { return }
        let relative = ["drive_c", "users", "steamuser", "AppData", save.scope, link.lastPathComponent]
        let copy = relative.reduce(staging) { $0.appendingPathComponent($1) }
        guard try DefaultState.type(copy) == .typeSymbolicLink,
              try files.destinationOfSymbolicLink(atPath: copy.path) == target(for: save) else {
            throw ManagerError("The HoloCure link in the backup did not match the live prefix.")
        }
        try files.removeItem(at: copy)
        try verifiedCopy(save.folder, to: copy)
    }

    func report() -> [String] {
        func fingerprint(_ file: URL) throws -> String {
            let size = try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber
            let hash = try Release.digest(file)
            return "\(size?.uint64Value ?? 0) bytes · \(hash.prefix(19))"
        }
        var lines = [String]()
        do {
            let save = try source()
            lines.append("Crossover HoloCure \(save.scope)/\(save.file.lastPathComponent) = \(try fingerprint(save.file))")
        } catch { lines.append("Crossover HoloCure = \(error.localizedDescription)") }
        do {
            if try shared() != nil { lines.append("Managed Hadron HoloCure = sharing the Crossover save on this Mac") }
            else {
                var found = false
                for folder in try managedFolders() {
                    guard try DefaultState.type(folder) == .typeDirectory else { throw ManagerError("Unexpected game folder type.") }
                    if let file = try named("save_n.dat", in: folder), try DefaultState.type(file) == .typeRegular {
                        lines.append("Managed Hadron HoloCure \(folder.deletingLastPathComponent().lastPathComponent)/\(file.lastPathComponent) = \(try fingerprint(file))")
                        found = true
                    }
                }
                if !found { lines.append("Managed Hadron HoloCure = no independent save_n.dat found") }
            }
        } catch { lines.append("Managed Hadron HoloCure = \(error.localizedDescription)") }
        return lines
    }
}

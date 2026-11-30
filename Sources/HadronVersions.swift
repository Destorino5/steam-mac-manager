import Foundation
import Darwin

struct HadronBuild: Identifiable, Equatable {
    let version: String
    let id: String
    var label: String { "\(version) (\(id.split(separator: "-").last ?? ""))" }
}

struct HadronVersions {
    let config: Integration
    var root: URL { config.support.appendingPathComponent("Steam Mac Manager/Hadron") }
    var builds: URL { root.appendingPathComponent("Builds") }
    private var pointer: URL { config.tool.appendingPathComponent("runtime-path") }
    private var helper: URL { config.resources.appendingPathComponent("hadron-entry") }
    private let runtimePath = "Hadron.app/Contents/SharedSupport/runtime"
    private let bridgePath = "Support/valve/bridge"
    private let seal = "Hadron.app/Contents/_CodeSignature/CodeResources"

    private struct Receipt: Codable {
        let buildID: String
        let entryDigest: String
        let sealDigest: String
    }

    private static func receipt(in folder: URL) throws -> Receipt {
        let file = folder.appendingPathComponent("receipt.json")
        guard try DefaultState.type(file) == .typeRegular else { throw ManagerError("The staged Hadron receipt is missing.") }
        return try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: file))
    }

    static func validID(_ id: String) -> Bool {
        id.range(of: #"^[0-9]+(?:\.[0-9]+)+-[0-9a-f]{8}\z"#, options: .regularExpression) != nil
    }

    private func info(_ app: URL) throws -> HadronBuild {
        let runtime = app.appendingPathComponent("Contents/SharedSupport/runtime")
        func line(_ name: String) throws -> String {
            let url = runtime.appendingPathComponent(name)
            guard try DefaultState.type(url) == .typeRegular else { throw ManagerError("Hadron is missing \(name).") }
            return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines)
        }
        let version = try line("VERSION"), id = try line("BUILD-ID")
        let metadata = plist(app.appendingPathComponent("Contents/Info.plist"))
        guard Self.validID(id), id.components(separatedBy: "-").first == version,
              metadata["CFBundleIdentifier"] as? String == "com.broyojo.hadron",
              metadata["CFBundleShortVersionString"] as? String == version,
              files.isExecutableFile(atPath: runtime.appendingPathComponent("scripts/steam-run").path),
              files.isExecutableFile(atPath: runtime.appendingPathComponent("dist/bin/wine").path),
              files.isExecutableFile(atPath: runtime.appendingPathComponent("dist/bin/wineserver").path) else {
            throw ManagerError("This package does not match Hadron’s supported app and runtime layout.")
        }
        return HadronBuild(version: version, id: id)
    }

    // Existing installations record a single absolute app runtime. The Steam adapter still reads
    // just line one. Managed selections add the previous immutable build ID on line two.
    func selection() throws -> (current: String?, previous: String?) {
        guard let type = try DefaultState.type(pointer) else { return (nil, nil) }
        guard type == .typeRegular else { throw ManagerError("The managed runtime pointer is occupied.") }
        let lines = try String(contentsOf: pointer, encoding: .utf8).components(separatedBy: "\n")
        guard lines.count >= 2, lines.last == "", !lines[0].isEmpty else { throw ManagerError("The managed runtime pointer is incomplete.") }
        let path = lines[0], id = URL(fileURLWithPath: path).lastPathComponent
        if path == builds.appendingPathComponent(id).path, Self.validID(id) {
            guard lines.count == 3, lines[1].isEmpty || (Self.validID(lines[1]) && lines[1] != id) else {
                throw ManagerError("The recorded Hadron rollback build is invalid.")
            }
            return (id, lines[1].isEmpty ? nil : lines[1])
        }
        guard lines.count == 2, path.hasPrefix("/"), path.hasSuffix(".app/Contents/SharedSupport/runtime") else {
            throw ManagerError("The registered Hadron runtime location is unfamiliar.")
        }
        return (nil, nil)
    }

    private func directories(create: Bool) throws -> Bool {
        for dir in [root.deletingLastPathComponent(), root, builds] {
            if try DefaultState.type(dir) == nil {
                guard create else { return false }
                do { try files.createDirectory(at: dir, withIntermediateDirectories: false) }
                catch { guard try DefaultState.type(dir) == .typeDirectory else { throw error } }
            }
            guard try DefaultState.type(dir) == .typeDirectory else { throw ManagerError("The managed Hadron storage path points elsewhere.") }
        }
        return true
    }

    func staged() throws -> [HadronBuild] {
        guard try directories(create: false) else { return [] }
        return try Self.staged(in: builds)
    }

    static func staged(in builds: URL) throws -> [HadronBuild] {
        guard try DefaultState.type(builds) == .typeDirectory else { return [] }
        let folders = try files.contentsOfDirectory(at: builds, includingPropertiesForKeys: nil)
        return folders.compactMap { folder -> HadronBuild? in
            let id = folder.lastPathComponent
            guard Self.validID(id), (try? DefaultState.type(folder)) == .typeDirectory,
                  (try? Self.receipt(in: folder).buildID) == id else { return nil }
            return HadronBuild(version: String(id.prefix(while: { $0 != "-" })), id: id)
        }.sorted {
            let order = $0.version.compare($1.version, options: .numeric)
            return order == .orderedSame ? $0.id > $1.id : order == .orderedDescending
        }
    }

    static func launchDirectory(in support: URL, pin: String?) throws -> URL {
        let builds = support.appendingPathComponent("Steam Mac Manager/Hadron/Builds")
        guard let build = try staged(in: builds).first(where: { pin == nil || $0.id == pin }) else {
            throw ManagerError("The selected Hadron release is no longer staged. Stage it again in Runtimes.")
        }
        let dir = builds.appendingPathComponent(build.id)
        let entry = dir.appendingPathComponent("scripts/steam-run")
        let identity = dir.appendingPathComponent("Hadron.app/Contents/SharedSupport/runtime/BUILD-ID")
        guard try DefaultState.type(entry) == .typeRegular, files.isExecutableFile(atPath: entry.path),
              try Release.digest(entry) == Self.receipt(in: dir).entryDigest,
              try String(contentsOf: identity, encoding: .utf8).trimmingCharacters(in: .newlines) == build.id else {
            throw ManagerError("The staged Hadron release has changed. Stage its official package again.")
        }
        return dir
    }

    func verifyForSteam(_ id: String) throws {
        guard Self.validID(id) else { throw ManagerError("Invalid staged Hadron build ID.") }
        _ = try verified(builds.appendingPathComponent(id), id: id)
    }

    private func verified(_ folder: URL, id: String) throws -> HadronBuild {
        let app = folder.appendingPathComponent("Hadron.app")
        guard try DefaultState.type(folder) == .typeDirectory, try DefaultState.type(app) == .typeDirectory else {
            throw ManagerError("The selected Hadron build is missing.")
        }
        let build = try info(app)
        let entry = folder.appendingPathComponent("scripts/steam-run")
        let record = try Self.receipt(in: folder)
        guard build.id == id, try DefaultState.type(entry) == .typeRegular,
              files.isExecutableFile(atPath: entry.path),
              record.buildID == id, try Release.digest(entry) == record.entryDigest,
              try Release.digest(folder.appendingPathComponent(seal)) == record.sealDigest else {
            throw ManagerError("The saved Hadron build or its Steam entry differs from the staged copy.")
        }
        try runProcess("/usr/bin/codesign", ["--verify", "--strict", app.path])
        try Integration.prepareBridge(runtime: folder.appendingPathComponent(runtimePath),
                                      destination: folder.appendingPathComponent(bridgePath),
                                      cache: folder, allowDownload: false)
        return build
    }

    // An incomplete staging directory is never selectable. Concurrent callers publish with an
    // exclusive rename, then verify a winner using the same app signature and build identity.
    func stageApp(_ app: URL, version: String, repairWhenIdle: (() throws -> Void)? = nil) throws -> HadronBuild {
        let build = try info(app)
        guard build.version == version else { throw ManagerError("The Hadron app version differs from the selected release.") }
        _ = try directories(create: true)
        let destination = builds.appendingPathComponent(build.id)
        if try DefaultState.type(destination) != nil {
            do { return try verified(destination, id: build.id) }
            catch { guard let repairWhenIdle else { throw error }; try repairWhenIdle() }
        }
        try runProcess("/usr/bin/codesign", ["--verify", "--strict", app.path])
        let stage = builds.appendingPathComponent(".staging-" + UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        var discardStage = true
        defer { if discardStage { try? files.removeItem(at: stage) } }
        try runProcess("/usr/bin/ditto", [app.path, stage.appendingPathComponent("Hadron.app").path])
        let entry = stage.appendingPathComponent("scripts/steam-run")
        try files.createDirectory(at: entry.deletingLastPathComponent(), withIntermediateDirectories: false)
        try files.copyItem(at: helper, to: entry)
        let record = Receipt(buildID: build.id, entryDigest: try Release.digest(helper),
                             sealDigest: try Release.digest(app.appendingPathComponent("Contents/_CodeSignature/CodeResources")))
        try JSONEncoder().encode(record).write(to: stage.appendingPathComponent("receipt.json"))
        let upstream = config.support.appendingPathComponent("Hadron")
        let support = stage.appendingPathComponent("Support")
        try files.createDirectory(at: support, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: support.appendingPathComponent("games.conf"), withDestinationURL: upstream.appendingPathComponent("games.conf"))
        let work = stage.appendingPathComponent("Fetch")
        try Integration.prepareBridge(runtime: stage.appendingPathComponent(runtimePath),
                                      destination: stage.appendingPathComponent(bridgePath), cache: work,
                                      seed: upstream.appendingPathComponent("valve/bridge"))
        if try DefaultState.type(work) != nil { try files.removeItem(at: work) }
        _ = try verified(stage, id: build.id)
        do { try DefaultState.move(stage, to: destination) }
        catch {
            guard try DefaultState.type(destination) == .typeDirectory else { throw error }
            if let winner = try? verified(destination, id: build.id) { return winner }
            guard let repairWhenIdle else { throw ManagerError("Re-stage this build from Runtimes with Steam closed to repair it.") }
            try config.locked {
                try withIdleRuntime {
                    try repairWhenIdle()
                    if (try? verified(destination, id: build.id)) != nil { return }
                    guard try Self.receipt(in: destination).buildID == build.id else {
                        throw ManagerError("An unfamiliar folder occupies the staged build location.")
                    }
                    let kept = builds.appendingPathComponent(".recovered-" + build.id + "-" + UUID().uuidString)
                    guard renamex_np(stage.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                        throw ManagerError("Could not atomically replace the damaged Hadron build.")
                    }
                    // After the exchange this name holds the user's entire damaged copy.
                    discardStage = false
                    try DefaultState.move(stage, to: kept)
                }
            }
        }
        return build
    }

    func stageImage(_ image: URL, release: Release, repairWhenIdle: (() throws -> Void)? = nil) throws -> HadronBuild {
        guard let digest = try release.package(for: .hadron).digest else { throw ManagerError("The Hadron release has no published SHA-256.") }
        return try HadronDiskImage().stage(image, digest: digest) { volume in
            let app = volume.appendingPathComponent("Hadron.app")
            guard try DefaultState.type(app) == .typeDirectory else { throw ManagerError("The Hadron disk image is missing its app.") }
            return try stageApp(app, version: release.version, repairWhenIdle: repairWhenIdle)
        }
    }

    private func idle() throws {
        // The native entry holds launch.lock for the entire managed child process. Also cover
        // old registrations and orphaned Wine sessions after an interrupted Steam shutdown.
        let base = config.support.appendingPathComponent("Hadron/runtimes/.launches")
        var marks = [base]
        for dir in try files.contentsOfDirectory(at: builds, includingPropertiesForKeys: nil) where Self.validID(dir.lastPathComponent) {
            marks.append(dir.appendingPathComponent("Support/runtimes/.launches"))
        }
        for markDir in marks where try DefaultState.type(markDir) != nil {
            for name in try files.contentsOfDirectory(atPath: markDir.path) {
                if let pid = Int32(name.split(separator: ".").last ?? ""), pid > 0, kill(pid, 0) == 0 || errno == EPERM {
                    throw ManagerError("Hadron is still running. Quit the game and Steam before switching builds.")
                }
            }
        }
        for library in GamePrefix.libraries(in: config.support.appendingPathComponent("Steam")) {
            let data = library.appendingPathComponent("steamapps/compatdata")
            guard files.fileExists(atPath: data.path) else { continue }
            for id in try files.contentsOfDirectory(atPath: data.path) where !id.isEmpty && id.utf8.allSatisfy({ (48...57).contains($0) }) {
                let pfx = data.appendingPathComponent(id + "/smm-hadron/pfx")
                if try DefaultState.type(pfx) != nil { try DefaultState.requireIdleWine(pfx) }
            }
        }
    }

    private func withIdleRuntime(_ operation: () throws -> Void) throws {
        let fd = open(root.appendingPathComponent("launch.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the managed Hadron launch lock.") }
        defer { close(fd) }
        var statInfo = stat()
        guard fstat(fd, &statInfo) == 0, statInfo.st_mode & S_IFMT == S_IFREG, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw ManagerError("A managed Hadron launch is still active. Quit the game before switching builds.")
        }
        try idle()
        try operation()
    }

    func activate(_ target: String, rollback: Bool = false, requireSteamQuit: () throws -> Void) throws {
        guard Self.validID(target) else { throw ManagerError("Invalid Hadron build ID.") }
        try requireSteamQuit()
        try config.locked {
            let registration = try config.validateOwnedFiles()
            guard config.host == .notProton, registration.tool, registration.plugin else {
                throw ManagerError("Register Hadron on the Status page with NotProton as the Steam settings provider first.")
            }
            _ = try directories(create: true)
            try withIdleRuntime {
                let old = try selection()
                if rollback, old.previous != target { throw ManagerError("The previous Hadron build changed. Refresh Runtimes before rolling back.") }
                _ = try verified(builds.appendingPathComponent(target), id: target)
                if old.current == target { return }
                let previous: String
                if let selected = old.current { previous = selected }
                else {
                    guard try String(contentsOf: pointer, encoding: .utf8) == config.runtime.path + "\n" else {
                        throw ManagerError("The app supplying the current Hadron runtime moved. Refresh its registration before switching builds.")
                    }
                    let installed = try info(config.hadronApp)
                    previous = try stageApp(config.hadronApp, version: installed.version).id
                }
                try requireSteamQuit()
                try idle()
                let location = builds.appendingPathComponent(target).path
                let data = "\(location)\n\(previous == target ? "" : previous)\n"
                try Data(data.utf8).write(to: pointer, options: .atomic)
            }
        }
    }
}

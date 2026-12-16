import Darwin
import Foundation

struct FEXCheck {
    let game: DefaultState
    let support: URL
    static let module = "libarm64ecfex.dll"
    static let system32 = "drive_c/windows/system32"
    var prefix: URL { game.root.appendingPathComponent("pfx") }
    var target: URL { prefix.appendingPathComponent(Self.system32 + "/" + Self.module) }

    private func textFile(_ url: URL, limit: Int) -> String? {
        guard (try? DefaultState.type(url)) == .typeRegular, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        if size > UInt64(limit) { try? file.seek(toOffset: size - UInt64(limit)) } else { try? file.seek(toOffset: 0) }
        guard let bytes = try? file.read(upToCount: limit) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func stockFEXBuild(in folder: URL) -> String? {
        let record = textFile(folder.appendingPathComponent("notproton-build"), limit: 1024)?.components(separatedBy: .newlines) ?? []
        guard record.count >= 2, let build = record.first,
              build.range(of: #"^[0-9]+(?:\.[0-9]+)+(?:-fex)?$"#, options: .regularExpression) != nil,
              let rows = try? CrossOverRelease.definitions(in: support),
              rows.contains(where: { $0.build == build && $0.engine == .fex && $0.display == record[1] }) else { return nil }
        return build
    }

    private func template(_ build: String) -> URL {
        game.root.deletingLastPathComponent().appendingPathComponent("notproton-template/crossover-\(build)-aarch64-unix")
    }

    private func realDirectories(_ root: URL, _ relative: String) throws -> Bool {
        guard try DefaultState.type(root) == .typeDirectory else { return false }
        var folder = root
        for component in relative.split(separator: "/") {
            folder.appendPathComponent(String(component))
            if try DefaultState.type(folder) != .typeDirectory { return false }
        }
        return true
    }

    private func fileState(_ url: URL) -> String {
        do {
            switch try DefaultState.type(url) {
            case nil: return "absent"
            case .typeSymbolicLink: return files.fileExists(atPath: url.path) ? "symbolic link" : "broken symbolic link"
            case .typeRegular: return try Release.digest(url)
            default: return "unexpected file type"
            }
        } catch { return "unreadable" }
    }

    private func isWindowsDLL(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let dos = try file.read(upToCount: 64), dos.count == 64, dos.starts(with: [0x4d, 0x5a]) else { return false }
        let offset = dos[60..<64].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard offset >= 64 else { return false }
        try file.seek(toOffset: offset)
        guard let header = try file.read(upToCount: 24), header.count == 24 else { return false }
        return header.starts(with: [0x50, 0x45, 0, 0]) && header[23] & 0x20 != 0
    }

    private func logEvents(_ filename: String, in folder: URL) -> [String] {
        guard let log = textFile(folder.appendingPathComponent(filename), limit: 262144) else { return [] }
        var events = [String]()
        let gameRoot = game.root.standardizedFileURL.path
        let managedRoot = game.root.appendingPathComponent("smm-hadron").standardizedFileURL.path
        for raw in log.split(separator: "\n") {
            let line = String(raw)
            if line.hasPrefix("=== notproton run ") || line.hasPrefix("=== hadron steam-run ") {
                let time = line.range(of: #"\b[0-9]{2}:[0-9]{2}:[0-9]{2}\b"#, options: .regularExpression).map { String(line[$0]) } ?? "time unknown"
                events.append("launch \(time)")
            } else if let match = line.range(of: #"^runner: build [0-9]+(?:\.[0-9]+)+(?:-fex)? \(CrossOver [A-Za-z0-9 ._-]+\) at "#, options: .regularExpression) {
                events.append("CrossOver runner = " + String(line[match].dropFirst("runner: build ".count).dropLast(4)))
            } else if line.hasPrefix("=== smm-fex "), line.hasSuffix(" ===") {
                let words = line.split(separator: " ")
                if words.count == 5, ["run", "waitforexitandrun"].contains(String(words[2])),
                   GuardResult(rawValue: String(words[3])) != nil {
                    events.append("FEX preflight " + String(words[2]) + " = " + String(words[3]))
                }
            } else if line.hasPrefix("STEAM_COMPAT_DATA_PATH=") {
                let path = URL(fileURLWithPath: String(line.dropFirst("STEAM_COMPAT_DATA_PATH=".count))).standardizedFileURL.path
                let location = path == gameRoot ? "Crossover" : path == managedRoot ? "Hadron (managed)" : "another location"
                let entry = "Steam data path = \(location)"
                if events.last != entry { events.append(entry) }
            } else if line.contains("load_arm64ec_module"), line.contains(Self.module), line.contains("c0000135") {
                events.append("FEX module load failed (c0000135)")
            } else if let match = line.range(of: #"^=== (game|helper) exited status=[0-9]+"#, options: .regularExpression) {
                events.append(String(line[match].dropFirst(4)))
            }
        }
        return Array(events.suffix(24))
    }

    private func registry(_ prefix: URL) throws -> FEXRegistry {
        let url = prefix.appendingPathComponent("system.reg")
        guard try DefaultState.type(prefix) == .typeDirectory, try DefaultState.type(url) == .typeRegular else {
            throw ManagerError("The prefix has no regular Wine system.reg.")
        }
        return try FEXRegistry(Data(contentsOf: url))
    }

    private func selectors(in prefix: URL, label: String) -> String {
        guard let hive = try? registry(prefix) else { return "\(label) translator settings = unavailable" }
        let values = FEXRegistry.CPU.allCases.map { cpu in
            let readable = files.isReadableFile(atPath: prefix.appendingPathComponent(Self.system32 + "/" + cpu.stock).path)
            return "\(cpu.rawValue)=\(hive.summary(cpu)) (\(cpu.stock) \(readable ? "present" : "absent or unreadable"))"
        }
        return "\(label) translator settings = " + values.joined(separator: ", ")
    }

    func report(archive requested: URL? = nil) -> String {
        let managed = game.root.appendingPathComponent("smm-hadron")
        var lines = ["Steam Mac Manager · App \(game.id)", "Captured \(ISO8601DateFormatter().string(from: Date()))",
                     "Crossover FEX module = \(fileState(target))",
                     "Managed Hadron FEX module = \(fileState(managed.appendingPathComponent("pfx/" + Self.system32 + "/" + Self.module)))"]
        lines.append(selectors(in: prefix, label: "Crossover"))
        lines.append(selectors(in: managed.appendingPathComponent("pfx"), label: "Managed Hadron"))
        let complete = ((try? game.archives()) ?? []).filter { $0.1.phase == .archived }
        let selected = requested.flatMap { url in complete.first { $0.0.standardizedFileURL.path == url.standardizedFileURL.path } } ?? complete.first
        if let (folder, _) = selected {
            lines.append("Archived Crossover = \(folder.lastPathComponent)")
            lines.append(selectors(in: folder.appendingPathComponent("pfx"), label: "Archived Crossover"))
        }
        if let build = stockFEXBuild(in: game.root) {
            lines.append("Recorded CrossOver FEX build = \(build)")
            if (try? DefaultState.type(game.root.appendingPathComponent("notproton-variant"))) == nil {
                lines.append(selectors(in: template(build).appendingPathComponent("pfx"), label: "Stock template"))
                lines.append("Stock template FEX module = \(fileState(template(build).appendingPathComponent("pfx/" + Self.system32 + "/" + Self.module)))")
            } else { lines.append("A runner variant is recorded") }
        } else { lines.append("No matching deployed FEX build in the Crossover build record") }
        for (label, folder) in [("Crossover", game.root), ("Managed Hadron", managed)] {
            let marker = folder.appendingPathComponent("pfx/.hadron-prefix-ready")
            lines.append("\(label) Hadron ready marker = \((try? DefaultState.type(marker)) == .typeRegular ? "present" : "absent")")
            for file in ["notproton-run.log", "hadron-run.log"] {
                let events = logEvents(file, in: folder)
                if !events.isEmpty { lines.append("\(label)/\(file)\n  " + events.joined(separator: "\n  ")) }
            }
        }
        let protium = game.root.appendingPathComponent("smm-protium/smm-protium-build")
        if (try? DefaultState.type(protium)) == .typeRegular,
           let raw = try? String(contentsOf: protium, encoding: .utf8) {
            let version = raw.trimmingCharacters(in: .newlines)
            if ProtiumVersions.valid(version) { lines.append("Last managed Protium launch = " + version) }
        }
        let buildNote = managed.appendingPathComponent("smm-hadron-build")
        if (try? DefaultState.type(buildNote)) == .typeRegular,
           let raw = try? String(contentsOf: buildNote, encoding: .utf8) {
            let fields = raw.split(separator: "\n")
            if fields.count == 2, HadronVersions.validID(String(fields[0])), ["run", "waitforexitandrun"].contains(String(fields[1])) {
                lines.append("Last managed Hadron launch = \(fields[0]) (\(fields[1]))")
            }
        }
        if game.id == HoloCureSaves.appID { lines += HoloCureSaves(game: game).report() }
        lines += LocalGameSaves(game: game, support: support).report()
        return lines.joined(separator: "\n")
    }

    enum Repair {
        case settings(backup: URL), module, alreadyMatches
    }

    enum GuardResult: String { case repaired, matched, uninitialised, skipped, deferred }

    func beforeLaunch(build: String, verb: String, variant: String?) {
        let result: GuardResult
        if (try? DefaultState.type(prefix)) == nil { // A first launch belongs to NotProton's seeder.
            result = .uninitialised
        } else if !(variant ?? "").isEmpty || stockFEXBuild(in: game.root) != build {
            result = .skipped
        } else if files.fileExists(atPath: support.appendingPathComponent(
            "notproton/runners/crossover-\(build)/CrossOver/lib/apple_crossarchitecture/wine/aarch64-windows/libcrossarchitecture.dll").path) {
            // Newer runners own their CPU selection, including the Automatic setting.
            result = .skipped
        } else if (try? registry(prefix).usesStockNames) == true {
            result = .matched
        } else {
            do {
                switch try repair(selectedBuild: build) {
                case .settings: result = .repaired
                case .alreadyMatches: result = .matched
                case .module: result = .skipped
                }
            } catch { result = .deferred }
        }
        // Add one fixed-vocabulary event for the existing switch report; never follow a log symlink.
        let log = game.root.appendingPathComponent("notproton-run.log")
        let fd = open(log.path, O_WRONLY | O_APPEND | O_CREAT | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        let data = Data(("=== smm-fex " + verb + " " + result.rawValue + " ===\n").utf8)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    func repair(selectedBuild: String? = nil) throws -> Repair {
        try game.offline {
            guard try !game.archives().contains(where: { $0.1.phase != .archived }) else { throw ManagerError("Finish the pending prefix operation first.") }
            guard let build = stockFEXBuild(in: game.root), selectedBuild == nil || selectedBuild == build,
                  try DefaultState.type(game.root.appendingPathComponent("notproton-variant")) == nil else {
                throw ManagerError("This repair needs a Crossover prefix from a matching stock CrossOver FEX build.")
            }
            let slot = template(build), stock = slot.appendingPathComponent("pfx")
            guard try realDirectories(prefix, Self.system32),
                  try realDirectories(slot.deletingLastPathComponent(), slot.lastPathComponent + "/pfx/" + Self.system32),
                  try DefaultState.type(slot.appendingPathComponent("ready")) == .typeRegular,
                  try DefaultState.type(prefix.appendingPathComponent(".hadron-prefix-ready")) == nil else {
                throw ManagerError("A recognised CrossOver prefix and its local stock FEX template are required.")
            }
            let reference = try registry(stock), current = try registry(prefix)
            if reference.usesStockNames {
                let repaired = try current.matchingStock(reference)
                for cpu in FEXRegistry.CPU.allCases {
                    let relative = Self.system32 + "/" + cpu.stock
                    let live = prefix.appendingPathComponent(relative).resolvingSymlinksInPath()
                    let known = stock.appendingPathComponent(relative).resolvingSymlinksInPath()
                    guard try DefaultState.type(live) == .typeRegular, try DefaultState.type(known) == .typeRegular,
                          try isWindowsDLL(known), files.contentsEqual(atPath: live.path, andPath: known.path) else {
                        throw ManagerError("Could not match \(cpu.stock) in the Crossover prefix to the local CrossOver FEX template. Copy the switch report.")
                    }
                }
                guard repaired != current.bytes else { return .alreadyMatches }
                return .settings(backup: try replaceRegistry(current.bytes, with: repaired, automatic: selectedBuild != nil))
            }
            // Some builds really do select and ship the named FEX module. Keep the verified file repair for those builds.
            guard selectedBuild == nil, reference.name(.amd64) == Self.module, current.name(.amd64) == Self.module,
                  try DefaultState.type(target) == nil else {
                throw ManagerError("This prefix and its template do not match a supported FEX repair. Copy the switch report.")
            }
            try restoreNamedModule(build: build, stock: stock)
            return .module
        }
    }

    private func replaceRegistry(_ original: Data, with replacement: Data, automatic: Bool) throws -> URL {
        let hive = prefix.appendingPathComponent("system.reg")
        let token = UUID().uuidString
        let folder = game.archiveRoot.appendingPathComponent(automatic ? "FEX-preflight" : "FEX-registry-" + token)
        if let exists = try DefaultState.type(folder), exists != .typeDirectory { throw ManagerError("The registry backup folder is occupied.") }
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let backup = folder.appendingPathComponent("system.reg")
        if let exists = try DefaultState.type(backup), exists != .typeRegular { throw ManagerError("The registry backup location is occupied.") }
        let pending = folder.appendingPathComponent(".registry-" + token)
        defer { try? files.removeItem(at: pending) }
        try files.copyItem(at: hive, to: pending)
        guard try Data(contentsOf: pending) == original else { throw ManagerError("The Crossover prefix changed while the registry backup was being made. Retry with the game closed.") }
        // Keep one complete previous hive for automatic checks, including repeated game exits.
        guard rename(pending.path, backup.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let stage = prefix.appendingPathComponent(".smm-registry-" + token)
        defer { try? files.removeItem(at: stage) }
        try files.copyItem(at: backup, to: stage)
        let file = try FileHandle(forWritingTo: stage)
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: replacement)
        try file.synchronize()
        try file.close()
        guard try DefaultState.type(hive) == .typeRegular, try Data(contentsOf: hive) == original else {
            throw ManagerError("The registry changed during the repair. Its current contents were kept.")
        }
        // The staging file retains the original permissions. One rename publishes both value edits.
        guard rename(stage.path, hive.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return backup
    }

    private func restoreNamedModule(build: String, stock: URL) throws {
        let sourceDir = stock.appendingPathComponent(Self.system32)
        let source = sourceDir.appendingPathComponent(Self.module)
        let runner = support.appendingPathComponent("notproton/runners/crossover-\(build)/CrossOver")
        let dll = "lib/wine/aarch64-windows/" + Self.module
        // The template supplies the prefix representation. Independent bytes in the deployed build corroborate it.
        guard try DefaultState.type(source) == .typeRegular,
              try DefaultState.type(runner.appendingPathComponent(dll)) == .typeRegular,
              try DefaultState.type(prefix.appendingPathComponent("system.reg")) == .typeRegular,
              try DefaultState.type(target.deletingLastPathComponent().appendingPathComponent("ntdll.dll")) == .typeRegular,
              try DefaultState.type(sourceDir.appendingPathComponent("ntdll.dll")) == .typeRegular,
              files.contentsEqual(atPath: sourceDir.appendingPathComponent("ntdll.dll").path, andPath: target.deletingLastPathComponent().appendingPathComponent("ntdll.dll").path),
              files.contentsEqual(atPath: source.path, andPath: runner.appendingPathComponent(dll).path) else {
            throw ManagerError("Could not verify a matching copy in the local NotProton template and deployed CrossOver build. On the Crossover row, choose Game State → Copy Switch Report or Archive & Start Fresh.")
        }
        let stage = target.deletingLastPathComponent().appendingPathComponent(".smm-fex-" + UUID().uuidString)
        defer { try? files.removeItem(at: stage) }
        try files.copyItem(at: source, to: stage)
        guard try isWindowsDLL(stage),
              files.contentsEqual(atPath: stage.path, andPath: runner.appendingPathComponent(dll).path) else {
            throw ManagerError("The local FEX module could not be verified.")
        }
        try DefaultState.move(stage, to: target)
    }
}

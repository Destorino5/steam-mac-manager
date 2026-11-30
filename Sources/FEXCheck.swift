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

    private func stockFEXBuild() -> String? {
        let record = textFile(game.root.appendingPathComponent("notproton-build"), limit: 1024)?.components(separatedBy: .newlines) ?? []
        guard record.count >= 2, let build = record.first,
              build.range(of: #"^[0-9]+(?:\.[0-9]+)+-fex$"#, options: .regularExpression) != nil,
              let table = textFile(support.appendingPathComponent("notproton/tools"), limit: 65536),
              table.split(separator: "\n").contains(where: { row in
                  let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
                  return fields.count == 4 && fields[1] == build && fields[2] == "fex" && fields[3] == record[1]
              }) else { return nil }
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
            } else if line.hasPrefix("STEAM_COMPAT_DATA_PATH=") {
                let path = URL(fileURLWithPath: String(line.dropFirst("STEAM_COMPAT_DATA_PATH=".count))).standardizedFileURL.path
                let location = path == gameRoot ? "Default" : path == managedRoot ? "Hadron (managed)" : "another location"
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

    func report() -> String {
        let managed = game.root.appendingPathComponent("smm-hadron")
        var lines = ["Steam Mac Manager · App \(game.id)", "Captured \(ISO8601DateFormatter().string(from: Date()))",
                     "Default FEX module = \(fileState(target))",
                     "Managed Hadron FEX module = \(fileState(managed.appendingPathComponent("pfx/" + Self.system32 + "/" + Self.module)))"]
        if let build = stockFEXBuild() {
            lines.append("Recorded CrossOver FEX build = \(build)")
            if (try? DefaultState.type(game.root.appendingPathComponent("notproton-variant"))) == nil {
                lines.append("Stock template FEX module = \(fileState(template(build).appendingPathComponent("pfx/" + Self.system32 + "/" + Self.module)))")
            } else { lines.append("A runner variant is recorded") }
        } else { lines.append("No matching deployed FEX build in the Default build record") }
        for (label, folder) in [("Default", game.root), ("Managed Hadron", managed)] {
            let marker = folder.appendingPathComponent("pfx/.hadron-prefix-ready")
            lines.append("\(label) Hadron ready marker = \((try? DefaultState.type(marker)) == .typeRegular ? "present" : "absent")")
            for file in ["notproton-run.log", "hadron-run.log"] {
                let events = logEvents(file, in: folder)
                if !events.isEmpty { lines.append("\(label)/\(file)\n  " + events.joined(separator: "\n  ")) }
            }
        }
        return lines.joined(separator: "\n")
    }

    func restoreMissingModule() throws {
        try game.offline {
            guard try !game.archives().contains(where: { $0.1.phase != .archived }) else { throw ManagerError("Finish the pending prefix operation first.") }
            guard let build = stockFEXBuild(), try DefaultState.type(game.root.appendingPathComponent("notproton-variant")) == nil else {
                throw ManagerError("This repair needs an existing Default prefix from a matching stock CrossOver FEX build.")
            }
            guard try realDirectories(prefix, Self.system32), try DefaultState.type(target) == nil else {
                throw ManagerError("The module already exists, or its destination is missing or linked. Use Copy Switch Report to check the prefix.")
            }
            let slot = template(build), sourceDir = slot.appendingPathComponent("pfx/" + Self.system32)
            let source = sourceDir.appendingPathComponent(Self.module)
            let runner = support.appendingPathComponent("notproton/runners/crossover-\(build)/CrossOver")
            let dll = "lib/wine/aarch64-windows/" + Self.module
            // The template supplies the prefix representation. Independent bytes in the deployed build corroborate it.
            guard try realDirectories(slot.deletingLastPathComponent(), slot.lastPathComponent + "/pfx/" + Self.system32),
                  try DefaultState.type(slot.appendingPathComponent("ready")) == .typeRegular,
                  try DefaultState.type(source) == .typeRegular,
                  try DefaultState.type(runner.appendingPathComponent(dll)) == .typeRegular,
                  try DefaultState.type(prefix.appendingPathComponent("system.reg")) == .typeRegular,
                  try DefaultState.type(target.deletingLastPathComponent().appendingPathComponent("ntdll.dll")) == .typeRegular,
                  try DefaultState.type(sourceDir.appendingPathComponent("ntdll.dll")) == .typeRegular,
                  files.contentsEqual(atPath: sourceDir.appendingPathComponent("ntdll.dll").path, andPath: target.deletingLastPathComponent().appendingPathComponent("ntdll.dll").path),
                  files.contentsEqual(atPath: source.path, andPath: runner.appendingPathComponent(dll).path) else {
                throw ManagerError("Could not verify a matching copy in the local NotProton template and deployed CrossOver build. Use Copy Switch Report or Archive Default & Start Fresh.")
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
}

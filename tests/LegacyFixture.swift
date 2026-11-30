import Darwin
import Foundation

// Historical install and update operations are used solely to construct pre-migration fixtures.
extension Integration {
    func install(prepare: () throws -> Void) throws {
        try locked {
            guard host == .notProton else { throw ManagerError("Use Install, Update or Repair in NotProton, then refresh here.") }
            let present = try validateOwnedFiles()
            let keepSelected = try present.tool && HadronVersions(config: self).selection().current != nil
            if !keepSelected {
                guard files.isExecutableFile(atPath: runtime.appendingPathComponent("scripts/steam-run").path) else {
                    throw ManagerError("Install the official Hadron.app in Applications first.")
                }
                try prepare()
            }
            guard host == .notProton else {
                throw ManagerError("Steam's settings provider changed during setup. Refresh local status before registering.")
            }
            let location = Data((runtime.path + "\n").utf8)
            try files.createDirectory(at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            let stage = tool.deletingLastPathComponent().appendingPathComponent(".smm-" + UUID().uuidString)
            defer { try? files.removeItem(at: stage) }
            if !present.tool {
                try files.copyItem(at: resources.appendingPathComponent("tool"), to: stage)
                try location.write(to: stage.appendingPathComponent("runtime-path"))
                try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.appendingPathComponent("run").path)
            }
            try installPanel()
            do {
                if present.tool {
                    if !keepSelected { try location.write(to: tool.appendingPathComponent("runtime-path"), options: .atomic) }
                    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.appendingPathComponent("run").path)
                } else {
                    try files.moveItem(at: stage, to: tool)
                }
            } catch {
                if !present.plugin { try? files.removeItem(at: plugin) }
                throw error
            }
        }
    }

    func remove() throws {
        try locked {
            let present = try validateOwnedFiles()
            if present.tool { try files.removeItem(at: tool) }
            let choicesEnabled = (try? String(contentsOf: support.appendingPathComponent("Steam Mac Manager/per-game-tools"), encoding: .utf8)) == "1\n"
            if present.plugin && !choicesEnabled { try files.removeItem(at: plugin) }
        }
    }

    func prepareBridge() throws {
        let bridge = support.appendingPathComponent("Hadron/valve/bridge")
        let cache = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Hadron/valve")
        try Self.prepareBridge(runtime: runtime, destination: bridge, cache: cache)
    }

}

extension FEXTool {
    static func deployed(in support: URL) -> [Self] {
        let file = support.appendingPathComponent("notproton/tools")
        let table = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        var entries = [Self]()
        for row in table.split(separator: "\n") {
            let fields = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, fields[2] == "fex" else { continue }
            let entry = Self(source: fields[0], build: fields[1], display: fields[3])
            if entry.valid && !entries.contains(where: { $0.id == entry.id }) { entries.append(entry) }
        }
        return entries
    }

    static func installed(in tools: URL) -> [Self] {
        let dirs = (try? files.contentsOfDirectory(at: tools, includingPropertiesForKeys: nil)) ?? []
        return dirs.filter { $0.lastPathComponent.hasPrefix("smm-proton-") }.compactMap { try? read(at: $0, verify: false).tool }
    }

    func stockRunner(in tools: URL, support: URL) throws -> URL {
        guard Self.deployed(in: support).contains(self) else { throw ManagerError("Re-register this CrossOver FEX build after updating NotProton.") }
        let stock = tools.appendingPathComponent(source)
        let run = stock.appendingPathComponent("run")
        guard try DefaultState.type(stock) == .typeDirectory, try DefaultState.type(run) == .typeRegular,
              files.isExecutableFile(atPath: run.path),
              (try? String(contentsOf: stock.appendingPathComponent("build"), encoding: .utf8)) == build + "\n",
              (try? String(contentsOf: stock.appendingPathComponent("flavor"), encoding: .utf8)) == "fex\n" else {
            throw ManagerError("Open Steam once with NotProton enabled so it can write the matching stock FEX runner.")
        }
        return run
    }

    func register(in tools: URL, support: URL, binary: URL) throws {
        _ = try stockRunner(in: tools, support: support)
        let target = tools.appendingPathComponent(id)
        let present = try DefaultState.type(target) != nil
        if present { _ = try Self.read(at: target, verify: true) }
        let stage = tools.appendingPathComponent(".smm-fex-" + UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let run = stage.appendingPathComponent("run")
        try files.copyItem(at: binary, to: run)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        for (name, value) in descriptors { try Data(value.utf8).write(to: stage.appendingPathComponent(name)) }
        let receipt = try Receipt(tool: self, sha256: Release.digest(run))
        try JSONEncoder().encode(receipt).write(to: stage.appendingPathComponent("smm-fex.json"))
        if present {
            guard renamex_np(stage.path, target.path, UInt32(RENAME_SWAP)) == 0 else { throw ManagerError("Could not update this FEX registration.") }
        } else { try DefaultState.move(stage, to: target) }
    }

    func remove(in tools: URL) throws {
        let target = tools.appendingPathComponent(id)
        _ = try Self.read(at: target, verify: true)
        let retired = tools.appendingPathComponent(".smm-fex-" + UUID().uuidString)
        try DefaultState.move(target, to: retired)
        try files.removeItem(at: retired)
    }
}

extension HadronVersions {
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

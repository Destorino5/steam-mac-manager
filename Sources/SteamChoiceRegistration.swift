import Darwin
import Foundation

struct SteamChoiceRegistration {
    let config: Integration
    let binary: URL
    var tools: URL { config.support.appendingPathComponent("Steam Mac Manager/compatibilitytools.d") }
    private var marker: URL { config.support.appendingPathComponent("Steam Mac Manager/per-game-tools") }
    var enabled: Bool { (try? String(contentsOf: marker, encoding: .utf8)) == "1\n" }

    // Read-only check used after an SMM update; normal sync retains all ownership checks.
    func refreshReason() throws -> String? {
        let hint = "Quit Steam and choose Sync Steam Compatibility Tools."
        guard enabled else { return hint }
        let folders = try existing()
        let records = try folders.map { try Receipt.read($0, verify: true) }
        let expected = try Set(desired().map(\.id))
        guard expected.isSubset(of: Set(records.map { $0.choice.id })) else { return "Some staged runtimes are missing from Steam. " + hint }
        let runHash = try Release.digest(binary)
        let adapterHash = try Release.digest(config.resources.appendingPathComponent("tool/run"))
        let manifestHash = try Release.digest(config.resources.appendingPathComponent("tool/toolmanifest.vdf"))
        for record in records {
            if record.hashes["run"] != runHash || record.hashes["toolmanifest.vdf"] != manifestHash ||
                (record.choice.engine == .hadron && record.hashes["hadron-adapter"] != adapterHash) {
                return "The registered game launchers differ from this SMM build. " + hint
            }
        }
        if records.contains(where: { !$0.choice.engine.isCrossOver }),
           try config.panelData() != Data(contentsOf: config.pluginSource) {
            return "The per-game settings panel needs refreshing. " + hint
        }
        if !files.fileExists(atPath: SaveLocations.registrationMarker(config.support).path) {
            return "The save-sharing components need refreshing. " + hint
        }
        return nil
    }

    struct Receipt: Codable, Equatable {
        let choice: SteamChoice
        let hashes: [String: String]

        static func read(_ dir: URL, verify: Bool) throws -> Self {
            let receipt = dir.appendingPathComponent("smm-choice.json")
            guard try DefaultState.type(dir) == .typeDirectory, try DefaultState.type(receipt) == .typeRegular else {
                throw ManagerError("An unfamiliar tool occupies " + dir.path)
            }
            let record = try JSONDecoder().decode(Self.self, from: Data(contentsOf: receipt))
            let choice = record.choice
            var names: Set<String> = ["compatibilitytool.vdf", "toolmanifest.vdf", "run"]
            if choice.engine == .hadron { names.insert("hadron-adapter") }
            if choice.engine.isCrossOver { names.formUnion(["build", "flavor"]) }
            guard SteamChoice.ownsName(dir.lastPathComponent), choice.id == dir.lastPathComponent,
                  Set(record.hashes.keys) == names else { throw ManagerError("The managed Steam choice has an unfamiliar receipt.") }
            if verify {
                guard Set(try files.contentsOfDirectory(atPath: dir.path)) == names.union(["smm-choice.json"]) else {
                    throw ManagerError("Extra files were found in " + dir.path + ". The folder was kept.")
                }
                for (name, hash) in record.hashes {
                    let file = dir.appendingPathComponent(name)
                    guard try DefaultState.type(file) == .typeRegular, try Release.digest(file) == hash else {
                        throw ManagerError("The registered file " + file.path + " has changed. Its contents were kept.")
                    }
                }
            }
            return record
        }
    }

    func desired(hadronOnly: Bool = false) throws -> [SteamChoice] {
        let hadron = SteamChoice.hadron(try HadronVersions(config: config).staged())
        if hadronOnly { return hadron }
        return try hadron + SteamChoice.crossOver(CrossOverRelease.available(in: config.support)) + SteamChoice.bridgeplay(BridgeplayBuild.staged(in: config.support)) + SteamChoice.protium(ProtiumVersions(support: config.support).staged())
    }

    private func existing() throws -> [URL] {
        guard try DefaultState.type(tools) == .typeDirectory else { return [] }
        return try files.contentsOfDirectory(at: tools, includingPropertiesForKeys: nil).filter {
            SteamChoice.ownsName($0.lastPathComponent) &&
                (try? DefaultState.type($0.appendingPathComponent("smm-choice.json"))) != nil
        }
    }

    private func record(for choice: SteamChoice, in dir: URL) throws -> Receipt {
        let manifest = """
        "compatibilitytools"
        {
            "compat_tools"
            {
                "\(choice.id)"
                {
                    "install_path" "."
                    "display_name" "\(choice.title)"
                    "from_oslist" "windows"
                    "to_oslist" "macos"
                }
            }
        }

        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("compatibilitytool.vdf"))
        try files.copyItem(at: config.resources.appendingPathComponent("tool/toolmanifest.vdf"), to: dir.appendingPathComponent("toolmanifest.vdf"))
        let run = dir.appendingPathComponent("run")
        try files.copyItem(at: binary, to: run)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        if choice.engine == .hadron {
            let adapter = dir.appendingPathComponent("hadron-adapter")
            try files.copyItem(at: config.resources.appendingPathComponent("tool/run"), to: adapter)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adapter.path)
        } else if choice.engine.isCrossOver {
            guard let build = choice.panelBuild else { throw ManagerError("Missing CrossOver panel build.") }
            try Data((build + "\n").utf8).write(to: dir.appendingPathComponent("build"))
            try Data((choice.engine.rawValue + "\n").utf8).write(to: dir.appendingPathComponent("flavor"))
        }
        var hashes = [String: String]()
        for child in try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            hashes[child.lastPathComponent] = try Release.digest(child)
        }
        let receipt = Receipt(choice: choice, hashes: hashes)
        try JSONEncoder().encode(receipt).write(to: dir.appendingPathComponent("smm-choice.json"))
        return receipt
    }

    // Each visible folder is complete. Finish additions before retiring older entries.
    // A repeated sync after interruption converges from the receipts already on disk.
    private func publish(_ choices: [SteamChoice], retire: [URL]) throws {
        if choices.isEmpty && retire.isEmpty { return }
        try files.createDirectory(at: tools, withIntermediateDirectories: true)
        let work = tools.appendingPathComponent(".smm-choices-" + UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        var replacements = [(URL, URL, Bool)]()
        for choice in choices {
            let dest = tools.appendingPathComponent(choice.id)
            let old = try DefaultState.type(dest) == nil ? nil : Receipt.read(dest, verify: true)
            let stage = work.appendingPathComponent(choice.id)
            try files.createDirectory(at: stage, withIntermediateDirectories: false)
            let next = try record(for: choice, in: stage)
            if next != old {
                if choice.engine == .hadron, let pin = choice.pin,
                   try HadronVersions(config: config).staged().contains(where: { $0.id == pin }) {
                    try HadronVersions(config: config).verifyForSteam(pin)
                }
                replacements.append((stage, dest, old != nil))
            }
        }
        for dir in retire { _ = try Receipt.read(dir, verify: true) }
        for (stage, dest, present) in replacements {
            if present {
                guard renamex_np(stage.path, dest.path, UInt32(RENAME_SWAP)) == 0 else { throw ManagerError("Could not refresh " + dest.lastPathComponent) }
            } else { try DefaultState.move(stage, to: dest) }
        }
        for dir in retire { try DefaultState.move(dir, to: work.appendingPathComponent("old-" + dir.lastPathComponent)) }
    }

    private var inventory: URL { tools.deletingLastPathComponent().appendingPathComponent("steam-tools.tsv") }

    private func storeInventory(current: [SteamChoice]) throws {
        let installed = try existing().map { try Receipt.read($0, verify: false).choice }
        let deployments = try CrossOverRelease.available(in: config.support)
        let ready = Set(current.map(\.id))
        func priority(_ c: SteamChoice) -> Int {
            if !ready.contains(c.id) { return 8 }
            if c.pin != nil { return 6 }
            if c.engine == .hadron { return 0 }
            if c.engine == .bridgeplay { return 4 }
            if c.engine == .protium { return 5 }
            return c.preview ? 3 : 1
        }
        let lines = installed.sorted {
            let a = priority($0), b = priority($1)
            return a == b ? $0.id < $1.id : a < b
        }.map { choice in
            let source = deployments.first { $0.engine == choice.engine && $0.preview == choice.preview && $0.build == choice.panelBuild }
            return [choice.id, choice.panelBuild ?? "-", choice.engine.rawValue, choice.title, source?.source ?? "-"]
                .joined(separator: "\t") + "\n"
        }.joined()
        try Data(lines.utf8).write(to: inventory, options: .atomic)
    }

    func sync(remove: Bool = false, installProvider: Bool = false, requireSteamQuit: () throws -> Void) throws -> Int {
        try config.locked {
            try requireSteamQuit()
            let state = try DefaultState.type(marker)
            guard state == nil || (state == .typeRegular && enabled) else { throw ManagerError("The Steam choices settings file is occupied.") }
            let provider = SteamProvider(config: config), migration = SteamMigration(config: config)
            let host = config.host
            guard host != .other else {
                throw ManagerError("Steam has an unrecognized or changed integration. Restore it with its installer before changing SMM's registrations.")
            }
            if remove {
                let entries = try existing()
                for dir in entries { _ = try Receipt.read(dir, verify: true) }
                _ = try config.panelData()
                if host == .manager { try provider.restore(requireQuit: requireSteamQuit) }
                try migration.stockDeclarations(restore: true)
                try publish([], retire: entries)
                if try DefaultState.type(inventory) != nil { try files.removeItem(at: inventory) }
                if try config.panelData() != nil { try files.removeItem(at: config.plugin) }
                if state != nil { try files.removeItem(at: marker) }
                return 0
            }
            guard installProvider || host == .manager else { throw ManagerError("Use Set Up Steam to install the SMM compatibility integration.") }
            let ready = try desired()
            guard !ready.isEmpty || (host == .manager && enabled) else { throw ManagerError("Stage Protium, Hadron or Bridgeplay, or import CrossOver in Runtimes, then sync.") }
            let retired = try migration.registrations()
            let map = try migration.replacements(choices: ready, deployed: CrossOverRelease.available(in: config.support), oldHost: host)
            // Carry an alpha.8 pin across even if its package is temporarily unavailable.
            var offered = ready, ids = Set(ready.map(\.id))
            for dir in retired where SteamChoice.ownsName(dir.lastPathComponent) {
                let choice = try Receipt.read(dir, verify: true).choice
                if ids.insert(choice.id).inserted { offered.append(choice) }
            }
            try CrossOverRelease.installLauncher(provider.payload.appendingPathComponent("crossover-run"), in: config.support)
            if offered.contains(where: { !$0.engine.isCrossOver }) { try config.installPanel() }
            let disabled = try existing().filter { ($0.lastPathComponent.hasPrefix("smm-proton-bridgeplay-") || $0.lastPathComponent.hasPrefix("smm-proton-protium-") || $0.lastPathComponent.hasPrefix("smm-proton-hadron-")) && !ids.contains($0.lastPathComponent) }
            try SaveLocations.install(from: config.resources, in: config.support)
            try publish(offered, retire: disabled)
            try storeInventory(current: ready)
            try requireSteamQuit()
            if installProvider { try provider.install(requireQuit: requireSteamQuit) }
            try migration.migrateMappings(map)
            try migration.stockDeclarations(restore: false)
            try migration.retire(retired)
            if state == nil { try Data("1\n".utf8).write(to: marker, options: .withoutOverwriting) }
            try Data("1\n".utf8).write(to: SaveLocations.registrationMarker(config.support), options: .atomic)
            return ready.count
        }
    }

    // Importing a runtime into an active SMM setup only publishes its private tools.
    func afterCrossOverImport(requireSteamQuit: () throws -> Void) throws -> Bool {
        try config.locked {
            guard enabled, config.host == .manager else { return false }
            try requireSteamQuit()
            let choices = try desired()
            try CrossOverRelease.installLauncher(SteamProvider(config: config).payload.appendingPathComponent("crossover-run"), in: config.support)
            try publish(choices.filter { $0.engine.isCrossOver }, retire: [])
            try storeInventory(current: choices)
            return true
        }
    }

    func afterHadronStage() throws {
        guard enabled else { return }
        try config.locked {
            guard enabled, config.host == .manager else { return }
            try config.installPanel()
            try publish(desired(hadronOnly: true), retire: [])
            try storeInventory(current: desired())
        }
    }
}

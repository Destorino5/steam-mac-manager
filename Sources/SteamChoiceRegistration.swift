import Darwin
import Foundation

struct SteamChoiceRegistration {
    let config: Integration
    let binary: URL
    var tools: URL { config.tool.deletingLastPathComponent() }
    private var marker: URL { config.support.appendingPathComponent("Steam Mac Manager/per-game-tools") }
    var enabled: Bool { (try? String(contentsOf: marker, encoding: .utf8)) == "1\n" }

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
            let names: Set<String> = choice.engine == .hadron
                ? ["compatibilitytool.vdf", "toolmanifest.vdf", "run", "hadron-adapter"]
                : ["compatibilitytool.vdf", "toolmanifest.vdf", "run", "build", "flavor"]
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
        return try hadron + SteamChoice.crossOver(CrossOverRelease.available(in: config.support))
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
        } else {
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
                if choice.engine == .hadron, let pin = choice.pin { try HadronVersions(config: config).verifyForSteam(pin) }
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

    func sync(remove: Bool = false, requireSteamQuit: () throws -> Void) throws -> Int {
        try config.locked {
            try requireSteamQuit()
            let state = try DefaultState.type(marker)
            guard state == nil || (state == .typeRegular && enabled) else { throw ManagerError("The Steam choices settings file is occupied.") }
            if !remove && config.host != .notProton { throw ManagerError("Set up NotProton as the Steam settings provider first.") }
            let choices = remove ? [] : try desired()
            // Steam can fall back to its default if a mapped manifest disappears.
            // Keep previously registered IDs until explicit removal, even if the
            // upstream is briefly unavailable or the pinned package was removed.
            let stale = remove ? try existing() : []
            let retirePanel = try remove && DefaultState.type(config.tool) == nil && config.panelData() != nil
            if choices.contains(where: { $0.engine == .hadron }) { try config.installPanel() }
            try requireSteamQuit()
            try publish(choices, retire: stale)
            if remove {
                if retirePanel { try files.removeItem(at: config.plugin) }
                if state != nil { try files.removeItem(at: marker) }
            } else if state == nil { try Data("1\n".utf8).write(to: marker, options: .withoutOverwriting) }
            return choices.count
        }
    }

    // The existing Latest entry resolves at launch. New pinned manifests are ready
    // for Steam's next scan, including when staging finishes during play.
    func afterHadronStage() throws {
        guard enabled else { return }
        try config.locked {
            guard enabled, config.host == .notProton else { return }
            try config.installPanel()
            try publish(desired(hadronOnly: true), retire: [])
        }
    }
}

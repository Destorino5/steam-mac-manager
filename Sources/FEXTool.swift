import Foundation
import Darwin

// The build and flavor files are NotProton's published on-disk convention for adopting
// another Steam tool. Its stock run script stays in its original tool directory.
struct FEXTool: Codable, Hashable, Identifiable {
    let source: String
    let build: String
    let display: String
    var id: String { "smm-proton-" + build }
    var title: String { display + " (Steam Mac Manager)" }

    private var valid: Bool {
        source.range(of: #"^notproton[A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil &&
        source.utf8.count < 64 && build.range(of: #"^[0-9]+(?:\.[0-9]+)+-fex\z"#, options: .regularExpression) != nil &&
        id.utf8.count < 64 && !display.isEmpty && display.utf8.count < 96 &&
        !display.unicodeScalars.contains { $0.value < 32 || $0 == "\"" || $0 == "\\" }
    }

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

    private var descriptors: [String: String] {
        ["build": build + "\n", "flavor": "fex\n", "toolmanifest.vdf": "\"manifest\"\n{\n  \"version\" \"2\"\n  \"commandline\" \"/run %verb%\"\n}\n",
         "compatibilitytool.vdf": """
         "compatibilitytools"
         {
             "compat_tools"
             {
                 "\(id)"
                 {
                     "install_path" "."
                     "display_name" "\(title)"
                     "from_oslist" "windows"
                     "to_oslist" "macos"
                 }
             }
         }

         """]
    }

    struct Receipt: Codable { let tool: FEXTool; let sha256: String }

    static func read(at folder: URL, verify: Bool) throws -> Receipt {
        let file = folder.appendingPathComponent("smm-fex.json")
        guard try DefaultState.type(folder) == .typeDirectory, try DefaultState.type(file) == .typeRegular else {
            throw ManagerError("An unfamiliar folder occupies \(folder.lastPathComponent).")
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: file))
        let tool = receipt.tool
        guard tool.valid, tool.id == folder.lastPathComponent else { throw ManagerError("Unrecognised CrossOver FEX registration.") }
        if verify {
            let descriptors = tool.descriptors
            let binary = folder.appendingPathComponent("run")
            guard Set(try files.contentsOfDirectory(atPath: folder.path)) == Set(Array(descriptors.keys) + ["run", "smm-fex.json"]),
                  try DefaultState.type(binary) == .typeRegular, try Release.digest(binary) == receipt.sha256 else {
                throw ManagerError("The FEX registration contains changed or extra files. Its contents were kept.")
            }
            for (name, value) in descriptors {
                let entry = folder.appendingPathComponent(name)
                guard try DefaultState.type(entry) == .typeRegular, try Data(contentsOf: entry) == Data(value.utf8) else {
                    throw ManagerError("The installed FEX file \(name) has changed. Its contents were kept.")
                }
            }
        }
        return receipt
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

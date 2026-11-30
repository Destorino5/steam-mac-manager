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

    var valid: Bool {
        source.range(of: #"^notproton[A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil &&
        source.utf8.count < 64 && build.range(of: #"^[0-9]+(?:\.[0-9]+)+-fex\z"#, options: .regularExpression) != nil &&
        id.utf8.count < 64 && !display.isEmpty && display.utf8.count < 96 &&
        !display.unicodeScalars.contains { $0.value < 32 || $0 == "\"" || $0 == "\\" }
    }

    var descriptors: [String: String] {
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

}

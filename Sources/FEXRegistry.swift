import Foundation

// Wine's text hives may contain arbitrary user data. Record byte ranges for only the
// unnamed string in each exact machine key, so an edit preserves all the other bytes.
struct FEXRegistry {
    enum CPU: String, CaseIterable {
        case amd64, x86
        var stock: String { self == .amd64 ? "xtajit64.dll" : "xtajit.dll" }
        var alternate: String { self == .amd64 ? "libarm64ecfex.dll" : "libwow64fex.dll" }
    }

    private struct Field {
        let name: String
        let range: Range<Int>
    }
    private var fields = [CPU: Field]()
    private var ambiguous = Set<CPU>()
    let bytes: Data

    init(_ bytes: Data) throws {
        guard bytes.starts(with: "WINE REGISTRY Version 2".utf8) else { throw ManagerError("Unrecognised Wine registry format.") }
        self.bytes = bytes
        var section: CPU?, seen = Set<CPU>()
        var start = bytes.startIndex
        while start < bytes.endIndex {
            let newline = bytes[start...].firstIndex(of: 10) ?? bytes.endIndex
            var end = newline
            if end > start, bytes[end - 1] == 13 { end -= 1 }
            if start < end, bytes[start] == 91 {
                section = nil
                // The two target headers are short and end in a bracket before Wine's key timestamp.
                if let close = bytes[(start + 1)..<min(end, start + 52)].firstIndex(of: 93) {
                    switch String(decoding: bytes[(start + 1)..<close], as: UTF8.self).lowercased() {
                    case #"software\\microsoft\\wow64\\amd64"#: section = .amd64
                    case #"software\\microsoft\\wow64\\x86"#: section = .x86
                    default: break
                    }
                    if let section, !seen.insert(section).inserted { ambiguous.insert(section) }
                }
            } else if let section, start < end, bytes[start] == 64 {
                if fields[section] != nil || end - start < 5 || !bytes[start..<end].starts(with: "@=\"".utf8) || bytes[end - 1] != 34 {
                    ambiguous.insert(section)
                } else {
                    let range = (start + 3)..<(end - 1)
                    let name = String(decoding: bytes[range], as: UTF8.self).lowercased()
                    fields[section] = Field(name: name, range: range)
                }
            }
            start = newline + 1
        }
    }

    func name(_ cpu: CPU) -> String? { ambiguous.contains(cpu) ? nil : fields[cpu]?.name }
    func summary(_ cpu: CPU) -> String {
        if ambiguous.contains(cpu) { return "ambiguous" }
        guard let value = name(cpu) else { return "unset" }
        return value == cpu.stock || value == cpu.alternate ? value : "other value"
    }
    var usesStockNames: Bool { CPU.allCases.allSatisfy { name($0) == $0.stock } }

    func matchingStock(_ template: FEXRegistry) throws -> Data {
        guard template.usesStockNames else { throw ManagerError("The local FEX template uses different translator settings.") }
        var edits = [(Range<Int>, String)]()
        for cpu in CPU.allCases {
            guard let field = fields[cpu], !ambiguous.contains(cpu), field.name == cpu.stock || field.name == cpu.alternate else {
                throw ManagerError("The \(cpu.rawValue) translator setting is missing, ambiguous or customised. Copy the switch report to inspect it.")
            }
            if field.name == cpu.alternate { edits.append((field.range, cpu.stock)) }
        }
        var updated = bytes
        for (range, value) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            updated.replaceSubrange(range, with: value.utf8)
        }
        return updated
    }
}

import CryptoKit
import Darwin
import Foundation

enum SteamEngine: String, Codable {
    case hadron, fex, rosetta, bridgeplay, protium
    var isCrossOver: Bool { self == .fex || self == .rosetta }
    var label: String {
        switch self { case .hadron: return "Hadron"; case .fex: return "FEX"; case .rosetta: return "Rosetta"; case .bridgeplay: return "Bridgeplay WineCX"; case .protium: return "Protium" }
    }
}

// The flavor column identifies the translator. A Rosetta tool can use a CrossOver
// package with "-fex" in its build ID. Marketing dates come from the display column.
struct CrossOverRelease {
    let source: String
    let build: String
    let display: String
    let engine: SteamEngine
    let preview: Bool
    let version: String

    private static let previewName = try! NSRegularExpression(pattern: #"^CrossOver (?:Preview )?([0-9]{4})[ .-]?([0-9]{2})[ .-]?([0-9]{2})(?:[ -]+(?:ARM64|X86(?:_64)?))?(?:[ -]+(Rosetta|FEX))?$"#, options: .caseInsensitive)
    private static let stableName = try! NSRegularExpression(pattern: #"^CrossOver (?:Stable )?([0-9]+(?:\.[0-9]+)+)(?:[ -]+(?:ARM64|X86(?:_64)?))?(?:[ -]+(Rosetta|FEX))?$"#, options: .caseInsensitive)

    init?(row: Substring) {
        let fields = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4, fields[0].utf8.count < 64,
              fields[0].range(of: #"^notproton[A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil,
              fields[1].utf8.count <= 63,
              fields[1].range(of: #"^[0-9]+(?:\.[0-9]+)+(?:-fex)?\z"#, options: .regularExpression) != nil,
              let flavor = SteamEngine(rawValue: fields[2]), flavor.isCrossOver else { return nil }
        let name = fields[3] as NSString
        func groups(_ pattern: NSRegularExpression) -> [String]? {
            guard let found = pattern.firstMatch(in: fields[3], range: NSRange(location: 0, length: name.length)) else { return nil }
            return (1..<found.numberOfRanges).map { found.range(at: $0).location == NSNotFound ? "" : name.substring(with: found.range(at: $0)) }
        }
        if let g = groups(Self.previewName) {
            guard g[3].isEmpty || g[3].lowercased() == flavor.rawValue,
                  let y = Int(g[0]), let m = Int(g[1]), let d = Int(g[2]), y >= 2000 else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0)!
            let parts = DateComponents(year: y, month: m, day: d)
            guard let date = cal.date(from: parts), cal.component(.year, from: date) == y,
                  cal.component(.month, from: date) == m, cal.component(.day, from: date) == d else { return nil }
            version = g[0] + g[1] + g[2]
            preview = true
        } else if let g = groups(Self.stableName) {
            guard g[1].isEmpty || g[1].lowercased() == flavor.rawValue else { return nil }
            version = g[0]
            preview = false
        } else { return nil }
        display = fields[3]
        source = fields[0]
        build = fields[1]
        engine = flavor
    }

    static func importReceipts(in support: URL) -> URL {
        support.appendingPathComponent("Steam Mac Manager/CrossOver Imports/Builds")
    }

    static func definitions(in support: URL) throws -> [Self] {
        let stock = support.appendingPathComponent("notproton/tools"), receipts = importReceipts(in: support)
        func read(_ url: URL) throws -> [Self] {
            guard try DefaultState.type(url) == .typeRegular,
                  let size = (try files.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
                  size.intValue <= 256 * 1024 else { throw ManagerError("The CrossOver inventory at " + url.path + " is unreadable.") }
            return try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap(Self.init(row:))
        }
        var rows = [Self]()
        if try DefaultState.type(stock) != nil { rows = try read(stock) }
        let stockFamilies = Set(rows.map { $0.build + "/" + $0.engine.rawValue })
        if let type = try DefaultState.type(receipts) {
            guard type == .typeDirectory else { throw ManagerError("The CrossOver import receipts folder is occupied.") }
            for file in try files.contentsOfDirectory(at: receipts, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where file.pathExtension == "tsv" {
                let build = file.deletingPathExtension().lastPathComponent
                rows += try read(file).filter { $0.build == build && !stockFamilies.contains($0.build + "/" + $0.engine.rawValue) }
            }
        }
        return rows
    }

    static func available(in support: URL) throws -> [Self] {
        var ids = Set<String>()
        return try definitions(in: support).filter { $0.runnable(in: support) && ids.insert($0.source).inserted }.sorted {
            let release = $0.version.compare($1.version, options: .numeric)
            if release != .orderedSame { return release == .orderedDescending }
            let a = $0.build.components(separatedBy: "-")[0], b = $1.build.components(separatedBy: "-")[0]
            let revision = a.compare(b, options: .numeric)
            if revision != .orderedSame { return revision == .orderedDescending }
            if $0.build.hasSuffix("-fex") != $1.build.hasSuffix("-fex") { return $0.build.hasSuffix("-fex") }
            return $0.source < $1.source
        }
    }
}

struct SteamChoice: Codable, Equatable, Identifiable {
    let engine: SteamEngine
    let preview: Bool
    // nil is Latest. A pin always retains the full upstream build identity.
    let pin: String?
    let title: String
    let panelBuild: String?

    var id: String {
        let family = engine.isCrossOver ? "cx-" + engine.rawValue + (preview ? "-preview" : "-stable") : engine.rawValue
        let prefix = "smm-proton-" + family + "-"
        let suffix = pin ?? "latest"
        if prefix.utf8.count + suffix.utf8.count < 64 { return prefix + suffix }
        // NotProton reserves 64 bytes for an adopted name, including its terminator.
        return prefix + SHA256.hash(data: Data(suffix.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    static func ownsName(_ name: String) -> Bool {
        name.hasPrefix("smm-proton-hadron-") || name.hasPrefix("smm-proton-cx-") || name.hasPrefix("smm-proton-bridgeplay-") || name.hasPrefix("smm-proton-protium-")
    }

    static func hadron(_ builds: [HadronBuild]) -> [Self] {
        guard !builds.isEmpty else { return [] }
        let counts = Dictionary(grouping: builds, by: \.version)
        var result = builds.map {
            Self(engine: .hadron, preview: false, pin: $0.id, title: "SMM Hadron " + (counts[$0.version]!.count > 1 ? $0.label : $0.version), panelBuild: nil)
        }
        result.append(Self(engine: .hadron, preview: false, pin: nil, title: "SMM Hadron Latest", panelBuild: nil))
        return result
    }

    static func protium(_ versions: [String]) -> [Self] {
        guard !versions.isEmpty else { return [] }
        return versions.map { Self(engine: .protium, preview: false, pin: $0, title: "SMM Protium " + $0, panelBuild: nil) } +
            [Self(engine: .protium, preview: false, pin: nil, title: "SMM Protium Latest", panelBuild: nil)]
    }

    static func bridgeplay(_ staged: [BridgeplayBuild]) -> [Self] {
        guard !staged.isEmpty else { return [] }
        let pins = staged.map { Self(engine: .bridgeplay, preview: false, pin: $0.rawValue, title: "SMM Bridgeplay WineCX " + $0.rawValue, panelBuild: nil) }
        return pins + [Self(engine: .bridgeplay, preview: false, pin: nil, title: "SMM Bridgeplay WineCX Latest", panelBuild: nil)]
    }

    static func crossOver(_ ready: [CrossOverRelease]) -> [Self] {
        var result = [Self](), ids = Set<String>(), titles = Set<String>()
        for r in ready {
            let label = "SMM CrossOver " + r.engine.label + (r.preview ? " Preview " : " ")
            let latest = Self(engine: r.engine, preview: r.preview, pin: nil, title: label + "Latest", panelBuild: r.build)
            if ids.insert(latest.id).inserted { result.append(latest) }
            let base = label + r.version
            var choice = Self(engine: r.engine, preview: r.preview, pin: r.build, title: base, panelBuild: r.build)
            guard ids.insert(choice.id).inserted else { continue }
            if !titles.insert(base).inserted {
                choice = Self(engine: r.engine, preview: r.preview, pin: r.build, title: base + " (" + r.build + ")", panelBuild: r.build)
            }
            result.append(choice)
        }
        return result
    }

    func crossOverTarget(in support: URL) throws -> CrossOverRelease {
        guard let target = try CrossOverRelease.available(in: support).first(where: { $0.engine == engine && $0.preview == preview && (pin == nil || $0.build == pin) }) else {
            throw ManagerError("No installed runner matches \(title). Open Runtimes in Steam Mac Manager to import this build.")
        }
        return target
    }
}

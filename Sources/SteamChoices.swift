import CryptoKit
import Darwin
import Foundation

enum SteamEngine: String, Codable {
    case hadron, fex, rosetta
    var label: String {
        switch self { case .hadron: return "Hadron"; case .fex: return "FEX"; case .rosetta: return "Rosetta" }
    }
}

// The flavor column identifies the translator. A Rosetta tool can use a CrossOver
// package with "-fex" in its build ID. Marketing dates come from the display column.
struct CrossOverRelease {
    let source: String
    let build: String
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
              let flavor = SteamEngine(rawValue: fields[2]), flavor != .hadron else { return nil }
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
        source = fields[0]
        build = fields[1]
        engine = flavor
    }

    func runner(in support: URL) -> URL? {
        let stock = support.appendingPathComponent("Steam/compatibilitytools.d/" + source)
        let run = stock.appendingPathComponent("run")
        guard (try? DefaultState.type(stock)) == .typeDirectory, (try? DefaultState.type(run)) == .typeRegular,
              files.isExecutableFile(atPath: run.path),
              (try? String(contentsOf: stock.appendingPathComponent("build"), encoding: .utf8)) == build + "\n",
              (try? String(contentsOf: stock.appendingPathComponent("flavor"), encoding: .utf8)) == engine.rawValue + "\n" else { return nil }
        let cx = support.appendingPathComponent("notproton/runners/crossover-" + build + "/CrossOver")
        let loader = engine == .fex ? "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine" : "lib/wine/x86_64-unix/wine"
        let servers = engine == .fex ? ["bin/wineserver-arm64"] : ["bin/wineserver", "bin/wineserver-x86"]
        guard files.isExecutableFile(atPath: cx.appendingPathComponent(loader).path),
              servers.contains(where: { files.isExecutableFile(atPath: cx.appendingPathComponent($0).path) }) else { return nil }
        return run
    }

    static func available(in support: URL) throws -> [Self] {
        let list = support.appendingPathComponent("notproton/tools")
        guard let type = try DefaultState.type(list) else { return [] }
        guard type == .typeRegular else { throw ManagerError("NotProton’s deployed tool list is unreadable.") }
        let rows = try String(contentsOf: list, encoding: .utf8).split(whereSeparator: \.isNewline)
        var ids = Set<String>()
        return rows.compactMap(Self.init(row:)).filter { ids.insert($0.source).inserted && $0.runner(in: support) != nil }.sorted {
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
        let family = engine == .hadron ? "hadron" : "cx-" + engine.rawValue + (preview ? "-preview" : "-stable")
        let prefix = "smm-proton-" + family + "-"
        let suffix = pin ?? "latest"
        if prefix.utf8.count + suffix.utf8.count < 64 { return prefix + suffix }
        // NotProton reserves 64 bytes for an adopted name, including its terminator.
        return prefix + SHA256.hash(data: Data(suffix.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    static func ownsName(_ name: String) -> Bool {
        name.hasPrefix("smm-proton-hadron-") || name.hasPrefix("smm-proton-cx-")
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
            throw ManagerError("No installed runner matches \(title). Check its deployment in NotProton.")
        }
        return target
    }
}

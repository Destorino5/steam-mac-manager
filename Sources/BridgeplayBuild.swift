import Foundation

enum BridgeplayBuild: String, CaseIterable, Codable {
    case current = "11.17"
    case previous = "11.15"

    static let upstream = "0.7.73"
    static let packageDigest = "a2265c22a1421e413d8d224e593964f0626ee376379b2d86529e9ff2511df1db"
    var id: String { "winecx-" + rawValue }
    var receipt: String { "Bridgeplay " + Self.upstream + "\n" + id + "\n" + Self.packageDigest + "\n" }

    static func store(in support: URL) -> URL { support.appendingPathComponent("Steam Mac Manager/Bridgeplay") }
    func folder(in store: URL, archived: Bool = false) -> URL {
        store.appendingPathComponent(archived ? "Archived" : "Builds").appendingPathComponent(id)
    }
    func runner(in folder: URL) -> URL {
        folder.appendingPathComponent("runners/crossover-" + id + "/CrossOver")
    }
    func ready(in folder: URL) -> Bool {
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType) == .typeDirectory,
              (try? String(contentsOf: folder.appendingPathComponent("smm-build"), encoding: .utf8)) == receipt else { return false }
        return ["tool/run", "runners/crossover-" + id + "/CrossOver/lib/wine/x86_64-unix/wine"].allSatisfy {
            fm.isExecutableFile(atPath: folder.appendingPathComponent($0).path)
        } && fm.fileExists(atPath: folder.appendingPathComponent("bridge/steam.exe").path)
    }

    static func staged(in support: URL) -> [Self] {
        allCases.filter { $0.ready(in: $0.folder(in: store(in: support))) }
            .sorted { $0.rawValue.compare($1.rawValue, options: .numeric) == .orderedDescending }
    }
}

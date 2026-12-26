import Foundation

/// The active release and its executable travel together in the private launcher's header.
struct NotProtonComponents: Equatable {
    let version: String
    let digest: String
    static let baseline = Self(version: "1.3.3", digest: "833d0a4213a31f371323cf7329ea8ff55f41b3d440c565ff9067867b704a7bef")!
    static let marker = "# SMM NotProton components "
    static let cache = "Steam Mac Manager/CrossOver Imports/Components"
    // Only builds verified with this bridge generation use the private runtime.
    static let priorRuntime = "Steam Mac Manager/CrossOver Imports/Runtime-1.3.1"
    static let runtime = "Steam Mac Manager/CrossOver Imports/Runtime-1.3.3"
    static let bundle = "NotProtonApp_NotProtonApp.bundle"

    init?(version: String, digest: String) {
        guard version.range(of: #"^[0-9]+(?:\.[0-9]+)+\z"#, options: .regularExpression) != nil,
              digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.version = version
        self.digest = digest
    }

    var header: String { Self.marker + version + " " + digest }
    var relativeFolder: String { Self.cache + "/" + version + "-" + digest }
    func folder(in support: URL) -> URL {
        support.appendingPathComponent(relativeFolder)
    }
    static func launcher(in support: URL) -> URL {
        support.appendingPathComponent("Steam Mac Manager/CrossOver Runners/crossover-run")
    }

    static func selected(in support: URL) -> Self? {
        guard let handle = try? FileHandle(forReadingFrom: launcher(in: support)) else { return nil }
        defer { try? handle.close() }
        let text = String(decoding: handle.readData(ofLength: 256), as: UTF8.self)
        let lines = text.components(separatedBy: "\n")
        guard lines.count >= 3, lines[0] == "#!/bin/sh", lines[1].hasPrefix(marker) else { return nil }
        let fields = lines[1].dropFirst(marker.count).split(separator: " ")
        guard fields.count == 2 else { return nil }
        return Self(version: String(fields[0]), digest: String(fields[1]))
    }
}

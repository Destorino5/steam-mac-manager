import Foundation
import Darwin

struct ManagerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let files = FileManager.default

func plist(_ url: URL) -> [String: Any] {
    guard let data = try? Data(contentsOf: url),
          let value = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return [:] }
    return value as? [String: Any] ?? [:]
}

// Steam's copy is re-signed. Its arm64 Mach-O build UUID survives that operation.
func armUUID(_ data: Data) -> Data? {
    func word(_ off: Int, _ big: Bool = false) -> Int {
        let positions = big ? [0, 1, 2, 3] : [3, 2, 1, 0]
        return positions.reduce(0) { ($0 << 8) | Int(data[off + $1]) }
    }
    guard data.count >= 32 else { return nil }
    var start = 0
    var length = data.count
    let magic = word(0, true)
    if [0xcafebabe, 0xcafebabf, 0xbebafeca, 0xbfbafeca].contains(magic) {
        let big = magic == 0xcafebabe || magic == 0xcafebabf
        let wide = magic == 0xcafebabf || magic == 0xbfbafeca
        let stride = wide ? 32 : 20
        let count = word(4, big)
        guard count <= (data.count - 8) / stride,
              let index = (0..<count).first(where: { word(8 + $0 * stride, big) == 0x0100000c }) else { return nil }
        let off = 8 + index * stride + 8
        if wide {
            let high = big ? 0 : 4
            guard word(off + high, big) == 0, word(off + 8 + high, big) == 0 else { return nil }
            start = word(off + 4 - high, big)
            length = word(off + 12 - high, big)
        } else {
            start = word(off, big)
            length = word(off + 4, big)
        }
    }
    guard length >= 32, start <= data.count - length, word(start) == 0xfeedfacf,
          word(start + 4) == 0x0100000c else { return nil }
    let commands = word(start + 20)
    guard commands <= length - 32 else { return nil }
    let end = start + 32 + commands
    var pos = start + 32
    for _ in 0..<word(start + 16) {
        guard pos <= end - 8 else { return nil }
        let size = word(pos + 4)
        guard size >= 8, size <= end - pos else { return nil }
        if word(pos) == 0x1b {
            return size == 24 ? data.subdata(in: (pos + 8)..<(pos + 24)) : nil
        }
        pos += size
    }
    return nil
}

func buildID(_ path: URL) -> Data? {
    (try? Data(contentsOf: path, options: .mappedIfSafe)).flatMap(armUUID)
}

enum SteamHost: String {
    case manager = "Steam Mac Manager"
    case notProton = "NotProton"
    case hadron = "Hadron"
    case absent = "No compatibility panel installed"
    case other = "Unknown or changed Steam integration"
}

struct Integration {
    let support: URL
    let resources: URL
    let steamApp: URL
    let notProtonApp: URL
    let hadronApp: URL

    static let toolID = "smm-proton-hadron"
    static let descriptor = "steam-mac-manager-hadron.conf"
    static let toolFiles = ["run", "compatibilitytool.vdf", "toolmanifest.vdf"]

    var runtime: URL { hadronApp.appendingPathComponent("Contents/SharedSupport/runtime") }
    var tool: URL { support.appendingPathComponent("Steam/compatibilitytools.d/" + Self.toolID) }
    var plugin: URL { support.appendingPathComponent("notproton/plugins/" + Self.descriptor) }
    var pluginSource: URL { resources.appendingPathComponent("plugins/" + Self.descriptor) }
    var launches: [String] {
        let table = (try? String(contentsOf: support.appendingPathComponent("notproton/tools"), encoding: .utf8)) ?? ""
        return table.split(separator: "\n").compactMap {
            let parts = $0.split(separator: "\t", maxSplits: 3)
            return parts.count == 4 ? String(parts[3]) : nil
        }
    }
    var host: SteamHost {
        if SteamProvider(config: self).installed { return .manager }
        let contents = steamApp.appendingPathComponent("Contents")
        let installed = contents.appendingPathComponent("MacOS/notproton.dylib")
        let env = plist(contents.appendingPathComponent("Info.plist"))["LSEnvironment"] as? [String: String]
        let inserted = env?["DYLD_INSERT_LIBRARIES"] ?? ""
        if inserted.isEmpty && !files.fileExists(atPath: installed.path) { return .absent }
        guard inserted == installed.path, let active = buildID(installed) else { return .other }
        let np = notProtonApp.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib")
        // LC_UUIDs of the signed arm64 providers in the pinned 1.2.9, 1.3.1 and 1.3.3 archives.
        let previous = Data([0xc2, 0xc6, 0x27, 0x17, 0x7e, 0xdd, 0x35, 0x36, 0xa5, 0xde, 0xfc, 0xab, 0x44, 0x3d, 0x46, 0x15])
        let december11 = Data([0x34, 0xcd, 0xb1, 0xa5, 0x65, 0x85, 0x36, 0x17, 0x87, 0xe8, 0x65, 0xad, 0x63, 0x48, 0x88, 0x13])
        let released = Data([0xc6, 0x9c, 0x21, 0xff, 0x34, 0x2e, 0x3e, 0x19, 0xb0, 0xf1, 0x81, 0x1a, 0x4b, 0x7a, 0xdc, 0x20])
        if active == released || active == december11 || active == previous || active == buildID(np) { return .notProton }
        if active == buildID(runtime.appendingPathComponent("steam/notproton.dylib")) { return .hadron }
        let versions = HadronVersions(config: self)
        if let builds = try? versions.staged(), builds.contains(where: {
            let path = $0.id + "/Hadron.app/Contents/SharedSupport/runtime/steam/notproton.dylib"
            return active == buildID(versions.builds.appendingPathComponent(path))
        }) { return .hadron }
        return .other
    }

    func kind(_ url: URL) throws -> FileAttributeType? {
        do { return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
    }

    func panelData() throws -> Data? {
        guard let type = try kind(plugin) else { return nil }
        guard type == .typeRegular else { throw ManagerError("Another settings file occupies " + plugin.path) }
        let data = try Data(contentsOf: plugin)
        let current = try Data(contentsOf: pluginSource)
        guard try data == current || ["sha256:f40f8e809199db3ae6cf70947b4484c4fa1c5d00764ec13751faa86c8f1f263a", "sha256:9a81d3dff50d6eb49c96a8af418e8bd5a82d751866b16d3cd6b2a453e54cf9c8", "sha256:a4c89d3da30a3ec875e2310b02d76cf16b58872c69151c937523510e66ccf599", "sha256:625a96009b4462f20bcab4434d30743436c98d2b716b0f88a66d3af65a40042c"].contains(Release.digest(plugin)) else {
            throw ManagerError("The installed Hadron settings file has been edited. Its contents were kept.")
        }
        return data
    }

    func installPanel() throws {
        let previous = try panelData(), current = try Data(contentsOf: pluginSource)
        guard previous != current else { return }
        try files.createDirectory(at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try current.write(to: plugin, options: previous == nil ? .withoutOverwriting : .atomic)
    }

    func validateOwnedFiles() throws -> (tool: Bool, plugin: Bool) {
        let folder = try kind(tool)
        let descriptor = try panelData()
        if let folder {
            guard folder == .typeDirectory,
                  Set(try files.contentsOfDirectory(atPath: tool.path)) == Set(Self.toolFiles + ["runtime-path"]) else {
                throw ManagerError("An unfamiliar tool folder occupies \(tool.path). It was left in place.")
            }
            for name in Self.toolFiles {
                let target = tool.appendingPathComponent(name)
                guard try kind(target) == .typeRegular else { throw ManagerError("An unfamiliar file occupies " + target.path) }
                let same = files.contentsEqual(atPath: target.path, andPath: resources.appendingPathComponent("tool/" + name).path)
                let knownRun = try !same && name == "run" && ["sha256:6615e657a5941489758ba18f3d45c8b566dd1c4fb3d98e6895554ccc030eeefd", "sha256:3b495eebdc775a2aef376abbf829e95f45c17d6cea86e0370b5eda3111b9967e"].contains(Release.digest(target))
                guard same || knownRun else {
                    throw ManagerError("The installed \(name) differs from this release. It was left in place.")
                }
            }
            guard try kind(tool.appendingPathComponent("runtime-path")) == .typeRegular else {
                throw ManagerError("The installed runtime location is unfamiliar.")
            }
        }
        return (folder != nil, descriptor != nil)
    }

    func locked<T>(_ operation: () throws -> T) throws -> T {
        let dir = support.appendingPathComponent("Steam Mac Manager")
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent("registration.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the registration lock.") }
        defer { close(fd) }
        guard lockf(fd, F_TLOCK, 0) == 0 else { throw ManagerError("Another registration is in progress.") }
        return try operation()
    }

    static func prepareBridge(runtime: URL, destination bridge: URL, cache: URL, seed: URL? = nil,
                              allowDownload: Bool = true) throws {
        let manifest = runtime.appendingPathComponent("steam/valve-packages.manifest")
        let manifestText = try String(contentsOf: manifest, encoding: .utf8)
        let rows = manifestText.components(separatedBy: .newlines).compactMap { line -> (String, String)? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 5, fields[0] == "file" else { return nil }
            return (String(fields[1]), "sha256:" + fields[4])
        }
        let required = Set(["steamclient.dll", "steamclient64.dll", "tier0_s64.dll", "vstdlib_s64.dll"])
        guard required.isSubset(of: Set(rows.map { $0.0 })),
              rows.allSatisfy({ !$0.0.hasPrefix("/") && !$0.0.split(separator: "/").contains("..") && $0.1.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil }) else {
            throw ManagerError("The installed Hadron release has an unfamiliar Steam client manifest.")
        }
        func ready() -> Bool {
            rows.allSatisfy { path, expected in (try? Release.digest(bridge.appendingPathComponent(path))) == expected }
        }
        if ready() { return }
        if let seed {
            for (name, digest) in rows {
                let from = seed.appendingPathComponent(name), to = bridge.appendingPathComponent(name)
                if (try? Release.digest(from)) == digest, try DefaultState.type(to) == nil {
                    try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try files.copyItem(at: from, to: to)
                }
            }
            if ready() { return }
        }
        guard allowDownload else { throw ManagerError("The staged build's Steam bridge failed verification. Stage its official package again.") }
        try runProcess("/bin/sh", [runtime.appendingPathComponent("steam/fetch-valve.sh").path, "--install"],
                       environment: ["BRIDGE_DIR": bridge.path, "WORK": cache.path,
                                     "MANIFEST": manifest.path])
        guard ready() else { throw ManagerError("The fetched Steam client files differ from Hadron's release manifest.") }
    }
}

func runProcess(_ path: String, _ args: [String], environment: [String: String] = [:]) throws {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        throw ManagerError("\(URL(fileURLWithPath: path).lastPathComponent) exited \(process.terminationStatus). " +
                           String(decoding: output.suffix(2000), as: UTF8.self))
    }
}

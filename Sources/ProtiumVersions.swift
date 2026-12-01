import Darwin
import Foundation

struct ProtiumVersions {
    static let minimum = "0.6.2"
    static let clientFiles = ["steamclient.dll", "steamclient64.dll", "GameOverlayRenderer.dll", "GameOverlayRenderer64.dll"]
    static let signature = #"anchor apple generic and identifier "com.redshot.protium" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "922Z3D8FB9""#
    let support: URL
    var root: URL { support.appendingPathComponent("Steam Mac Manager/Protium") }
    var builds: URL { root.appendingPathComponent("Builds") }

    struct Receipt: Codable {
        let version: String
        let imageDigest: String
        let sealDigest: String
        let clientDigests: [String: String]
    }

    static func lockPrefix(_ data: URL) throws -> Int32 {
        let fd = open(data.appendingPathComponent(".smm-protium.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the Protium prefix lock.") }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw ManagerError("Protium is already using this game's prefix.")
        }
        return fd
    }

    static func valid(_ version: String) -> Bool {
        version.utf8.count <= 36 && version.range(of: #"^[0-9]+(?:\.[0-9]+)+\z"#, options: .regularExpression) != nil &&
            version.compare(minimum, options: .numeric) != .orderedAscending
    }

    private static func verifySignature(_ app: URL) throws {
        try runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + signature, app.path])
    }

    static func signedContents(in folder: URL, version: String) throws -> URL {
        let app = folder.appendingPathComponent("Protium.app")
        let contents = app.appendingPathComponent("Contents")
        let metadata = plist(contents.appendingPathComponent("Info.plist"))
        guard try DefaultState.type(app) == .typeDirectory,
              metadata["CFBundleIdentifier"] as? String == "com.redshot.protium",
              metadata["CFBundleShortVersionString"] as? String == version else { throw ManagerError("The staged Protium app does not match the selected version.") }
        let minimumOS = (metadata["LSMinimumSystemVersion"] as? String) ?? "27.0"
        let parts = minimumOS.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
            majorVersion: parts[0], minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0)) else {
            throw ManagerError("Protium " + version + " requires macOS " + minimumOS + " or later.")
        }
        for path in ["SharedSupport/runtime/bin/wine", "SharedSupport/runtime/bin/wineserver", "SharedSupport/python/bin/python3",
                     "Resources/steamplay/steamplay", "Resources/steamplay/steamplay-tools/proton-macos/run",
                     "Resources/steamplay/steamplay-launch", "Resources/steamplay/steamplay-run.sh"] {
            let file = contents.appendingPathComponent(path).resolvingSymlinksInPath()
            guard file.path.hasPrefix(contents.resolvingSymlinksInPath().path + "/"),
                  try DefaultState.type(file) == .typeRegular, files.isExecutableFile(atPath: file.path) else {
                throw ManagerError("This Protium release is missing the expected launcher component " + path + ".")
            }
        }
        return contents
    }

    private func checked(_ version: String, full: Bool = false, expected: String? = nil) throws -> URL {
        guard Self.valid(version) else { throw ManagerError("Invalid Protium version.") }
        let dir = builds.appendingPathComponent(version), receipt = dir.appendingPathComponent("receipt.json")
        guard try DefaultState.type(root) == .typeDirectory, try DefaultState.type(builds) == .typeDirectory,
              try DefaultState.type(dir) == .typeDirectory, try DefaultState.type(receipt) == .typeRegular else {
            throw ManagerError("Stage Protium " + version + " in Runtimes.")
        }
        let record = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: receipt))
        let contents = try Self.signedContents(in: dir, version: version)
        guard record.version == version, expected == nil || expected == record.imageDigest,
              record.sealDigest == (try Release.digest(contents.appendingPathComponent("_CodeSignature/CodeResources"))),
              Set(record.clientDigests.keys) == Set(Self.clientFiles),
              try DefaultState.type(dir.appendingPathComponent("steamclient-windows")) == .typeDirectory else {
            throw ManagerError("The staged Protium receipt differs from the selected release.")
        }
        for name in Self.clientFiles {
            let file = dir.appendingPathComponent("steamclient-windows/" + name)
            guard try DefaultState.type(file) == .typeRegular, try !full || record.clientDigests[name] == Release.digest(file) else {
                throw ManagerError("Protium's staged Steam client files have changed.")
            }
        }
        if full { try Self.verifySignature(contents.deletingLastPathComponent()) }
        return dir
    }

    func staged() -> [String] {
        let items = (try? files.contentsOfDirectory(atPath: builds.path)) ?? []
        return items.filter { Self.valid($0) && (try? checked($0)) != nil }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    }

    func target(_ pin: String?) throws -> URL {
        guard let version = pin ?? staged().first else { throw ManagerError("Stage a Protium release in Runtimes.") }
        return try checked(version)
    }

    func stage(_ image: URL, release: Release) throws {
        guard Self.valid(release.version), let digest = try release.package(for: .protium).digest else {
            throw ManagerError("SMM supports official Protium releases from " + Self.minimum + ".")
        }
        try HadronDiskImage().withVolume(image, digest: digest) { volume in
            for path in [root, builds] {
                try files.createDirectory(at: path, withIntermediateDirectories: true)
                guard try DefaultState.type(path) == .typeDirectory else { throw ManagerError("The Protium staging directory points elsewhere.") }
            }
            let dest = builds.appendingPathComponent(release.version)
            if try DefaultState.type(dest) != nil {
                _ = try checked(release.version, full: true, expected: digest)
                return
            }
            let stage = builds.appendingPathComponent(".staging-" + UUID().uuidString)
            try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: stage) }
            let source = try Self.signedContents(in: volume, version: release.version).deletingLastPathComponent()
            let app = stage.appendingPathComponent("Protium.app")
            try runProcess("/usr/bin/ditto", [source.path, app.path])
            let contents = try Self.signedContents(in: stage, version: release.version)
            try Self.verifySignature(app)
            let client = stage.appendingPathComponent("steamclient-windows")
            try runProcess(contents.appendingPathComponent("SharedSupport/python/bin/python3").path,
                           ["-I", "-B", contents.appendingPathComponent("Resources/steamplay/steamplay").path, "steamclient"],
                           environment: ["WIN_STEAM_DLLS": client.path, "STEAMPLAY_HOME": stage.appendingPathComponent("setup").path])
            var hashes = [String: String]()
            for name in Self.clientFiles {
                let file = client.appendingPathComponent(name)
                guard try DefaultState.type(file) == .typeRegular,
                      (try files.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0 > 0 else {
                    throw ManagerError("Protium did not prepare " + name + ". Retry Stage Release.")
                }
                hashes[name] = try Release.digest(file)
            }
            let record = try Receipt(version: release.version, imageDigest: digest,
                                     sealDigest: Release.digest(contents.appendingPathComponent("_CodeSignature/CodeResources")), clientDigests: hashes)
            try JSONEncoder().encode(record).write(to: stage.appendingPathComponent("receipt.json"), options: .withoutOverwriting)
            do { try DefaultState.move(stage, to: dest) }
            catch { _ = try checked(release.version, full: true, expected: digest) }
        }
    }
}

enum ProtiumOption {
    static let values = [
        "SMM_PROTIUM_HUD=1": ("MTL_HUD_ENABLED", "1"),
        "SMM_PROTIUM_RETINA=auto": ("WINE_MAC_RETINA", "auto"),
        "SMM_PROTIUM_RETINA=on": ("WINE_MAC_RETINA", "1"),
        "SMM_PROTIUM_RETINA=off": ("WINE_MAC_RETINA", "0"),
        "SMM_PROTIUM_OVERLAY=off": ("PROTIUM_OVERLAY", "0"),
        "SMM_PROTIUM_OVERLAY=on": ("PROTIUM_OVERLAY", "1"),
        "SMM_PROTIUM_OVERLAY=all": ("PROTIUM_OVERLAY", "all"),
        "SMM_PROTIUM_NOFSYNC=1": ("PROTON_NO_FSYNC", "1"),
        "SMM_PROTIUM_NOCACHE=1": ("FEX_DISKCACHE", "0"),
        "SMM_PROTIUM_HID=1": ("PROTON_DISABLE_HIDRAW", "0"),
        "SMM_PROTIUM_NOSDL=1": ("PROTON_NO_SDL", "1"),
        "SMM_PROTIUM_NOSTATS=1": ("WINE_PROCESS_STATS", "0")
    ]
}

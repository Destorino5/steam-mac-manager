import Darwin
import Foundation

@main struct RealHadronImages {
    static func main() async throws {
        if CommandLine.arguments.count > 1 {
            try childStage(CommandLine.arguments)
            return
        }
        let root = files.temporaryDirectory.appendingPathComponent("smm-official-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let disk = URL(fileURLWithPath: files.currentDirectoryPath)
        let resources = root.appendingPathComponent("adapter")
        try files.copyItem(at: disk.appendingPathComponent("Resources/adapter"), to: resources)
        try files.copyItem(at: disk.appendingPathComponent(".build/hadron-entry"), to: resources.appendingPathComponent("hadron-entry"))
        let steam = root.appendingPathComponent("Fixture Steam.app"), np = root.appendingPathComponent("Fixture NotProton.app")
        let config = testConfig(root)
        let versions = HadronVersions(config: config)
        var staged = [String: HadronBuild]()
        var packages = [String: URL]()
        for version in ["0.4.1", "0.4.0"] {
            let data = try Data(contentsOf: disk.appendingPathComponent(".build/hadron-\(version).json"))
            let release = try JSONDecoder().decode(Release.self, from: data)
            let asset = try release.package(for: .hadron)
            guard release.version == version else { throw ManagerError("Unexpected official tag.") }
            let image = try await release.download(.hadron, into: root.appendingPathComponent("Downloads"))
            let build = try versions.stageImage(image, release: release)
            staged[version] = build
            packages[version] = image
            print("PASS official Hadron \(build.id), disk image \(asset.digest ?? ""), verified staged app and Valve files")
        }
        guard try Set(versions.staged().map(\.version)) == ["0.4.0", "0.4.1"] else { throw ManagerError("Missing real release after staging.") }
        // Real staged applications, real manager registration and pointer; the Steam host is a fixture.
        guard let first = staged["0.4.0"]?.id, let second = staged["0.4.1"]?.id else { throw ManagerError("Missing build ID.") }
        guard let older = packages["0.4.0"], let newer = packages["0.4.1"] else { throw ManagerError("Missing official images.") }
        let oldDigest = try Release.digest(older), newDigest = try Release.digest(newer)
        let heldMount = files.temporaryDirectory.appendingPathComponent("smm-finder-fixture-" + UUID().uuidString)
        try files.createDirectory(at: heldMount, withIntermediateDirectories: false)
        defer { _ = rmdir(heldMount.path) }

        // Keep the other identically named release mounted throughout. A label alone
        // would select the wrong signed build. A busy original must take the copy path.
        try HadronDiskImage.attachReadOnly(newer, at: heldMount)
        defer { if HadronDiskImage.mountedVolume(for: newer) != nil { try? HadronDiskImage.eject(heldMount) } }
        guard HadronDiskImage.mountedVolume(for: newer)?.resolvingSymlinksInPath().path == heldMount.resolvingSymlinksInPath().path else {
            throw ManagerError("Could not identify the externally opened 0.4.1 image.")
        }
        let borrowed = HadronDiskImage(attach: { _, _ in throw ManagerError("A mounted release was attached twice.") })
        let fromOpen = try borrowed.stage(newer, digest: newDigest) { volume in
            try versions.stageApp(volume.appendingPathComponent("Hadron.app"), version: "0.4.1")
        }
        guard fromOpen.id == second, HadronDiskImage.mountedVolume(for: newer) != nil else { throw ManagerError("Lost the external mount.") }
        print("PASS borrowed the exact already-open release and left it mounted")

        var attempts = 0, copyURL: URL?
        let contended = HadronDiskImage(attach: { candidate, mount in
            attempts += 1
            if candidate == older {
                throw ManagerError("hdiutil exited 1. hdiutil: WARNING: deprecated. hdiutil: attach failed - Resource busy")
            }
            guard mount == nil, candidate != newer, try Release.digest(candidate) == oldDigest else { throw ManagerError("Retry picked the wrong image.") }
            copyURL = candidate
            try HadronDiskImage.attachReadOnly(candidate, at: mount)
        })
        let recovered = try contended.stage(older, digest: oldDigest) { volume in
            try versions.stageApp(volume.appendingPathComponent("Hadron.app"), version: "0.4.0")
        }
        guard recovered.id == first, attempts == 2, let copyURL, !files.fileExists(atPath: copyURL.path),
              HadronDiskImage.mountedVolume(for: newer) != nil, try Release.digest(older) == oldDigest else {
            throw ManagerError("The busy retry lost the cached file or disturbed the external image.")
        }
        print("PASS injected Resource busy, mounted a verified private copy of 0.4.0 while 0.4.1 was open, ejected the copy and preserved the cache")
        var failures = 0
        let refuse = HadronDiskImage(attach: { _, _ in failures += 1; throw ManagerError("Resource busy") })
        do {
            _ = try refuse.stage(older, digest: oldDigest) { _ in throw ManagerError("Unexpected staging after persistent busy") }
            throw ManagerError("Expected a busy error")
        } catch {
            guard failures == 3, error.localizedDescription.contains("verified download is cached") else { throw error }
        }
        var attachCalls = 0
        let damaged = HadronDiskImage(attach: { _, _ in attachCalls += 1; throw ManagerError("invalid image format") })
        do {
            _ = try damaged.stage(older, digest: newDigest) { _ in throw ManagerError("Unexpected stage for a bad checksum") }
            throw ManagerError("Expected a checksum error")
        } catch {
            guard attachCalls == 0, error.localizedDescription.contains("upstream SHA-256") else { throw error }
        }
        do {
            _ = try damaged.stage(older, digest: oldDigest) { _ in throw ManagerError("Unexpected stage after a bad attach") }
            throw ManagerError("Expected a non-busy attach error")
        } catch {
            guard attachCalls == 1, error.localizedDescription == "invalid image format" else { throw error }
        }
        guard try versions.staged().count == 2, try versions.selection().current == nil else {
            throw ManagerError("A failed stage changed staged builds or the active runtime.")
        }
        try HadronDiskImage.eject(heldMount)
        print("PASS persistent busy preserved both builds and the original runtime selection")

        try interruptedStaging("--interrupt-alpha6", root: root, image: older, older: first, newer: second)
        try interruptedStaging("--interrupt-primary", root: root, image: older, older: first, newer: second)
        try interruptedStaging("--interrupt-private-copy", root: root, image: older, older: first, newer: second)

        let original = versions.builds.appendingPathComponent(first + "/Hadron.app")
        let registered = Integration(support: root, resources: resources, steamApp: steam, notProtonApp: np, hadronApp: original)
        let hook = original.appendingPathComponent("Contents/SharedSupport/runtime/steam/notproton.dylib")
        let installed = steam.appendingPathComponent("Contents/MacOS/notproton.dylib")
        let provider = np.appendingPathComponent("Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/notproton.dylib")
        for target in [installed, provider] {
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: hook, to: target)
        }
        try PropertyListSerialization.data(fromPropertyList: ["LSEnvironment": ["DYLD_INSERT_LIBRARIES": installed.path]],
                                           format: .xml, options: 0).write(to: steam.appendingPathComponent("Contents/Info.plist"))
        let managed = HadronVersions(config: registered)
        try registered.install {}
        let choices = SteamChoiceRegistration(config: registered, binary: disk.appendingPathComponent(".build/fex-runner"))
        guard try choices.sync(requireSteamQuit: {}) == 3 else { throw ManagerError("Missing official Hadron Steam choices.") }
        let menu = try choices.desired()
        guard Set(menu.map(\.title)) == ["SMM Hadron 0.4.0", "SMM Hadron 0.4.1", "SMM Hadron Latest"] else {
            throw ManagerError("Incorrect names for official Hadron Steam entries.")
        }
        for item in menu {
            let folder = choices.tools.appendingPathComponent(item.id)
            _ = try SteamChoiceRegistration.Receipt.read(folder, verify: true)
            let target = try HadronVersions.launchDirectory(in: root, pin: item.pin)
            guard target.lastPathComponent == (item.pin ?? second) else { throw ManagerError("Incorrect official runtime for " + item.title) }
            try runProcess(folder.appendingPathComponent("run").path, ["getcompatpath"],
                           environment: ["STEAM_COMPAT_DATA_PATH": root.appendingPathComponent("Steam/steamapps/compatdata/2420510").path])
        }
        print("PASS published signed 0.4.0 and 0.4.1 as independent Steam pins and Latest, resolved each and invoked all three compatibility tools")
        try managed.activate(second) {}
        guard try managed.selection().current == second, try managed.selection().previous == first else { throw ManagerError("Real activation selected the wrong build.") }
        try files.removeItem(at: root.appendingPathComponent("Downloads"))
        try managed.activate(first, rollback: true) {}
        guard try managed.selection().current == first, try managed.selection().previous == second else { throw ManagerError("Real rollback selected the wrong build.") }
        print("PASS real signed Hadron builds activated and rolled back using staged Valve files after removing the downloaded packages")

    }
}

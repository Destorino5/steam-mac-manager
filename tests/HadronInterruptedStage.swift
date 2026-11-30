import Darwin
import Foundation

extension RealHadronImages {
    static func testConfig(_ root: URL) -> Integration {
        Integration(support: root, resources: root.appendingPathComponent("adapter"),
                    steamApp: root.appendingPathComponent("Fixture Steam.app"),
                    notProtonApp: root.appendingPathComponent("Fixture NotProton.app"),
                    hadronApp: root.appendingPathComponent("Hadron.app"))
    }

    // This executable runs in a separate process for both the interrupted attempt
    // and the retry. An OS mount exists before the first child is killed. No Swift
    // cleanup or state is shared with the second child.
    static func childStage(_ args: [String]) throws {
        guard args.count == 5 else { throw ManagerError("Invalid staging test arguments.") }
        let mode = args[1], root = URL(fileURLWithPath: args[2]), image = URL(fileURLWithPath: args[3])
        let marker = URL(fileURLWithPath: args[4])
        let data = try Data(contentsOf: URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/hadron-0.4.0.json"))
        let release = try JSONDecoder().decode(Release.self, from: data)
        let versions = HadronVersions(config: testConfig(root))
        if mode == "--resume" {
            guard try versions.stageImage(image, release: release).id == "0.4.0-db928256" else { throw ManagerError("Wrong resumed build.") }
            return
        }
        guard let digest = try release.package(for: .hadron).digest else { throw ManagerError("Missing test digest.") }
        func holdAtMount(_ candidate: URL) throws -> Never {
            guard let actual = HadronDiskImage.mountedVolume(for: candidate) else { throw ManagerError("The test image was not mounted.") }
            try JSONEncoder().encode([candidate.path, actual.path]).write(to: marker, options: .atomic)
            while true { sleep(1) }
        }
        if mode == "--interrupt-alpha6" {
            let legacy = files.temporaryDirectory.appendingPathComponent("smm-hadron-" + UUID().uuidString)
            try files.createDirectory(at: legacy, withIntermediateDirectories: false)
            try runProcess("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", legacy.path, image.path])
            try holdAtMount(image)
        }
        let interrupted = HadronDiskImage(attach: { candidate, mount in
            if mode == "--interrupt-private-copy", candidate == image { throw ManagerError("Resource busy") }
            try HadronDiskImage.attachReadOnly(candidate, at: mount)
            try holdAtMount(candidate)
        })
        _ = try interrupted.stage(image, digest: digest) { _ in throw ManagerError("The first process reached the copy unexpectedly.") }
    }

    static func interruptedStaging(_ mode: String, root: URL, image: URL, older: String, newer: String) throws {
        let versions = HadronVersions(config: testConfig(root))
        // Recreate the tester's on-disk state in this disposable fixture. Only 0.4.1
        // is staged. Keep the independently verified image and seed Valve's files.
        let staged = versions.builds.appendingPathComponent(older)
        let bridge = root.appendingPathComponent("Hadron/valve/bridge")
        if !files.fileExists(atPath: bridge.path) {
            try files.createDirectory(at: bridge.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: staged.appendingPathComponent("Support/valve/bridge"), to: bridge)
        }
        try files.removeItem(at: staged)
        guard try versions.staged().map(\.id) == [newer] else { throw ManagerError("Expected only the 0.4.1 baseline.") }
        let before = try versions.selection()
        let marker = root.appendingPathComponent("attached-" + mode)
        func start(_ operation: String) throws -> Process {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            proc.arguments = [operation, root.path, image.path, marker.path]
            try proc.run()
            return proc
        }
        let first = try start(mode)
        defer { if first.isRunning { kill(first.processIdentifier, SIGKILL); first.waitUntilExit() } }
        for _ in 0..<400 where first.isRunning && !files.fileExists(atPath: marker.path) { usleep(100000) }
        guard first.isRunning, files.fileExists(atPath: marker.path),
              let paths = try? JSONDecoder().decode([String].self, from: Data(contentsOf: marker)), paths.count == 2 else {
            throw ManagerError("The interrupted staging child never reached the real mount.")
        }
        let source = URL(fileURLWithPath: paths[0]), volume = URL(fileURLWithPath: paths[1])
        defer {
            if HadronDiskImage.mountedVolume(for: source, at: volume) != nil { try? HadronDiskImage.eject(volume) }
            if mode == "--interrupt-alpha6" { _ = rmdir(volume.path) }
        }
        if mode != "--interrupt-alpha6" {
            do {
                _ = try HadronDiskImage().stage(image, digest: Release.digest(image)) { _ in throw ManagerError("A second writer entered the live stage.") }
                throw ManagerError("Expected a busy staging lock.")
            } catch {
                guard error.localizedDescription.contains("already staging") else { throw error }
            }
        }
        kill(first.processIdentifier, SIGKILL)
        first.waitUntilExit()
        guard first.terminationReason == .uncaughtSignal, HadronDiskImage.mountedVolume(for: source, at: volume) != nil else {
            throw ManagerError("The interrupted process did not leave an attached disk image.")
        }
        let resumed = try start("--resume")
        resumed.waitUntilExit()
        let after = try versions.selection()
        guard resumed.terminationStatus == 0, try Set(versions.staged().map(\.id)) == [newer, older], before == after else {
            throw ManagerError("A fresh process failed to add 0.4.0 to the existing 0.4.1 setup.")
        }
        if mode == "--interrupt-alpha6" {
            guard HadronDiskImage.mountedVolume(for: image, at: volume) != nil else { throw ManagerError("The retry ejected a legacy borrowed mount.") }
            print("PASS killed alpha.6's hdiutil mount sequence with only 0.4.1 staged, then a fresh manager staged 0.4.0 and left the legacy volume open")
        } else {
            guard HadronDiskImage.mountedVolume(for: image) == nil, !files.fileExists(atPath: volume.appendingPathComponent("Hadron.app").path),
                  source.path == image.path || !files.fileExists(atPath: source.path) else { throw ManagerError("An owned staging mount or fallback copy survived the retry.") }
            print("PASS \(mode) killed the staging process at a real mount, then a fresh process staged 0.4.0, retained 0.4.1 and released the owned volume")
        }
    }
}

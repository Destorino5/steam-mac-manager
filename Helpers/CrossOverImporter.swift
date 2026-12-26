// The helper has no Steam installer, tool-list writer, or GUI entry point.
import Darwin
import Foundation

extension Bundle {
    // The manager supplies resources extracted from the digest-pinned public release.
    static var module: Bundle = .main
}

extension String.LocalizationValue.StringInterpolation {
    // Older Foundation SDKs require a String when formatting an abbreviated digest.
    mutating func appendInterpolation(_ value: Substring) {
        appendInterpolation(String(value))
    }
}

enum AppLog {
    static func note(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

#if !SMM_COMPONENT_TESTS
@main
#endif
enum CrossOverImporter {
    static let fm = FileManager.default
    static let work = SupportPaths.applicationSupport.appending(path: "Steam Mac Manager/CrossOver Imports")

    static func failure(_ reason: String) -> StepFailure { StepFailure(step: "Import CrossOver", detail: reason) }

    static func input(_ path: String) throws -> (RunnerBuild, CrossOverInstall) {
        let app = CrossOverSource.inspect(bundle: URL(fileURLWithPath: path))
        guard case let .supported(build) = app.support else {
            throw failure("\(app.name) is not a supported CrossOver build. Supported releases: \(SupportedRunners.versionList).")
        }
        try CrossOverLicense.requireValid(for: app)
        return (build, app)
    }

    static func filesIn(_ root: URL) throws -> [String] {
        try fm.subpathsOfDirectory(atPath: root.path).filter { path in
            let kind = try fm.attributesOfItem(atPath: root.appending(path: path).path)[.type] as? FileAttributeType
            if kind == .typeDirectory { return false }
            guard kind == .typeRegular else { throw failure("Unexpected file in the verified runtime payload: \(path)") }
            return true
        }.sorted()
    }

    static var runtime: URL { SupportPaths.applicationSupport.appending(path: NotProtonComponents.runtime) }

    static var priorBridge: URL {
        SupportPaths.applicationSupport.appending(path: NotProtonComponents.priorRuntime + "/bridge")
    }

    // 1.3.1 and 1.2.9 used a different ARM64 ntdll and did not install a second
    // Windows lsteamclient for ARM64. Never select those layouts for new builds.
    static func priorBuild(_ build: RunnerBuild) -> RunnerBuild? {
        guard build.releaseVersion.compare("20261211", options: .numeric) != .orderedDescending else { return nil }
        guard build.flavor == "fex" else { return build }
        let arm64 = [
            "27.0.0.40921-fex": "5a93b5a009fcc4f60bf35010a2940bf37b18f93229b000456f093b9529a55956",
            "27.0.0.41069-fex": "ef23d45b712b4dd5f5f4c5705f5c754505e2e337e63ee5ec2e1c44b4967e3fa7",
            "27.0.0.41073-fex": "35968dd81d58ece666f03bcdcf6ca2643e13ef7e1490ba33c661ab9b52f14020",
            "27.0.0.41303-fex": "c000c190de8495cb8466fbfb90ee006872d044e34bb796df638a40ca8347ede2",
            "27.0.0.41428-fex": "252a0140c48da92d6773159a545736618988a66600868103e5f862da814cd701",
        ]
        guard let digest = arm64[build.id] else { return nil }
        var expected = build.patchedNtdll
        expected[.aarch64Windows] = digest
        return RunnerBuild(bundleVersion: build.bundleVersion, releaseVersion: build.releaseVersion,
                           flavor: build.flavor, loaderSHA256: build.loaderSHA256,
                           cleanNtdll: build.cleanNtdll, patchedNtdll: expected, tools: build.tools)
    }

    // Only accept an exact prior bridge alongside an older verified deployment.
    // Unknown files or mixed generations never qualify for this exception.
    static func previousBridge(_ bridge: URL) -> Bool {
        let known = bridge == priorBridge ? [
            "aarch64-unix-lsteamclient.so": "bff013ee68e0c4290080d4db9b8117e7777b4e79fb3804f923431e516fd6390d",
            "i386-windows-lsteamclient.dll": "b4711d0300a7d14c641b3592ed9a87326e5930c3a0946a5470fc5c0ee699bb8c",
            "npload.so": "4233ba41ddc2e42a5c8f4cfec5d16d39fb45eeb10ccf4861ceadfc6642168cc1",
            "steam.exe": "ae99ecaf4ece57b4601d1b319280d1a884c1441dc1b45a7b2b0215ed732b9612",
            "x86_64-unix-lsteamclient.so": "95bdafcf6175f9c10b2cbb7c15bd5c36945add71a8989f6272dd4a0f7e3a0e42",
            "x86_64-windows-lsteamclient.dll": "f8ebb3974325c522403cc6ec44be204b8205eed23f9ae3ad60705fcc805d601c",
        ] : [
            "aarch64-unix-lsteamclient.so": "54ee73427b04300416b876000971363b5798922c7ff4aa32ed3f262c8a8c047c",
            "i386-windows-lsteamclient.dll": "e5ca7b5df0b71c6574cd5c529156d2c51209208f5f9b28bf09562ca1d7529e70",
            "npload.so": "4233ba41ddc2e42a5c8f4cfec5d16d39fb45eeb10ccf4861ceadfc6642168cc1",
            "steam.exe": "de0fc3507e09dcad4e6ef0afe4bfebf95743b86c02dd04a9c40b54f1b6e43d9b",
            "x86_64-unix-lsteamclient.so": "84fe7b5c6ed66b8981f23a8cbc0f793eb4e292f87bfb56ed19d6869cf780e292",
            "x86_64-windows-lsteamclient.dll": "73df0431d0517b1d741f1a984ad7149af2ec8c6119d8d9a3f54cdb0ac8cbebbe",
        ]
        return BridgePayload.entries.allSatisfy { entry in
            guard let expected = known[entry.resource] else { return false }
            return entry.bridgePaths.allSatisfy { Digest.sha256IfPresent(bridge.appending(path: $0)) == expected }
        }
    }

    static func usesPreviousRuntime(_ build: RunnerBuild, root: URL) -> Bool {
        guard let prior = priorBuild(build),
              !fm.fileExists(atPath: runtime.appending(path: "bridge/wine/" + build.id).path) else { return false }
        let hasPrivate = fm.fileExists(atPath: priorBridge.appending(path: "wine/" + build.id).path)
        guard hasPrivate || build.bundleVersion != "27.0.0.41428" else { return false }
        let bridge = hasPrivate ? priorBridge : SupportPaths.bridge
        return previousBridge(bridge) &&
            RunnerPatcher.verify(build: prior, root: root, bridge: bridge, priorLayout: true).isEmpty
    }

    static func stageSupport(payload: URL, to staged: URL, existing: URL = runtime.appending(path: "bridge"),
                             downloads: URL = work.appending(path: "Valve downloads")) async throws {
        let bridge = staged.appending(path: "bridge")
        let source = try BridgePayload.locate(root: payload.appending(path: "bridge"))
        _ = try BridgePayload.stage(located: source, bridge: bridge)
        let manifest = try ValvePackageManifest.bundled()
        let candidates = existing == runtime.appending(path: "bridge") ? [existing, priorBridge, SupportPaths.bridge] : [existing]
        if let sourceBridge = candidates.first(where: { candidate in
            manifest.files.allSatisfy { Digest.sha256IfPresent(candidate.appending(path: $0.bridgePath)) == $0.sha256 }
        }) {
            for file in manifest.files {
                let dst = bridge.appending(path: file.bridgePath)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: sourceBridge.appending(path: file.bridgePath), to: dst)
                guard try Digest.sha256(of: dst) == file.sha256 else { throw failure("A shared Valve file changed during import. Retry.") }
            }
        } else {
            _ = try await ValveFetcher.run(manifest: manifest, bridge: bridge, downloads: downloads)
        }
    }

    static func kind(_ url: URL) throws -> FileAttributeType? {
        do { return try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
        catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError { return nil }
    }

    static func directory(_ url: URL, under root: URL) throws {
        if url.standardizedFileURL.path == root.standardizedFileURL.path { return }
        try directory(url.deletingLastPathComponent(), under: root)
        if let type = try kind(url) {
            guard type == .typeDirectory else { throw failure("The folder at \(url.path) points elsewhere or is occupied.") }
        } else { try fm.createDirectory(at: url, withIntermediateDirectories: false) }
    }

    // Check every collision before adding missing files. Completed files are reusable after an interruption.
    static func publishShared(_ staged: URL, to shared: URL = runtime,
                              under base: URL = SupportPaths.applicationSupport) throws {
        try directory(shared, under: base)
        var missing = [(URL, URL)]()
        for name in try filesIn(staged) {
            let file = staged.appending(path: name), dest = shared.appending(path: name)
            try directory(dest.deletingLastPathComponent(), under: base)
            if let type = try kind(dest) {
                guard type == .typeRegular, try Digest.sha256(of: file) == Digest.sha256(of: dest) else {
                    throw failure("The existing shared file \(name) differs from the verified bridge. Its original contents were kept.")
                }
            } else { missing.append((file, dest)) }
        }
        for (file, dest) in missing {
            guard link(file.path, dest.path) == 0 else { throw failure("Could not add \(dest.lastPathComponent). Retry the import.") }
        }
    }

    static func run(_ args: [String]) async throws {
        guard let mode = args.first else { throw failure("Missing import action.") }
        if mode == "check-local", args.count == 2 {
            _ = try inspect(localBundle(URL(fileURLWithPath: args[1])), baseline: true)
            return
        }
        if mode == "check-selected", args.count == 1 { _ = try selectedPayload(in: SupportPaths.applicationSupport); return }
        if mode == "check-app", args.count == 2 { _ = try input(args[1]); return }
        if mode == "check-existing", args.count == 1 {
            let builds = RunnerStore.installedBuilds()
            guard !builds.isEmpty else { throw failure("No supported deployed CrossOver builds were found. Choose Add CrossOver App instead.") }
            for build in builds {
                let status = CrossOverLicense.check(crossOverRoot: SupportPaths.clonedRoot(forBuild: build.id))
                guard status.licensed else { throw failure(status.detail) }
            }
            return
        }
        let adopting = mode == "adopt" && args.count == 1
        let selecting = mode == "select" && args.count == 4
        let checking = mode == "check-package" && args.count == 2
        guard adopting || selecting || checking || (mode == "import" && args.count == 2) else { throw failure("Invalid import arguments.") }
        let selected = mode == "import" ? try input(args[1]) : nil
        var fd: Int32 = -1
        defer { if fd >= 0 { FileLock.release(fd) } }
        if !checking {
            // NotProton locks the Application Support directory inode during installation.
            fd = open(SupportPaths.applicationSupport.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw failure("Another installation is in progress or Application Support is unavailable. Retry when it finishes.") }
            try directory(work, under: SupportPaths.applicationSupport)
            if selecting {
                guard let release = NotProtonComponents(version: args[1], digest: args[2]),
                      release.version.compare(NotProtonComponents.baseline.version, options: .numeric) != .orderedAscending,
                      release.version != NotProtonComponents.baseline.version || release == .baseline else {
                    throw failure("Invalid component release identity.")
                }
                try select(release, from: URL(fileURLWithPath: args[3]), in: SupportPaths.applicationSupport)
                return
            }
            for old in try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                where old.lastPathComponent.hasPrefix(".import-") && UUID(uuidString: String(old.lastPathComponent.dropFirst(8))) != nil {
                if try kind(old) == .typeDirectory { try fm.removeItem(at: old) }
            }
        }
        let stagingParent = checking ? fm.temporaryDirectory : work
        try fm.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        let temp = stagingParent.appending(path: ".import-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        if checking {
            let checked = try extract(URL(fileURLWithPath: args[1]), release: .baseline, to: temp)
            _ = try inspect(checked, baseline: true)
            let payload = try useBundle(checked)
            _ = try BridgePayload.locate(root: payload.appending(path: "bridge"))
            _ = try ValvePackageManifest.bundled()
            for build in SupportedRunners.all {
                for patch in NtdllPatcher.patches(for: build) { _ = try NtdllPatcher.payload(for: patch) }
            }
            let first = temp.appending(path: "first"), second = temp.appending(path: "second")
            try fm.createDirectory(at: first, withIntermediateDirectories: false)
            try fm.createDirectory(at: second, withIntermediateDirectories: false)
            let downloads = temp.appending(path: "downloads")
            try await stageSupport(payload: payload, to: first, existing: temp.appending(path: "empty"), downloads: downloads)
            try fm.removeItem(at: downloads)
            try await stageSupport(payload: payload, to: second, existing: first.appending(path: "bridge"), downloads: downloads)
            guard !fm.fileExists(atPath: downloads.path), try filesIn(first) == filesIn(second) else { throw failure("Could not reuse the verified Valve files.") }
            let shared = temp.appending(path: "test runtime")
            try publishShared(first, to: shared, under: temp)
            try publishShared(second, to: shared, under: temp)
            let changed = shared.appending(path: "bridge/steam.exe")
            try Data("foreign".utf8).write(to: changed, options: .atomic)
            do {
                try publishShared(second, to: shared, under: temp)
                throw CocoaError(.fileWriteUnknown)
            } catch let rejection as StepFailure {
                guard rejection.detail.contains("differs"), try Data(contentsOf: changed) == Data("foreign".utf8) else { throw rejection }
            }
            print("Verified NotProton 1.3.3, Valve downloads, offline reuse, repeated publication and conflict preservation.")
            return
        }

        let payload = try selectedPayload(in: SupportPaths.applicationSupport)
        let builds = selected.map { [$0.0] } ?? RunnerStore.installedBuilds()
        guard !builds.isEmpty else { throw failure("No supported deployed CrossOver builds were found.") }
        let stage = temp.appending(path: "shared"), bridge = stage.appending(path: "bridge")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        try await stageSupport(payload: payload, to: stage)
        var newRunner: (URL, URL)?
        var records = [(String, Data)]()
        for build in builds {
            let dest = SupportPaths.runnerRoot(forBuild: build.id)
            let root: URL
            try directory(SupportPaths.runners, under: SupportPaths.applicationSupport)
            if try kind(dest) != nil {
                guard try kind(dest) == .typeDirectory, try kind(dest.appending(path: "CrossOver")) == .typeDirectory else {
                    throw failure("The existing runner location is occupied.")
                }
                root = dest.appending(path: "CrossOver")
                let status = CrossOverLicense.check(crossOverRoot: root)
                guard status.licensed else { throw failure(status.detail) }
            } else if let (_, app) = selected {
                let dir = temp.appending(path: "runner")
                try RunnerInstaller.copyPayload(from: app.crossOverRoot, to: dir)
                root = dir.appending(path: "CrossOver")
                newRunner = (dir, dest)
            } else { throw failure("A deployed build disappeared during import. Retry.") }
            try RunnerInstaller.verifyClone(build: build, root: root)
            let previous = newRunner == nil && usesPreviousRuntime(build, root: root)
            if !previous { _ = try NtdllPatcher.stage(build: build, runnerRoot: root, bridge: bridge) }
            if newRunner != nil { _ = try RunnerPatcher.install(build: build, root: root, bridge: bridge) }
            let problems = previous ? [] : RunnerPatcher.verify(build: build, root: root, bridge: bridge)
            guard problems.isEmpty else { throw failure("Build \(build.id) failed verification. " + problems.joined(separator: "\n")) }
            let rows = SupportedRunners.tools(for: [build])
            guard !rows.isEmpty else { throw failure("This build has no supported translator on this macOS version.") }
            let table = rows.map { [$0.name, $0.build, $0.tool.flavor.rawValue, $0.display].joined(separator: "\t") + "\n" }.joined()
            records.append((build.id, Data(table.utf8)))
        }
        if try kind(bridge.appending(path: "wine")) != nil { try publishShared(stage) }
        if let (from, to) = newRunner {
            guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else { throw failure("Could not publish the verified CrossOver build. Retry the import.") }
        }
        let receipts = work.appending(path: "Builds")
        try directory(receipts, under: SupportPaths.applicationSupport)
        for (id, bytes) in records {
            let file = receipts.appending(path: id + ".tsv")
            if let type = try kind(file) {
                guard type == .typeRegular else { throw failure("The import receipt path is occupied.") }
                if (try Data(contentsOf: file)) == bytes { continue }
            }
            try bytes.write(to: file, options: .atomic)
        }
    }

    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) }
        catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
    }
}

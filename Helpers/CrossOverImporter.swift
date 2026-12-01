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

@main
enum CrossOverImporter {
    static let fm = FileManager.default
    static let archiveSHA = "6837e38327e904dd60ef6dbeb06afa8e0c48233c8632e0a60365c88928237a69"
    static let bundlePath = "NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle"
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

    // Verify exactly the runtime resources we consume. A locally installed matching
    // NotProton release is a valid offline source, even if it never configured Steam.
    static func localComponents(_ app: URL, copyTo dest: URL? = nil) throws {
        let helper = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let table = helper.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/adapter/crossover-components.tsv")
        let bytes = try Data(contentsOf: table)
        guard Digest.sha256(of: bytes) == "df240bb64d6d78e9ad4e67796aa06d7fb5407a42e058985412291e857beff35e" else { throw failure("The bundled component inventory is damaged.") }
        let source = app.appending(path: "Contents/Resources/NotProtonApp_NotProtonApp.bundle")
        for line in String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { throw failure("Invalid component inventory.") }
            let relative = String(parts[1]), file = source.appending(path: relative)
            guard try kind(file) == .typeRegular else { throw failure("A local component is missing: " + relative) }
            let check: URL
            if let dest {
                check = dest.appending(path: relative)
                try fm.createDirectory(at: check.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: file, to: check)
            } else { check = file }
            guard try Digest.sha256(of: check) == String(parts[0]) else { throw failure("The local NotProton components differ from 1.2.9.") }
        }
    }

    static func components(_ archive: URL, in temp: URL) throws -> URL {
        let dir = temp.appending(path: bundlePath)
        if archive.pathExtension.lowercased() == "app" {
            try localComponents(archive, copyTo: dir)
        } else {
            guard try Digest.sha256(of: archive) == archiveSHA else { throw failure("The NotProton 1.2.9 package failed its SHA-256 check.") }
            let resources = bundlePath + "/Contents/Resources/"
            let parts = ["valve-packages.manifest", "detour*.bin", "payload/bridge/*", "payload/fonts/*",
                         "payload/iconmaker", "payload/appinfo", "payload/overlay-shim.dylib"]
            try Shell.check("/usr/bin/unzip", ["-qo", archive.path, bundlePath + "/Contents/Info.plist"] + parts.map { resources + $0 } + ["-d", temp.path])
        }
        guard let bundle = Bundle(url: dir) else { throw failure("The release is missing its resource bundle.") }
        Bundle.module = bundle
        return dir.appending(path: "Contents/Resources/payload")
    }

    static func filesIn(_ root: URL) throws -> [String] {
        try fm.subpathsOfDirectory(atPath: root.path).filter { path in
            let kind = try fm.attributesOfItem(atPath: root.appending(path: path).path)[.type] as? FileAttributeType
            if kind == .typeDirectory { return false }
            guard kind == .typeRegular else { throw failure("Unexpected file in the verified runtime payload: \(path)") }
            return true
        }.sorted()
    }

    static func stageSupport(payload: URL, to staged: URL, existing: URL = SupportPaths.bridge,
                             downloads: URL = work.appending(path: "Valve downloads")) async throws {
        let bridge = staged.appending(path: "bridge")
        let source = try BridgePayload.locate(root: payload.appending(path: "bridge"))
        _ = try BridgePayload.stage(located: source, bridge: bridge)
        for name in ["fonts", "iconmaker", "appinfo", "overlay-shim.dylib"] {
            try fm.copyItem(at: payload.appending(path: name), to: staged.appending(path: name))
        }
        for name in ["iconmaker", "appinfo"] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.appending(path: name).path)
        }
        let manifest = try ValvePackageManifest.bundled()
        if manifest.files.allSatisfy({ Digest.sha256IfPresent(existing.appending(path: $0.bridgePath)) == $0.sha256 }) {
            for file in manifest.files {
                let dst = bridge.appending(path: file.bridgePath)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: existing.appending(path: file.bridgePath), to: dst)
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
    static func publishShared(_ staged: URL, to shared: URL = SupportPaths.support,
                              under base: URL = SupportPaths.applicationSupport) throws {
        try directory(shared, under: base)
        var missing = [(URL, URL)]()
        for name in try filesIn(staged) {
            let file = staged.appending(path: name), dest = shared.appending(path: name)
            try directory(dest.deletingLastPathComponent(), under: base)
            if let type = try kind(dest) {
                guard type == .typeRegular, try Digest.sha256(of: file) == Digest.sha256(of: dest) else {
                    throw failure("The existing shared file \(name) differs from NotProton 1.2.9. It was kept. Use a matching component release before retrying.")
                }
            } else { missing.append((file, dest)) }
        }
        for (file, dest) in missing {
            guard link(file.path, dest.path) == 0 else { throw failure("Could not add \(dest.lastPathComponent). Retry the import.") }
        }
    }

    static func run(_ args: [String]) async throws {
        guard let mode = args.first else { throw failure("Missing import action.") }
        if mode == "check-local", args.count == 2 { try localComponents(URL(fileURLWithPath: args[1])); return }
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
        let adopting = mode == "adopt" && args.count == 2
        let checking = mode == "check-package" && args.count == 2
        guard adopting || checking || (mode == "import" && args.count == 3) else { throw failure("Invalid import arguments.") }
        let selected = mode == "import" ? try input(args[2]) : nil
        var fd: Int32 = -1
        defer { if fd >= 0 { FileLock.release(fd) } }
        if !checking {
            // NotProton locks the Application Support directory inode during installation.
            fd = open(SupportPaths.applicationSupport.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw failure("Another installation is in progress or Application Support is unavailable. Retry when it finishes.") }
            try directory(work, under: SupportPaths.applicationSupport)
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
        let payload = try components(URL(fileURLWithPath: args[1]), in: temp)
        if checking {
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
            print("Verified NotProton 1.2.9, Valve downloads, offline reuse, repeated publication and conflict preservation.")
            return
        }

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
            _ = try NtdllPatcher.stage(build: build, runnerRoot: root, bridge: bridge)
            if newRunner != nil { _ = try RunnerPatcher.install(build: build, root: root, bridge: bridge) }
            let problems = RunnerPatcher.verify(build: build, root: root, bridge: bridge)
            guard problems.isEmpty else { throw failure("Build \(build.id) failed verification. " + problems.joined(separator: "\n")) }
            let rows = SupportedRunners.tools(for: [build])
            guard !rows.isEmpty else { throw failure("This build has no supported translator on this macOS version.") }
            let table = rows.map { [$0.name, $0.build, $0.tool.flavor.rawValue, $0.display].joined(separator: "\t") + "\n" }.joined()
            records.append((build.id, Data(table.utf8)))
        }
        try publishShared(stage)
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

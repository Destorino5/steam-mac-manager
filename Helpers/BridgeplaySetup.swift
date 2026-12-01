import Darwin
import Foundation

extension Bundle { static var module: Bundle = .main }
extension String.LocalizationValue.StringInterpolation {
    mutating func appendInterpolation(_ value: Substring) { appendInterpolation(String(value)) }
}
enum AppLog {
    static func note(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}

@main enum BridgeplaySetup {
    static let fm = FileManager.default
    static func failure(_ text: String) -> StepFailure { StepFailure(step: "Bridgeplay WineCX", detail: text) }

    static func directory(_ folder: URL) throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw failure("The managed folder is occupied or points elsewhere.")
        }
    }

    static func writeLauncher(_ payload: URL, into tool: URL, build: BridgeplayBuild) throws {
        let source = payload.appending(path: "run")
        guard try Digest.sha256(of: source) == "1ad23e6fc0d2841137f2d7f6630c0b0a08ba4e96ad7cd4d211d057d4c24661c5" else { throw failure("The released launcher has changed.") }
        var script = try String(contentsOf: source, encoding: .utf8)
        let locations = """
        np_support="$HOME/Library/Application Support/bridgeplay"
        # Before the app moves the support folder over, a game still runs from the old one.
        if [ ! -d "$np_support" ] && [ -d "$HOME/Library/Application Support/notproton" ]; then
          np_support="$HOME/Library/Application Support/notproton"
        fi
        """
        let paths = [
            (#"open -n -g -b com.bridgeplay.Bridgeplay --args --notify "$title" "$subtitle" "$body" ||"#, ""),
            ("Move Bridgeplay to Applications, open it and click Install.", "Quit Steam. In SMM Prefixes, select the Bridgeplay prefix and choose Archive & Start Fresh."),
            ("Couldn't find the Bridgeplay app", "Open Steam Mac Manager to manage this prefix"),
            (#"for shortcut in "$HOME"/Applications/*.app; do"#, #"for shortcut in "$np_support"/shortcuts/*.app; do"#),
            ("com.notproton.launcher.$app_id", "io.github.destorino5.SteamMacManager.bridgeplay.$app_id"),
            (locations, #"np_support="${SMM_BRIDGEPLAY_SUPPORT:?Missing SMM Bridgeplay deployment}""#),
            (#"export CX_HOME="$HOME/Library/Application Support/CrossOver""#, #"export CX_HOME="$np_support/cx-home""#),
            (#"$(dirname "$STEAM_COMPAT_DATA_PATH")/notproton-template"#, #"$SMM_BRIDGEPLAY_TEMPLATES"#),
            (#"$(dirname "$STEAM_COMPAT_DATA_PATH")/.notproton-template.lock"#, #"$SMM_BRIDGEPLAY_TEMPLATES.lock"#),
            (#"steam_root="$(dirname "$(dirname "$(dirname "$STEAM_COMPAT_DATA_PATH")")")""#, #"steam_root="$(dirname "$(dirname "$(dirname "$SMM_BRIDGEPLAY_BASE")")")""#),
            (#"other="$library/steamapps/compatdata/$app_id""#, #"other="$library/steamapps/compatdata/$app_id/smm-bridgeplay""#)
        ]
        for (from, to) in paths {
            guard script.contains(from) else { throw failure("The Bridgeplay launch paths have changed.") }
            script = script.replacingOccurrences(of: from, with: to)
        }
        try directory(tool)
        let run = tool.appending(path: "run")
        try Data(script.utf8).write(to: run)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        try Shell.check("/bin/sh", ["-n", run.path])
        try Data((build.id + "\n").utf8).write(to: tool.appending(path: "build"))
        try Data("rosetta\n".utf8).write(to: tool.appending(path: "flavor"))
        try Data(("\"display_name\" \"SMM Bridgeplay WineCX " + build.rawValue + "\"\n").utf8).write(to: tool.appending(path: "compatibilitytool.vdf"))
    }

    static func verify(_ build: BridgeplayBuild, in folder: URL) throws {
        guard let release = FreeEngineWinecx.release(build: build.id), build.ready(in: folder) else {
            throw failure("This managed build is incomplete.")
        }
        let root = build.runner(in: folder)
        try RunnerInstaller.verifyClone(build: release.runner, root: root)
        let problems = FreeEngineWinecx.layoutProblems(root: root, release: release) +
            RunnerPatcher.verify(build: release.runner, root: root, bridge: folder.appending(path: "bridge"))
        guard problems.isEmpty else { throw failure("Runtime verification failed: " + problems.joined(separator: ", ")) }
        let record = try String(contentsOf: folder.appending(path: "launcher.sha256"), encoding: .utf8)
        guard try Digest.sha256(of: folder.appending(path: "tool/run")) == record else { throw failure("The staged launcher has changed.") }
    }

    static func stage(_ build: BridgeplayBuild, archive: URL, store: URL, at dest: URL) async throws {
        guard let release = FreeEngineWinecx.release(build: build.id),
              try Digest.sha256(of: archive) == BridgeplayBuild.packageDigest else { throw failure("The official Bridgeplay package failed verification.") }
        let temp = store.appending(path: ".stage-" + UUID().uuidString)
        try directory(temp)
        defer { try? fm.removeItem(at: temp) }
        let bundlePath = "Bridgeplay.app/Contents/Resources/BridgeplayApp_BridgeplayApp.bundle"
        try Shell.check("/usr/bin/unzip", ["-qo", archive.path, bundlePath + "/Contents/*", "-x", "*/._*", "*/payload/notproton.dylib", "*/payload/signatures/*", "-d", temp.path])
        guard let bundle = Bundle(url: temp.appending(path: bundlePath)) else { throw failure("Missing Bridgeplay resources.") }
        Bundle.module = bundle
        let payload = try InstallPayload.root()
        let runtime = temp.appending(path: "runtime"), cache = store.appending(path: "Downloads")
        try directory(runtime)
        try directory(cache)
        let engine = try await PinnedDownload.obtain(file: release.archive, sha256: release.sha256, bases: release.bases,
                                                     into: cache.appending(path: build.id), step: FreeEngineWinecx.step, from: "GitHub")
        let renderer = try await PinnedDownload.obtain(file: release.renderer.archive, sha256: release.renderer.sha256, bases: release.renderer.bases,
                                                       into: cache.appending(path: "renderer"), step: FreeEngineWinecx.step, from: "GitHub")
        let prepared = try FreeEngineWinecx.unpack(engine, renderer: renderer, release: release, engines: temp.appending(path: "engine"), gptkRoots: [])
        let root = build.runner(in: runtime)
        try directory(root.deletingLastPathComponent())
        try fm.moveItem(at: prepared.crossOverRoot, to: root)
        try RunnerInstaller.verifyClone(build: release.runner, root: root)
        let bridge = runtime.appending(path: "bridge")
        _ = try BridgePayload.stage(located: BridgePayload.locate(root: payload.appending(path: "bridge")), bridge: bridge)
        _ = try await ValveFetcher.run(bridge: bridge, downloads: cache.appending(path: "Valve"))
        _ = try NtdllPatcher.stage(build: release.runner, runnerRoot: root, bridge: bridge)
        _ = try RunnerPatcher.install(build: release.runner, root: root, bridge: bridge)
        for name in ["fonts", "appinfo", "iconmaker", "overlay-shim.dylib", "gamecontrollerdb.txt", "gamefixes"] {
            try fm.copyItem(at: payload.appending(path: name), to: runtime.appending(path: name == "gamefixes" ? "gamefixes-default" : name))
        }
        for name in ["appinfo", "iconmaker"] { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.appending(path: name).path) }
        try directory(runtime.appending(path: "cx-home"))
        try writeLauncher(payload, into: runtime.appending(path: "tool"), build: build)
        let hash = try Digest.sha256(of: runtime.appending(path: "tool/run"))
        try Data(hash.utf8).write(to: runtime.appending(path: "launcher.sha256"))
        try Data().write(to: runtime.appending(path: "use.lock"))
        try Data(build.receipt.utf8).write(to: runtime.appending(path: "smm-build"))
        try verify(build, in: runtime)
        try fm.moveItem(at: runtime, to: dest)
    }

    static func run(_ args: [String]) async throws {
        guard args.count >= 3, let build = BridgeplayBuild(rawValue: args[2]),
              (args[0] == "stage" && args.count == 4) || (["disable", "enable", "verify"].contains(args[0]) && args.count == 3) else { throw failure("Invalid staging request.") }
        let store = URL(fileURLWithPath: args[1]), live = build.folder(in: store), archived = build.folder(in: store, archived: true)
        try directory(store)
        let fd = open(store.appending(path: "stage.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw failure("Could not open the staging lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw failure("Another Bridgeplay stage is in progress.") }
        try directory(live.deletingLastPathComponent())
        try directory(archived.deletingLastPathComponent())
        for dir in try fm.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)
            where dir.lastPathComponent.hasPrefix(".stage-") && UUID(uuidString: String(dir.lastPathComponent.dropFirst(7))) != nil {
            if try fm.attributesOfItem(atPath: dir.path)[.type] as? FileAttributeType == .typeDirectory { try fm.removeItem(at: dir) }
        }
        if args[0] == "disable" {
            let use = open(live.appending(path: "use.lock").path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            guard use >= 0 else { throw failure("The WineCX build has no use lock.") }
            defer { close(use) }
            guard flock(use, LOCK_EX | LOCK_NB) == 0 else { throw failure("This WineCX build is running. Quit its games and try again.") }
            try verify(build, in: live)
            try fm.moveItem(at: live, to: archived)
            return
        }
        if fm.fileExists(atPath: live.path) || args[0] == "verify" { try verify(build, in: live); return }
        if fm.fileExists(atPath: archived.path) || args[0] == "enable" {
            try verify(build, in: archived)
            try fm.moveItem(at: archived, to: live)
            return
        }
        try await stage(build, archive: URL(fileURLWithPath: args[3]), store: store, at: live)
    }

    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) }
        catch { AppLog.note(error.localizedDescription); exit(1) }
    }
}

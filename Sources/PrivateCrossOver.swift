import Darwin
import Foundation

extension CrossOverRelease {
    static func launcher(in support: URL) -> URL {
        NotProtonComponents.launcher(in: support)
    }

    private func privateFolder(in support: URL) -> URL {
        Self.launcher(in: support).deletingLastPathComponent()
            .appendingPathComponent(build).appendingPathComponent(engine.rawValue).appendingPathComponent(source)
    }

    func runnable(in support: URL) -> Bool {
        let cx = support.appendingPathComponent("notproton/runners/crossover-" + build + "/CrossOver")
        let loader = engine == .fex ? "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine" : "lib/wine/x86_64-unix/wine"
        let servers = engine == .fex ? ["bin/wineserver-arm64"] : ["bin/wineserver", "bin/wineserver-x86"]
        return files.isExecutableFile(atPath: cx.appendingPathComponent(loader).path) &&
            servers.contains { files.isExecutableFile(atPath: cx.appendingPathComponent($0).path) }
    }

    static func installLauncher(_ bundled: URL, in support: URL) throws {
        let dest = launcher(in: support)
        let bytes = try Data(contentsOf: bundled)
        if let type = try DefaultState.type(dest) {
            guard type == .typeRegular else { throw ManagerError("The private CrossOver launcher path is occupied.") }
            // Every registered pin mirrors this launcher, including pins created by alpha.10.
            if NotProtonComponents.selected(in: support) != nil || (try? Data(contentsOf: dest)) == bytes { return }
        }
        try files.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: dest, options: .atomic)
    }

    // A build/flavor has its own copy in a folder bearing its upstream tool name.
    // NotProton uses that name for variants and for its optional prefix-rebuild dialog.
    func privateRunner(in support: URL) throws -> URL {
        guard runnable(in: support) else { throw ManagerError("The selected CrossOver deployment is incomplete.") }
        let script = Self.launcher(in: support)
        let bytes = try Data(contentsOf: script)
        let dir = privateFolder(in: support), run = dir.appendingPathComponent("run")
        let label = display
        let manifest = "\"compatibilitytools\"\n{\n  \"compat_tools\"\n  {\n    \"\(source)\"\n    {\n      \"display_name\" \"\(label)\"\n    }\n  }\n}\n"
        let descriptors = ["build": build + "\n", "flavor": engine.rawValue + "\n", "compatibilitytool.vdf": manifest]
        func ready() throws -> Bool {
            guard try DefaultState.type(dir) == .typeDirectory else { return false }
            guard Set(try files.contentsOfDirectory(atPath: dir.path)) == Set(Array(descriptors.keys) + ["run"]),
                  try DefaultState.type(run) == .typeRegular else { throw ManagerError("The private CrossOver runner folder contains unfamiliar files.") }
            for (name, _) in descriptors {
                guard try DefaultState.type(dir.appendingPathComponent(name)) == .typeRegular else { throw ManagerError("A private runner file points elsewhere.") }
            }
            return files.isExecutableFile(atPath: run.path) && files.contentsEqual(atPath: run.path, andPath: script.path) &&
                descriptors.allSatisfy { (try? String(contentsOf: dir.appendingPathComponent($0.key), encoding: .utf8)) == $0.value }
        }
        if try ready() { return run }
        let parent = dir.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(".setup-" + UUID().uuidString)
        try files.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: tmp) }
        let exe = tmp.appendingPathComponent("run")
        try bytes.write(to: exe)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        for (name, value) in descriptors { try Data(value.utf8).write(to: tmp.appendingPathComponent(name)) }
        if try DefaultState.type(dir) != nil {
            guard renamex_np(tmp.path, dir.path, UInt32(RENAME_SWAP)) == 0 else { throw ManagerError("Could not refresh the private CrossOver runner.") }
        } else {
            do { try DefaultState.move(tmp, to: dir) }
            catch { if try !ready() { throw error } }
        }
        return run
    }
}

import Darwin
import Foundation

extension CrossOverImporter {
    static var adapter: URL {
        URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources/adapter")
    }

    static func inventory() throws -> [String: String] {
        let data = try Data(contentsOf: adapter.appending(path: "crossover-components.tsv"))
        guard Digest.sha256(of: data) == "457f596b121808426c13877f765e15c19e117c2132d5f5f1ac5ff63826557366" else {
            throw failure("The bundled component inventory is damaged.")
        }
        var hashes = [String: String]()
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "\t")
            guard pair.count == 2 else { throw failure("Invalid component inventory.") }
            hashes[String(pair[1])] = String(pair[0])
        }
        return hashes
    }

    static func inspect(_ bundle: URL, baseline: Bool) throws -> [String: String] {
        var hashes = [String: String]()
        for (path, expected) in try inventory() {
            let file = bundle.appending(path: path)
            guard try kind(file) == .typeRegular else { throw failure("Missing required NotProton resource: " + path) }
            let actual = try Digest.sha256(of: file)
            // These are coupled to the compiled Wine importer, its deployed builtins and the Valve fetcher.
            let coupled = path.hasPrefix("Contents/Resources/detour") || path.contains("/payload/bridge/") ||
                path.hasSuffix("/valve-packages.manifest")
            guard !(baseline || coupled) || actual == expected else {
                throw failure("This NotProton package needs a different SMM integration (\(file.lastPathComponent)).")
            }
            hashes[path] = actual
        }
        guard Bundle(url: bundle)?.bundleIdentifier == "app.NotProtonApp.resources" else {
            throw failure("Unrecognised NotProton resource bundle.")
        }
        return hashes
    }

    static func localBundle(_ app: URL) -> URL {
        app.appending(path: "Contents/Resources/" + NotProtonComponents.bundle)
    }

    static func extract(_ source: URL, release: NotProtonComponents, to stage: URL) throws -> URL {
        let bundle = stage.appending(path: NotProtonComponents.bundle)
        let paths = try inventory().keys.sorted()
        if source.pathExtension.lowercased() == "app" {
            guard release == .baseline else { throw failure("Use the official release archive for this version.") }
            let from = localBundle(source)
            for path in paths {
                let file = from.appending(path: path), destination = bundle.appending(path: path)
                guard try kind(file) == .typeRegular else { throw failure("A local NotProton component is missing.") }
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: file, to: destination)
            }
        } else {
            guard try kind(source) == .typeRegular, try Digest.sha256(of: source) == release.digest else {
                throw failure("The NotProton package failed its published SHA-256 check.")
            }
            // Extract only exact regular-file members used by SMM, including the game launcher.
            let archiveBundle = "NotProton.app/Contents/Resources/" + NotProtonComponents.bundle
            try Shell.check("/usr/bin/unzip", ["-qo", source.path] + paths.map { archiveBundle + "/" + $0 } + ["-d", stage.path])
            try fm.moveItem(at: stage.appending(path: archiveBundle), to: bundle)
            try fm.removeItem(at: stage.appending(path: "NotProton.app"))
        }
        return bundle
    }

    static func prepareLauncher(_ bundle: URL, release: NotProtonComponents, at target: URL) throws {
        let original = bundle.appending(path: "Contents/Resources/payload/run")
        let patch = adapter.appending(path: "steam-provider/crossover-prefix.patch")
        try Shell.check("/usr/bin/patch", ["-f", "-s", "-F", "0", "-o", target.path, "-i", patch.path, original.path])
        var script = try String(contentsOf: target, encoding: .utf8)
        let required = ["#!/bin/sh\n", "getcompatpath)", "waitforexitandrun)", "$np_tool_dir/flavor", "$np_tool_dir/build",
                        "bridge_src=\"$np_support/bridge\"", "open -b io.github.destorino5.SteamMacManager"]
        guard script.hasPrefix(required[0]), required.allSatisfy({ script.contains($0) }) else {
            throw failure("The NotProton game launcher interface has changed and needs a newer SMM integration.")
        }
        let privatePayload = "$HOME/Library/Application Support/" + release.relativeFolder +
            "/" + NotProtonComponents.bundle + "/Contents/Resources/payload"
        for name in ["fonts", "iconmaker", "appinfo", "overlay-shim.dylib", "ownlaunch", "plugin-host.dylib"] {
            let shared = "$np_support/" + name, full = "$HOME/Library/Application Support/notproton/" + name
            guard script.contains(shared) || script.contains(full) else {
                throw failure("The NotProton launcher now locates " + name + " differently.")
            }
            script = script.replacingOccurrences(of: shared, with: "$smm_payload/" + name)
                .replacingOccurrences(of: full, with: "$smm_payload/" + name)
        }
        let sharedBridge = "bridge_src=\"$np_support/bridge\""
        let privateBridge = "$HOME/Library/Application Support/" + NotProtonComponents.runtime + "/bridge"
        let priorBridge = "$HOME/Library/Application Support/" + NotProtonComponents.priorRuntime + "/bridge"
        // Keep 0.2.0 (shared) and 0.3.0 (private) runners paired with their own bridge.
        // Select by verified build, including both translator choices on the ARM64 app.
        script = script.replacingOccurrences(of: sharedBridge, with: sharedBridge + """

        smm_bridge="\(privateBridge)"
        smm_prior_bridge="\(priorBridge)"
        if [ -n "$np_build" ] && [ -d "$smm_bridge/wine/$np_build" ]; then
          bridge_src="$smm_bridge"
        elif [ -n "$np_build" ] && [ -d "$smm_prior_bridge/wine/$np_build" ]; then
          bridge_src="$smm_prior_bridge"
        fi
        """)
        script = "#!/bin/sh\n" + release.header + "\nsmm_payload=\"" + privatePayload + "\"\n" + String(script.dropFirst(required[0].count))
        try Data(script.utf8).write(to: target, options: .atomic)
        try Shell.check("/bin/sh", ["-n", target.path])
    }

    // Persist a full selection, then publish its launcher. Every old pin can keep running
    // through an interrupted update because the new launcher is the final atomic write.
    static func select(_ release: NotProtonComponents, from source: URL, in support: URL) throws {
        let launcher = NotProtonComponents.launcher(in: support)
        let manager = support.appending(path: "Steam Mac Manager")
        try directory(manager, under: support)
        let lock = open(manager.appending(path: "registration.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw failure("Could not open the SMM registration lock.") }
        defer { close(lock) }
        guard lockf(lock, F_TLOCK, 0) == 0 else { throw failure("Another SMM registration is in progress.") }
        if let old = NotProtonComponents.selected(in: support) {
            let order = old.version.compare(release.version, options: .numeric)
            guard order == .orderedAscending || old == release else {
                throw failure("A newer or differently published NotProton release is already selected.")
            }
        }
        let dest = release.folder(in: support), cache = dest.deletingLastPathComponent()
        try directory(cache, under: support)
        try directory(launcher.deletingLastPathComponent(), under: support)
        if let type = try kind(launcher), type != .typeRegular { throw failure("The private launcher path is occupied.") }
        let temp = cache.appending(path: ".prepare-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let bundle = try extract(source, release: release, to: temp)
        var hashes = try inspect(bundle, baseline: release == .baseline)
        for tool in ["iconmaker", "appinfo", "ownlaunch"] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundle.appending(path: "Contents/Resources/payload/" + tool).path)
        }
        let script = temp.appending(path: "crossover-run")
        try prepareLauncher(bundle, release: release, at: script)
        let bytes = try Data(contentsOf: script)
        hashes["crossover-run"] = Digest.sha256(of: bytes)
        try JSONEncoder().encode(hashes).write(to: temp.appending(path: "inventory.json"))
        if let type = try kind(dest) {
            guard type == .typeDirectory, try kind(dest.appending(path: "inventory.json")) == .typeRegular else {
                throw failure("The component cache path is occupied.")
            }
            guard renamex_np(temp.path, dest.path, UInt32(RENAME_SWAP)) == 0 else { throw failure("Could not refresh the component cache.") }
        } else { try fm.moveItem(at: temp, to: dest) }
        try bytes.write(to: launcher, options: .atomic)
    }

    static func selectedPayload(in support: URL) throws -> URL {
        guard let release = NotProtonComponents.selected(in: support) else { throw failure("Prepare the CrossOver components first.") }
        let folder = release.folder(in: support), bundle = folder.appending(path: NotProtonComponents.bundle)
        let recorded = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: "inventory.json")))
        var actual = try inspect(bundle, baseline: release == .baseline)
        actual["crossover-run"] = try Digest.sha256(of: NotProtonComponents.launcher(in: support))
        guard actual == recorded else { throw failure("The prepared NotProton files changed. Prepare the components again.") }
        return try useBundle(bundle)
    }

    static func useBundle(_ url: URL) throws -> URL {
        guard let bundle = Bundle(url: url) else { throw failure("Could not open the NotProton resources.") }
        Bundle.module = bundle
        return url.appending(path: "Contents/Resources/payload")
    }
}

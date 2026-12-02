import Darwin
import Foundation

// Used both by legacy FEX entries and the per-game tools. All dispatch is local.
@main struct FEXRunner {
    static func main() {
        do {
            let folder = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
            let tools = folder.deletingLastPathComponent()
            guard tools.lastPathComponent == "compatibilitytools.d",
                  tools.deletingLastPathComponent().lastPathComponent == "Steam Mac Manager" else {
                throw ManagerError("Launch this registered compatibility tool from Steam.")
            }
            let support = tools.deletingLastPathComponent().deletingLastPathComponent()
            let raw = Array(CommandLine.arguments.dropFirst())
            let verb = raw.first ?? ""
            let choice = try SteamChoiceRegistration.Receipt.read(folder, verify: false).choice
            let env = ProcessInfo.processInfo.environment
            var sharing: LocalGameSaves?
            if verb == "waitforexitandrun" || (verb == "run" && choice.engine == .protium) || (verb == "runinprefix" && choice.engine != .hadron && choice.engine != .protium), let path = env["STEAM_COMPAT_DATA_PATH"], path.hasPrefix("/"),
               !path.split(separator: "/").contains("..") {
                let base = URL(fileURLWithPath: path).standardizedFileURL
                let id = base.lastPathComponent, expected = env["STEAM_COMPAT_APP_ID"] ?? ""
                if !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }),
                   expected.isEmpty || expected == "0" || expected == id,
                   base.deletingLastPathComponent().lastPathComponent == "compatdata",
                   base.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "steamapps" {
                    sharing = LocalGameSaves(game: DefaultState(root: base), support: support)
                }
            }
            if choice.engine == .protium { try launchProtium(choice, in: support, arguments: raw, sharing: sharing) }
            let otherArgs = Array(raw.prefix(2)) + raw.dropFirst(2).filter { ProtiumOption.values[$0] == nil }
            if choice.engine == .bridgeplay { try launchBridgeplay(choice, in: support, arguments: otherArgs, sharing: sharing) }
            let args = Array(otherArgs.prefix(2)) + otherArgs.dropFirst(2).filter { bridgeplayOptions[$0] == nil }
            if choice.engine == .hadron {
                if verb != "getcompatpath" {
                    let selected = try HadronVersions.launchDirectory(in: support, pin: choice.pin)
                    guard setenv("SMM_SELECTED_HADRON", selected.path, 1) == 0 else { throw POSIXError(.ENOMEM) }
                }
                try execute(folder.appendingPathComponent("hadron-adapter"), args, family: .hadron, sharing: sharing)
            }
            let selected = try choice.crossOverTarget(in: support)
            let run = try selected.privateRunner(in: support)
            if selected.engine == .fex { try checkFEX(support: support, build: selected.build, verb: verb) }
            try execute(run, Array(args.prefix(2)) + args.dropFirst(2).filter { !hadronSettings.contains($0) }, family: .crossover, sharing: sharing)
        } catch {
            FileHandle.standardError.write(Data(("Steam Mac Manager: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static let hadronSettings: Set<String> = ["SMM_HADRON_HUD=1", "SMM_HADRON_SCROLL=1", "SMM_HADRON_VSYNC=game",
        "SMM_HADRON_VSYNC=on", "SMM_HADRON_VSYNC=off", "SMM_HADRON_SCALE=off", "SMM_HADRON_SCALE=1.5",
        "SMM_HADRON_SCALE=1.72", "SMM_HADRON_SCALE=2.0", "SMM_HADRON_SCALE=3.0"]

    private static let bridgeplayOptions = [
        "SMM_BRIDGEPLAY_HUD=1": ("MTL_HUD_ENABLED", "1"),
        "SMM_BRIDGEPLAY_RETINA=1": ("NOTPROTON_RETINA", "1"),
        "SMM_BRIDGEPLAY_BACKEND=dxmt": ("NOTPROTON_BACKEND", "dxmt"),
        "SMM_BRIDGEPLAY_BACKEND=dxvk": ("NOTPROTON_BACKEND", "dxvk"),
        "SMM_BRIDGEPLAY_BACKEND=auto": ("NOTPROTON_BACKEND", "")
    ]

    private static func launchProtium(_ choice: SteamChoice, in support: URL, arguments: [String], sharing: LocalGameSaves?) throws -> Never {
        let verb = arguments.first ?? ""
        // The SMM provider asks for the managed data directory before starting a game.
        guard ["run", "waitforexitandrun", "runinprefix", "getcompatpath"].contains(verb) else { exit(0) }
        let env = ProcessInfo.processInfo.environment
        guard let path = env["STEAM_COMPAT_DATA_PATH"], path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw ManagerError("Steam did not supply a compatibility data directory.")
        }
        let base = URL(fileURLWithPath: path).standardizedFileURL, id = base.lastPathComponent
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }),
              base.deletingLastPathComponent().lastPathComponent == "compatdata",
              base.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "steamapps",
              [env["SteamAppId"], env["STEAM_COMPAT_APP_ID"]].compactMap({ $0 }).allSatisfy({ $0.isEmpty || $0 == "0" || $0 == id }) else {
            throw ManagerError("Unexpected Steam game data directory for Protium.")
        }
        let data = base.appendingPathComponent("smm-protium"), pfx = data.appendingPathComponent("pfx")
        for dir in [base, data, pfx] {
            if let type = try DefaultState.type(dir), type != .typeDirectory { throw ManagerError("The managed Protium directory points elsewhere.") }
        }
        if verb == "getcompatpath" { print(data.path); exit(0) }
        guard arguments.count >= 2 else { throw ManagerError("Steam did not supply an executable to Protium.") }
        let versions = ProtiumVersions(support: support), selected = try versions.target(choice.pin)
        let contents = selected.appendingPathComponent("Protium.app/Contents")
        let scripts = contents.appendingPathComponent("Resources/steamplay")
        let runtime = contents.appendingPathComponent("SharedSupport/runtime")
        let home = data.appendingPathComponent("steamplay")
        if let type = try DefaultState.type(home), type != .typeDirectory { throw ManagerError("The managed Protium settings folder points elsewhere.") }
        for dir in [pfx, home] { try files.createDirectory(at: dir, withIntermediateDirectories: true) }
        let fd = try ProtiumVersions.lockPrefix(data)
        defer { close(fd) }
        var variables = ["STEAM_COMPAT_DATA_PATH": data.path, "STEAM_COMPAT_APP_ID": id, "SteamAppId": id,
                         "STEAM_ROOT": support.appendingPathComponent("Steam").path, "STEAMPLAY_HOME": home.path,
                         "PROTIUM_NO_UPDATE_CHECK": "1", "PROTIUM_UPDATE_CACHE": home.appendingPathComponent("updates").path,
                         "PROTON_DIR": scripts.path, "WINE_INSTALL": runtime.path, "WINEPREFIX": pfx.path,
                         "GIO_MODULE_DIR": runtime.appendingPathComponent("lib/external/gio/modules").path,
                         "PROTIUM_PYTHON": contents.appendingPathComponent("SharedSupport/python/bin/python3").path,
                         "WIN_STEAM_DLLS": selected.appendingPathComponent("steamclient-windows").path,
                         "STEAMPLAY_TOOL_LOG": data.appendingPathComponent("steamplay-tool.log").path,
                         "STEAMPLAY_LOG": data.appendingPathComponent("steamplay-run.log").path]
        var args = Array(arguments.prefix(2))
        for arg in arguments.dropFirst(2) {
            if let (key, value) = ProtiumOption.values[arg] { variables[key] = value }
            else if bridgeplayOptions[arg] == nil && !hadronSettings.contains(arg) { args.append(arg) }
        }
        // wineboot starts the first wineserver. Give it the same process settings as the game.
        variables["WINEFSYNC"] = (variables["PROTON_NO_FSYNC"] ?? env["PROTON_NO_FSYNC"]) == "1" ? "0" : (env["WINEFSYNC"] ?? "1")
        variables["WINE_MAC_RETINA"] = variables["WINE_MAC_RETINA"] ?? env["WINE_MAC_RETINA"] ?? "auto"
        variables["WINEDLLOVERRIDES"] = env["WINEDLLOVERRIDES"] ?? "mscoree,mshtml="
        for (key, value) in variables {
            guard setenv(key, value, 1) == 0 else { throw POSIXError(.ENOMEM) }
        }
        let wine = runtime.appendingPathComponent("bin/wine")
        if verb == "runinprefix" { exit(try supervised(wine, Array(args.dropFirst()), lock: fd)) }
        let entry = scripts.appendingPathComponent("steamplay-tools/proton-macos/run")
        let play = { () throws -> Int32 in
            let note = data.appendingPathComponent("smm-protium-build")
            try? Data((selected.lastPathComponent + "\n").utf8).write(to: note, options: .atomic)
            return try supervised(entry, args, lock: fd)
        }
        if let sharing {
            do {
                let status = try sharing.launch(.protium, bootstrap: {
                    let boot = try supervised(wine, ["wineboot", "-u"], lock: fd)
                    guard boot == 0 else { return boot }
                    return try supervised(runtime.appendingPathComponent("bin/wineserver"), ["-w"], lock: fd)
                }, play: play)
                exit(status)
            } catch {
                sharing.recordError(error.localizedDescription)
                throw error
            }
        }
        exit(try play())
    }

    private static func launchBridgeplay(_ choice: SteamChoice, in support: URL, arguments: [String], sharing: LocalGameSaves?) throws -> Never {
        guard let build = BridgeplayBuild.staged(in: support).first(where: { choice.pin == nil || $0.rawValue == choice.pin }) else {
            throw ManagerError("Enable the selected WineCX build in SMM Runtimes.")
        }
        let folder = build.folder(in: BridgeplayBuild.store(in: support))
        // Keep the running selection available until the upstream launch exits.
        let use = open(folder.appendingPathComponent("use.lock").path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard use >= 0 else { throw ManagerError("The selected WineCX build moved. Select an enabled build.") }
        defer { close(use) }
        guard flock(use, LOCK_SH | LOCK_NB) == 0, build.ready(in: folder) else { throw ManagerError("The selected WineCX build is being disabled.") }
        let env = ProcessInfo.processInfo.environment
        guard let path = env["STEAM_COMPAT_DATA_PATH"], path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw ManagerError("Steam did not supply a game data folder.")
        }
        let base = URL(fileURLWithPath: path).standardizedFileURL, id = base.lastPathComponent
        let libraryData = base.deletingLastPathComponent()
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }), libraryData.lastPathComponent == "compatdata",
              libraryData.deletingLastPathComponent().lastPathComponent == "steamapps",
              env["STEAM_COMPAT_APP_ID"].map({ $0.isEmpty || $0 == "0" || $0 == id }) ?? true else { throw ManagerError("Unexpected Steam game data folder.") }
        let data = base.appendingPathComponent("smm-bridgeplay"), templates = libraryData.appendingPathComponent("smm-bridgeplay-templates")
        for dir in [base, data, data.appendingPathComponent("pfx"), templates] {
            if let type = try DefaultState.type(dir), type != .typeDirectory { throw ManagerError("A Bridgeplay prefix or template folder points elsewhere.") }
        }
        let lock = URL(fileURLWithPath: templates.path + ".lock")
        if let type = try DefaultState.type(lock), type != .typeRegular { throw ManagerError("The Bridgeplay template lock points elsewhere.") }
        if arguments.first != "getcompatpath" { try files.createDirectory(at: data, withIntermediateDirectories: true) }
        // The upstream sidebar writes to stock NotProton on older installations. SMM exposes these settings in Steam.
        var variables = ["NOTPROTON_QUICK_SETTINGS": "0", "SMM_BRIDGEPLAY_BASE": base.path, "SMM_BRIDGEPLAY_SUPPORT": folder.path,
                         "SMM_BRIDGEPLAY_TEMPLATES": templates.path, "STEAM_COMPAT_DATA_PATH": data.path, "STEAM_COMPAT_APP_ID": id]
        var actual = Array(arguments.prefix(2))
        for arg in arguments.dropFirst(2) {
            if let (key, value) = bridgeplayOptions[arg] { variables[key] = value }
            else if !hadronSettings.contains(arg) { actual.append(arg) }
        }
        for (key, value) in variables {
            guard setenv(key, value, 1) == 0 else { throw POSIXError(.ENOMEM) }
        }
        try execute(folder.appendingPathComponent("tool/run"), actual, family: .bridgeplay, sharing: sharing, holding: use)
    }

    private static func checkFEX(support: URL, build: String, verb: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard ["run", "waitforexitandrun"].contains(verb),
              let path = env["STEAM_COMPAT_DATA_PATH"], path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return }
        let root = URL(fileURLWithPath: path).standardizedFileURL
        let game = DefaultState(root: root)
        let app = env["STEAM_COMPAT_APP_ID"] ?? ""
        if (app.isEmpty || app == game.id), !game.id.isEmpty, game.id.utf8.allSatisfy({ (48...57).contains($0) }),
           root.deletingLastPathComponent().lastPathComponent == "compatdata",
           root.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "steamapps",
           try DefaultState.type(root) == .typeDirectory {
            FEXCheck(game: game, support: support).beforeLaunch(build: build, verb: verb, variant: env["NOTPROTON_RUNNER_VARIANT"])
        }
    }

    private static func supervised(_ file: URL, _ args: [String], lock: Int32?) throws -> Int32 {
        let argv = ([file.path] + args).map { strdup($0) } + [nil]
        defer { for word in argv { free(word) } }
        guard argv.dropLast().allSatisfy({ $0 != nil }) else { throw POSIXError(.ENOMEM) }
        let child = argv.withUnsafeBufferPointer { smm_start_child(file.path, $0.baseAddress!, lock ?? -1) }
        guard child >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let status = smm_wait_for_child(child)
        guard status >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return status
    }

    private static func execute(_ file: URL, _ args: [String], family: SaveFamily, sharing: LocalGameSaves?, holding lock: Int32? = nil) throws -> Never {
        if let sharing {
            do {
                let status = try sharing.launch(family, bootstrap: {
                    try supervised(file, [family == .hadron ? "run" : "runinprefix", "cmd.exe", "/d", "/c", "exit 0"], lock: lock)
                }, play: { try supervised(file, args, lock: lock) })
                exit(status)
            } catch {
                sharing.recordError(error.localizedDescription)
                throw error
            }
        }
        if let lock { exit(try supervised(file, args, lock: lock)) }
        let argv = ([file.path] + args).map { strdup($0) } + [nil]
        defer { for word in argv { free(word) } }
        guard argv.dropLast().allSatisfy({ $0 != nil }) else { throw POSIXError(.ENOMEM) }
        _ = argv.withUnsafeBufferPointer { execv(file.path, $0.baseAddress!) }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

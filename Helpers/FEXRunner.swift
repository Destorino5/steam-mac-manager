import Darwin
import Foundation

// Used both by legacy FEX entries and the per-game tools. All dispatch is local.
@main struct FEXRunner {
    static func main() {
        do {
            let folder = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
            let tools = folder.deletingLastPathComponent()
            guard tools.lastPathComponent == "compatibilitytools.d", tools.deletingLastPathComponent().lastPathComponent == "Steam" else {
                throw ManagerError("Launch this registered compatibility tool from Steam.")
            }
            let support = tools.deletingLastPathComponent().deletingLastPathComponent()
            let verb = CommandLine.arguments.dropFirst().first ?? ""
            if SteamChoice.ownsName(folder.lastPathComponent) {
                let choice = try SteamChoiceRegistration.Receipt.read(folder, verify: false).choice
                if choice.engine == .hadron {
                    if verb != "getcompatpath" {
                        let selected = try HadronVersions.launchDirectory(in: support, pin: choice.pin)
                        guard setenv("SMM_SELECTED_HADRON", selected.path, 1) == 0 else { throw POSIXError(.ENOMEM) }
                    }
                    try execute(folder.appendingPathComponent("hadron-adapter"))
                }
                let selected = try choice.crossOverTarget(in: support)
                guard let run = selected.runner(in: support) else { throw ManagerError("The selected CrossOver runner moved.") }
                if selected.engine == .fex { try checkFEX(support: support, build: selected.build, verb: verb) }
                try execute(run)
            }
            let legacy = try FEXTool.read(at: folder, verify: false).tool
            let runner = try legacy.stockRunner(in: tools, support: support)
            try checkFEX(support: support, build: legacy.build, verb: verb)
            try execute(runner)
        } catch {
            FileHandle.standardError.write(Data(("Steam Mac Manager: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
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

    private static func execute(_ file: URL) throws -> Never {
        guard let path = strdup(file.path) else { throw POSIXError(.ENOMEM) }
        CommandLine.unsafeArgv[0] = path
        execv(path, CommandLine.unsafeArgv)
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

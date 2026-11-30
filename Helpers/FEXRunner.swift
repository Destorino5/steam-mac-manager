import Foundation
import Darwin

@main struct FEXRunner {
    static func main() {
        do {
            let folder = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
            let tools = folder.deletingLastPathComponent()
            guard tools.lastPathComponent == "compatibilitytools.d", tools.deletingLastPathComponent().lastPathComponent == "Steam" else {
                throw ManagerError("Launch this registered FEX tool from Steam.")
            }
            let support = tools.deletingLastPathComponent().deletingLastPathComponent()
            let choice = try FEXTool.read(at: folder, verify: false).tool
            let runner = try choice.stockRunner(in: tools, support: support)
            let env = ProcessInfo.processInfo.environment
            if let verb = CommandLine.arguments.dropFirst().first, ["run", "waitforexitandrun"].contains(verb),
               let path = env["STEAM_COMPAT_DATA_PATH"], path.hasPrefix("/"),
               !path.split(separator: "/").contains("..") {
                let root = URL(fileURLWithPath: path).standardizedFileURL
                let game = DefaultState(root: root)
                let app = env["STEAM_COMPAT_APP_ID"] ?? ""
                if (app.isEmpty || app == game.id), !game.id.isEmpty, game.id.utf8.allSatisfy({ (48...57).contains($0) }),
                   root.deletingLastPathComponent().lastPathComponent == "compatdata",
                   root.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "steamapps",
                   try DefaultState.type(root) == .typeDirectory {
                    let check = FEXCheck(game: game, support: support)
                    check.beforeLaunch(build: choice.build, verb: verb, variant: env["NOTPROTON_RUNNER_VARIANT"])
                }
            }
            // Preserve the environment, current directory, signals, exit status and Steam's exact argument vector.
            guard let name = strdup(runner.path) else { throw POSIXError(.ENOMEM) }
            CommandLine.unsafeArgv[0] = name
            execv(name, CommandLine.unsafeArgv)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        } catch {
            FileHandle.standardError.write(Data(("Steam Mac Manager: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}

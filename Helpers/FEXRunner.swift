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
            let args = Array(CommandLine.arguments.dropFirst())
            let verb = args.first ?? ""
            let choice = try SteamChoiceRegistration.Receipt.read(folder, verify: false).choice
            if choice.engine == .hadron {
                if verb != "getcompatpath" {
                    let selected = try HadronVersions.launchDirectory(in: support, pin: choice.pin)
                    guard setenv("SMM_SELECTED_HADRON", selected.path, 1) == 0 else { throw POSIXError(.ENOMEM) }
                }
                try execute(folder.appendingPathComponent("hadron-adapter"), args)
            }
            let selected = try choice.crossOverTarget(in: support)
            let run = try selected.privateRunner(in: support)
            if selected.engine == .fex { try checkFEX(support: support, build: selected.build, verb: verb) }
            let hadronSettings: Set<String> = ["SMM_HADRON_HUD=1", "SMM_HADRON_SCROLL=1", "SMM_HADRON_VSYNC=game",
                "SMM_HADRON_VSYNC=on", "SMM_HADRON_VSYNC=off", "SMM_HADRON_SCALE=off", "SMM_HADRON_SCALE=1.5",
                "SMM_HADRON_SCALE=1.72", "SMM_HADRON_SCALE=2.0", "SMM_HADRON_SCALE=3.0"]
            try execute(run, Array(args.prefix(2)) + args.dropFirst(2).filter { !hadronSettings.contains($0) })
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

    private static func execute(_ file: URL, _ args: [String]) throws -> Never {
        let argv = ([file.path] + args).map { strdup($0) } + [nil]
        defer { for word in argv { free(word) } }
        guard argv.dropLast().allSatisfy({ $0 != nil }) else { throw POSIXError(.ENOMEM) }
        _ = argv.withUnsafeBufferPointer { execv(file.path, $0.baseAddress!) }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

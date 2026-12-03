import Foundation

struct SteamHealth: Equatable {
    enum Level: String { case ready, attention, notConfigured }
    let level: Level
    let title: String
    let detail: String

    static let checking = Self(level: .notConfigured, title: "Checking Steam integration…", detail: "")

    static func inspect(_ config: Integration, binary: URL) -> Self {
        guard plist(config.steamApp.appendingPathComponent("Contents/Info.plist"))["CFBundleIdentifier"] as? String == "com.valvesoftware.steam" else {
            return Self(level: .notConfigured, title: "Steam was not found", detail: "Install Steam and open it once, then refresh SMM.")
        }
        let registration = SteamChoiceRegistration(config: config, binary: binary)
        let host = config.host
        guard host == .manager else {
            return Self(level: registration.enabled ? .attention : .notConfigured,
                        title: registration.enabled ? "Steam's integration has changed" : "SMM is not set up in Steam",
                        detail: host == .other
                            ? "The launcher contains an unfamiliar or changed integration. Use its installer to restore Steam before setting up SMM."
                            : "Quit Steam and choose Set Up Steam to install SMM's compatibility panel. Your existing runtimes and game prefixes remain available.")
        }
        do {
            let payload = SteamProvider(config: config).payload
            guard let expected = buildID(payload.appendingPathComponent("notproton.dylib")),
                  expected == buildID(config.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")),
                  files.contentsEqual(atPath: payload.appendingPathComponent("profile.json").path,
                                      andPath: config.steamApp.appendingPathComponent("Contents/Resources/SMM-Steam-Profile.json").path) else {
                return Self(level: .attention, title: "Steam components need refreshing", detail: "Quit Steam and choose Sync Steam Compatibility Tools to apply this SMM version's integration.")
            }
            if let reason = try registration.refreshReason() {
                return Self(level: .attention, title: "Compatibility tools need refreshing", detail: reason)
            }
            return Self(level: .ready, title: "Steam integration is ready", detail: "The installed panel and registered launchers match this SMM build.")
        } catch {
            return Self(level: .attention, title: "A registered component needs attention", detail: error.localizedDescription)
        }
    }
}

struct DiagnosticRedactor {
    let home: URL
    let libraries: [URL]

    func redact(_ text: String) -> String {
        var result = text
        // Replace complete known roots first, including paths containing spaces.
        let roots = libraries.enumerated().map { ($0.element.standardizedFileURL.path, "<Steam library \($0.offset + 1)>") } + [(home.standardizedFileURL.path, "~")]
        for (path, label) in roots.sorted(by: { $0.0.count > $1.0.count }) {
            result = result.replacingOccurrences(of: path, with: label)
            if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
                result = result.replacingOccurrences(of: encoded, with: label)
            }
        }
        let replacements = [
            (#"(?i)(authorization\s*:\s*(?:bearer|basic)\s+)\S+"#, "$1<redacted>"),
            (#"(?i)\b(password|passwd|token|access_token|refresh_token|api[_-]?key)\s*[:=]\s*(?:\"[^\"]*\"|'[^']*'|[^\s&]+)"#, "$1=<redacted>"),
            (#"\b7656119[0-9]{10}\b"#, "<Steam account>"),
            (#"(?i)(?:/Users/|/home/)[^/\r\n]+"#, "<home>"),
            (#"(?i)/Volumes/[^/\r\n]+"#, "<volume>")
        ]
        for (pattern, replacement) in replacements {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: replacement)
        }
        return result
    }
}

struct DiagnosticReport: Identifiable {
    let id = UUID()
    let text: String

    static func capture(config: Integration, binary: URL, version: String, build: String,
                        runtimeLines: [String], game: PrefixGame? = nil, home: URL = files.homeDirectoryForCurrentUser) -> Self {
        let libraries = GamePrefix.libraries(in: config.support.appendingPathComponent("Steam"))
        let health = SteamHealth.inspect(config, binary: binary)
        let steam = plist(config.steamApp.appendingPathComponent("Contents/Info.plist"))
        #if arch(arm64)
        let architecture = "Apple Silicon (arm64)"
        #else
        let architecture = "x86_64"
        #endif
        var lines = ["Steam Mac Manager diagnostic report", "Captured: " + ISO8601DateFormatter().string(from: Date()),
                     "SMM: \(version) (build \(build))", "macOS: " + ProcessInfo.processInfo.operatingSystemVersionString,
                     "Architecture: " + architecture, "Steam launcher: " + (steam["CFBundleVersion"] as? String ?? "unavailable"),
                     "Integration: " + config.host.rawValue, "Health: \(health.level.rawValue) — \(health.title)", health.detail,
                     "Connected Steam libraries: \(libraries.count)", "", "Runtimes", runtimeLines.isEmpty ? "None staged" : runtimeLines.joined(separator: "\n")]
        if let game {
            lines += ["", "Selected game", "Name: " + game.title, "App ID: " + game.appID,
                      "Library: " + game.library.path, "Live prefixes: " + game.live.map { $0.family.title }.joined(separator: ", "),
                      "Archived prefixes: \(game.archived.count)", "", "Selected launch outcomes and save-sharing state",
                      FEXCheck(game: DefaultState(root: game.root), support: config.support).report()]
        }
        lines += ["", "Privacy: personal paths have been replaced. This report includes selected launch outcomes, not complete logs, save contents, registry files or environment variables.",
                  "Review this text before sharing it. SMM does not upload reports."]
        return Self(text: DiagnosticRedactor(home: home, libraries: libraries).redact(lines.joined(separator: "\n")))
    }
}

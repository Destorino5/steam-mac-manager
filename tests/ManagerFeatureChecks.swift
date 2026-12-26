import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw ManagerError("FAIL: " + message) }
}

@main struct ManagerFeatureChecks {
    static func main() throws {
        let root = files.temporaryDirectory.appendingPathComponent("smm-manager-features-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let text = #"""
        // Steam local app manifest
        "AppState" {
          "appid" "2420510"
          "name" "HoloCure — \"Save the Fans!\""
          "Nested" { "name" "Wrong nested title" }
        }
        """#
        try expect(SteamManifest.name(in: text, appID: "2420510") == "HoloCure — \"Save the Fans!\"", "localised title and escaped quotes")
        try expect(SteamManifest.name(in: text, appID: "999") == nil, "reject manifest for a different app ID")
        try expect(SteamManifest.name(in: String(text.dropLast()), appID: "2420510") == nil, "incomplete manifest falls back")
        try expect(SteamManifest.name(in: #""AppState" { "appid" "1" "name" "A" "name" "B" }"#, appID: "1") == nil, "ambiguous title falls back")
        let a = root.appendingPathComponent("Main Library"), b = root.appendingPathComponent("External Library")
        func prefix(_ library: URL, _ id: String, _ family: SaveFamily) throws -> GamePrefix {
            let gameRoot = library.appendingPathComponent("steamapps/compatdata/" + id)
            let url = family.prefix(gameRoot)
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            return GamePrefix(appID: id, family: family, url: url, state: DefaultState(root: gameRoot))
        }
        let ca = try prefix(a, "2420510", .crossover)
        let ha = try prefix(a, "2420510", .hadron)
        let cb = try prefix(b, "2420510", .crossover)
        let unknown = try prefix(a, "999", .protium)
        try text.write(to: a.appendingPathComponent("steamapps/appmanifest_2420510.acf"), atomically: true, encoding: .utf8)
        let games = PrefixGame.group([ha, cb, ca, unknown])
        try expect(games.count == 3, "same game in different libraries stays separate")
        let named = games.first { $0.title.hasPrefix("HoloCure") }!
        try expect(named.live.count == 2 && named.root.path == ca.state.root.standardizedFileURL.path, "all families grouped without moving paths")
        try expect(named.matches("holocure") && named.matches("2420"), "title and app ID search")
        try expect(!named.matches("HoloCure", libraryPath: b.path), "library filter isolates game state")
        try expect(games.contains { $0.title == "App 999" }, "missing manifest retains prefix access")
        let archive = GamePrefix(appID: ca.appID, family: .hadron,
                                 url: ca.state.root.appendingPathComponent("smm-hadron-archives/old/pfx"), state: ca.state, archivePhase: .archived)
        let archived = PrefixGame.group([archive, ca])[0]
        try expect(archived.archived.count == 1 && archived.live.count == 1, "archive remains under its game")
        let home = URL(fileURLWithPath: "/Users/Private Name")
        let redactor = DiagnosticRedactor(home: home, libraries: [a, b])
        let report = redactor.redact("\(home.path)/Library/Test\n\(a.path)/steamapps/log\n\(home.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)/Documents\nAuthorization: Bearer SECRET\npassword=\"private value\"\naccess_token=hidden&safe=1\n76561198012345678")
        for secret in ["Private Name", "Private%20Name", a.path, "SECRET", "private value", "hidden", "76561198012345678"] {
            try expect(!report.contains(secret), "redacts " + secret)
        }
        try expect(report.contains("<Steam library 1>") && report.contains("safe=1"), "redaction preserves useful context")
        let key = Data(repeating: 1, count: 32).base64EncodedString()
        try expect(UpdatePolicy.hasSigningKey(key) && !UpdatePolicy.hasSigningKey("") && !UpdatePolicy.hasSigningKey("AAAA"), "updater requires a full public key")
        try expect(UpdatePolicy.allowedChannels(previews: false).isEmpty && UpdatePolicy.allowedChannels(previews: true) == ["preview"], "stable default and explicit previews")
        let gate = UpdateInstallationGate()
        var installs = 0
        try expect(gate.postpone(whileBusy: true) { installs += 1 }, "installation waits for disk operation")
        gate.resumeIfIdle(false)
        try expect(installs == 0 && gate.isWaiting, "busy operation keeps update pending")
        gate.resumeIfIdle(true); gate.resumeIfIdle(true)
        try expect(installs == 1 && !gate.isWaiting, "installation resumes exactly once when idle")
        try checkGameSettings(in: root.appendingPathComponent("settings"))
        try checkStorage(in: root.appendingPathComponent("storage"))
        print("PASS: game grouping, library isolation, diagnostic redaction and updater policy")
    }
}

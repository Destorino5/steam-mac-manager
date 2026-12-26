import Foundation

func checkGameSettings(in root: URL) throws {
    func confirm(_ ok: Bool, _ why: String) throws {
        if !ok { throw ManagerError("FAIL settings: " + why) }
    }
    func rejects(_ action: () throws -> Void) -> Bool {
        do { try action(); return false } catch { return true }
    }
    func write(_ text: String, _ path: URL) throws {
        try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path)
    }
    let hadron = SteamChoice.hadron([HadronBuild(version: "0.4.1", id: "0.4.1-abbccdd")])[0]
    let fex = SteamChoice(engine: .fex, preview: true, pin: "27.0.0.41531-fex",
                          title: "SMM CrossOver FEX Preview 20261223", panelBuild: "27.0.0.41531-fex")
    let rosetta = SteamChoice(engine: .rosetta, preview: true, pin: nil,
                              title: "SMM CrossOver Rosetta Preview Latest", panelBuild: "27.0.0.41531-fex")
    let bridge = SteamChoice(engine: .bridgeplay, preview: false, pin: nil, title: "Bridgeplay", panelBuild: nil)
    let protium = SteamChoice.protium(["0.7.0"])[0]
    let app = "2420510"
    let user = "888888"
    let store = GameSettingsStore(support: root, appID: app, account: user)
    func resolve(_ id: String) throws -> SteamChoice {
        guard let choice = [hadron, fex, rosetta, bridge, protium].first(where: { $0.id == id }) else {
            throw ManagerError("Missing runtime")
        }
        return choice
    }
    func profile(_ tool: SteamChoice, _ fields: [String: String]) -> GameProfile {
        GameProfile(schema: 1, appID: app, toolID: tool.id, settings: fields)
    }
    let dxmt = "d3d11.metalSpatialUpscaleFactor=1.72;d3d11.preferredMaxFrameRate=60"
    let cross = profile(fex, ["DXMT_CONFIG": dxmt, "CX_X86_EMULATOR": "crossarch",
                              "MTL_HUD_ENABLED": "1", "CX_GRAPHICS_BACKEND": "dxmt", "WINEMSYNC": "0"])
    let had = profile(hadron, ["SMM_HADRON_HUD": "1", "SMM_HADRON_SCALE": "1.72"])
    for settings in [cross, had, profile(rosetta, ["ROSETTA_ADVERTISE_AVX": "0"]),
                     profile(bridge, ["SMM_BRIDGEPLAY_BACKEND": "dxvk", "SMM_BRIDGEPLAY_RETINA": "1"]),
                     profile(protium, ["SMM_PROTIUM_NOCACHE": "1", "SMM_PROTIUM_OVERLAY": "all"])] {
        let tool = try resolve(settings.toolID)
        let encoded = try settings.encoded()
        try confirm(try GameProfile.decode(encoded, for: app) == settings, "portable JSON for \(tool.title)")
        let args = try ProfileLaunch(#"--title "two words""#).replacing(with: settings, tool: tool)
        try confirm(args.contains("%command%") == tool.engine.isCrossOver && !args.contains("env "), "wrong wrapper")
        let parsed = try ProfileLaunch(args)
        try confirm(parsed.controls == settings.settings && parsed.arguments == #"--title "two words""#, "option round trip")
    }

    let config = root.appendingPathComponent("Steam/config/config.vdf")
    let local = root.appendingPathComponent("Steam/userdata/\(user)/config/localconfig.vdf")
    let other = root.appendingPathComponent("Steam/userdata/111/config/localconfig.vdf")
    func globalText(_ choice: String) -> String {
        "\u{feff}// comment\r\n\"InstallConfigStore\" { \"Software\" { \"Valve\" { \"Steam\" { \"CompatToolMapping\" { " +
            "\"0\" { \"name\" \"\(hadron.id)\" } \"\(app)\" { \"name\" \"\(choice)\" \"priority\" \"250\" } " +
            "\"99\" { \"name\" \"\(hadron.id)\" } } } } } }\r\n"
    }
    let localText = #"""
    "UserLocalConfigStore" {
      "Software" { "Valve" { "steam" { "Apps" {
        "2420510" { "LaunchOptions" "SMM_HADRON_HUD=1 SMM_HADRON_SCALE=1.72 --title \"two words\" --token private" }
        "99" { "LaunchOptions" "env SECRET=abc %command%" }
      } } } }
      "unrelated" { "2420510" { "LaunchOptions" "/Users/example/secret" } }
    }
    """#
    let global = globalText(hadron.id)
    try write(global, config)
    try write(localText, local)
    try write("keep", other)
    try confirm(try GameSettingsStore.accounts(in: root) == ["111", user], "multiple accounts")
    let (saved, _, skipped) = try store.export(resolve: resolve)
    let text = String(decoding: try saved.encoded(), as: UTF8.self)
    try confirm(saved == had && skipped && !["private", "token", "Users", user, "command", "LaunchOptions"].contains(where: text.contains),
                "private arguments, paths and account excluded")
    let data = try cross.encoded()
    let plan = try store.review(data, resolve: resolve)
    try confirm(plan.changed && plan.changedKeys.count == 7 && plan.previousTool == hadron.id, "preview shows overrides and resets")
    try confirm(try Data(contentsOf: config) == Data(global.utf8), "review did not write")
    try confirm(rejects { _ = try store.apply(plan, resolve: resolve) { throw ManagerError("Steam started") } }, "Steam running")
    try write(localText + " ", local)
    try confirm(rejects { _ = try store.apply(plan, resolve: resolve) {} }, "stale review")
    try write(localText, local)
    var calls = 0
    try confirm(rejects {
        _ = try store.apply(plan, resolve: resolve) {
            calls += 1
            if calls == 4 { throw ManagerError("Steam started during transaction") }
        }
    }, "interrupted two-file update")
    try confirm(try Data(contentsOf: config) == Data(global.utf8) && Data(contentsOf: local) == Data(localText.utf8), "restore after partial write")
    guard let backup = try store.apply(plan, resolve: resolve, requireClosed: {}) else { throw ManagerError("No backup") }
    try confirm(try Data(contentsOf: backup.appendingPathComponent("config.vdf")) == Data(global.utf8) &&
                Data(contentsOf: backup.appendingPathComponent("localconfig.vdf")) == Data(localText.utf8), "exact backups")
    try confirm(try Data(contentsOf: config) == Data(globalText(fex.id).utf8) && Data(contentsOf: other) == Data("keep".utf8),
                "only this mapping and selected account")
    let changed = try String(contentsOf: local, encoding: .utf8)
    try confirm(changed.contains(#"%command% --title \"two words\" --token private"#) && changed.contains("DXMT_CONFIG='" + dxmt + "'"),
                "quoted arguments preserved")
    try confirm(try store.export(resolve: resolve).0 == cross, "CrossOver export after import")
    let repeatPlan = try store.review(data, resolve: resolve)
    try confirm(try !repeatPlan.changed && store.apply(repeatPlan, resolve: resolve, requireClosed: {}) == nil, "idempotent")
    let back = try store.review(saved.encoded(), resolve: resolve)
    _ = try store.apply(back, resolve: resolve, requireClosed: {})
    try confirm(try String(contentsOf: local, encoding: .utf8) == localText, "CrossOver to Hadron removes wrapper")
    for bad in [
        profile(fex, ["DYLD_INSERT_LIBRARIES": "/tmp/unsafe"]), profile(fex, ["MTL_HUD_ENABLED": "1; echo x"]),
        profile(fex, ["DXMT_CONFIG": dxmt + ";other=bad"]), profile(rosetta, ["CX_X86_EMULATOR": "fex"]),
        profile(protium, ["SMM_HADRON_HUD": "1"]), profile(hadron, ["SMM_HADRON_HUD": "$(echo bad)"]),
        GameProfile(schema: 99, appID: app, toolID: fex.id, settings: [:]),
        GameProfile(schema: 1, appID: "3590560", toolID: fex.id, settings: [:]),
        GameProfile(schema: 1, appID: app, toolID: "smm-proton-cx-fex-preview-27.0.0.00000", settings: [:])
    ] {
        try confirm(rejects { _ = try store.review(bad.encoded(), resolve: resolve) }, "invalid input accepted")
    }
    try confirm(rejects { _ = try store.review(Data(repeating: 32, count: 20_000), resolve: resolve) }, "oversized file")
    try write(localText.replacingOccurrences(of: "SMM_HADRON_HUD=1", with: "env PRIVATE=secret %command%"), local)
    try confirm(rejects { _ = try store.review(data, resolve: resolve) }, "custom wrapper kept")
    try write(localText, local)
    for invalid in [globalText("third-party"), global + global, String(global.dropLast(8))] {
        try write(invalid, config)
        try confirm(rejects { _ = try store.review(data, resolve: resolve) }, "foreign, ambiguous or malformed settings")
    }
    try write(global.replacingOccurrences(of: "\"\(app)\"", with: "\"33\""), config)
    try write(localText.replacingOccurrences(of: "\"2420510\"", with: "\"33\""), local)
    _ = try store.apply(store.review(data, resolve: resolve), resolve: resolve, requireClosed: {})
    try confirm(try store.export(resolve: resolve).0 == cross, "first entry in each file")
    try files.removeItem(at: local)
    try files.createSymbolicLink(at: local, withDestinationURL: other)
    try confirm(rejects { _ = try store.review(data, resolve: resolve) }, "linked account file")
    print("PASS game settings for all engines, private data exclusions, preview, backups, rollback, missing pins and malformed input")
}

import Foundation

/// Share the Steam App ID, registered tool ID and an explicit set of portable controls.
/// Never serialise a VDF record, launch command, path, account number or game data.
struct GameProfile: Codable, Equatable {
    let schema: Int
    let appID: String
    let toolID: String
    let settings: [String: String]

    static func decode(_ bytes: Data, for app: String) throws -> Self {
        guard bytes.count <= 16_384,
              let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(json.keys) == ["schema", "appID", "toolID", "settings"],
              let profile = try? JSONDecoder().decode(Self.self, from: bytes), profile.schema == 1 else {
            throw ManagerError("Choose a Steam Mac Manager game settings file in a supported format.")
        }
        guard profile.appID == app else { throw ManagerError("This file is for a different Steam game. Nothing was changed.") }
        guard SteamChoice.ownsName(profile.toolID), profile.toolID.utf8.count < 64,
              profile.toolID.range(of: #"^[A-Za-z0-9._-]+\z"#, options: .regularExpression) != nil else {
            throw ManagerError("The file does not identify a valid SMM compatibility tool.")
        }
        return profile
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func toolLabel(_ id: String) -> String {
        let families = ["hadron": "Hadron", "bridgeplay": "Bridgeplay WineCX", "protium": "Protium",
                        "cx-fex-preview": "CrossOver FEX Preview", "cx-rosetta-preview": "CrossOver Rosetta Preview",
                        "cx-fex-stable": "CrossOver FEX", "cx-rosetta-stable": "CrossOver Rosetta"]
        for (family, title) in families {
            let prefix = "smm-proton-" + family + "-"
            if id.hasPrefix(prefix) {
                let build = String(id.dropFirst(prefix.count))
                return "SMM " + title + " " + (build == "latest" ? "Latest" : build)
            }
        }
        return id
    }

    func validate(for tool: SteamChoice) throws {
        guard tool.id == toolID, settings.allSatisfy({ ProfileControl.accepts($0.key, $0.value, for: tool.engine) }) else {
            throw ManagerError("The file contains an unsupported setting or value for this tool. Nothing was changed.")
        }
    }
}

enum ProfileControl {
    private static let flags: [String: String] = [
        "MTL_HUD_ENABLED": "Metal HUD", "WINEMSYNC": "MSync",
        "D3DM_ENABLE_METALFX": "D3DMetal DLSS", "DXMT_ENABLE_NVEXT": "DXMT DLSS",
        "DXMT_METALFX_SPATIAL_SWAPCHAIN": "MetalFX upscaling",
        "NOTPROTON_RETINA": "High resolution", "NOTPROTON_RETINA_DPI": "Scale Windows DPI",
        "NOTPROTON_RAW_CONTROLLERS": "Direct controller access", "NOTPROTON_DISABLE_HIDRAW": "Disable hidraw",
        "NOTPROTON_GAME_MODE": "macOS Game Mode", "FEX_X87REDUCEDPRECISION": "Reduced x87 precision",
        "ROSETTA_ADVERTISE_AVX": "Advertise AVX2"
    ]
    private static let managed: [String: (String, Set<String>)] = [
        "SMM_HADRON_HUD": ("Hadron Metal HUD", ["1"]),
        "SMM_HADRON_SCALE": ("Hadron MetalFX", ["off", "1.5", "1.72", "2.0", "3.0"]),
        "SMM_HADRON_VSYNC": ("Hadron VSync", ["on", "off", "game"]),
        "SMM_HADRON_SCROLL": ("Hadron precise scrolling", ["1"]),
        "SMM_BRIDGEPLAY_HUD": ("Bridgeplay Metal HUD", ["1"]),
        "SMM_BRIDGEPLAY_RETINA": ("Bridgeplay Retina", ["1"]),
        "SMM_BRIDGEPLAY_BACKEND": ("Bridgeplay graphics", ["auto", "dxmt", "dxvk"]),
        "SMM_PROTIUM_HUD": ("Protium Metal HUD", ["1"]),
        "SMM_PROTIUM_RETINA": ("Protium Retina", ["auto", "on", "off"]),
        "SMM_PROTIUM_OVERLAY": ("Protium overlay", ["on", "off", "all"]),
        "SMM_PROTIUM_NOFSYNC": ("Protium disable FSync", ["1"]),
        "SMM_PROTIUM_NOCACHE": ("Protium disable FEX disk cache", ["1"]),
        "SMM_PROTIUM_HID": ("Protium native controllers", ["1"]),
        "SMM_PROTIUM_NOSDL": ("Protium disable SDL controllers", ["1"]),
        "SMM_PROTIUM_NOSTATS": ("Protium disable process statistics", ["1"])
    ]

    static func label(_ key: String) -> String? {
        if let value = managed[key] { return value.0 }
        switch key {
        case "CX_GRAPHICS_BACKEND": return "CrossOver graphics"
        case "CX_X86_EMULATOR": return "CPU emulation"
        case "DXMT_CONFIG": return "DXMT scale and frame limit"
        default: return flags[key]
        }
    }

    static func display(_ value: String?) -> String {
        switch value {
        case nil: return "Default"
        case "0": return "Off"
        case "1": return "On"
        default: return (value ?? "").replacingOccurrences(of: "d3d11.metalSpatialUpscaleFactor=", with: "Scale ×")
            .replacingOccurrences(of: "d3d11.preferredMaxFrameRate=", with: "FPS ").replacingOccurrences(of: ";", with: ", ")
        }
    }

    static func accepts(_ key: String, _ value: String, for engine: SteamEngine) -> Bool {
        if !engine.isCrossOver {
            return key.hasPrefix("SMM_" + engine.rawValue.uppercased() + "_") && managed[key]?.1.contains(value) == true
        }
        switch key {
        case "CX_GRAPHICS_BACKEND": return ["auto", "d3dmetal", "dxmt", "dxvk", "wined3d"].contains(value)
        case "CX_X86_EMULATOR": return engine == .fex && ["auto", "fex", "crossarch"].contains(value)
        case "DXMT_CONFIG":
            let parts = value.components(separatedBy: ";")
            var seen = Set<String>()
            for part in parts {
                let pair = part.components(separatedBy: "=")
                guard pair.count == 2, seen.insert(pair[0]).inserted else { return false }
                switch pair[0] {
                case "d3d11.metalSpatialUpscaleFactor": guard ["1.5", "1.72", "2.0", "3.0"].contains(pair[1]) else { return false }
                case "d3d11.preferredMaxFrameRate": guard ["0", "30", "40", "60", "120", "144"].contains(pair[1]) else { return false }
                default: return false
                }
            }
            return true
        default:
            if key == "FEX_X87REDUCEDPRECISION" && engine != .fex { return false }
            if key == "ROSETTA_ADVERTISE_AVX" && engine != .rosetta { return false }
            return flags[key] != nil && (value == "0" || value == "1")
        }
    }
}

/// Parse the two forms written by Steam's panels. Only validated values can
/// become new tokens. Local arguments never go through a shell or into JSON.
struct ProfileLaunch {
    var controls = [String: String]()
    var arguments = ""
    var omitted = false
    private var customWrapper = false

    init(_ options: String) throws {
        let bad = ManagerError("Steam launch options are ambiguous. Review the game’s launch options in Steam first.")
        var tokens = [Range<String.Index>]()
        var i = options.startIndex
        while i < options.endIndex {
            if options[i].isWhitespace { i = options.index(after: i); continue }
            let start = i
            var quote: Character?
            while i < options.endIndex {
                let c = options[i]
                if quote == nil && c.isWhitespace { break }
                i = options.index(after: i)
                if c == "\\", quote != "'" {
                    guard i < options.endIndex else { throw bad }
                    i = options.index(after: i)
                } else if quote == c { quote = nil }
                else if quote == nil && (c == "\"" || c == "'") { quote = c }
            }
            guard quote == nil else { throw bad }
            tokens.append(start..<i)
        }
        let commands = tokens.indices.filter { options[tokens[$0]].lowercased() == "%command%" }
        guard commands.count <= 1, options.lowercased().components(separatedBy: "%command%").count == commands.count + 1 else { throw bad }
        let cmd = commands.first
        var remove = [Range<String.Index>]()
        if let cmd { remove.append(options.startIndex..<tokens[cmd].upperBound) }
        for (index, range) in tokens.enumerated() {
            let word = String(options[range])
            let wrapped = index < (cmd ?? 0)
            if index == cmd || (wrapped && index == 0 && ["/usr/bin/env", "env"].contains(word)) { continue }
            let pair = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(pair[0])
            if pair.count == 2, ProfileControl.label(key) != nil, wrapped || key.hasPrefix("SMM_") {
                var value = String(pair[1])
                if value.count >= 2 && (value.first == "'" || value.first == "\"") && value.first == value.last {
                    value = String(value.dropFirst().dropLast())
                }
                guard controls[key] == nil else { throw bad }
                guard [SteamEngine.fex, .rosetta, .bridgeplay, .hadron, .protium].contains(where: {
                    ProfileControl.accepts(key, value, for: $0)
                }) else { customWrapper = true; omitted = true; continue }
                controls[key] = value
                if !wrapped { remove.append(range) }
            } else {
                omitted = true
                if wrapped { customWrapper = true }
            }
        }
        var rest = options
        for range in remove.reversed() { rest.removeSubrange(range) }
        arguments = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func replacing(with profile: GameProfile, tool: SteamChoice) throws -> String {
        try profile.validate(for: tool)
        guard !customWrapper else {
            throw ManagerError("This game uses a custom command wrapper or unsupported value. SMM kept your launch options. Review them in Steam before importing.")
        }
        let controls = profile.settings.keys.sorted().map { key -> String in
            let value = profile.settings[key]!
            return key + "=" + (value.contains(";") ? "'" + value + "'" : value)
        }
        var parts = controls
        if tool.engine.isCrossOver && !controls.isEmpty { parts.append("%command%") }
        if !arguments.isEmpty { parts.append(arguments) }
        return parts.joined(separator: " ")
    }
}

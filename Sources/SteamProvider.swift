import Darwin
import Foundation

// Install into a copy of the Steam launcher. Swap only after the copy is fully
// signed and verified. The previous launcher is retained independently of SMM.
struct SteamProvider {
    let config: Integration
    var payload: URL { config.resources.appendingPathComponent("steam-provider") }
    private var bundle: URL { config.steamApp }
    private var record: URL { bundle.appendingPathComponent("Contents/Resources/SMM-Integration.json") }
    private var backups: URL { config.support.appendingPathComponent("Steam Mac Manager/Steam Backups") }
    private let library = "Contents/MacOS/notproton.dylib"
    private let profile = "Contents/Resources/SMM-Steam-Profile.json"

    struct Record: Codable {
        let backup: String
        let originalVersion: String
        let libraryHash: String
        let profileHash: String
    }

    private func receipt() throws -> Record? {
        guard let type = try DefaultState.type(record) else { return nil }
        guard type == .typeRegular else { throw ManagerError("The SMM Steam installation record is unreadable.") }
        let value = try JSONDecoder().decode(Record.self, from: Data(contentsOf: record))
        guard UUID(uuidString: value.backup) != nil else { throw ManagerError("The SMM Steam backup reference is invalid.") }
        return value
    }

    // A stock installer can replace the entire bundle, including its SMM receipt.
    // Existing alpha.9 installs have only the backup directory and the opt-in marker.
    private var savedReference: URL { backups.appendingPathComponent("active-backup") }

    private func previousBackup(for current: String) throws -> String? {
        if try DefaultState.type(savedReference) == .typeRegular {
            let id = try String(contentsOf: savedReference, encoding: .utf8)
            guard UUID(uuidString: id) != nil else { throw ManagerError("The saved Steam backup reference is invalid.") }
            return id
        }
        let marker = config.support.appendingPathComponent("Steam Mac Manager/per-game-tools")
        guard (try? String(contentsOf: marker, encoding: .utf8)) == "1\n",
              try DefaultState.type(backups) == .typeDirectory else { return nil }
        let matches = try files.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).filter {
            UUID(uuidString: $0.lastPathComponent) != nil && (try? version($0.appendingPathComponent("Steam.app"))) == current
        }
        return matches.count == 1 ? matches[0].lastPathComponent : nil
    }

    var installed: Bool {
        guard let r = try? receipt(),
              let env = plist(bundle.appendingPathComponent("Contents/Info.plist"))["LSEnvironment"] as? [String: Any] else { return false }
        return env["DYLD_INSERT_LIBRARIES"] as? String == bundle.appendingPathComponent(library).path &&
            env["NOTPROTON_SIG"] as? String == bundle.appendingPathComponent(profile).path &&
            (try? Release.digest(bundle.appendingPathComponent(library))) == r.libraryHash &&
            (try? Release.digest(bundle.appendingPathComponent(profile))) == r.profileHash
    }

    private func version(_ app: URL) throws -> String {
        let info = plist(app.appendingPathComponent("Contents/Info.plist"))
        guard try DefaultState.type(app) == .typeDirectory,
              info["CFBundleIdentifier"] as? String == "com.valvesoftware.steam",
              info["CFBundleExecutable"] as? String == "steam_osx",
              let version = info["CFBundleVersion"] as? String, !version.isEmpty else {
            throw ManagerError("Install Steam from Valve and open it once before setting up Steam compatibility.")
        }
        return version
    }

    private func verify(_ app: URL) throws { try runProcess("/usr/bin/codesign", ["--verify", "--strict", app.path]) }

    private func replace(using copy: URL, prepare: (URL) throws -> Void, requireQuit: () throws -> Void) throws {
        let work = bundle.deletingLastPathComponent().appendingPathComponent(".smm-steam-" + UUID().uuidString)
        do { try files.createDirectory(at: work, withIntermediateDirectories: false) }
        catch { throw ManagerError("Steam Mac Manager needs write access to the folder containing Steam.app. " + error.localizedDescription) }
        defer { try? files.removeItem(at: work) }
        let stage = work.appendingPathComponent(bundle.lastPathComponent)
        try runProcess("/usr/bin/ditto", [copy.path, stage.path])
        try prepare(stage)
        try verify(stage)
        try requireQuit()
        guard renamex_np(stage.path, bundle.path, UInt32(RENAME_SWAP)) == 0 else {
            throw ManagerError("Could not replace the Steam launcher. Check App Management permission for Steam Mac Manager and retry.")
        }
        let register = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        try? runProcess(register, ["-f", bundle.path])
    }

    func install(requireQuit: () throws -> Void) throws {
        try requireQuit()
        let current = try version(bundle)
        let owned = installed
        let lib = payload.appendingPathComponent("notproton.dylib"), sig = payload.appendingPathComponent("profile.json")
        guard let uuid = buildID(lib), try DefaultState.type(sig) == .typeRegular else {
            throw ManagerError("The bundled SMM Steam provider is incomplete. Reinstall Steam Mac Manager.")
        }
        if owned, buildID(bundle.appendingPathComponent(library)) == uuid,
           try Release.digest(sig) == Release.digest(bundle.appendingPathComponent(profile)) { return }
        let previous = try receipt()
        let host = config.host
        let replacedByKnownTool = host == .notProton || host == .hadron
        guard owned || replacedByKnownTool || (previous == nil && host == .absent) else {
            throw ManagerError("The Steam launcher has an unrecognized or changed integration. Restore it with its installer before setting up SMM.")
        }
        try verify(bundle)
        let id: String
        if let saved = try previous?.backup ?? (replacedByKnownTool ? previousBackup(for: current) : nil) {
            guard previous == nil || previous?.originalVersion == current else { throw ManagerError("Steam’s launcher version changed. Restore Steam’s current launcher before installing this update.") }
            let old = backups.appendingPathComponent(saved + "/Steam.app")
            guard try version(old) == current else { throw ManagerError("The saved Steam launcher version differs. Its backup was kept.") }
            try verify(old)
            id = saved
        } else {
            id = UUID().uuidString
            let dir = backups.appendingPathComponent(id)
            try files.createDirectory(at: dir, withIntermediateDirectories: true)
            let old = dir.appendingPathComponent("Steam.app")
            try runProcess("/usr/bin/ditto", [bundle.path, old.path])
            try verify(old)
        }
        try replace(using: bundle, prepare: { stage in
            let target = stage.appendingPathComponent(library), db = stage.appendingPathComponent(profile)
            for path in [target, db] {
                if try DefaultState.type(path) != nil { try files.removeItem(at: path) }
            }
            try files.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: lib, to: target)
            try files.copyItem(at: sig, to: db)
            try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", target.path])
            let infoFile = stage.appendingPathComponent("Contents/Info.plist")
            var info = plist(infoFile), env = info["LSEnvironment"] as? [String: Any] ?? [:]
            env["DYLD_INSERT_LIBRARIES"] = bundle.appendingPathComponent(library).path
            env["NOTPROTON_SIG"] = bundle.appendingPathComponent(profile).path
            info["LSEnvironment"] = env
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoFile, options: .atomic)
            let r = try Record(backup: id, originalVersion: current, libraryHash: Release.digest(target), profileHash: Release.digest(db))
            try JSONEncoder().encode(r).write(to: stage.appendingPathComponent("Contents/Resources/SMM-Integration.json"), options: .atomic)
            try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", stage.appendingPathComponent("Contents/MacOS/steam_osx").path])
            try runProcess("/usr/bin/codesign", ["--force", "--sign", "-", stage.path])
        }, requireQuit: requireQuit)
        try Data(id.utf8).write(to: savedReference, options: .atomic)
    }

    func restore(requireQuit: () throws -> Void) throws {
        try requireQuit()
        guard installed, let previous = try receipt(), try version(bundle) == previous.originalVersion else {
            throw ManagerError("The installed Steam launcher has changed. Its previous copy is in Steam Mac Manager/Steam Backups.")
        }
        let old = backups.appendingPathComponent(previous.backup + "/Steam.app")
        guard try version(old) == previous.originalVersion else { throw ManagerError("The saved Steam launcher version differs.") }
        try verify(old)
        try replace(using: old, prepare: { _ in }, requireQuit: requireQuit)
        if try DefaultState.type(savedReference) == .typeRegular { try files.removeItem(at: savedReference) }
    }
}

import Darwin
import Foundation

enum StorageCategory: String, CaseIterable, Identifiable {
    case downloads = "Cached downloads", runtimes = "Runtime versions", archives = "Archived prefixes"
    case games = "Game prefixes and saves", shared = "Shared CrossOver data", support = "SMM support files"
    var id: String { rawValue }
}

struct StorageIdentity: Equatable {
    let device: Int32
    let inode: UInt64
    let mode: UInt16
    let size: Int64
    let modified: Int64
    static func read(_ url: URL) throws -> Self {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw ManagerError("Could not inspect " + url.path + ". Refresh storage and try again.") }
        return Self(device: info.st_dev, inode: info.st_ino, mode: info.st_mode,
                    size: info.st_size, modified: Int64(info.st_mtimespec.tv_sec))
    }
    var isDirectory: Bool { mode & S_IFMT == S_IFDIR }
    var isRegular: Bool { mode & S_IFMT == S_IFREG }
    var isLink: Bool { mode & S_IFMT == S_IFLNK }
}

struct StorageItem: Identifiable {
    let url: URL
    let anchor: URL
    let category: StorageCategory
    let title: String
    let detail: String
    var protection: String?
    var engine: SteamEngine? = nil
    var pin: String? = nil
    var archive: GamePrefix? = nil
    var excluded = Set<String>()
    var bytes: Int64 = 0
    var measurementIssue: String? = nil
    var identity: StorageIdentity?
    var id: String { category.rawValue + ":" + url.path }
    var canTrash: Bool { protection == nil && measurementIssue == nil && identity != nil }
    var reason: String? { protection ?? measurementIssue }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + (measurementIssue == nil ? "" : " measured") }
}

struct StorageSnapshot {
    var items = [StorageItem]()
    var notices = [String]()
    var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var removable: Int64 { items.filter(\.canTrash).reduce(0) { $0 + $1.bytes } }
}

struct StorageCatalog {
    let config: Integration
    init(config: Integration) {
        self.config = Integration(support: config.support.resolvingSymlinksInPath().standardizedFileURL,
                                  resources: config.resources, steamApp: config.steamApp,
                                  notProtonApp: config.notProtonApp, hadronApp: config.hadronApp)
    }
    private var support: URL { config.support.resolvingSymlinksInPath().standardizedFileURL }
    private var owned: URL { support.appendingPathComponent("Steam Mac Manager") }

    // Follow no descendant links, including Wine's drive links and replaced parents.
    static func requireContained(_ url: URL, in anchor: URL) throws {
        let base = anchor.standardizedFileURL, target = url.standardizedFileURL
        guard target.path == base.path || target.path.hasPrefix(base.path + "/"),
              try StorageIdentity.read(base).isDirectory else { throw ManagerError("This storage location moved or points elsewhere.") }
        var current = base
        for part in target.path.dropFirst(base.path.count).split(separator: "/") {
            current.appendPathComponent(String(part))
            guard try !StorageIdentity.read(current).isLink else { throw ManagerError("This path contains a symbolic link. Its target was kept.") }
        }
    }

    static func measure(_ item: inout StorageItem) {
        item.bytes = 0; item.measurementIssue = nil; item.identity = nil
        do {
            try requireContained(item.url, in: item.anchor)
            let root = try StorageIdentity.read(item.url)
            item.identity = root
            var pending = [item.url], seen = Set<String>(), count = 0
            while let url = pending.popLast() {
                if item.excluded.contains(url.standardizedFileURL.path) { continue }
                count += 1
                guard count <= 2_000_000 else { throw ManagerError("This folder is too large to finish scanning. Use Reveal to inspect it.") }
                let info = try StorageIdentity.read(url)
                if info.isLink { continue }
                guard info.device == root.device else { throw ManagerError("A mounted volume was skipped inside this folder.") }
                guard seen.insert("\(info.device):\(info.inode)").inserted else { continue }
                if info.isRegular { item.bytes += max(0, info.size) }
                else if info.isDirectory {
                    try requireContained(url, in: item.anchor)
                    pending += try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                }
            }
        } catch { item.measurementIssue = error.localizedDescription }
    }

    private func toolSelections() throws -> Set<String> {
        let steam = support.appendingPathComponent("Steam")
        let main = steam.appendingPathComponent("config/config.vdf")
        try Self.requireContained(main, in: steam)
        var paths = [main], result = Set<String>()
        let users = steam.appendingPathComponent("userdata")
        if try DefaultState.type(users) != nil {
            try Self.requireContained(users, in: steam)
            for account in try files.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) where account.lastPathComponent.allSatisfy(\.isNumber) {
                let local = account.appendingPathComponent("config/localconfig.vdf")
                if try DefaultState.type(local) != nil { paths.append(local) }
            }
        }
        for path in paths {
            try Self.requireContained(path, in: steam)
            let info = try StorageIdentity.read(path)
            guard info.isRegular, info.size <= 16 * 1024 * 1024 else { throw ManagerError("Steam's compatibility selections could not be checked.") }
            result.formUnion(try SteamMigration.mappedTools(Data(contentsOf: path)))
        }
        return result
    }

    func inventory(measure: Bool = true) -> StorageSnapshot {
        var result = StorageSnapshot(), covered = Set<String>()
        func add(_ url: URL, anchor: URL, category: StorageCategory, title: String, detail: String = "", protection: String? = nil,
                 engine: SteamEngine? = nil, pin: String? = nil, archive: GamePrefix? = nil, excluded: Set<String> = []) {
            do { guard try DefaultState.type(url) != nil else { return } }
            catch { result.notices.append("Could not inspect " + url.path); return }
            var item = StorageItem(url: url.standardizedFileURL, anchor: anchor.standardizedFileURL, category: category, title: title, detail: detail,
                                   protection: protection, engine: engine, pin: pin, archive: archive, excluded: excluded)
            if measure { Self.measure(&item) }
            else { item.identity = try? StorageIdentity.read(url) }
            result.items.append(item)
            covered.insert(url.standardizedFileURL.path)
        }
        func children(_ root: URL, anchor: URL) -> [URL] {
            do {
                guard try DefaultState.type(root) != nil else { return [] }
                try Self.requireContained(root, in: anchor)
                return try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            } catch { result.notices.append(error.localizedDescription); return [] }
        }
        var selected = Set<String>(), selectionsProblem: String?
        do { selected = try toolSelections() }
        catch { selectionsProblem = "Steam selections could not be checked. Runtime removal is unavailable." }
        func protection(_ choice: SteamChoice, latest: Bool) -> String? {
            if let selectionsProblem { return selectionsProblem }
            if selected.contains(choice.id) { return "Selected by a game or Steam's default. Change its compatibility choice first." }
            if latest { return "Kept for this tool's Latest choice." }
            return nil
        }

        let downloads = owned.appendingPathComponent("Downloads")
        for engine in Engine.allCases {
            let folder = downloads.appendingPathComponent(engine.rawValue)
            for version in children(folder, anchor: support) where version.lastPathComponent.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil {
                for file in children(version, anchor: support) {
                    let name = file.lastPathComponent
                    let known = name == engine.package(version: version.lastPathComponent) || (engine == .bridgeplay && name == "Bridgeplay.zip")
                    guard known, (try? StorageIdentity.read(file).isRegular) == true else { continue }
                    add(file, anchor: support, category: .downloads, title: engine.rawValue + " " + version.lastPathComponent,
                        detail: "Downloaded installer · Can be downloaded again")
                }
            }
        }
        let hadron = HadronVersions(config: config)
        let hadronBuilds = (try? hadron.staged()) ?? []
        let oldSelection = try? hadron.selection()
        for build in hadronBuilds {
            let choice = SteamChoice(engine: .hadron, preview: false, pin: build.id, title: "", panelBuild: nil)
            var reason = protection(choice, latest: build.id == hadronBuilds.first?.id)
            if build.id == oldSelection?.current || build.id == oldSelection?.previous { reason = "Kept for the current runtime selection or rollback." }
            if oldSelection == nil { reason = "The Hadron runtime selection could not be checked." }
            add(hadron.builds.appendingPathComponent(build.id), anchor: support, category: .runtimes, title: "Hadron " + build.label,
                protection: reason, engine: .hadron, pin: build.id)
        }
        let protium = ProtiumVersions(support: support)
        let versions = children(protium.builds, anchor: support).compactMap { dir -> String? in
            let version = dir.lastPathComponent, receipt = dir.appendingPathComponent("receipt.json")
            guard ProtiumVersions.valid(version), (try? Self.requireContained(receipt, in: support)) != nil,
                  (try? StorageIdentity.read(receipt).isRegular) == true,
                  let data = try? Data(contentsOf: receipt), let record = try? JSONDecoder().decode(ProtiumVersions.Receipt.self, from: data),
                  record.version == version, Set(record.clientDigests.keys) == Set(ProtiumVersions.clientFiles),
                  ([record.imageDigest, record.sealDigest] + Array(record.clientDigests.values)).allSatisfy({
                      $0.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil
                  }) else { return nil }
            return version
        }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let latestRunnableProtium = protium.staged().first
        for version in versions {
            let choice = SteamChoice(engine: .protium, preview: false, pin: version, title: "", panelBuild: nil)
            add(protium.builds.appendingPathComponent(version), anchor: support, category: .runtimes, title: "Protium " + version,
                protection: protection(choice, latest: version == versions.first || version == latestRunnableProtium), engine: .protium, pin: version)
        }
        let bridgeplay = BridgeplayBuild.store(in: support), latestBridgeplay = BridgeplayBuild.staged(in: support).first
        for build in BridgeplayBuild.allCases {
            for archived in [false, true] {
                let folder = build.folder(in: bridgeplay, archived: archived)
                guard build.ready(in: folder) else { continue }
                let choice = SteamChoice(engine: .bridgeplay, preview: false, pin: build.rawValue, title: "", panelBuild: nil)
                add(folder, anchor: support, category: .runtimes, title: "Bridgeplay WineCX " + build.rawValue,
                    detail: archived ? "Disabled runtime" : "Enabled runtime",
                    protection: protection(choice, latest: !archived && build == latestBridgeplay), engine: .bridgeplay, pin: build.rawValue)
            }
        }

        var seenLibraries = Set<String>()
        for original in GamePrefix.libraries(in: support.appendingPathComponent("Steam")) {
            let library = original.resolvingSymlinksInPath().standardizedFileURL
            guard seenLibraries.insert(library.path).inserted else { continue }
            guard (try? DefaultState.type(library)) == .typeDirectory else { result.notices.append("Steam library is unavailable: " + original.path); continue }
            let data = library.appendingPathComponent("steamapps/compatdata")
            guard (try? DefaultState.type(data)) != nil else { continue }
            guard (try? Self.requireContained(data, in: library)) != nil else { result.notices.append("Skipped a Steam data path that points elsewhere: " + data.path); continue }
            let prefixes = GamePrefix.list(in: library)
            let gameIDs = Set(prefixes.map(\.appID)).union(children(data, anchor: library).map(\.lastPathComponent).filter { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } })
            for id in gameIDs.sorted() {
                let root = data.appendingPathComponent(id)
                let title = SteamManifest.name(appID: id, library: library) ?? "App " + id
                let detail = "App " + id + " · " + library.path
                var excluded = Set<String>()
                for family in SaveFamily.allCases {
                    let folder = family == .crossover ? family.prefix(root) : family.prefix(root).deletingLastPathComponent()
                    if (try? DefaultState.type(folder)) != nil {
                        add(folder, anchor: library, category: .games, title: title + " · " + family.title, detail: detail, protection: "Active prefix. Use Archive & Start Fresh in Prefixes first.")
                        excluded.insert(folder.standardizedFileURL.path)
                    }
                }
                for prefix in prefixes where prefix.appID == id && prefix.archivePhase != nil {
                    add(prefix.url, anchor: library, category: .archives, title: title + " · " + prefix.label, detail: detail,
                        protection: prefix.archivePhase == .archived ? nil : "Recovery is unfinished. Complete it in Prefixes first.", archive: prefix)
                    excluded.insert(prefix.url.standardizedFileURL.path)
                }
                add(root, anchor: library, category: .games, title: title + " · Shared saves and game state", detail: detail,
                    protection: "Shared checkpoints, save history and game state are kept.", excluded: excluded)
            }
            let templates = data.appendingPathComponent("notproton-template")
            add(templates, anchor: library, category: .shared, title: "CrossOver prefix templates", detail: library.path, protection: "Shared with NotProton. SMM keeps these files.")
            let archives = data.appendingPathComponent("smm-default-archives")
            let knownArchives = Set(covered.filter { $0.hasPrefix(archives.path + "/") })
            add(archives, anchor: library, category: .support, title: "CrossOver archive recovery records", detail: library.path,
                protection: "Unrecognised or unfinished recovery files are kept.", excluded: knownArchives)
        }
        let notproton = support.appendingPathComponent("notproton")
        add(notproton, anchor: support, category: .shared, title: "CrossOver via NotProton", detail: "Shared runners and support files", protection: "Shared with NotProton. SMM keeps these files.")
        let managed = Set(covered.filter { $0.hasPrefix(owned.path + "/") })
        add(owned, anchor: support, category: .support, title: "SMM integration, components and recovery files", protection: "Required support files and recovery copies are kept.", excluded: managed)
        result.items.sort { $0.category.rawValue == $1.category.rawValue ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.category.rawValue < $1.category.rawValue }
        result.notices = Array(Set(result.notices)).sorted()
        return result
    }

    // Re-discover ownership and Steam selections at the moment of removal. No saved path is trusted alone.
    func moveToTrash(_ item: StorageItem, requireSteamQuit: () throws -> Void, trash: (URL) throws -> Void) throws {
        try requireSteamQuit()
        try Self.requireContained(owned, in: support)
        try config.locked {
            let cleanup = try DefaultState.lock(owned.appendingPathComponent("storage-cleanup.lock"), owner: "Storage cleanup")
            defer { close(cleanup) }
            guard let fresh = inventory(measure: false).items.first(where: { $0.id == item.id }), fresh.protection == nil,
                  item.canTrash, let previous = item.identity, let current = fresh.identity,
                  previous.device == current.device, previous.inode == current.inode, previous.mode == current.mode,
                  current.isDirectory || (current.isRegular && previous.size == current.size && previous.modified == current.modified) else {
                throw ManagerError("This item changed or is now protected. Refresh storage before trying again.")
            }
            try Self.requireContained(fresh.url, in: fresh.anchor)
            var locks = [Int32]()
            defer { for fd in locks { close(fd) } }
            func perform() throws {
                try requireSteamQuit()
                try Self.requireContained(fresh.url, in: fresh.anchor)
                let last = try StorageIdentity.read(fresh.url)
                guard last.device == current.device, last.inode == current.inode, last.mode == current.mode else { throw ManagerError("The selected item moved. Refresh storage first.") }
                try trash(fresh.url)
            }
            if let prefix = fresh.archive {
                if prefix.family == .crossover {
                    guard try prefix.state.archive(at: prefix.url).phase == .archived else { throw ManagerError("Finish archive recovery before cleaning this copy.") }
                }
                let pfx = prefix.url.appendingPathComponent("pfx")
                if try DefaultState.type(pfx) != nil { try DefaultState.requireIdleWine(pfx) }
                let sharing = LocalGameSaves(game: prefix.state, support: support)
                try sharing.locked { try perform() }
            } else if fresh.engine == .hadron {
                try HadronVersions(config: config).withIdleRuntime { try perform() }
            } else if fresh.engine == .bridgeplay {
                let store = BridgeplayBuild.store(in: support)
                locks.append(try DefaultState.lock(store.appendingPathComponent("stage.lock"), owner: "Bridgeplay staging"))
                let use = fresh.url.appendingPathComponent("use.lock")
                guard try DefaultState.type(use) == .typeRegular else { throw ManagerError("The WineCX use lock is missing. Keep this runtime in place.") }
                locks.append(try DefaultState.lock(use, owner: "Bridgeplay"))
                try perform()
            } else if fresh.engine == .protium {
                for library in GamePrefix.libraries(in: support.appendingPathComponent("Steam")) {
                    for prefix in GamePrefix.list(in: library) where prefix.family == .protium && prefix.archivePhase == nil {
                        try Self.requireContained(prefix.url, in: library.resolvingSymlinksInPath())
                        locks.append(try ProtiumVersions.lockPrefix(prefix.url.deletingLastPathComponent()))
                        try DefaultState.requireIdleWine(prefix.url)
                    }
                }
                try perform()
            } else {
                // Disk-image mounts and a second downloader can retain the installer after Steam quits.
                let probe = Process(), pipe = Pipe()
                probe.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
                probe.arguments = ["-t", fresh.url.path]
                probe.standardOutput = pipe; probe.standardError = FileHandle.nullDevice
                try probe.run()
                let users = pipe.fileHandleForReading.readDataToEndOfFile()
                probe.waitUntilExit()
                guard probe.terminationReason == .exit, probe.terminationStatus == 1, users.isEmpty else {
                    throw ManagerError("This download may still be open or mounted. Close other installers and eject its disk image in Finder, then try again.")
                }
                try perform()
            }
        }
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

func appURL(_ name: String) -> URL {
    let local = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(name).app")
    let system = URL(fileURLWithPath: "/Applications/\(name).app")
    return files.fileExists(atPath: system.path) || !files.fileExists(atPath: local.path) ? system : local
}

func installedVersion(_ engine: Engine) -> String? {
    plist(appURL(engine.rawValue).appendingPathComponent("Contents/Info.plist"))["CFBundleShortVersionString"] as? String
}

private func requireSteamClosed() throws {
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam").isEmpty {
        throw ManagerError("Quit Steam with ⌘Q, then try again.")
    }
}

@MainActor
final class Manager: ObservableObject {
    @Published var automaticSaves = true
    @Published var saveToolsNeedSync = false
    @Published var choicesEnabled = false
    @Published var host = SteamHost.absent
    @Published var checkingReleases = false
    @Published var busy: String?
    @Published var message: String?
    @Published var releases: [Engine: Release] = [:]
    @Published var catalogErrors: [Engine: String] = [:]
    @Published var prefixes: [GamePrefix] = []
    @Published var prefixGames: [PrefixGame] = []
    @Published var health = SteamHealth.checking
    @Published var diagnosticReport: DiagnosticReport?
    @Published var storage: StorageSnapshot?
    @Published var measuringStorage = false
    private var storageGeneration = 0
    private var healthGeneration = 0
    var activityDidFinish: (() -> Void)?
    @Published var protiumReleases = [Release]()
    @Published var protiumBuilds = [String]()
    @Published var hadronReleases: [Release] = []
    @Published var hadronBuilds: [HadronBuild] = []
    @Published var bridgeplayBuilds = [BridgeplayBuild]()
    @Published var archivedBridgeplayBuilds = [BridgeplayBuild]()
    @Published var crossOverChoices = [String]()
    @Published var crossOverError: String?
    @Published var selectedComponents: NotProtonComponents?
    @Published var hasImportedCrossOver = false
    @Published var componentNote = UserDefaults.standard.string(forKey: "NotProton component update") {
        didSet { UserDefaults.standard.set(componentNote, forKey: "NotProton component update") }
    }
    @Published var hadronStateError: String?

    let support = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    var integration: Integration {
        Integration(support: support, resources: Bundle.main.resourceURL!.appendingPathComponent("adapter"),
                    steamApp: appURL("Steam"), notProtonApp: appURL("NotProton"), hadronApp: appURL("Hadron"))
    }
    var packages: URL { support.appendingPathComponent("Steam Mac Manager/Downloads") }

    var steamChoices: SteamChoiceRegistration {
        SteamChoiceRegistration(config: integration, binary: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FEXRunner"))
    }

    func syncSteamChoices(remove: Bool = false, setup: Bool = false) {
        let registration = steamChoices
        let restoringLauncher = host == .manager
        activity(remove ? "Removing per-game Steam tools…" : "Syncing per-game Steam tools…") {
            let count = try await Task.detached { try registration.sync(remove: remove, installProvider: setup, requireSteamQuit: requireSteamClosed) }.value
            if remove { return restoringLauncher ? "Your previous Steam setup has been restored." : "Removed the remaining SMM registrations and restored any saved stock tool declarations." }
            return "Synced \(count) compatibility choices. Open Steam and choose one under the game’s Properties → Compatibility."
        }
    }

    func refresh() {
        let config = integration
        automaticSaves = LocalGameSaves.automatic(in: support)
        choicesEnabled = steamChoices.enabled
        host = config.host
        saveToolsNeedSync = choicesEnabled && host == .manager && !files.fileExists(atPath: SaveLocations.registrationMarker(support).path)
        let versions = HadronVersions(config: config)
        do {
            hadronBuilds = try versions.staged()
            hadronStateError = nil
        } catch {
            hadronBuilds = []
            hadronStateError = error.localizedDescription
        }
        do {
            crossOverChoices = SteamChoice.crossOver(try CrossOverRelease.available(in: support)).filter { $0.pin != nil }.map(\.title)
            crossOverError = nil
        } catch { crossOverChoices = []; crossOverError = error.localizedDescription }
        protiumBuilds = ProtiumVersions(support: support).staged()
        bridgeplayBuilds = BridgeplayBuild.staged(in: support)
        archivedBridgeplayBuilds = BridgeplayBuild.allCases.filter { $0.ready(in: $0.folder(in: BridgeplayBuild.store(in: support), archived: true)) }
        selectedComponents = NotProtonComponents.selected(in: support)
        let receipts = support.appendingPathComponent("Steam Mac Manager/CrossOver Imports/Builds")
        hasImportedCrossOver = (try? files.contentsOfDirectory(atPath: receipts.path).contains { $0.hasSuffix(".tsv") }) == true
        prefixes = GamePrefix.libraries(in: support.appendingPathComponent("Steam")).flatMap { GamePrefix.list(in: $0) }
        prefixGames = PrefixGame.group(prefixes)
        if busy == nil {
            healthGeneration += 1
            let generation = healthGeneration, binary = steamChoices.binary
            Task {
                let result = await Task.detached { SteamHealth.inspect(config, binary: binary) }.value
                if generation == healthGeneration, busy == nil { health = result }
            }
        }
    }

    func activity(_ label: String, operation: @escaping () async throws -> String?) {
        guard busy == nil else { return }
        storageGeneration += 1
        storage = nil
        busy = label
        Task {
            do { message = try await operation() }
            catch { message = error.localizedDescription }
            busy = nil
            refresh()
            activityDidFinish?()
        }
    }

    func scanStorage() {
        guard busy == nil, !measuringStorage else { return }
        let catalog = StorageCatalog(config: integration)
        storageGeneration += 1
        let generation = storageGeneration
        measuringStorage = true
        Task {
            let result = await Task.detached { catalog.inventory() }.value
            if generation == storageGeneration, busy == nil { storage = result }
            measuringStorage = false
        }
    }

    func trashStorage(_ item: StorageItem) {
        let catalog = StorageCatalog(config: integration), registration = steamChoices
        activity("Moving " + item.title + " to Trash…") {
            let note = try await Task.detached { () throws -> String in
                func requireIdle() throws {
                    try requireSteamClosed()
                    if let identifier = Bundle.main.bundleIdentifier,
                       NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
                        throw ManagerError("Close other copies of Steam Mac Manager before cleaning storage.")
                    }
                }
                try catalog.moveToTrash(item, requireSteamQuit: requireIdle) {
                    try files.trashItem(at: $0, resultingItemURL: nil)
                }
                let result = "Moved " + item.title + " to Trash. Finder can restore it until you empty the Trash."
                if item.engine != nil, registration.enabled, registration.config.host == .manager {
                    do {
                        _ = try registration.sync(installProvider: true, requireSteamQuit: requireIdle)
                        return result + " Steam compatibility choices have been refreshed."
                    } catch {
                        return result + " Quit Steam and choose Status → Sync Steam Compatibility Tools. " + error.localizedDescription
                    }
                }
                return result
            }.value
            self.storage = await Task.detached { catalog.inventory() }.value
            return note
        }
    }

    func checkReleases() {
        guard !checkingReleases else { return }
        checkingReleases = true
        Task {
            defer { self.checkingReleases = false }
            await withTaskGroup(of: (Engine, Release?, String?).self) { group in
                for engine in Engine.allCases {
                    group.addTask {
                        do {
                            let release = try await Release.latest(engine)
                            if engine != .notProton { _ = try release.package(for: engine) }
                            return (engine, release, nil)
                        } catch { return (engine, nil, error.localizedDescription) }
                    }
                }
                for await (engine, release, failure) in group {
                    self.releases[engine] = release
                    self.catalogErrors[engine] = failure
                }
            }
            do { self.hadronReleases = try await Release.stageableReleases(.hadron) }
            catch {
                if self.hadronReleases.isEmpty, let current = self.releases[.hadron] { self.hadronReleases = [current] }
                self.catalogErrors[.hadron] = error.localizedDescription
            }
            do { self.protiumReleases = try await Release.stageableReleases(.protium) }
            catch {
                if self.protiumReleases.isEmpty, let current = self.releases[.protium] { self.protiumReleases = [current] }
                self.catalogErrors[.protium] = error.localizedDescription
            }
        }
    }

    func updateAvailable(_ engine: Engine) -> Bool {
        if engine == .notProton {
            guard #available(macOS 15, *), selectedComponents != nil || hasImportedCrossOver else { return false }
            guard let active = selectedComponents else { return true }
            if active.version.compare(NotProtonComponents.baseline.version, options: .numeric) == .orderedAscending { return true }
            return releases[engine]?.version.compare(active.version, options: .numeric) == .orderedDescending
        }
        let selected = engine == .hadron ? hadronBuilds.first?.version : (engine == .protium ? protiumBuilds.first : nil)
        guard let latest = releases[engine], let current = selected ?? installedVersion(engine) else { return false }
        return latest.version.compare(current, options: .numeric) == .orderedDescending
    }

    private var componentHelper: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CrossOverImporter").path }

    private func prepareComponents() async throws -> String {
        guard #available(macOS 15, *) else { throw ManagerError("CrossOver components require macOS 15 or later.") }
        let base = support, root = packages, local = appURL("NotProton"), helper = componentHelper, known = releases[.notProton]
        let check = try await Task.detached {
            try await NotProtonUpdates.prepare(in: base, downloads: root, local: local, helper: helper, lastSeen: known)
        }.value
        if let latest = check.latest { releases[.notProton] = latest }
        catalogErrors[.notProton] = check.lookupError
        let prepared = check.selection
        componentNote = prepared.note
        selectedComponents = prepared.release
        return "Verified NotProton components \(prepared.release.version) are ready for CrossOver." +
            (prepared.note.map { "\n" + $0 } ?? "")
    }

    func prepareCrossOverComponents() {
        activity("Checking and preparing NotProton components…") { try await self.prepareComponents() }
    }

    func download(_ engines: [Engine], upstreamApp: Bool = false) {
        let selected = engines.compactMap { e in releases[e].map { (e, $0) } }
        let root = packages, versions = HadronVersions(config: integration), choices = steamChoices
        activity("Downloading and verifying packages…") {
            var completed = [URL](), failures = [String]()
            var notices = [String]()
            for (engine, release) in selected {
                do {
                    if engine == .notProton && !upstreamApp {
                        notices.append(try await self.prepareComponents())
                        continue
                    }
                    if engine == .protium {
                        notices.append(try await self.prepareProtium(release))
                        continue
                    }
                    let package = try await release.download(engine, into: root)
                    if engine == .hadron {
                        let build = try await Task.detached { try versions.stageImage(package, release: release, repairWhenIdle: requireSteamClosed) }.value
                        try await Task.detached { try choices.afterHadronStage() }.value
                        notices.append(choices.enabled ? "Staged Hadron \(build.label). Open the game’s Compatibility dropdown after restarting Steam." : "Staged Hadron \(build.label).")
                    } else { completed.append(package) }
                } catch { failures.append("\(engine.rawValue) — \(error.localizedDescription)") }
            }
            if !completed.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(completed) }
            return (notices + failures).isEmpty ? nil : (notices + failures).joined(separator: "\n")
        }
    }

    func importCrossOver(chooseApp: Bool) {
        guard #available(macOS 15, *) else { message = "CrossOver import requires macOS 15 or later."; return }
        do { try requireSteamClosed() } catch { message = error.localizedDescription; return }
        var application: URL?
        if chooseApp {
            let panel = NSOpenPanel()
            panel.title = "Choose an activated CrossOver or CrossOver Preview app"
            panel.prompt = "Import"
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            application = url
        }
        let helper = componentHelper, chosen = application, registration = steamChoices
        activity("Verifying CrossOver and preparing its Steam choices…") {
            try await Task.detached { try runProcess(helper, chosen.map { ["check-app", $0.path] } ?? ["check-existing"]) }.value
            _ = try await self.prepareComponents()
            try await Task.detached {
                try requireSteamClosed()
                try runProcess(helper, chosen.map { ["import", $0.path] } ?? ["adopt"])
            }.value
            do {
                let synced = try await Task.detached { try registration.afterCrossOverImport(requireSteamQuit: requireSteamClosed) }.value
                return synced ? "CrossOver is ready. Reopen Steam to select its compatibility tools." :
                    "CrossOver is ready. Choose Status → Set Up Steam to publish your SMM compatibility tools."
            } catch {
                return "CrossOver was imported. Quit Steam and sync in Status to publish its choices. " + error.localizedDescription
            }
        }
    }

    func changeBridgeplay(_ build: BridgeplayBuild, disable: Bool = false) {
        guard #available(macOS 26, *) else { message = "Bridgeplay WineCX requires macOS 26 or later and Rosetta 2."; return }
        do { try requireSteamClosed() } catch { message = error.localizedDescription; return }
        let root = BridgeplayBuild.store(in: support), downloads = packages, registration = steamChoices
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BridgeplaySetup").path
        let cached = archivedBridgeplayBuilds.contains(build)
        activity(disable ? "Disabling WineCX " + build.rawValue + "…" : "Preparing Bridgeplay WineCX " + build.rawValue + "…") {
            try await Task.detached {
                let command: [String]
                if disable { command = ["disable", root.path, build.rawValue] }
                else if cached { command = ["enable", root.path, build.rawValue] }
                else if build.ready(in: build.folder(in: root)) { command = ["verify", root.path, build.rawValue] }
                else {
                    let archive = try await Release.bridgeplayRuntime.download(.bridgeplay, into: downloads, bridgeplayZIP: true)
                    command = ["stage", root.path, build.rawValue, archive.path]
                }
                try requireSteamClosed()
                try runProcess(helper, command)
            }.value
            let result = disable ? "WineCX " + build.rawValue + " is disabled. Its engine is available offline and its game prefixes were kept." :
                "Bridgeplay WineCX " + build.rawValue + " is ready."
            guard registration.enabled, registration.config.host == .manager else {
                return result + (disable ? "" : " Choose Status → Set Up Steam, then open the game’s Compatibility page.")
            }
            do {
                _ = try await Task.detached { try registration.sync(installProvider: true, requireSteamQuit: requireSteamClosed) }.value
                return result + " Reopen Steam to see the updated choices."
            } catch { return result + " Quit Steam and choose Status → Sync Steam Compatibility Tools. " + error.localizedDescription }
        }
    }

    private func prepareProtium(_ release: Release) async throws -> String {
        guard #available(macOS 27, *) else { throw ManagerError("Protium requires macOS 27 or later.") }
        let versions = ProtiumVersions(support: support), choices = steamChoices
        let image = try await release.download(.protium, into: packages)
        try await Task.detached { try versions.stage(image, release: release) }.value
        if choices.enabled {
            do { _ = try await Task.detached { try choices.sync(installProvider: true, requireSteamQuit: requireSteamClosed) }.value }
            catch { return "Protium " + release.version + " is staged. Quit Steam and choose Sync Steam Compatibility Tools in Status. " + error.localizedDescription }
            return "Protium " + release.version + " is ready in Steam."
        }
        return "Protium " + release.version + " is staged. Choose Set Up Steam in Status."
    }

    func stageProtium(_ release: Release) {
        activity("Preparing Protium " + release.version + " and its Steam client files…") { try await self.prepareProtium(release) }
    }

    func stageHadron(_ release: Release) {
        let versions = HadronVersions(config: integration), root = packages, choices = steamChoices
        activity("Staging Hadron \(release.version)…") {
            let image = try await release.download(.hadron, into: root)
            let build = try await Task.detached { try versions.stageImage(image, release: release, repairWhenIdle: requireSteamClosed) }.value
            do { try await Task.detached { try choices.afterHadronStage() }.value }
            catch { return "Hadron \(build.label) is staged. Sync Steam Compatibility Tools to publish its entry. " + error.localizedDescription }
            return choices.enabled ? "Staged Hadron \(build.label). Restart Steam to see its pinned choice." : "Staged Hadron \(build.label). Choose Set Up Steam on Status to select it per game."
        }
    }

    func requireSteamQuit() throws { try requireSteamClosed() }

    func changeManagedPrefix(_ prefix: GamePrefix) {
        let tool = prefix.family.title
        let sharing = LocalGameSaves(game: prefix.state, support: support)
        activity(prefix.isManagedArchive ? "Restoring the " + tool + " prefix…" : "Archiving the " + tool + " prefix…") {
            try requireSteamClosed()
            try await Task.detached { try prefix.changeManagedArchive(using: sharing) }.value
            return prefix.isManagedArchive ? tool + " will use the restored prefix on its next launch." :
                "The previous prefix is available under Archived " + tool + ". The next launch creates a fresh prefix."
        }
    }

    func backup(_ prefix: GamePrefix) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = "Back Up Here"
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        let sharing = LocalGameSaves(game: prefix.state, support: support)
        activity("Backing up app \(prefix.appID)…") {
            try self.requireSteamQuit()
            let copy = try await Task.detached { try sharing.locked { try prefix.backup(to: folder) } }.value
            NSWorkspace.shared.activateFileViewerSelecting([copy])
            return nil
        }
    }

    func copySwitchReport(_ prefix: GamePrefix) {
        let check = FEXCheck(game: prefix.state, support: support)
        activity("Checking game prefixes…") {
            let report = await Task.detached { check.report(archive: prefix.family == .crossover && prefix.archivePhase == .archived ? prefix.url : nil) }.value
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(report, forType: .string) else { throw ManagerError("Could not copy the switch report.") }
            return "Switch report copied. It includes launch outcomes, translator settings and available local save details."
        }
    }

    func prepareDiagnostics(game: PrefixGame? = nil) {
        let config = integration, binary = steamChoices.binary
        let hadron = hadronBuilds.map { $0.version }.joined(separator: ", ")
        let protium = protiumBuilds.joined(separator: ", ")
        let bridgeplay = bridgeplayBuilds.map { $0.rawValue }.joined(separator: ", ")
        let crossover = crossOverChoices.joined(separator: ", ")
        let components = selectedComponents?.version ?? (hasImportedCrossOver ? "unversioned launcher" : "not prepared")
        let runtimeLines: [String] = ["Hadron: " + hadron, "Protium: " + protium,
                                      "Bridgeplay WineCX: " + bridgeplay, "CrossOver: " + crossover,
                                      "NotProton components: " + components]
        let version = UpdatePolicy.releaseVersion(), build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        activity("Preparing diagnostic preview…") {
            let report = await Task.detached {
                DiagnosticReport.capture(config: config, binary: binary, version: version, build: build,
                                         runtimeLines: runtimeLines, game: game)
            }.value
            self.diagnosticReport = report
            return nil
        }
    }

    func upgradeSaveToolsIfReady() {
        guard saveToolsNeedSync, busy == nil, (try? requireSteamQuit()) != nil else { return }
        syncSteamChoices(setup: true)
    }

    func setAutomaticSaves(_ enabled: Bool) {
        do {
            try LocalGameSaves.setAutomatic(enabled, in: support)
            automaticSaves = enabled
        } catch { message = error.localizedDescription }
    }

    func addSaveFolder(_ prefix: GamePrefix) {
        guard let family = prefix.saveFamily else { return }
        do { try requireSteamQuit() } catch { message = error.localizedDescription; return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.title = "Choose this game's Windows save folder"
        picker.directoryURL = (try? SaveLocations.profile(family, game: prefix.state)) ?? prefix.url
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        do {
            try LocalGameSaves(game: prefix.state, support: support).addFolder(folder, family: family)
            message = "Added this folder to the game's local save locations."
            refresh()
        } catch { message = error.localizedDescription }
    }

    enum Recovery: String {
        case archive = "Archive & Start Fresh", restore = "Restore Archive"
        case finish = "Finish Interrupted Operation", fex = "Repair CrossOver FEX"
        case share = "Share From This Tool", unshare = "Stop Sharing"
        var detail: String {
            switch self {
            case .share: return "Use this tool’s local checkpoint for CrossOver, Hadron, Bridgeplay and Protium. SMM keeps a backup of differing independent saves before replacing them. Quit Steam and the game first."
            case .unshare: return "Each initialized tool receives a physical copy of the current checkpoint. Future progress stays with that tool. This game stays opted out until you enable sharing again."
            case .archive: return "The app moves this game’s Crossover prefix and NotProton records, including its launch log, into a dated archive. CrossOver creates a fresh prefix on its next launch. Local-only saves stay in the archive. Wait for Steam Cloud to finish, then quit Steam."
            case .restore: return "The app returns this archive's prefix, local saves and NotProton records to Crossover. If a new Crossover prefix already exists, archive it first."
            case .finish: return "The app completes the moves recorded for this game. Quit Steam before continuing."
            case .fex: return "The app checks the translator settings against this build’s local CrossOver template. If it recognises the mismatched translator settings, it backs up system.reg and corrects the affected settings. A build that requires a missing DLL can use its own verified copy."
            }
        }
    }

    func recover(_ prefix: GamePrefix, using action: Recovery) {
        do { try requireSteamQuit() } catch { message = error.localizedDescription; return }
        let alert = NSAlert()
        alert.messageText = "\(action.rawValue) for app \(prefix.appID)?"
        alert.informativeText = action.detail
        alert.addButton(withTitle: action.rawValue); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let check = FEXCheck(game: prefix.state, support: support)
        activity("Updating app \(prefix.appID)…") {
            try self.requireSteamQuit()
            return try await Task.detached {
                switch action {
                case .share, .unshare:
                    guard let family = prefix.saveFamily else { throw ManagerError("Select a live game prefix.") }
                    let sharing = LocalGameSaves(game: prefix.state, support: check.support)
                    try sharing.setSharing(from: family, enabled: action == .share)
                    return action == .share ? "All managed tools can now use the checkpoint from " + family.title + "." :
                        "Sharing is stopped for this game. Its initialized tools have independent saves."
                case .archive:
                    let archive = try LocalGameSaves(game: prefix.state, support: check.support).locked { try prefix.state.startFresh() }
                    return "The Crossover prefix is archived in \(archive.lastPathComponent). Reopen Steam and select the same CrossOver variant."
                case .restore, .finish:
                    try LocalGameSaves(game: prefix.state, support: check.support).locked { try prefix.state.resumeOrRestore(prefix.url) }
                    return "Prefix operation complete."
                case .fex:
                    switch try check.repair() {
                    case .settings(let backup): return "CrossOver FEX translator settings repaired. Original registry saved at \(backup.path)."
                    case .module: return "The missing module was restored from this CrossOver build."
                    case .alreadyMatches: return "The translator settings and files already match this CrossOver FEX template."
                    }
                }
            }.value
        }
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case status = "Status", runtimes = "Runtimes", prefixes = "Prefixes", storage = "Storage"
    var id: Self { self }
    var icon: String {
        switch self { case .status: return "gauge.with.dots.needle.50percent"; case .runtimes: return "shippingbox"; case .prefixes: return "folder"; case .storage: return "internaldrive" }
    }
}

struct ManagerWindow: View {
    @State private var managedPrefix: GamePrefix?
    @State private var settingsFor: PrefixGame?
    @State private var historyFor: GamePrefix?
    @ObservedObject var manager: Manager
    @ObservedObject var updates: AppUpdates
    @State private var gameSearch = ""
    @State private var libraryFilter = ""
    @State private var removingChoices = false
    @State private var pane: Pane? = .status
    @State private var settingUp = false

    var body: some View {
        navigationWithDialogs
            .onAppear {
                updates.activity = { [weak manager] in manager?.busy }
                manager.activityDidFinish = { [weak updates] in updates?.operationFinished() }
                updates.start()
                manager.refresh(); manager.upgradeSaveToolsIfReady()
                if manager.releases.isEmpty { manager.checkReleases() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in manager.refresh() }
            .alert("Steam Mac Manager", isPresented: Binding(get: { manager.message != nil }, set: { if !$0 { manager.message = nil } })) {
                Button("OK") { manager.message = nil }
            } message: { Text(manager.message ?? "") }
            .sheet(item: $settingsFor) { game in GameSettingsView(manager: manager, game: game) }
            .sheet(item: $historyFor) { prefix in
                PreviousSavesView(manager: manager, sharing: LocalGameSaves(game: prefix.state, support: manager.support), family: prefix.family)
            }
            .sheet(item: $manager.diagnosticReport) { report in DiagnosticReportView(report: report) }
    }

    private var navigation: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { page in Label(page.rawValue, systemImage: page.icon).tag(page) }
                .navigationSplitViewColumnWidth(min: 145, ideal: 165)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch pane ?? .status {
                    case .status: status
                    case .runtimes: catalog
                    case .prefixes: prefixList
                    case .storage: StorageView(manager: manager)
                    }
                    if let busy = manager.busy {
                        HStack { ProgressView().controlSize(.small); Text(busy).foregroundStyle(.secondary) }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle((pane ?? .status).rawValue)
            .toolbar { Button {
                if pane == .storage { manager.scanStorage() } else { manager.refresh() }
            } label: { Label("Refresh local status", systemImage: "arrow.clockwise") }.disabled(manager.busy != nil) }
        }
        .frame(minWidth: 700, minHeight: 430)
    }

    private var managedPrefixTitle: String {
        guard let prefix = managedPrefix else { return "" }
        let action = prefix.isManagedArchive ? "Restore" : "Archive"
        return "\(action) the \(prefix.family.title) prefix for app \(prefix.appID)?"
    }

    private var navigationWithDialogs: some View {
        navigation
        .confirmationDialog(managedPrefixTitle, isPresented: Binding(get: { managedPrefix != nil }, set: { if !$0 { managedPrefix = nil } }),
                            presenting: managedPrefix) { prefix in
            Button(prefix.isManagedArchive ? "Restore Archive" : "Archive & Start Fresh") { manager.changeManagedPrefix(prefix) }
        } message: { prefix in
            Text(prefix.isManagedArchive
                 ? "Quit Steam first. If a fresh prefix exists, archive it first to keep both copies. Restoring returns this tool’s local files. Shared saves follow the game’s sharing setting."
                 : "Quit the game and Steam first. The archive keeps this tool’s Windows files, local saves and launch records. The next launch creates a fresh prefix and can load shared or Steam Cloud saves.")
        }
        .confirmationDialog("Set up Steam Mac Manager for Steam?", isPresented: $settingUp) {
            Button("Set Up Steam") { manager.syncSteamChoices(setup: true) }
        } message: { Text("With Steam closed, SMM backs up the current Steam launcher and installs its compatibility integration. Steam will show SMM runtime choices. You can restore the previous launcher here.") }
        .confirmationDialog(manager.host == .manager ? "Restore the previous Steam setup?" : "Remove the remaining SMM registrations?", isPresented: $removingChoices) {
            Button(manager.host == .manager ? "Restore Previous Steam Setup" : "Remove SMM Registrations") { manager.syncSteamChoices(remove: true) }
        } message: { Text(manager.host == .manager
            ? "This restores the saved Steam launcher and its stock tool declarations. Games using an SMM choice can select another tool in Steam. Runtimes, prefixes and saves stay on disk."
            : "This removes the private SMM entries and restores available stock tool declarations. Steam is already using a different launcher setup.") }
    }

    @ViewBuilder private var status: some View {
        GroupBox("Steam compatibility") {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Current integration", value: manager.host.rawValue)
                Label(manager.health.title, systemImage: manager.health.level == .ready ? "checkmark.circle" : "info.circle")
                if !manager.health.detail.isEmpty { Text(manager.health.detail).font(.callout).foregroundStyle(.secondary) }
                Text("Stage Protium, Hadron or Bridgeplay WineCX in Runtimes, then set up Steam. Each game’s Compatibility page offers pinned builds and Latest. Import a licensed CrossOver app in Runtimes to add its FEX and Rosetta choices.")
                    .foregroundStyle(.secondary)
                HStack {
                    if manager.host == .manager {
                        Button("Sync Steam Compatibility Tools") { manager.syncSteamChoices(setup: true) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Set Up Steam…") { settingUp = true }.buttonStyle(.borderedProminent)
                    }
                    if manager.host == .manager {
                        Button("Restore Previous Steam Setup…") { removingChoices = true }
                    } else if manager.choicesEnabled, manager.host != .other, files.fileExists(atPath: manager.steamChoices.tools.path) {
                        Button("Remove SMM Registrations…") { removingChoices = true }
                    }
                }.disabled(manager.busy != nil)
                Button("Preview Diagnostic Report…") { manager.prepareDiagnostics() }.disabled(manager.busy != nil)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        GroupBox("Steam Mac Manager updates") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Installed version: " + UpdatePolicy.releaseVersion()).font(.headline)
                if updates.available {
                    Button("Check for SMM Updates…") { updates.check() }.disabled(!updates.canCheck || manager.busy != nil)
                    Toggle("Check for SMM updates automatically", isOn: Binding(get: { updates.checksAutomatically }, set: updates.setAutomaticChecks))
                    Toggle("Download SMM updates automatically", isOn: Binding(get: { updates.downloadsAutomatically }, set: updates.setAutomaticDownloads))
                    Toggle("Include preview releases", isOn: $updates.includePreviews)
                    Text("Updates use signed packages. Installation waits for active SMM operations to finish. Automatic downloads can be installed when you quit SMM.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Automatic updates are not available in this development build.").foregroundStyle(.secondary)
                    Link("View SMM releases", destination: UpdatePolicy.releasesURL)
                }
                if updates.waitingForOperation { Text("An update is ready. Installation will continue after the current operation finishes.") }
                if let problem = updates.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var catalog: some View {
        HStack {
            Button(manager.checkingReleases ? "Checking…" : "Check for Updates") { manager.checkReleases() }.disabled(manager.checkingReleases)
            let updates = Engine.allCases.filter { manager.updateAvailable($0) }
            Button("Download Updates") { manager.download(updates) }.disabled(updates.isEmpty)
        }.disabled(manager.busy != nil)
        ForEach(Engine.allCases) { engine in
            GroupBox {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(engine == .notProton ? "CrossOver via NotProton" : engine.rawValue).font(.headline)
                        Text(engine.role).foregroundStyle(.secondary)
                        let current = installedVersion(engine) ?? "Not installed"
                        let latest = manager.releases[engine]?.version ?? "Unknown"
                        if engine == .notProton {
                            Link("CrossOver integration by NotProtonNot and contributors", destination: URL(string: "https://github.com/NotProtonNot/NotProton")!)
                                .font(.callout)
                            if let version = manager.selectedComponents?.version {
                                Text((manager.hasImportedCrossOver ? "Components in use  " : "Prepared for import  ") + version).font(.callout)
                            } else if manager.hasImportedCrossOver {
                                Text("Choose Update Components to verify this earlier installation.").font(.callout)
                            } else { Text("Components will be prepared on first import.").font(.callout) }
                            Text("Latest stable NotProton  " + latest).font(.callout)
                            if let note = manager.componentNote { Text(note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                            ForEach(manager.crossOverChoices, id: \.self) { Text($0).font(.callout) }
                            if let error = manager.crossOverError { Text(error).foregroundStyle(.secondary) }
                        } else if engine == .protium {
                            Link("Protium by Ethan Hurst (0xLeathery) and contributors", destination: URL(string: "https://github.com/0xLeathery/protium")!).font(.callout)
                            Text("Latest upstream  " + latest).font(.callout)
                            if files.fileExists(atPath: manager.support.deletingLastPathComponent().appendingPathComponent("LaunchAgents/com.redshot.steamplay.guard.plist").path) {
                                Text("Standalone Protium’s guard is configured. It can reset Steam’s per-game choices.").font(.callout).foregroundStyle(.secondary)
                            }
                            if !manager.protiumBuilds.isEmpty { Text("Staged releases  " + manager.protiumBuilds.joined(separator: ", ")).font(.callout) }
                        } else if engine == .bridgeplay {
                            Link("Bridgeplay by raymondchins and contributors", destination: URL(string: "https://github.com/raymondchins/Bridgeplay")!).font(.callout)
                            Text("Integration  " + BridgeplayBuild.upstream + "     Latest upstream  " + latest).font(.callout)
                            if manager.bridgeplayBuilds.isEmpty {
                                Text("WineCX requires macOS 26 or later and Rosetta 2.").font(.callout)
                            } else { Text("Enabled WineCX  " + manager.bridgeplayBuilds.map(\.rawValue).joined(separator: ", ")).font(.callout) }
                        } else {
                            if engine == .hadron {
                                Link("Hadron by David Andrews (Broyojo) and contributors", destination: URL(string: "https://github.com/Broyojo/hadron")!)
                                    .font(.callout)
                            }
                            Text("Installed app  \(current)     Latest  \(latest)").font(.callout.monospacedDigit())
                        }
                        if engine == .hadron {
                            if !manager.hadronBuilds.isEmpty {
                                Text("Staged releases  " + manager.hadronBuilds.map(\.version).joined(separator: ", ")).font(.callout)
                            }
                            if let error = manager.hadronStateError { Text(error).foregroundStyle(.secondary) }
                        }
                        if let error = manager.catalogErrors[engine] { Text(error).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if engine == .protium {
                        Menu("Stage Release…") {
                            ForEach(manager.protiumReleases, id: \.tag_name) { release in
                                Button("Protium " + release.version) { manager.stageProtium(release) }
                            }
                        }.disabled(manager.busy != nil || manager.protiumReleases.isEmpty)
                    } else if engine == .hadron {
                        VStack(alignment: .trailing, spacing: 6) {
                            Menu("Stage Release…") {
                                ForEach(manager.hadronReleases, id: \.tag_name) { release in
                                    Button("Hadron " + release.version) { manager.stageHadron(release) }
                                }
                            }.disabled(manager.busy != nil || manager.hadronReleases.isEmpty)
                        }.fixedSize()
                    } else if engine == .bridgeplay {
                        VStack(alignment: .trailing, spacing: 6) {
                            Menu("Manage WineCX…") {
                                ForEach(BridgeplayBuild.allCases, id: \.self) { build in
                                    if manager.bridgeplayBuilds.contains(build) {
                                        Button("Verify WineCX " + build.rawValue) { manager.changeBridgeplay(build) }
                                        Button("Disable WineCX " + build.rawValue) { manager.changeBridgeplay(build, disable: true) }
                                    } else {
                                        Button((manager.archivedBridgeplayBuilds.contains(build) ? "Enable WineCX " : "Stage WineCX ") + build.rawValue) { manager.changeBridgeplay(build) }
                                    }
                                }
                            }
                            Button("Download Upstream App") { manager.download([.bridgeplay]) }
                                .font(.caption).buttonStyle(.link).disabled(manager.releases[.bridgeplay] == nil)
                        }.disabled(manager.busy != nil)
                    } else if engine == .notProton {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Add CrossOver App…") { manager.importCrossOver(chooseApp: true) }
                            Button("Import Existing Builds") { manager.importCrossOver(chooseApp: false) }
                            Button(manager.updateAvailable(.notProton) ? "Update Components" : (manager.selectedComponents == nil ? "Prepare Components" : "Verify Components")) { manager.prepareCrossOverComponents() }
                            Button("Download Upstream NotProton App") { manager.download([.notProton], upstreamApp: true) }
                                .font(.caption).buttonStyle(.link).disabled(manager.releases[.notProton] == nil)
                        }.disabled(manager.busy != nil)
                    } else {
                        Button("Download") { manager.download([engine]) }.disabled(manager.busy != nil || manager.releases[engine] == nil)
                    }
                }.padding(6)
            }
        }
    }

    @ViewBuilder private var prefixList: some View {
        if manager.saveToolsNeedSync {
            Text("Quit Steam and sync the registered tools to enable local save sharing in this installation.")
            Button("Sync Steam Compatibility Tools") { manager.syncSteamChoices(setup: true) }.disabled(manager.busy != nil)
        }
        Toggle("Share local saves across compatibility tools by default",
               isOn: Binding(get: { manager.automaticSaves }, set: { manager.setAutomaticSaves($0) }))
        Text("Supported games carry their checkpoint to the next tool on this Mac. Each game can opt out in Save Sharing.")
            .font(.callout).foregroundStyle(.secondary)
        HStack {
            TextField("Search game name or app ID", text: $gameSearch).textFieldStyle(.roundedBorder)
            Picker("Steam library", selection: $libraryFilter) {
                Text("All libraries").tag("")
                ForEach(Array(Set(manager.prefixGames.map { $0.library.standardizedFileURL.path })).sorted(), id: \.self) { path in
                    Text(path).tag(path)
                }
            }.frame(maxWidth: 300)
        }
        if manager.prefixes.isEmpty { Text("Steam game prefixes appear after a Windows game first runs. Connect any external Steam library, then refresh.").foregroundStyle(.secondary) }
        let games = manager.prefixGames.filter { $0.matches(gameSearch, libraryPath: libraryFilter) }
        if games.isEmpty && !manager.prefixes.isEmpty { Text("No games match this search or library.").foregroundStyle(.secondary) }
        ForEach(games) { game in
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(game.title).font(.headline)
                            Text("App \(game.appID) · \(game.libraryLabel)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        Button("Game Settings…") { settingsFor = game }.disabled(manager.busy != nil || game.live.isEmpty)
                        Button("Diagnostics…") { manager.prepareDiagnostics(game: game) }.disabled(manager.busy != nil)
                    }
                    if let prefix = game.live.first { sharingStatus(prefix) }
                    ForEach(game.live) { prefix in
                        Divider()
                        prefixRow(prefix)
                    }
                    if !game.archived.isEmpty {
                        DisclosureGroup("Archived prefixes (\(game.archived.count))") {
                            ForEach(game.archived) { prefix in
                                Divider()
                                prefixRow(prefix)
                            }
                        }
                    }
                }.padding(5).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func prefixRow(_ prefix: GamePrefix) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prefix.label).font(.subheadline).fontWeight(.semibold)
            Text(prefix.url.path).lineLimit(2).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            prefixControls(prefix)
        }.padding(.vertical, 5)
    }

    @ViewBuilder private func sharingStatus(_ prefix: GamePrefix) -> some View {
        let sharing = LocalGameSaves(game: prefix.state, support: manager.support)
        let record = (try? sharing.read()) ?? LocalGameSaves.Record()
        let mode = record.mode
        let covered = (try? sharing.patterns(record).isEmpty) == false
        Text(mode == .off ? "Local save sharing stopped" : !covered ? "No catalogued save folder · Choose Add Save Folder in Save Sharing" : mode == .on ? "Local save sharing enabled" :
             (manager.automaticSaves ? "Uses global save sharing (on)" : "Uses global save sharing (off)"))
            .font(.caption).foregroundStyle(.secondary)
        if let problem = sharing.lastError() { Text(problem).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
    }

    private func prefixControls(_ prefix: GamePrefix) -> some View {
        HStack(spacing: 8) {
            Button("Reveal") {
                NSWorkspace.shared.activateFileViewerSelecting([files.fileExists(atPath: prefix.url.path) ? prefix.url : prefix.state.root])
            }
            if prefix.isManagedArchive {
                Button("Restore Archive…") { managedPrefix = prefix }.disabled(manager.busy != nil)
            } else if let phase = prefix.archivePhase {
                let action: Manager.Recovery = phase == .archived ? .restore : .finish
                if phase == .archived {
                    Button("Copy Switch Report") { manager.copySwitchReport(prefix) }.disabled(manager.busy != nil)
                }
                Button(action.rawValue + "…") { manager.recover(prefix, using: action) }.disabled(manager.busy != nil)
            } else {
                Button("Back Up…") { manager.backup(prefix) }.disabled(manager.busy != nil || !files.fileExists(atPath: prefix.url.path))
                Menu("Save Sharing") {
                    Button("Share From This Tool…") { manager.recover(prefix, using: .share) }
                    Button("Stop Sharing…") { manager.recover(prefix, using: .unshare) }
                    Button("Add Save Folder…") { manager.addSaveFolder(prefix) }
                    Divider()
                    Button("Save History…") { historyFor = prefix }
                }.fixedSize().disabled(manager.busy != nil)
                Menu("Game State") {
                    Button("Copy Switch Report") { manager.copySwitchReport(prefix) }
                    switch prefix.family {
                    case .crossover:
                        Button("Repair CrossOver FEX…") { manager.recover(prefix, using: .fex) }
                        Button("Archive & Start Fresh…") { manager.recover(prefix, using: .archive) }
                    case .hadron, .bridgeplay, .protium:
                        Button("Archive & Start Fresh…") { managedPrefix = prefix }
                    }
                }.fixedSize().disabled(manager.busy != nil)
            }
        }.controlSize(.regular)
    }
}

private struct GameSettingsView: View {
    @ObservedObject var manager: Manager
    let game: PrefixGame
    @Environment(\.dismiss) private var dismiss
    @State private var accounts = [String]()
    @State private var account = ""
    @State private var working = false
    @State private var problem: String?
    @State private var review: GameSettingsStore.Review?
    @State private var exporting: GameProfile?
    @State private var exportTitle = ""
    @State private var omitted = false

    private var store: GameSettingsStore {
        GameSettingsStore(support: manager.support, appID: game.appID, account: account)
    }

    private func preview(file: URL?) {
        problem = nil
        let source = store, tools = manager.steamChoices
        working = true
        Task {
            defer { working = false }
            do {
                try requireSteamClosed()
                if let file {
                    review = try await Task.detached {
                        let data = try GameSettingsStore.readFile(file, max: 16_384)
                        return try source.review(data, resolve: tools.profileTool)
                    }.value
                } else {
                    let (profile, tool, skipped) = try await Task.detached {
                        try source.export(resolve: tools.profileTool)
                    }.value
                    exporting = profile
                    exportTitle = tool.title
                    omitted = skipped
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Review"
        if panel.runModal() == .OK, let file = panel.url { preview(file: file) }
    }

    private func save(_ profile: GameProfile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SMM-\(game.appID)-settings.json"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try profile.encoded().write(to: file, options: .atomic)
            dismiss()
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch { problem = error.localizedDescription }
    }

    private func apply(_ plan: GameSettingsStore.Review) {
        let source = store, tools = manager.steamChoices
        let state = DefaultState(root: game.root)
        let sharing = LocalGameSaves(game: state, support: manager.support)
        dismiss()
        manager.activity("Applying game settings…") {
            let backup = try await Task.detached {
                try requireSteamClosed()
                return try sharing.locked {
                    try state.offline(includeHadron: true) {
                        for family in [SaveFamily.protium, .bridgeplay] {
                            let prefix = family.prefix(state.root)
                            if try DefaultState.type(prefix) == .typeDirectory { try DefaultState.requireIdleWine(prefix) }
                        }
                        return try source.apply(plan, resolve: tools.profileTool, requireClosed: requireSteamClosed)
                    }
                }
            }.value
            guard let backup else { return "The settings already match." }
            return "Applied \(plan.tool.title). Reopen Steam to check Properties → Compatibility. Original settings are in \(backup.path)."
        }
    }

    @ViewBuilder private var start: some View {
        Text("Quit Steam and close the game first. Export a tool choice and its per-game controls, or review a settings file for this game.")
        if accounts.count > 1 {
            Picker("Steam account", selection: $account) {
                Text("Select an account").tag("")
                ForEach(accounts, id: \.self) { Text($0).tag($0) }
            }
        }
        Text("Steam shares the tool choice across accounts on this Mac. Launch options belong to the selected account.")
            .font(.callout).foregroundStyle(.secondary)
        HStack {
            Button("Export Settings…") { preview(file: nil) }
            Button("Import Settings…") { choose() }
            if working { ProgressView().controlSize(.small) }
        }.disabled(account.isEmpty || working)
    }

    private func controls(_ keys: [String], before: [String: String]?, after: [String: String]) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(keys, id: \.self) { key in
                    HStack(alignment: .firstTextBaseline) {
                        Text(ProfileControl.label(key) ?? key)
                        Spacer()
                        if let before {
                            Text(ProfileControl.display(before[key])).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        }
                        Text(ProfileControl.display(after[key])).fontWeight(.medium)
                    }
                }
            }.padding(.trailing, 8)
        }.frame(height: min(190, CGFloat(keys.count) * 34))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Game Settings", systemImage: "slider.horizontal.3").font(.headline)
            Text(game.title).font(.title2.bold()).lineLimit(2)
            Text("Steam App \(game.appID)").foregroundStyle(.secondary)
            Divider()
            if let plan = review {
                Text("Review import").font(.headline)
                if plan.previousTool != plan.tool.id {
                    Text("Current tool · " + (plan.previousTool.isEmpty ? "Steam default" : GameProfile.toolLabel(plan.previousTool)))
                        .foregroundStyle(.secondary).lineLimit(2)
                }
                Text("Required tool · \(plan.tool.title)").fontWeight(.medium)
                if plan.tool.pin == nil { Text("Latest follows the newest matching build installed on this Mac.").font(.callout) }
                if !plan.changedKeys.isEmpty {
                    controls(plan.changedKeys, before: plan.current, after: plan.profile.settings)
                } else { Text("The supported controls already match.").foregroundStyle(.secondary) }
                Text("Account \(plan.account) · Only this game changes. SMM keeps other game arguments and backs up the affected Steam files before applying.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let profile = exporting {
                Text("Export · \(exportTitle)").font(.headline)
                if profile.settings.isEmpty { Text("Tool choice only. No portable overrides were found.") }
                else { controls(profile.settings.keys.sorted(), before: nil, after: profile.settings) }
                if omitted { Text("Other launch options and settings are excluded.").font(.callout) }
                Text("The JSON contains only the App ID, tool ID and controls shown here. Account details, saves and custom commands stay on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            } else { start }
            if let problem { Text(problem).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                if review != nil || exporting != nil {
                    Button("Back") { review = nil; exporting = nil; problem = nil }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if let plan = review {
                    Button(plan.changed ? "Apply Settings" : "Already Applied") { apply(plan) }
                        .buttonStyle(.borderedProminent).disabled(!plan.changed || manager.busy != nil)
                } else if let exporting {
                    Button("Save JSON…") { save(exporting) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24).frame(width: 550)
        .onAppear {
            do {
                accounts = try GameSettingsStore.accounts(in: manager.support)
                if accounts.count == 1 { account = accounts[0] }
                if accounts.isEmpty { problem = "No local Steam accounts found. Sign in to Steam, then quit it and try again." }
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct StorageView: View {
    @ObservedObject var manager: Manager
    @State private var search = ""
    @State private var removableOnly = false
    @State private var selection: StorageItem?

    private func rows(_ category: StorageCategory, in snapshot: StorageSnapshot) -> [StorageItem] {
        snapshot.items.filter {
            $0.category == category && (!removableOnly || $0.canTrash) &&
            (search.isEmpty || ($0.title + " " + $0.detail + " " + $0.url.path).localizedCaseInsensitiveContains(search))
        }.sorted { $0.bytes == $1.bytes ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.bytes > $1.bytes }
    }

    var body: some View {
        content
            .task { if manager.storage == nil && manager.busy == nil { manager.scanStorage() } }
            .confirmationDialog("Move this item to Trash?", isPresented: showingConfirmation, presenting: selection) { item in
                Button("Move to Trash", role: .destructive) { selection = nil; manager.trashStorage(item) }
                Button("Cancel", role: .cancel) { selection = nil }
            } message: { item in Text(confirmationText(item)) }
    }

    private var showingConfirmation: Binding<Bool> {
        Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })
    }

    private func confirmationText(_ item: StorageItem) -> String {
        let description = item.title + " · " + item.sizeLabel + "\n" + item.url.path + "\n\n"
        let warning = item.category == .archives ? "This archive may contain older local saves. " : ""
        return description + warning + "You can use Finder’s Put Back to restore it before emptying the Trash. Space is reclaimed when you empty the Trash."
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review storage used by SMM and game prefixes across connected Steam libraries. Quit games and Steam before moving an item to Trash.").foregroundStyle(.secondary)
            if manager.measuringStorage {
                HStack { ProgressView().controlSize(.small); Text("Measuring storage…").foregroundStyle(.secondary) }
            }
            if let snapshot = manager.storage {
                measuredContent(snapshot)
            } else if manager.busy == nil && !manager.measuringStorage {
                Button("Measure Storage") { manager.scanStorage() }
            }
        }
    }

    private var filters: some View {
        HStack {
            TextField("Search games, runtimes or paths", text: $search).textFieldStyle(.roundedBorder)
            Toggle("Removable only", isOn: $removableOnly).toggleStyle(.checkbox)
        }
    }

    private func measuredContent(_ snapshot: StorageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            summary(snapshot)
            filters
            ForEach(StorageCategory.allCases) { category in section(category, snapshot: snapshot) }
            if StorageCategory.allCases.allSatisfy({ rows($0, in: snapshot).isEmpty }) {
                Text("No items match this filter.").foregroundStyle(.secondary)
            }
            if !snapshot.notices.isEmpty {
                DisclosureGroup("Some locations could not be scanned") {
                    ForEach(snapshot.notices, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
                }
            }
        }
    }

    @ViewBuilder private func section(_ category: StorageCategory, snapshot: StorageSnapshot) -> some View {
        let items = rows(category, in: snapshot)
        if !items.isEmpty {
            GroupBox(category.rawValue) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(items) { item in
                        StorageItemRow(item: item, busy: manager.busy != nil || manager.measuringStorage) { selection = item }
                        if item.id != items.last?.id { Divider() }
                    }
                }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func summary(_ snapshot: StorageSnapshot) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    VStack(alignment: .leading) {
                        Text("Files measured").font(.caption).foregroundStyle(.secondary)
                        Text(ByteCountFormatter.string(fromByteCount: snapshot.total, countStyle: .file)).font(.title2)
                    }
                    VStack(alignment: .leading) {
                        Text("Available to move to Trash").font(.caption).foregroundStyle(.secondary)
                        Text(ByteCountFormatter.string(fromByteCount: snapshot.removable, countStyle: .file)).font(.title2)
                    }
                    Spacer()
                    Button("Refresh Storage") { manager.scanStorage() }.disabled(manager.busy != nil || manager.measuringStorage)
                }
                Text("Sizes count file contents, skip symbolic-link targets and may differ from space recovered on APFS. Shared files can appear in more than one item. Empty Finder’s Trash to free space.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct StorageItemRow: View {
    let item: StorageItem
    let busy: Bool
    let select: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(.headline)
                Spacer()
                Text(item.sizeLabel).monospacedDigit()
            }
            if !item.detail.isEmpty { Text(item.detail).font(.caption).foregroundStyle(.secondary) }
            Text(item.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            if let reason = item.reason { Label(reason, systemImage: "lock").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Button("Move to Trash…", action: select).disabled(busy || !item.canTrash)
            }.controlSize(.regular)
        }
    }
}

private struct DiagnosticReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var status: String?
    init(report: DiagnosticReport) { _text = State(initialValue: report.text) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostic report").font(.title2)
            Text("Review or edit this report before sharing it. Nothing is uploaded automatically.").foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(.body, design: .monospaced)).frame(minHeight: 300)
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Copy Report") {
                    NSPasteboard.general.clearContents()
                    status = NSPasteboard.general.setString(text, forType: .string) ? "Report copied." : "Could not copy the report."
                }
                Button("Save Report…") {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.plainText]
                    panel.nameFieldStringValue = "SteamMacManager-Diagnostics.txt"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do { try text.write(to: url, atomically: true, encoding: .utf8); status = "Report saved." }
                    catch { status = error.localizedDescription }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 680, height: 500)
    }
}

private struct PreviousSavesView: View {
    @ObservedObject var manager: Manager
    let sharing: LocalGameSaves
    let family: SaveFamily
    @Environment(\.dismiss) private var dismiss
    @State private var saves: [LocalGameSaves.PreviousSave] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var review: LocalGameSaves.RestorePlan?

    private func preview(_ save: LocalGameSaves.PreviousSave) {
        problem = nil
        loading = true
        let store = sharing, target = family
        Task {
            defer { loading = false }
            do {
                try requireSteamClosed()
                review = try await Task.detached { try store.previewRestore(save, to: target) }.value
            } catch { problem = error.localizedDescription }
        }
    }

    private func commit(_ plan: LocalGameSaves.RestorePlan?) {
        do { try requireSteamClosed() } catch { problem = error.localizedDescription; return }
        let store = sharing, target = family
        dismiss()
        manager.activity(plan == nil ? "Backing up the local save…" : "Restoring the local save…") {
            try requireSteamClosed()
            if let plan {
                try await Task.detached { try store.restoreSave(plan) }.value
                return "Restored local progress for \(plan.destinations.map(\.title).joined(separator: ", ")). Your previous progress is available in Save History."
            }
            try await Task.detached { try store.backUpSave(from: target) }.value
            return "Your \(target.title) save is in Save History. Identical copies are kept once."
        }
    }

    private func confirmation(_ plan: LocalGameSaves.RestorePlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Restore the \(plan.source.family.title) save?", systemImage: "clock.arrow.circlepath").font(.title3.bold())
            if let date = plan.source.date { Text(date.formatted(date: .long, time: .standard)) }
            Text("\(plan.incoming.count) \(plan.incoming.count == 1 ? "file" : "files") · \(ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file))")
                .foregroundStyle(.secondary)
            Text(plan.shared ? "Sharing is on. This will update the shared checkpoint and these tools." : "Sharing is off. Only this tool will change.")
            Text(plan.destinations.map(\.title).joined(separator: "  ·  ")).fontWeight(.semibold)
            Text(plan.source.legacy ? "SMM will use the older HoloCure progress with the other files from \(family.title)." :
                 "This replaces the whole tracked save, including any slots created since the backup.")
            Text("SMM keeps a safety copy of any different local progress. Steam Cloud may ask which version to use when you next launch the game.")
            HStack {
                Spacer()
                Button("Cancel") { review = nil; problem = nil }.keyboardShortcut(.cancelAction)
                Button("Restore Save", role: .destructive) { commit(plan) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Save History", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Text("App \(sharing.game.id) · \(family.title)").foregroundStyle(.secondary)
            }
            Divider()
            if let review {
                confirmation(review)
            } else {
                Text("Wait for Steam Cloud to sync, then quit Steam and the game before backing up or restoring.")
                    .foregroundStyle(.secondary)
                if loading {
                    ProgressView("Checking saves…").frame(maxWidth: .infinity, minHeight: 100)
                } else if saves.isEmpty {
                    ContentUnavailableView("No previous saves", systemImage: "tray",
                        description: Text("Back up the current save now, or play with sharing on. SMM keeps earlier progress when a shared save changes."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(saves) { save in
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(save.family.title + (save.legacy ? " · Legacy" : "")).fontWeight(.medium)
                                        if let date = save.date { Text(date.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    Button("Open in Finder") {
                                        if !NSWorkspace.shared.open(save.folder) { problem = "Reopen Save History to refresh the list." }
                                    }.help(save.folder.path)
                                    Button("Restore…") { preview(save) }
                                }.padding(.vertical, 10)
                                Divider()
                            }
                        }
                    }.frame(height: min(CGFloat(saves.count) * 64, 300))
                }
                HStack {
                    Button("Back Up \(family.title) Save Now") { commit(nil) }.disabled(loading)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
        }
        .padding(22).frame(width: 550, alignment: .leading)
        .disabled(manager.busy != nil)
        .task {
            let store = sharing
            do { saves = try await Task.detached { try store.previousSaves() }.value }
            catch { problem = "Could not read previous saves. " + error.localizedDescription }
            loading = false
        }
    }
}

@main struct SteamMacManager: App {
    @StateObject private var manager = Manager()
    @StateObject private var updates = AppUpdates()
    @NSApplicationDelegateAdaptor(ManagerApplicationDelegate.self) private var appDelegate
    var body: some Scene {
        Window("Steam Mac Manager", id: "manager") {
            ManagerWindow(manager: manager, updates: updates)
                .onAppear { appDelegate.activity = { [weak manager] in manager?.busy } }
        }.commands {
            CommandGroup(after: .appInfo) {
                Button("Check for SMM Updates…") { updates.check() }.disabled(!updates.canCheck || manager.busy != nil)
            }
        }
    }
}

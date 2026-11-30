import AppKit
import SwiftUI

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
    @Published var choicesEnabled = false
    @Published var host = SteamHost.absent
    @Published var tools: [String] = []
    @Published var fexBuilds = [FEXTool]()
    @Published var registeredFEX = Set<String>()
    @Published var registration = ""
    @Published var hasRegistration = false
    @Published var checkingReleases = false
    @Published var busy: String?
    @Published var message: String?
    @Published var releases: [Engine: Release] = [:]
    @Published var catalogErrors: [Engine: String] = [:]
    @Published var prefixes: [GamePrefix] = []
    @Published var hadronReleases: [Release] = []
    @Published var hadronBuilds: [HadronBuild] = []
    @Published var activeHadron: String?
    @Published var previousHadron: String?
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

    func syncSteamChoices(remove: Bool = false) {
        let registration = steamChoices
        activity(remove ? "Removing per-game Steam tools…" : "Syncing per-game Steam tools…") {
            let count = try await Task.detached { try registration.sync(remove: remove, requireSteamQuit: requireSteamClosed) }.value
            if remove { return "Per-game SMM choices removed." }
            if count == 0 { return "No runnable builds yet. Stage Hadron in Runtimes or deploy CrossOver in NotProton, open Steam once for its runners, then quit Steam and sync." }
            return "Synced \(count) compatibility choices. Open Steam and choose one under the game’s Properties → Compatibility."
        }
    }

    func refresh() {
        let config = integration
        choicesEnabled = steamChoices.enabled
        host = config.host
        tools = config.launches
        let deployed = FEXTool.deployed(in: support)
        let installed = FEXTool.installed(in: config.tool.deletingLastPathComponent())
        registeredFEX = Set(installed.map(\.id))
        fexBuilds = deployed + installed.filter { old in !deployed.contains { $0.id == old.id } }
        do {
            let state = try config.validateOwnedFiles()
            hasRegistration = state.tool
            registration = state.tool && state.plugin ? "Registered on disk" : (state.tool || (state.plugin && !choicesEnabled)) ? "Partial registration" : "Available to register"
        } catch {
            hasRegistration = false
            registration = error.localizedDescription
        }
        let versions = HadronVersions(config: config)
        do {
            let choice = try versions.selection()
            activeHadron = choice.current
            previousHadron = choice.previous
            hadronBuilds = try versions.staged()
            hadronStateError = nil
        } catch {
            hadronBuilds = []
            hadronStateError = error.localizedDescription
        }
        prefixes = GamePrefix.libraries(in: support.appendingPathComponent("Steam")).flatMap { GamePrefix.list(in: $0) }
    }

    func activity(_ label: String, operation: @escaping () async throws -> String?) {
        guard busy == nil else { return }
        busy = label
        Task {
            do { message = try await operation() }
            catch { message = error.localizedDescription }
            busy = nil
            refresh()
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
                            _ = try release.package(for: engine)
                            return (engine, release, nil)
                        } catch { return (engine, nil, error.localizedDescription) }
                    }
                }
                for await (engine, release, failure) in group {
                    self.releases[engine] = release
                    self.catalogErrors[engine] = failure
                }
            }
            do { self.hadronReleases = try await Release.hadronReleases() }
            catch {
                if self.hadronReleases.isEmpty, let current = self.releases[.hadron] { self.hadronReleases = [current] }
                self.catalogErrors[.hadron] = error.localizedDescription
            }
        }
    }

    func updateAvailable(_ engine: Engine) -> Bool {
        let selected = engine == .hadron ? hadronBuilds.first?.version : nil
        guard let latest = releases[engine], let current = selected ?? installedVersion(engine) else { return false }
        return latest.version.compare(current, options: .numeric) == .orderedDescending
    }

    func download(_ engines: [Engine]) {
        let selected = engines.compactMap { e in releases[e].map { (e, $0) } }
        let root = packages, versions = HadronVersions(config: integration), choices = steamChoices
        activity("Downloading and verifying packages…") {
            var completed = [URL](), failures = [String]()
            var staged: String?
            for (engine, release) in selected {
                do {
                    let package = try await release.download(engine, into: root)
                    if engine == .hadron {
                        let build = try await Task.detached { try versions.stageImage(package, release: release, repairWhenIdle: requireSteamClosed) }.value
                        staged = "Staged Hadron \(build.label)."
                        try await Task.detached { try choices.afterHadronStage() }.value
                        if choices.enabled { staged = "Staged Hadron \(build.label). Open the game’s Compatibility dropdown after restarting Steam." }
                    } else { completed.append(package) }
                } catch { failures.append("\(engine.rawValue) — \(error.localizedDescription)") }
            }
            if !completed.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(completed) }
            if failures.isEmpty { return staged }
            return ([staged].compactMap { $0 } + failures).joined(separator: "\n")
        }
    }

    func stageHadron(_ release: Release) {
        let versions = HadronVersions(config: integration), root = packages, choices = steamChoices
        activity("Staging Hadron \(release.version)…") {
            let image = try await release.download(.hadron, into: root)
            let build = try await Task.detached { try versions.stageImage(image, release: release, repairWhenIdle: requireSteamClosed) }.value
            do { try await Task.detached { try choices.afterHadronStage() }.value }
            catch { return "Hadron \(build.label) is staged. Sync Steam Compatibility Tools to publish its entry. " + error.localizedDescription }
            return choices.enabled ? "Staged Hadron \(build.label). Restart Steam to see its pinned choice." : "Staged Hadron \(build.label). Use Sync Steam Compatibility Tools on Status to select it per game."
        }
    }

    func switchHadron(_ build: String, rollback: Bool) {
        let versions = HadronVersions(config: integration)
        activity(rollback ? "Rolling back managed Hadron…" : "Activating managed Hadron…") {
            try self.requireSteamQuit()
            try await Task.detached {
                try versions.activate(build, rollback: rollback, requireSteamQuit: requireSteamClosed)
            }.value
            return "Hadron (Steam Mac Manager) now uses \(build). Open Steam and launch the game normally."
        }
    }

    func requireSteamQuit() throws { try requireSteamClosed() }

    func changeRegistration(remove: Bool) {
        let config = integration
        activity(remove ? "Removing registration…" : "Preparing and registering Hadron…") {
            try self.requireSteamQuit()
            if !remove {
                guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 else {
                    throw ManagerError("Hadron requires macOS 27 or later.")
                }
            }
            try await Task.detached {
                if remove { try config.remove() }
                else { try config.install { try config.prepareBridge() } }
            }.value
            return remove ? "Managed Hadron registration removed. Your game prefixes are still available in Prefixes." :
                "Registration complete. Open Steam and select Hadron (Steam Mac Manager) in the game’s Compatibility settings."
        }
    }

    func changeFEX(_ build: FEXTool, remove: Bool) {
        let config = integration
        let tools = config.tool.deletingLastPathComponent()
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FEXRunner")
        activity(remove ? "Removing the FEX entry…" : "Registering the FEX entry…") {
            try self.requireSteamQuit()
            try await Task.detached {
                try config.locked {
                    if remove { try build.remove(in: tools) }
                    else {
                        guard config.host == .notProton else { throw ManagerError("Set up NotProton as the Steam settings provider first.") }
                        try build.register(in: tools, support: config.support, binary: binary)
                    }
                }
            }.value
            return remove ? "FEX entry removed." : "In Steam, choose “\(build.title)” for the affected game."
        }
    }

    func backup(_ prefix: GamePrefix) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = "Back Up Here"
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        activity("Backing up app \(prefix.appID)…") {
            try self.requireSteamQuit()
            let copy = try await Task.detached { try prefix.backup(to: folder) }.value
            NSWorkspace.shared.activateFileViewerSelecting([copy])
            return nil
        }
    }

    func copySwitchReport(_ prefix: GamePrefix) {
        let check = FEXCheck(game: prefix.state, support: support)
        activity("Checking the two prefixes…") {
            let report = await Task.detached { check.report(archive: prefix.archivePhase == .archived ? prefix.url : nil) }.value
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(report, forType: .string) else { throw ManagerError("Could not copy the switch report.") }
            return "Switch report copied. It includes the translator settings, module fingerprints and launch outcomes."
        }
    }

    enum Recovery: String {
        case archive = "Archive Default & Start Fresh", restore = "Restore Archive"
        case finish = "Finish Interrupted Operation", fex = "Repair CrossOver FEX"
        case share = "Share HoloCure Save with Hadron", unshare = "Stop Sharing HoloCure Save"
        var detail: String {
            switch self {
            case .share: return "Use the current CrossOver save in both tools on this Mac. The manager backs up the Default HoloCure folder and keeps any existing Hadron folder alongside it. Both tools then open the same local progress. Quit Steam and the game first."
            case .unshare: return "Hadron receives an independent copy of today's shared progress. Future saves stay in the tool you choose. Your original sharing backup remains available."
            case .archive: return "The app moves this game's Default prefix and NotProton records, including its launch log, into a dated archive. CrossOver creates a fresh prefix on its next launch. Local-only saves stay in the archive. Wait for Steam Cloud to finish, then quit Steam."
            case .restore: return "The app returns this archive's prefix, local saves and NotProton records to Default. If a new Default already exists, archive it first."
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
        if action == .archive, prefix.appID == HoloCureSaves.appID {
            alert.informativeText += " If HoloCure shares its save, Hadron keeps an independent copy of the current progress."
        }
        alert.addButton(withTitle: action.rawValue); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let check = FEXCheck(game: prefix.state, support: support)
        activity("Updating app \(prefix.appID)…") {
            try self.requireSteamQuit()
            return try await Task.detached {
                switch action {
                case .share:
                    if let backup = try HoloCureSaves(game: prefix.state).enable() {
                        return "HoloCure now uses the Default save in both tools. Previous files are in \(backup.path)."
                    }
                    return "Hadron already shares the Default HoloCure save."
                case .unshare:
                    let changed = try HoloCureSaves(game: prefix.state).disable()
                    return changed ? "Both tools now have independent copies of the current HoloCure save." : "HoloCure already uses independent folders."
                case .archive:
                    let archive = try prefix.state.startFresh()
                    return "Default is archived in \(archive.lastPathComponent). Reopen Steam and select the same CrossOver variant."
                case .restore, .finish:
                    try prefix.state.resumeOrRestore(prefix.url)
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
    case status = "Status", runtimes = "Runtimes", prefixes = "Prefixes"
    var id: Self { self }
    var icon: String {
        switch self { case .status: return "gauge.with.dots.needle.50percent"; case .runtimes: return "shippingbox"; case .prefixes: return "folder" }
    }
}

struct ManagerWindow: View {
    @StateObject private var manager = Manager()
    @State private var removingChoices = false
    @State private var pane: Pane? = .status
    @State private var removing = false
    @State private var removingFEX: FEXTool?

    var body: some View {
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
                    }
                    if let busy = manager.busy {
                        HStack { ProgressView().controlSize(.small); Text(busy).foregroundStyle(.secondary) }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle((pane ?? .status).rawValue)
            .toolbar { Button { manager.refresh() } label: { Label("Refresh local status", systemImage: "arrow.clockwise") } }
        }
        .frame(minWidth: 700, minHeight: 430)
        .onAppear { manager.refresh(); if manager.releases.isEmpty { manager.checkReleases() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in manager.refresh() }
        .alert("Steam Mac Manager", isPresented: Binding(get: { manager.message != nil }, set: { if !$0 { manager.message = nil } })) {
            Button("OK") { manager.message = nil }
        } message: { Text(manager.message ?? "") }
        .confirmationDialog("Remove the per-game SMM choices from Steam?", isPresented: $removingChoices) {
            Button("Remove Steam Choices", role: .destructive) { manager.syncSteamChoices(remove: true) }
        } message: { Text("Select another tool in games using an SMM choice before quitting Steam. The downloaded runtimes and saves stay on disk.") }
        .confirmationDialog("Remove this managed CrossOver entry?", isPresented: Binding(get: { removingFEX != nil }, set: { if !$0 { removingFEX = nil } }), presenting: removingFEX) { build in
            Button("Remove FEX Entry", role: .destructive) { manager.changeFEX(build, remove: true) }
        } message: { _ in Text("First select another tool for games using this entry, then quit Steam.") }
        .confirmationDialog("Remove the managed Hadron tool and its settings panel?", isPresented: $removing) {
            Button("Remove Registration", role: .destructive) { manager.changeRegistration(remove: true) }
        } message: { Text("Switch games using Hadron (Steam Mac Manager) to another tool before quitting Steam.") }
    }

    @ViewBuilder private var status: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Steam settings provider", value: manager.host.rawValue)
                if files.fileExists(atPath: files.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.redshot.steamplay.guard.plist").path) {
                    Text("Protium’s Steam guard is configured on this account. It can change compatibility mappings independently. Record your current mappings before testing a tool switch.")
                        .foregroundStyle(.secondary)
                }
                if manager.host != .notProton {
                    Text("Quit Steam. Open NotProton and use Install, Update or Repair to restore its full Compatibility page. Return here after it finishes.")
                        .foregroundStyle(.secondary)
                }
                Button("Open NotProton") {
                    if !NSWorkspace.shared.open(appURL("NotProton")) { manager.message = "Install NotProton.app in Applications first." }
                }.disabled(installedVersion(.notProton) == nil)
            }.padding(6)
        }
        GroupBox("Per-game Steam compatibility tools") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose a pinned build or Latest in each game’s Steam Properties → Compatibility. Sync with Steam closed after changing the CrossOver runners deployed by NotProton.")
                HStack {
                    Button("Sync Steam Compatibility Tools") { manager.syncSteamChoices() }
                        .buttonStyle(.borderedProminent).disabled(manager.busy != nil || manager.host != .notProton)
                    if manager.choicesEnabled {
                        Button("Remove Choices…") { removingChoices = true }.disabled(manager.busy != nil)
                    }
                }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        DisclosureGroup("Earlier managed Steam entries") {
            GroupBox("CrossOver options supplied by NotProton") {
                VStack(alignment: .leading, spacing: 4) {
                    if manager.tools.isEmpty {
                        Text("Set up a supported, activated CrossOver copy in NotProton to add its variants.").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(manager.tools.enumerated()), id: \.offset) { _, tool in Text(tool) }
                    }
                    ForEach(manager.fexBuilds) { build in
                        Divider()
                        HStack {
                            Text(build.title).font(.callout)
                            Spacer()
                            let installed = manager.registeredFEX.contains(build.id)
                            Button(installed ? "Refresh FEX Entry" : "Register FEX Entry") { manager.changeFEX(build, remove: false) }
                                .disabled(manager.busy != nil || manager.host != .notProton)
                            if installed { Button("Remove…") { removingFEX = build }.disabled(manager.busy != nil) }
                        }
                    }
                    if !manager.fexBuilds.isEmpty {
                        Text("This optional Steam entry checks Default’s translator settings before the installer and game start. Quit Steam to register it.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("Hadron") {
                VStack(alignment: .leading, spacing: 9) {
                    Text(manager.registration)
                    Text("Registration gives Hadron an isolated prefix and tool-specific settings in Steam. Quit Steam before registering. First setup can download Hadron’s required Steam client files from Valve.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(manager.hasRegistration ? "Refresh Registration" : "Register Hadron") { manager.changeRegistration(remove: false) }
                            .buttonStyle(.borderedProminent).disabled(manager.busy != nil || manager.host != .notProton || (installedVersion(.hadron) == nil && manager.activeHadron == nil))
                        if manager.hasRegistration {
                            Button("Remove Registration") { removing = true }.disabled(manager.busy != nil)
                        }
                    }
                }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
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
                        Text(engine.rawValue).font(.headline)
                        Text(engine.role).foregroundStyle(.secondary)
                        let current = installedVersion(engine) ?? "Not installed"
                        let latest = manager.releases[engine]?.version ?? "Unknown"
                        Text("Installed app  \(current)     Latest  \(latest)").font(.callout.monospacedDigit())
                        if engine == .hadron {
                            if !manager.hadronBuilds.isEmpty {
                                Text("Staged releases  " + manager.hadronBuilds.map(\.version).joined(separator: ", ")).font(.callout)
                            }
                            if let error = manager.hadronStateError { Text(error).foregroundStyle(.secondary) }
                        }
                        if let error = manager.catalogErrors[engine] { Text(error).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if engine == .hadron {
                        VStack(alignment: .trailing, spacing: 6) {
                            Menu("Stage Release…") {
                                ForEach(manager.hadronReleases, id: \.tag_name) { release in
                                    Button("Hadron " + release.version) { manager.stageHadron(release) }
                                }
                            }.disabled(manager.busy != nil || manager.hadronReleases.isEmpty)
                            if manager.hasRegistration {
                                DisclosureGroup("Legacy Hadron entry") {
                                    Text(manager.activeHadron ?? "Installed Hadron app").font(.caption)
                                    Menu("Set Legacy Hadron Build…") {
                                        ForEach(manager.hadronBuilds) { build in
                                            Button(build.label) { manager.switchHadron(build.id, rollback: false) }
                                                .disabled(manager.activeHadron == build.id)
                                        }
                                    }.disabled(manager.busy != nil || manager.hadronBuilds.isEmpty || !manager.hasRegistration)
                                    if let previous = manager.previousHadron {
                                        Button("Roll Back to " + previous) { manager.switchHadron(previous, rollback: true) }
                                            .disabled(manager.busy != nil || !manager.hasRegistration)
                                    }
                                }
                            }
                        }.fixedSize()
                    } else {
                        Button("Download") { manager.download([engine]) }.disabled(manager.busy != nil || manager.releases[engine] == nil)
                    }
                }.padding(6)
            }
        }
    }

    @ViewBuilder private var prefixList: some View {
        if manager.prefixes.isEmpty { Text("Steam game prefixes appear after a Windows game first runs. Connect any external Steam library, then refresh.").foregroundStyle(.secondary) }
        ForEach(manager.prefixes) { prefix in
            GroupBox {
                HStack {
                    VStack(alignment: .leading) {
                        Text("App \(prefix.appID) · \(prefix.label)").font(.headline)
                        Text(prefix.url.path).lineLimit(2).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([files.fileExists(atPath: prefix.url.path) ? prefix.url : prefix.state.root])
                    }
                    if let phase = prefix.archivePhase {
                        let action: Manager.Recovery = phase == .archived ? .restore : .finish
                        if phase == .archived {
                            Button("Copy Switch Report") { manager.copySwitchReport(prefix) }.disabled(manager.busy != nil)
                        }
                        Button(action.rawValue + "…") { manager.recover(prefix, using: action) }.disabled(manager.busy != nil)
                    } else {
                        Button("Back Up…") { manager.backup(prefix) }.disabled(manager.busy != nil || !files.fileExists(atPath: prefix.url.path))
                        Menu("Game State") {
                            Button("Copy Switch Report") { manager.copySwitchReport(prefix) }
                            if prefix.label == "Default" {
                                if prefix.appID == HoloCureSaves.appID {
                                    Button("Share HoloCure Save with Hadron…") { manager.recover(prefix, using: .share) }
                                    Button("Stop Sharing HoloCure Save…") { manager.recover(prefix, using: .unshare) }
                                    Divider()
                                }
                                Button("Repair CrossOver FEX…") { manager.recover(prefix, using: .fex) }
                                Button("Archive Default & Start Fresh…") { manager.recover(prefix, using: .archive) }
                            }
                        }.fixedSize().disabled(manager.busy != nil)
                    }
                }.padding(5)
            }
        }
    }
}

@main struct SteamMacManager: App {
    var body: some Scene { Window("Steam Mac Manager", id: "manager") { ManagerWindow() } }
}

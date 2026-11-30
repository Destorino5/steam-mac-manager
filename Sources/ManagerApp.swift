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

@MainActor
final class Manager: ObservableObject {
    @Published var host = SteamHost.absent
    @Published var tools: [String] = []
    @Published var registration = ""
    @Published var hasRegistration = false
    @Published var busy: String?
    @Published var message: String?
    @Published var releases: [Engine: Release] = [:]
    @Published var catalogErrors: [Engine: String] = [:]
    @Published var prefixes: [GamePrefix] = []

    let support = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    var integration: Integration {
        Integration(support: support, resources: Bundle.main.resourceURL!.appendingPathComponent("adapter"),
                    steamApp: appURL("Steam"), notProtonApp: appURL("NotProton"), hadronApp: appURL("Hadron"))
    }
    var packages: URL { support.appendingPathComponent("Steam Mac Manager/Downloads") }

    func refresh() {
        let config = integration
        host = config.host
        tools = config.launches
        do {
            let state = try config.validateOwnedFiles()
            hasRegistration = state.tool || state.plugin
            registration = state.tool && state.plugin ? "Registered on disk" : hasRegistration ? "Partial registration" : "Available to register"
        } catch {
            hasRegistration = false
            registration = error.localizedDescription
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
        activity("Checking upstream releases…") {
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
            return nil
        }
    }

    func updateAvailable(_ engine: Engine) -> Bool {
        guard let latest = releases[engine], let current = installedVersion(engine) else { return false }
        return latest.version.compare(current, options: .numeric) == .orderedDescending
    }

    func download(_ engines: [Engine]) {
        let selected = engines.compactMap { e in releases[e].map { (e, $0) } }
        let root = packages
        activity("Downloading and verifying packages…") {
            var completed = [URL](), failures = [String]()
            for (engine, release) in selected {
                do { completed.append(try await release.download(engine, into: root)) }
                catch { failures.append("\(engine.rawValue) — \(error.localizedDescription)") }
            }
            if !completed.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(completed) }
            if failures.isEmpty { return nil }
            return failures.joined(separator: "\n")
        }
    }

    func requireSteamQuit() throws {
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.valvesoftware.steam" }) {
            throw ManagerError("Quit Steam with ⌘Q, then try again.")
        }
    }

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
    @State private var pane: Pane? = .status
    @State private var removing = false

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
        GroupBox("CrossOver options supplied by NotProton") {
            VStack(alignment: .leading, spacing: 4) {
                if manager.tools.isEmpty {
                    Text("Set up a supported, activated CrossOver copy in NotProton to add its variants.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(manager.tools.enumerated()), id: \.offset) { _, tool in Text(tool) }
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
                        .buttonStyle(.borderedProminent).disabled(manager.busy != nil || manager.host != .notProton || installedVersion(.hadron) == nil)
                    if manager.hasRegistration {
                        Button("Remove Registration") { removing = true }.disabled(manager.busy != nil)
                    }
                }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var catalog: some View {
        HStack {
            Button("Check for Updates") { manager.checkReleases() }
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
                        Text("Installed  \(current)     Latest  \(latest)").font(.callout.monospacedDigit())
                        if let error = manager.catalogErrors[engine] { Text(error).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button("Download") { manager.download([engine]) }.disabled(manager.busy != nil || manager.releases[engine] == nil)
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
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([prefix.url]) }
                    Button("Back Up…") { manager.backup(prefix) }.disabled(manager.busy != nil)
                }.padding(5)
            }
        }
    }
}

@main struct SteamMacManager: App {
    var body: some Scene { Window("Steam Mac Manager", id: "manager") { ManagerWindow() } }
}

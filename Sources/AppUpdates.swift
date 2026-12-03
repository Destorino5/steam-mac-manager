import AppKit
import Combine
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class AppUpdates: NSObject, ObservableObject {
    @Published private(set) var available = false
    @Published private(set) var canCheck = false
    @Published private(set) var checksAutomatically = false
    @Published private(set) var downloadsAutomatically = false
    @Published private(set) var waitingForOperation = false
    @Published private(set) var problem: String?
    @Published var includePreviews = UserDefaults.standard.bool(forKey: "SMMIncludePreviewUpdates") {
        didSet {
            UserDefaults.standard.set(includePreviews, forKey: "SMMIncludePreviewUpdates")
            #if canImport(Sparkle)
            controller?.updater.resetUpdateCycleAfterShortDelay()
            #endif
        }
    }
    var activity: () -> String? = { nil }
    private var started = false
    private let gate = UpdateInstallationGate()
    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private var observations = Set<AnyCancellable>()
    #endif

    func start() {
        guard !started else { return }
        started = true
        guard UpdatePolicy.hasSigningKey(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) else { return }
        #if canImport(Sparkle)
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        do {
            try controller.updater.start()
            available = true
            controller.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
                .sink { [weak self] in self?.canCheck = $0 }.store(in: &observations)
            controller.updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main)
                .sink { [weak self] in self?.checksAutomatically = $0 }.store(in: &observations)
            controller.updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main)
                .sink { [weak self] in self?.downloadsAutomatically = $0 }.store(in: &observations)
        } catch { problem = error.localizedDescription }
        #endif
    }

    func check() {
        #if canImport(Sparkle)
        guard available, canCheck, activity() == nil else { return }
        controller?.updater.checkForUpdates()
        #endif
    }
    func setAutomaticChecks(_ enabled: Bool) {
        #if canImport(Sparkle)
        controller?.updater.automaticallyChecksForUpdates = enabled
        #endif
    }
    func setAutomaticDownloads(_ enabled: Bool) {
        #if canImport(Sparkle)
        controller?.updater.automaticallyDownloadsUpdates = enabled
        #endif
    }
    func operationFinished() {
        guard activity() == nil else { return }
        waitingForOperation = false
        gate.resumeIfIdle(true)
    }
}

#if canImport(Sparkle)
extension AppUpdates: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UpdatePolicy.allowedChannels(previews: includePreviews)
    }
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if let operation = activity() {
            throw NSError(domain: "SteamMacManager.Updater", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Wait for the current operation to finish. " + operation])
        }
    }
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        let postponed = gate.postpone(whileBusy: activity() != nil, resume: installHandler)
        waitingForOperation = postponed
        return postponed
    }
}
#endif

@MainActor
final class ManagerApplicationDelegate: NSObject, NSApplicationDelegate {
    var activity: () -> String? = { nil }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let operation = activity() else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "An operation is still running"
        alert.informativeText = operation + " Wait for it to finish before quitting or installing an update."
        alert.addButton(withTitle: "Keep Open")
        alert.runModal()
        return .terminateCancel
    }
}

import Foundation

enum UpdatePolicy {
    static let releasesURL = URL(string: "https://github.com/Destorino5/steam-mac-manager/releases")!
    static func hasSigningKey(_ value: String?) -> Bool {
        guard let value, let key = Data(base64Encoded: value) else { return false }
        return key.count == 32
    }
    static func allowedChannels(previews: Bool) -> Set<String> { previews ? ["preview"] : [] }
    static func releaseVersion(in bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "SMMReleaseVersion") as? String ??
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
    }
}

// Retains Sparkle's continuation only while an SMM disk operation is running.
final class UpdateInstallationGate {
    private var pending: (() -> Void)?
    var isWaiting: Bool { pending != nil }
    func postpone(whileBusy busy: Bool, resume: @escaping () -> Void) -> Bool {
        guard busy else { return false }
        pending = resume
        return true
    }
    func resumeIfIdle(_ idle: Bool) {
        guard idle, let resume = pending else { return }
        pending = nil
        resume()
    }
}

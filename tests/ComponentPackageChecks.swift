import Foundation

@main struct ComponentPackageChecks {
    static func main() throws {
        let inputs = CommandLine.arguments
        let support = URL(fileURLWithPath: inputs[1]), fixtures = URL(fileURLWithPath: inputs[2])
        let original = URL(fileURLWithPath: inputs[3])
        let fm = FileManager.default, launcher = NotProtonComponents.launcher(in: support)
        func expect(_ ok: Bool, _ detail: String) throws {
            if !ok { throw CrossOverImporter.failure(detail) }
        }
        func refuses(_ action: () throws -> Void) -> Bool {
            do { try action(); return false } catch { return true }
        }
        func apply(_ version: String, _ file: URL) throws -> NotProtonComponents {
            let release = NotProtonComponents(version: version, digest: try Digest.sha256(of: file))!
            try CrossOverImporter.select(release, from: file, in: support)
            return release
        }
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let foreign = support.appending(path: "notproton/fonts/liberation-fonts/LICENSE")
        try fm.createDirectory(at: foreign.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("user copy".utf8).write(to: foreign)
        let baseline = try apply("1.3.3", original)
        try expect(baseline == .baseline, "Wrong official baseline.")
        let next = try apply("1.3.4", fixtures.appending(path: "compatible.zip"))
        let payload = try CrossOverImporter.selectedPayload(in: support)
        try expect(try String(contentsOf: payload.appending(path: "fonts/liberation-fonts/LICENSE"), encoding: .utf8).contains("updated auxiliary"), "Updated auxiliary file was not selected.")
        let script = try String(contentsOf: launcher, encoding: .utf8)
        try expect(script.contains("new upstream game launcher") && script.contains("$smm_payload/overlay-shim.dylib") && script.contains(next.digest), "Updated game launcher was not selected.")
        try expect(script.contains(NotProtonComponents.runtime + "/bridge") && script.contains(NotProtonComponents.priorRuntime + "/bridge") && script.contains("$smm_bridge/wine/$np_build") &&
            script.contains("$smm_payload/ownlaunch") && script.contains("$smm_payload/plugin-host.dylib"),
            "The new launcher did not isolate the 1.3.3 runtime.")
        let arm = SupportedRunners.build(id: "27.0.0.41531-fex")!
        let x86 = SupportedRunners.build(id: "27.0.0.41531")!
        let old = SupportedRunners.build(id: "27.0.0.41428-fex")!
        let tools = SupportedRunners.tools(for: [arm, x86], fexAvailable: true)
        try expect(arm.releaseVersion == "20261223" && x86.releaseVersion == arm.releaseVersion &&
            tools.map(\.name) == ["notproton-fex-41531", "notproton-fex-rosetta-41531", "notproton-preview-41531"],
            "Missing December 23 translator.")
        try expect(CrossOverImporter.priorBuild(arm) == nil && CrossOverImporter.priorBuild(x86) == nil &&
            CrossOverImporter.priorBuild(old)?.patchedNtdll[.aarch64Windows] == "252a0140c48da92d6773159a545736618988a66600868103e5f862da814cd701",
            "Prior runtime selection admitted a new build or lost December 11.")
        var env = ProcessInfo.processInfo.environment
        env["STEAM_COMPAT_DATA_PATH"] = "/test folder/pfx"
        try expect(try Shell.check("/bin/sh", [launcher.path, "getcompatpath"], environment: env).trimmingCharacters(in: .newlines) == "/test folder/pfx", "The selected script did not execute the Steam verb.")
        try expect(refuses { _ = try apply("1.3.5", fixtures.appending(path: "bridge-change.zip")) }, "A changed bridge was accepted.")
        try expect(refuses { _ = try apply("1.4.0", fixtures.appending(path: "launcher-change.zip")) }, "A changed launcher interface was accepted.")
        try expect(refuses { try CrossOverImporter.select(NotProtonComponents(version: "1.4.1", digest: baseline.digest)!, from: fixtures.appending(path: "compatible.zip"), in: support) }, "A mismatched package digest was accepted.")
        try expect(refuses { _ = try apply("1.3.3", original) }, "A downgrade was accepted.")
        try expect(NotProtonComponents.selected(in: support) == next && (try String(contentsOf: launcher, encoding: .utf8)) == script, "A failed update displaced the active launcher.")
        try expect(try String(contentsOf: foreign, encoding: .utf8) == "user copy", "Updating SMM changed a stock file.")
        let cachedFile = payload.appending(path: "appinfo")
        try Data("changed".utf8).write(to: cachedFile, options: .atomic)
        try expect(refuses { _ = try CrossOverImporter.selectedPayload(in: support) }, "A damaged selection passed offline verification.")
        _ = try apply("1.3.4", fixtures.appending(path: "compatible.zip"))
        _ = try CrossOverImporter.selectedPayload(in: support)
        print("PASS official baseline, newer launcher and data, actual Steam verb, incompatible updates, downgrade, digest mismatch, stock independence and offline cache repair")
    }
}

import Foundation

func checkNotProtonUpdates() async throws {
    func release(_ version: String, _ byte: String) -> Release {
        Release(tag_name: "v" + version, assets: [.init(name: "NotProton.zip", browser_download_url: URL(string: "https://github.com/NotProtonNot/NotProton/releases/download/v" + version + "/NotProton.zip")!, digest: "sha256:" + String(repeating: byte, count: 64))])
    }
    let base = Release.crossOverComponents, middle = release("1.3.2", "b"), newest = release("1.3.3", "f")
    var tried = [String]()
    let result = try await NotProtonUpdates.resolve(latest: newest, lookupError: nil, current: .baseline, history: { [newest, middle, base] }) { candidate in
        tried.append(candidate.version)
        if candidate.version == newest.version { throw ManagerError("changed native bridge") }
        return candidate.componentID!
    }
    try check(result.release == middle.componentID && result.note?.contains("1.3.3") == true && tried == ["1.3.3", "1.3.2"], "newest compatible version and visible rejected version")
    let previous = NotProtonComponents(version: "1.2.9", digest: String(repeating: "a", count: 64))
    let upgrade = try await NotProtonUpdates.resolve(latest: nil, lookupError: "offline", current: previous, history: { [] }) { candidate in
        try check(candidate.componentID == .baseline, "0.2.0 package cannot satisfy the new importer")
        return candidate.componentID!
    }
    try check(upgrade.release == .baseline, "upgrade to new importer baseline")
    let offline = try await NotProtonUpdates.resolve(latest: nil, lookupError: "offline", current: middle.componentID, history: { [] }) { $0.componentID! }
    try check(offline.release == middle.componentID && offline.note?.contains("offline") == true, "offline keeps previously selected release")
    let retag = release("1.3.2", "e")
    let result2 = try await NotProtonUpdates.resolve(latest: retag, lookupError: nil, current: middle.componentID, history: { [] }) { candidate in
        try check(candidate.componentID == middle.componentID, "unexpected same-version replacement was attempted")
        return candidate.componentID!
    }
    try check(result2.release == middle.componentID && result2.note?.contains("digest") == true, "retag cannot replace current package")
    let fresh = try await NotProtonUpdates.resolve(latest: newest, lookupError: nil, current: nil, history: { [] }) { candidate in
        guard candidate.version == base.version else { throw ManagerError("changed") }
        return candidate.componentID!
    }
    try check(fresh.release == .baseline && fresh.note != nil, "first install falls back to known baseline")
    let good = try await NotProtonUpdates.resolve(latest: newest, lookupError: nil, current: middle.componentID, history: { throw ManagerError("unexpected history fetch") }) { $0.componentID! }
    try check(good.release == newest.componentID && good.note == nil, "valid newest release preferred immediately")
    print("PASS stable component selection, intermediate fallback, verified offline release, first use and retag")
}

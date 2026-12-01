import Darwin
import Foundation

struct HadronDiskImage {
    // A nil destination lets Disk Arbitration choose a free volume mount point.
    var attach: (URL, URL?) throws -> Void = HadronDiskImage.attachReadOnly

    static func attachReadOnly(_ image: URL, at mount: URL?) throws {
        if #available(macOS 27, *) {
            var args = ["image", "attach", "--readOnly", "--mountOptions", "nobrowse"]
            if let mount { args += ["--mountPoint", mount.path] }
            try runProcess("/usr/sbin/diskutil", args + [image.path], environment: ["LC_ALL": "C"])
        } else {
            var args = ["attach", "-readonly", "-nobrowse", "-noautoopen"]
            if let mount { args += ["-mountpoint", mount.path] }
            try runProcess("/usr/bin/hdiutil", args + [image.path], environment: ["LC_ALL": "C"])
        }
    }

    static func eject(_ mount: URL) throws {
        if #available(macOS 27, *) {
            try runProcess("/usr/sbin/diskutil", ["eject", mount.path], environment: ["LC_ALL": "C"])
        } else {
            try runProcess("/usr/bin/hdiutil", ["detach", mount.path], environment: ["LC_ALL": "C"])
        }
    }

    private static func isBusy(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return ["resource busy", "device busy", "device is busy", "resource temporarily unavailable",
                "couldn't unmount", "dissented"].contains(where: text.contains)
    }

    // The published image must be the backing file for a real, read-only volume.
    // Labels such as /Volumes/Hadron can belong to different releases.
    private static func mountedRoot(_ url: URL) -> Bool {
        var volume = stat(), parent = stat()
        return lstat(url.path, &volume) == 0 && volume.st_mode & S_IFMT == S_IFDIR &&
            stat(url.deletingLastPathComponent().path, &parent) == 0 && volume.st_dev != parent.st_dev
    }

    private static func readOnly(_ url: URL) -> Bool {
        mountedRoot(url) && (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }

    static func mountedVolume(for image: URL, at expected: URL? = nil) -> URL? {
        // Keep diagnostics off stdout. Some macOS versions also print a deprecation notice.
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["info", "-plist"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let inventory = (try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String: Any],
              let images = inventory["images"] as? [[String: Any]] else { return nil }
        var imageInfo = stat()
        guard stat(image.path, &imageInfo) == 0 else { return nil }
        for entry in images {
            guard let path = entry["image-path"] as? String, path.hasPrefix("/"),
                  (entry["shadow-path"] as? String ?? "").isEmpty,
                  let entities = entry["system-entities"] as? [[String: Any]] else { continue }
            var backing = stat()
            guard stat(path, &backing) == 0, imageInfo.st_dev == backing.st_dev, imageInfo.st_ino == backing.st_ino else { continue }
            for entity in entities {
                guard let point = entity["mount-point"] as? String, point.hasPrefix("/") else { continue }
                let mount = URL(fileURLWithPath: point, isDirectory: true)
                if let expected, mount.resolvingSymlinksInPath().path != expected.resolvingSymlinksInPath().path { continue }
                if readOnly(mount) { return mount }
            }
        }
        return nil
    }

    private static func ejectOwned(_ mount: URL, device: dev_t) throws {
        func stillOurs() -> Bool {
            var current = stat()
            return lstat(mount.path, &current) == 0 && current.st_dev == device && mountedRoot(mount)
        }
        for delay in [0.0, 0.4, 1.0] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            if !stillOurs() { return }
            do { try eject(mount); return }
            catch {
                if !stillOurs() { return }
                if !isBusy(error) || delay == 1.0 { throw error }
            }
        }
    }

    private func useOwned<T>(_ mount: URL, _ stage: (URL) throws -> T) throws -> T {
        var info = stat()
        guard lstat(mount.path, &info) == 0, Self.readOnly(mount) else { throw ManagerError("The release volume was unmounted before staging.") }
        let result = Result { try stage(mount) }
        do { try Self.ejectOwned(mount, device: info.st_dev) }
        catch {
            switch result {
            case .success:
                throw ManagerError("The release is staged. macOS kept its temporary disk image mounted at \(mount.path). You can activate the staged build after quitting Steam.")
            case .failure(let stageError):
                throw ManagerError("\(stageError.localizedDescription)\nmacOS also kept the temporary image mounted at \(mount.path).")
            }
        }
        return try result.get()
    }

    // A process that quits inside the attach command cannot run defer. Derive this
    // directory from the verified release so the next process can find its own mount.
    private static func privateDirectory(_ work: URL) throws {
        if try DefaultState.type(work) == nil {
            do { try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
            catch { guard try DefaultState.type(work) == .typeDirectory else { throw error } }
        }
        var info = stat()
        guard lstat(work.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw ManagerError("The private release staging directory is occupied.")
        }
    }

    func stage(_ image: URL, digest: String, using stage: (URL) throws -> HadronBuild) throws -> HadronBuild {
        try withVolume(image, digest: digest, using: stage)
    }

    func withVolume<T>(_ image: URL, digest: String, using stage: (URL) throws -> T) throws -> T {
        guard try DefaultState.type(image) == .typeRegular, try Release.digest(image) == digest else {
            throw ManagerError("The disk image failed its upstream SHA-256 check.")
        }
        let work = image.deletingLastPathComponent().appendingPathComponent(".smm-mount-" + String(digest.dropFirst(7)), isDirectory: true)
        try Self.privateDirectory(work)
        let fd = open(work.appendingPathComponent("stage.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw ManagerError("Could not open the release staging lock.") }
        defer { close(fd) }
        var lock = stat()
        guard fstat(fd, &lock) == 0, lock.st_mode & S_IFMT == S_IFREG else { throw ManagerError("The release staging lock is occupied.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ManagerError("Another manager is already staging this release. Try again when it finishes.") }

        let mount = work.appendingPathComponent("volume", isDirectory: true)
        if try DefaultState.type(mount) == nil { try files.createDirectory(at: mount, withIntermediateDirectories: false) }
        guard try DefaultState.type(mount) == .typeDirectory else { throw ManagerError("The release mount point is occupied.") }
        let copy = work.appendingPathComponent("retry.dmg")
        let partial = work.appendingPathComponent("copying.dmg")
        if let type = try DefaultState.type(partial) {
            guard type == .typeRegular else { throw ManagerError("The release temporary copy path is occupied.") }
            try files.removeItem(at: partial)
        }
        defer { _ = unlink(partial.path) }

        // Clean up a verified fallback once it is no longer attached. The directory
        // and lock inode stay in place for concurrent callers and future retries.
        var keepCopy = false
        defer { if !keepCopy { _ = unlink(copy.path) } }
        if let type = try DefaultState.type(copy) {
            keepCopy = true
            guard type == .typeRegular, try Release.digest(copy) == digest else {
                throw ManagerError("The saved retry image failed verification. Its location is \(copy.path).")
            }
            keepCopy = false
            if let own = Self.mountedVolume(for: copy) {
                defer { keepCopy = Self.mountedRoot(own) }
                return try useOwned(own, stage)
            }
        }

        func reuseOriginal() throws -> T? {
            if Self.mountedRoot(mount), let own = Self.mountedVolume(for: image, at: mount) {
                return try useOwned(own, stage)
            }
            if let external = Self.mountedVolume(for: image) { return try stage(external) }
            return nil
        }
        if let result = try reuseOriginal() { return result }

        var lastError: Error?
        if !Self.mountedRoot(mount) {
            do { try attach(image, mount) } catch { lastError = error }
            if let result = try reuseOriginal() { return result }
            if let error = lastError, !Self.isBusy(error) { throw error }
        }

        // Use a fresh inode and a system-selected mount point, preserving the cache.
        // Publish a complete private copy atomically so a quit during copying is recoverable.
        if try DefaultState.type(copy) == nil {
            try files.copyItem(at: image, to: partial)
            guard try Release.digest(partial) == digest else { throw ManagerError("The temporary copy of the release image failed its SHA-256 check.") }
            try DefaultState.move(partial, to: copy)
        }
        for delay in [0.3, 1.0] {
            Thread.sleep(forTimeInterval: delay)
            if let result = try reuseOriginal() { return result }
            do { try attach(copy, nil); lastError = nil } catch { lastError = error }
            // Disk Arbitration and the inventory need not become visible together.
            for wait in [0.0, 0.2, 0.6] {
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                if let own = Self.mountedVolume(for: copy) {
                    defer { keepCopy = Self.mountedRoot(own) }
                    return try useOwned(own, stage)
                }
            }
            if let error = lastError, !Self.isBusy(error) { throw error }
            if lastError == nil {
                keepCopy = true
                throw ManagerError("macOS attached the private release image but its read-only volume is still unavailable. Try Stage Release again to resume.")
            }
        }
        throw ManagerError("macOS still reports that \(image.lastPathComponent) is busy after retrying a private copy. The verified download is cached. Close any Finder preview or installer using this image, then choose Stage Release again.\n\(lastError?.localizedDescription ?? "")")
    }
}

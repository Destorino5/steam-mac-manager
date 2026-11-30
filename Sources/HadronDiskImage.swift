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

    static func mountedVolume(for image: URL) -> URL? {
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
        var expected = stat()
        guard stat(image.path, &expected) == 0 else { return nil }
        for entry in images {
            guard let path = entry["image-path"] as? String, path.hasPrefix("/"),
                  (entry["shadow-path"] as? String ?? "").isEmpty,
                  let entities = entry["system-entities"] as? [[String: Any]] else { continue }
            var backing = stat()
            guard stat(path, &backing) == 0, expected.st_dev == backing.st_dev, expected.st_ino == backing.st_ino else { continue }
            for entity in entities {
                guard let point = entity["mount-point"] as? String, point.hasPrefix("/") else { continue }
                let mount = URL(fileURLWithPath: point, isDirectory: true)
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

    private func useOwned(_ mount: URL, _ stage: (URL) throws -> HadronBuild) throws -> HadronBuild {
        var info = stat()
        guard lstat(mount.path, &info) == 0, Self.readOnly(mount) else { throw ManagerError("The Hadron volume was unmounted before staging.") }
        let result = Result { try stage(mount) }
        do { try Self.ejectOwned(mount, device: info.st_dev) }
        catch {
            switch result {
            case .success(let build):
                throw ManagerError("Hadron \(build.label) is staged. macOS kept its temporary disk image mounted at \(mount.path). You can activate the staged build after quitting Steam.")
            case .failure(let stageError):
                throw ManagerError("\(stageError.localizedDescription)\nmacOS also kept the temporary image mounted at \(mount.path).")
            }
        }
        return try result.get()
    }

    func stage(_ image: URL, digest: String, using stage: (URL) throws -> HadronBuild) throws -> HadronBuild {
        guard try DefaultState.type(image) == .typeRegular, try Release.digest(image) == digest else {
            throw ManagerError("The Hadron disk image failed its upstream SHA-256 check.")
        }
        if let external = Self.mountedVolume(for: image) { return try stage(external) }

        let work = files.temporaryDirectory.appendingPathComponent("smm-hadron-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let mount = work.appendingPathComponent("volume", isDirectory: true)
        defer { _ = rmdir(mount.path); _ = rmdir(work.path) }
        try files.createDirectory(at: mount, withIntermediateDirectories: false)

        var attachError: Error?
        do { try attach(image, mount) } catch { attachError = error }
        // Disk Arbitration can complete the mount even when its caller reports a conflict.
        if Self.readOnly(mount) { return try useOwned(mount, stage) }
        if let external = Self.mountedVolume(for: image) { return try stage(external) }
        if let error = attachError, !Self.isBusy(error) { throw error }

        // A fresh inode avoids a lock on the cached file. Let macOS pick the second
        // mount point so an occupied volume name or requested mount path can also recover.
        let copy = work.appendingPathComponent(image.lastPathComponent)
        try files.copyItem(at: image, to: copy)
        var keepCopy = false
        defer { if !keepCopy { _ = unlink(copy.path) } }
        guard try DefaultState.type(copy) == .typeRegular, try Release.digest(copy) == digest else {
            throw ManagerError("The temporary copy of the Hadron image failed its SHA-256 check.")
        }
        var lastError = attachError
        for delay in [0.3, 1.0] {
            Thread.sleep(forTimeInterval: delay)
            if let external = Self.mountedVolume(for: image) { return try stage(external) }
            do { try attach(copy, nil); lastError = nil }
            catch { lastError = error }
            // Only this operation knows the private copy's path. Never eject a
            // volume discovered by its label or one backed by the original download.
            if let own = Self.mountedVolume(for: copy) {
                defer { keepCopy = Self.mountedRoot(own) }
                return try useOwned(own, stage)
            }
            if let error = lastError, !Self.isBusy(error) { throw error }
            if lastError == nil {
                keepCopy = true
                throw ManagerError("macOS attached a private copy of \(image.lastPathComponent) but its read-only volume could not be identified. The verified download is available for another attempt.")
            }
        }
        throw ManagerError("macOS still reports that \(image.lastPathComponent) is busy after retrying a private copy. The verified download is cached. Close any Finder preview or installer using this image, then choose Stage Release again.\n\(lastError?.localizedDescription ?? "")")
    }
}

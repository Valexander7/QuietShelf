import AppKit
import Darwin
import CryptoKit

extension AppVersion {
    /// The first three public disk images predate update signing. Only the
    /// installer can initiate migration. Bind the exact published executable
    /// to the incoming key for this one exchange. No source build qualifies.
    static func forReplacement(at app: URL, incomingKey: Data) throws -> AppVersion {
        if let version = try? AppVersion(at: app) { return version }
        let legacy = [
            "1.5.1/9":  "ea8c8d9331d587775454ca43d2398d417e3ac3d916c3ac3e75df17c7dc381313",
            "1.5.2/10": "5ad574aa2df5020714e70e687db4e2bdc131f66f807cfe0d11d1ff9ae137dcfb",
            "1.5.3/12": "e258cc4b693a2a730af7ff229777312ea8c0392974d9a5513914b77cc26f21e3"
        ]
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard var info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == InstallPlan.identifier, info[Release.keyName] == nil,
              let version = info["CFBundleShortVersionString"] as? String, let build = info["CFBundleVersion"] as? String,
              let digest = legacy[version + "/" + build] else { throw UpdateProblem.untrusted }
        let binary = try Data(contentsOf: app.appendingPathComponent("Contents/MacOS/QuietShelf"), options: .mappedIfSafe)
        guard SHA256.hash(data: binary).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw UpdateProblem.untrusted }
        info[Release.keyName] = incomingKey.base64EncodedString()
        return try AppVersion(info)
    }
}

/// One writable per-user installation. Never escalate, mount a disk image,
/// change system settings, remove quarantine, or run a downloaded script.
struct UpdateInstall {
    let home: URL
    let installed: URL
    let current: AppVersion

    private var applications: URL { home.appendingPathComponent("Applications", isDirectory: true) }
    private var support: URL { home.appendingPathComponent("Library/Application Support/QuietShelf", isDirectory: true) }
    private var previous: URL { support.appendingPathComponent("Previous.backup", isDirectory: true) }
    private var files: FileManager { .default }
    private var plan: InstallPlan { InstallPlan(source: installed, applications: applications) }

    struct Stage {
        let directory: URL
        let candidate: URL
        let oldID: UInt64
        let newID: UInt64
    }

    private func identity(_ url: URL) throws -> UInt64 {
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        else { throw UpdateProblem.location }
        return inode.uint64Value
    }

    func verifyLocation() throws {
        guard installed.standardizedFileURL.path == plan.destination.standardizedFileURL.path,
              installed.resolvingSymlinksInPath().path == plan.destination.standardizedFileURL.path,
              files.isWritableFile(atPath: applications.path) else { throw UpdateProblem.location }
        _ = try identity(applications)
        _ = try identity(installed)
        guard try AppVersion.forReplacement(at: installed, incomingKey: current.key) == current else { throw UpdateProblem.changed }
    }

    // Called off the main thread. Extraction starts only after verification.
    func stage(_ archive: Data, for release: Release) throws -> Stage {
        guard release.identifier == current.identifier, try release.isNewer(than: current)
        else { throw UpdateProblem.changed }
        try release.verifyArchive(archive)
        return try prepare { directory, candidate in
            let zip = directory.appendingPathComponent("QuietShelf.zip")
            try archive.write(to: zip, options: .withoutOverwriting)
            let unpack = Process()
            unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unpack.arguments = ["-x", "-k", zip.path, directory.path]
            unpack.standardInput = FileHandle.nullDevice
            unpack.standardOutput = FileHandle.nullDevice
            unpack.standardError = FileHandle.nullDevice
            try unpack.run()
            unpack.waitUntilExit()
            guard unpack.terminationStatus == 0 else { throw UpdateProblem.untrusted }
            try files.removeItem(at: zip)
            let next = try AppVersion(at: candidate)
            guard next.matches(release), next.key == current.key else { throw UpdateProblem.untrusted }
        }
    }

    /// Copy an already verified local installer payload, never a remote path.
    func stageBundled(_ source: URL) throws -> Stage {
        try prepare { _, candidate in
            try files.copyItem(at: source, to: candidate)
            let next = try AppVersion(at: candidate)
            guard next.identifier == current.identifier, next.key == current.key,
                  next.build > current.build, next.version.compare(current.version, options: .numeric) == .orderedDescending,
                  files.contentsEqual(atPath: source.path, andPath: candidate.path)
            else { throw UpdateProblem.untrusted }
        }
    }

    private func prepare(write: (URL, URL) throws -> Void) throws -> Stage {
        try verifyLocation()
        try plan.validate(installed, expectedIdentifier: current.identifier)
        let oldID = try identity(installed)
        guard support.resolvingSymlinksInPath().standardizedFileURL.path == support.standardizedFileURL.path
        else { throw UpdateProblem.location }
        let restricted: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try files.createDirectory(at: support, withIntermediateDirectories: true, attributes: restricted)
        _ = try identity(support)
        let directory = support.appendingPathComponent("Update-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: restricted)
        do {
            let candidate = directory.appendingPathComponent("QuietShelf.app", isDirectory: true)
            try write(directory, candidate)
            let newID = try identity(candidate)
            try plan.validate(candidate, expectedIdentifier: current.identifier)
            return Stage(directory: directory, candidate: candidate, oldID: oldID, newID: newID)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    func discard(_ stage: Stage) {
        // Never remove the old app after an exchange, even on a failed rollback.
        guard (try? identity(stage.candidate)) == stage.newID else { return }
        try? files.removeItem(at: stage.directory)
    }

    private func exchange(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func savePrevious(_ stage: Stage) {
        guard (try? identity(stage.candidate)) == stage.oldID else { return }
        // Only rotate a known, older QuietShelf backup. If it was changed or
        // moved, leave the old version in its private recovery directory.
        if (try? identity(previous)) != nil {
            guard let old = try? AppVersion.forReplacement(at: previous, incomingKey: current.key), old.identifier == current.identifier,
                  old.key == current.key, old.build < current.build,
                  (try? plan.validate(previous, expectedIdentifier: current.identifier)) != nil,
                  (try? exchange(previous, stage.candidate)) != nil else { return }
        } else {
            guard renamex_np(stage.candidate.path, previous.path, UInt32(RENAME_EXCL)) == 0 else { return }
        }
        try? files.removeItem(at: stage.directory)
    }

    /// macOS starts the new app while the original is still alive. Only retire
    /// this process after the replacement finishes launching at the right path.
    @MainActor
    func commit(_ stage: Stage, launch: (URL) async throws -> Void) async throws {
        defer { discard(stage) }
        try verifyLocation()
        guard try identity(installed) == stage.oldID, try identity(stage.candidate) == stage.newID
        else { throw UpdateProblem.changed }
        try plan.validate(stage.candidate, expectedIdentifier: current.identifier)
        try exchange(installed, stage.candidate)
        do {
            try await launch(installed)
        } catch {
            guard (try? identity(installed)) == stage.newID, (try? identity(stage.candidate)) == stage.oldID,
                  (try? exchange(installed, stage.candidate)) != nil else { throw UpdateProblem.recovery }
            throw UpdateProblem.launch
        }
        savePrevious(stage)
    }
}

@MainActor
enum UpdateHandoff {
    static let argument = "--update-from"

    static func canStart(_ others: [NSRunningApplication], arguments: [String] = CommandLine.arguments) -> Bool {
        let running = others.filter { !$0.isTerminated && $0.processIdentifier != getpid() }
        if running.isEmpty { return true }
        guard running.count == 1, let index = arguments.firstIndex(of: argument),
              arguments.indices.contains(index + 1), let pid = Int32(arguments[index + 1]),
              pid > 1, running[0].processIdentifier == pid else { return false }
        return true
    }

    static func open(_ url: URL, identifier: String, replacing oldPID: pid_t = getpid()) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        configuration.promptsUserIfNeeded = false
        configuration.arguments = [argument, String(oldPID)]
        let application = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        guard application.processIdentifier != getpid(), application.bundleIdentifier == identifier,
              application.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path
        else { throw UpdateProblem.launch }
        for _ in 0..<100 {
            if application.isTerminated { throw UpdateProblem.launch }
            if application.isFinishedLaunching {
                try await Task.sleep(nanoseconds: 500_000_000)
                guard !application.isTerminated else { throw UpdateProblem.launch }
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        // This is the instance we just launched, never another running app.
        application.terminate()
        throw UpdateProblem.launch
    }
}

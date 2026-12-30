import Foundation
import Security
import Darwin

/// Installs only the app bundled in this release. No admin rights, scripts or downloads.
struct InstallPlan {
    static let identifier = "org.quietshelf.launcher"
    let source: URL
    let applications: URL
    var destination: URL { applications.appendingPathComponent("QuietShelf.app", isDirectory: true) }

    enum Action: Equatable {
        case install, open, update(AppVersion)

        var launchArguments: [String] {
            self == .install ? ["--welcome", "--quiet-dock"] : ["--welcome"]
        }
    }
    enum Problem: LocalizedError {
        case invalid, occupied, folder, changed
        var errorDescription: String? {
            switch self {
            case .invalid: return "This copy of QuietShelf is incomplete or damaged. Download it again from the project’s GitHub releases."
            case .occupied: return "There’s already a different item named QuietShelf in your Applications folder. Nothing was replaced. If you’re upgrading, restore the Apple Dock and quit the old copy before moving it aside."
            case .folder: return "Your Applications folder isn’t a regular folder. Check it in Finder before trying again."
            case .changed: return "The destination changed during setup. Try opening the installer again."
            }
        }
    }

    private let files = FileManager.default

    private func kind(_ url: URL) throws -> FileAttributeType? {
        do {
            return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile {
            return nil
        }
    }

    // Verify bundle integrity for both architectures. An ad hoc signature does
    // not establish publisher identity or Apple notarization.
    func validate(_ url: URL, expectedIdentifier: String = InstallPlan.identifier) throws {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard try kind(url) == .typeDirectory,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == expectedIdentifier,
              info["CFBundleExecutable"] as? String == "QuietShelf",
              files.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/QuietShelf").path),
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw Problem.invalid }
    }

    func action() throws -> Action {
        try validate(source)
        if let type = try kind(applications), type != .typeDirectory { throw Problem.folder }
        guard let type = try kind(destination) else { return .install }
        guard type == .typeDirectory else { throw Problem.occupied }
        if files.contentsEqual(atPath: source.path, andPath: destination.path) {
            try validate(destination)
            return .open
        }
        guard let incoming = try? AppVersion(at: source),
              (try? validate(destination)) != nil,
              let old = try? AppVersion.forReplacement(at: destination, incomingKey: incoming.key),
              old.key == incoming.key, incoming.build > old.build,
              incoming.version.compare(old.version, options: .numeric) == .orderedDescending
        else { throw Problem.occupied }
        return .update(old)
    }

    func prepareUpdate(_ approved: Action) throws -> (UpdateInstall, UpdateInstall.Stage) {
        guard case .update(let old) = approved, try action() == approved else { throw Problem.changed }
        let install = UpdateInstall(home: applications.deletingLastPathComponent(), installed: destination, current: old)
        return (install, try install.stageBundled(source))
    }

    /// Recheck after consent, stage on the destination volume and publish in
    /// one non-overwriting rename. Never run a partial copy or a different app.
    func perform(_ approved: Action) throws -> URL {
        guard try action() == approved else { throw Problem.changed }
        if approved == .open { return destination }
        guard approved == .install else { throw Problem.changed }
        if try kind(applications) == nil {
            try files.createDirectory(at: applications, withIntermediateDirectories: false)
        }
        guard try kind(applications) == .typeDirectory else { throw Problem.folder }
        let work = applications.appendingPathComponent(".QuietShelf-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        let staged = work.appendingPathComponent("QuietShelf.app", isDirectory: true)
        try files.copyItem(at: source, to: staged)
        try validate(staged)
        guard files.contentsEqual(atPath: source.path, andPath: staged.path) else { throw Problem.invalid }
        guard renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw Problem.occupied }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return destination
    }
}

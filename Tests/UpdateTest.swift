import AppKit
import CryptoKit

/// An offline, per-run identity and disposable home exercise the production
/// updater. The test app has no windows, login item, Dock access or Keychain.
@main
@MainActor
final class UpdateTest: NSObject, NSApplicationDelegate {
    static let files = FileManager.default
    static let installPath = "Applications/QuietShelf.app"
    static let binary = "Contents/MacOS/QuietShelf"
    static var home: URL { Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent() }
    var manager: UpdateManager?

    static func command(_ executable: String, _ args: [String]) throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: executable)
        child.arguments = args
        try child.run()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0, "Failed: \(executable)")
    }

    static func expectFailure(_ operation: () throws -> Void) {
        do { try operation(); fatalError("Expected refusal") } catch {}
    }

    static func makeApp(_ url: URL, id: String, build: Int, key: Data) throws -> AppVersion {
        let executable = url.appendingPathComponent(binary)
        try files.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: Bundle.main.executableURL!, to: executable)
        let info: [String: Any] = [
            "CFBundleIdentifier": id, "CFBundleName": "QuietShelf Update Test", "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "QuietShelf", "CFBundleVersion": String(build),
            "CFBundleShortVersionString": "1.0.\(build)", "LSMinimumSystemVersion": "14.0",
            "NSPrincipalClass": "NSApplication", "LSUIElement": true,
            Release.keyName: key.base64EncodedString()
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        try command("/usr/bin/codesign", ["--force", "--sign", "-", "--options", "runtime", url.path])
        return try AppVersion(at: url)
    }

    static func runTests() throws {
        let root = files.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("QuietShelf update \(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation
        let id = "org.quietshelf.update-test.t\(UUID().uuidString)"
        let installed = root.appendingPathComponent(installPath)
        let current = try makeApp(installed, id: id, build: 1, key: publicKey)
        let candidate = root.appendingPathComponent("Upload/QuietShelf.app")
        let next = try makeApp(candidate, id: id, build: 2, key: publicKey)
        let archive = root.appendingPathComponent("test.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-X", "-q", "-r", archive.path, candidate.lastPathComponent]
        zip.currentDirectoryURL = candidate.deletingLastPathComponent()
        try zip.run()
        zip.waitUntilExit()
        precondition(zip.terminationStatus == 0)
        let bytes = try Data(contentsOf: archive)
        let data = try ReleaseSigner.makeFeed(app: next, archive: bytes, key: key)
        try data.write(to: root.appendingPathComponent(Release.feedName))
        let release = try Release.authenticated(data, key: publicKey, identifier: id)
        let newer = try release.isNewer(than: current)
        let same = try release.isNewer(than: next)
        precondition(newer && !same && release.download.absoluteString.hasSuffix("/v1.0.2/QuietShelf-1.0.2.zip"))
        let oldData = try ReleaseSigner.makeFeed(app: current, archive: bytes, key: key)
        let oldRelease = try Release.authenticated(oldData, key: publicKey, identifier: id)
        let downgrade = try oldRelease.isNewer(than: next)
        precondition(!downgrade)
        var envelope = try JSONDecoder().decode(Release.Envelope.self, from: data)
        var payload = envelope.payload
        payload[0] ^= 1
        envelope = Release.Envelope(payload: payload, signature: envelope.signature)
        let tampered = try JSONEncoder().encode(envelope)
        expectFailure { _ = try Release.authenticated(tampered, key: publicKey, identifier: id) }
        expectFailure { _ = try Release.authenticated(data, key: publicKey, identifier: "another.app") }
        expectFailure { _ = try Release.authenticated(data, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation, identifier: id) }
        expectFailure { _ = try Release.authenticated(Data(count: Release.maxFeed + 1), key: publicKey, identifier: id) }
        expectFailure { _ = try ReleaseSigner.makeFeed(app: next, archive: bytes, key: Curve25519.Signing.PrivateKey()) }
        var corrupt = bytes
        corrupt[0] ^= 1
        expectFailure { try release.verifyArchive(corrupt) }
        expectFailure { try release.verifyArchive(bytes.dropLast()) }
        precondition(Release.components("1.2.3/../../other") == nil)
        precondition(GitHub.permits(Release.feed) && GitHub.permits(release.download))
        precondition(GitHub.permits(URL(string: "https://release-assets.githubusercontent.com/test")))
        for url in ["http://github.com/Valexander7/QuietShelf/releases/latest", "https://github.com/other/project",
                    "https://github.com.evil.example/", "https://user@objects.githubusercontent.com/asset",
                    "https://objects.githubusercontent.com:3000/asset"] {
            precondition(!GitHub.permits(URL(string: url)))
        }
        let wrong = UpdateInstall(home: root, installed: candidate, current: next)
        expectFailure { try wrong.verifyLocation() }
        let sentinel = Data("saved favorites".utf8)
        try sentinel.write(to: root.appendingPathComponent("favorites"))
        try command(installed.appendingPathComponent(binary).path, ["--run-update-test"])
        let live = try AppVersion(at: installed)
        let saved = try AppVersion(at: root.appendingPathComponent("Library/Application Support/QuietShelf/Previous.backup"))
        let savedPrefs = try Data(contentsOf: root.appendingPathComponent("favorites"))
        precondition(live == next && saved == current && savedPrefs == sentinel)
        for _ in 0..<80 {
            if files.fileExists(atPath: root.appendingPathComponent("handoff-complete").path) { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        precondition(files.fileExists(atPath: root.appendingPathComponent("handoff-complete").path))
        print("Update OK. Isolated app upgraded, relaunched and retained the previous version. Signed metadata, corrupt downloads, rollback, scheduling, opt-out and idle handoff passed.")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(21) }
        Task {
            do {
                let current = try AppVersion(at: Bundle.main.bundleURL)
                if current.build == 2 {
                    let all = NSRunningApplication.runningApplications(withBundleIdentifier: current.identifier)
                    precondition(UpdateHandoff.canStart(all))
                    let index = CommandLine.arguments.firstIndex(of: UpdateHandoff.argument)!
                    let old = Int32(CommandLine.arguments[index + 1])!
                    precondition(old != getpid())
                    for _ in 0..<100 {
                        if kill(old, 0) != 0 { break }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    guard kill(old, 0) != 0 else { exit(23) }
                    try Data().write(to: Self.home.appendingPathComponent("handoff-complete"))
                    NSApp.terminate(nil)
                    return
                }
                try await runApp(current)
            } catch { fputs("Update test failed: \(error)\n", stderr); exit(22) }
        }
    }

    func runApp(_ current: AppVersion) async throws {
        let data = try Data(contentsOf: Self.home.appendingPathComponent(Release.feedName))
        let archive = try Data(contentsOf: Self.home.appendingPathComponent("test.zip"))
        let release = try Release.authenticated(data, key: current.key, identifier: current.identifier)
        let install = UpdateInstall(home: Self.home, installed: Bundle.main.bundleURL, current: current)
        Self.expectFailure { _ = try install.stage(archive.dropLast(), for: release) }
        let staged = try install.stage(archive, for: release)
        do {
            try await install.commit(staged) { _ in throw UpdateProblem.launch }
            fatalError("Expected failed launch")
        } catch UpdateProblem.launch {}
        let restored = try AppVersion(at: install.installed)
        precondition(restored == current)
        try install.verifyLocation()
        let defaults = EphemeralDefaults()
        let now = Date()
        precondition(UpdateManager.delay(since: now, now: now) == 86400)
        precondition(UpdateManager.delay(since: nil, now: now) == 60)
        precondition(UpdateManager.delay(since: now.addingTimeInterval(120), now: now) == 60)
        let offline = UpdateSource(current: current) { _, _ in throw URLError(.notConnectedToInternet) }
        let disconnected = UpdateManager(defaults: defaults, source: offline, install: install, canRestart: { true })
        disconnected.check(manual: false)
        while disconnected.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(defaults.object(forKey: UpdateManager.lastCheckKey) is Date)
        precondition(disconnected.menu().item(withTitle: "Couldn’t check GitHub") != nil)
        disconnected.stop()
        try install.verifyLocation()
        let source = UpdateSource(current: current) { url, limit in
            if url == Release.feed { precondition(limit == Release.maxFeed); return data }
            precondition(url == release.download && limit == archive.count)
            return archive
        }
        var idle = false
        let updates = UpdateManager(defaults: defaults, source: source, install: install, canRestart: { idle })
        manager = updates
        defaults.set(release.build, forKey: UpdateManager.failedLaunchKey)
        updates.check(manual: false)
        while updates.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(updates.menu().item(withTitle: "Use Check for Updates to retry") != nil)
        defaults.removeObject(forKey: UpdateManager.failedLaunchKey)
        let toggle = updates.menu().item(withTitle: "Update Automatically") as! Choice
        precondition(toggle.state == .on)
        toggle.choose()
        precondition(!updates.automatic)
        updates.check(manual: false)
        precondition(!updates.busy)
        let reopened = UpdateManager(defaults: defaults, source: source, install: install, canRestart: { true })
        precondition(!reopened.automatic)
        toggle.choose()
        precondition(updates.automatic)
        updates.check(manual: false)
        try await Task.sleep(nanoseconds: 250_000_000)
        precondition(updates.busy && !updates.installing)
        updates.setAutomatic(false)
        while updates.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        try install.verifyLocation()
        updates.setAutomatic(true)
        updates.check(manual: false)
        try await Task.sleep(nanoseconds: 250_000_000)
        precondition(updates.busy && !updates.installing)
        idle = true
    }

    static func main() throws {
        if CommandLine.arguments.contains("--run-update-test") || CommandLine.arguments.contains(UpdateHandoff.argument) {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let delegate = UpdateTest()
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } else { try runTests() }
    }
}

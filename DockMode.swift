import AppKit
import ServiceManagement

// Record the original values before changing any Dock preferences. The
// reveal delay and attention bounce switch are undocumented macOS settings.
enum DockSettings {
    static let domain = "com.apple.dock"
    static let hidden: [String: Any] = [
        "orientation": "right", "autohide": true, "autohide-delay": 86400.0
    ]

    static let quiet: [String: Any] = ["no-bouncing": true, "launchanim": false]

    static func current() -> [String: Any] {
        CFPreferencesAppSynchronize(domain as CFString)
        var result: [String: Any] = [:]
        for key in Array(hidden.keys) + quiet.keys {
            if let value = CFPreferencesCopyValue(key as CFString, domain as CFString,
                                                   kCFPreferencesCurrentUser, kCFPreferencesAnyHost) {
                result[key] = value
            }
        }
        return result
    }

    static func equal(_ a: Any?, _ b: Any?) -> Bool {
        if let a = a as? NSObject { return a.isEqual(b) }
        return b == nil
    }

    static func restoring(_ original: [String: Any], current: [String: Any],
                          managed: [String: Any] = hidden) -> [String: Any] {
        // Preserve changes the user made after enabling QuietShelf.
        var result = current
        for key in managed.keys where equal(current[key], managed[key]) {
            result[key] = original[key]
        }
        return result
    }

    static func apply(_ desired: [String: Any], managed: [String: Any]) -> Bool {
        let old = current()
        let changed = managed.keys.filter { !equal(old[$0], desired[$0]) }
        if changed.isEmpty { return true }
        let updates = desired.filter { changed.contains($0.key) }
        let removed = changed.filter { desired[$0] == nil }
        CFPreferencesSetMultiple(updates as CFDictionary, removed as CFArray, domain as CFString,
                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser,
                                        kCFPreferencesAnyHost) else { return false }
        let actual = current()
        guard changed.allSatisfy({ equal(desired[$0], actual[$0]) }) else { return false }
        // Refresh just this user's Apple Dock. macOS relaunches it automatically.
        for dock in NSRunningApplication.runningApplications(withBundleIdentifier: domain)
            where dock.bundleURL?.path == "/System/Library/CoreServices/Dock.app" &&
                  dock.processIdentifier > 1 && !dock.isTerminated {
            if kill(dock.processIdentifier, SIGTERM) != 0 && errno != ESRCH { return false }
        }
        return true
    }
}

@MainActor
final class DockMode {
    private let key = "QuietShelf.savedDock.v1"
    // Keep this separate from the replacement-mode record. Earlier builds
    // saved only position and hiding, and a missing value can mean "use default".
    private let bounceKey = "QuietShelf.savedBounce.v1"
    private let defaults: UserDefaults
    private let canManage: Bool
    private let readDock: () -> [String: Any]
    private let writeDock: ([String: Any], [String: Any]) -> Bool
    private lazy var service = SMAppService.mainApp

    init(defaults: UserDefaults) {
        self.defaults = defaults
        canManage = defaults === UserDefaults.standard
        readDock = DockSettings.current
        writeDock = DockSettings.apply
    }

    // Tests can exercise the install and migration paths without a live Dock.
    init(isolated: EphemeralDefaults, read: @escaping () -> [String: Any],
         write: @escaping ([String: Any], [String: Any]) -> Bool) {
        defaults = isolated
        canManage = true
        readDock = read
        writeDock = write
    }

    private var saved: [String: Any]? { defaults.object(forKey: key) as? [String: Any] }
    private var bounce: [String: Any]? { defaults.object(forKey: bounceKey) as? [String: Any] }
    var managesBounce: Bool { bounce != nil }

    private func saveBounce(_ current: [String: Any]) -> Bool {
        if managesBounce { return true }
        let original = current.filter { DockSettings.quiet[$0.key] != nil }
        defaults.set(original, forKey: bounceKey)
        guard defaults.synchronize(), let saved = bounce,
              saved as NSDictionary == original as NSDictionary else {
            defaults.removeObject(forKey: bounceKey)
            return false
        }
        return true
    }

    // A fresh installer explicitly requests this. Upgrade existing replacement
    // users once, without reapplying positioning, login or later user edits.
    func prepareBounce(installing: Bool) -> Bool {
        guard (installing || enabled), !managesBounce else { return true }
        guard canManage, saveBounce(readDock()) else { return false }
        if writeDock(DockSettings.quiet, DockSettings.quiet) { return true }
        _ = restoreBounce()
        return false
    }

    func restoreBounce() -> Bool {
        guard canManage, let bounce else { return false }
        let back = DockSettings.restoring(bounce, current: readDock(), managed: DockSettings.quiet)
        guard writeDock(back, DockSettings.quiet) else { return false }
        defaults.removeObject(forKey: bounceKey)
        return defaults.synchronize()
    }

    var enabled: Bool { saved != nil }
    var loginEnabled: Bool { service.status == .enabled }

    var loginCode: Int { service.status.rawValue }
    static func mayRegister(_ status: SMAppService.Status) -> Bool {
        // A local app without a previous login item can return notFound on macOS 27.
        status == .notRegistered || status == .notFound
    }

    // Only called on explicit selection or during a requested installation.
    @discardableResult
    func enable() -> Bool {
        guard canManage else { return false }
        let starting = !enabled
        let needsLogin = defaults === UserDefaults.standard && Self.mayRegister(service.status)
        let current = readDock()
        let original = current.filter { DockSettings.hidden[$0.key] != nil }
        var record = saved ?? ["original": original, "addedLogin": false]
        if needsLogin { record["addedLogin"] = true }
        defaults.set(record, forKey: key)
        guard defaults.synchronize(), saved?["original"] != nil else {
            if starting { defaults.removeObject(forKey: key) }
            return false
        }
        let addBounce = !managesBounce
        guard saveBounce(current) else {
            if starting { defaults.removeObject(forKey: key) }
            return false
        }
        var managed = starting ? DockSettings.hidden : [:]
        if addBounce { managed.merge(DockSettings.quiet) { _, new in new } }
        guard managed.isEmpty || writeDock(managed, managed) else {
            if starting { _ = restore(includingBounce: addBounce) }
            else if addBounce { _ = restoreBounce() }
            return false
        }
        if needsLogin {
            do { try service.register() }
            catch { NSLog("QuietShelf login item: %@", error.localizedDescription) }
        }
        return true
    }

    func restore(includingBounce: Bool = true) -> Bool {
        guard canManage, let saved, let original = saved["original"] as? [String: Any] else { return false }
        var back = DockSettings.restoring(original, current: readDock())
        var managed = DockSettings.hidden
        if includingBounce, let bounce {
            back = DockSettings.restoring(bounce, current: back, managed: DockSettings.quiet)
            managed.merge(DockSettings.quiet) { _, new in new }
        }
        guard writeDock(back, managed) else { return false }
        if defaults === UserDefaults.standard && saved["addedLogin"] as? Bool == true &&
            (service.status == .enabled || service.status == .requiresApproval) {
            do { try service.unregister() }
            catch { NSLog("QuietShelf login removal: %@", error.localizedDescription); return false }
        }
        defaults.removeObject(forKey: key)
        if includingBounce { defaults.removeObject(forKey: bounceKey) }
        return defaults.synchronize()
    }
}

import AppKit
import ServiceManagement

// Do not touch favorites, Spaces or system files. The reveal delay is an
// undocumented Dock preference. Always leave a record before changing it.
enum DockSettings {
    static let domain = "com.apple.dock"
    static let hidden: [String: Any] = [
        "orientation": "right", "autohide": true, "autohide-delay": 86400.0
    ]

    static func current() -> [String: Any] {
        CFPreferencesAppSynchronize(domain as CFString)
        var result: [String: Any] = [:]
        for key in hidden.keys {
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

    static func restoring(_ original: [String: Any], current: [String: Any]) -> [String: Any] {
        // Preserve changes the user made after enabling QuietShelf.
        var result = current
        for key in hidden.keys where equal(current[key], hidden[key]) {
            result[key] = original[key]
        }
        return result
    }

    static func apply(_ desired: [String: Any]) -> Bool {
        let old = current()
        let changed = hidden.keys.filter { !equal(old[$0], desired[$0]) }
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
    private let defaults: UserDefaults
    private lazy var service = SMAppService.mainApp
    init(defaults: UserDefaults) { self.defaults = defaults }
    private var saved: [String: Any]? {
        guard defaults === UserDefaults.standard else { return nil }
        return defaults.dictionary(forKey: key)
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
        guard defaults === UserDefaults.standard else { return false }
        let starting = !enabled
        let needsLogin = Self.mayRegister(service.status)
        var record = saved ?? ["original": DockSettings.current(), "addedLogin": false]
        if needsLogin { record["addedLogin"] = true }
        defaults.set(record, forKey: key)
        guard defaults.synchronize(), saved?["original"] != nil else {
            if starting { defaults.removeObject(forKey: key) }
            return false
        }
        if needsLogin {
            do { try service.register() }
            catch { NSLog("QuietShelf login item: %@", error.localizedDescription) }
        }
        guard !starting || DockSettings.apply(DockSettings.hidden) else {
            _ = restore()
            return false
        }
        return true
    }

    func restore() -> Bool {
        guard let saved, let original = saved["original"] as? [String: Any] else { return false }
        let back = DockSettings.restoring(original, current: DockSettings.current())
        guard DockSettings.apply(back) else { return false }
        if saved["addedLogin"] as? Bool == true &&
            (service.status == .enabled || service.status == .requiresApproval) {
            do { try service.unregister() }
            catch { NSLog("QuietShelf login removal: %@", error.localizedDescription); return false }
        }
        defaults.removeObject(forKey: key)
        return defaults.synchronize()
    }
}

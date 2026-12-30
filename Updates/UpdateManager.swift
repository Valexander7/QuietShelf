import AppKit

@MainActor
final class UpdateManager {
    static let enabledKey = "QuietShelf.automaticUpdates"
    static let lastCheckKey = "QuietShelf.lastUpdateCheck"
    static let failedLaunchKey = "QuietShelf.failedUpdateBuild"
    private let defaults: UserDefaults
    private let source: UpdateSource
    private let install: UpdateInstall
    private let canRestart: () -> Bool
    private var timer: Timer?
    private var operation: Task<Void, Never>?
    private var background = false
    private var message: String?
    private(set) var installing = false
    var busy: Bool { operation != nil }
    var automatic: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }

    static func installed(defaults: UserDefaults, canRestart: @escaping () -> Bool) -> UpdateManager? {
        // Development builds deliberately have no release key or network activity.
        guard let info = Bundle.main.infoDictionary, let version = try? AppVersion(info),
              version.identifier == InstallPlan.identifier else { return nil }
        let install = UpdateInstall(home: FileManager.default.homeDirectoryForCurrentUser,
                                    installed: Bundle.main.bundleURL, current: version)
        return UpdateManager(defaults: defaults, source: UpdateSource(current: version),
                             install: install, canRestart: canRestart)
    }

    init(defaults: UserDefaults, source: UpdateSource, install: UpdateInstall, canRestart: @escaping () -> Bool) {
        self.defaults = defaults
        self.source = source
        self.install = install
        self.canRestart = canRestart
    }

    static func delay(since last: Date?, now: Date) -> TimeInterval {
        guard let last, last <= now else { return 60 }
        return max(60, 86400 - now.timeIntervalSince(last))
    }

    func schedule(retry: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard automatic, !busy else { return }
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date
        let delay = retry ? 3600 : Self.delay(since: last, now: Date())
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
        timer.tolerance = min(600, delay / 10)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if !installing { operation?.cancel() }
    }

    func setAutomatic(_ enabled: Bool) {
        guard !installing else { return }
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled && background { stop() }
        schedule()
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "QuietShelf \(source.current.version)", action: nil, keyEquivalent: "")
        if let message { menu.addItem(withTitle: message, action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        let check = Choice("Check for Updates…") { [weak self] in self?.check(manual: true) }
        if busy { check.action = nil }
        menu.addItem(check)
        let toggle = Choice("Update Automatically") { [weak self] in
            guard let self else { return }
            self.setAutomatic(!self.automatic)
        }
        toggle.state = automatic ? .on : .off
        toggle.toolTip = "Check GitHub daily and install verified updates when the shelf is idle."
        if installing { toggle.action = nil }
        menu.addItem(toggle)
        return menu
    }

    private func notice(_ title: String, detail: String, confirm: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: confirm ? "Install & Relaunch" : "OK")
        if confirm { alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}" }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func check(manual: Bool) {
        guard !busy, manual || automatic else { return }
        timer?.invalidate()
        background = !manual
        message = "Checking for updates…"
        operation = Task { [weak self] in
            guard let self else { return }
            var retry = false
            var attemptedBuild: Int?
            defer {
                self.installing = false
                self.operation = nil
                self.schedule(retry: retry)
            }
            do {
                try self.install.verifyLocation()
                let next = try await self.source.check()
                try Task.checkCancellation()
                self.defaults.set(Date(), forKey: Self.lastCheckKey)
                self.message = nil
                guard let next else {
                    if manual {
                        _ = self.notice("QuietShelf is up to date", detail: "You’re using version \(self.source.current.version).")
                    }
                    return
                }
                // If macOS refused this build, avoid repeatedly prompting on
                // every background check. A manual retry or newer build is OK.
                if !manual, self.defaults.object(forKey: Self.failedLaunchKey) as? Int == next.build {
                    self.message = "Use Check for Updates to retry"
                    return
                }
                if manual && !self.notice("Update to QuietShelf \(next.version)?",
                    detail: "QuietShelf will briefly restart. Your favorites and other apps will stay in place.", confirm: true) {
                    return
                }
                self.message = "Downloading \(next.version)…"
                let bytes = try await self.source.archive(for: next)
                try Task.checkCancellation()
                self.message = "Waiting for the shelf to be idle…"
                while !self.canRestart() { try await Task.sleep(nanoseconds: 2_000_000_000) }
                let install = self.install
                let stage = try await Task.detached(priority: .utility) {
                    try install.stage(bytes, for: next)
                }.value
                guard !Task.isCancelled, manual || self.automatic, self.canRestart() else {
                    install.discard(stage)
                    if !Task.isCancelled { retry = true }
                    self.message = nil
                    return
                }
                self.installing = true
                attemptedBuild = next.build
                self.message = "Installing \(next.version)…"
                _ = self.defaults.synchronize()
                try await install.commit(stage) { url in
                    try await UpdateHandoff.open(url, identifier: next.identifier)
                }
                NSApp.terminate(nil)
            } catch {
                guard !Task.isCancelled else { self.message = nil; return }
                let problem = error as? UpdateProblem ?? (error is URLError ? .network : .untrusted)
                // Throttle even malformed or unavailable feeds. Do not get
                // stuck on a one-minute loop before the first successful check.
                self.defaults.set(Date(), forKey: Self.lastCheckKey)
                retry = problem == .network
                if problem == .launch || problem == .recovery, let attemptedBuild {
                    self.defaults.set(attemptedBuild, forKey: Self.failedLaunchKey)
                }
                self.message = problem == .network ? "Couldn’t check GitHub" : "Update needs attention"
                if manual || problem == .recovery {
                    _ = self.notice("Couldn’t update QuietShelf", detail: problem.localizedDescription)
                }
            }
        }
    }
}

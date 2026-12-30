import AppKit

@main
@MainActor
final class Installer: NSObject, NSApplicationDelegate {
    static let bundledApp = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/QuietShelf.app")
    static let applications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")

    static func prompt(_ action: InstallPlan.Action, updatable: Bool = false) -> NSAlert {
        let alert = NSAlert()
        switch action {
        case .install:
            alert.messageText = "Install QuietShelf?"
            alert.informativeText = "QuietShelf will open from your Applications folder and turn off Apple Dock bouncing for launches and alerts. The Dock may restart. Its position and visibility stay the same. You can restore bouncing from the QuietShelf menu."
            alert.addButton(withTitle: "Install & Open")
        case .update(let old):
            alert.messageText = "Update QuietShelf " + old.version + "?"
            alert.informativeText = "QuietShelf will restart. If you use it as your main Dock, it will turn off Apple Dock bouncing for launches and alerts. Your favorites and Dock position stay in place."
            alert.addButton(withTitle: "Update & Open")
        case .open:
            alert.messageText = "QuietShelf is already installed"
            alert.informativeText = "This version is in your Applications folder. You can open it from there anytime."
            alert.addButton(withTitle: "Open QuietShelf")
        }
        if updatable && action != .open {
            alert.informativeText += "\n\nQuietShelf checks GitHub daily and installs verified updates while the shelf is idle. You can turn this off in Updates."
        }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert
    }

    static func main() throws {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--check") {
            app.setActivationPolicy(.accessory)
            let plan = InstallPlan(source: bundledApp, applications: applications)
            try plan.validate(bundledApp)
            let current = try? AppVersion(at: bundledApp)
            let ui = prompt(.install, updatable: current != nil)
            if let current {
                precondition(prompt(.update(current), updatable: true).buttons.first?.title == "Update & Open")
                precondition(ui.informativeText.contains("GitHub"))
            }
            precondition(ui.informativeText.contains("turn off Apple Dock bouncing"))
            precondition(ui.buttons.map(\.title) == ["Install & Open", "Cancel"])
            precondition(prompt(.open).buttons.first?.title == "Open QuietShelf")
            precondition(!ui.window.isVisible)
            print("Installer ready. Bundled app verified. No files or settings changed.")
            return
        }
        let delegate = Installer()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private func explain(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
        NSApp.terminate(nil)
    }

    private func update(_ action: InstallPlan.Action, plan: InstallPlan) async {
        do {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: InstallPlan.identifier)
                .filter { !$0.isTerminated }
            guard running.count <= 1, running.allSatisfy({
                $0.bundleURL?.standardizedFileURL.path == plan.destination.standardizedFileURL.path
            }) else { throw InstallPlan.Problem.occupied }
            let old = running.first
            let (install, stage) = try plan.prepareUpdate(action)
            try await install.commit(stage) { url in
                try await UpdateHandoff.open(url, identifier: InstallPlan.identifier, replacing: old?.processIdentifier ?? getpid())
            }
            // Only ask the exact prior instance to quit, and only after success.
            if let old, !old.isTerminated {
                _ = old.terminate()
                for _ in 0..<30 where !old.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
                if !old.isTerminated {
                    explain("QuietShelf was updated", "The previous copy is still running. Log out and back in when convenient.")
                    return
                }
            }
            NSApp.terminate(nil)
        } catch {
            explain("Couldn’t update QuietShelf", error.localizedDescription)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        let plan = InstallPlan(source: Self.bundledApp, applications: Self.applications)
        do {
            let action = try plan.action()
            let upgrade: Bool
            if case .update = action { upgrade = true } else { upgrade = false }
            if !upgrade && !NSRunningApplication.runningApplications(withBundleIdentifier: InstallPlan.identifier).isEmpty {
                explain("QuietShelf is running", "Use its menu bar icon to change settings. To install another copy, quit QuietShelf first.")
                return
            }
            let updatable = (try? AppVersion(at: Self.bundledApp)) != nil
            guard Self.prompt(action, updatable: updatable).runModal() == .alertFirstButtonReturn else {
                NSApp.terminate(nil)
                return
            }
            if upgrade {
                Task { await self.update(action, plan: plan) }
                return
            }
            let installed = try plan.perform(action)
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = false
            config.arguments = action.launchArguments
            NSWorkspace.shared.openApplication(at: installed, configuration: config) { app, error in
                DispatchQueue.main.async {
                    if app == nil || error != nil {
                        let notice = NSAlert()
                        notice.messageText = "QuietShelf is installed"
                        notice.informativeText = "macOS didn’t open QuietShelf. You can find it in your Applications folder.\n\n" + (error?.localizedDescription ?? "")
                        notice.addButton(withTitle: "Show in Finder")
                        notice.addButton(withTitle: "Close")
                        if notice.runModal() == .alertFirstButtonReturn {
                            NSWorkspace.shared.activateFileViewerSelecting([installed])
                        }
                        NSApp.terminate(nil)
                    } else {
                        NSApp.terminate(nil)
                    }
                }
            }
        } catch {
            explain("Couldn’t install QuietShelf", error.localizedDescription)
        }
    }
}

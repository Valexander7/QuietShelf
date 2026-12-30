import AppKit

@main
@MainActor
final class Installer: NSObject, NSApplicationDelegate {
    static let bundledApp = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/QuietShelf.app")
    static let applications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")

    static func prompt(_ action: InstallPlan.Action) -> NSAlert {
        let alert = NSAlert()
        if action == .install {
            alert.messageText = "Install QuietShelf?"
            alert.informativeText = "QuietShelf will open from your Applications folder. Use its menu bar icon to get started. Your Apple Dock settings will stay the same."
            alert.addButton(withTitle: "Install & Open")
        } else {
            alert.messageText = "QuietShelf is already installed"
            alert.informativeText = "This version is in your Applications folder. You can open it from there anytime."
            alert.addButton(withTitle: "Open QuietShelf")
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
            let ui = prompt(.install)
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        let plan = InstallPlan(source: Self.bundledApp, applications: Self.applications)
        do {
            let action = try plan.action()
            if !NSRunningApplication.runningApplications(withBundleIdentifier: InstallPlan.identifier).isEmpty {
                explain("QuietShelf is running", "Use its menu bar icon to change settings. To install another copy, quit QuietShelf first.")
                return
            }
            guard Self.prompt(action).runModal() == .alertFirstButtonReturn else {
                NSApp.terminate(nil)
                return
            }
            let installed = try plan.perform(action)
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = false
            config.arguments = ["--welcome"]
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

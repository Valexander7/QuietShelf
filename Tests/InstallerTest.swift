import Foundation

/// Exercise the production copy path inside a disposable home. This does not
/// launch another usable shelf, change Dock preferences or touch ~/Applications.
@main
enum InstallerTest {
    static func expect(_ problem: InstallPlan.Problem, _ operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Expected installer to refuse this operation")
        } catch let error as InstallPlan.Problem {
            precondition(error == problem, "Unexpected installer error: \(error)")
        }
    }

    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("QuietShelf test \(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let apps = root.appendingPathComponent("Applications")
        let plan = InstallPlan(source: source, applications: apps)
        let fresh = try plan.action()
        precondition(fresh == .install)
        // Nothing has been written when the user cancels the confirmation.
        precondition(!files.fileExists(atPath: apps.path))
        try expect(.changed) { _ = try plan.perform(.open) }

        let installed = try plan.perform(fresh)
        precondition(files.contentsEqual(atPath: source.path, andPath: installed.path))
        let items = try files.contentsOfDirectory(atPath: apps.path)
        precondition(items == ["QuietShelf.app"])
        let original = try files.attributesOfItem(atPath: installed.path)[.systemFileNumber] as! NSNumber
        let again = try plan.action()
        precondition(again == .open)
        _ = try plan.perform(again)
        let current = try files.attributesOfItem(atPath: installed.path)[.systemFileNumber] as! NSNumber
        precondition(current == original)
        try expect(.changed) { _ = try plan.perform(fresh) }

        // Check the installed executable itself, with its real icon and signature.
        let process = Process()
        process.executableURL = installed.appendingPathComponent("Contents/MacOS/QuietShelf")
        process.arguments = ["--check"]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)

        let conflict = root.appendingPathComponent("Existing")
        try files.createDirectory(at: conflict, withIntermediateDirectories: false)
        let other = InstallPlan(source: source, applications: conflict)
        let decision = try other.action()
        let sentinel = Data("keep me".utf8)
        try sentinel.write(to: other.destination)
        try expect(.occupied) { _ = try other.perform(decision) }
        let after = try Data(contentsOf: other.destination)
        precondition(after == sentinel)
        let link = root.appendingPathComponent("Linked")
        try files.createSymbolicLink(at: link, withDestinationURL: apps)
        try expect(.folder) { _ = try InstallPlan(source: source, applications: link).action() }
        let alias = root.appendingPathComponent("Alias")
        try files.createDirectory(at: alias, withIntermediateDirectories: false)
        let aliasPlan = InstallPlan(source: source, applications: alias)
        try files.createSymbolicLink(at: aliasPlan.destination, withDestinationURL: installed)
        try expect(.occupied) { _ = try aliasPlan.perform(.install) }

        // Only change the test copy. Its sealed resource must fail validation.
        let broken = root.appendingPathComponent("Broken.app")
        try files.copyItem(at: installed, to: broken)
        try sentinel.write(to: broken.appendingPathComponent("Contents/Resources/QuietShelf.icns"))
        let bad = InstallPlan(source: broken, applications: root.appendingPathComponent("Never Created"))
        try expect(.invalid) { _ = try bad.perform(.install) }
        precondition(!files.fileExists(atPath: bad.applications.path))
        let old = root.appendingPathComponent("Older")
        try files.createDirectory(at: old, withIntermediateDirectories: false)
        let oldPlan = InstallPlan(source: source, applications: old)
        try files.moveItem(at: broken, to: oldPlan.destination)
        try expect(.occupied) { _ = try oldPlan.perform(.install) }
        try plan.validate(installed)
        print("Installer tests passed. Fresh install, no-write preview, repeat, changed destination, existing file, links and damaged app.")
    }
}

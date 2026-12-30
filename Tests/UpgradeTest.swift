import Foundation

/// Optional release check. Pass the signed 1.5.4+ app followed by copies of
/// the original public app bundles. Only a temporary home can be modified.
@main
enum UpgradeTest {
    @MainActor
    static func main() async throws {
        let files = FileManager.default
        let args = Array(CommandLine.arguments.dropFirst())
        precondition(args.count >= 2)
        let source = URL(fileURLWithPath: args[0])
        let next = try AppVersion(at: source)
        for path in args.dropFirst() {
            let home = files.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("QuietShelf migration \(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: home) }
            let applications = home.appendingPathComponent("Applications")
            try files.createDirectory(at: applications, withIntermediateDirectories: false)
            let plan = InstallPlan(source: source, applications: applications)
            let legacy = URL(fileURLWithPath: path)
            try files.copyItem(at: legacy, to: plan.destination)
            let decision = try plan.action()
            guard case .update(let old) = decision else { fatalError("Did not identify a public build") }
            // No changes during the prompt. Refuse the stale choice if the app moves.
            precondition(files.contentsEqual(atPath: legacy.path, andPath: plan.destination.path))
            let aside = home.appendingPathComponent("Aside.app")
            try files.moveItem(at: plan.destination, to: aside)
            do { _ = try plan.prepareUpdate(decision); fatalError("Replaced a moved copy") }
            catch InstallPlan.Problem.changed {}
            try files.moveItem(at: aside, to: plan.destination)

            let (install, staged) = try plan.prepareUpdate(decision)
            do {
                try await install.commit(staged) { _ in throw UpdateProblem.launch }
                fatalError("Did not roll back")
            } catch UpdateProblem.launch {}
            precondition(files.contentsEqual(atPath: legacy.path, andPath: plan.destination.path))

            let (retry, newStage) = try plan.prepareUpdate(decision)
            try await retry.commit(newStage) { destination in
                let installed = try AppVersion(at: destination)
                precondition(installed == next)
                let process = Process()
                process.executableURL = destination.appendingPathComponent("Contents/MacOS/QuietShelf")
                process.arguments = ["--check"]
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw UpdateProblem.launch }
            }
            let repeatAction = try plan.action()
            precondition(repeatAction == .open)
            let backup = home.appendingPathComponent("Library/Application Support/QuietShelf/Previous.backup")
            precondition(files.contentsEqual(atPath: legacy.path, andPath: backup.path))
            print("Upgrade \(old.version) to \(next.version) OK. Changed destination refused, rollback and backup verified.")
        }
    }
}

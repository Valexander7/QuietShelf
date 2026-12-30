import CryptoKit
import Foundation
import Security

/// Local signing tool. The private key never goes into a file, command-line
/// argument, environment variable, GitHub secret or application bundle.
@main
enum SignUpdate {
    typealias Key = Curve25519.Signing.PrivateKey
    static let publicFile = URL(fileURLWithPath: "Updates/UpdatePublicKey.txt")
    static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.quietshelf.launcher.release-signing",
        kSecAttrAccount as String: "QuietShelf Ed25519 v1"
    ]

    static func key(create: Bool) throws -> Key {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data {
            return try Key(rawRepresentation: bytes)
        }
        guard create, status == errSecItemNotFound, !FileManager.default.fileExists(atPath: publicFile.path)
        else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        let key = Key()
        var record = item
        record[kSecValueData as String] = key.rawRepresentation
        record[kSecAttrLabel as String] = "QuietShelf update signing key"
        let added = SecItemAdd(record as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        return key
    }

    static func run() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 2, arguments[1] == "initialize" {
            let key = try key(create: true)
            let line = key.publicKey.rawRepresentation.base64EncodedString() + "\n"
            if FileManager.default.fileExists(atPath: publicFile.path) {
                guard try String(contentsOf: publicFile, encoding: .utf8) == line else { throw UpdateProblem.untrusted }
            } else {
                try Data(line.utf8).write(to: publicFile, options: .withoutOverwriting)
            }
            print("Public key verified. The signing key stays in the login Keychain.")
            return
        }
        guard arguments.count == 4, ["sign", "verify"].contains(arguments[1]) else {
            fputs("Usage: SignUpdate initialize | (sign|verify) app release-directory\n", stderr)
            exit(2)
        }
        let app = try AppVersion(at: URL(fileURLWithPath: arguments[2]))
        let directory = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let publicKey = try String(contentsOf: publicFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard app.identifier == "org.quietshelf.launcher", app.key.base64EncodedString() == publicKey
        else { throw UpdateProblem.untrusted }
        let archiveURL = directory.appendingPathComponent("QuietShelf-\(app.version).zip")
        let archive = try Data(contentsOf: archiveURL)
        let feed = directory.appendingPathComponent(Release.feedName)
        if arguments[1] == "sign" {
            let data = try ReleaseSigner.makeFeed(app: app, archive: archive, key: key(create: false))
            try data.write(to: feed, options: .atomic)
        }
        let release = try Release.authenticated(Data(contentsOf: feed), key: app.key, identifier: app.identifier)
        guard app.matches(release), archiveURL.lastPathComponent == release.fileName else { throw UpdateProblem.untrusted }
        try release.verifyArchive(archive)
        print("Verified QuietShelf \(release.version), build \(release.build), update signature and archive.")
    }

    static func main() {
        do { try run() }
        catch {
            fputs("Could not prepare the signed update. Check the release key and files. (\((error as NSError).code))\n", stderr)
            exit(1)
        }
    }
}

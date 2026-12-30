import CryptoKit
import Foundation

/// The signature covers the original bytes, including build number, size and
/// archive digest. Never take a download URL or command from a remote file.
struct Release: Codable, Equatable {
    static let repository = "https://github.com/Valexander7/QuietShelf/releases"
    static let feedName = "QuietShelf-update.json"
    static let feed = URL(string: repository + "/latest/download/" + feedName)!
    static let maxFeed = 16 * 1024
    static let maxArchive = 32 * 1024 * 1024
    static let keyName = "QuietShelfUpdatePublicKey"

    struct Envelope: Codable {
        let payload: Data
        let signature: Data
    }

    let format: Int
    let identifier: String
    let version: String
    let build: Int
    let minimumOS: String
    let size: Int
    let sha256: Data

    var fileName: String { "QuietShelf-\(version).zip" }
    var download: URL { URL(string: "\(Self.repository)/download/v\(version)/\(fileName)")! }

    static func components(_ string: String) -> [Int]? {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ part in
            (1...6).contains(part.count) && part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    static func authenticated(_ data: Data, key: Data, identifier: String) throws -> Release {
        guard data.count <= maxFeed,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              publicKey.isValidSignature(envelope.signature, for: envelope.payload),
              let release = try? JSONDecoder().decode(Self.self, from: envelope.payload),
              release.format == 1, release.identifier == identifier, release.build > 0,
              components(release.version)?.count == 3, components(release.minimumOS) != nil,
              (1...maxArchive).contains(release.size), release.sha256.count == SHA256.byteCount
        else { throw UpdateProblem.untrusted }
        return release
    }

    func isNewer(than current: AppVersion) throws -> Bool {
        guard build > current.build,
              version.compare(current.version, options: .numeric) == .orderedDescending
        else { return false }
        guard let os = Self.components(minimumOS),
              ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
                majorVersion: os[0], minorVersion: os[1], patchVersion: os.count == 3 ? os[2] : 0))
        else { throw UpdateProblem.incompatible }
        return true
    }

    func verifyArchive(_ bytes: Data) throws {
        guard bytes.count == size, Data(SHA256.hash(data: bytes)) == sha256 else {
            throw UpdateProblem.untrusted
        }
    }
}

/// Read from disk when validating staged bundles. Bundle caches Info.plist by
/// path, which would otherwise return the old version after exchanging apps.
struct AppVersion: Equatable {
    let identifier: String
    let version: String
    let build: Int
    let minimumOS: String
    let key: Data

    init(_ info: [String: Any]) throws {
        guard let identifier = info["CFBundleIdentifier"] as? String,
              info["CFBundleExecutable"] as? String == "QuietShelf",
              let version = info["CFBundleShortVersionString"] as? String,
              Release.components(version)?.count == 3,
              let number = info["CFBundleVersion"] as? String, let build = Int(number), build > 0,
              let minimumOS = info["LSMinimumSystemVersion"] as? String, Release.components(minimumOS) != nil,
              let encoded = info[Release.keyName] as? String, let key = Data(base64Encoded: encoded),
              key.count == 32 else { throw UpdateProblem.untrusted }
        self.identifier = identifier
        self.version = version
        self.build = build
        self.minimumOS = minimumOS
        self.key = key
    }

    init(at app: URL) throws {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw UpdateProblem.untrusted }
        try self.init(info)
    }

    func matches(_ release: Release) -> Bool {
        identifier == release.identifier && version == release.version &&
            build == release.build && minimumOS == release.minimumOS
    }
}

enum UpdateProblem: LocalizedError {
    case untrusted, incompatible, network, location, changed, launch, recovery

    var errorDescription: String? {
        switch self {
        case .untrusted: return "QuietShelf couldn’t verify the update. Your current version will keep running."
        case .incompatible: return "The new version needs a newer version of macOS."
        case .network: return "QuietShelf couldn’t reach the update on GitHub. Try again later."
        case .location: return "To update automatically, use the installer to put QuietShelf in your own Applications folder."
        case .changed: return "The installed copy changed. Open QuietShelf again before updating."
        case .launch: return "The new version didn’t open. QuietShelf restored the previous version."
        case .recovery: return "The installed copy changed during the update. Your previous version is in Application Support under QuietShelf. Check both copies before quitting."
        }
    }
}

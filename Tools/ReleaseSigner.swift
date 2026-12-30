import CryptoKit
import Foundation

/// Compiled into the maintainer tool and tests only, never QuietShelf.app.
enum ReleaseSigner {
    static func makeFeed(app: AppVersion, archive: Data, key: Curve25519.Signing.PrivateKey) throws -> Data {
        guard key.publicKey.rawRepresentation == app.key else { throw UpdateProblem.untrusted }
        let release = Release(format: 1, identifier: app.identifier, version: app.version,
                              build: app.build, minimumOS: app.minimumOS, size: archive.count,
                              sha256: Data(SHA256.hash(data: archive)))
        let payload = try JSONEncoder().encode(release)
        let signed = Release.Envelope(payload: payload, signature: try key.signature(for: payload))
        let data = try JSONEncoder().encode(signed)
        let checked = try Release.authenticated(data, key: app.key, identifier: app.identifier)
        guard checked == release else { throw UpdateProblem.untrusted }
        try checked.verifyArchive(archive)
        return data
    }
}

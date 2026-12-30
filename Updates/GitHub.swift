import Foundation

/// Only stable release assets from this project's fixed GitHub URLs. No
/// credentials, persistent cache, tracking parameters or browser cookies.
final class GitHub: NSObject, URLSessionTaskDelegate, Sendable {
    static func permits(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443
        else { return false }
        if host == "github.com" {
            return url.path.hasPrefix("/Valexander7/QuietShelf/releases/")
        }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.permits(request.url) ? request : nil)
    }

    func get(_ url: URL, limit: Int) async throws -> Data {
        guard Self.permits(url) else { throw UpdateProblem.network }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        configuration.httpAdditionalHeaders = ["User-Agent": "QuietShelf-Updater"]
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              Self.permits(http.url), http.expectedContentLength <= limit
        else { throw UpdateProblem.network }
        // Enforce a hard limit even for chunked or compressed responses.
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in stream {
            guard data.count < limit else { throw UpdateProblem.untrusted }
            data.append(byte)
        }
        return data
    }
}

struct UpdateSource {
    let current: AppVersion
    var fetch: (URL, Int) async throws -> Data = GitHub().get

    func check() async throws -> Release? {
        let bytes = try await fetch(Release.feed, Release.maxFeed)
        let release = try Release.authenticated(bytes, key: current.key, identifier: current.identifier)
        return try release.isNewer(than: current) ? release : nil
    }

    func archive(for release: Release) async throws -> Data {
        let archive = try await fetch(release.download, release.size)
        try release.verifyArchive(archive)
        return archive
    }
}

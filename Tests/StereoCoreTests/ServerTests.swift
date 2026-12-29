import Darwin
import Foundation
import Testing
@testable import StereoCore

@Test func byteRangeBounds() {
    #expect(HTTPRange.parse("bytes=0-1", length: 24) == 0..<2)
    #expect(HTTPRange.parse("Bytes=13-", length: 24) == 13..<24)
    #expect(HTTPRange.parse("bytes=-9", length: 24) == 15..<24)
    #expect(HTTPRange.parse("bytes=-99", length: 24) == 0..<24)
    #expect(HTTPRange.parse("bytes=23-\(Int64.max)", length: 24) == 23..<24)
    #expect(HTTPRange.parse("bytes=0-", length: 0) == nil)
    for invalid in ["bytes=-0", "bytes=24-", "bytes=10-9", "bytes=1-2,6-8", "bytes=1-+2",
                    "bytes=--1", "bytes=99999999999999999999-", "bytes=", "numbers=0-2"] {
        #expect(HTTPRange.parse(invalid, length: 24) == nil)
    }
}

private func exampleItem(root: URL, url: URL) -> MediaItem {
    MediaItem(id: "sample", url: url, folder: SharedFolder(url: root), title: "A film",
              kind: .video, width: 3840, height: 2160, duration: 5, modified: Date(),
              format: .init(), mimeType: "video/mp4", preview: root.appending(path: "cover.jpg"))
}

@Test func rejectsUnlistedPathsAndSymlinks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let shared = root.appending(path: "shared")
    let nested = shared.appending(path: "nested")
    let secret = root.appending(path: "secret.mp4")
    try Data("private".utf8).write(to: secret)
    try fm.createDirectory(at: shared, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: nested, withDestinationURL: root)
    let linked = shared.appending(path: "link.mp4")
    try fm.createSymbolicLink(at: linked, withDestinationURL: secret)
    for url in [nested.appending(path: "secret.mp4"), linked, secret] {
        let routes = ServerRoutes(prefix: "/key/", webRoot: root,
                                  items: [exampleItem(root: shared, url: url)], catalog: Data())
        for path in ["media/sample", "media/secret.mp4", "media/../secret.mp4", "%2e%2e/list.js",
                     "sub/../list.js", ".env", ".secret.js", "catalog/"] {
            #expect(routes.respond(to: "GET /key/\(path) HTTP/1.1").status == "404 Not Found")
        }
        #expect(routes.respond(to: "POST /key/catalog HTTP/1.1").status == "405 Method Not Allowed")
    }
}

@Test func liveHTTPPlayback() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let media = root.appending(path: "A film.mp4")
    let item = exampleItem(root: root, url: media)
    let contents = Data(repeating: 0x42, count: 790_000) + Data("last".utf8)
    try contents.write(to: media)
    try Data("jpg".utf8).write(to: #require(item.preview))
    try Data("home".utf8).write(to: root.appending(path: "index.html"))
    try Data("export {}".utf8).write(to: root.appending(path: "app.js"))
    let webAlias = root.appending(path: "Web")
    try fm.createSymbolicLink(at: webAlias, withDestinationURL: root)

    let server = MediaServer()
    let session = URLSession(configuration: .ephemeral)
    defer { server.stop(); session.invalidateAndCancel() }
    let base = try await server.start(address: "127.0.0.1", port: 0, identity: nil,
                                      webRoot: webAlias, items: [item], catalog: Data("[1]".utf8))
    #expect(base.host == "127.0.0.1")
    #expect(server.isServing)
    func fetch(_ path: String, _ status: Int, range: String? = nil,
               method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        let url = try path.isEmpty ? base : #require(URL(string: path, relativeTo: base))
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = method
        request.setValue(range, forHTTPHeaderField: "Range")
        let (data, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == status)
        return (data, http)
    }
    let (home, headers) = try await fetch("", 200)
    #expect(home == Data("home".utf8))
    #expect(headers.value(forHTTPHeaderField: "Referrer-Policy") == "no-referrer")
    #expect(headers.value(forHTTPHeaderField: "Content-Security-Policy") != nil)
    _ = try await fetch("/catalog", 404)
    _ = try await fetch("/wrong/media/sample", 404)
    _ = try await fetch("app.js", 200)
    _ = try await fetch("preview/sample", 200)
    _ = try await fetch("media/sample", 405, method: "POST")
    let (head, meta) = try await fetch("media/sample", 200, method: "HEAD")
    #expect(head.isEmpty)
    #expect(meta.expectedContentLength == Int64(contents.count))
    #expect(meta.value(forHTTPHeaderField: "Accept-Ranges") == "bytes")
    let (whole, _) = try await fetch("media/sample", 200)
    #expect(whole.count == contents.count && whole == contents)
    let (tail, partial) = try await fetch("media/sample", 206, range: "bytes=-4")
    #expect(tail == Data("last".utf8))
    #expect(partial.value(forHTTPHeaderField: "Content-Range") == "bytes 790000-790003/790004")
    let (_, invalid) = try await fetch("media/sample", 416, range: "bytes=790004-")
    #expect(invalid.value(forHTTPHeaderField: "Content-Range") == "bytes */790004")

    server.update(items: [], catalog: Data("[]".utf8))
    _ = try await fetch("media/sample", 404)
    _ = try await fetch("preview/sample", 404)
    let (updated, _) = try await fetch("catalog", 200)
    #expect(updated == Data("[]".utf8))
    let replacement = try await server.start(address: "127.0.0.1", port: 0, identity: nil,
                                              webRoot: root, items: [], catalog: Data())
    #expect(replacement.path != base.path)
    server.stop()
    for _ in 0..<50 where server.isServing { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!server.isServing)
}

@Test @MainActor func pairedListeners() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = SharingService(httpPort: 0, httpsPort: 0)
    defer { server.stop() }

    let address = "192.168.42.17"
    let password = UUID().uuidString
    let pair = try await LocalCertificate.create(address: address, password: password)
    let identity = try Connection.identity(from: pair.identity, password: password)
    func start() async throws -> (http: URL, https: URL) {
        try await server.start(address: "127.0.0.1", identity: identity, webRoot: root, items: [],
                               catalog: Data("[1]".utf8))
    }

    // Use the certificate's actual IP SAN while forcing the TCP connection to
    // loopback. Neither the system's trust settings nor its DNS are changed.
    let anchor = root.appending(path: "issuer.pem")
    let body = pair.certificate.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    try Data("-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n".utf8).write(to: anchor)
    func secureCatalog(_ base: URL) throws -> Data {
        let port = try #require(base.port)
        let request = Process()
        request.executableURL = URL(filePath: "/usr/bin/curl")
        let url = base.absoluteString.replacingOccurrences(of: "127.0.0.1", with: address) + "catalog"
        request.arguments = ["-q", "--silent", "--show-error", "--fail", "--max-time", "4", "--noproxy", "*",
                             "--cacert", anchor.path, "--connect-to", "\(address):\(port):127.0.0.1:\(port)", url]
        let output = Pipe()
        request.standardOutput = output
        try request.run()
        request.waitUntilExit()
        try #require(request.terminationStatus == 0)
        return output.fileHandleForReading.readDataToEndOfFile()
    }

    let links = try await start()
    #expect(server.isServing)
    #expect(links.http.scheme == "http")
    #expect(links.https.scheme == "https")
    #expect(links.http.path == links.https.path)
    #expect(links.http.port != links.https.port)
    #expect(try secureCatalog(links.https) == Data("[1]".utf8))
    server.update(items: [], catalog: Data("[2]".utf8))
    let (data, _) = try await URLSession.shared.data(from: links.http.appending(path: "catalog"))
    #expect(data == Data("[2]".utf8))
    #expect(try secureCatalog(links.https) == data)

    let replacement = try await start()
    #expect(replacement.http.path != links.http.path)
    #expect(replacement.http.path == replacement.https.path)
    server.stop()
    #expect(!server.isServing)

    // Resume on the same actor once the new start first suspends, then retire
    // this session and ensure it cannot take over after the next start.
    let signal = AsyncStream<Void>.makeStream()
    let pending = Task {
        signal.continuation.finish()
        return try await start()
    }
    for await _ in signal.stream {}
    server.stop()
    let latest = try await start()
    _ = try? await pending.value
    #expect(server.isServing)
    #expect(try secureCatalog(latest.https) == Data("[1]".utf8))
}

@Test func pairedListenerStartupFailure() async throws {
    let password = UUID().uuidString
    let pair = try await LocalCertificate.create(address: "192.168.42.17", password: password)
    let identity = try Connection.identity(from: pair.identity, password: password)
    // Keep an unshared listening socket open to force a real address-in-use error.
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(socket >= 0)
    defer { close(socket) }
    var endpoint = sockaddr_in()
    endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    endpoint.sin_family = sa_family_t(AF_INET)
    endpoint.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    var size = socklen_t(endpoint.sin_len)
    try withUnsafeMutablePointer(to: &endpoint) { pointer in
        try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
            try #require(bind(socket, address, size) == 0)
            try #require(getsockname(socket, address, &size) == 0)
        }
    }
    try #require(listen(socket, 1) == 0)
    let occupied = UInt16(bigEndian: endpoint.sin_port)
    for ports in [(occupied, UInt16(0)), (UInt16(0), occupied)] {
        let service = SharingService(httpPort: ports.0, httpsPort: ports.1)
        defer { service.stop() }
        do {
            _ = try await service.start(address: "127.0.0.1", identity: identity,
                                        webRoot: FileManager.default.temporaryDirectory, items: [], catalog: Data())
            Issue.record("Sharing started despite a port conflict")
        } catch {
            #expect(error.localizedDescription.contains(String(occupied)))
        }
        #expect(!service.isServing)
    }
}

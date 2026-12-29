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

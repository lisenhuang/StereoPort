import Darwin
import Foundation

/// One contiguous byte range, represented as a half-open interval to avoid
/// overflow when the client requests everything through Int64.max.
enum HTTPRange {
    static func parse(_ header: String, length: Int64) -> Range<Int64>? {
        guard length > 0, header.lowercased().hasPrefix("bytes=") else { return nil }
        let bounds = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        func decimal(_ part: Substring) -> Int64? {
            guard part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int64(part)
        }
        if bounds[0].isEmpty {
            guard let suffix = decimal(bounds[1]), suffix > 0 else { return nil }
            return max(0, length - suffix)..<length
        }
        guard let first = decimal(bounds[0]), first < length else { return nil }
        if bounds[1].isEmpty { return first..<length }
        guard let last = decimal(bounds[1]), last >= first else { return nil }
        return first..<(min(last, length - 1) + 1)
    }
}

struct HTTPResponse {
    let status: String
    var type = "text/plain"
    var length: Int64 = 0
    var extra = ""
    var data: Data?
    var stream: FileHandle?

    var header: Data {
        let fields = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(type)",
            "Content-Length: \(length)",
            "Connection: close",
            "Cache-Control: private, no-store",
            "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff",
            "Cross-Origin-Resource-Policy: same-origin",
            "Content-Security-Policy: default-src 'self'; object-src 'none'; base-uri 'none'; "
                + "form-action 'none'; frame-ancestors 'none'; style-src 'self' 'unsafe-inline'; "
                + "img-src 'self' data: blob:; media-src 'self' data: blob:"
        ]
        return Data((fields.joined(separator: "\r\n") + "\r\n" + extra + "\r\n").utf8)
    }

    static let missing = HTTPResponse(status: "404 Not Found")
}

/// macOS Foundation shortens paths under /private, even after resolving symlinks.
/// Use the physical path so the kernel can reject links at *any* path component.
private func localPath(_ url: URL) -> String {
    let path = url.path
    if ["/var/", "/tmp/", "/etc/"].contains(where: path.hasPrefix) {
        return "/private" + path
    }
    return path
}

private struct Asset {
    let url: URL
    let mime: String

    func response(head: Bool, range: String?) -> HTTPResponse {
        // Reject links inserted between a scan and a request, including in
        // containing directories. Inspect the opened descriptor, not the path.
        let fd = open(localPath(url), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return .missing }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return .missing }
        let size = info.st_size
        var response = HTTPResponse(status: range == nil ? "200 OK" : "206 Partial Content",
                                    type: mime, length: size, extra: "Accept-Ranges: bytes\r\n")
        if let range {
            guard let span = HTTPRange.parse(range, length: size) else {
                return HTTPResponse(status: "416 Range Not Satisfiable",
                                    extra: "Content-Range: bytes */\(size)\r\n")
            }
            do { try file.seek(toOffset: UInt64(span.lowerBound)) } catch { return .missing }
            response.length = span.upperBound - span.lowerBound
            response.extra += "Content-Range: bytes \(span.lowerBound)-\(span.upperBound - 1)/\(size)\r\n"
        }
        if !head { response.stream = file }
        return response
    }
}

struct ServerRoutes {
    let prefix: String
    let webRoot: URL
    let catalog: Data
    private var assets: [String: Asset] = [:]

    init(prefix: String, webRoot: URL, items: [MediaItem], catalog: Data) {
        self.prefix = prefix
        self.webRoot = webRoot
        self.catalog = catalog
        var roots: [UUID: String] = [:]
        for item in items {
            let root = roots[item.folder.id] ?? localPath(item.folder.url.resolvingSymlinksInPath())
            roots[item.folder.id] = root
            guard item.url.isFileURL, localPath(item.url).hasPrefix(root == "/" ? "/" : root + "/"),
                  !item.url.pathComponents.contains(".."),
                  item.mimeType.hasPrefix("image/") || item.mimeType.hasPrefix("video/"),
                  !item.mimeType.contains(where: \.isNewline) else { continue }
            assets["media/\(item.id)"] = Asset(url: item.url, mime: item.mimeType)
            if let preview = item.preview, preview.isFileURL {
                assets["preview/\(item.id)"] = Asset(url: preview, mime: "image/jpeg")
            }
        }
    }

    func revokesAccess(from old: Self) -> Bool {
        old.assets.contains { assets[$0.key]?.url != $0.value.url }
    }

    func respond(to request: String) -> HTTPResponse {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0" else {
            return HTTPResponse(status: "400 Bad Request")
        }
        let head = parts[0] == "HEAD"
        guard head || parts[0] == "GET" else {
            return HTTPResponse(status: "405 Method Not Allowed", extra: "Allow: GET, HEAD\r\n")
        }
        let path = parts[1].prefix { $0 != "?" }
        guard path.hasPrefix(prefix) else { return .missing }
        let key = String(path.dropFirst(prefix.count))
        if key == "catalog" {
            return HTTPResponse(status: "200 OK", type: "application/json", length: Int64(catalog.count),
                                data: head ? nil : catalog)
        }
        if let asset = assets[key] {
            let ranges = lines.dropFirst().filter { $0.lowercased().hasPrefix("range:") }
            let range = ranges.isEmpty ? nil : ranges.map {
                $0.dropFirst(6).trimmingCharacters(in: .whitespaces)
            }.joined(separator: ",")
            return asset.response(head: head, range: range)
        }
        let name = key.isEmpty ? "index.html" : key
        let mime: String
        if name == "index.html" { mime = "text/html; charset=utf-8" }
        else if name.hasSuffix(".js") { mime = "text/javascript; charset=utf-8" }
        else if name.hasSuffix(".css") { mime = "text/css; charset=utf-8" }
        else if name.hasSuffix(".svg") { mime = "image/svg+xml" }
        else { return .missing }
        guard !name.hasPrefix("."), name.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0))
        }) else { return .missing }
        return Asset(url: webRoot.appendingPathComponent(name), mime: mime).response(head: head, range: nil)
    }
}

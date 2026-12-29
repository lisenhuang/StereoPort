import Foundation
import Network
import Security
import Synchronization

/// One rotating link path, reachable over either HTTP or HTTPS.
public final class SharingService: Sendable {
    private struct Session: Sendable {
        let id = UUID()
        let http = MediaServer()
        let https = MediaServer()
        var starting = true
        var pending: (items: [MediaItem], catalog: Data)?

        func retire() {
            http.retire()
            https.retire()
        }

        func update(items: [MediaItem], catalog: Data) {
            http.update(items: items, catalog: catalog)
            https.update(items: items, catalog: catalog)
        }
    }

    private struct StartupError: LocalizedError {
        let port: UInt16
        let underlying: any Error
        var errorDescription: String? {
            "Couldn’t start sharing on port \(port). \(underlying.localizedDescription)"
        }
    }

    private let session = Mutex<Session?>(nil)
    private let httpPort: UInt16
    private let httpsPort: UInt16

    public convenience init() { self.init(httpPort: 80, httpsPort: 443) }

    init(httpPort: UInt16, httpsPort: UInt16) {
        self.httpPort = httpPort
        self.httpsPort = httpsPort
    }

    public var isServing: Bool {
        session.withLock { current in
            guard let current, !current.starting else { return false }
            return current.http.isServing && current.https.isServing
        }
    }

    public nonisolated(nonsending) func start(
        address: String, identity: sec_identity_t, webRoot: URL, items: [MediaItem], catalog: Data
    ) async throws -> (http: URL, https: URL) {
        try Task.checkCancellation()
        let next = Session()
        session.withLock {
            $0?.retire()
            $0 = next
        }
        var port = httpPort
        do {
            let http = try await next.http.start(address: address, port: port, identity: nil, webRoot: webRoot,
                                                 items: items, catalog: catalog, sessionID: next.id)
            try Task.checkCancellation()
            port = httpsPort
            let https = try await next.https.start(address: address, port: port, identity: identity, webRoot: webRoot,
                                                   items: items, catalog: catalog, sessionID: next.id)
            try Task.checkCancellation()
            try session.withLock { current in
                guard current?.id == next.id else { throw CancellationError() }
                if !next.http.isServing { port = httpPort; throw URLError(.networkConnectionLost) }
                guard next.https.isServing else { throw URLError(.networkConnectionLost) }
                if let pending = current?.pending {
                    next.update(items: pending.items, catalog: pending.catalog)
                    current?.pending = nil
                }
                current?.starting = false
            }
            return (http, https)
        } catch {
            let replaced = session.withLock { current in
                guard current?.id == next.id else { return true }
                current?.retire()
                current = nil
                return false
            }
            if replaced || error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw StartupError(port: port, underlying: error)
        }
    }

    public func update(items: [MediaItem], catalog: Data) {
        session.withLock {
            if $0?.starting == true {
                $0?.pending = (items, catalog)
            } else {
                $0?.update(items: items, catalog: catalog)
            }
        }
    }

    public func stop() {
        session.withLock {
            $0?.retire()
            $0 = nil
        }
    }
}

/// All listener state and the registry of in-flight requests live on `queue`.
/// Individual connections perform disk and network I/O on their own queues.
public final class MediaServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "StereoPort.listener")
    private var listener: NWListener?
    private var startup: CheckedContinuation<URL, Error>?
    private var routes: ServerRoutes?
    private var clients: [ObjectIdentifier: HTTPClient] = [:]
    private let serving = Mutex(false)
    private var retired = false

    public init() {}

    public var isServing: Bool { serving.withLock { $0 } }

    deinit {
        listener?.cancel()
        clients.values.forEach { $0.connection.forceCancel() }
        startup?.resume(throwing: CancellationError())
    }

    /// Port zero requests a system-assigned port. Paired listeners share a session ID.
    public nonisolated(nonsending) func start(
        address: String, port: UInt16, identity: sec_identity_t?, webRoot: URL,
        items: [MediaItem], catalog: Data, sessionID: UUID = UUID()
    ) async throws -> URL {
        guard let ip = IPv4Address(address), ip.isLoopback || Connection.isPrivateIPv4(address),
              let requested = NWEndpoint.Port(rawValue: port) else { throw URLError(.badURL) }
        var tls: NWProtocolTLS.Options?
        if let identity {
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity)
            tls = options
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionDropTime = 30
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        let next: NWListener
        if (1..<1024).contains(port) {
            // macOS allows unprivileged low ports on a wildcard socket. Check the exact
            // destination of every connection before accepting it, including local traffic.
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            next = try NWListener(using: parameters, on: requested)
        } else {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: requested)
            next = try NWListener(using: parameters)
        }
        let scheme = tls == nil ? "http" : "https"
        let prefix = "/" + sessionID.uuidString.replacingOccurrences(of: "-", with: "").lowercased() + "/"
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self, next] in
                guard !retired else { return continuation.resume(throwing: CancellationError()) }
                shutDown()
                listener = next
                startup = continuation
                // SwiftPM's .build/debug and .build/release can themselves be symlinks.
                routes = ServerRoutes(prefix: prefix, webRoot: webRoot.resolvingSymlinksInPath(),
                                      items: items, catalog: catalog)
                next.newConnectionHandler = { [weak self, weak next] connection in
                    guard let self, let next, next === self.listener else { return connection.cancel() }
                    self.accept(connection, destination: ip)
                }
                next.stateUpdateHandler = { [weak self, weak next] state in
                    guard let self, let next, next === self.listener else { return }
                    switch state {
                    case .ready:
                        guard let bound = next.port else { return self.shutDown(error: URLError(.badURL)) }
                        let suffix = bound.rawValue == (scheme == "https" ? 443 : 80) ? "" : ":\(bound.rawValue)"
                        guard let url = URL(string: "\(scheme)://\(address)\(suffix)\(prefix)") else {
                            return self.shutDown(error: URLError(.badURL))
                        }
                        self.serving.withLock { $0 = true }
                        self.startup?.resume(returning: url)
                        self.startup = nil
                    case .failed(let error), .waiting(let error): self.shutDown(error: error)
                    case .cancelled: self.shutDown()
                    default: break
                    }
                }
                next.start(queue: queue)
            }
        }
    }

    public func update(items: [MediaItem], catalog: Data) {
        queue.async { [self] in
            guard let old = routes else { return }
            let next = ServerRoutes(prefix: old.prefix, webRoot: old.webRoot, items: items, catalog: catalog)
            if next.revokesAccess(from: old) { disconnectAll() }
            routes = next
        }
    }

    public func stop() {
        queue.async { [self] in shutDown() }
    }

    /// Session-scoped instances must not reopen if a concurrent stop won the race
    /// before start() submitted its work to this queue.
    fileprivate func retire() {
        queue.async { [self] in
            retired = true
            shutDown()
        }
    }

    private func shutDown(error: any Error = CancellationError()) {
        serving.withLock { $0 = false }
        startup?.resume(throwing: error)
        startup = nil
        listener?.cancel()
        listener = nil
        routes = nil
        disconnectAll()
    }

    private func disconnectAll() {
        clients.values.forEach { $0.connection.forceCancel() }
        clients.removeAll()
    }

    private func accept(_ connection: NWConnection, destination: IPv4Address) {
        // A peer's display string can contain a scope (e.g. "%en0").
        guard let routes, clients.count < 64,
              case let .hostPort(.ipv4(local), _)? = connection.currentPath?.localEndpoint,
              local.rawValue == destination.rawValue,
              case let .hostPort(.ipv4(peer), _) = connection.endpoint,
              peer.isLoopback || Connection.isPrivateIPv4(peer.rawValue.map(String.init).joined(separator: "."))
        else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        let client = HTTPClient(connection: connection)
        clients[id] = client
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                guard let self else { return }
                self.queue.async { self.clients.removeValue(forKey: id) }
            default: break
            }
        }
        client.start(routes: routes)
    }
}

/// Each client serves exactly one request. Keep only one video chunk in flight
/// so a paused headset or slow Wi-Fi does not cause unbounded read-ahead.
private final class HTTPClient: @unchecked Sendable {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "StereoPort.request")
    private var headers = Data()
    private var receivedRequest = false

    init(connection: NWConnection) { self.connection = connection }

    func start(routes: ServerRoutes) {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, !self.receivedRequest { self.connection.forceCancel() }
        }
        receive(routes: routes)
    }

    private func receive(routes: ServerRoutes) {
        let limit = 16 * 1024
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit - headers.count) {
            [weak self] data, _, complete, error in
            guard let self else { return }
            guard let data, error == nil else { return connection.cancel() }
            headers.append(data)
            if let end = headers.range(of: Data("\r\n\r\n".utf8))?.lowerBound,
               let request = String(data: headers[..<end], encoding: .utf8) {
                receivedRequest = true
                send(routes.respond(to: request))
            } else if complete || headers.count >= limit {
                connection.cancel()
            } else {
                receive(routes: routes)
            }
        }
    }

    private func send(_ response: HTTPResponse) {
        connection.send(content: response.header, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil { return connection.cancel() }
            if let file = response.stream {
                stream(file, remaining: response.length)
            } else if let data = response.data {
                connection.send(content: data, completion: .contentProcessed { [weak self] _ in
                    self?.connection.cancel()
                })
            } else {
                connection.cancel()
            }
        })
    }

    private func stream(_ file: FileHandle, remaining: Int64) {
        guard remaining > 0,
              let data = try? file.read(upToCount: Int(min(remaining, 256 * 1024))),
              !data.isEmpty else { return connection.cancel() }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            guard error == nil else { return connection.cancel() }
            stream(file, remaining: remaining - Int64(data.count))
        })
    }
}

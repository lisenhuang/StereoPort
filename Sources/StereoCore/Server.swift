import Foundation
import Network
import Security
import Synchronization

/// All listener state and the registry of in-flight requests live on `queue`.
/// Individual connections perform disk and network I/O on their own queues.
public final class MediaServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "StereoPort.listener")
    private var listener: NWListener?
    private var startup: CheckedContinuation<URL, Error>?
    private var routes: ServerRoutes?
    private var clients: [ObjectIdentifier: HTTPClient] = [:]
    private let serving = Mutex(false)

    public init() {}

    public var isServing: Bool { serving.withLock { $0 } }

    deinit {
        listener?.cancel()
        clients.values.forEach { $0.connection.forceCancel() }
        startup?.resume(throwing: CancellationError())
    }

    /// Port zero requests a system-assigned port. A new link is issued on every start.
    public nonisolated(nonsending) func start(
        address: String, port: UInt16, identity: sec_identity_t?, webRoot: URL,
        items: [MediaItem], catalog: Data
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
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: requested)
        parameters.allowLocalEndpointReuse = true
        let next = try NWListener(using: parameters)
        let scheme = tls == nil ? "http" : "https"
        let prefix = "/" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() + "/"
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self, next] in
                shutDown()
                listener = next
                startup = continuation
                // SwiftPM's .build/debug and .build/release can themselves be symlinks.
                routes = ServerRoutes(prefix: prefix, webRoot: webRoot.resolvingSymlinksInPath(),
                                      items: items, catalog: catalog)
                next.newConnectionHandler = { [weak self, weak next] connection in
                    guard let self, let next, next === self.listener else { return connection.cancel() }
                    self.accept(connection)
                }
                next.stateUpdateHandler = { [weak self, weak next] state in
                    guard let self, let next, next === self.listener else { return }
                    switch state {
                    case .ready:
                        guard let bound = next.port,
                              let url = URL(string: "\(scheme)://\(address):\(bound.rawValue)\(prefix)") else {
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

    private func accept(_ connection: NWConnection) {
        // A peer's display string can contain a scope (e.g. "%en0").
        guard let routes, clients.count < 64,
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

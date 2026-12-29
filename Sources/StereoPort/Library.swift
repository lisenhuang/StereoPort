import AppKit
import Observation
import StereoCore

enum Section: Hashable {
    case all, videos, images, stereo, panoramas, folder(UUID)

    func contains(_ item: MediaItem, format: MediaFormat) -> Bool {
        switch self {
        case .all: true
        case .videos: item.kind == .video
        case .images: item.kind == .image
        case .stereo: format.layout != .mono
        case .panoramas: format.projection != .flat
        case .folder(let id): item.folder.id == id
        }
    }
}

extension MediaFormat {
    var label: String {
        let depth = layout == .mono ? "2D" : "3D"
        switch projection {
        case .flat: return depth
        case .vr180: return "VR180 · " + depth
        case .vr360: return "360° · " + depth
        }
    }
}

@MainActor @Observable
final class Library {
    private(set) var folders: [SharedFolder] = []
    private(set) var items: [MediaItem] = []
    private(set) var overrides: [String: MediaFormat] = [:]
    private(set) var missing: Set<UUID> = []
    private(set) var link: URL?
    private(set) var secureLink: URL?
    private(set) var starting = false
    private(set) var progress: Int?
    private(set) var addresses = Connection.addresses()
    var selectedAddress = "" {
        didSet {
            if oldValue != selectedAddress { identity = nil }
        }
    }
    var identity: SharingIdentity?
    var section: Section = .all
    var query = ""
    var problem: String?
    var showNetwork = false
    var editing: MediaItem?

    @ObservationIgnored private let server = SharingService()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var session = UUID()
    @ObservationIgnored private var activity: NSObjectProtocol?

    var active: Bool { starting || link != nil }
    var visibleItems: [MediaItem] {
        items.filter {
            section.contains($0, format: format($0)) &&
                (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "folders") {
            folders = (try? JSONDecoder().decode([SharedFolder].self, from: data)) ?? []
        }
        if let data = defaults.data(forKey: "formats") {
            overrides = (try? JSONDecoder().decode([String: MediaFormat].self, from: data)) ?? [:]
        }
        selectedAddress = addresses.first ?? ""
    }

    func format(_ item: MediaItem) -> MediaFormat { overrides[item.id] ?? item.format }

    func save(_ format: MediaFormat?, for item: MediaItem) {
        overrides[item.id] = format
        defaults.set(try? JSONEncoder().encode(overrides), forKey: "formats")
        refreshCatalog()
    }

    func chooseFolders() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = true
        open.prompt = "Add folders"
        open.message = "All supported media in these folders and subfolders will be included when you share."
        if open.runModal() == .OK { add(open.urls) }
    }

    func add(_ urls: [URL]) {
        var next = folders
        for url in urls where url.isFileURL {
            let folder = SharedFolder(url: url.resolvingSymlinksInPath())
            guard (try? folder.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  !next.contains(where: { $0.url.path == folder.url.path }) else { continue }
            next.append(folder)
        }
        if next != folders { replaceFolders(next) }
    }

    func remove(_ folder: SharedFolder) {
        replaceFolders(folders.filter { $0.id != folder.id })
    }

    private func replaceFolders(_ newFolders: [SharedFolder]) {
        stop()
        folders = newFolders
        items.removeAll { !folders.contains($0.folder) }
        section = .all
        query = ""
        defaults.set(try? JSONEncoder().encode(folders), forKey: "folders")
        rescan()
    }

    func rescan() {
        scan?.cancel()
        missing = Set(folders.filter { !FileManager.default.isReadableFile(atPath: $0.url.path) }.map(\.id))
        guard !folders.isEmpty else { progress = nil; return }
        progress = 0
        let roots = folders
        let cache = URL.cachesDirectory.appending(path: "com.stereoport.mac/Previews")
        scan = Task {
            do {
                let result = try await MediaScanner.scan(folders: roots, previewDirectory: cache) { [weak self] count in
                    guard !Task.isCancelled else { return }
                    Task { @MainActor in
                        if let self, self.progress != nil { self.progress = count }
                    }
                }
                try Task.checkCancellation()
                items = result.sorted {
                    $0.modified == $1.modified ? $0.title.localizedStandardCompare($1.title) == .orderedAscending :
                        $0.modified > $1.modified
                }
                refreshCatalog()
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            progress = nil
        }
    }

    private func refreshCatalog() {
        guard link != nil else { return }
        do {
            server.update(items: items, catalog: try Catalog.encode(items, overrides: overrides))
        } catch {
            stop()
            problem = error.localizedDescription
        }
    }

    func checkNetwork() {
        let current = Connection.addresses()
        if addresses != current { addresses = current }
        if !current.contains(selectedAddress) {
            if active {
                stop()
                problem = "The network address changed. Check your Wi-Fi and start sharing again."
            }
            selectedAddress = current.first ?? ""
        } else if link != nil && !server.isServing {
            stop()
            problem = "The connection closed. Check the network and start sharing again."
        }
    }

    func start() async {
        guard !active, !items.isEmpty else { return }
        checkNetwork()
        guard !selectedAddress.isEmpty else {
            problem = "Connect this Mac to the same private Wi-Fi as your headset."
            return
        }
        guard let web = Bundle.main.url(forResource: "Web", withExtension: nil)
            ?? Bundle.module.url(forResource: "Web", withExtension: nil) else {
            problem = "Couldn’t locate the bundled headset site."
            return
        }
        let token = UUID()
        session = token
        starting = true
        do {
            let address = selectedAddress
            let credentials: SharingIdentity
            if let identity {
                credentials = identity
            } else {
                let password = UUID().uuidString
                let local = try await LocalCertificate.create(address: address, password: password)
                guard session == token else { return }
                credentials = try SharingIdentity(data: local.identity, password: password,
                                                  certificate: local.certificate, automatic: true)
                identity = credentials
            }
            let links = try await server.start(address: address, identity: credentials.tls,
                                               webRoot: web.resolvingSymlinksInPath(), items: items,
                                               catalog: Catalog.encode(items, overrides: overrides))
            guard session == token else { return }
            secureLink = links.https
            link = links.http
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled], reason: "Streaming local media to a headset")
            refreshCatalog()
        } catch {
            guard session == token else { return }
            problem = "Couldn’t share on \(selectedAddress). \(error.localizedDescription)"
        }
        starting = false
    }

    func stop() {
        session = UUID()
        server.stop()
        link = nil
        secureLink = nil
        starting = false
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}

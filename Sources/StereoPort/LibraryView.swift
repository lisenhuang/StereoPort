import SwiftUI
import StereoCore

extension Color {
    static let sea = Color(red: 0.52, green: 0.96, blue: 0.81)
    static let ink = Color(red: 0.054, green: 0.068, blue: 0.092)
    static let slate = Color(red: 0.086, green: 0.103, blue: 0.137)
    static let dim = Color(red: 0.64, green: 0.68, blue: 0.74)
}

struct PortMark: View {
    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.sea.opacity(1 - Double(i) * 0.28), lineWidth: 2.4)
                    .frame(width: 21, height: 24)
                    .offset(x: CGFloat(i - 1) * 7)
            }
        }
        .rotationEffect(.degrees(-12))
        .frame(width: 39, height: 35)
        .accessibilityHidden(true)
    }
}

struct LibraryView: View {
    @Bindable var library: Library
    @State private var targeted = false

    private var heading: String {
        switch library.section {
        case .all: "All media"
        case .videos: "Videos"
        case .images: "Photos"
        case .stereo: "3D media"
        case .panoramas: "VR180 & 360°"
        case .folder(let id): library.folders.first { $0.id == id }?.name ?? "Folder"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 219)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                toolbar
                if !library.folders.isEmpty {
                    SharingPanel(library: library)
                        .padding(.horizontal, 26).padding(.bottom, 23)
                }
                mediaGrid
            }
            .background(Color.ink)
        }
        .foregroundStyle(.white)
        .background(Color.slate)
        .ignoresSafeArea(edges: .top)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 20).stroke(Color.sea, lineWidth: 4).padding(7)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            library.add(urls)
            return true
        } isTargeted: { targeted = $0 }
        .sheet(isPresented: $library.showNetwork) { ConnectionSheet(library: library) }
        .sheet(item: $library.editing) { item in FormatSheet(library: library, item: item) }
        .alert("StereoPort", isPresented: Binding(get: { library.problem != nil },
                                                   set: { if !$0 { library.problem = nil } })) {
            Button("OK") { library.problem = nil }
        } message: { Text(library.problem ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                PortMark()
                Text("StereoPort").font(.system(size: 21, weight: .bold, design: .rounded))
            }
            .padding(.leading, 20).padding(.top, 52).padding(.bottom, 32)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    caption("Library")
                    row(.all, "square.grid.2x2", "All media")
                    row(.videos, "film", "Videos")
                    row(.images, "photo", "Photos")
                    row(.stereo, "cube", "3D media")
                    row(.panoramas, "pano", "VR180 & 360°")
                    caption("Folders").padding(.top, 28)
                    ForEach(library.folders) { folder in
                        row(.folder(folder.id), library.missing.contains(folder.id) ?
                            "exclamationmark.triangle" : "folder", folder.name)
                            .help(folder.url.path)
                            .contextMenu {
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                                }
                                Button("Remove from Library", role: .destructive) { library.remove(folder) }
                            }
                    }
                    Button(action: library.chooseFolders) {
                        Label("Add folder", systemImage: "plus.circle").padding(11)
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.sea)
                }
                .padding(.horizontal, 12)
            }
            Divider().padding(.horizontal, 18)
            Button { library.showNetwork = true } label: {
                HStack(spacing: 11) {
                    Image(systemName: "gearshape").font(.title3)
                    Text("Connection settings").font(.system(size: 13)).lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.dim).padding(18)
        }
        .font(.system(size: 14, weight: .medium))
        .background(Color.slate)
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(1.2)
            .foregroundStyle(Color.dim).padding(.leading, 12).padding(.bottom, 7)
    }

    private func row(_ section: Section, _ symbol: String, _ name: String) -> some View {
        let selected = library.section == section
        let count = library.items.count { section.contains($0, format: library.format($0)) }
        return Button {
            library.query = ""
            library.section = section
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol).frame(width: 18).font(.system(size: 15))
                Text(name).lineLimit(1)
                Spacer(minLength: 3)
                Text(String(count)).monospacedDigit().font(.callout).opacity(0.7)
            }
            .foregroundStyle(selected ? Color.sea : .white.opacity(0.88))
            .padding(.horizontal, 12).frame(height: 37)
            .background(selected ? Color.sea.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Text(heading).font(.system(size: 25, weight: .bold)).lineLimit(1)
            if let progress = library.progress {
                ProgressView().controlSize(.small)
                Text("Scanning \(progress)…").foregroundStyle(Color.dim)
            }
            Spacer()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.dim)
                TextField("Search media", text: $library.query).textFieldStyle(.plain)
                if !library.query.isEmpty {
                    Button { library.query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 11).frame(width: 192, height: 33)
            .background(.white.opacity(0.075), in: Capsule())
            Button(action: library.rescan) {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium))
                    .frame(width: 33, height: 33).background(.white.opacity(0.075), in: Circle())
            }
            .buttonStyle(.plain).disabled(library.progress != nil || library.folders.isEmpty)
            .help("Rescan library (⌘R)").accessibilityLabel("Rescan library")
        }
        .padding(.horizontal, 26).padding(.top, 27).padding(.bottom, 21)
    }

    @ViewBuilder private var mediaGrid: some View {
        let visible = library.visibleItems
        if visible.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: library.folders.isEmpty ? "folder.badge.plus" : "photo.on.rectangle.angled")
                    .font(.system(size: 47, weight: .light)).foregroundStyle(Color.sea)
                Text(library.folders.isEmpty ? "Build your headset library" :
                     library.progress == nil ? "No matching media" : "Looking for media…")
                    .font(.title2.bold())
                Text(library.folders.isEmpty ?
                     "Drop folders here to browse your Mac’s photos and videos in a headset.\nYou decide when to start sharing." :
                     "Check your search, folder permissions and connected drives.")
                    .multilineTextAlignment(.center).foregroundStyle(Color.dim).lineSpacing(4)
                Button(action: library.chooseFolders) {
                    Label("Add folder", systemImage: "plus")
                }.buttonStyle(SeaButton()).padding(.top, 8)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 50)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 18)], spacing: 22) {
                    ForEach(visible) { item in
                        MediaTile(item: item, format: library.format(item)) { library.editing = item }
                    }
                }.padding(.horizontal, 26).padding(.bottom, 24)
            }
            .id(library.section)
        }
    }
}

struct SeaButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
            .padding(.horizontal, 19).frame(height: 38)
            .background(Color.sea.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

struct Thumbnail: View {
    let item: MediaItem
    @State private var image: NSImage?

    var body: some View {
        Rectangle().fill(Color.slate)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    GeometryReader { bounds in
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: bounds.size.width, height: bounds.size.height)
                    }
                } else {
                    Image(systemName: item.kind == .video ? "film" : "photo")
                        .font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .task(id: item.preview) {
                guard let url = item.preview else { image = nil; return }
                let data = await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
                if !Task.isCancelled { image = data.flatMap { NSImage(data: $0) } }
            }
    }
}

private struct MediaTile: View {
    let item: MediaItem
    let format: MediaFormat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Thumbnail(item: item)
                    .overlay(alignment: .topLeading) {
                        Text(format.label).font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.black.opacity(0.59), in: Capsule()).padding(10)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 5) {
                            Image(systemName: item.kind == .video ? "play.fill" : "photo")
                            if item.kind == .video {
                                let seconds = Int(min(item.duration, 99_999_999))
                                Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
                            }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.black.opacity(0.65), in: Capsule()).padding(10)
                    }
                    .overlay { RoundedRectangle(cornerRadius: 13).stroke(hover ? Color.sea : .white.opacity(0.09)) }
                HStack {
                    Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "slider.horizontal.3").foregroundStyle(hover ? Color.sea : .dim)
                }.padding(.horizontal, 3)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("View details and edit format")
        .onHover { hover = $0 }
        .contextMenu {
            Button("Edit Format…", action: action)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}

import Foundation

public struct SharedFolder: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let url: URL
    public var name: String { url.lastPathComponent }

    public init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url.standardizedFileURL
    }
}

public enum MediaKind: String, Codable, Sendable { case video, image }
public enum Projection: String, Codable, Sendable, CaseIterable { case flat, vr180, vr360 }
public enum StereoLayout: String, Codable, Sendable, CaseIterable { case mono, sbs, tb }

public struct MediaFormat: Codable, Sendable, Equatable {
    public var projection: Projection
    public var layout: StereoLayout
    public var reversed: Bool
    public var half: Bool

    public init(projection: Projection = .flat, layout: StereoLayout = .mono,
                reversed: Bool = false, half: Bool = false) {
        self.projection = projection
        self.layout = layout
        self.reversed = reversed
        self.half = half
    }
}

public struct MediaItem: Identifiable, Sendable {
    public let id: String
    public let url: URL
    public let folder: SharedFolder
    public let title: String
    public let kind: MediaKind
    public let width: Int
    public let height: Int
    public let duration: Double
    public let modified: Date
    public let format: MediaFormat
    public let mimeType: String
    public let preview: URL?

    public init(id: String, url: URL, folder: SharedFolder, title: String, kind: MediaKind,
                width: Int, height: Int, duration: Double, modified: Date, format: MediaFormat,
                mimeType: String, preview: URL?) {
        self.id = id
        self.url = url
        self.folder = folder
        self.title = title
        self.kind = kind
        self.width = width
        self.height = height
        self.duration = duration
        self.modified = modified
        self.format = format
        self.mimeType = mimeType
        self.preview = preview
    }
}

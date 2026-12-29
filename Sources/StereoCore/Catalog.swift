import Foundation

/// This is the entire public metadata surface. Never encode private file URLs or bookmarks.
public enum Catalog {
    private struct Entry: Encodable {
        let id: String
        let title: String
        let kind: MediaKind
        let folder: String
        let folderID: UUID
        let width: Int
        let height: Int
        let duration: Double
        let modified: Double
        let format: MediaFormat
        let url: String
        let preview: String?
    }

    public static func encode(_ items: [MediaItem], overrides: [String: MediaFormat]) throws -> Data {
        let entries = items.map { item in
            Entry(id: item.id, title: item.title, kind: item.kind, folder: item.folder.name,
                  folderID: item.folder.id, width: item.width, height: item.height,
                  duration: item.duration.isFinite ? max(0, item.duration) : 0,
                  modified: item.modified.timeIntervalSince1970,
                  format: overrides[item.id] ?? item.format, url: "media/" + item.id,
                  preview: item.preview == nil ? nil : "preview/" + item.id)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try encoder.encode(entries)
    }
}

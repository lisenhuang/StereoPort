import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import StereoCore

struct ScannerTests {
    @Test func filenames() {
        func detect(_ name: String, _ width: Int = 1920, _ height: Int = 1080) -> MediaFormat {
            FormatDetector.detect(name: name, width: width, height: height).format
        }
        #expect(detect("A normal film") == MediaFormat())
        #expect(detect("360p Trailer") == MediaFormat())
        #expect(detect("Still", 4096, 2048) == MediaFormat()) // 2:1 alone is ambiguous
        #expect(detect("City-HSBS") == MediaFormat(layout: .sbs, half: true))
        #expect(detect("City-HSBS", 2048, 1024) == MediaFormat(layout: .sbs, half: true))
        #expect(detect("Night_full_SBS", 3840) == MediaFormat(layout: .sbs))
        #expect(detect("Mountain.Right-Left", 3840) == MediaFormat(layout: .sbs, reversed: true))
        #expect(detect("Sea.Over_Under", 1920, 2160) == MediaFormat(layout: .tb))
        #expect(detect("Water [Half BT]") == MediaFormat(layout: .tb, reversed: true, half: true))
        #expect(detect("Trip VR180", 5760, 2880) == MediaFormat(projection: .vr180, layout: .sbs))
        #expect(detect("Trip VR180RL") == MediaFormat(projection: .vr180, layout: .sbs, reversed: true))
        #expect(detect("Clouds 180 2D") == MediaFormat(projection: .vr180))
        #expect(detect("Snow 3D360", 4096, 4096) == MediaFormat(projection: .vr360, layout: .tb))
        #expect(detect("Street 360VR mono", 3840, 1920) == MediaFormat(projection: .vr360))
        #expect(detect("Forest 360 SBS", 7680, 1920) == MediaFormat(projection: .vr360, layout: .sbs))
        #expect(detect("Waterfall 180 OU", 2048, 4096) == MediaFormat(projection: .vr180, layout: .tb))
    }

    @Test func metadataOverridesConflictingFilename() {
        let result = FormatDetector.detect(name: "High_Tide_180_RL", width: 3840, height: 3840,
                                           tags: .init(projection: .vr360, layout: .tb))
        #expect(result.title == "High Tide")
        #expect(result.format == MediaFormat(projection: .vr360, layout: .tb))
    }

    @Test func inferStereoOnlyWhenThereIsEnoughDetail() throws {
        let frame = try pattern()
        let result = FormatDetector.detect(name: "Travel", width: 320, height: 160, frame: frame)
        #expect(result.format == MediaFormat(projection: .vr180, layout: .sbs))
        let flat = FormatDetector.detect(name: "Travel 2D", width: 320, height: 160, frame: frame)
        #expect(flat.format == MediaFormat())
        let blank = try pattern(blank: true)
        #expect(FormatDetector.detect(name: "Dark", width: 320, height: 160, frame: blank).format == MediaFormat())
    }

    @Test func scanNestedFolderOnlyOnceAndReusePreview() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent("Media")
        let nested = folder.appendingPathComponent("Clips")
        let previewDirectory = folder.appendingPathComponent("Previews")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        let image = nested.appendingPathComponent("City_VR180_SBS.PNG")
        let destination = try #require(CGImageDestinationCreateWithURL(
            image as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try pattern(), nil)
        try #require(CGImageDestinationFinalize(destination))
        try manager.copyItem(at: image, to: folder.appendingPathComponent(".hidden.png"))
        let package = folder.appendingPathComponent("Package.app")
        try manager.createDirectory(at: package, withIntermediateDirectories: true)
        try manager.copyItem(at: image, to: package.appendingPathComponent("inside.png"))
        try manager.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: image)
        try manager.createSymbolicLink(at: folder.appendingPathComponent("other"), withDestinationURL: nested)
        try Data("invalid".utf8).write(to: folder.appendingPathComponent("bad.png"))
        let folders = [SharedFolder(url: folder), SharedFolder(url: nested)]
        let items = try await MediaScanner.scan(folders: folders, previewDirectory: previewDirectory) { _ in }
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.kind == .image)
        #expect(item.mimeType == "image/png")
        #expect(item.title == "City")
        #expect(item.width == 320 && item.height == 160)
        #expect(item.format == MediaFormat(projection: .vr180, layout: .sbs))
        #expect(item.duration == 0)
        let preview = try #require(item.preview)
        let source = try #require(CGImageSourceCreateWithURL(preview as CFURL, nil))
        let eye = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(eye.width == 160 && eye.height == 160)
        let next = try await MediaScanner.scan(folders: folders, previewDirectory: previewDirectory) { _ in }
        #expect(next.map(\.id) == [item.id])
        #expect(next.first?.preview == preview)
    }

    @Test func replacedRootCannotRedirectScan() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let shared = SharedFolder(url: root.appendingPathComponent("Shared"))
        let privateFolder = root.appendingPathComponent("Private")
        try manager.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        let image = privateFolder.appendingPathComponent("Other.png")
        let destination = try #require(CGImageDestinationCreateWithURL(
            image as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try pattern(), nil)
        try #require(CGImageDestinationFinalize(destination))
        try manager.createSymbolicLink(at: shared.url, withDestinationURL: privateFolder)
        let items = try await MediaScanner.scan(
            folders: [shared], previewDirectory: root.appendingPathComponent("Cache")
        ) { _ in }
        #expect(items.isEmpty)
    }

    private func pattern(blank: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
        if !blank {
            context.setFillColor(gray: 1, alpha: 1)
            for x in [0, 160] {
                context.fill(CGRect(x: x + 16, y: 20, width: 64, height: 90))
            }
        }
        return try #require(context.makeImage())
    }
}

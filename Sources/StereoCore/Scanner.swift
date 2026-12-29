import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MediaScanner {
    private static let mediaTypes: [String: (MediaKind, String)] = [
        "jpg": (.image, "image/jpeg"), "jpeg": (.image, "image/jpeg"),
        "png": (.image, "image/png"), "gif": (.image, "image/gif"),
        "heic": (.image, "image/heic"), "heif": (.image, "image/heif"),
        "webp": (.image, "image/webp"), "avif": (.image, "image/avif"),
        "mp4": (.video, "video/mp4"), "m4v": (.video, "video/mp4"),
        "mov": (.video, "video/quicktime"), "webm": (.video, "video/webm")
    ]

    /// Only decode one preview at a time, even across very large folders.
    /// Inaccessible volumes and individual unreadable files are skipped.
    @concurrent
    public static func scan(folders: [SharedFolder], previewDirectory: URL,
                            progress: @Sendable (Int) -> Void) async throws -> [MediaItem] {
        let manager = FileManager.default
        try Task.checkCancellation()
        try manager.createDirectory(at: previewDirectory, withIntermediateDirectories: true)
        let cache = previewDirectory.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
            .fileSizeKey, .isHiddenKey, .isPackageKey
        ]
        var items = [MediaItem]()
        var seen = Set<String>()
        for folder in folders {
            try Task.checkCancellation()
            // The app records canonical roots when the user adds a folder.
            // A symlink replacing that folder must not redirect a later scan.
            let root = folder.url.resolvingSymlinksInPath()
            guard root.isFileURL, root.path == folder.url.path, root.path != cache.path,
                  let files = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            while let url = files.nextObject() as? URL {
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isSymbolicLink != true, values.isHidden != true,
                      values.isPackage != true,
                      url.lastPathComponent != cache.lastPathComponent || url.standardizedFileURL.path != cache.path else {
                    files.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true, let size = values.fileSize, size > 0,
                      let (kind, mime) = mediaTypes[url.pathExtension.lowercased()],
                      seen.insert(url.path).inserted else { continue }

                let modified = values.contentModificationDate ?? .distantPast
                let id = digest(url.path)
                let stem = digest("v1|\(id)|\(size)|\(modified.timeIntervalSinceReferenceDate)")
                let preview = cache.appendingPathComponent(stem + ".jpg")
                let details = cache.appendingPathComponent(stem + ".json")
                let record: Record
                if let data = try? Data(contentsOf: details),
                   let cached = try? JSONDecoder().decode(Record.self, from: data),
                   manager.fileExists(atPath: preview.path) {
                    record = cached
                } else {
                    guard let sample = await inspect(url, kind: kind) else { continue }
                    try Task.checkCancellation()
                    let result = FormatDetector.detect(name: url.deletingPathExtension().lastPathComponent,
                                                       width: sample.width, height: sample.height,
                                                       tags: sample.tags, frame: sample.frame)
                    record = Record(width: sample.width, height: sample.height, duration: sample.duration,
                                    title: result.title, format: result.format)
                    if let frame = sample.frame, let jpeg = jpeg(frame, format: result.format) {
                        try? jpeg.write(to: preview, options: .atomic)
                        try? JSONEncoder().encode(record).write(to: details, options: .atomic)
                    }
                }
                items.append(MediaItem(id: id, url: url, folder: folder, title: record.title, kind: kind,
                                       width: record.width, height: record.height, duration: record.duration,
                                       modified: modified, format: record.format, mimeType: mime,
                                       preview: manager.fileExists(atPath: preview.path) ? preview : nil))
                progress(items.count)
            }
        }
        try Task.checkCancellation()
        return items
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private struct Record: Codable {
        let width, height: Int
        let duration: Double
        let title: String
        let format: MediaFormat
    }

    private struct Sample {
        let width, height: Int
        let duration: Double
        let tags: FormatDetector.Tags
        let frame: CGImage?
    }

    private static func inspect(_ url: URL, kind: MediaKind) async -> Sample? {
        switch kind {
        case .image:
            return autoreleasepool { inspectImage(url) }
        case .video:
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (size, transform, descriptions) = try? await track.load(
                    .naturalSize, .preferredTransform, .formatDescriptions
                  ) else {
                // Safari and other browsers may play WebM even if AVFoundation
                // cannot extract a frame. Check the EBML signature first.
                guard url.pathExtension.lowercased() == "webm",
                      let file = try? FileHandle(forReadingFrom: url) else { return nil }
                defer { try? file.close() }
                guard (try? file.read(upToCount: 4)) == Data([0x1a, 0x45, 0xdf, 0xa3]) else { return nil }
                return Sample(width: 0, height: 0, duration: 0, tags: .init(), frame: nil)
            }
            let transformed = size.applying(transform)
            guard transformed.width.isFinite, transformed.height.isFinite,
                  abs(transformed.width) < 1_000_000, abs(transformed.height) < 1_000_000 else { return nil }
            let seconds = (try? await asset.load(.duration).seconds) ?? 0
            let duration = seconds.isFinite ? max(0, seconds) : 0
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            let time = CMTime(seconds: min(15, duration * 0.12), preferredTimescale: 600)
            var frame = try? await generator.image(at: time).image
            if frame == nil && !Task.isCancelled {
                frame = try? await generator.image(at: .zero).image
            }
            return Sample(width: Int(abs(transformed.width).rounded()),
                          height: Int(abs(transformed.height).rounded()), duration: duration,
                          tags: videoTags(descriptions.first), frame: frame)
        }
    }

    private static func videoTags(_ description: CMFormatDescription?) -> FormatDetector.Tags {
        var tags = FormatDetector.Tags()
        guard let description else { return tags }
        func value(_ key: CFString) -> String? {
            CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
        }
        let projection = value(kCMFormatDescriptionExtension_ProjectionKind)
        if projection == kCMFormatDescriptionProjectionKind_HalfEquirectangular as String {
            tags.projection = .vr180
        } else if projection == kCMFormatDescriptionProjectionKind_Equirectangular as String {
            tags.projection = .vr360
        } else if projection == kCMFormatDescriptionProjectionKind_Rectilinear as String {
            tags.projection = .flat
        }
        let packing = value(kCMFormatDescriptionExtension_ViewPackingKind)
        if packing == kCMFormatDescriptionViewPackingKind_SideBySide as String {
            tags.layout = .sbs
        } else if packing == kCMFormatDescriptionViewPackingKind_OverUnder as String {
            tags.layout = .tb
        } else {
            // Multi-layer HEVC is not a packed stereo frame. Browser texture
            // decoding exposes the primary view, so don't slice it in half.
            if CMFormatDescriptionGetExtension(
                description, extensionKey: kCMFormatDescriptionExtension_HasRightStereoEyeView
            ) as? Bool == true { tags.layout = .mono }
        }
        return tags
    }

    private static func inspectImage(_ url: URL) -> Sample? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let rotated = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        var tags = FormatDetector.Tags()
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) {
            func pano(_ key: String) -> String? {
                CGImageMetadataCopyStringValueWithPath(metadata, nil, ("GPano:" + key) as CFString) as String?
            }
            if pano("ProjectionType") == "equirectangular" {
                let full = Int(pano("FullPanoWidthPixels") ?? "") ?? 0
                let cropped = Int(pano("CroppedAreaImageWidthPixels") ?? "") ?? w
                tags.projection = full > 0 && cropped > 0 && Double(cropped) / Double(full) == 0.5
                    ? .vr180 : .vr360
            }
        }
        if let groups = properties[kCGImagePropertyGroups] as? [[CFString: Any]],
           groups.contains(where: { $0[kCGImagePropertyGroupType] as? String == kCGImagePropertyGroupTypeStereoPair as String }) {
            tags.layout = .mono
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1280
        ]
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        else { return nil }
        return Sample(width: rotated ? h : w, height: rotated ? w : h, duration: 0, tags: tags, frame: frame)
    }

    /// Show the left eye and restore squeezed dimensions in half-packed files.
    private static func jpeg(_ frame: CGImage, format: MediaFormat) -> Data? {
        let horizontal = format.layout == .sbs
        let vertical = format.layout == .tb
        let w = frame.width / (horizontal ? 2 : 1)
        let h = frame.height / (vertical ? 2 : 1)
        let rect = CGRect(x: horizontal && format.reversed ? w : 0,
                          y: vertical && format.reversed ? h : 0, width: w, height: h)
        guard w > 0, h > 0, let eye = frame.cropping(to: rect) else { return nil }
        let width = w * (horizontal && format.half ? 2 : 1)
        let height = h * (vertical && format.half ? 2 : 1)
        let scale = min(1, 640.0 / Double(max(width, height)))
        let dw = max(1, Int(Double(width) * scale))
        let dh = max(1, Int(Double(height) * scale))
        guard let context = CGContext(data: nil, width: dw, height: dh, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(eye, in: CGRect(x: 0, y: 0, width: dw, height: dh))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

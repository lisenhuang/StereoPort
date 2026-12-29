import CoreGraphics
import Foundation

/// Container tags take precedence over the filename. Only guess from the
/// pixels if the author didn't specify a layout.
struct FormatDetector {
    struct Tags {
        var projection: Projection?
        var layout: StereoLayout?
    }

    private static let patterns: [(String, String)] = [
        (#"side[ ._-]*by[ ._-]*side"#, "sbs"),
        (#"left[ ._-]*right"#, "lr"), (#"right[ ._-]*left"#, "rl"),
        (#"(?:top[ ._-]*(?:and[ ._-]*)?bottom|over[ ._-]*under)"#, "tb"),
        (#"(?:bottom[ ._-]*top|under[ ._-]*over)"#, "bt"),
        (#"vr[ ._-]*(180|360)(sbs|lr|rl|tb|bt|ou|3d)"#, "vr$1 $2"),
        (#"vr[ ._-]*(180|360)"#, "vr$1"),
        (#"(180|360)[ ._-]*vr"#, "vr$1"),
        (#"(?:3d|stereo)[ ._-]*(180|360)"#, "3d vr$1"),
        (#"(180|360)(sbs|lr|rl|tb|bt|ou|3d)"#, "$1 $2"),
        (#"(sbs|lr|rl|tb|bt|ou)(180|360)"#, "$1 $2"),
        (#"(?:half|h)[ ._-]*(sbs|tb|ou|tab)"#, "half $1"),
        (#"(?:full|f)[ ._-]*(sbs|tb|ou|tab)"#, "full $1")
    ]

    static func detect(name: String, width: Int, height: Int,
                       tags: Tags = Tags(), frame: CGImage? = nil) -> (title: String, format: MediaFormat) {
        var normalized = name
        for (pattern, replacement) in patterns {
            normalized = normalized.replacingOccurrences(
                of: #"(?i)(?<![a-z0-9])"# + pattern + #"(?![a-z0-9])"#,
                with: replacement, options: .regularExpression)
        }
        let tokens = normalized.components(separatedBy: CharacterSet(charactersIn: "_ .-[]()°º"))
            .filter { !$0.isEmpty }
        let words = Set(tokens.map { $0.lowercased() })
        func has(_ hints: String...) -> Bool { !words.isDisjoint(with: hints) }

        let ratio = Double(width) / Double(max(height, 1))
        let sphere = abs(ratio - 2) < 0.06
        let square = abs(ratio - 1) < 0.04
        let mono = has("mono", "2d")
        let sbs = has("sbs", "lr", "rl")
        let tb = has("tb", "bt", "ou", "uo", "tab")
        let stereo = has("3d", "stereo")
        var projection = tags.projection
        var layout = tags.layout
        if projection == nil {
            if has("vr180", "180") { projection = .vr180 }
            else if has("vr360", "360", "equirectangular") { projection = .vr360 }
            else if has("flat") || ((sbs || tb) && has("half", "full")) { projection = .flat }
        }
        if layout == nil {
            if mono { layout = .mono }
            else if sbs { layout = .sbs }
            else if tb { layout = .tb }
        }

        if layout == nil {
            if let frame, let sample = Sample(frame) {
                layout = sample.stereo
                if projection == nil && sphere && layout == nil && sample.hasSphericalSeam {
                    projection = .vr360
                }
            }
        }
        if layout == nil {
            if stereo {
                layout = projection == .vr360 && ratio < 3 ? .tb : .sbs
            } else if projection == .vr180 && !square {
                layout = .sbs
            } else if projection == .vr360 && square {
                layout = .tb
            }
        }
        if projection == nil {
            if sphere && layout == .sbs { projection = .vr180 }
            else if (square && layout == .tb) || (abs(ratio - 4) < 0.1 && layout == .sbs) {
                projection = .vr360
            }
        }
        let packed = layout != nil && layout != .mono
        let reversed = layout == .sbs ? has("rl") : has("bt", "uo")
        let squeezed = has("half") || (!has("full") && (1.25...2.45).contains(ratio))
        let format = MediaFormat(projection: projection ?? .flat, layout: layout ?? .mono,
                                 reversed: packed && reversed,
                                 half: packed && (projection ?? .flat) == .flat && squeezed)

        var hints: Set<String> = [
            "vr180", "vr360", "3d", "2d", "mono", "stereo", "sbs", "lr", "rl", "tb", "bt", "ou", "uo", "tab",
            "180", "360", "equirectangular"
        ]
        if packed { hints.formUnion(["half", "full", "flat"]) }
        let title = tokens.filter { !hints.contains($0.lowercased()) }.joined(separator: " ")
        return (title.isEmpty ? name : title, format)
    }

    /// Compare the two candidate eye images at low resolution. A low RMS
    /// difference is meaningful only if there's enough texture to compare.
    private struct Sample {
        private static let size = 64
        private let pixels: [UInt8]

        init?(_ image: CGImage) {
            let n = Self.size
            var data = [UInt8](repeating: 0, count: n * n)
            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: n, height: n,
                                              bitsPerComponent: 8, bytesPerRow: n,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
                return true
            }
            guard drawn else { return nil }
            pixels = data
        }

        private func difference(_ a: Int, _ b: Int) -> Double {
            let delta = Double(pixels[a]) - Double(pixels[b])
            return delta * delta
        }

        var stereo: StereoLayout? {
            let n = Self.size
            var lr = 0.0, tb = 0.0, horizontal = 0.0, vertical = 0.0
            for i in pixels.indices {
                lr += difference(i, i ^ (n / 2))
                tb += difference(i, i ^ (n * n / 2))
                horizontal += difference(i, i ^ (n / 4))
                vertical += difference(i, i ^ (n * n / 4))
            }
            let minimum = Double(pixels.count) * 24 * 24
            if horizontal > minimum && lr < horizontal * 0.12 && lr < tb * 0.5 { return .sbs }
            if vertical > minimum && tb < vertical * 0.12 && tb < lr * 0.5 { return .tb }
            return nil
        }

        /// A wide frame alone is ambiguous. For a mono panorama also check
        /// that the edges meet and the top and bottom converge towards poles.
        var hasSphericalSeam: Bool {
            let n = Self.size
            var seam = 0.0, poles = 0.0, scene = 0.0
            for i in 0..<n {
                seam += difference(i * n, i * n + n - 1)
                poles += difference(i, i ^ (n / 2))
                poles += difference(i + n * (n - 1), (i ^ (n / 2)) + n * (n - 1))
                scene += difference(i * n + n / 4, i * n + 3 * n / 4)
            }
            return scene > Double(n * 32 * 32) && seam < scene * 0.12 && poles < scene * 0.24
        }
    }
}

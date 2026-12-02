import CoreGraphics
import ImageIO
import UIKit

/// Makes an overhead picture of the yard from the stills kept on the walk: each still is laid onto
/// the ground where it was taken. In effect the user's own drone photo, in the plan's own axes.
/// Ground more than a few metres from the path is left clear (transparent).
enum GroundMosaic {
    struct Result {
        var image: CGImage
        var grid: MosaicGrid
        /// Share of the picture that was seen, 0…1.
        var covered: Double
    }

    /// Builds the picture. Slow (seconds): call off the main thread. `progress` gets 0…1.
    static func build(folder: URL, track: OutdoorTrack, transform: PlanTransform, reach: Double = 4,
                      progress: ((Double) -> Void)? = nil) -> Result? {
        guard !track.keys.isEmpty else { return nil }
        let path = track.keys.map { transform.apply(Point2($0.camera.position.x, $0.camera.position.z)) }
        guard let grid = MosaicGrid.fit(path: path, reach: reach, scale: 0.025, maxSide: 2400) else { return nil }
        let w = grid.width, h = grid.height
        guard w > 4, h > 4, w * h <= 2400 * 2400 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        var best = [Float](repeating: .greatestFiniteMagnitude, count: w * h)
        let cs = cos(transform.angle), sn = sin(transform.angle)
        let pivot = transform.pivot, shift = transform.shift
        var seen = 0

        for (n, key) in track.keys.enumerated() {
            progress?(Double(n) / Double(track.keys.count))
            guard let still = Still(url: folder.appendingPathComponent(key.file)) else { continue }
            // The still may have been saved at a slightly different size than recorded.
            var cam = key.camera
            let sx = Double(still.width) / max(cam.width, 1), sy = Double(still.height) / max(cam.height, 1)
            cam.fx *= sx; cam.cx *= sx; cam.fy *= sy; cam.cy *= sy
            cam.width = Double(still.width); cam.height = Double(still.height)
            guard let win = grid.window(around: path[n], reach: reach) else { continue }
            for row in win.rows {
                let py = grid.origin.y + (Double(row) + 0.5) * grid.scale
                for col in win.cols {
                    let px = grid.origin.x + (Double(col) + 0.5) * grid.scale
                    // Plan → scan: the reverse of the plan's turn and shift.
                    let dx = px + shift.x - pivot.x, dy = py + shift.y - pivot.y
                    let x = pivot.x + dx * cs + dy * sn, z = pivot.y - dx * sn + dy * cs
                    guard let hit = cam.pixel(x: x, z: z, groundY: key.groundY, maxRange: reach) else { continue }
                    let i = row * w + col
                    let r = Float(hit.range)
                    guard r < best[i] else { continue }
                    if best[i] == .greatestFiniteMagnitude { seen += 1 }
                    best[i] = r
                    let s = (Int(hit.v.rounded()) * still.width + Int(hit.u.rounded())) * 4
                    guard s >= 0, s + 2 < still.bytes.count else { continue }
                    pixels[i * 4] = still.bytes[s]
                    pixels[i * 4 + 1] = still.bytes[s + 1]
                    pixels[i * 4 + 2] = still.bytes[s + 2]
                    pixels[i * 4 + 3] = 255
                }
            }
        }
        progress?(1)
        guard seen > 400 else { return nil }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return Result(image: image, grid: grid, covered: Double(seen) / Double(w * h))
    }

    /// A still's pixels as RGBA bytes.
    private struct Still {
        var width: Int
        var height: Int
        var bytes: [UInt8]

        init?(url: URL) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let w = image.width, h = image.height
            guard w > 8, h > 8, w * h <= 4_000_000, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var data = [UInt8](repeating: 0, count: w * h * 4)
            let ok: Bool = data.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            width = w; height = h; bytes = data
        }
    }

    /// The picture on white, no larger than `maxSide` on its long side, as a JPEG for the AI.
    /// Returns the data and how many picture pixels one sent pixel covers.
    static func jpeg(_ image: CGImage, crop: CGRect? = nil, maxSide: CGFloat = 1568) -> (data: Data, scale: Double)? {
        let source = crop.flatMap { image.cropping(to: $0) } ?? image
        let longest = CGFloat(max(source.width, source.height))
        let k = min(1, maxSide / max(longest, 1))
        let size = CGSize(width: max(1, (CGFloat(source.width) * k).rounded()), height: max(1, (CGFloat(source.height) * k).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: format).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: source).draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = out.jpegData(compressionQuality: 0.8) else { return nil }
        return (data, Double(source.width) / Double(size.width))
    }
}

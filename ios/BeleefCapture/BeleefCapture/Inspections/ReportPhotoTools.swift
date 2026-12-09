import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// Small jobs on report photos: a date stamped into the file, faces blurred for a lived-in home,
/// and a size that keeps a long report's PDF from running out of memory.
enum ReportPhotoTools {
    private static let context = CIContext()

    /// JPEG data with the date and time the picture was taken written into it.
    static func jpeg(_ image: UIImage, taken: Date, quality: CGFloat = 0.8, location: (latitude: Double, longitude: Double)? = nil) -> Data? {
        guard let plain = image.jpegData(compressionQuality: quality),
              let source = CGImageSourceCreateWithData(plain as CFData, nil) else { return image.jpegData(compressionQuality: quality) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let stamp = f.string(from: taken)
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: stamp, kCGImagePropertyExifDateTimeDigitized: stamp]
        let tiff: [CFString: Any] = [kCGImagePropertyTIFFDateTime: stamp, kCGImagePropertyTIFFSoftware: "Beleef Capture"]
        var properties: [CFString: Any] = [kCGImagePropertyExifDictionary: exif, kCGImagePropertyTIFFDictionary: tiff]
        if let location {
            let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: abs(location.latitude),
                                        kCGImagePropertyGPSLatitudeRef: location.latitude < 0 ? "S" : "N",
                                        kCGImagePropertyGPSLongitude: abs(location.longitude),
                                        kCGImagePropertyGPSLongitudeRef: location.longitude < 0 ? "W" : "E"]
            properties[kCGImagePropertyGPSDictionary] = gps
        }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return plain }
        CGImageDestinationAddImageFromSource(destination, source, 0, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (out as Data) : plain
    }

    /// The picture no larger than `side` on its longer edge. Photos in a PDF cell don't need more.
    static func fitted(_ image: UIImage, side: CGFloat = 1100) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > side, longest > 0 else { return image }
        let scale = side / longest
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// The picture no larger than `side` on its longer edge, as a JPEG-backed image, so a PDF keeps it
    /// as JPEG at this quality instead of storing every pixel (what made long reports 100 MB and more).
    static func compressed(_ image: UIImage, side: CGFloat = 1280, quality: CGFloat = 0.6) -> UIImage {
        let small = fitted(image, side: side)
        guard let data = small.jpegData(compressionQuality: quality), let jpeg = UIImage(data: data) else { return small }
        return jpeg
    }

    /// The picture's upright size in pixels, read from the file without decoding it. Nil when unreadable.
    static func pixelSize(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// The picture cropped to fill `size` (points) with no bars, centred, at `scale` pixels a point,
    /// as a JPEG-backed image so a PDF keeps it small.
    static func filled(_ image: UIImage, to size: CGSize, scale: CGFloat = 2, quality: CGFloat = 0.72) -> UIImage {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return image }
        let px = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let s = max(px.width / image.size.width, px.height / image.size.height)
        let drawn = CGSize(width: image.size.width * s, height: image.size.height * s)
        let origin = CGPoint(x: (px.width - drawn.width) / 2, y: (px.height - drawn.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let out = UIGraphicsImageRenderer(size: px, format: format).image { _ in image.draw(in: CGRect(origin: origin, size: drawn)) }
        guard let data = out.jpegData(compressionQuality: quality), let jpeg = UIImage(data: data) else { return out }
        return jpeg
    }

    /// The same picture with every face found in it blurred. Returns the picture unchanged when none is found.
    static func facesBlurred(_ image: UIImage) -> UIImage {
        let upright = fitted(image, side: 1600)
        guard let cg = upright.cgImage else { return image }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        let faces = request.results ?? []
        guard !faces.isEmpty else { return upright }
        let base = CIImage(cgImage: cg)
        let extent = base.extent
        let blurred = base.clampedToExtent().applyingGaussianBlur(sigma: max(extent.width, extent.height) / 40).cropped(to: extent)
        var result = base
        for face in faces {
            // Vision's box is in 0...1 with the origin at the bottom left, as Core Image has it.
            let box = face.boundingBox
            let rect = CGRect(x: box.minX * extent.width, y: box.minY * extent.height,
                              width: box.width * extent.width, height: box.height * extent.height).insetBy(dx: -box.width * extent.width * 0.2,
                                                                                                             dy: -box.height * extent.height * 0.25)
            result = blurred.cropped(to: rect.intersection(extent)).composited(over: result)
        }
        guard let out = context.createCGImage(result, from: extent) else { return upright }
        return UIImage(cgImage: out)
    }
}

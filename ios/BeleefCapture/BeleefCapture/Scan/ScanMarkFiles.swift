import CoreImage
import UIKit

/// The stills, pins and counts behind press-and-hold labelling on the scan screen.
enum ScanMarkFiles {
    /// Where stills wait until the scan becomes a home.
    static var pendingFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PendingScanMarks", isDirectory: true)
    }

    private static let context = CIContext()

    /// Saves the camera picture at the moment something was marked. Returns the file's name, or nil.
    static func save(_ buffer: CVPixelBuffer, id: UUID) -> String? {
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let side = max(image.extent.width, image.extent.height)
        let scaled = side > 1280 ? image.transformed(by: CGAffineTransform(scaleX: 1280 / side, y: 1280 / side)) : image
        guard let cg = context.createCGImage(scaled, from: scaled.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8) else { return nil }
        let name = id.uuidString + ".jpg"
        let folder = pendingFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try data.write(to: folder.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }

    static func remove(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: pendingFolder.appendingPathComponent(name))
    }

    /// A ring that spreads from where the finger was held.
    static func ripple(in view: UIView, at point: CGPoint) {
        let ring = UIView(frame: CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28))
        ring.layer.cornerRadius = 14
        ring.layer.borderColor = UIColor.white.cgColor
        ring.layer.borderWidth = 2
        ring.isUserInteractionEnabled = false
        view.addSubview(ring)
        UIView.animate(withDuration: 0.6, delay: 0, options: .curveEaseOut) {
            ring.transform = CGAffineTransform(scaleX: 3.2, y: 3.2)
            ring.alpha = 0
        } completion: { _ in
            ring.removeFromSuperview()
        }
    }

    /// The label that stays on a marked thing in the camera view. Empty until it is named.
    static func pin() -> UILabel {
        let pin = UILabel()
        pin.text = "  •  "
        pin.font = .systemFont(ofSize: 13, weight: .semibold)
        pin.textColor = .black
        pin.backgroundColor = .white
        pin.layer.cornerRadius = 12
        pin.layer.masksToBounds = true
        pin.textAlignment = .center
        pin.isUserInteractionEnabled = false
        pin.sizeToFit()
        pin.frame.size.height = 24
        pin.isHidden = true
        return pin
    }

    private static let countsKey = "scanMarkLabelCounts"

    /// How often each label has been used, to offer the usual ones first.
    static var counts: [String: Int] {
        (UserDefaults.standard.dictionary(forKey: countsKey) as? [String: Int]) ?? [:]
    }

    static func count(_ label: String) {
        var all = counts
        // "fireplace" and "Fireplace" are one label, kept as first typed.
        let key = all.keys.first { $0.lowercased() == label.lowercased() } ?? label
        all[key] = (all[key] ?? 0) + 1
        UserDefaults.standard.set(all, forKey: countsKey)
    }

    static var suggestions: [String] { MarkCatalog.suggestions(counts: counts) }
}

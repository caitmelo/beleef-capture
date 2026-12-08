import AVFoundation
import QuartzCore
import UIKit

/// The walk-through as a video anyone can play: the room name and the report's bubbles and noted
/// areas drawn into the picture, so nothing can be moved or changed. The rooms are listed, with the
/// moment each starts, in the file's description.
enum WalkthroughShare {
    /// Writes the video to a temporary MP4. Nil when there is no video or it couldn't be written.
    static func export(_ report: ConditionReport) async -> URL? {
        let source = InspectionStore.videoURL(report.id)
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let turn = try? await track.load(.preferredTransform),
              let duration = try? await asset.load(.duration), duration.seconds > 0 else { return nil }

        let composition = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: duration)
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? video.insertTimeRange(range, of: track, at: .zero)) != nil else { return nil }
        if let sound = try? await asset.loadTracks(withMediaType: .audio).first,
           let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? audio.insertTimeRange(range, of: sound, at: .zero)
        }

        // Upright, as it was filmed.
        let box = CGRect(origin: .zero, size: natural).applying(turn)
        let size = CGSize(width: abs(box.width).rounded(), height: abs(box.height).rounded())
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layerInstruction.setTransform(turn.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = range
        instruction.layerInstructions = [layerInstruction]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = size
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]

        let parent = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        parent.isGeometryFlipped = true
        let picture = CALayer()
        picture.frame = parent.frame
        let overlay = CALayer()
        overlay.frame = parent.frame
        parent.addSublayer(picture)
        parent.addSublayer(overlay)
        drawMarkers(on: overlay, report: report, size: size, length: duration.seconds)
        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: picture, in: parent)

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(report.fileName(suffix: "mp4"))
        try? FileManager.default.removeItem(at: out)
        session.outputURL = out
        session.outputFileType = .mp4
        session.videoComposition = videoComposition
        session.metadata = metadata(report)
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        return session.status == .completed ? out : nil
    }

    /// "0:00 Entrance / hall", one line a room, in the order filmed.
    static func chapters(_ report: ConditionReport) -> String {
        (report.roomSpans ?? []).map { "\(clock($0.start)) \($0.room)" }.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private static func metadata(_ report: ConditionReport) -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m
        }
        let title = [report.address, report.displayTitle].filter { !$0.isEmpty }.joined(separator: " · ")
        var items = [item(.commonIdentifierTitle, title.isEmpty ? "Walk-through" : "Walk-through · \(title)")]
        let rooms = chapters(report)
        if !rooms.isEmpty { items.append(item(.commonIdentifierDescription, "Rooms:\n" + rooms)) }
        return items
    }

    // MARK: Drawing

    private static func drawMarkers(on overlay: CALayer, report: ConditionReport, size: CGSize, length: Double) {
        let unit = min(size.width, size.height)
        // The room the camera is in, top left, for as long as it is in it.
        let spans = report.roomSpans ?? []
        for (k, span) in spans.enumerated() {
            let end = k + 1 < spans.count ? spans[k + 1].start : length
            let tag = label(span.room, size: unit * 0.045, fill: UIColor.black.withAlphaComponent(0.6), text: .white)
            tag.frame.origin = CGPoint(x: unit * 0.04, y: unit * 0.05)
            show(tag, from: span.start, to: end, length: length)
            overlay.addSublayer(tag)
        }
        // The report's bubbles, where they were put, for a few seconds either side of their moment.
        for pin in report.pinList {
            let red = report.needsAttention(pin)
            let bubble = label(report.label(of: pin), size: unit * 0.032,
                               fill: red ? UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1) : .white,
                               text: red ? .white : UIColor(white: 0.1, alpha: 1))
            let dot = CALayer()
            let d = unit * 0.022
            dot.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.backgroundColor = bubble.backgroundColor
            dot.borderColor = UIColor.white.cgColor
            dot.borderWidth = max(1, d * 0.2)
            let x = CGFloat(pin.screenX) * size.width, y = CGFloat(pin.screenY) * size.height
            dot.position = CGPoint(x: x, y: y)
            let w = bubble.bounds.width, h = bubble.bounds.height
            bubble.frame = CGRect(x: min(max(x - w / 2, 4), size.width - w - 4), y: max(y - h - d, 4), width: w, height: h)
            let group = CALayer()
            group.frame = overlay.bounds
            group.addSublayer(bubble)
            group.addSublayer(dot)
            show(group, from: pin.time - ReportPin.window, to: pin.time + ReportPin.window, length: length)
            overlay.addSublayer(group)
        }
        // Areas noted on the video: a red box with its label.
        for area in report.areaList {
            let frame = CGRect(x: CGFloat(area.x) * size.width, y: CGFloat(area.y) * size.height,
                               width: CGFloat(area.width) * size.width, height: CGFloat(area.height) * size.height)
            let outline = CALayer()
            outline.frame = frame
            outline.borderColor = UIColor.red.cgColor
            outline.borderWidth = max(2, unit * 0.004)
            let tag = label(area.label.isEmpty ? "Noted" : area.label, size: unit * 0.028, fill: .red, text: .white)
            tag.frame.origin = CGPoint(x: frame.minX, y: max(frame.minY - tag.bounds.height, 0))
            let group = CALayer()
            group.frame = overlay.bounds
            group.addSublayer(outline)
            group.addSublayer(tag)
            show(group, from: area.time - AreaNote.window, to: area.time + AreaNote.window, length: length)
            overlay.addSublayer(group)
        }
    }

    /// A rounded label sized to its text.
    private static func label(_ string: String, size: CGFloat, fill: UIColor, text: UIColor) -> CATextLayer {
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: text])
        let measured = attributed.boundingRect(with: CGSize(width: 4000, height: 400), options: [.usesLineFragmentOrigin], context: nil)
        let padX = size * 0.6, padY = size * 0.3
        let layer = CATextLayer()
        layer.alignmentMode = .center
        layer.contentsScale = 1
        layer.isWrapped = false
        layer.bounds = CGRect(x: 0, y: 0, width: ceil(measured.width) + padX * 2, height: ceil(measured.height) + padY * 2)
        layer.backgroundColor = fill.cgColor
        layer.cornerRadius = (ceil(measured.height) + padY * 2) / 2.4
        layer.masksToBounds = true
        // The text sits in the padding: CATextLayer draws from the top, so a sublayer-free inset is made
        // with the attributed string's paragraph spacing.
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacingBefore = padY
        layer.string = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: text, .paragraphStyle: style])
        return layer
    }

    /// Visible from `from` to `to` seconds into the video, hidden the rest of the time.
    private static func show(_ layer: CALayer, from: Double, to: Double, length: Double) {
        guard length > 0 else { return }
        let a = max(0, min(1, from / length)), b = max(a, min(1, to / length))
        layer.opacity = 0
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.calculationMode = .discrete
        animation.values = [0, 1, 0]
        animation.keyTimes = [0, NSNumber(value: a), NSNumber(value: b), 1]
        animation.beginTime = AVCoreAnimationBeginTimeAtZero
        animation.duration = length
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        layer.add(animation, forKey: "shown")
    }
}

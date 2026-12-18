import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Smaller pieces of the report screen: the note after Mark, how much of the video was read, filming
// in more than one go, pairing with an earlier report, photos under a heading, and drawing on a photo.

private func moreChip(_ title: String, on: Bool) -> some View {
    Text(title).font(.system(.caption, weight: .semibold))
        .foregroundStyle(on ? Color.white : Theme.ink)
        .padding(.horizontal, 10).frame(height: 28)
        .background(on ? Theme.ink : Theme.paper, in: Capsule())
}

// MARK: - After Mark, while filming

/// "Photo saved", with room for a note. Filming carries on underneath.
struct MarkNoteCard: View {
    var what: String
    var room: String
    var done: (String) -> Void
    @State private var text = ""

    private var line: String {
        let parts = [room.isEmpty ? nil : room, what.isEmpty ? nil : what, what.isEmpty ? "marked" : "marked damaged"].compactMap { $0 }
        return parts.joined(separator: " \u{00B7} ") + ". Keep filming."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Photo saved").font(.system(.subheadline, weight: .semibold))
                Text(line).font(.system(.caption)).foregroundStyle(Color(white: 0.42))
            }
            HStack(spacing: 8) {
                TextField("Add a note (optional)", text: $text)
                    .submitLabel(.done)
                    .onSubmit { done(text) }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("Done") { done(text) }
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(.black, in: Capsule())
                    .buttonStyle(.plain)
            }
            Text("You can also add or change notes later in the report.")
                .font(.system(.caption)).foregroundStyle(Color(white: 0.6))
        }
        .foregroundStyle(.black)
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Under the summary

/// Lines under the report's summary: rooms not read yet, filming in parts, and an earlier report
/// that is probably for the same address.
struct ReportSummaryExtras: View {
    @ObservedObject var model: ReportModel
    var locked: Bool
    var continueFilming: () -> Void
    @ObservedObject private var net = Connectivity.shared

    private var report: ConditionReport { model.report }
    private var suggested: ConditionReport? {
        guard let id = report.edgeData.suggestedPair else { return nil }
        return model.store.report(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let line = report.analysedLine {
                Text(line).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                if !locked, !model.analysing {
                    Button("Analyse the rest") { model.analyseRest() }
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Theme.ink.opacity(net.state == .offline ? 0.35 : 1), in: Capsule())
                        .disabled(net.state == .offline)
                }
            }
            if let parts = report.clipsLine {
                Text(parts).font(.footnote).foregroundStyle(Theme.muted)
            }
            if report.hasVideo, !locked {
                // Film more, or a video from the library: appended in order, read for what it adds.
                AddVideoButton(model: model, filmMore: continueFilming)
            }
            if !locked, !report.rooms.isEmpty {
                // The inspector's own close-ups, sorted to their room and row.
                AddPhotosButton(model: model)
            }
            if let earlier = suggested, !locked {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Is this the same property as the ingoing report for \(earlier.address)?")
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { usePair(earlier) } label: { moreChip("Yes, compare with it", on: true) }.buttonStyle(.plain)
                        Button { model.report.declinePair(earlier.id) } label: { moreChip("Not the same", on: false) }.buttonStyle(.plain)
                    }
                }
            }
            if let off = report.edgeData.comparisonOff {
                Text(off).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    /// Brings the ingoing report's start answers and photos into this one.
    private func usePair(_ earlier: ConditionReport) {
        let from = InspectionStore.subfolder(earlier.id, "photos"), to = InspectionStore.subfolder(model.id, "photos")
        for file in (try? FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] {
            let target = to.appendingPathComponent(file.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) { try? FileManager.default.copyItem(at: file, to: target) }
        }
        for name in [earlier.startAgent.fileName, earlier.startTenant.fileName].compactMap({ $0 }) {
            let target = InspectionStore.signatureURL(model.id, name)
            if !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.copyItem(at: InspectionStore.signatureURL(earlier.id, name), to: target)
            }
        }
        var r = model.report
        let rows = r.adoptStart(from: earlier)
        model.report = r
        model.show(rows == 0 ? "Compared with the ingoing report: no matching rows were found" : "Start of tenancy brought in for \(rows) rows")
    }
}

// MARK: - Last visit

/// What a row said at the last visit, on a periodic report.
struct LastVisitLine: View {
    var value: LastVisitValue

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(value.changed ? "Changed" : "Last visit")
                .font(.system(.caption, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 6).frame(height: 18)
                .background(value.changed ? Theme.ink : Theme.muted, in: Capsule())
            Text([value.words, value.comment].filter { !$0.isEmpty }.joined(separator: ". "))
                .font(.caption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 22)
    }
}

// MARK: - Photos under a heading

/// Thumbnails for a key, a piece of furniture or a note, with a button to add one.
struct SitePhotoStrip: View {
    @ObservedObject var model: ReportModel
    var key: String
    var add: () -> Void

    var body: some View {
        let photos = model.report.sitePhotos(key)
        HStack(spacing: 8) {
            ForEach(photos) { photo in
                PhotoThumb(reportID: model.id, photo: photo)
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            model.remove(UndoLabels.removed("photo")) { $0.removeSitePhoto(photo.id, key: key) }
                        }
                    }
            }
            Button { add() } label: {
                Label(photos.isEmpty ? "Add a photo" : "Another", systemImage: "camera")
                    .font(.system(.footnote, weight: .medium)).foregroundStyle(Theme.ink)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }
}

/// Which heading a photo is being taken for.
struct SitePhotoTarget: Identifiable {
    var key: String
    var id: String { key }
}

/// "No access" for a meter, with why.
struct MeterAccessRow: View {
    @ObservedObject var model: ReportModel
    var meter: String

    var body: some View {
        let on = model.report.meterNoAccess(meter)
        VStack(alignment: .leading, spacing: 6) {
            Button { model.report.setMeterNoAccess(!on, meter: meter) } label: { moreChip("No access", on: on) }
                .buttonStyle(.plain)
            if on {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ConditionReport.noAccessReasons, id: \.self) { reason in
                            Button { model.report.setMeterNoAccess(true, meter: meter, reason: reason) } label: {
                                moreChip(reason, on: model.report.meterNoAccessReason(meter) == reason)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                TextField("Why it could not be read", text: Binding(
                    get: { model.report.meterNoAccessReason(meter) },
                    set: { model.report.setMeterNoAccess(true, meter: meter, reason: $0) }))
                    .font(.system(.footnote))
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}

// MARK: - An ingoing report made elsewhere

/// For an outgoing report with nothing recorded at the start: attach the ingoing report as a PDF or photos.
struct ReferenceCard: View {
    @ObservedObject var model: ReportModel
    var locked: Bool
    @State private var importing = false
    @State private var picked: [PhotosPickerItem] = []
    /// "Use an ingoing report from a PDF" is open.
    @State private var readingPDF = false

    private var files: [String] { model.report.referenceFiles }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Ingoing report")
            if files.isEmpty {
                Text("There is no ingoing report for this address on this iPhone. If one was made elsewhere, add it here so it travels with this report.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(files, id: \.self) { name in
                HStack(spacing: 8) {
                    Image(systemName: name.lowercased().hasSuffix(".pdf") ? "doc.text" : "photo").foregroundStyle(Theme.muted)
                    Text(name).font(.system(.subheadline)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !locked {
                        Button { remove(name) } label: {
                            Image(systemName: "xmark").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if !locked {
                // Better than attaching: the PDF's rooms and ticks become the start of tenancy, compared row by row.
                Button("Use an ingoing report from a PDF") { readingPDF = true }
                    .buttonStyle(SecondaryButton())
                HStack(spacing: 16) {
                    Button { importing = true } label: {
                        Label("Add a PDF", systemImage: "doc.badge.plus").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
                    }
                    PhotosPicker(selection: $picked, maxSelectionCount: 20, matching: .images) {
                        Label("Add photos of it", systemImage: "photo.badge.plus").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
                    }
                }
            }
            if !files.isEmpty {
                Text("Printed at the back of the PDF as \u{201C}Ingoing report supplied\u{201D}. \(ConditionReport.referenceOffLine)")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 10)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { bringIn(url) }
        }
        .sheet(isPresented: $readingPDF) {
            IngoingPDFSheet(address: model.report.address, store: model.store) { ingoing in adopt(ingoing) }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            let chosen = items
            picked = []
            Task {
                for (n, item) in chosen.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                          let jpeg = image.jpegData(compressionQuality: 0.85) else { continue }
                    let name = "ingoing-\(Int(Date().timeIntervalSince1970))-\(n + 1).jpg"
                    guard (try? jpeg.write(to: InspectionStore.referenceURL(model.id, name), options: .atomic)) != nil else { continue }
                    await MainActor.run { model.report.addReferenceFile(name) }
                }
            }
        }
    }

    private func bringIn(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var name = url.lastPathComponent
        if model.report.referenceFiles.contains(name) { name = "\(Int(Date().timeIntervalSince1970))-\(name)" }
        let target = InspectionStore.referenceURL(model.id, name)
        try? FileManager.default.removeItem(at: target)
        guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else {
            model.show("That file couldn't be added")
            return
        }
        model.report.addReferenceFile(name)
    }

    private func remove(_ name: String) {
        try? FileManager.default.removeItem(at: InspectionStore.referenceURL(model.id, name))
        model.report.removeReferenceFile(name)
    }

    /// The ingoing read from the PDF becomes this report's start of tenancy, with its photos and the original PDF.
    private func adopt(_ ingoing: ConditionReport) {
        let fm = FileManager.default
        let from = InspectionStore.subfolder(ingoing.id, "photos"), to = InspectionStore.subfolder(model.id, "photos")
        for file in (try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] {
            let target = to.appendingPathComponent(file.lastPathComponent)
            if !fm.fileExists(atPath: target.path) { try? fm.copyItem(at: file, to: target) }
        }
        if let source = ingoing.startFromPDF { model.store.copyOriginalPDF(source, from: ingoing.id, to: model.id) }
        var r = model.report
        let rows = r.adoptStart(from: ingoing)
        // Rooms the outgoing form doesn't have yet are added, so nothing recorded at the start is lost.
        let added = r.addRooms(missingFrom: ingoing)
        model.report = r
        model.show(rows + added == 0 ? "The PDF was read, but no rows matched this report" : "Start of tenancy from the PDF brought in for \(rows + added) rows")
    }
}

// MARK: - Where a photo was taken

/// The phone's last known position, asked for only when "Add location to photos" is switched on.
final class PhotoLocation: NSObject, CLLocationManagerDelegate {
    static let shared = PhotoLocation()
    private let manager = CLLocationManager()
    private(set) var last: CLLocation?

    /// Asks for permission if it hasn't been given, and starts keeping the position.
    func turnOn() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    func turnOff() { manager.stopUpdatingLocation() }

    var isAllowed: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    /// Latitude and longitude, when a recent position is known and permission stands.
    var coordinate: (latitude: Double, longitude: Double)? {
        guard isAllowed, let last, abs(last.timestamp.timeIntervalSinceNow) < 600 else { return nil }
        return (last.coordinate.latitude, last.coordinate.longitude)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let newest = locations.last { last = newest }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if isAllowed { manager.startUpdatingLocation() }
    }
}

// MARK: - Drawing on a photo

/// One mark drawn on a photo, in fractions of the picture.
struct MarkupStroke: Identifiable {
    enum Tool: String, CaseIterable, Identifiable {
        case arrow = "Arrow"
        case circle = "Circle"
        case pen = "Freehand"
        var id: String { rawValue }
    }
    var id = UUID()
    var tool: Tool
    var white: Bool
    var points: [CGPoint]
}

enum PhotoMarkup {
    /// The path for one mark, scaled to a picture of `size`.
    static func path(_ stroke: MarkupStroke, in size: CGSize) -> Path {
        let pts = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        var path = Path()
        guard let first = pts.first, let last = pts.last else { return path }
        switch stroke.tool {
        case .pen:
            path.move(to: first)
            for p in pts.dropFirst() { path.addLine(to: p) }
        case .circle:
            let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
            path.addEllipse(in: rect)
        case .arrow:
            path.move(to: first)
            path.addLine(to: last)
            let dx = last.x - first.x, dy = last.y - first.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 1 else { return path }
            let head = min(max(length * 0.25, 10), max(size.width, size.height) * 0.05)
            let ux = dx / length, uy = dy / length
            let left = CGPoint(x: last.x - head * (ux * 0.87 - uy * 0.5), y: last.y - head * (uy * 0.87 + ux * 0.5))
            let right = CGPoint(x: last.x - head * (ux * 0.87 + uy * 0.5), y: last.y - head * (uy * 0.87 - ux * 0.5))
            path.move(to: left)
            path.addLine(to: last)
            path.addLine(to: right)
        }
        return path
    }

    /// The photo with the marks drawn into it. The original is not touched.
    static func render(_ image: UIImage, strokes: [MarkupStroke]) -> UIImage {
        let base = ReportPhotoTools.fitted(image, side: 2000)
        let size = base.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let width = max(3, max(size.width, size.height) / 220)
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            base.draw(in: CGRect(origin: .zero, size: size))
            let c = ctx.cgContext
            c.setLineCap(.round)
            c.setLineJoin(.round)
            for stroke in strokes {
                let path = PhotoMarkup.path(stroke, in: size).cgPath
                // An outline in the other colour keeps the mark visible on any background.
                c.addPath(path)
                c.setStrokeColor((stroke.white ? UIColor.black : UIColor.white).cgColor)
                c.setLineWidth(width + 3)
                c.strokePath()
                c.addPath(path)
                c.setStrokeColor((stroke.white ? UIColor.white : UIColor.black).cgColor)
                c.setLineWidth(width)
                c.strokePath()
            }
        }
    }
}

/// Draw an arrow, a circle or a freehand line on a photo, in black or white, with undo. Saved as a copy.
struct PhotoMarkupView: View {
    var image: UIImage
    var save: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [MarkupStroke] = []
    @State private var current: MarkupStroke?
    @State private var tool = MarkupStroke.Tool.arrow
    @State private var white = false

    private func fitted(in box: CGSize) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return CGRect(origin: .zero, size: box) }
        let s = min(box.width / image.size.width, box.height / image.size.height)
        let size = CGSize(width: image.size.width * s, height: image.size.height * s)
        return CGRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2, width: size.width, height: size.height)
    }

    private func fraction(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(max((point.x - rect.minX) / max(rect.width, 1), 0), 1), y: min(max((point.y - rect.minY) / max(rect.height, 1), 0), 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }.foregroundStyle(.white)
                Spacer()
                Button { if !strokes.isEmpty { strokes.removeLast() } } label: {
                    Image(systemName: "arrow.uturn.backward").foregroundStyle(.white).frame(width: 40, height: 40)
                }
                .disabled(strokes.isEmpty)
                .opacity(strokes.isEmpty ? 0.35 : 1)
                .accessibilityLabel("Undo")
                Button("Save a copy") {
                    save(PhotoMarkup.render(image, strokes: strokes))
                    dismiss()
                }
                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 14).frame(height: 34)
                .background(.white, in: Capsule())
                .disabled(strokes.isEmpty)
                .opacity(strokes.isEmpty ? 0.4 : 1)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            GeometryReader { geo in
                let rect = fitted(in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    Canvas { context, _ in
                        var all = strokes
                        if let current { all.append(current) }
                        for stroke in all {
                            let path = PhotoMarkup.path(stroke, in: rect.size).offsetBy(dx: rect.minX, dy: rect.minY)
                            context.stroke(path, with: .color(stroke.white ? .black : .white), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                            context.stroke(path, with: .color(stroke.white ? .white : .black), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let p = fraction(value.location, in: rect)
                        if current == nil {
                            current = MarkupStroke(tool: tool, white: white, points: [fraction(value.startLocation, in: rect), p])
                        } else if tool == .pen {
                            current?.points.append(p)
                        } else if let n = current?.points.count, n >= 2 {
                            current?.points[n - 1] = p
                        }
                    }
                    .onEnded { _ in
                        if let done = current { strokes.append(done) }
                        current = nil
                    })
            }

            HStack(spacing: 8) {
                ForEach(MarkupStroke.Tool.allCases) { t in
                    Button { tool = t } label: {
                        Text(t.rawValue).font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(tool == t ? Color.black : Color.white)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(tool == t ? Color.white : Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button { white.toggle() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(white ? Color.white : Color.black).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1))
                        Text(white ? "White" : "Black").font(.system(.footnote, weight: .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

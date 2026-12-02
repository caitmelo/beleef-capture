import CoreLocation
import MapKit
import PhotosUI
import SwiftUI

struct SitePlanScreen: View {
    @ObservedObject var model: EditorModel
    /// Start straight into satellite or the photo picker.
    var initial: SiteSource? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var started = false
    @State private var site = SitePlan()
    @State private var image: UIImage?
    @State private var mode = SiteMode.move
    @State private var loading = false
    @State private var error: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var scalePoints: [Point2] = []
    @State private var askScale = false
    @State private var scaleText = ""
    @State private var lockScale = true

    enum SiteMode: String, CaseIterable, Identifiable {
        case move = "Line up"
        case boundary = "Boundary"
        case scale = "Set scale"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if image == nil {
                    chooser
                } else {
                    SiteAlignView(site: $site, image: image, floor: model.project.floors.first ?? model.floor,
                                  mode: mode, lockScale: lockScale && site.source == .satellite,
                                  scalePoints: $scalePoints, onScalePair: { askScale = true })
                    controls
                }
            }
            .background(Theme.paper)
            .navigationTitle("Site plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save() }.bold() }
            }
            .onAppear {
                site = model.project.site
                image = model.siteImage
                guard !started else { return }
                started = true
                if initial == .satellite, image == nil { loadSatellite() }
                if initial == .photo { showPicker = true }
            }
            .photosPicker(isPresented: $showPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .alert("Real distance", isPresented: $askScale) {
                TextField("Metres", text: $scaleText).keyboardType(.decimalPad)
                Button("Set scale") { applyScale() }
                Button("Cancel", role: .cancel) { scalePoints = [] }
            } message: {
                Text("How far apart are the two points you tapped, on the ground? Use something you know, like the house's front wall.")
            }
        }
    }

    // MARK: Choose a source

    private var chooser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Put the home on its block").font(Theme.title(22))
                Text("The site sits beside the floor plan on the exported sheet.").foregroundStyle(Theme.muted)

                Button { loadSatellite() } label: {
                    sourceRow("globe.asia.australia", "Satellite image",
                              model.project.addressLine1.isEmpty ? "Add the address first (tap the home's name, then Address)."
                              : "Apple Maps imagery for \(model.project.addressLine1), to scale.")
                }
                .buttonStyle(.plain)
                .disabled(model.project.addressLine1.isEmpty || loading)

                PhotosPicker(selection: $photoItem, matching: .images) {
                    sourceRow("photo", "Drone photo", "A straight-down photo of the block. You set the scale with two taps.")
                }
                .buttonStyle(.plain)

                if loading { ProgressView("Getting the image…").frame(maxWidth: .infinity) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            .padding(20)
        }
    }

    private func sourceRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: Line up and trace

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Mode", selection: $mode) {
                ForEach(SiteMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, _ in scalePoints = [] }

            Text(hint).font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                if mode == .boundary {
                    Button("Undo point") { _ = site.boundary.popLast() }.disabled(site.boundary.isEmpty)
                    Spacer()
                    Button("Clear", role: .destructive) { site.boundary = [] }.disabled(site.boundary.isEmpty)
                } else {
                    Toggle("Show under the floor plan", isOn: $site.showOnPlan).font(.subheadline)
                }
            }
            if site.source == .satellite, mode == .move {
                Toggle("Lock scale to the map", isOn: $lockScale).font(.subheadline)
            }
            if site.boundary.count >= 3 {
                LabeledContent("Lot area", value: MeasureFormat.area(Geometry.area(site.boundary)))
                    .font(.subheadline)
            }
            HStack {
                Button("Change image") { image = nil }.font(.subheadline)
                Spacer()
                Button("Remove site plan", role: .destructive) {
                    site = SitePlan()
                    image = nil
                }
                .font(.subheadline)
            }
            if site.source == .satellite {
                Text("Imagery © Apple Maps and its data providers.").font(.caption2).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .background(.bar)
    }

    private var hint: String {
        switch mode {
        case .move: return "Drag the image so the roof sits under the walls. Twist with two fingers to rotate."
        case .boundary: return "Tap each corner of the block in order."
        case .scale: return scalePoints.isEmpty ? "Tap one end of something you know the length of." : "Now tap the other end."
        }
    }

    // MARK: Loading

    private func loadSatellite() {
        loading = true
        error = nil
        let address = [model.project.addressLine1, model.project.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
        Task {
            do {
                let marks = try await CLGeocoder().geocodeAddressString(address)
                guard let coord = marks.first?.location?.coordinate else { throw SiteError.notFound }
                let shot = try await SatelliteSnapshot.make(center: coord, metres: 90)
                await MainActor.run {
                    image = shot.image
                    site.source = .satellite
                    site.imageFileName = "site.jpg"
                    site.metresPerPixel = shot.metresPerPixel
                    site.latitude = coord.latitude
                    site.longitude = coord.longitude
                    site.center = houseCentre
                    // The image has north up. Turn it so north matches the plan's north.
                    if let up = model.project.planUpBearing { site.rotation = -up * .pi / 180 }
                    site.showOnPlan = true
                    mode = .move
                    loading = false
                }
            } catch {
                await MainActor.run {
                    self.error = "Couldn't find a satellite image for that address. Check the address, or use a drone photo."
                    loading = false
                }
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
            let resized = img.resized(maxSide: 2400)
            await MainActor.run {
                image = resized
                site.source = .photo
                site.imageFileName = "site.jpg"
                site.center = houseCentre
                site.rotation = 0
                // A first guess: the block about three times the width of the house.
                let houseWidth = model.project.floors.first?.bounds.map { $0.max.x - $0.min.x } ?? 15
                site.metresPerPixel = houseWidth * 3 / Double(resized.cgImage?.width ?? 2000)
                site.showOnPlan = true
                mode = .scale
                photoItem = nil
            }
        }
    }

    private var houseCentre: Point2 {
        guard let b = model.project.floors.first?.bounds else { return .zero }
        return (b.min + b.max) / 2
    }

    private func applyScale() {
        defer { scalePoints = [] }
        guard scalePoints.count == 2, let real = MetresField.parse(scaleText) else { return }
        let onPlan = scalePoints[0].distance(to: scalePoints[1])
        guard onPlan > 0.01 else { return }
        let factor = real / onPlan
        site.metresPerPixel *= factor
        // Scale about the image centre, so the image stays roughly where it was.
        site.boundary = site.boundary.map { site.center + ($0 - site.center) * factor }
        mode = .move
    }

    private func save() {
        let s = site
        if let image, s.source != .none { model.setSiteImage(image) } else { model.setSiteImage(nil) }
        model.editProject { $0.site = s }
        dismiss()
    }

    enum SiteError: Error { case notFound }
}

enum SatelliteSnapshot {
    struct Shot {
        var image: UIImage
        var metresPerPixel: Double
    }

    /// A north-up satellite image of `metres` × `metres` around the point, with its exact scale.
    static func make(center: CLLocationCoordinate2D, metres: Double) async throws -> Shot {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, latitudinalMeters: metres, longitudinalMeters: metres)
        options.size = CGSize(width: 1200, height: 1200)
        options.scale = 2
        options.preferredConfiguration = MKImageryMapConfiguration()
        let snapshot = try await MKMapSnapshotter(options: options).start()

        // Measure the scale from the snapshot itself: two points 50 m apart east–west.
        let a = MKMapPoint(center)
        let b = MKMapPoint(x: a.x + MKMapPointsPerMeterAtLatitude(center.latitude) * 50, y: a.y)
        let pa = snapshot.point(for: a.coordinate), pb = snapshot.point(for: b.coordinate)
        let pointsPer50 = Double(hypot(pb.x - pa.x, pb.y - pa.y))
        let metresPerPoint = 50 / max(pointsPer50, 1)
        let pixelsPerPoint = Double(snapshot.image.scale)
        return Shot(image: snapshot.image, metresPerPixel: metresPerPoint / pixelsPerPoint)
    }
}

extension UIImage {
    func resized(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let s = maxSide / longest
        let target = CGSize(width: size.width * s, height: size.height * s)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

/// Shows the site image under the house outline and lets you move, turn and trace it.
private struct SiteAlignView: UIViewRepresentable {
    @Binding var site: SitePlan
    var image: UIImage?
    var floor: Floor
    var mode: SitePlanScreen.SiteMode
    var lockScale: Bool
    @Binding var scalePoints: [Point2]
    var onScalePair: () -> Void

    func makeUIView(context: Context) -> SiteAlignUIView {
        let v = SiteAlignUIView()
        v.host = self
        return v
    }

    func updateUIView(_ v: SiteAlignUIView, context: Context) {
        v.host = self
        v.setNeedsDisplay()
    }
}

private final class SiteAlignUIView: UIView, UIGestureRecognizerDelegate {
    var host: SiteAlignView?
    private var viewport: PlanViewport?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.95, alpha: 1)
        contentMode = .redraw
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(onRotate(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        for g in [pan, pinch, rotate] as [UIGestureRecognizer] { g.delegate = self; addGestureRecognizer(g) }
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

    private func vp() -> PlanViewport {
        if let viewport, viewport.scale > 0 { return viewport }
        guard let host, let b = host.floor.bounds else { return PlanViewport(scale: 10, offset: center) }
        // Show about three house-widths around the home.
        let pad = max(b.max.x - b.min.x, b.max.y - b.min.y)
        let v = PlanViewport.fit(min: b.min - Point2(pad, pad), max: b.max + Point2(pad, pad), in: bounds, margin: 10)
        viewport = v
        return v
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        viewport = nil
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let host, let ctx = UIGraphicsGetCurrentContext() else { return }
        let v = vp()
        if let image = host.image {
            var s = host.site
            s.showOnPlan = true
            PlanRenderer.drawSite(s, image: image, ctx: ctx, vp: v, options: PlanDrawOptions())
        }
        // House outline on top.
        var outline = host.floor
        outline.icons = []
        outline.labels = []
        outline.dimensions = []
        var options = PlanDrawOptions()
        options.showText = false
        var style = PlanStyle.make(.mono, accent: .white)
        style.wall = UIColor.white
        style.fill = { _ in UIColor.white.withAlphaComponent(0.25) }
        PlanRenderer.draw(outline, in: ctx, viewport: v, style: style, options: options)

        // Boundary being traced.
        let b = host.site.boundary
        if !b.isEmpty {
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: v.screen(b[0]))
            for p in b.dropFirst() { ctx.addLine(to: v.screen(p)) }
            if b.count >= 3 { ctx.closePath() }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            for p in b {
                let s = v.screen(p)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: s.x - 5, y: s.y - 5, width: 10, height: 10))
            }
        }
        for p in host.scalePoints {
            let s = v.screen(p)
            ctx.setFillColor(UIColor.systemRed.cgColor)
            ctx.fillEllipse(in: CGRect(x: s.x - 6, y: s.y - 6, width: 12, height: 12))
        }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let host, host.mode == .move else { return }
        let t = g.translation(in: self)
        let v = vp()
        host.site.center = host.site.center + Point2(Double(t.x / v.scale), Double(t.y / v.scale))
        g.setTranslation(.zero, in: self)
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard let host, host.mode == .move, !host.lockScale else { return }
        host.site.metresPerPixel *= Double(g.scale)
        g.scale = 1
    }

    @objc private func onRotate(_ g: UIRotationGestureRecognizer) {
        guard let host, host.mode == .move else { return }
        host.site.rotation += Double(g.rotation)
        g.rotation = 0
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let host else { return }
        let p = vp().plan(g.location(in: self))
        switch host.mode {
        case .boundary:
            host.site.boundary.append(p)
        case .scale:
            var pts = host.scalePoints
            pts.append(p)
            host.scalePoints = pts
            if pts.count == 2 { host.onScalePair() }
        case .move:
            break
        }
    }
}

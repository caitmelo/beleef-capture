import CoreLocation
import MapKit
import PhotosUI
import SwiftUI

struct SitePlanScreen: View {
    @ObservedObject var model: EditorModel
    /// Start straight into satellite or the photo picker.
    var initial: SiteSource? = nil
    /// Open on the drawn site plan, for fixing what is on the block.
    var startInPreview = false
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var started = false
    @State private var site = SitePlan()
    @State private var image: UIImage?
    @State private var mode = SiteMode.move
    @State private var loading = false
    @State private var error: String?
    /// Said instead of an error when the choice was kept for later because there is no connection.
    @State private var queuedNote: String?

    /// With no connection the choice is remembered on the home and fetched once there is one.
    private func queueIfOffline(_ source: String, _ what: String) -> Bool {
        guard !Connectivity.isOnline else { return false }
        model.editProject { $0.pendingSite = source }
        error = nil
        queuedNote = "Saved. \(what) will be fetched when this phone is back online, ready for you to line up."
        return true
    }
    @State private var photoItem: PhotosPickerItem?
    @State private var scalePoints: [Point2] = []
    @State private var askScale = false
    @State private var scaleText = ""
    @State private var lockScale = true
    @State private var selectedFeature: UUID?
    @State private var detecting = false
    /// The photo placement the current features were read from.
    @State private var detectedKey: String?

    enum SiteMode: String, CaseIterable, Identifiable {
        case move = "Line up"
        case scale = "Set scale"
        case boundary = "Boundary"
        case preview = "Preview"
        var id: String { rawValue }
    }

    /// A satellite image already has its scale, so that step is only offered for a photo.
    private var modes: [SiteMode] {
        if site.source == .lot { return [.move, .preview] }
        return site.source == .satellite ? [.move, .boundary, .preview] : [.move, .scale, .boundary, .preview]
    }

    /// The lot from the land records has no photo: the outline itself is what gets lined up.
    private var isLot: Bool { site.source == .lot && site.hasTracedBoundary }

    /// Offered for New South Wales only: hidden when the address or the saved position is somewhere else.
    private var offersLot: Bool {
        if let lat = site.latitude, let lon = site.longitude { return LotGeometry.isInNSW(latitude: lat, longitude: lon) }
        let address = [model.project.addressLine1, model.project.addressLine2].joined(separator: " ")
        return LotGeometry.addressIsNSW(address) ?? true
    }

    private var houseFloor: Floor { SiteRenderer.house(model.project) ?? model.floor }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if image == nil && !isLot {
                    chooser
                } else if mode == .preview {
                    // The drawing that goes on the sheet. The photo is only its source.
                    SitePreviewView(site: $site, house: houseFloor, template: model.project.template,
                                    selected: $selectedFeature)
                    previewControls
                } else {
                    SiteAlignView(site: $site, image: image, floor: houseFloor,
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
                // Features saved earlier were read from the photo as it is placed now.
                if !site.features.isEmpty { detectedKey = SiteDetect.key(site) }
                if startInPreview, image != nil {
                    mode = .preview
                    readPhoto()
                }
                if initial == .satellite, image == nil { loadSatellite() }
                if initial == .photo { showPicker = true }
                if initial == .lot, !isLot { loadLot() }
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

                if offersLot {
                    Button { loadLot() } label: {
                        sourceRow("square.dashed", "Lot boundary (NSW)",
                                  model.project.addressLine1.isEmpty ? "Add the address first (tap the home's name, then Address)."
                                  : "The block's outline from the NSW land records, with its land size.")
                    }
                    .buttonStyle(.plain)
                    .disabled(model.project.addressLine1.isEmpty || loading)
                }

                if loading { ProgressView("Getting the image…").frame(maxWidth: .infinity) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                if let queuedNote { Text(queuedNote).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink) }
                NeedsInternetNote(queued: "Choose satellite or the lot boundary now and it is fetched later. A drone photo works offline.")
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
            modePicker

            Text(hint).font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }

            HStack {
                if mode == .boundary {
                    Button("Undo point") { _ = site.boundary.popLast() }.disabled(site.boundary.isEmpty)
                    Spacer()
                    Button("Clear", role: .destructive) { site.boundary = [] }.disabled(site.boundary.isEmpty)
                } else {
                    Toggle("Show on the sheet", isOn: $site.showOnPlan).font(.subheadline)
                }
            }
            if site.source == .satellite, mode == .move {
                Toggle("Lock scale to the map", isOn: $lockScale).font(.subheadline)
            }
            if site.boundary.count >= 3 {
                LabeledContent("Lot area", value: MeasureFormat.area(Geometry.area(site.boundary)))
                    .font(.subheadline)
            }
            if site.source == .lot {
                Text("Lot boundary from NSW Spatial Services land records. A guide only, not a survey.")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
            HStack {
                Button(site.source == .lot ? "Change source" : "Change image") {
                    image = nil
                    if site.source == .lot { site = SitePlan() }
                }
                .font(.subheadline)
                Spacer()
                Button("Remove site plan", role: .destructive) {
                    site = SitePlan()
                    image = nil
                }
                .font(.subheadline)
            }
            if site.source == .satellite {
                Text("Imagery © Apple Maps and its data providers. Used here for tracing only; the sheet shows a drawing.")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .background(.bar)
    }

    private var modePicker: some View {
        Picker("Step", selection: $mode) {
            ForEach(modes) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: mode) { _, new in
            scalePoints = []
            selectedFeature = nil
            if new == .preview { readPhoto() }
        }
    }

    // MARK: The drawn site plan

    private var previewControls: some View {
        VStack(spacing: 12) {
            modePicker
            if detecting {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading the photo…").font(.footnote).foregroundStyle(Theme.muted)
                    Spacer()
                }
            } else if let id = selectedFeature, let feature = site.features.first(where: { $0.id == id }) {
                HStack(spacing: 10) {
                    Text(feature.kind.title).font(.subheadline.weight(.semibold))
                    Spacer()
                    if !feature.isTree {
                        Menu("Change to") {
                            ForEach(changeKinds(for: feature)) { kind in
                                Button(kind.title) { setKind(kind, of: id) }
                            }
                        }
                    }
                    Button("Remove", role: .destructive) { removeFeature(id) }
                }
                Text("Drag it to move it.").font(.footnote).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("This drawing goes beside the floor plan. Tap anything on the block to change it.")
                    .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Menu {
                    Button("Tree") { addFeature(.tree) }
                    Button("Pool") { addFeature(.pool) }
                    Button("Driveway") { addFeature(.driveway) }
                    Button("Paving") { addFeature(.paving) }
                    Button("Garden bed") { addFeature(.garden) }
                    Button("Deck") { addFeature(.deck) }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                Spacer()
                Button("Read photo again") { readPhoto(force: true) }.disabled(detecting || image == nil)
            }
            .font(.subheadline)
            Toggle("Show on the sheet", isOn: $site.showOnPlan).font(.subheadline)
        }
        .padding(16)
        .background(.bar)
    }

    private func changeKinds(for feature: SiteFeature) -> [SiteFeatureKind] {
        // A tree is a circle and everything else is an outline, so they don't swap.
        feature.isTree ? [] : [.lawn, .garden, .driveway, .paving, .pool, .deck]
    }

    private func setKind(_ kind: SiteFeatureKind, of id: UUID) {
        guard let i = site.features.firstIndex(where: { $0.id == id }) else { return }
        site.features[i].kind = kind
        site.features[i].label = nil
        site.features[i].isManual = true
    }

    private func removeFeature(_ id: UUID) {
        guard let i = site.features.firstIndex(where: { $0.id == id }) else { return }
        if site.features[i].isManual || site.features[i].isTree {
            site.features.remove(at: i)
        } else {
            // Something read from the photo: turn it back into lawn, so reading again doesn't bring it back.
            site.features[i].kind = .lawn
            site.features[i].isManual = true
        }
        selectedFeature = nil
    }

    private func addFeature(_ kind: SiteFeatureKind) {
        guard let lot = site.lot(houseBounds: houseFloor.bounds) else { return }
        let lo = Point2(lot.map(\.x).min() ?? 0, lot.map(\.y).min() ?? 0)
        let hi = Point2(lot.map(\.x).max() ?? 0, lot.map(\.y).max() ?? 0)
        // Start it in the lower right of the block, clear of most houses. The user drags it into place.
        let at = Point2(lo.x + (hi.x - lo.x) * 0.8, lo.y + (hi.y - lo.y) * 0.85)
        var feature: SiteFeature
        if kind == .tree {
            feature = SiteFeature(kind: .tree, center: at, radius: 1.5)
        } else {
            let size: Point2
            switch kind {
            case .pool: size = Point2(6, 3)
            case .driveway: size = Point2(3, 7)
            default: size = Point2(4, 3)
            }
            let a = at - size / 2, b = at + size / 2
            feature = SiteFeature(kind: kind, polygon: [a, Point2(b.x, a.y), b, Point2(a.x, b.y)])
        }
        feature.isManual = true
        site.features.append(feature)
        selectedFeature = feature.id
    }

    /// Reads what is on the block from the photo, off the main thread. Skipped when nothing has moved
    /// since the last read, unless forced. The user's own additions and changes are kept.
    private func readPhoto(force: Bool = false) {
        guard !detecting, let cg = image?.cgImage else { return }
        let key = SiteDetect.key(site)
        if !force, key == detectedKey { return }
        detecting = true
        let snapshot = site
        let floor = houseFloor
        Task {
            let found = await Self.detectOffMain(cg, snapshot, floor)
            site.features = SiteDetect.merge(detected: found, into: site.features)
            detectedKey = key
            detecting = false
        }
    }

    private nonisolated static func detectOffMain(_ image: CGImage, _ site: SitePlan, _ house: Floor) async -> [SiteFeature] {
        await Task.detached(priority: .userInitiated) {
            SiteDetect.detect(image: image, site: site, house: house)
        }.value
    }

    private var hint: String {
        switch mode {
        case .move:
            if site.source == .lot { return "Drag the block so the house sits where it is on the land. Twist with two fingers to turn it." }
            return "Drag the image so the roof sits under the walls. Twist with two fingers to rotate."
        case .boundary: return "Tap each corner of the block in order."
        case .scale: return scalePoints.isEmpty ? "Tap one end of something you know the length of." : "Now tap the other end."
        case .preview: return ""
        }
    }

    // MARK: Loading

    private func loadSatellite() {
        if queueIfOffline("satellite", "The satellite image") { return }
        queuedNote = nil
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
                    if model.project.pendingSite != nil { model.editProject { $0.pendingSite = nil } }
                }
            } catch {
                Connectivity.note(error)
                await MainActor.run {
                    self.error = "Couldn't find a satellite image for that address. Check the address, or use a drone photo."
                    loading = false
                }
            }
        }
    }

    /// The lot outline from the NSW land records. Any failure leaves everything as it was, with one message.
    private func loadLot() {
        if queueIfOffline("lot", "The lot boundary") { return }
        queuedNote = nil
        loading = true
        error = nil
        let address = [model.project.addressLine1, model.project.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
        let knownLatitude = site.latitude, knownLongitude = site.longitude
        let up = model.project.planUpBearing
        let centre = houseCentre
        Task {
            let found = await Self.findLot(address: address, latitude: knownLatitude, longitude: knownLongitude)
            await MainActor.run {
                loading = false
                guard let found else {
                    error = LotBoundary.failureMessage
                    return
                }
                var next = SitePlan()
                next.source = .lot
                next.latitude = found.latitude
                next.longitude = found.longitude
                next.center = centre
                // The records have north up. Turn the block so north matches the plan's north.
                if let up { next.rotation = -up * .pi / 180 }
                next.lotLocal = found.lot
                next.placeLot()
                next.showOnPlan = true
                site = next
                image = nil
                mode = .move
                if model.project.pendingSite != nil { model.editProject { $0.pendingSite = nil } }
            }
        }
    }

    private struct FoundLot: Sendable {
        var latitude: Double
        var longitude: Double
        var lot: [Point2]
    }

    /// Finds where the address is (unless already known), then asks the land records for the lot there.
    private nonisolated static func findLot(address: String, latitude: Double?, longitude: Double?) async -> FoundLot? {
        var lat = latitude, lon = longitude
        if lat == nil || lon == nil {
            guard !address.isEmpty, let marks = try? await CLGeocoder().geocodeAddressString(address),
                  let c = marks.first?.location?.coordinate else { return nil }
            lat = c.latitude
            lon = c.longitude
        }
        guard let lat, let lon, let lot = await LotBoundary.fetch(latitude: lat, longitude: lon), lot.count >= 3 else { return nil }
        return FoundLot(latitude: lat, longitude: lon, lot: lot)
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
        // Make sure the drawing matches the photo as it was last placed, even if Preview was never opened.
        if let cg = image?.cgImage, site.source != .none, SiteDetect.key(site) != detectedKey {
            let found = SiteDetect.detect(image: cg, site: site, house: houseFloor)
            site.features = SiteDetect.merge(detected: found, into: site.features)
        }
        let s = site
        if let image, s.source != .none { model.setSiteImage(image) } else { model.setSiteImage(nil) }
        model.editProject { project in
            project.site = s
            // A satellite image and the lot boundary both have north at the top, so once the plan is
            // lined up on one, north is known from the map. That is more reliable than the compass.
            if s.source == .satellite || s.source == .lot {
                var up = (-s.rotation * 180 / .pi).truncatingRemainder(dividingBy: 360)
                if up < 0 { up += 360 }
                project.planUpBearing = up
            }
        }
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
        // Over a photo the outlines are white; on the plain background of a land-records lot they are dark.
        let onPhoto = host.image != nil
        let lineColor = onPhoto ? UIColor.white : UIColor(white: 0.15, alpha: 1)
        var style = PlanStyle.make(.mono, accent: .white)
        style.wall = lineColor
        style.fill = { _ in UIColor.white.withAlphaComponent(onPhoto ? 0.25 : 0.9) }
        PlanRenderer.draw(outline, in: ctx, viewport: v, style: style, options: options)

        // Boundary being traced.
        let b = host.site.boundary
        if !b.isEmpty {
            ctx.setStrokeColor(lineColor.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: v.screen(b[0]))
            for p in b.dropFirst() { ctx.addLine(to: v.screen(p)) }
            if b.count >= 3 { ctx.closePath() }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            for p in b {
                let s = v.screen(p)
                ctx.setFillColor(lineColor.cgColor)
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
        var moved = host.site
        moved.center = moved.center + Point2(Double(t.x / v.scale), Double(t.y / v.scale))
        moved.placeLot()
        host.site = moved
        g.setTranslation(.zero, in: self)
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard let host, host.mode == .move, !host.lockScale else { return }
        host.site.metresPerPixel *= Double(g.scale)
        g.scale = 1
    }

    @objc private func onRotate(_ g: UIRotationGestureRecognizer) {
        guard let host, host.mode == .move else { return }
        var turned = host.site
        turned.rotation += Double(g.rotation)
        turned.placeLot()
        host.site = turned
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
        case .move, .preview:
            break
        }
    }
}

/// The drawn site plan, as it will appear on the sheet. Tap a feature to select it; drag to move it.
private struct SitePreviewView: UIViewRepresentable {
    @Binding var site: SitePlan
    var house: Floor
    var template: PlanTemplate
    @Binding var selected: UUID?

    func makeUIView(context: Context) -> SitePreviewUIView {
        let v = SitePreviewUIView()
        v.host = self
        return v
    }

    func updateUIView(_ v: SitePreviewUIView, context: Context) {
        v.host = self
        v.setNeedsDisplay()
    }
}

private final class SitePreviewUIView: UIView {
    var host: SitePreviewView?
    private var dragging: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        contentMode = .redraw
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(onPan(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var drawingRect: CGRect { bounds.insetBy(dx: 16, dy: 16) }

    private func viewport() -> PlanViewport? {
        guard let host else { return nil }
        return SiteRenderer.viewport(site: host.site, house: host.house, in: drawingRect)
    }

    override func draw(_ rect: CGRect) {
        guard let host, let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(bounds)
        SiteRenderer.draw(site: host.site, house: host.house, template: host.template, in: drawingRect, ctx: ctx,
                          selected: host.selected)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let host, let vp = viewport() else { return }
        let p = vp.plan(g.location(in: self))
        host.selected = SiteRenderer.feature(at: p, in: host.site)?.id
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let host, let vp = viewport() else { return }
        switch g.state {
        case .began:
            let start = g.location(in: self) - g.translation(in: self)
            dragging = SiteRenderer.feature(at: vp.plan(start), in: host.site)?.id
            if let dragging { host.selected = dragging }
        case .changed:
            guard let id = dragging, let i = host.site.features.firstIndex(where: { $0.id == id }) else { return }
            let t = g.translation(in: self)
            var features = host.site.features
            features[i].translate(by: Point2(Double(t.x / vp.scale), Double(t.y / vp.scale)))
            features[i].isManual = true
            host.site.features = features
            g.setTranslation(.zero, in: self)
        default:
            dragging = nil
        }
    }
}

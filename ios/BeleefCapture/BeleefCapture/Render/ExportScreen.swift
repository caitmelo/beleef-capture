import PhotosUI
import SwiftUI

struct ExportScreen: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var template: PlanTemplate = .colour
    @State private var includeSite = true
    @State private var preview: UIImage?
    @State private var pdfURL: URL?
    @State private var pngURL: URL?
    @State private var working = false
    @State private var placement = LogoPlacement.corner(.topRight)
    @State private var dragStart: LogoPlacement?
    @State private var siteSetup: SiteChoice?
    @State private var editSite = false

    /// The site plan row: which image sits beside the floor plan, or none.
    enum SiteChoice: String, CaseIterable, Identifiable {
        case satellite, photo, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .satellite: return "Satellite"
            case .photo: return "Drone photo"
            case .none: return "None"
            }
        }
    }

    private var siteChoice: SiteChoice {
        guard includeSite, hasSite else { return .none }
        return model.project.site.source == .photo ? .photo : .satellite
    }

    private func pickSite(_ choice: SiteChoice) {
        switch choice {
        case .none:
            wantsPhoto = false
            includeSite = false
            model.editProject { $0.site.showOnPlan = false }
        case .satellite, .photo:
            let wanted: SiteSource = choice == .satellite ? .satellite : .photo
            if hasSite, model.project.site.source == wanted {
                wantsPhoto = false
                includeSite = true
                model.editProject { $0.site.showOnPlan = true }
            } else if choice == .photo {
                // No drone photo yet: the "Choose a drone photo" button appears under the picker.
                wantsPhoto = true
            } else {
                // No satellite image yet: fetch and line it up first.
                wantsPhoto = false
                siteSetup = choice
            }
        }
        render()
    }

    private var hasSite: Bool { model.project.site.source != .none }
    /// This home's own logo if it has one, otherwise the one saved for every plan.
    private var logo: UIImage? { homeLogo ?? model.store.logo }
    @State private var homeLogo: UIImage?
    /// On: the logo, its corner and size become the default for future scans. Off: this home only.
    @State private var saveLogoForFuture = true

    @State private var logoItem: PhotosPickerItem?
    @State private var wantsPhoto = false
    @State private var disclaimerText = ""
    @FocusState private var disclaimerFocused: Bool

    private var pageSize: CGSize { SheetRenderer.page(model.project) }

    var body: some View { exportBody }

    private var exportBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Group {
                        if model.store.hasScan(model.project.id) {
                            AccuracyTag(accuracy: model.project.accuracy)
                        }
                        if !model.approximateRooms.isEmpty {
                            // A reminder only: the sheet itself never marks a room.
                            ApproximateBox(rooms: model.approximateRooms.map { (id: $0.room.id, floor: $0.floor, name: ApproximateText.name($0.room)) },
                                           roomCount: nil) { id, floor in
                                model.showRoom(id, onFloor: floor)
                                dismiss()
                            }
                        }
                    }
                    Picker("Template", selection: $template) {
                        ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    sheetPreview

                    HStack(spacing: 12) {
                        if let pdfURL {
                            ShareLink(item: pdfURL) { Label("PDF", systemImage: "doc.richtext") }
                                .buttonStyle(PrimaryButton())
                        }
                        if let pngURL {
                            ShareLink(item: pngURL) { Label("PNG", systemImage: "photo") }
                                .buttonStyle(SecondaryButton())
                        }
                    }
                    .disabled(working)

                    card("Orientation") {
                        Picker("Orientation", selection: Binding(get: { model.project.orientation }, set: { o in
                            model.editProject { $0.orientation = o }
                            render()
                        })) {
                            ForEach(SheetOrientation.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }

                    card("North symbol") {
                        Picker("North symbol", selection: Binding(get: { model.project.northStyle }, set: { n in
                            model.editProject { $0.northStyle = n }
                            render()
                        })) {
                            ForEach(NorthStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if model.project.northStyle != .none {
                            Picker("Position", selection: Binding(get: { model.project.northSide }, set: { side in
                                model.editProject { $0.northSide = side }
                                render()
                            })) {
                                ForEach(NorthSide.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            HStack(spacing: 10) {
                                Text("Direction").font(.footnote).foregroundStyle(Theme.muted)
                                Slider(value: Binding(get: { northDegrees }, set: { setNorth($0) }), in: -180...180, step: 1,
                                       onEditingChanged: { editing in if !editing { render() } })
                                Text("\(Int(northDegrees))°").font(.footnote.monospacedDigit()).frame(width: 44, alignment: .trailing)
                            }
                            Text(model.project.planUpBearing == nil
                                 ? "No compass reading on this plan. Slide to point north."
                                 : "Set from the phone's compass during the scan. Adjust if needed.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }

                    card("Site plan") {
                        Picker("Site plan", selection: Binding(get: { wantsPhoto ? .photo : siteChoice }, set: { pickSite($0) })) {
                            ForEach(SiteChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if wantsPhoto || siteChoice == .photo {
                            Button {
                                siteSetup = .photo
                            } label: {
                                Text(model.project.site.source == .photo && hasSite ? "Change drone photo" : "Choose a drone photo")
                            }
                            .buttonStyle(PrimaryButton())
                        }
                        if hasSite, siteChoice != .none {
                            // The site as it is drawn on the sheet. Tap to fix what is on the block.
                            Button { editSite = true } label: {
                                HStack(spacing: 12) {
                                    Image(uiImage: SiteRenderer.image(project: model.project, template: template,
                                                                      size: CGSize(width: 144, height: 144)))
                                        .resizable().scaledToFit().frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.line))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Site drawing").font(.subheadline.weight(.semibold))
                                        Text("Tap to fix what's on the block.").font(.footnote).foregroundStyle(Theme.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    card("Logo") {
                        if logo != nil {
                            Picker("Corner", selection: Binding(get: { nearestCorner(placement) }, set: { c in
                                placement = .corner(c, width: placement.width)
                                saveLogo()
                            })) {
                                ForEach(LogoPlacement.Corner.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            HStack(spacing: 10) {
                                Text("Size").font(.footnote).foregroundStyle(Theme.muted)
                                Slider(value: Binding(get: { placement.width }, set: { placement.width = $0 }),
                                       in: 0.06...0.3, onEditingChanged: { editing in if !editing { saveLogo() } })
                            }
                            Text("Drag the logo on the preview to move it on this plan.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                        PhotosPicker(selection: $logoItem, matching: .images) {
                            Text(logo == nil ? "Upload logo" : "Change logo").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Toggle("Save this for future scans", isOn: Binding(get: { saveLogoForFuture }, set: { setSaveLogoForFuture($0) }))
                            .font(.subheadline)
                    }

                    Group {
                    card("Internal size") {
                        Toggle(model.project.internalSizeText, isOn: Binding(get: { model.project.showInternalSize }, set: { v in
                            model.editProject { $0.showInternalSize = v }
                            render()
                        }))
                        .font(.subheadline)
                    }

                    card("Disclaimer") {
                        Toggle("Disclaimer along the bottom", isOn: Binding(get: { model.project.showDisclaimer }, set: { v in
                            model.editProject { $0.showDisclaimer = v }
                            model.store.defaultShowDisclaimer = v
                            render()
                        }))
                        .font(.subheadline)
                        if model.project.showDisclaimer {
                            TextField("Disclaimer", text: $disclaimerText, axis: .vertical)
                                .font(.footnote)
                                .lineLimit(3...8)
                                .focused($disclaimerFocused)
                                .padding(10)
                                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text("Write your own, or keep this one. It's saved for every new plan.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }

                    WalkthroughVideoSection(model: model)
                    }
                }
                .padding(16)
                .tint(Theme.ink)
            }
            .background(Theme.paper)
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { commitDisclaimer(); dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { disclaimerFocused = false }
                }
            }
            .onAppear {
                template = model.project.template
                includeSite = model.project.site.showOnPlan
                placement = model.project.logo ?? model.store.logoPlacement
                homeLogo = model.store.homeLogo(model.project.id)
                saveLogoForFuture = homeLogo == nil
                disclaimerText = model.project.disclaimer
                render()
                drawSiteIfNeeded()
            }
            .onChange(of: template) { _, t in
                if model.project.template != t { model.editProject { $0.template = t } }
                render()
            }
            .onChange(of: includeSite) { _, _ in render() }
            // What was chosen here is where the next scan starts.
            .onDisappear { model.store.rememberChoices(from: model.project) }
            .onChange(of: disclaimerFocused) { _, focused in if !focused { commitDisclaimer() } }
            .onChange(of: logoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run {
                            if saveLogoForFuture {
                                model.store.setLogo(image)
                                model.store.setHomeLogo(nil, for: model.project.id)
                                homeLogo = nil
                            } else {
                                model.store.setHomeLogo(image, for: model.project.id)
                                homeLogo = model.store.homeLogo(model.project.id)
                            }
                            render()
                        }
                    }
                    await MainActor.run { logoItem = nil }
                }
            }
            .sheet(item: $siteSetup, onDismiss: {
                includeSite = hasSite && model.project.site.showOnPlan
                wantsPhoto = false
                render()
            }) { choice in
                SitePlanScreen(model: model, initial: choice == .photo ? .photo : .satellite)
            }
            .sheet(isPresented: $editSite, onDismiss: { render() }) {
                SitePlanScreen(model: model, startInPreview: true)
            }
        }
    }

    /// A titled white card.
    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    /// The slider's value: which way north points on the page, −180…180°, 0 = up.
    private var northDegrees: Double {
        let up = model.project.planUpBearing ?? 0
        // North is drawn turned anticlockwise by the bearing of "page up".
        var d = -up.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    private func setNorth(_ degrees: Double) {
        var up = (-degrees).truncatingRemainder(dividingBy: 360)
        if up < 0 { up += 360 }
        model.setQuietly { $0.planUpBearing = up }
    }

    private func commitDisclaimer() {
        let text = disclaimerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != model.project.disclaimer else { return }
        model.editProject { $0.disclaimer = text }
        model.store.defaultDisclaimer = text
        render()
    }

    private func nearestCorner(_ p: LogoPlacement) -> LogoPlacement.Corner {
        switch (p.x < 0.5, p.y < 0.5) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    /// The sheet, drawn without the logo, with the logo laid on top so it can be dragged live.
    private var sheetPreview: some View {
        GeometryReader { geo in
            let scale = geo.size.width / pageSize.width
            ZStack(alignment: .topLeading) {
                Color.white
                if let preview {
                    Image(uiImage: preview).resizable().frame(width: geo.size.width, height: geo.size.height)
                }
                if let logo {
                    let rect = SheetRenderer.logoRect(logo, placement, for: model.project)
                    Image(uiImage: logo)
                        .resizable()
                        .frame(width: rect.width * scale, height: rect.height * scale)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Theme.muted))
                        .position(x: rect.midX * scale, y: rect.midY * scale)
                        .gesture(
                            DragGesture()
                                .onChanged { v in
                                    let start = dragStart ?? placement
                                    if dragStart == nil { dragStart = placement }
                                    placement.x = min(max(start.x + v.translation.width / geo.size.width, 0.02), 0.98)
                                    placement.y = min(max(start.y + v.translation.height / geo.size.height, 0.02), 0.98)
                                }
                                .onEnded { _ in
                                    dragStart = nil
                                    saveLogo()
                                }
                        )
                }
                if working { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .aspectRatio(pageSize.width / pageSize.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    /// A site saved before the site plan became a drawing has a photo but nothing read from it yet.
    private func drawSiteIfNeeded() {
        let site = model.project.site
        guard site.source != .none, site.features.isEmpty, let cg = model.siteImage?.cgImage else { return }
        let house = SiteRenderer.house(model.project)
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                SiteDetect.detect(image: cg, site: site, house: house)
            }.value
            guard !found.isEmpty, model.project.site.features.isEmpty else { return }
            model.editProject { $0.site.features = found }
            render()
        }
    }

    private func saveLogo() {
        let p = placement
        model.editProject { $0.logo = p }
        if saveLogoForFuture { model.store.logoPlacement = p }
        writeFiles()
    }

    /// On: this home's logo, corner and size become the default for new homes.
    /// Off: a copy of the logo is kept with this home, so later changes elsewhere don't touch it.
    private func setSaveLogoForFuture(_ on: Bool) {
        saveLogoForFuture = on
        let id = model.project.id
        if on {
            if let own = homeLogo {
                model.store.setLogo(own)
                model.store.setHomeLogo(nil, for: id)
                homeLogo = nil
            }
            model.store.logoPlacement = placement
        } else if let current = logo {
            model.store.setHomeLogo(current, for: id)
            homeLogo = model.store.homeLogo(id)
        }
        let p = placement
        model.editProject { $0.logo = p }
        render()
    }

    private func input(withLogo: Bool) -> SheetRenderer.Input {
        let project = model.project
        var input = SheetRenderer.Input(project: project, template: template, includeSite: includeSite && hasSite,
                                        siteImage: model.siteImage)
        input.isoImages = isoImages
        if withLogo {
            input.logo = logo
            input.logoPlacement = placement
        }
        return input
    }

    @State private var isoImages: [UIImage] = []

    private func render() {
        working = true
        model.saveNow()
        let project = model.project
        let t = template
        Task { @MainActor in
            // Let the spinner show before the work starts.
            try? await Task.sleep(nanoseconds: 50_000_000)
            isoImages = t == .iso3D
                ? project.floors.filter { !$0.walls.isEmpty }.compactMap {
                    PlanScene.snapshot($0, options: .cutaway(project), size: CGSize(width: 1800, height: 1400))
                }
                : []
            preview = SheetRenderer.image(input(withLogo: false), scale: 1.5)
            writeFiles()
            working = false
        }
    }

    /// The files you share always include the logo where you put it.
    private func writeFiles() {
        let i = input(withLogo: true)
        let base = fileName(model.project, template)
        let dir = FileManager.default.temporaryDirectory
        let pdf = dir.appendingPathComponent("\(base).pdf")
        let png = dir.appendingPathComponent("\(base).png")
        try? SheetRenderer.pdf(i).write(to: pdf, options: .atomic)
        try? SheetRenderer.image(i, scale: 3).pngData()?.write(to: png, options: .atomic)
        pdfURL = pdf
        pngURL = png
    }

    private func fileName(_ p: Project, _ t: PlanTemplate) -> String {
        let name = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1
        let suffix: String
        switch t {
        case .colour: suffix = "Floor plan"
        case .mono: suffix = "Floor plan BW"
        case .iso3D: suffix = "3D plan"
        }
        let raw = "\(name) - \(suffix)"
        return raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
    }
}

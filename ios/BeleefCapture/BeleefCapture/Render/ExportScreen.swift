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
            includeSite = false
            model.editProject { $0.site.showOnPlan = false }
        case .satellite, .photo:
            let wanted: SiteSource = choice == .satellite ? .satellite : .photo
            if hasSite, model.project.site.source == wanted {
                includeSite = true
                model.editProject { $0.site.showOnPlan = true }
            } else {
                // Nothing of that kind yet: set it up first.
                siteSetup = choice
            }
        }
        render()
    }

    private var hasSite: Bool { model.siteImage != nil && model.project.site.source != .none }
    private var logo: UIImage? { model.store.logo }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Template", selection: $template) {
                        ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Site plan").font(.subheadline.weight(.semibold))
                        Picker("Site plan", selection: Binding(get: { siteChoice }, set: { pickSite($0) })) {
                            ForEach(SiteChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }

                    Toggle("Show internal size", isOn: Binding(get: { model.project.showInternalSize }, set: { v in
                        model.editProject { $0.showInternalSize = v }
                        render()
                    }))
                    .tint(Theme.ink)

                    sheetPreview

                    if logo != nil {
                        HStack(spacing: 10) {
                            Image(systemName: "photo").foregroundStyle(Theme.muted)
                            Slider(value: Binding(get: { placement.width }, set: { placement.width = $0 }),
                                   in: 0.06...0.3, onEditingChanged: { editing in if !editing { saveLogo() } })
                                .tint(Theme.ink)
                            Button("Reset") {
                                placement = model.store.logoPlacement
                                model.editProject { $0.logo = nil }
                                render()
                            }
                            .font(.subheadline)
                        }
                        Text("Drag the logo to move it on this plan. Change the default in Settings.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }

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

                    WalkthroughVideoSection(model: model)

                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("Internal", value: MeasureFormat.area(model.project.internalArea))
                        LabeledContent("External", value: MeasureFormat.area(model.project.externalArea))
                        if model.project.garageArea > 0.05 {
                            LabeledContent("Garage", value: MeasureFormat.area(model.project.garageArea))
                        }
                        LabeledContent("Total", value: MeasureFormat.area(model.project.totalArea))
                    }
                    .font(.subheadline)
                }
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                template = model.project.template
                includeSite = model.project.site.showOnPlan
                placement = model.project.logo ?? model.store.logoPlacement
                render()
            }
            .onChange(of: template) { _, t in
                if model.project.template != t { model.editProject { $0.template = t } }
                render()
            }
            .onChange(of: includeSite) { _, _ in render() }
            .sheet(item: $siteSetup, onDismiss: {
                includeSite = hasSite && model.project.site.showOnPlan
                render()
            }) { choice in
                SitePlanScreen(model: model, initial: choice == .photo ? .photo : .satellite)
            }
        }
    }

    /// The sheet, drawn without the logo, with the logo laid on top so it can be dragged live.
    private var sheetPreview: some View {
        GeometryReader { geo in
            let scale = geo.size.width / SheetRenderer.pageSize.width
            ZStack(alignment: .topLeading) {
                Color.white
                if let preview {
                    Image(uiImage: preview).resizable().frame(width: geo.size.width, height: geo.size.height)
                }
                if let logo {
                    let rect = SheetRenderer.logoRect(logo, placement, clearOf: SheetRenderer.internalSizeRect(model.project))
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
        .aspectRatio(SheetRenderer.pageSize.width / SheetRenderer.pageSize.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }

    private func saveLogo() {
        let p = placement
        model.editProject { $0.logo = p }
        writeFiles()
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

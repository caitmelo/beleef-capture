import PhotosUI
import SwiftUI

struct ExportScreen: View {
    @ObservedObject var model: EditorModel
    /// True when this screen is the next page after the plan (pushed, with a back button), not a sheet.
    var pushed = false
    /// Leaves the whole floor-plan flow and goes back to the list of homes.
    var goHome: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var handoff = ReportHandoff.shared
    /// The inspection report chosen before the scan, opened as the next page.
    @State private var nextReport: ReportHandoff.Ref?
    /// Next was tapped while the report was still being made; it opens as soon as it is ready.
    @State private var waitingForReport = false
    /// Which groups of settings are open. Layout and Sizes are what most plans need.
    @State private var openSections: Set<String> = ["Layout", "Sizes"]
    /// How much of the screen the pinned preview takes. Drag the handle under it to change it.
    @State private var previewFraction: CGFloat = 0.42
    @State private var previewFractionStart: CGFloat?
    @State private var template: PlanTemplate = .colour
    @State private var includeSite = true
    @State private var preview: UIImage?
    /// A home whose levels flow onto more pages: which one the preview shows, and how many there are.
    @State private var previewPage = 0
    @State private var previewPages = 1
    @State private var pdfURL: URL?
    /// PNG and JPEG are drawn when asked for, at this size.
    @State private var imageSize = ExportImageSize.web
    @State private var sharing: SharePack?
    @State private var landText = ""
    @FocusState private var landFocused: Bool
    /// The standard styles carry no logo or agency name unless the user asks for them.
    @AppStorage("standardBranding") private var standardBranding = false

    /// Files handed to the share sheet together.
    struct SharePack: Identifiable {
        let id = UUID()
        var urls: [URL]
    }

    enum ExportFormat { case png, jpeg, svg, all }
    @State private var working = false
    @State private var pdfFailed = false
    @State private var placement = LogoPlacement.corner(.topRight)
    @State private var showFiles = false
    /// The footage filmed while scanning this home, every part.
    private var scanFootage: [URL] {
        HomeFiles.stored(for: model.project).first { $0.id == "scanVideo" }?.urls ?? []
    }
    @State private var dragStart: LogoPlacement?
    @State private var siteSetup: SiteChoice?
    @State private var editSite = false
    @State private var editingAddress = false

    /// The site plan row: which image sits beside the floor plan, or none.
    enum SiteChoice: String, CaseIterable, Identifiable {
        case satellite, photo, lot, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .satellite: return "Satellite"
            case .photo: return "Drone"
            case .lot: return "Lot (NSW)"
            case .none: return "Footprint"
            }
        }

        var source: SiteSource {
            switch self {
            case .satellite: return .satellite
            case .photo: return .photo
            case .lot: return .lot
            case .none: return .none
            }
        }
    }

    private var siteChoice: SiteChoice {
        guard includeSite, hasSite else { return .none }
        switch model.project.site.source {
        case .photo: return .photo
        case .lot: return .lot
        default: return .satellite
        }
    }

    /// The lot boundary comes from the NSW land records, so it is only offered for homes in NSW.
    private var siteChoices: [SiteChoice] {
        let site = model.project.site
        let inNSW: Bool
        if let lat = site.latitude, let lon = site.longitude {
            inNSW = LotGeometry.isInNSW(latitude: lat, longitude: lon)
        } else {
            inNSW = LotGeometry.addressIsNSW(model.project.addressLine1 + " " + model.project.addressLine2) ?? true
        }
        return SiteChoice.allCases.filter { $0 != .lot || inNSW || site.source == .lot }
    }

    private func pickSite(_ choice: SiteChoice) {
        switch choice {
        case .none:
            // No photo or land records: the site panel shows the home's footprint on its own.
            wantsPhoto = false
            includeSite = model.project.hasSitePanel
            model.editProject { $0.site.showOnPlan = true }
        case .satellite, .photo, .lot:
            let wanted: SiteSource = choice.source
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
    private var logo: UIImage? { homeLogo ?? model.store.logo(for: model.project) }

    /// The saved brand this plan is dressed in, when it isn't the default one.
    private var otherBrandID: UUID? {
        guard let id = model.project.brandID, id != model.store.defaultBrand?.id,
              model.store.brands.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    @State private var homeLogo: UIImage?
    /// On: the logo, its corner and size become the default for future scans. Off: this home only.
    @State private var saveLogoForFuture = true

    @State private var logoItem: PhotosPickerItem?
    @State private var wantsPhoto = false
    @State private var disclaimerText = ""
    @FocusState private var disclaimerFocused: Bool

    /// The project as this screen draws it: landscape or portrait settled for the style and site plan shown.
    private var settledProject: Project { SheetRenderer.settle(input(withLogo: false)).project }
    private var pageSize: CGSize { SheetRenderer.page(settledProject) }
    @State private var blockDrag: BlockDrag?
    /// On after a touch-and-hold on the plan, or the Move chip. Until then a drag over the preview scrolls.
    @State private var moveMode = false

    /// A plan or site plan being dragged on the preview.
    private struct BlockDrag {
        var site: Bool
        /// One level being moved on its own, when the home has more than one.
        var level: UUID? = nil
        var start: Point2
        var translation: CGSize = .zero
    }

    /// "auto", "landscape" or "portrait".
    private var orientationChoice: String {
        model.project.orientationFixed == true ? model.project.orientation.rawValue : "auto"
    }

    var body: some View {
        if pushed {
            exportBody
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
                .navigationDestination(item: $nextReport) { ref in
                    ConditionReportScreen(reportID: ref.id).toolbar(.hidden, for: .tabBar)
                }
        } else {
            NavigationStack { exportBody }
        }
    }

    /// An inspection report was chosen for this home before the scan, so the next page is that report.
    private var reportIsNext: Bool { pushed && handoff.homeID == model.project.id }

    private func finish() {
        commitDisclaimer(); commitLand()
        guard pushed else { dismiss(); return }
        if reportIsNext {
            if let ref = handoff.ready {
                openReport(ref)
            } else if handoff.preparing {
                waitingForReport = true
            } else {
                goHome?()
            }
        } else if let goHome {
            goHome()
        } else {
            dismiss()
        }
    }

    private func openReport(_ ref: ReportHandoff.Ref) {
        waitingForReport = false
        handoff.clear()
        nextReport = ref
    }

    /// The sheet stays in view at the top while the options scroll underneath.
    private var pinnedPreview: some View {
        VStack(spacing: 8) {
            // The style tabs sit above the sheet, as on the plan.
            Picker("Template", selection: $template) {
                ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            sheetPreview
                .frame(maxWidth: .infinity)
                .frame(height: UIScreen.main.bounds.height * previewFraction)
            layoutControls
            Capsule().fill(Theme.muted.opacity(0.45)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity).frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { v in
                            let start = previewFractionStart ?? previewFraction
                            if previewFractionStart == nil { previewFractionStart = previewFraction }
                            let moved = start + v.translation.height / UIScreen.main.bounds.height
                            previewFraction = min(max(moved, 0.16), 0.6)
                        }
                        .onEnded { _ in previewFractionStart = nil }
                )
                .accessibilityLabel("Drag to resize the preview")
        }
        .padding(.horizontal, 16).padding(.top, 10)
        .background(Theme.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    /// PDF, PNG and the video, always within reach at the bottom.
    private func shareBar(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 10) {
            if !exportBlockers.isEmpty {
                // Something still to fix: nothing jumbled leaves the app.
                Button("PDF") {}.buttonStyle(PrimaryButton()).disabled(true).opacity(0.4)
            } else if let pdfURL {
                ShareLink(item: pdfURL) { Text("PDF") }.buttonStyle(PrimaryButton())
            } else {
                if pdfFailed {
                    Button("Try again") { render() }.buttonStyle(PrimaryButton())
                } else {
                    // Still being drawn: the spinner above shows it is on its way.
                    Button("PDF") { render() }.buttonStyle(PrimaryButton()).disabled(true).opacity(0.4)
                }
            }
            Button("PNG") { share(.png) }.buttonStyle(SecondaryButton())
                .disabled(!exportBlockers.isEmpty).opacity(exportBlockers.isEmpty ? 1 : 0.4)
            // Video: share or save the footage straight from here, or go to the player.
            Menu {
                if let footage = scanFootage.first {
                    ShareLink(items: scanFootage) { Label("Share scan video", systemImage: "square.and.arrow.up") }
                    Button("Save to Photos", systemImage: "photo.on.rectangle") {
                        HomeFiles.saveToPhotos(scanFootage) { model.show($0) }
                    }
                    Button("Play", systemImage: "play") {
                        _ = footage
                        openSections.insert("More formats")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { withAnimation { proxy.scrollTo("walkVideo", anchor: .top) } }
                    }
                } else {
                    Button("Make a 3D preview video", systemImage: "film") {
                        openSections.insert("More formats")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { withAnimation { proxy.scrollTo("walkVideo", anchor: .top) } }
                    }
                }
                Button("All files", systemImage: "folder") { showFiles = true }
            } label: {
                Text("Video").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButton())
        }
        .disabled(working)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.paper)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var exportBody: some View {
        ScrollViewReader { proxy in
        VStack(spacing: 0) {
            pinnedPreview
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.project.floors.allSatisfy({ $0.rooms.isEmpty && $0.walls.isEmpty }) {
                        // Nothing drawn yet: the sheet would be blank. Say what to do instead of showing an empty page.
                        Text("This plan has no rooms yet. Go back and draw walls, add a room, or scan one, then export.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Back to the plan") { dismiss() }.buttonStyle(SecondaryButton())
                    }
                    if waitingForReport {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.ink)
                            Text("Preparing the inspection report…").font(.footnote.weight(.semibold))
                        }
                    }
                    if !exportBlockers.isEmpty {
                        ExportBlockedBox(issues: exportBlockers) { issue, fix in applyFix(fix, to: issue, proxy: proxy) }
                            .id("toFix")
                    }
                    ownStyleCard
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
                    exportSection("Layout") {
                    card("Orientation") {
                        Picker("Orientation", selection: Binding(get: { orientationChoice }, set: { choice in
                            model.editProject { p in
                                if let o = SheetOrientation(rawValue: choice) {
                                    p.orientation = o
                                    p.orientationFixed = true
                                } else {
                                    p.orientationFixed = nil
                                }
                                // A new page shape starts from a clean layout.
                                p.sheetPlanOffset = nil
                                p.sheetSiteOffset = nil
                            }
                            render()
                        })) {
                            Text("Auto").tag("auto")
                            ForEach(SheetOrientation.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        if orientationChoice == "auto" {
                            Text("Picks whichever draws the plan larger.").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }

                    card("Fixed items and furniture") {
                        Toggle(PlanItemGroups.fixedShort, isOn: Binding(get: { model.project.showFixtures }, set: { v in
                            model.setShow(fixtures: v)
                            render()
                        }))
                        .font(.subheadline)
                        Toggle(PlanItemGroups.movableShort, isOn: Binding(get: { model.project.showFurniture }, set: { v in
                            model.setShow(furniture: v)
                            render()
                        }))
                        .font(.subheadline)
                        Text("Fixed items: \(PlanItemGroups.fixedDetail.lowercased()). Movable furniture: \(PlanItemGroups.movableDetail.lowercased()). Switching off hides them without deleting anything.").font(.caption).foregroundStyle(Theme.muted)
                        if template == .iso3D {
                            Toggle("Dress empty rooms", isOn: Binding(
                                get: { model.project.dressEmptyRooms ?? UserDefaults.standard.bool(forKey: PlanScene.dressKey) },
                                set: { v in
                                    UserDefaults.standard.set(v, forKey: PlanScene.dressKey)
                                    model.editProject { $0.dressEmptyRooms = v }
                                    render()
                                }))
                            .font(.subheadline)
                            Text("3D only. Adds a bed, a sofa or a table to rooms the scan found empty. Nothing is added to the plan itself.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }

                    if model.project.isCommercial {
                        CommercialAreaCard(model: model) { render() }
                    }
                    card(model.project.isCommercial ? "Area on the sheet" : "Internal size") {
                        Toggle(model.project.internalSizeText, isOn: Binding(get: { model.project.showInternalSize }, set: { v in
                            model.editProject { $0.showInternalSize = v }
                            render()
                        }))
                        .font(.subheadline)
                        Picker("Units", selection: Binding(get: { model.project.planUnits }, set: { v in
                            model.editProject { $0.planUnits = v }
                            UserDefaults.standard.set(v == .imperial ? "imperial" : "metric", forKey: "beleef.units")
                            render()
                        })) {
                            Text("Metres").tag(PlanNumbers.Units.metric)
                            Text("Feet").tag(PlanNumbers.Units.imperial)
                        }
                        .pickerStyle(.segmented)
                    }

                    }
                    exportSection("Sizes") {
                    landCard
                    areasCard
                    }
                    exportSection("Branding") {
                    Group {
                        brandCard
                        templateCard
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
                        if templateBrand == nil {
                            Toggle("Logo and agency name on standard plans", isOn: Binding(get: { standardBranding }, set: { on in
                                standardBranding = on
                                render()
                            }))
                            .font(.subheadline)
                        }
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

                    }
                    Color.clear.frame(height: 0).id("north")
                    exportSection("Site plan") {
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
                                 : (model.project.site.source == .satellite || model.project.site.source == .lot
                                    ? "Set from the map your site plan is lined up on."
                                    : "Set from the phone's compass during the scan. Adjust if needed."))
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }

                    card("Site plan") {
                        Picker("Site plan", selection: Binding(get: { wantsPhoto ? .photo : siteChoice }, set: { pickSite($0) })) {
                            ForEach(siteChoices) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        NeedsInternetNote(queued: "Satellite and the lot boundary are fetched when you're back online.")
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

                    }
                    exportSection("More formats") {
                    formatsCard
                    WalkthroughVideoSection(model: model).id("walkVideo")

                    Button {
                        model.saveNow()
                        showFiles = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("All files").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                                Text("The scan video, 3D scan, scan file, photos and plans, each one shareable.")
                                    .font(.footnote).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(16)
                        .cardStyle()
                    }
                    .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .tint(Theme.ink)
            }
            shareBar(proxy)
                .sheet(isPresented: $showFiles) { HomeFilesScreen(project: model.project).environmentObject(model.store) }
            }
            .background(Theme.paper)
            .connectionTag()
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(reportIsNext ? "Next" : "Done") { finish() }.fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        disclaimerFocused = false
                        landFocused = false
                    }
                }
            }
            .onAppear {
                template = model.project.template
                // With a template of your own, Export opens on it.
                if model.project.templateOff != true, let b = model.store.brand(for: model.project),
                   b.template(for: template) == nil, let own = PlanTemplate.allCases.first(where: { b.template(for: $0) != nil }) {
                    template = own
                }
                includeSite = model.project.site.showOnPlan
                placement = model.project.logo ?? model.store.logoPlacement
                homeLogo = model.store.homeLogo(model.project.id)
                saveLogoForFuture = homeLogo == nil
                disclaimerText = model.project.disclaimer
                if let typed = model.project.landSize, typed > 0 { landText = String(Int(typed.rounded())) }
                model.store.refreshDefaultBrand()
                syncTemplate()
                render()
                drawSiteIfNeeded()
            }
            .onChange(of: template) { _, t in
                if model.project.template != t {
                    let current = model.project.logo ?? model.store.logoPlacement
                    model.editProject { p in
                        p.template = t
                        // Each style has its own layout in the brand's template.
                        p.applyTemplateLayout(currentLogo: current)
                    }
                    placement = model.project.logo ?? model.store.logoPlacement
                    disclaimerText = model.project.disclaimer
                }
                render()
            }
            .onChange(of: includeSite) { _, _ in render() }
            .onChange(of: handoff.ready) { _, ready in
                if waitingForReport, let ready { openReport(ready) }
            }
            .onChange(of: handoff.preparing) { _, preparing in
                // The report could not be made: stop waiting and go back to the homes, where it says why.
                if waitingForReport, !preparing, handoff.ready == nil { waitingForReport = false; goHome?() }
            }
            // What was chosen here is where the next scan starts.
            .onDisappear { model.store.rememberChoices(from: model.project) }
            .onChange(of: disclaimerFocused) { _, focused in if !focused { commitDisclaimer() } }
            .onChange(of: landFocused) { _, focused in if !focused { commitLand() } }
            .sheet(item: $sharing) { pack in ShareSheet(items: pack.urls) }
            .onChange(of: logoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run {
                            // A logo uploaded here is meant to be on the sheet.
                            standardBranding = true
                            if saveLogoForFuture {
                                // Saved to the brand this plan uses, so future plans in that brand get it.
                                if let brand = otherBrandID {
                                    model.store.setBrandLogo(image, for: brand)
                                } else {
                                    model.store.setLogo(image)
                                }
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
                includeSite = model.project.hasSitePanel && model.project.site.showOnPlan
                wantsPhoto = false
                render()
            }) { choice in
                SitePlanScreen(model: model, initial: choice.source == SiteSource.none ? .satellite : choice.source)
            }
            .sheet(isPresented: $editingAddress, onDismiss: { render() }) {
                AddressSheet(model: model)
            }
            .sheet(isPresented: $editSite, onDismiss: { render() }) {
                SitePlanScreen(model: model, startInPreview: true)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
    }


    private var formatsCard: some View {
        card("More formats") {
            Picker("Image size", selection: $imageSize) {
                ForEach(ExportImageSize.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(imageSize.detail).font(.caption).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                Button("JPEG") { share(.jpeg) }.buttonStyle(SecondaryButton())
                Button("Share all") { share(.all) }.buttonStyle(SecondaryButton())
            }
            .disabled(!exportBlockers.isEmpty).opacity(exportBlockers.isEmpty ? 1 : 0.4)
        }
        .disabled(working)
    }

    @ViewBuilder private var brandCard: some View {
        if model.store.brands.count > 1 {
            card("Brand") {
                Picker("Brand", selection: Binding(get: { model.project.brandID ?? model.store.defaultBrand?.id }, set: { id in
                    if let id { pickBrand(id) }
                })) {
                    ForEach(model.store.brands) { brand in
                        Text(brand.title).tag(Optional(brand.id))
                    }
                }
                .pickerStyle(.menu)
                Text("Logo, agency name, colour and disclaimer come from the brand. Add brands in Settings.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    /// "Want plans in your own style?": shown while no template is saved, opening the upload.
    @ViewBuilder private var ownStyleCard: some View {
        if let brand = model.store.defaultBrand, !model.store.hasAnyTemplate {
            NavigationLink {
                TemplateMatchScreen(brandID: brand.id, style: template)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "paintbrush").foregroundStyle(Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Want plans in your own style?").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Upload template").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
            }
            .buttonStyle(.plain)
        }
    }

    /// Logo and agency name go on the sheet with a template of your own, or on a standard style when
    /// the user switched them on.
    private var showsBranding: Bool {
        (templateBrand != nil && model.project.templateOff != true) || standardBranding
    }

    /// The brand whose look this plan is drawn in, when it has one for the chosen style.
    private var templateBrand: Brand? {
        guard let b = model.store.brand(for: model.project), b.template(for: template) != nil else { return nil }
        return b
    }

    @ViewBuilder private var templateCard: some View {
        if let brand = templateBrand {
            card("Template") {
                Toggle("Template: \(brand.title)", isOn: Binding(get: { model.project.templateOff != true }, set: { on in
                    let store = model.store
                    model.editProject { p in
                        if on {
                            p.templateOff = nil
                            store.dress(&p)
                        } else {
                            p.templateOff = true
                            p.styleOverrides = nil
                        }
                    }
                    placement = model.project.logo ?? model.store.logoPlacement
                    disclaimerText = model.project.disclaimer
                    render()
                }))
                .tint(Theme.ink)
                Text("Colours, lettering and layout come from the plan style saved with this brand. Switch it off to use the standard style for this home.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    /// Picks up the brand's plan style if it has changed since this home was last drawn.
    private func syncTemplate() {
        var copy = model.project
        guard model.store.dress(&copy) else { return }
        let dressed = copy
        model.editProject { p in
            p.styleOverrides = dressed.styleOverrides
            p.orientation = dressed.orientation
            p.orientationFixed = dressed.orientationFixed
            p.northStyle = dressed.northStyle
            p.northSide = dressed.northSide
            p.showInternalSize = dressed.showInternalSize
            p.disclaimer = dressed.disclaimer
            p.showDisclaimer = dressed.showDisclaimer
            p.logo = dressed.logo
        }
        placement = model.project.logo ?? model.store.logoPlacement
        disclaimerText = model.project.disclaimer
    }

    private var landCard: some View {
        card("Land size") {
            Toggle(model.project.landSizeText ?? "Land Size", isOn: Binding(get: { model.project.showLandSize }, set: { v in
                model.editProject { $0.showLandSize = v }
                render()
            }))
            .font(.subheadline)
            HStack(spacing: 8) {
                TextField(landPlaceholder, text: $landText)
                    .keyboardType(.decimalPad)
                    .focused($landFocused)
                    .padding(10)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("m²").foregroundStyle(Theme.muted)
            }
            Text(model.project.site.hasTracedBoundary
                 ? "Taken from the lot boundary. Type a number to use your own."
                 : "Type the land size, or add a lot boundary in Site plan.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private var areasCard: some View {
        if model.project.areaRows.count >= 3 && !model.project.isCommercial {
            card("Areas table") {
                Toggle("Area breakdown: internal, external, garage, total", isOn: Binding(get: { model.project.showAreaTable }, set: { v in
                    model.editProject { $0.showAreaTable = v }
                    render()
                }))
                .font(.subheadline)
                Text(model.project.areaRows.map { "\($0.name) \(Int($0.area.rounded())) m²" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    /// A heading that folds a group of cards away. The ones used most start open.
    @ViewBuilder private func exportSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let open = openSections.contains(title)
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open { openSections.remove(title) } else { openSections.insert(title) }
            }
        } label: {
            HStack {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
            .padding(.top, 4)
        }
        .buttonStyle(.plain)
        if open { content() }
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
        // Kept for future plans in the default brand only; another brand's wording is edited in Settings.
        if otherBrandID == nil { model.store.defaultDisclaimer = text }
        render()
    }

    private var landPlaceholder: String {
        if model.project.site.hasTracedBoundary {
            return String(Int(Geometry.area(model.project.site.boundary).rounded()))
        }
        return "Land size"
    }

    /// An empty box goes back to the lot boundary's own area.
    private func commitLand() {
        let cleaned = landText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        let typed = Double(cleaned)
        let value: Double? = (typed ?? 0) > 0 ? typed : nil
        guard value != model.project.landSize else { return }
        model.editProject { $0.landSize = value }
        // Typing a size is asking for it to be shown.
        if value != nil, !model.project.showLandSize { model.editProject { $0.showLandSize = true } }
        render()
    }

    /// Dresses this plan in a saved brand.
    private func pickBrand(_ id: UUID) {
        commitDisclaimer()
        var project = model.project
        model.store.applyBrand(id, to: &project)
        let dressed = project
        model.editProject { p in
            p.brandID = dressed.brandID
            p.agencyName = dressed.agencyName
            p.accentHex = dressed.accentHex
            p.disclaimer = dressed.disclaimer
            p.logo = dressed.logo
            p.styleOverrides = dressed.styleOverrides
            p.orientation = dressed.orientation
            p.orientationFixed = dressed.orientationFixed
            p.northStyle = dressed.northStyle
            p.northSide = dressed.northSide
            p.showInternalSize = dressed.showInternalSize
            p.showDisclaimer = dressed.showDisclaimer
        }
        homeLogo = nil
        saveLogoForFuture = true
        placement = dressed.logo ?? model.store.logoPlacement
        disclaimerText = dressed.disclaimer
        render()
    }

    /// Draws the chosen format at the chosen size, then opens the share sheet.
    private func share(_ format: ExportFormat) {
        working = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            let i = input(withLogo: true)
            let base = fileName(model.project, template)
            let dir = FileManager.default.temporaryDirectory
            var urls: [URL] = []
            if format == .all, let pdfURL { urls.append(pdfURL) }
            if format == .png || format == .jpeg || format == .all {
                // One image per page, the same pages as the PDF.
                let pageTotal = SheetRenderer.pageCount(i)
                for n in 0..<pageTotal {
                    let image = SheetRenderer.image(i, scale: imageSize.scale(for: pageSize), page: n)
                    let name = pageTotal > 1 ? "\(base) page \(n + 1)" : base
                    if format != .jpeg, let data = image.pngData() {
                        let url = dir.appendingPathComponent("\(name).png")
                        if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
                    }
                    if format != .png, let data = image.jpegData(compressionQuality: 0.92) {
                        let url = dir.appendingPathComponent("\(name).jpg")
                        if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
                    }
                }
            }
            if format == .svg, let data = SheetSVG.svg(i).data(using: .utf8) {
                let url = dir.appendingPathComponent("\(base).svg")
                if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
            }
            working = false
            if !urls.isEmpty { sharing = SharePack(urls: urls) }
        }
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
                    // The plan and the site plan can be picked up; the white around them still scrolls.
                    let blocks = SheetRenderer.blocks(for: input(withLogo: false))
                    let levels = SheetRenderer.levelBoxes(for: input(withLogo: false))
                    if moveMode && levels.count > 1 {
                        // Several levels: each one is picked up on its own.
                        ForEach(levels) { item in
                            Color.clear
                                .contentShape(Rectangle())
                                .frame(width: max(item.box.width * scale, 30), height: max(item.box.height * scale, 30))
                                .position(x: item.box.midX * scale, y: item.box.midY * scale)
                                .gesture(levelDragGesture(item.id, plan: blocks.plan, scale: scale))
                        }
                    } else {
                        dragHandle(blocks.planDrawn, site: false, scale: scale)
                    }
                    if let site = blocks.site {
                        dragHandle(site, site: true, scale: scale)
                    }
                    if moveMode, blockDrag == nil {
                        // What can be picked up, while moving is on: one outline per level.
                        if levels.count > 1 {
                            ForEach(levels) { item in moveOutline(item.box, scale: scale) }
                        } else {
                            moveOutline(blocks.planDrawn, scale: scale)
                        }
                        if let site = blocks.site { moveOutline(site, scale: scale) }
                    }
                }
                if let drag = blockDrag {
                    // Where the block will land, while the finger is down.
                    let blocks = SheetRenderer.blocks(for: input(withLogo: false))
                    let levelBox = drag.level.flatMap { id in SheetRenderer.levelBoxes(for: input(withLogo: false)).first(where: { $0.id == id })?.box }
                    let from = levelBox ?? (drag.site ? (blocks.site ?? .zero) : blocks.planDrawn)
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(Theme.ink)
                        .frame(width: from.width * scale, height: from.height * scale)
                        .position(x: from.midX * scale + drag.translation.width, y: from.midY * scale + drag.translation.height)
                        .allowsHitTesting(false)
                }
                if let logo {
                    let rect = SheetRenderer.logoRect(logo, placement, for: settledProject)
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

    /// Drag the plan or the site plan on the preview. The sheet is redrawn when the finger lifts, and
    /// the renderer keeps the block on the page and out of the footer whatever was asked for.
    @ViewBuilder
    private func dragHandle(_ rect: CGRect, site: Bool, scale: CGFloat) -> some View {
        if moveMode {
            Color.clear
                .contentShape(Rectangle())
                .frame(width: max(rect.width * scale, 30), height: max(rect.height * scale, 30))
                .position(x: rect.midX * scale, y: rect.midY * scale)
                .gesture(blockDragGesture(site: site, scale: scale))
        } else {
            // Not moving yet: a drag here scrolls the page like anywhere else. Touch and hold to start moving.
            Color.clear
                .contentShape(Rectangle())
                .frame(width: max(rect.width * scale, 30), height: max(rect.height * scale, 30))
                .position(x: rect.midX * scale, y: rect.midY * scale)
                .onTapGesture {}
                .onLongPressGesture(minimumDuration: 0.3) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    moveMode = true
                }
        }
    }

    private func moveOutline(_ rect: CGRect, scale: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .foregroundStyle(Theme.ink)
            .frame(width: rect.width * scale, height: rect.height * scale)
            .position(x: rect.midX * scale, y: rect.midY * scale)
            .allowsHitTesting(false)
    }

    /// Moves one level on the sheet; the others stay where they are.
    private func levelDragGesture(_ id: UUID, plan: CGRect, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if blockDrag == nil {
                    let start = model.project.floors.first(where: { $0.id == id })?.sheetOffset ?? Point2(0, 0)
                    blockDrag = BlockDrag(site: false, level: id, start: start)
                }
                blockDrag?.translation = v.translation
            }
            .onEnded { v in
                guard let drag = blockDrag else { return }
                blockDrag = nil
                let w = max(Double(plan.width), 1), h = max(Double(plan.height), 1)
                let moved = Point2(drag.start.x + Double(v.translation.width / scale) / w,
                                   drag.start.y + Double(v.translation.height / scale) / h)
                model.editProject { p in
                    if let i = p.floors.firstIndex(where: { $0.id == id }) { p.floors[i].sheetOffset = moved }
                }
                render()
            }
    }

    private func blockDragGesture(site: Bool, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if blockDrag == nil {
                    let start = (site ? model.project.sheetSiteOffset : model.project.sheetPlanOffset) ?? Point2(0, 0)
                    blockDrag = BlockDrag(site: site, start: start)
                }
                blockDrag?.translation = v.translation
            }
            .onEnded { v in
                guard let drag = blockDrag else { return }
                blockDrag = nil
                let size = pageSize
                let moved = Point2(drag.start.x + Double(v.translation.width / scale / size.width),
                                   drag.start.y + Double(v.translation.height / scale / size.height))
                model.editProject { p in
                    if drag.site { p.sheetSiteOffset = moved } else { p.sheetPlanOffset = moved }
                }
                // Keep what was stored equal to where the block really ended up after clamping.
                tidyOffsets()
                render()
            }
    }

    /// Replaces a stored offset that ran past the page edge with the one the sheet actually used.
    private func tidyOffsets() {
        let i = SheetRenderer.settle(input(withLogo: false))
        var clean = i.project
        clean.sheetPlanOffset = nil
        clean.sheetSiteOffset = nil
        let showSite = i.includeSite && i.project.hasSitePanel
        let base = SheetRenderer.blocks(clean, template: i.template, showSite: showSite)
        let now = SheetRenderer.blocks(i.project, template: i.template, showSite: showSite)
        let size = SheetRenderer.page(i.project.orientation)
        let plan = Point2(Double((now.planDrawn.midX - base.planDrawn.midX) / size.width),
                          Double((now.planDrawn.midY - base.planDrawn.midY) / size.height))
        var site: Point2?
        if let a = now.site, let b = base.site {
            site = Point2(Double((a.midX - b.midX) / size.width), Double((a.midY - b.midY) / size.height))
        }
        model.setQuietly { p in
            if p.sheetPlanOffset != nil { p.sheetPlanOffset = plan }
            if p.sheetSiteOffset != nil, let site { p.sheetSiteOffset = site }
        }
    }

    private var layoutMoved: Bool {
        model.project.sheetPlanOffset != nil || model.project.sheetSiteOffset != nil || model.project.sheetSiteScale != nil
    }

    /// Under the preview: how to move things, the site plan's size, and a way back.
    private var layoutControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if previewPages > 1 {
                HStack(spacing: 12) {
                    Button {
                        previewPage = max(0, previewPage - 1)
                        render()
                    } label: { Image(systemName: "chevron.left").frame(width: 32, height: 28) }
                        .disabled(previewPage == 0)
                        .accessibilityLabel("Previous page")
                    Text("Page \(previewPage + 1) of \(previewPages)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    Button {
                        previewPage = min(previewPages - 1, previewPage + 1)
                        render()
                    } label: { Image(systemName: "chevron.right").frame(width: 32, height: 28) }
                        .disabled(previewPage >= previewPages - 1)
                        .accessibilityLabel("Next page")
                    Spacer()
                    Text("The levels take \(previewPages) pages so each stays readable.")
                        .font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
            }
            HStack {
                Text(moveMode
                     ? (hasSite && includeSite ? "Drag the plan or the site plan to where you want it." : "Drag the plan to where you want it.")
                     : "Touch and hold the plan, or tap Move, to reposition it.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(moveMode ? "Done moving" : "Move") { moveMode.toggle() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(moveMode ? Color.white : Theme.ink)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(moveMode ? Theme.ink : Color.white, in: Capsule())
                    .overlay(Capsule().stroke(Theme.line))
                    .buttonStyle(.plain)
                if layoutMoved {
                    Button("Reset layout") {
                        model.editProject { p in
                            p.sheetPlanOffset = nil
                            p.sheetSiteOffset = nil
                            p.sheetSiteScale = nil
                            for i in p.floors.indices { p.floors[i].sheetOffset = nil }
                        }
                        render()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                }
            }
            if hasSite && includeSite {
                HStack(spacing: 10) {
                    Text("Site plan size").font(.footnote).foregroundStyle(Theme.muted)
                    Slider(value: Binding(get: { model.project.sheetSiteScale ?? 1 },
                                          set: { v in model.setQuietly { $0.sheetSiteScale = v } }),
                           in: 0.5...1.8, onEditingChanged: { editing in if !editing { render() } })
                }
            }
        }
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
        if saveLogoForFuture {
            if let id = otherBrandID, var brand = model.store.brands.first(where: { $0.id == id }) {
                brand.logoPlacement = p
                model.store.saveBrand(brand)
            } else {
                model.store.logoPlacement = p
            }
        }
        writeFiles()
    }

    /// On: this home's logo, corner and size become the default for new homes.
    /// Off: a copy of the logo is kept with this home, so later changes elsewhere don't touch it.
    private func setSaveLogoForFuture(_ on: Bool) {
        saveLogoForFuture = on
        let id = model.project.id
        if on {
            if let own = homeLogo {
                if let brand = otherBrandID {
                    model.store.setBrandLogo(own, for: brand)
                } else {
                    model.store.setLogo(own)
                }
                model.store.setHomeLogo(nil, for: id)
                homeLogo = nil
            }
            if otherBrandID == nil { model.store.logoPlacement = placement }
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
        var input = SheetRenderer.Input(project: project, template: template, includeSite: includeSite && model.project.hasSitePanel,
                                        siteImage: model.siteImage)
        input.isoImages = isoImages
        if withLogo, showsBranding {
            input.logo = logo
            input.logoPlacement = placement
        }
        // The standard styles carry no branding by default.
        if !showsBranding { input.project.agencyName = "" }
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
                    PlanScene.snapshot($0, options: .cutaway(project), size: CGSize(width: 2400, height: 1800))
                }
                : []
            let previewInput = input(withLogo: false)
            previewPages = SheetRenderer.pageCount(previewInput)
            if previewPage >= previewPages { previewPage = 0 }
            preview = SheetRenderer.image(previewInput, scale: 1.5, page: previewPage)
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
        do {
            try SheetRenderer.pdf(i).write(to: pdf, options: .atomic)
            pdfURL = pdf
            pdfFailed = false
        } catch {
            // Usually a full iPhone. Say so, and leave a way to try again.
            pdfURL = nil
            pdfFailed = true
            model.show("The PDF couldn't be saved. Free up some space on this iPhone, then tap Try again.")
        }
    }

    /// What stops PDF, PNG and Share: the quality check's blockers, worked out after every change.
    private var exportBlockers: [PlanIssue] { model.issues.filter(\.isBlocker) }

    /// A fix tapped on the export screen. Fixes to the drawing go back to the plan, showing the spot;
    /// the address and north are set here.
    private func applyFix(_ fix: PlanIssue.Fix, to issue: PlanIssue, proxy: ScrollViewProxy) {
        switch fix {
        case .addAddress:
            editingAddress = true
        case .setNorth:
            openSections.insert("Site plan")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { withAnimation { proxy.scrollTo("north", anchor: .top) } }
        case .remove, .lineUp, .straighten, .closeGap:
            model.apply(fix, to: issue, addAddress: { editingAddress = true }, keepScanning: {})
            render()
        case .keepScanning:
            dismiss()
            model.show("Tap + then Scan a room to add this part.")
        case .showMe, .nameRooms, .setScale:
            model.apply(fix, to: issue, addAddress: { editingAddress = true }, keepScanning: {})
            dismiss()
        }
    }

    private func fileName(_ p: Project, _ t: PlanTemplate) -> String {
        let name = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1
        let suffix: String
        switch t {
        case .colour: suffix = "Floor plan"
        case .mono: suffix = "Floor plan BW"
        case .iso3D: suffix = "3D plan"
        }
        return PlanNumbers.fileName(from: "\(name) - \(suffix)")
    }
}

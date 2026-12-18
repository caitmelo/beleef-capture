import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: Front door

/// Shown once before the first scan: bring your own plan style, or use the standard one.
struct PlanStyleDoor: View {
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let brand = store.defaultBrand, brand.hasTemplate {
                        Text("Your style is saved").font(Theme.title(28))
                        Text("Every plan you scan is now drawn in it automatically. You can add the other styles now or later in Settings.")
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if brand.template(for: .mono) == nil {
                            NavigationLink("Add black & white") { TemplateMatchScreen(brandID: brand.id, style: .mono) }
                                .buttonStyle(SecondaryButton())
                        }
                        if brand.template(for: .iso3D) == nil {
                            NavigationLink("Add 3D") { TemplateMatchScreen(brandID: brand.id, style: .iso3D) }
                                .buttonStyle(SecondaryButton())
                        }
                        Button("Done") { dismiss() }.buttonStyle(PrimaryButton())
                    } else {
                        Text("Your plan style").font(Theme.title(28))
                        Text("Upload a floor plan you already use and the app will draw every plan the same way: colours, lettering, logo position, north symbol and disclaimer.")
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let brand = store.defaultBrand {
                            NavigationLink("Upload my plan style") { TemplateMatchScreen(brandID: brand.id, style: .colour) }
                                .buttonStyle(PrimaryButton())
                        }
                        Button("Use the standard style") { dismiss() }.buttonStyle(SecondaryButton())
                        Text("You can change this any time in Settings.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
        }
    }
}

// MARK: Hub

/// One brand's three plan styles, each either matched to a reference or standard.
struct PlanStyleHub: View {
    @EnvironmentObject private var store: ProjectStore
    var brandID: UUID

    var body: some View {
        Form {
            Section {
                ForEach(PlanTemplate.allCases) { style in
                    NavigationLink {
                        TemplateMatchScreen(brandID: brandID, style: style)
                    } label: {
                        HStack {
                            Text(style.title)
                            Spacer()
                            Text(hasTemplate(style) ? "Your style" : "Standard").foregroundStyle(Theme.muted)
                        }
                    }
                }
            } header: {
                HelpHeader(title: "Styles", help: "Match each style to a floor plan you already use. Plans are then drawn that way automatically; only the plan, address and sizes change.")
            }
        }
        .navigationTitle("Plan style")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func hasTemplate(_ style: PlanTemplate) -> Bool {
        store.brands.first { $0.id == brandID }?.template(for: style) != nil
    }
}

// MARK: Match and review

/// Pick a reference plan, see the sample home drawn the same way, adjust, save.
struct TemplateMatchScreen: View {
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    var brandID: UUID
    var style: PlanTemplate

    @State private var template = BrandTemplate()
    @State private var loaded = false
    @State private var reference: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var pickingFile = false
    @State private var pickingFont = false
    @State private var busy = false
    @State private var message: String?
    @State private var fontMessage: String?
    @State private var fontBusy = false
    @State private var licensed = false
    @State private var fontText = ""
    /// The logo cut out of the reference, and the brand's logo as it is now.
    @State private var cutLogo: UIImage?
    @State private var brandLogo: UIImage?
    @State private var logoItem: PhotosPickerItem?
    @State private var logoNote: String?
    /// The cut-out logo is already the brand's.
    @State private var cutUsed = false

    private var is3D: Bool { style == .iso3D }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                referenceCard
                previewCard
                logoCard
                if !is3D { drawingCard }
                if is3D { model3DCard }
                fontCard
                sheetCard
                if hadTemplate {
                    Button("Use the standard style instead", role: .destructive) {
                        store.setTemplate(nil, for: style, brand: brandID)
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
            .padding(16)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(style.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Discard") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    store.setTemplate(template, for: style, brand: brandID)
                    dismiss()
                }
                .disabled(busy || template.isEmpty)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let saved = store.brands.first(where: { $0.id == brandID })?.template(for: style) { template = saved }
            fontText = template.fontFamily ?? ""
            brandLogo = store.brandLogo(brandID)
        }
        .onChange(of: photoItem) { _, item in loadPhoto(item) }
        .onChange(of: logoItem) { _, item in loadLogo(item) }
    }

    private var hadTemplate: Bool {
        store.brands.first { $0.id == brandID }?.template(for: style) != nil
    }

    // MARK: Reference

    private var referenceCard: some View {
        card("Reference plan") {
            if let reference {
                Image(uiImage: reference).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 190)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if TemplateMatcher.canMatch {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Photo", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        pickingFile = true
                    } label: {
                        Label("PDF or file", systemImage: "doc").frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.pdf, .image]) { result in
                        if case .success(let url) = result, let image = TemplateMatcher.image(fromFile: url) {
                            startMatch(image)
                        } else if case .success = result {
                            message = "That file couldn't be opened. Try a PDF, PNG or JPEG."
                        }
                    }
                }
                .tint(Theme.ink)
                .disabled(busy)
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Reading the style…").font(.footnote).foregroundStyle(Theme.muted)
                    }
                } else if reference == nil {
                    Text("Upload a \(style.title) floor plan you already use. The app reads its colours, lettering and layout.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    NeedsInternetNote(queued: "You can still set the style by hand below.")
                }
            } else {
                Text(TemplateMatcher.noAIMessage + ". You can set the style by hand below.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            await MainActor.run {
                photoItem = nil
                if let data, let image = UIImage(data: data) {
                    startMatch(image)
                } else {
                    message = "That photo couldn't be opened."
                }
            }
        }
    }

    private func startMatch(_ image: UIImage) {
        reference = image
        busy = true
        message = nil
        let wanted = style
        Task {
            let outcome = await TemplateMatcher.match(image, style: wanted)
            await MainActor.run {
                busy = false
                switch outcome {
                case .matched(let found):
                    template = found
                    fontText = found.fontFamily ?? ""
                    message = "Matched. Check the preview and adjust anything below, then Save."
                    resolveFont()
                    takeLogo(from: image, template: found)
                case .noAI:
                    message = TemplateMatcher.noAIMessage + "."
                case .failed(let why):
                    message = why
                }
            }
        }
    }

    // MARK: Logo

    /// Cuts the logo out of the reference. A brand with no logo keeps it straight away.
    private func takeLogo(from image: UIImage, template found: BrandTemplate) {
        guard let box = found.layout?["logo"], let logo = TemplateMatcher.cutLogo(from: image, box: box) else {
            cutLogo = nil
            return
        }
        cutLogo = logo
        cutUsed = false
        if store.brandLogo(brandID) == nil {
            store.setBrandLogo(logo, for: brandID)
            brandLogo = store.brandLogo(brandID)
            cutUsed = true
            logoNote = "Logo taken from your plan."
        } else {
            logoNote = "This logo was found on your plan."
        }
    }

    private func loadLogo(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            await MainActor.run {
                logoItem = nil
                if let data, let image = UIImage(data: data) {
                    store.setBrandLogo(image, for: brandID)
                    brandLogo = store.brandLogo(brandID)
                    cutLogo = nil
                    logoNote = "Using your uploaded logo."
                } else {
                    logoNote = "That image couldn't be opened."
                }
            }
        }
    }

    /// The logo the plans will carry: the one cut from the reference, or another uploaded.
    private var logoCard: some View {
        card("Logo") {
            if let shown = (cutUsed ? brandLogo : cutLogo) ?? brandLogo {
                Image(uiImage: shown).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 70)
                    .padding(8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            logoButtons
            if let logoNote {
                Text(logoNote).font(.footnote).foregroundStyle(Theme.muted)
            } else if cutLogo == nil && brandLogo == nil {
                Text("Upload a plan above and the logo is taken from it, or upload your logo here.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var logoButtons: some View {
        HStack(spacing: 10) {
            if let cutLogo, !cutUsed {
                Button("Use this logo") {
                    store.setBrandLogo(cutLogo, for: brandID)
                    brandLogo = store.brandLogo(brandID)
                    cutUsed = true
                    logoNote = "Logo taken from your plan."
                }
                .buttonStyle(.bordered).tint(Theme.ink)
            }
            PhotosPicker(selection: $logoItem, matching: .images) {
                Text(cutLogo == nil && brandLogo == nil ? "Upload logo" : "Upload a different logo")
            }
            .buttonStyle(.bordered).tint(Theme.ink)
        }
    }

    // MARK: Preview

    private var previewCard: some View {
        card("Preview") {
            TemplatePreview(style: style, template: template, logo: (cutUsed ? brandLogo : cutLogo) ?? brandLogo)
                .frame(maxWidth: .infinity)
                .frame(height: 230)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("The sample home, drawn in this style.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Fields

    private var drawingCard: some View {
        card("Drawing") {
            colourRow("Walls", \.wallHex, standard: UIColor(white: 0.07, alpha: 1))
            stepperRow("Wall thickness", \.wallScale, standard: 1, range: 0.5...2, step: 0.1)
            colourRow("Page", \.paperHex, standard: .white)
            colourRow("Rooms", \.fillHex, standard: .white)
            colourRow("Doors, windows, fixtures", \.lineHex, standard: UIColor(white: 0.25, alpha: 1))
            colourRow("Room names", \.labelHex, standard: UIColor(white: 0.1, alpha: 1))
            Toggle("Room names in capitals", isOn: Binding(get: { template.uppercase ?? true }, set: { template.uppercase = $0 }))
                .tint(Theme.ink)
            Picker("Room name weight", selection: Binding(get: { template.labelWeight ?? "medium" }, set: { template.labelWeight = $0 })) {
                Text("Regular").tag("regular")
                Text("Medium").tag("medium")
                Text("Semibold").tag("semibold")
                Text("Bold").tag("bold")
            }
            stepperRow("Room name size", \.labelScale, standard: 1, range: 0.6...1.8, step: 0.1)
            Picker("Room sizes", selection: Binding(get: { template.sizeFormat ?? .plain }, set: { template.sizeFormat = $0 })) {
                ForEach(SizeFormat.allCases) { Text($0.example).tag($0) }
            }
        }
    }

    private var model3DCard: some View {
        card("3D") {
            stepperRow("Wall height (m)", \.wallHeight, standard: 2.2, range: 0.3...3, step: 0.1)
            colourRow("Walls", \.wall3DHex, standard: UIColor(white: 0.97, alpha: 1))
            Toggle("One flat floor colour", isOn: Binding(get: { template.floor3DHex != nil }, set: { on in
                template.floor3DHex = on ? "#F2EAD8" : nil
            }))
            .tint(Theme.ink)
            if template.floor3DHex != nil {
                colourRow("Floor", \.floor3DHex, standard: UIColor(white: 0.95, alpha: 1))
            }
            stepperRow("View angle (degrees down)", \.cameraPitch, standard: 55, range: 25...85, step: 5)
        }
    }

    private var fontCard: some View {
        card("Font") {
            TextField("Font name, e.g. Montserrat", text: $fontText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                .onSubmit { commitFont() }
            if fontBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Looking for the font…").font(.footnote).foregroundStyle(Theme.muted)
                }
            } else if let fontMessage {
                Text(fontMessage).font(.footnote).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if fontMissing && !fontBusy {
                Button("Find this font") { commitFont() }
                    .buttonStyle(.bordered).tint(Theme.ink)
                NeedsInternetNote(queued: "Fetching a font needs a connection; an uploaded font file works now.")
                if !(template.similarFonts ?? []).isEmpty {
                    Button("Use closest match") { useClosest() }
                        .buttonStyle(.bordered).tint(Theme.ink)
                }
                Toggle("I have a licence to use this font", isOn: $licensed)
                    .font(.footnote)
                    .tint(Theme.ink)
                Button("Upload font file") { pickingFont = true }
                    .buttonStyle(.bordered).tint(Theme.ink)
                    .disabled(!licensed)
                    .fileImporter(isPresented: $pickingFont, allowedContentTypes: Self.fontTypes) { result in
                        guard case .success(let url) = result else { return }
                        if let family = FontLibrary.importFile(url) {
                            template.fontFamily = family
                            fontText = family
                            fontMessage = "Using \(family)."
                        } else {
                            fontMessage = "That file couldn't be used. It needs to be a .ttf or .otf font."
                        }
                    }
            }
        }
    }

    private static var fontTypes: [UTType] {
        var types: [UTType] = [.font]
        if let ttf = UTType(filenameExtension: "ttf") { types.append(ttf) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        return types
    }

    /// A font is named but the app can't draw with it yet.
    private var fontMissing: Bool {
        let name = fontText.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && FontLibrary.available(name) == nil
    }

    private func commitFont() {
        let name = fontText.trimmingCharacters(in: .whitespaces)
        template.fontFamily = name.isEmpty ? nil : name
        if name.isEmpty {
            fontMessage = "Using the standard font."
        } else {
            resolveFont()
        }
    }

    /// Uses the named font if iOS has it, otherwise looks for it in Google Fonts.
    private func resolveFont() {
        guard let name = template.fontFamily, !name.isEmpty else {
            fontMessage = "Using the standard font."
            return
        }
        if let have = FontLibrary.available(name) {
            template.fontFamily = have
            fontText = have
            fontMessage = "Using \(have)."
            return
        }
        fontBusy = true
        fontMessage = nil
        Task {
            let found = await FontLibrary.fetchGoogle(name)
            await MainActor.run {
                fontBusy = false
                if let found {
                    template.fontFamily = found
                    fontText = found
                    fontMessage = "Using \(found), from Google Fonts."
                } else {
                    fontMessage = "\(name) isn't a free font the app can fetch. Upload the font file, or use the closest match. Using the standard font until then."
                }
            }
        }
    }

    /// Tries the look-alike families in order and keeps the first one that can be fetched.
    private func useClosest() {
        let candidates = template.similarFonts ?? []
        guard !candidates.isEmpty else { return }
        fontBusy = true
        fontMessage = nil
        Task {
            var found: String?
            for candidate in candidates {
                if let have = await FontLibrary.fetchGoogle(candidate) {
                    found = have
                    break
                }
            }
            let result = found
            await MainActor.run {
                fontBusy = false
                if let result {
                    template.fontFamily = result
                    fontText = result
                    fontMessage = "Using \(result), the closest free match. Compare the preview with your reference above."
                } else {
                    fontMessage = "Using the standard font."
                }
            }
        }
    }

    private var sheetCard: some View {
        card("Sheet") {
            Picker("Orientation", selection: Binding(get: { template.orientation ?? .landscape }, set: { template.orientation = $0 })) {
                ForEach(SheetOrientation.allCases) { Text($0.title).tag($0) }
            }
            Picker("North symbol", selection: Binding(get: { template.northStyle ?? .arrow }, set: { template.northStyle = $0 })) {
                ForEach(NorthStyle.allCases) { Text($0.title).tag($0) }
            }
            Picker("North symbol corner", selection: Binding(get: { template.northSide ?? .left }, set: { template.northSide = $0 })) {
                ForEach(NorthSide.allCases) { Text($0.title).tag($0) }
            }
            Picker("Logo", selection: Binding(get: { template.logoCorner ?? .topRight }, set: { corner in
                template.logoCorner = corner
                // A corner picked by hand replaces the spot read from the reference.
                template.logoX = nil
                template.logoY = nil
            })) {
                ForEach(LogoPlacement.Corner.allCases) { Text($0.title).tag($0) }
            }
            stepperRow("Logo size", \.logoWidth, standard: 0.16, range: 0.06...0.3, step: 0.02)
            if !is3D {
                Picker("Address", selection: Binding(get: { template.addressPlacement ?? (style == .mono ? "bottom" : "top") },
                                                    set: { template.addressPlacement = $0 })) {
                    Text("Top").tag("top")
                    Text("Bottom").tag("bottom")
                }
                Picker("Address alignment", selection: Binding(get: { template.addressAlign ?? "left" }, set: { template.addressAlign = $0 })) {
                    Text("Left").tag("left")
                    Text("Centre").tag("center")
                    Text("Right").tag("right")
                }
                Toggle("Address in capitals", isOn: Binding(get: { template.addressUppercase ?? false }, set: { template.addressUppercase = $0 }))
                    .tint(Theme.ink)
            }
            Toggle("Internal size", isOn: Binding(get: { template.showInternalSize ?? true }, set: { template.showInternalSize = $0 }))
                .tint(Theme.ink)
            VStack(alignment: .leading, spacing: 4) {
                Text("Disclaimer").font(.system(.caption)).foregroundStyle(Theme.muted)
                TextField("Leave blank to keep the brand's disclaimer", text: Binding(get: { template.disclaimer ?? "" }, set: { text in
                    template.disclaimer = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
                }), axis: .vertical)
                .lineLimit(2...6)
                .font(.footnote)
                .padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
            }
        }
    }

    // MARK: Pieces

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.muted).textCase(.uppercase)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func colourRow(_ title: String, _ path: WritableKeyPath<BrandTemplate, String?>, standard: UIColor) -> some View {
        let binding = Binding<Color>(
            get: {
                let hex = template[keyPath: path]
                return Color(uiColor: hex.flatMap { UIColor(hex: $0) } ?? standard)
            },
            set: { template[keyPath: path] = TemplateMatchScreen.hex($0) }
        )
        return ColorPicker(title, selection: binding, supportsOpacity: false)
    }

    private func stepperRow(_ title: String, _ path: WritableKeyPath<BrandTemplate, Double?>, standard: Double,
                            range: ClosedRange<Double>, step: Double) -> some View {
        let binding = Binding<Double>(
            get: { template[keyPath: path] ?? standard },
            set: { template[keyPath: path] = ($0 * 100).rounded() / 100 }
        )
        let shown = template[keyPath: path] ?? standard
        return Stepper(value: binding, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: step >= 1 ? "%.0f" : "%.2f", shown)).foregroundStyle(Theme.muted).monospacedDigit()
            }
        }
    }

    /// "#RRGGBB" for a picked colour, kept inside the ordinary range.
    static func hex(_ color: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func part(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(r), part(g), part(b))
    }
}

// MARK: Preview drawing

/// The sample home drawn with a template: the 2D plan, or the 3D view for the 3D style.
struct TemplatePreview: View {
    var style: PlanTemplate
    var template: BrandTemplate
    /// The brand's logo, shown where the template puts it.
    var logo: UIImage? = nil
    @State private var iso: UIImage?

    var body: some View {
        drawing
            .overlay { logoOverlay }
    }

    /// Where the logo sits on the page, as fractions: the reference's own spot, else its corner.
    private var logoSpot: CGPoint {
        if let x = template.logoX, let y = template.logoY { return CGPoint(x: x, y: y) }
        switch template.logoCorner ?? .topRight {
        case .topLeft: return CGPoint(x: 0.14, y: 0.1)
        case .topRight: return CGPoint(x: 0.86, y: 0.1)
        case .bottomLeft: return CGPoint(x: 0.14, y: 0.9)
        case .bottomRight: return CGPoint(x: 0.86, y: 0.9)
        }
    }

    @ViewBuilder private var logoOverlay: some View {
        if let logo {
            GeometryReader { geo in
                let spot = logoSpot
                Image(uiImage: logo).resizable().scaledToFit()
                    .frame(width: geo.size.width * CGFloat(template.logoWidth ?? 0.16), height: geo.size.height * 0.16)
                    .position(x: geo.size.width * spot.x, y: geo.size.height * spot.y)
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var drawing: some View {
        if style == .iso3D {
            ZStack {
                if let iso {
                    Image(uiImage: iso).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .task(id: template) {
                // Wait for the fingers to stop before drawing the 3D view again.
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
                var options = PlanScene.Options()
                options.template = .iso3D
                options.wallHeight = min(max(template.wallHeight ?? 2.2, 0.3), 3)
                options.wallHex = template.wall3DHex
                options.floorHex = template.floor3DHex
                options.pitchDegrees = template.cameraPitch
                iso = PlanScene.snapshot(SampleHome.floor(), options: options, size: CGSize(width: 900, height: 700))
            }
        } else {
            Canvas { context, size in
                let floor = SampleHome.floor()
                guard let b = floor.bounds else { return }
                let planStyle = PlanStyle.make(style, accent: .black, overrides: template)
                context.withCGContext { cg in
                    cg.setFillColor(planStyle.paper.cgColor)
                    cg.fill(CGRect(origin: .zero, size: size))
                    let vp = PlanViewport.fit(min: b.min, max: b.max, in: CGRect(origin: .zero, size: size), margin: 14)
                    PlanRenderer.draw(floor, in: cg, viewport: vp, style: planStyle, options: PlanDrawOptions())
                }
            }
        }
    }
}

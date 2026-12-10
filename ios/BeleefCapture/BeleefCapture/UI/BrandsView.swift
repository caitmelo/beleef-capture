import PhotosUI
import SwiftUI

/// What the brand rows ask the Settings screen to do. The screen owns the navigation and the
/// rename and delete prompts, so they don't sit inside the list rows (where they close by themselves).
struct BrandActions {
    var open: Brand?
    /// The brand just added, which opens with a Done button.
    var newID: UUID?
    var renaming: Brand?
    var newName = ""
    var deleting: Brand?
}

/// The "Branding" rows in Settings: every saved brand, with the default marked.
/// Swipe left to delete; touch and hold to rename, make default or delete.
struct BrandsSection: View {
    @EnvironmentObject private var store: ProjectStore
    @Binding var actions: BrandActions

    var body: some View {
        Section {
            ForEach(store.brands) { brand in
                Button {
                    actions.open = brand
                } label: {
                    HStack(spacing: 12) {
                        if let logo = store.brandLogo(brand.id) {
                            Image(uiImage: logo).resizable().scaledToFit().frame(width: 44, height: 30)
                        } else {
                            Image(systemName: "building.2").frame(width: 44, height: 30).foregroundStyle(Theme.muted)
                        }
                        Text(brand.title).foregroundStyle(Theme.ink)
                        Spacer()
                        if brand.id == store.defaultBrand?.id {
                            Text("Default").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted.opacity(0.6))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if store.brands.count > 1 {
                        Button("Delete", role: .destructive) { actions.deleting = brand }
                    }
                }
                .contextMenu {
                    Button {
                        actions.newName = brand.name
                        actions.renaming = brand
                    } label: { Label("Rename", systemImage: "pencil") }
                    if brand.id != store.defaultBrand?.id {
                        Button {
                            store.makeDefaultBrand(brand.id)
                        } label: { Label("Use as the default", systemImage: "checkmark.circle") }
                    }
                    if store.brands.count > 1 {
                        Button(role: .destructive) {
                            actions.deleting = brand
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            Button {
                let brand = store.addBrand()
                actions.newID = brand.id
                actions.open = brand
            } label: {
                Label("Add a brand", systemImage: "plus")
            }
        } header: {
            HelpHeader(title: "Branding", help: "A brand is a logo, agency name, colour and disclaimer. New plans use the default brand. Swipe left to delete one; touch and hold to rename it.")
        }
        .onAppear { store.refreshDefaultBrand() }
    }
}

/// "Your floor plan template" in Settings: upload one, replace it or remove it. With one, every plan is
/// drawn in it automatically; without, plans use the standard styles with no branding.
struct FloorPlanTemplateSection: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var confirmRemove = false

    var body: some View {
        Section {
            if let brand = store.defaultBrand {
                if brand.hasTemplate {
                    templateRow(brand)
                    NavigationLink("Replace template") {
                        TemplateMatchScreen(brandID: brand.id, style: Self.firstStyle(brand) ?? .colour)
                    }
                    NavigationLink("Black & white and 3D") { PlanStyleHub(brandID: brand.id) }
                    Button("Remove template", role: .destructive) { confirmRemove = true }
                } else {
                    NavigationLink {
                        TemplateMatchScreen(brandID: brand.id, style: .colour)
                    } label: {
                        Label("Upload template", systemImage: "square.and.arrow.up")
                    }
                }
            }
        } header: {
            HelpHeader(title: "Plan template", help: store.defaultBrand?.hasTemplate == true
                 ? "Every plan is drawn in your template: colours, lettering, logo and layout."
                 : "Upload a floor plan you already use and every plan is drawn the same way. Until then plans use the standard styles, with no branding.")
        }
        .confirmationDialog("Remove your template?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove template", role: .destructive) {
                if let id = store.defaultBrand?.id {
                    for style in PlanTemplate.allCases { store.setTemplate(nil, for: style, brand: id) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Plans go back to the standard styles.")
        }
    }

    /// The first style the brand has a template for.
    static func firstStyle(_ brand: Brand) -> PlanTemplate? {
        PlanTemplate.allCases.first { brand.template(for: $0) != nil }
    }

    private func templateRow(_ brand: Brand) -> some View {
        HStack(spacing: 12) {
            if let logo = store.brandLogo(brand.id) {
                Image(uiImage: logo).resizable().scaledToFit().frame(width: 44, height: 30)
            } else {
                Image(systemName: "doc.richtext").frame(width: 44, height: 30).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(brand.title).foregroundStyle(Theme.ink)
                Text(PlanTemplate.allCases.filter { brand.template(for: $0) != nil }.map(\.title).joined(separator: ", "))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
}

extension View {
    /// Opens, renames and deletes brands for the rows above. Attach to the whole Settings form.
    func brandActions(_ actions: Binding<BrandActions>, store: ProjectStore) -> some View {
        self
            .navigationDestination(item: actions.open) { brand in
                BrandEditor(brand: brand, isNew: brand.id == actions.wrappedValue.newID)
            }
            .alert("Rename brand", isPresented: Binding(get: { actions.wrappedValue.renaming != nil },
                                                       set: { if !$0 { actions.wrappedValue.renaming = nil } })) {
                TextField("Brand name", text: actions.newName)
                Button("Save") {
                    let name = actions.wrappedValue.newName.trimmingCharacters(in: .whitespaces)
                    if var b = actions.wrappedValue.renaming, !name.isEmpty {
                        b.name = name
                        store.saveBrand(b)
                    }
                    actions.wrappedValue.renaming = nil
                }
                Button("Cancel", role: .cancel) { actions.wrappedValue.renaming = nil }
            }
            .confirmationDialog("Delete this brand?",
                                isPresented: Binding(get: { actions.wrappedValue.deleting != nil },
                                                     set: { if !$0 { actions.wrappedValue.deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete brand", role: .destructive) {
                    if let b = actions.wrappedValue.deleting { store.deleteBrand(b.id) }
                    actions.wrappedValue.deleting = nil
                }
                Button("Cancel", role: .cancel) { actions.wrappedValue.deleting = nil }
            } message: {
                Text("Plans already made in this brand keep their details but lose its logo.")
            }
    }
}

/// One brand: its name, logo, agency name, colour and disclaimer.
struct BrandEditor: View {
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State var brand: Brand
    var isNew = false
    @State private var accent = Color.black
    @State private var corner: LogoPlacement.Corner = .topRight
    @State private var logoItem: PhotosPickerItem?
    @State private var logo: UIImage?
    @State private var confirmDelete = false
    /// The inspector's name, kept for every report (the same setting the routine report asks for).
    @AppStorage("inspectorName") private var inspectorName = ""

    private var isDefault: Bool { brand.id == store.defaultBrand?.id }

    var body: some View {
        formContent
            .navigationTitle(brand.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isNew {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() } }
                }
            }
            .onAppear {
                // The list may hold newer details than the copy this screen was opened with.
                if let current = store.brands.first(where: { $0.id == brand.id }) { brand = current }
                accent = Color(uiColor: UIColor(hex: brand.accentHex) ?? .black)
                corner = nearestCorner(brand.logoPlacement)
                logo = store.brandLogo(brand.id)
            }
            .onDisappear { save() }
            .onChange(of: corner) { _, c in brand.logoPlacement = .corner(c, width: brand.logoPlacement.width) }
            .onChange(of: accent) { _, c in brand.accentHex = UIColor(c).hexString }
            .onChange(of: logoItem) { _, item in applyPickedLogo(item) }
            .confirmationDialog("Delete this brand?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete brand", role: .destructive) {
                    let id = brand.id
                    deleted = true
                    store.deleteBrand(id)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Plans already made in this brand keep their details but lose its logo.")
            }
    }

    @ViewBuilder
    private var formContent: some View {
        Form {
            Section("Name") {
                TextField("Brand name", text: $brand.name)
            }

            Section {
                if let currentLogo = logo {
                    HStack {
                        Spacer()
                        Image(uiImage: currentLogo).resizable().scaledToFit().frame(maxHeight: 90)
                        Spacer()
                    }
                    .listRowBackground(Color.white)
                    Picker("Position", selection: $corner) {
                        ForEach(LogoPlacement.Corner.allCases) { Text($0.title).tag($0) }
                    }
                    HStack {
                        Text("Size")
                        Slider(value: $brand.logoPlacement.width, in: 0.06...0.3)
                    }
                    PhotosPicker("Replace logo", selection: $logoItem, matching: .images)
                    Button("Remove logo", role: .destructive) {
                        store.setBrandLogo(nil, for: brand.id)
                        logo = nil
                    }
                } else {
                    PhotosPicker(selection: $logoItem, matching: .images) {
                        Label("Upload a logo", systemImage: "photo.badge.plus")
                    }
                }
            } header: {
                HelpHeader(title: "Logo", help: "A PNG with a transparent background looks best. Without a logo, the agency name is printed instead.")
            }

            Section {
                NavigationLink {
                    PlanStyleHub(brandID: brand.id)
                } label: {
                    HStack {
                        Text("Plan style")
                        Spacer()
                        Text(styleSummary).foregroundStyle(Theme.muted)
                    }
                }
            } header: {
                HelpHeader(title: "Style", help: "Match this brand's plans to a floor plan you already use: colours, lettering, font and layout.")
            }

            Section {
                TextField("Agency name", text: $brand.agencyName)
                TextField("Office address", text: Binding(get: { brand.officeAddress ?? "" },
                                                          set: { brand.officeAddress = $0.isEmpty ? nil : $0 }), axis: .vertical)
                    .lineLimit(1...3)
                TextField("Phone", text: Binding(get: { brand.phone ?? "" }, set: { brand.phone = $0.isEmpty ? nil : $0 }))
                    .keyboardType(.phonePad)
                TextField("Inspector name", text: $inspectorName)
                    .textContentType(.name)
            } header: {
                HelpHeader(title: "Agency", help: "Printed at the top of every page of an inspection report, with the logo: agency name, office address, phone and the inspector's name.")
            }

            Section {
                TextField("Disclaimer", text: $brand.disclaimer, axis: .vertical)
                    .lineLimit(3...8)
                    .font(.footnote)
            } header: {
                HelpHeader(title: "Disclaimer", help: "Printed along the bottom of the sheet when the disclaimer is switched on.")
            }

            Section {
                if isDefault {
                    Text("This is the default brand for new plans.").foregroundStyle(Theme.muted)
                } else {
                    Button("Use as the default") {
                        save()
                        store.makeDefaultBrand(brand.id)
                    }
                    if store.brands.count > 1 {
                        Button("Delete brand", role: .destructive) { confirmDelete = true }
                    }
                }
            }
        }
    }

    /// "Standard", or which styles have been matched.
    private var styleSummary: String {
        let current = store.brands.first { $0.id == brand.id }
        let matched = PlanTemplate.allCases.filter { current?.template(for: $0) != nil }
        if matched.isEmpty { return "Standard" }
        return matched.count == PlanTemplate.allCases.count ? "Your style" : "Your style (\(matched.count) of 3)"
    }

    private func applyPickedLogo(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                await MainActor.run {
                    store.setBrandLogo(image, for: brand.id)
                    logo = store.brandLogo(brand.id)
                }
            }
            await MainActor.run { logoItem = nil }
        }
    }

    @State private var deleted = false

    private func save() {
        // A deleted brand must not be written back as the screen closes.
        guard !deleted, store.brands.contains(where: { $0.id == brand.id }) else { return }
        store.saveBrand(brand)
    }

    private func nearestCorner(_ p: LogoPlacement) -> LogoPlacement.Corner {
        switch (p.x < 0.5, p.y < 0.5) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }
}

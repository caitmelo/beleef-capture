import PhotosUI
import SwiftUI

/// The "Branding" rows in Settings: every saved brand, with the default marked.
struct BrandsSection: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var newBrand: Brand?

    var body: some View {
        Section {
            if let main = store.defaultBrand {
                NavigationLink {
                    PlanStyleHub(brandID: main.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Change style")
                        Text(main.hasTemplate ? "Plans are drawn in your own style" : "Plans are drawn in the standard style")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            ForEach(store.brands) { brand in
                NavigationLink {
                    BrandEditor(brand: brand)
                } label: {
                    HStack(spacing: 12) {
                        if let logo = store.brandLogo(brand.id) {
                            Image(uiImage: logo).resizable().scaledToFit().frame(width: 44, height: 30)
                        } else {
                            Image(systemName: "building.2").frame(width: 44, height: 30).foregroundStyle(Theme.muted)
                        }
                        Text(brand.title)
                        Spacer()
                        if brand.id == store.defaultBrand?.id {
                            Text("Default").font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            Button {
                newBrand = store.addBrand()
            } label: {
                Label("Add a brand", systemImage: "plus")
            }
        } header: {
            Text("Branding")
        } footer: {
            Text("A brand is a logo, agency name, colour and disclaimer. New plans use the default brand; pick another for any plan when you export.")
        }
        .onAppear { store.refreshDefaultBrand() }
        .sheet(item: $newBrand) { brand in
            NavigationStack { BrandEditor(brand: brand, isNew: true) }
                .environmentObject(store)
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
                Text("Logo")
            } footer: {
                Text("A PNG with a transparent background looks best. Without a logo, the agency name is printed instead.")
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
            } footer: {
                Text("Match this brand's plans to a floor plan you already use: colours, lettering, font and layout.")
            }

            Section("Agency") {
                TextField("Agency name", text: $brand.agencyName)
                ColorPicker("Accent colour", selection: $accent, supportsOpacity: false)
            }

            Section {
                TextField("Disclaimer", text: $brand.disclaimer, axis: .vertical)
                    .lineLimit(3...8)
                    .font(.footnote)
            } header: {
                Text("Disclaimer")
            } footer: {
                Text("Printed along the bottom of the sheet when the disclaimer is switched on.")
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

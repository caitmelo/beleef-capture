import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var accent = Color.black
    @State private var logoItem: PhotosPickerItem?
    @State private var corner: LogoPlacement.Corner = .topRight

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let logo = store.logo {
                        HStack {
                            Spacer()
                            Image(uiImage: logo).resizable().scaledToFit().frame(maxHeight: 90)
                            Spacer()
                        }
                        .listRowBackground(Color.white)
                        Picker("Position", selection: $corner) {
                            ForEach(LogoPlacement.Corner.allCases) { Text($0.title).tag($0) }
                        }
                        .onChange(of: corner) { _, c in
                            store.logoPlacement = .corner(c, width: store.logoPlacement.width)
                        }
                        HStack {
                            Text("Size")
                            Slider(value: Binding(get: { store.logoPlacement.width }, set: { w in
                                var p = store.logoPlacement
                                p.width = w
                                // Keep it tucked into its corner as it grows.
                                p = .corner(corner, width: w)
                                store.logoPlacement = p
                            }), in: 0.06...0.3)
                        }
                        PhotosPicker("Replace logo", selection: $logoItem, matching: .images)
                        Button("Remove logo", role: .destructive) { store.setLogo(nil) }
                    } else {
                        PhotosPicker(selection: $logoItem, matching: .images) {
                            Label("Upload your logo", systemImage: "photo.badge.plus")
                        }
                    }
                } header: {
                    Text("Logo")
                } footer: {
                    Text("Used on every plan. A PNG with a transparent background looks best. You can drag it to a different spot on any plan when you export.")
                }

                Section {
                    TextField("Agency name", text: $store.agencyName)
                    ColorPicker("Accent colour", selection: $accent, supportsOpacity: false)
                        .onChange(of: accent) { _, c in store.accentHex = UIColor(c).hexString }
                } header: {
                    Text("Plan branding")
                } footer: {
                    Text("The accent colour is used for the suburb line on colour plans. Without a logo, the agency name is printed instead.")
                }

                Section("New plans") {
                    Picker("Template", selection: $store.defaultTemplateRaw) {
                        ForEach(PlanTemplate.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                }

                AIKeySection()

                Section {
                    TextField("Analysis server", text: $inspections.analysisServer)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Inspections")
                } footer: {
                    Text("Web address of the server that reads inspection videos. Leave it empty to fill condition reports in yourself.")
                }

                Section {
                    NavigationLink("Help") { HelpScreen() }
                } footer: {
                    Text("How to scan, and answers to common questions.")
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    LabeledContent("Scanning", value: Device.canScan ? "LiDAR available" : "Not available on this device")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                accent = Color(uiColor: UIColor(hex: store.accentHex) ?? .black)
                corner = nearestCorner(store.logoPlacement)
            }
            .onChange(of: logoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run { store.setLogo(image) }
                    }
                    await MainActor.run { logoItem = nil }
                }
            }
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
}

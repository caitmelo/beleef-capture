import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var brandActions = BrandActions()
    @AppStorage("tenantMode") private var tenantMode = false
    @State private var practising = false

    var body: some View {
        NavigationStack {
            Form {
                FloorPlanTemplateSection()
                BrandsSection(actions: $brandActions)

                Section {
                    Button { practising = true } label: {
                        Label(PracticeRun.title, systemImage: "graduationcap").foregroundStyle(Theme.ink)
                    }
                    HStack {
                        Toggle("Tenant mode", isOn: $tenantMode).tint(Theme.ink)
                        HelpDot(text: "For a tenant doing their own inspection. The app shows only the inspection: filming with a guide, the report, signing and sharing.")
                    }
                    NavigationLink("Help") { HelpScreen() }
                }

                AIKeySection()

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    LabeledContent("Scanning", value: Device.canScan ? "LiDAR available" : "Not available on this device")
                }

                Section {
                    HStack {
                        LabeledContent("Scan backups", value: ScanBackup.lastPlace?.text ?? "After your first scan")
                        HelpDot(text: "Every scan is copied here as a .beleefscan file (without video) after scanning and after editing. Open one in the app to get the home back.")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .brandActions($brandActions, store: store)
            .fullScreenCover(isPresented: $practising) {
                PracticeView { practising = false }
                    .environmentObject(store)
                    .environmentObject(inspections)
            }
        }
    }
}

import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var brandActions = BrandActions()
    @AppStorage("tenantMode") private var tenantMode = false

    var body: some View {
        NavigationStack {
            Form {
                FloorPlanTemplateSection()
                BrandsSection(actions: $brandActions)

                Section {
                    Toggle("Tenant mode", isOn: $tenantMode).tint(Theme.ink)
                } footer: {
                    Text("For a tenant doing their own inspection. The app shows only the inspection: filming with a guide, the report, signing and sharing.")
                }

                Section {
                    NavigationLink("Help") { HelpScreen() }
                } footer: {
                    Text("How to scan, and answers to common questions.")
                }

                AIKeySection()

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    LabeledContent("Scanning", value: Device.canScan ? "LiDAR available" : "Not available on this device")
                }

                Section {
                    LabeledContent("Scan backups", value: ScanBackup.lastPlace?.text ?? "After your first scan")
                } footer: {
                    Text("Every scan is copied here as a .beleefscan file (without video) after scanning and after editing. Open one in the app to get the home back.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .brandActions($brandActions, store: store)
        }
    }
}

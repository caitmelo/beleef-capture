import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var brandActions = BrandActions()

    var body: some View {
        NavigationStack {
            Form {
                BrandsSection(actions: $brandActions)

                AIKeySection()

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
            .brandActions($brandActions, store: store)
        }
    }
}

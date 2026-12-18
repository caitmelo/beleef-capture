import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var brandActions = BrandActions()
    @AppStorage("tenantMode") private var tenantMode = false
    /// How plans are made from a scan: Apple walls (the default) or the full clean-up. New scans and Rebuild use it.
    @AppStorage(PlanMode.settingKey) private var planMode = PlanMode.appleWalls.rawValue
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

                Section {
                    Picker("Plan cleanup", selection: $planMode) {
                        ForEach(PlanMode.allCases) { mode in
                            Text(mode == .appleWalls ? "\(mode.title) (default)" : mode.title).tag(mode.rawValue)
                        }
                    }
                    .tint(Theme.ink)
                } header: {
                    Text("Plan cleanup")
                } footer: {
                    Text((PlanMode(rawValue: planMode) ?? .appleWalls).detail + " Used for new scans and Rebuild; homes already made keep their plan.")
                }

                AIKeySection()

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    LabeledContent("Scanning", value: Device.canScan ? "LiDAR available" : "Not available on this device")
                }

                BackupSection()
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

import SwiftUI

/// How the app was opened for a tenant. Today it is a switch on this phone; a link from the agent
/// would set the same thing once there is a server (see `TenantSignOff.link`).
enum TenantMode {
    static let key = "tenantMode"
    /// Set when a link from the agent opened the app. Nil until links exist.
    static var invitedAddress: String? { nil }
}

/// The whole app for a tenant: the address, the kind of inspection, guided filming, then the
/// report to check, sign and share. No floor plans, branding or settings.
struct TenantHome: View {
    @EnvironmentObject private var store: InspectionStore
    @EnvironmentObject private var projects: ProjectStore
    @AppStorage(TenantMode.key) private var tenantMode = true
    @State private var kind: InspectionKind = .ingoing
    @State private var address = TenantMode.invitedAddress ?? ""
    @State private var path: [UUID] = []
    @State private var askConsent = false
    @State private var consented: ConditionReport?
    @State private var recording: ConditionReport?
    @State private var confirmLeave = false

    private var canStart: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your inspection").font(Theme.title(34)).foregroundStyle(Theme.ink)
                        Text("Film the home room by room. The app guides you, then you check the report, sign it and send it.")
                            .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledField(title: "Address", text: $address, placeholder: "Street address", plain: true)
                        Picker("Inspection", selection: $kind) {
                            ForEach(InspectionKind.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(kindDetail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        Button("Start filming") {
                            consented = nil
                            askConsent = true
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(!canStart)
                        .opacity(canStart ? 1 : 0.4)
                    }
                    .padding(20)
                    .cardStyle()

                    if !store.reports.isEmpty {
                        sectionTitle("Your reports").padding(.top, 6)
                        ForEach(store.reports) { report in
                            Button { path.append(report.id) } label: {
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(report.address.isEmpty ? "Untitled" : report.address)
                                            .font(.system(.body, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text("\(report.kind.title) · \(report.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.footnote).foregroundStyle(Theme.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                                }
                                .padding(14)
                                .cardStyle()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button("Leave tenant mode") { confirmLeave = true }
                        .font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .connectionTag()
            .scrollDismissesKeyboard(.interactively)
            .navigationDestination(for: UUID.self) { id in ConditionReportScreen(reportID: id) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(item: $recording) { report in
            InspectionRecordView(report: report, server: store.analysisServer, guided: true) { saved in
                recording = nil
                if let saved { path = [saved.id] }
            }
            .environmentObject(store)
        }
        // The camera opens only once this sheet has gone, and only if the box was ticked.
        .sheet(isPresented: $askConsent, onDismiss: {
            if let report = consented {
                consented = nil
                recording = report
            }
        }) {
            BeforeFilmingSheet(purpose: "inspection", showGuide: false, name: "the tenant") { record in
                let place = address.trimmingCharacters(in: .whitespaces)
                var report = store.newReport(kind: kind, address: place, comparing: kind == .outgoing ? store.ingoing(for: place) : nil)
                report.consent = record
                store.save(report)
                consented = report
            }
        }
        .confirmationDialog("Leave tenant mode?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave tenant mode") { tenantMode = false }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The full app, with floor plans and settings, is for agents.")
        }
    }

    private var kindDetail: String {
        switch kind {
        case .ingoing: return "Moving in: records the home before you live in it."
        case .outgoing: return "Moving out: records the home as you leave it."
        case .periodic: return "A routine inspection during your tenancy."
        }
    }
}

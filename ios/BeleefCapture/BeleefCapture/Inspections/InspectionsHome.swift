import SwiftUI

/// The app's two halves: floor plans (the default) and inspections.
struct RootTabView: View {
    @EnvironmentObject private var store: ProjectStore
    @StateObject private var inspections = InspectionStore()

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Floor plans", systemImage: "square.split.bottomrightquarter") }
            InspectionsHome()
                .tabItem { Label("Inspections", systemImage: "checklist") }
        }
        .environmentObject(inspections)
    }
}

struct InspectionsHome: View {
    @EnvironmentObject private var store: InspectionStore
    @State private var kind: InspectionKind = .ingoing
    @State private var address = ""
    @State private var path: [UUID] = []
    @State private var recording: ConditionReport?
    @State private var confirmDelete: ConditionReport?
    @State private var askCompare = false
    @State private var showServer = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Inspections").font(Theme.title(34))
                        Text(subtitle).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    newCard
                    if !store.reports.isEmpty {
                        sectionTitle("Reports").padding(.top, 6)
                        LazyVStack(spacing: 12) {
                            ForEach(store.reports) { report in
                                Button { path.append(report.id) } label: { row(report) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = report }
                                    }
                            }
                        }
                    }
                    Button { showServer = true } label: {
                        Label(store.analysisServer.isEmpty ? "Set up video analysis" : "Video analysis is on", systemImage: "sparkles")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationDestination(for: UUID.self) { id in ConditionReportScreen(reportID: id) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(item: $recording) { report in
            InspectionRecordView(report: report, server: store.analysisServer) { saved in
                recording = nil
                if let saved { path = [saved.id] }
            }
            .environmentObject(store)
        }
        .confirmationDialog("Compare with the ingoing report?", isPresented: $askCompare, titleVisibility: .visible) {
            Button("Use the ingoing report for this address") { start(comparing: store.ingoing(for: address)) }
            Button("Start a blank outgoing report") { start(comparing: nil) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The start-of-tenancy answers and photos are kept, and this inspection fills in the end-of-tenancy columns.")
        }
        .confirmationDialog("Delete this report?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let r = confirmDelete { store.delete(r.id) } }
        } message: {
            Text("The report, its video and its photos will be removed from this iPhone.")
        }
        .sheet(isPresented: $showServer) { AnalysisServerSheet().environmentObject(store) }
    }

    private var subtitle: String {
        store.analysisServer.isEmpty
            ? "Video the home room by room. The condition report is laid out ready to fill in, with your marked photos attached."
            : "Video the home. The condition report fills itself in, ready for you to check."
    }

    private var newCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New inspection").font(Theme.title(20))
            HStack(spacing: 10) {
                kindButton(.ingoing, "Start of a tenancy. Records the home before the tenant moves in.")
                kindButton(.outgoing, "End of a tenancy. Compared with the ingoing report.")
            }
            LabeledField(title: "Address", text: $address, placeholder: "Street address", plain: true)
            Button("Start video walk-through") {
                if kind == .outgoing, store.ingoing(for: address) != nil { askCompare = true } else { start(comparing: nil) }
            }
            .buttonStyle(PrimaryButton())
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(address.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
        }
        .padding(20)
        .cardStyle()
    }

    private func kindButton(_ k: InspectionKind, _ detail: String) -> some View {
        Button { kind = k } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(k.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(kind == k ? Theme.ink : Theme.line, lineWidth: kind == k ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    private func row(_ report: ConditionReport) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(report.address.isEmpty ? "Untitled" : report.address).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text("\(report.kind.title) · \(report.updatedAt.formatted(date: .abbreviated, time: .omitted)) · \(report.summary)")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .padding(14)
        .cardStyle()
    }

    private func start(comparing ingoing: ConditionReport?) {
        let report = store.newReport(kind: kind, address: address.trimmingCharacters(in: .whitespaces), comparing: ingoing)
        store.save(report)
        recording = report
    }
}

/// Where the video is sent to be read. Without it, the agent fills the report in.
struct AnalysisServerSheet: View {
    @EnvironmentObject private var store: InspectionStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://your-review-app.example", text: $store.analysisServer)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Analysis server")
                } footer: {
                    Text("Stills from the video are sent to this address, where a vision model fills in the report and flags possible damage while you film. Leave it empty to keep everything on this iPhone and fill the report in yourself. The phone on its own sorts the video into rooms, gives filming tips and keeps your marked photos, but it can't judge condition.")
                }
                if !store.analysisServer.isEmpty, ServerAnalyzer.endpoint(store.analysisServer) == nil {
                    Text("That isn't a web address.").foregroundStyle(.red)
                }
            }
            .navigationTitle("Video analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

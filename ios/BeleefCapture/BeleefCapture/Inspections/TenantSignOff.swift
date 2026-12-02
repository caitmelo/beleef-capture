import SwiftUI

/// Where the report goes to be signed by the tenant. Today that is this phone, handed over.
/// Sending a link needs a server: when one exists, switch `isRemoteAvailable` on and fill in `link`.
enum TenantSignOff {
    static let isRemoteAvailable = false
    /// A web address the tenant, or a landlord, can open. Nil until there is a server.
    static func link(for report: ConditionReport) -> URL? { nil }
}

/// The report as the tenant sees it when handed the phone: nothing can be changed, each room is
/// agreed or commented on, then a name and a signature.
struct TenantSignOffView: View {
    @ObservedObject var model: ReportModel
    var close: () -> Void
    @State private var record = TenantSignOffRecord()
    @State private var commenting: Set<String> = []
    @State private var signing = false
    @State private var signature: UIImage?

    private var phase: ReportPhase { model.phase }
    private var roomNames: [String] { model.report.rooms.map(\.name) }
    private var ready: Bool {
        record.isComplete(for: roomNames) && signature != nil && !record.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("For the tenant").font(Theme.title(22)).foregroundStyle(Theme.ink)
                    Text(model.report.address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                Button("Back to agent") { close() }.font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
            }
            .padding(16)
            .background(Color.white)
            .overlay(alignment: .bottom) { Divider() }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("Read each room. Tap Agree, or add a comment if something isn't right. Then sign at the bottom.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    ForEach(model.report.rooms) { room in roomCard(room) }
                    signCard
                }
                .padding(14)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)

            Button("Finish and hand back") { finish() }
                .buttonStyle(PrimaryButton())
                .disabled(!ready)
                .opacity(ready ? 1 : 0.4)
                .padding(16)
                .background(Theme.paper)
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear {
            record = model.report.tenantSign ?? TenantSignOffRecord()
            record.signedAt = nil
        }
        .sheet(isPresented: $signing) {
            SignatureSheet(title: "Tenant") { image in signature = image }
        }
    }

    private func answer(_ room: String) -> TenantRoomAnswer { record.answer(for: room) ?? TenantRoomAnswer(room: room) }

    private func roomCard(_ room: ReportRoom) -> some View {
        let current = answer(room.name)
        let showComment = commenting.contains(room.name) || !current.comment.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Text(room.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
            ForEach(room.items) { item in
                let s = item.state(phase)
                if s.isChecked || !s.comment.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                        Text([s.words, s.comment].filter { !$0.isEmpty }.joined(separator: ". "))
                            .font(.system(size: 13)).foregroundStyle(s.needsAttention ? Color.red : Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 8) {
                choice("Agree", on: current.agrees == .yes) {
                    var a = current
                    a.agrees = a.agrees == .yes ? .unset : .yes
                    record.set(a)
                }
                choice("Add a comment", on: showComment) {
                    if showComment { commenting.remove(room.name) } else { commenting.insert(room.name) }
                }
            }
            if showComment {
                TextField("What isn't right in this room?", text: Binding(get: { answer(room.name).comment }, set: { text in
                    var a = answer(room.name)
                    a.comment = text
                    if !text.isEmpty, a.agrees == .unset { a.agrees = .no }
                    record.set(a)
                }), axis: .vertical)
                .font(.system(size: 14))
                .lineLimit(1...4)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .padding(14)
        .cardStyle()
    }

    private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color.white : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(on ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Theme.line))
        }
        .buttonStyle(.plain)
    }

    private var signCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
            TextField("Your full name", text: $record.name)
                .font(.system(size: 15))
                .textContentType(.name)
                .padding(.horizontal, 10).frame(height: 40)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Button { signing = true } label: {
                VStack(spacing: 6) {
                    if let signature {
                        Image(uiImage: signature).resizable().scaledToFit().frame(height: 54)
                        Text("Tap to sign again").font(.caption).foregroundStyle(Theme.muted)
                    } else {
                        Text("Tap to sign").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 84)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }
            .buttonStyle(.plain)
            Text("Signed on \(ReportModel.today).").font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .cardStyle()
    }

    private func finish() {
        guard let signature, let data = signature.pngData() else { return }
        let slot = phase == .start ? "start-tenant" : "end-tenant"
        let name = "signature-\(slot).png"
        try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)
        var done = record
        done.signedAt = Date()
        let sig = ReportSignature(fileName: name, date: ReportModel.today)
        if phase == .start { model.report.startTenant = sig } else { model.report.endTenant = sig }
        model.report.tenantSign = done
        if model.report.tenantReceivedCopyOn.isEmpty { model.report.tenantReceivedCopyOn = ReportModel.today }
        model.saveNow()
        close()
    }
}

/// What the tenant said about a room, shown to the agent under that room.
struct TenantRoomNote: View {
    var answer: TenantRoomAnswer

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: answer.agrees == .yes ? "checkmark.circle" : "text.bubble")
                .font(.system(size: 13)).foregroundStyle(answer.agrees == .yes ? Theme.muted : Color.red).padding(.top, 2)
            Text(answer.comment.isEmpty ? "Tenant agrees" : "Tenant: \(answer.comment)")
                .font(.system(size: 13)).foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.leading, 10)
    }
}

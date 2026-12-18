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
    /// Which named tenant is signing, when the report names more than one.
    @State private var turn = 0
    /// Rows the tenant has opened to comment on, and the row a photo is being taken for.
    @State private var openRows: Set<UUID> = []
    @State private var photoRow: ReportItem?

    /// Everyone named on the report. Empty when nobody was named: then one person signs, as before.
    private var parties: [TenantParty] { model.report.tenants }
    private var party: String { model.report.partyWord }
    private var isLastTurn: Bool { parties.isEmpty || turn >= parties.count - 1 }
    private var turnTitle: String {
        guard parties.count > 1, parties.indices.contains(turn) else { return "Sign" }
        let name = parties[turn].name
        return "\(party) \(turn + 1) of \(parties.count)" + (name.isEmpty ? "" : ": \(name)")
    }

    private var phase: ReportPhase { model.phase }
    private var roomNames: [String] { model.report.rooms.map(\.name) }
    private var ready: Bool {
        record.isComplete(for: roomNames) && signature != nil && !record.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("For the \(party.lowercased())").font(Theme.title(22)).foregroundStyle(Theme.ink)
                    Text(model.report.address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                Button("Back to agent") { close() }.font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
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

            Button(isLastTurn ? "Finish and hand back" : "Sign and pass to the next \(party.lowercased())") {
                if isLastTurn { finish() } else { passOn() }
            }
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
            // Start with the first named tenant who has not signed yet.
            turn = parties.firstIndex { !$0.isSettled } ?? 0
            if parties.indices.contains(turn), record.name.isEmpty { record.name = parties[turn].name }
        }
        .sheet(isPresented: $signing) {
            SignatureSheet(title: party) { image in signature = image }
        }
        .sheet(item: $photoRow) { row in
            CameraPicker { image in
                guard let photo = InspectionStore.addPhoto(image, to: model.id, time: nil, phase: phase, caption: "\(party)'s photo") else { return }
                var note = model.report.tenantNote(row) ?? TenantRowNote()
                note.photo = photo
                model.report.setTenantNote(note, item: row.id)
            }
            .ignoresSafeArea()
        }
    }

    /// Saves this person's signature against their name on the report.
    private func saveTurn() {
        guard let signature, let data = signature.pngData(), parties.indices.contains(turn) else { return }
        var list = parties
        let name = "signature-tenant-\(list[turn].id.uuidString).png"
        // Not marked as signed when the picture wasn't kept; the line stays open to sign again.
        guard (try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)) != nil else { return }
        list[turn].signature = ReportSignature(fileName: name, date: ReportModel.today)
        list[turn].notSigned = ""
        list[turn].notSignedOn = ""
        let typed = record.name.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty { list[turn].name = typed }
        model.report.setTenants(list)
    }

    /// One tenant has signed: the next named tenant reads the same answers and signs in turn.
    private func passOn() {
        saveTurn()
        // The first signature is also the one on the form's own tenant line.
        if turn == 0 { writeFormSignature() }
        turn += 1
        signature = nil
        record.name = parties.indices.contains(turn) ? parties[turn].name : ""
        model.saveNow()
    }

    private func writeFormSignature() {
        guard let signature, let data = signature.pngData() else { return }
        let slot = phase == .start ? "start-tenant" : "end-tenant"
        let name = "signature-\(slot).png"
        guard (try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)) != nil else { return }
        let sig = ReportSignature(fileName: name, date: ReportModel.today)
        if phase == .start { model.report.startTenant = sig } else { model.report.endTenant = sig }
    }

    /// A row the tenant wants to say something about: a comment, and a photo if they have one.
    @ViewBuilder
    private func rowNote(_ item: ReportItem) -> some View {
        if openRows.contains(item.id) || model.report.tenantNote(item) != nil {
            HStack(alignment: .top, spacing: 8) {
                TextField("What isn't right here?", text: Binding(
                    get: { model.report.tenantNote(item)?.comment ?? "" },
                    set: { text in
                        var n = model.report.tenantNote(item) ?? TenantRowNote()
                        n.comment = text
                        model.report.setTenantNote(n, item: item.id)
                    }), axis: .vertical)
                    .font(.system(.footnote))
                    .lineLimit(1...3)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                if let photo = model.report.tenantNote(item)?.photo {
                    PhotoThumb(reportID: model.id, photo: photo)
                } else {
                    Button { photoRow = item } label: {
                        Image(systemName: "camera").font(.system(.subheadline)).foregroundStyle(Theme.ink).frame(width: 34, height: 34)
                            .background(Theme.paper, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a photo")
                }
            }
        } else {
            Button("Comment on this") { openRows.insert(item.id) }
                .font(.system(.caption, weight: .medium)).foregroundStyle(Theme.muted)
                .buttonStyle(.plain)
        }
    }

    private func answer(_ room: String) -> TenantRoomAnswer { record.answer(for: room) ?? TenantRoomAnswer(room: room) }

    private func roomCard(_ room: ReportRoom) -> some View {
        let current = answer(room.name)
        let showComment = commenting.contains(room.name) || !current.comment.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Text(room.name).font(.system(.body, weight: .semibold)).foregroundStyle(Theme.ink)
            ForEach(room.items) { item in
                let s = item.state(phase)
                if s.isChecked || !s.comment.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
                        Text([s.words, s.comment].filter { !$0.isEmpty }.joined(separator: ". "))
                            .font(.system(.footnote)).foregroundStyle(s.needsAttention ? Color.red : Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        rowNote(item)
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
                .font(.system(.subheadline))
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
            Text(title).font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(on ? Color.white : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(on ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Theme.line))
        }
        .buttonStyle(.plain)
    }

    private var signCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turnTitle).font(.system(.body, weight: .semibold)).foregroundStyle(Theme.ink)
            if parties.count > 1 {
                Text("Each \(party.lowercased()) signs in turn. The answers above are shared.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            TextField("Your full name", text: $record.name)
                .font(.system(.subheadline))
                .textContentType(.name)
                .padding(.horizontal, 10).frame(height: 40)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Button { signing = true } label: {
                VStack(spacing: 6) {
                    if let signature {
                        Image(uiImage: signature).resizable().scaledToFit().frame(height: 54)
                        Text("Tap to sign again").font(.caption).foregroundStyle(Theme.muted)
                    } else {
                        Text("Tap to sign").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.muted)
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
        guard signature != nil else { return }
        saveTurn()
        // With several tenants the form's own line already carries the first signature.
        if parties.count <= 1 || turn == 0 { writeFormSignature() }
        var done = record
        done.signedAt = Date()
        if parties.count > 1 { done.name = parties.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ") }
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
                .font(.system(.footnote)).foregroundStyle(answer.agrees == .yes ? Theme.muted : Color.red).padding(.top, 2)
            Text(answer.comment.isEmpty ? "Tenant agrees" : "Tenant: \(answer.comment)")
                .font(.system(.footnote)).foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.leading, 10)
    }
}

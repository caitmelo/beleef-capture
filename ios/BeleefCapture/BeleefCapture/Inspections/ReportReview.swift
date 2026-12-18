import SwiftUI

/// The easy way through a report: one room at a time, the video's answers already in and marked,
/// one tap for "the rest is fine", and Next. The full form is still there behind Finish.
struct ReportReviewView: View {
    @ObservedObject var model: ReportModel
    var startRoom: UUID?
    /// Called with the room on screen when the user finishes, so the form opens there.
    var done: (UUID?) -> Void
    @State private var index = 0
    @State private var filledNote: String?

    private var rooms: [ReportRoom] { model.report.rooms }

    var body: some View {
        VStack(spacing: 0) {
            header
            if rooms.indices.contains(index) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        roomBody(rooms[index])
                    }
                    .padding(14)
                    .padding(.bottom, 20)
                }
                .scrollDismissesKeyboard(.interactively)
                footer
            } else {
                // No rooms: nothing to review, and a clear way back.
                VStack(spacing: 12) {
                    Spacer()
                    Text("This report has no rooms yet. Add one on the form.").font(.system(.subheadline)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                    Button("Back to the form") { done(nil) }.buttonStyle(PrimaryButton()).padding(.horizontal, 40)
                    Spacer()
                }
                .padding(20)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear {
            if let startRoom, let i = rooms.firstIndex(where: { $0.id == startRoom }) { index = i }
        }
        .onDisappear { model.saveNow() }
    }

    // MARK: Pieces

    private var header: some View {
        let left = model.report.leftCount
        let total = max(rooms.count, 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Room \(min(index + 1, total)) of \(rooms.count) · \(left == 0 ? "nothing left" : "\(left) left")")
                    .font(.system(.subheadline, weight: .semibold))
                Spacer()
                Button("Finish") { finish() }.font(.system(.subheadline, weight: .semibold))
            }
            ProgressView(value: Double(min(index + 1, total)), total: Double(total)).tint(Theme.ink)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder private func roomBody(_ room: ReportRoom) -> some View {
        let r = model.report
        Text(room.name).font(.system(.title2, weight: .bold)).foregroundStyle(Theme.ink)
        if r.isNotApplicable(room) || r.isNotVisible(room) {
            Text(r.isNotApplicable(room) ? "Not applicable to this property. Printed as N/A." : "Marked as not clearly visible at this inspection.")
                .font(.footnote).foregroundStyle(Theme.muted)
            Button(r.isNotApplicable(room) ? "This property has this room" : "It could be seen clearly") {
                if r.isNotApplicable(room) { model.report.setNotApplicable(false, room: room.id) } else { model.report.setNotVisible(false, room: room.id) }
            }
            .buttonStyle(SecondaryButton())
        } else {
            let left = r.leftCount(in: room)
            if left > 0 {
                Button("Rest of this room is clean, undamaged and working") {
                    let n = model.report.fillBlanksAsGood(room: room.id)
                    filledNote = n == 0 ? "Nothing was blank." : "Filled in \(n) row\(n == 1 ? "" : "s"). Answers you'd already given were kept."
                }
                .buttonStyle(PrimaryButton())
                let blank = r.blankRows(in: room).count
                if r.hasVideo, blank > 0 {
                    // The rows the video didn't show, in one tap rather than one by one.
                    Button("Rest not seen in the video (\(blank))") {
                        let n = model.report.markRestNotSeen(room: room.id)
                        filledNote = "Marked \(n) row\(n == 1 ? "" : "s") Not seen in video (printed as not inspected)."
                    }
                    .buttonStyle(SecondaryButton())
                }
            } else {
                Text("Every row in this room has an answer.").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
            }
            if let filledNote { Text(filledNote).font(.caption).foregroundStyle(Theme.muted) }
            if let ri = model.report.rooms.firstIndex(where: { $0.id == room.id }) {
                ForEach(model.report.rooms[ri].items.indices, id: \.self) { ii in
                    reviewRow(room: ri, item: ii)
                }
            }
            Menu {
                Button("Not applicable to this property", systemImage: "nosign") { model.report.setNotApplicable(true, room: room.id) }
                Button("Could not be seen clearly", systemImage: "eye.slash") { model.report.setNotVisible(true, room: room.id) }
            } label: {
                Text("This room wasn't inspected…").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
            }
            .padding(.top, 4)
        }
    }

    private func reviewRow(room ri: Int, item ii: Int) -> some View {
        let item = model.report.rooms[ri].items[ii]
        let phase = model.phase
        let state = Binding<ItemState>(
            get: { model.report.rooms.indices.contains(ri) && model.report.rooms[ri].items.indices.contains(ii) ? model.report.rooms[ri].items[ii].state(phase) : ItemState() },
            set: { s in
                guard model.report.rooms.indices.contains(ri), model.report.rooms[ri].items.indices.contains(ii) else { return }
                model.report.rooms[ri].items[ii].setState(s, phase)
            })
        let complete = model.report.isComplete(item)
        return VStack(alignment: .leading, spacing: 8) {
            Text(item.title).font(.system(.subheadline, weight: .medium))
            if model.report.isNotInspected(item) {
                Text("Not inspected. Printed as NI.").font(.caption).foregroundStyle(Theme.muted)
            } else {
                HStack(spacing: 6) {
                    TriPill(value: state.clean, yes: "Clean", no: "Not clean", unset: "Clean?", fills: true)
                    TriPill(value: state.undamaged, yes: "Undamaged", no: "Damaged", unset: "Damage?", fills: true)
                    if ConditionReport.asksWorking(item.name) || item.state(phase).working != .unset {
                        TriPill(value: state.working, yes: "Working", no: "Not working", unset: "Working?", fills: true)
                    }
                }
            }
            let photos = item.photos.filter { $0.phase == phase }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(photos) { PhotoThumb(reportID: model.id, photo: $0) }
                    }
                }
            }
            CommentBox(text: Binding(get: { state.wrappedValue.comment }, set: { v in var s = state.wrappedValue; s.comment = v; state.wrappedValue = s }))
            ItemEdgeBar(model: model, roomID: model.report.rooms[ri].id, item: item, showTenant: false, locked: false)
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(complete ? Theme.line : Theme.ink.opacity(0.55), style: StrokeStyle(lineWidth: complete ? 1 : 1.5, dash: complete ? [] : [5, 4])))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Previous") { move(-1) }
                .buttonStyle(SecondaryButton())
                .disabled(index == 0)
                .opacity(index == 0 ? 0.4 : 1)
            if index < rooms.count - 1 {
                Button("Next room") { move(1) }.buttonStyle(PrimaryButton())
            } else {
                Button("Finish") { finish() }.buttonStyle(PrimaryButton())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white)
        .overlay(alignment: .top) { Divider() }
    }

    private func move(_ step: Int) {
        let next = index + step
        guard rooms.indices.contains(next) else { return }
        model.saveNow()
        filledNote = nil
        index = next
    }

    private func finish() {
        model.saveNow()
        done(rooms.indices.contains(index) ? rooms[index].id : nil)
    }
}

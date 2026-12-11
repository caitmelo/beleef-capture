import SwiftUI

// Small pieces of the report screen for the less usual inspections: a room renamed since the
// earlier report, more than one video, and the inspector's own close-up photos.

// MARK: - Compare with

/// "Compare with: [Bed 3 ▾]" on a room whose match in the earlier report is a guess (or was picked by
/// hand). One tap picks the earlier room, or says the room is new.
struct CompareWithLine: View {
    @ObservedObject var model: ReportModel
    var room: ReportRoom
    var earlier: ConditionReport
    var locked: Bool
    /// Called after a pick, so the screen can refresh what it compares.
    var picked: () -> Void

    var body: some View {
        let pairing = model.report.pairing(with: earlier)
        let pick = model.report.comparePick(for: room.id)
        if let options = pairing.unsure[room.id] ?? (pick.picked ? earlier.rooms.map(\.id) : nil), !options.isEmpty {
            let current = pairing.pairs[room.id].flatMap { id in earlier.rooms.first { $0.id == id }?.name }
            HStack(spacing: 6) {
                Text("Compare with:").font(.footnote).foregroundStyle(Theme.muted)
                Menu {
                    ForEach(options, id: \.self) { id in
                        if let other = earlier.rooms.first(where: { $0.id == id }) {
                            Button(other.name) { choose(other.id) }
                        }
                    }
                    Divider()
                    Button("New room (nothing to compare)") { choose(nil) }
                    if pick.picked { Button("Let the app choose") { clear() } }
                } label: {
                    HStack(spacing: 3) {
                        Text(current ?? "New room").font(.system(size: 13, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Theme.paper, in: Capsule())
                }
                .disabled(locked)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .accessibilityElement(children: .combine)
        }
    }

    private func choose(_ other: UUID?) {
        let id = room.id
        model.change("Compared with \(other.flatMap { o in earlier.rooms.first { $0.id == o }?.name } ?? "nothing")") {
            $0.setComparePick(id, with: other)
        }
        picked()
    }

    private func clear() {
        let id = room.id
        model.report.setComparePick(id, with: nil, clear: true)
        picked()
    }
}

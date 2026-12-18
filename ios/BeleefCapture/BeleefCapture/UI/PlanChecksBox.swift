import SwiftUI

/// One row for each thing the app worked out from the scan's mesh and already put on the plan:
/// "Balcony outside Bed 2", "Glass wall here", "Void over the stairs". One tap keeps or removes it.
struct PlanChecksBox: View {
    struct Row: Identifiable {
        var id: UUID
        var floor: Int
        var text: String
        /// True for "a room couldn't be scanned": the buttons read differently.
        var asksToAdd = false
        /// "Combine it with First floor?": Remove combines this level into `target`.
        var target: UUID? = nil
        /// "Balcony couldn't be measured": the answer is Type size (opens the room) or Remove.
        var typesSize = false
        /// A plain note (an open area on an Apple-walls plan, a part the scanner couldn't join): only "OK".
        var isNote = false
    }

    var rows: [Row]
    var keep: (Row) -> Void
    var remove: (Row) -> Void

    /// `level` limits it to the level being edited. The same "couldn't be scanned" question is shown once.
    static func rows(in floors: [Floor], level only: Int? = nil) -> [Row] {
        var out: [Row] = []
        for (i, floor) in floors.enumerated() {
            if let only, only != i { continue }
            var seen = Set<String>()
            for check in floor.checks ?? [] {
                if check.kind == "unscanned", !seen.insert(check.text).inserted { continue }
                let level = floors.count > 1 ? " · \(floor.name)" : ""
                out.append(Row(id: check.id, floor: i, text: check.text + level, asksToAdd: check.kind == "unscanned" || check.kind == PlanCheck.ensuite,
                               target: check.kind == "level" ? check.roomID : nil, typesSize: check.kind == PlanCheck.outdoorSize,
                               isNote: check.kind == PlanCheck.openArea || check.kind == PlanCheck.notJoined))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(rows.count == 1 ? "Found from the scan: check this one" : "Found from the scan: check these")
                .font(.subheadline.weight(.semibold))
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Text(row.text).font(.footnote).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !row.isNote {
                        Button(row.target != nil ? "Combine" : (row.asksToAdd ? "Nothing there" : "Remove")) { remove(row) }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 10).frame(height: 32)
                            .background(Theme.paper, in: Capsule())
                    }
                    Button(row.keepTitle) { keep(row) }
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Theme.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }
}

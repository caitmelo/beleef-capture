import SwiftUI

extension PlanIssue.Fix {
    /// The words on the button.
    var title: String {
        switch self {
        case .lineUp: return "Line up this part"
        case .straighten: return "Straighten"
        case .closeGap: return "Close this gap"
        case .remove: return "Remove this"
        case .keepScanning: return "Rescan this part"
        case .showMe: return "Show me"
        case .setScale: return "Set a measured wall"
        case .nameRooms: return "Name rooms"
        case .addAddress: return "Add address"
        case .setNorth: return "Set north"
        }
    }

    /// The words on the button for this kind of issue: a tangled room is untangled from its walls, not lined up.
    func title(for kind: PlanIssue.Kind) -> String {
        kind == .badRoomShape && self == .lineUp ? "Untangle it" : title
    }
}

/// The things to fix, blockers first, each with its one-tap fixes. Sits in the stack under the
/// plan, never over it.
struct PlanFixList: View {
    var issues: [PlanIssue]
    /// Level names, for a home with more than one level.
    var levelName: (UUID) -> String? = { _ in nil }
    /// Fixes this screen can't do are left off.
    var offered: Set<PlanIssue.Fix> = Set([.lineUp, .straighten, .closeGap, .remove, .keepScanning, .showMe,
                                           .setScale, .nameRooms, .addAddress, .setNorth])
    var limit = 4
    var apply: (PlanIssue, PlanIssue.Fix) -> Void
    @State private var showAll = false

    var body: some View {
        let blockers = issues.filter(\.isBlocker).count
        let shown = showAll ? issues : Array(issues.prefix(limit))
        VStack(alignment: .leading, spacing: 10) {
            Text(blockers == 0 ? "Worth a look" : (blockers == 1 ? "Fix 1 thing before export" : "Fix \(blockers) things before export"))
                .font(.subheadline.weight(.semibold))
            ForEach(shown) { issue in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(issue.isBlocker ? Color.red : Color.orange).frame(width: 8, height: 8)
                        Text(issue.text + (levelName(issue.floorID).map { " · \($0)" } ?? ""))
                            .font(.footnote).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    let fixes = issue.fixes.filter { offered.contains($0) }
                    if !fixes.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(fixes.enumerated()), id: \.offset) { pair in
                                    Button(pair.element.title(for: issue.kind)) { apply(issue, pair.element) }
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(pair.offset == 0 ? Color.white : Theme.ink)
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .background(pair.offset == 0 ? Theme.ink : Theme.paper, in: Capsule())
                                }
                            }
                            .padding(.leading, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if issues.count > shown.count {
                Button("Show all \(issues.count)") { showAll = true }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }
}

/// "2 to fix": opens the list. Red while anything blocks export.
struct PlanFixChip: View {
    var issues: [PlanIssue]
    var open: Bool
    /// Other optional questions folded under the same chip (what the mesh showed).
    var extra = 0
    var action: () -> Void

    var body: some View {
        let blockers = issues.filter(\.isBlocker).count
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: blockers > 0 ? "exclamationmark.triangle.fill" : "info.circle")
                Text(blockers > 0 ? "\(blockers) to fix" : (issues.count + extra == 1 ? "1 worth a look" : "\(issues.count + extra) worth a look"))
                Image(systemName: open ? "chevron.down" : "chevron.up").font(.caption.weight(.semibold))
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(blockers > 0 ? Color.white : Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(blockers > 0 ? Color.red : Color.white, in: Capsule())
            .overlay(Capsule().stroke(blockers > 0 ? Color.clear : Theme.line))
        }
        .buttonStyle(.plain)
    }
}

/// "Tidied 7 things · Undo", once after the automatic tidy.
struct TidiedRow: View {
    var count: Int
    var undo: () -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars").foregroundStyle(Theme.muted)
            Text(count == 1 ? "Tidied 1 thing" : "Tidied \(count) things").font(.footnote).foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            Button("Undo", action: undo)
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Theme.paper, in: Capsule())
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
    }
}

/// What the AI check says about this plan: waiting for signal, done (with what it fixed), not set up,
/// or didn't finish. Always said, never skipped quietly. Leftover doubts are one small line, not jobs.
struct AICheckRow: View {
    var check: AICheck
    var working: Bool
    var offline: Bool
    var offerUndo: Bool
    var open: Bool
    var toggle: () -> Void
    var undo: () -> Void
    var again: () -> Void
    /// Where a running check is up to (nil when it isn't running).
    var progress: PlanAICheck.Progress? = nil

    private var timeLeft: String {
        guard let progress else { return "" }
        if progress.slow { return "taking longer than usual…" }
        let s = progress.secondsLeft
        return s < 60 ? "about \(max(s, 3)) seconds left" : "about \((s + 30) / 60) min left"
    }

    private var title: String {
        switch check.state {
        case .checked:
            return check.fixes.isEmpty ? "Checked by AI" : (check.fixes.count == 1 ? "Checked by AI · fixed 1 thing" : "Checked by AI · fixed \(check.fixes.count) things")
        case .pending:
            if working, let progress { return progress.step }
            return working ? "AI is checking this plan…" : (offline ? "Waiting for signal. The AI check runs by itself once you're online." : "Waiting to start the AI check…")
        case .noKey: return "AI check isn't set up"
        case .failed: return "AI check will try again"
        case .undone: return "AI fixes undone"
        }
    }

    private var icon: String {
        switch check.state {
        case .checked: return "sparkles"
        case .pending: return working ? "hourglass" : (offline ? "wifi.slash" : "hourglass")
        case .noKey, .failed: return "exclamationmark.circle"
        case .undone: return "arrow.uturn.backward"
        }
    }

    /// Something to open: what was fixed, the doubts, or the reason it hasn't run.
    private var hasDetail: Bool {
        !check.fixes.isEmpty || !check.doubts.isEmpty || !(check.message ?? "").isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 8) {
                        Image(systemName: icon).foregroundStyle(Theme.muted)
                        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if hasDetail { Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted) }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!hasDetail)
                Spacer(minLength: 0)
                if offerUndo, check.state == .checked, !check.fixes.isEmpty {
                    Button("Undo", action: undo)
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Theme.paper, in: Capsule())
                }
                if check.state == .undone || check.state == .checked || check.state == .failed {
                    Button(check.state == .failed ? "Try now" : "Check again", action: again)
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .frame(height: 30)
                        .disabled(offline)
                }
            }
            // A filling bar with the step and a rough time left, while the check is running.
            if check.state == .pending, working, let progress {
                ProgressView(value: min(max(progress.fraction, 0.02), 1))
                    .tint(Theme.ink)
                Text(timeLeft).font(.caption).foregroundStyle(Theme.muted)
            } else if check.state == .pending, !offline {
                ProgressView().progressViewStyle(.linear).tint(Theme.ink)
            }
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    if let message = check.message, !message.isEmpty {
                        Text(message).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    ForEach(Array(check.fixes.enumerated()), id: \.offset) { _, line in
                        Text("• " + line).font(.footnote).foregroundStyle(Theme.ink)
                    }
                    if !check.doubts.isEmpty {
                        Text("Worth a look: " + check.doubts.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    if check.state == .checked {
                        Text("The AI is good but not perfect: check the plan against the home.").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if check.state == .checked, let doubt = check.doubts.first {
                Text("Worth a look: " + doubt).font(.caption).foregroundStyle(Theme.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else if check.state == .noKey || check.state == .failed, let message = check.message, !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
    }
}

/// Shown on the export screen while something blocks it: what to fix, and the way back to it.
struct ExportBlockedBox: View {
    var issues: [PlanIssue]
    var apply: (PlanIssue, PlanIssue.Fix) -> Void

    var body: some View {
        let blockers = issues.filter(\.isBlocker)
        VStack(alignment: .leading, spacing: 8) {
            Text(blockers.count == 1 ? "Fix 1 thing to export" : "Fix \(blockers.count) things to export")
                .font(.subheadline.weight(.semibold))
            Text("PDF, PNG and Share open once these are done. Nothing jumbled leaves the app.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PlanFixList(issues: blockers, limit: 6, apply: apply)
        }
    }
}

// MARK: Editor

extension EditorModel {
    /// Carries out a one-tap fix from the list. Fixes that need the screen (a sheet, a scan) are
    /// handed back through the closures.
    func apply(_ fix: PlanIssue.Fix, to issue: PlanIssue, addAddress: () -> Void, keepScanning: () -> Void) {
        if let i = project.floors.firstIndex(where: { $0.id == issue.floorID }), i != floorIndex { floorIndex = i }
        switch fix {
        case .lineUp, .straighten:
            var changed = false
            edit { changed = $0.lineUpForIssue(issue) }
            if !changed { undoDiscard(); point(at: issue); show("Couldn't line that up by itself. Drag it into place.") }
        case .remove:
            if issue.kind == .emptyLevel, let i = project.floors.firstIndex(where: { $0.id == issue.floorID }) {
                editProject { $0.floors.remove(at: i) }
                floorIndex = min(floorIndex, max(0, project.floors.count - 1))
            } else {
                var changed = false
                edit { changed = $0.removeForIssue(issue) }
                if !changed { undoDiscard() }
            }
        case .closeGap:
            var changed = false
            edit { f in
                for id in issue.wallIDs {
                    guard let w = f.wall(id) else { continue }
                    for v in [w.start, w.end] where f.walls(touching: v).count == 1 {
                        if f.extendEnd(v, maxGap: 1.0) { changed = true }
                    }
                }
            }
            if !changed { undoDiscard(); point(at: issue); show("Draw a wall to close this gap.") }
        case .keepScanning:
            keepScanning()
        case .showMe:
            point(at: issue)
            showingFixes = false
        case .setScale:
            // The longest scanned wall is the easiest to measure with a tape or laser.
            let longest = floor.walls.filter { !$0.isAssumed && !$0.isDivider }.max { floor.length(of: $0) < floor.length(of: $1) }
            if let w = longest {
                selection = .wall(w.id)
                showPopover = true
                showingFixes = false
                show("Measure this wall, type the length, then tap This is exact.")
            }
        case .nameRooms:
            if let id = issue.roomIDs.first {
                if let i = project.floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }) { floorIndex = i }
                selection = .room(id)
                showPopover = true
                showingFixes = false
            }
        case .addAddress:
            addAddress()
        case .setNorth:
            show("Set north on the Export screen: slide Direction until the arrow points north.")
        }
    }

    /// Selects what an issue is about so it is highlighted on the plan.
    func point(at issue: PlanIssue) {
        if let id = issue.wallIDs.first { selection = .wall(id) }
        else if let id = issue.roomIDs.first { selection = .room(id) }
        else if let id = issue.iconIDs.first { selection = .icon(id) }
        showPopover = false
    }
}

/// The two address lines, for "Add the address" on the export screen.
struct AddressSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var line1 = ""
    @State private var line2 = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Address") {
                    TextField("Street address", text: $line1).textContentType(.fullStreetAddress)
                    TextField("Suburb, state, postcode", text: $line2).textContentType(.addressCityAndState)
                }
            }
            .navigationTitle("Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        let a = line1.trimmingCharacters(in: .whitespaces), b = line2.trimmingCharacters(in: .whitespaces)
                        model.editProject { $0.addressLine1 = a; $0.addressLine2 = b }
                        dismiss()
                    }
                    .disabled(PlanQuality.isPlaceholderAddress(line1))
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            line1 = model.project.addressLine1
            line2 = model.project.addressLine2
        }
    }
}

// MARK: One question at a time

/// One answer to a check: a big button.
struct CheckAnswer {
    var title: String
    var primary = false
    /// A quiet third choice, shown as a small link under the two big answers.
    var small = false
    var action: () -> Void
}

/// One question the app wants answered about the plan. Shown one at a time in `CheckCard`.
struct CheckQuestion: Identifiable {
    var id: String
    var text: String
    var detail: String? = nil
    var answers: [CheckAnswer]
    /// The part of the plan the question is about, shown as a small picture over it.
    var spot: CheckSpot? = nil
}

/// Where on which level a question is about.
struct CheckSpot {
    var floor: Floor
    var at: Point2
    /// The room the question is about, outlined on the plan when there is one.
    var room: UUID? = nil
}

/// A small crop of the plan around a spot, with the spot ringed in red.
struct PlanSpotPicture: View {
    var spot: CheckSpot
    /// Metres of plan across the picture.
    var span: Double = 7

    var body: some View {
        Canvas { context, size in draw(&context, size: size) }
            .frame(height: 110)
            .frame(maxWidth: .infinity)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("The part of the plan this is about, ringed in red")
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let floor = spot.floor
        let scale = min(size.width, size.height * 1.6) / CGFloat(span)
        func at(_ p: Point2) -> CGPoint {
            CGPoint(x: size.width / 2 + CGFloat(p.x - spot.at.x) * scale, y: size.height / 2 + CGFloat(p.y - spot.at.y) * scale)
        }
        for room in floor.rooms {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            var path = Path()
            path.move(to: at(poly[0]))
            for p in poly.dropFirst() { path.addLine(to: at(p)) }
            path.closeSubpath()
            context.fill(path, with: .color(Color.white))
        }
        var walls = Path()
        for wall in floor.walls where !wall.isDivider {
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            walls.move(to: at(a))
            walls.addLine(to: at(b))
        }
        context.stroke(walls, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        let c = at(spot.at), r = max(CGFloat(0.7) * scale, 14)
        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .color(.red), lineWidth: 3)
    }
}

/// A big black or white button that always fits its words.
struct BigChoice: View {
    var title: String
    var primary = false
    var height: CGFloat = 48
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(primary ? Color.white : Theme.ink)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(primary ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(primary ? Color.clear : Theme.ink.opacity(0.25)))
        }
        .buttonStyle(.plain)
    }
}

/// The one card under the plan: the next question, its two or three answers, "1 of 6" and Skip.
/// Answered questions drop out of the list by themselves; skipped ones are remembered by the screen.
struct CheckCard: View {
    var questions: [CheckQuestion]
    @Binding var skipped: Set<String>
    /// One line over the question when Next brought it forward ("Answer this first").
    var nudge: String? = nil
    /// Small, for a screen where the plan is the main thing: no picture (the plan itself shows the spot),
    /// short buttons, and the count, Skip and quiet answers on one line under them.
    var compact = false

    static func next(_ questions: [CheckQuestion], skipped: Set<String>) -> CheckQuestion? {
        questions.first { !skipped.contains($0.id) }
    }

    var body: some View {
        if let question = Self.next(questions, skipped: skipped) {
            card(question)
                .id(question.id)
                .transition(.opacity)
        }
    }

    private var position: Int {
        (questions.firstIndex { !skipped.contains($0.id) } ?? 0) + 1
    }

    @ViewBuilder private func card(_ question: CheckQuestion) -> some View {
        if compact { compactCard(question) } else { fullCard(question) }
    }

    private func compactCard(_ question: CheckQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(question.text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = question.detail { HelpDot(text: detail) }
            }
            bigAnswers(question)
            HStack(spacing: 14) {
                ForEach(Array(question.answers.filter(\.small).enumerated()), id: \.offset) { pair in
                    Button(pair.element.title) {
                        withAnimation(.easeInOut(duration: 0.15)) { pair.element.action() }
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Text("\(position) of \(questions.count)")
                Button("Skip") { withAnimation(.easeInOut(duration: 0.15)) { _ = skipped.insert(question.id) } }
                    .buttonStyle(.plain)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
    }

    private func fullCard(_ question: CheckQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(position) of \(questions.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Button("Skip") { withAnimation(.easeInOut(duration: 0.15)) { _ = skipped.insert(question.id) } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .buttonStyle(.plain)
            }
            if let nudge {
                Text(nudge)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.red)
            }
            if let spot = question.spot { PlanSpotPicture(spot: spot) }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(question.text)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = question.detail { HelpDot(text: detail) }
            }
            answerRow(question)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line))
    }

    @ViewBuilder private func answerRow(_ question: CheckQuestion) -> some View {
        bigAnswers(question)
        smallAnswers(question)
    }

    @ViewBuilder private func smallAnswers(_ question: CheckQuestion) -> some View {
        let quiet = question.answers.filter(\.small)
        if !quiet.isEmpty {
            HStack(spacing: 16) {
                ForEach(Array(quiet.enumerated()), id: \.offset) { pair in
                    Button(pair.element.title) {
                        withAnimation(.easeInOut(duration: 0.15)) { pair.element.action() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func bigAnswers(_ question: CheckQuestion) -> some View {
        let answers = Array(question.answers.filter { !$0.small }.prefix(3))
        return HStack(spacing: 8) {
            if answers.isEmpty {
                BigChoice(title: "OK", primary: true, height: compact ? 38 : 48) {
                    withAnimation(.easeInOut(duration: 0.15)) { _ = skipped.insert(question.id) }
                }
            }
            ForEach(Array(answers.enumerated()), id: \.offset) { pair in
                BigChoice(title: pair.element.title, primary: pair.element.primary, height: compact ? 38 : 48) {
                    withAnimation(.easeInOut(duration: 0.15)) { pair.element.action() }
                }
            }
        }
    }
}

extension CheckQuestion {
    /// A quality-check finding with its first few one-tap fixes; the first fix is the main button.
    static func issue(_ issue: PlanIssue, level: String?, offered: Set<PlanIssue.Fix>,
                      apply: @escaping (PlanIssue, PlanIssue.Fix) -> Void) -> CheckQuestion {
        let fixes = Array(issue.fixes.filter { offered.contains($0) }.prefix(3))
        var answers: [CheckAnswer] = []
        for (i, fix) in fixes.enumerated() {
            answers.append(CheckAnswer(title: fix.title(for: issue.kind), primary: i == 0, action: { apply(issue, fix) }))
        }
        let text = issue.text + (level.map { " · \($0)" } ?? "")
        return CheckQuestion(id: "issue-" + issue.id, text: text, answers: answers)
    }

    /// Something the mesh showed that the app wants a yes or no on.
    static func meshRow(_ row: PlanChecksBox.Row, keep: @escaping (PlanChecksBox.Row) -> Void,
                        remove: @escaping (PlanChecksBox.Row) -> Void) -> CheckQuestion {
        if row.isNote {
            return CheckQuestion(id: "mesh-\(row.id)", text: row.text, answers: [
                CheckAnswer(title: row.keepTitle, primary: true, action: { keep(row) }),
            ])
        }
        let removeTitle = row.target != nil ? "Combine" : (row.asksToAdd ? "Nothing there" : "Remove")
        return CheckQuestion(id: "mesh-\(row.id)", text: row.text, answers: [
            CheckAnswer(title: removeTitle, action: { remove(row) }),
            CheckAnswer(title: row.keepTitle, primary: true, action: { keep(row) }),
        ])
    }
}

extension PlanChecksBox.Row {
    /// A real question (a room that couldn't be scanned, two levels that may be one). Everything else the
    /// mesh showed is already on the plan by default and needs no answer.
    var needsAnswer: Bool { asksToAdd || target != nil }

    /// Asked in the editor, where the size can be typed straight away.
    var needsAnswerInEditor: Bool { needsAnswer || typesSize }

    var keepTitle: String {
        if target != nil { return "Keep separate" }
        if asksToAdd { return "Add by hand" }
        if isNote { return "OK" }
        return typesSize ? "Type size" : "Keep"
    }
}

/// Questions about the plan that have been answered or settled (on the scan's review, or in the editor):
/// never asked again, in this home or after it is reopened. Kept by the question's own id, which names the
/// walls, rooms and items it is about.
enum SettledQuestions {
    /// At most this many questions are put to the user at once, on the review and in the editor. The rest
    /// wait under More › Questions.
    static let most = 3
    private static let key = "settledPlanQuestions"

    static var all: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func remember(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        for id in ids where !list.contains(id) { list.append(id) }
        if list.count > 600 { list.removeFirst(list.count - 600) }
        UserDefaults.standard.set(list, forKey: key)
    }
}

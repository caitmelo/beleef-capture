import SwiftUI

/// An answer to tap when the type bar isn't sure where something goes.
struct ReportHelpOption: Identifiable {
    var label: String
    /// Run this text through the type bar again.
    var command: String?
    /// Or make this change as it is.
    var edit: ReportEdit?
    var id: String { label }
}

struct ReportHelp {
    var text: String
    var options: [ReportHelpOption]
}

/// The type bar along the bottom of the condition report: type a note or a change in plain English.
/// What happened shows in one line above it, with Undo.
struct ReportTypeBar: View {
    @ObservedObject var model: ReportModel
    @State private var text = ""
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if let help = model.help {
                helpCard(help)
            } else if model.thinking {
                line("Working out where that goes…", undo: false)
            } else if let toast = model.toast {
                line(toast, undo: model.undo != nil)
            }
            HStack(alignment: .bottom, spacing: 8) {
                // Several lines, growing as it fills; Return still adds it.
                TextField("Type a note or a change", text: $text, axis: .vertical)
                    .font(.system(.callout))
                    .lineLimit(focused ? 3...5 : 1...5)
                    .foregroundStyle(Theme.ink)
                    .focused($focused)
                    .submitLabel(.done)
                    .plainTextEntry()
                    .padding(.vertical, 8)
                    .onChange(of: text) { _, now in
                        guard now.contains("\n") else { return }
                        text = now.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                        run()
                    }
                    .accessibilityLabel("Type a note or a change to the report")
                Button(action: run) {
                    Image(systemName: "arrow.up")
                        .font(.system(.subheadline, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(isEmpty ? Color(white: 0.74) : Theme.ink, in: Circle())
                }
                .disabled(isEmpty || model.thinking)
                .accessibilityLabel("Add")
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .frame(minHeight: 52)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color(white: 0.84)))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.paper)
    }

    private func run() {
        guard !isEmpty else { return }
        model.run(text)
        text = ""
        focused = false
    }

    private func line(_ message: String, undo: Bool) -> some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.system(.footnote, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if undo {
                Button("Undo") { model.undoLast() }
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func helpCard(_ help: ReportHelp) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(help.text)
                    .font(.system(.subheadline))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.help = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(.caption, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 24, height: 24)
                        .background(Color(white: 0.93), in: Circle())
                }
                .accessibilityLabel("Close")
            }
            FlowLayout(spacing: 6) {
                ForEach(help.options) { option in
                    Button { model.choose(option) } label: {
                        Text(option.label)
                            .font(.system(.footnote))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.ink))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(white: 0.88)))
    }
}

extension ReportModel {
    /// Reads what was typed. The rules on the phone go first; if they can't place it and the app has
    /// its AI key, Claude is asked which line it belongs to; otherwise the agent is asked.
    func run(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !report.isLocked, !thinking else { return }
        help = nil
        let focusRoom = focusRoomName.flatMap { name in report.rooms.firstIndex { $0.name == name } }
        let focusItem = focusRoom.flatMap { r in focusItemKey.flatMap { key in report.rooms[r].items.firstIndex { $0.id.uuidString == key } } }
        switch ReportCommandParser.parse(text, in: report, focusRoom: focusRoom, focusItem: focusItem) {
        case .edit(let edit):
            commit(edit, typed: text, rooms: [])
        case .unclear(let rooms):
            guard let key = InspectionAI.key else {
                ask(text, rooms: rooms)
                return
            }
            thinking = true
            let prompt = ReportCommandParser.aiPrompt(text, in: report)
            Task { [weak self] in
                let reply = try? await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.text(prompt)],
                                                      maxTokens: 200, timeout: 20)
                guard let self else { return }
                self.thinking = false
                if let reply, let edit = ReportCommandParser.edit(fromAI: reply, original: text, in: self.report) {
                    self.commit(edit, typed: text, rooms: rooms)
                } else {
                    self.ask(text, rooms: rooms)
                }
            }
        }
    }

    func choose(_ option: ReportHelpOption) {
        help = nil
        if let edit = option.edit {
            commit(edit, typed: "", rooms: [])
        } else if let command = option.command {
            run(command)
        }
    }

    private func commit(_ edit: ReportEdit, typed: String, rooms: [String]) {
        var changed = report
        if let line = changed.apply(edit) {
            change(line) { $0 = changed }
        } else {
            ask(typed, rooms: rooms)
        }
    }

    private func ask(_ typed: String, rooms: [String]) {
        guard !typed.isEmpty else { return }
        var options = rooms.map { ReportHelpOption(label: $0, command: "\($0): \(typed)") }
        options.append(ReportHelpOption(label: "The whole property", edit: ReportEdit(general: ReportCommandParser.capitalised(typed))))
        help = ReportHelp(text: rooms.isEmpty ? "Where does this go?" : "Which room is this about?", options: options)
    }

    /// Makes a change that can be undone, and says what happened.
    func change(_ line: String, _ body: (inout ConditionReport) -> Void) {
        guard !report.isLocked else { return }
        let before = report
        var next = report
        body(&next)
        guard next != before else { return }
        undo = before
        report = next
        show(line)
    }

    func undoLast() {
        guard let before = undo, !report.isLocked else { return }
        undo = nil
        report = before
        show("Undone")
    }

    func show(_ line: String) {
        toast = line
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.toast = nil
        }
    }
}

import SwiftUI

struct HelpTool: Equatable {
    var tool: String
    var match: String
    var name: String
    var width: Double
    var depth: Double
    var include: Bool
}

enum HelpInterpreter {
    static func tools(from message: String) -> [HelpTool] {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("change ") || lower.hasPrefix("rename ") {
            guard let range = lower.range(of: " to ") else { return [] }
            let from = tidy(String(text[..<range.lowerBound].dropFirst(7)))
            let to = tidy(String(text[range.upperBound...]))
            return [HelpTool(tool: "rename_room", match: from, name: to, width: 0, depth: 0, include: true)]
        }
        if lower.hasPrefix("make ") {
            let body = String(text.dropFirst(5))
            let halves = body.components(separatedBy: " x ")
            guard halves.count == 2 else { return [] }
            let left = halves[0].split(separator: " ").map(String.init)
            let width = Double(left.last ?? "") ?? 0
            let name = tidy(left.dropLast().joined(separator: " "))
            let depth = Double(String(halves[1].split(separator: " ").first ?? "")) ?? 0
            guard width > 0, depth > 0 else { return [] }
            return [HelpTool(tool: "set_size", match: name, name: "", width: (width * 10).rounded() / 10, depth: (depth * 10).rounded() / 10, include: true)]
        }
        if lower.contains("remove the site plan") {
            return [HelpTool(tool: "set_site_plan", match: "", name: "", width: 0, depth: 0, include: false)]
        }
        return []
    }

    static func preview(_ tools: [HelpTool], rooms: [PlanRoom]) -> String {
        tools.map { tool in
            if tool.tool == "set_site_plan" { return tool.include ? "Show the site plan." : "Hide the site plan." }
            if tool.tool == "rename_room" { return "\(tool.match) becomes \(tool.name)." }
            return "\(tool.match) becomes \(String(format: "%.1f", tool.width)) x \(String(format: "%.1f", tool.depth)) m."
        }.joined(separator: " ")
    }

    private static func tidy(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
    }
}

struct HelpChatView: View {
    @ObservedObject var model: CaptureModel
    var jobID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [(String, String)] = []
    @State private var draft = ""
    @State private var pending: [HelpTool] = []
    @State private var preview = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line.1)
                                .frame(maxWidth: .infinity, alignment: line.0 == "user" ? .trailing : .leading)
                        }
                        if !preview.isEmpty {
                            Text(preview)
                                .padding(10)
                                .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
                            Button("Apply") { apply() }
                                .buttonStyle(.borderedProminent)
                                .tint(.black)
                        }
                    }
                    .padding(16)
                }
                HStack {
                    TextField("Ask or describe a change", text: $draft)
                        .textFieldStyle(.roundedBorder)
                    Button("Send") { send() }
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)
                Button("Contact support") { escalate() }
                    .font(.footnote)
                    .padding(.bottom, 12)
            }
            .navigationTitle("Help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        lines.append(("user", text))
        let tools = HelpInterpreter.tools(from: text)
        if tools.isEmpty {
            pending = []
            preview = ""
            lines.append(("assistant", guide(text)))
            return
        }
        pending = tools
        preview = HelpInterpreter.preview(tools, rooms: model.planRooms)
        lines.append(("assistant", "Preview: \(preview) Tap Apply to keep it. Undo is on the editor."))
    }

    private func apply() {
        model.applyHelp(pending)
        lines.append(("assistant", "Applied. Use Undo on the editor if you want it back."))
        pending = []
        preview = ""
    }

    private func escalate() {
        let question = lines.last(where: { $0.0 == "user" })?.1 ?? draft
        let office = model.serverURL.hasPrefix("http")
        lines.append(("assistant", office
            ? "Sent to caitlin.micallef@beleef.com.au."
            : "Saved with this chat. Add the office address under Account so it can be emailed to caitlin.micallef@beleef.com.au."))
        model.queueSupport(question: question, history: lines, jobID: jobID)
    }

    private func guide(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("rescan") || lower.contains("missed") { return "On the review, tap Rescan this area, walk that spot, then Complete scan. It merges into this job." }
        if lower.contains("site") { return "You can add a site plan from satellite or a photo, or skip it. On the finished plan, Site plan shows or hides it." }
        if lower.contains("style") || lower.contains("stone") || lower.contains("ausrealty") { return "Choose one plan. Test mode under Account, Developer, makes all three from one scan." }
        if lower.contains("edit") || lower.contains("rename") { return "Open Floor plan, then Edit. Or type the change here and tap Apply." }
        if lower.contains("pdf") || lower.contains("share") || lower.contains("png") { return "Share sends the PDF. PDF and PNG are on the finished plan." }
        return "I can’t answer that from the app guide. Tap Contact support."
    }
}

struct HelpMark: View {
    @ObservedObject var model: CaptureModel
    var jobID: String?
    @State private var open = false

    var body: some View {
        Button {
            open = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.body.weight(.semibold))
        }
        .accessibilityLabel("Help")
        .sheet(isPresented: $open) {
            HelpChatView(model: model, jobID: jobID)
        }
    }
}

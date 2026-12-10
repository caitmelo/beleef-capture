import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional help from Apple's on-device model, on iPhones that have it (iOS 26 with Apple Intelligence).
/// It only rewords a sentence into one the type bar already understands; the app then offers that
/// to tap. Nothing leaves the phone, and nothing runs without the tap.
///
/// Everything to do with the model is in this file. If it ever fails to build, delete the body of
/// `isAvailable` and `rewrite` (return false and nil) and the rest of the app is unaffected.
enum CommandAI {
    /// The app's built-in Claude key is there and the phone is online.
    static var canAskClaude: Bool { InspectionAI.key != nil && Connectivity.isOnline }

    /// What was typed, put as the type bar's own commands by Claude, one per line. Only lines the type
    /// bar understands come back; the app runs them, so the AI never edits the plan itself. Empty when
    /// there is no key, no connection, or nothing fits.
    static func commands(for text: String, rooms: [String]) async -> [String] {
        guard let key = InspectionAI.key else { return [] }
        let items = CommandParser.catalogue.keys.sorted().joined(separator: ", ")
        let prompt = """
        You turn a request about a floor plan into commands for a floor plan app. Reply with one command per \
        line and nothing else: no numbering, quotes or explanation. Use only these command forms, filling in \
        the parts in angle brackets:
        \(CommandParser.forms.joined(separator: "\n"))
        Rooms on this level: \(rooms.isEmpty ? "none named" : rooms.joined(separator: ", "))
        Items: \(items)
        "remove stairs" removes stairs. A swinging or hinged door is "add door". Leave out any part that no \
        command can do. If nothing fits, reply NONE.
        Request: \(text)
        """
        do {
            let reply = try await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.text(prompt)],
                                                 maxTokens: 300, timeout: 20)
            var out: [String] = []
            for raw in reply.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`.-*•"))
                guard !line.isEmpty, line.uppercased() != "NONE", line.count < 100 else { continue }
                switch CommandParser.parse(line) {
                case .unknown, .unknownItem: continue
                default: out.append(line)
                }
                if out.count >= 8 { break }
            }
            return out
        } catch {
            return []
        }
    }

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// The sentence reworded as a supported command, or nil if the model can't help.
    static func rewrite(_ text: String, rooms: [String]) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let items = CommandParser.catalogue.keys.sorted().joined(separator: ", ")
            let instructions = """
            You turn a request about a floor plan into exactly one command. Reply with the command only, \
            on one line, with no quotes and no explanation. If nothing fits, reply NONE.
            Allowed commands:
            \(CommandParser.forms.joined(separator: "\n"))
            Rooms: \(rooms.joined(separator: ", "))
            Items: \(items)
            """
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: text)
                let reply: String = response.content
                let firstLine = reply.split(separator: "\n").first.map { String($0) } ?? ""
                let line = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: " \"'`."))
                guard !line.isEmpty, line.uppercased() != "NONE", line.count < 80 else { return nil }
                // Only offer it if the type bar really understands it.
                switch CommandParser.parse(line) {
                case .unknown, .unknownItem: return nil
                default: return line
                }
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}

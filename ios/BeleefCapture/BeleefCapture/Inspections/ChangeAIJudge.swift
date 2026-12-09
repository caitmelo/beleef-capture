import Foundation
import UIKit

/// Asks the AI, for changes the rules flagged, whether the photos from the two inspections show new
/// damage or the same defect that was already there. Only changes with a photo on both sides are
/// sent, a few per request. Without a key, or when the AI can't be reached, nothing changes: the
/// rules' result stands.
enum ChangeAIJudge {
    static let batchSize = 6

    static func judge(_ changes: [Change]) async -> [String: ChangeVerdict] {
        guard let key = InspectionAI.key else { return [:] }
        let asked = Comparison.needsJudging(changes)
        var out: [String: ChangeVerdict] = [:]
        var start = 0
        while start < asked.count {
            let batch = Array(asked[start..<min(start + batchSize, asked.count)])
            start += batchSize
            let found = await judgeBatch(batch, key: key)
            out.merge(found) { _, new in new }
        }
        return out
    }

    private static func jpeg(_ side: ChangeSide) -> Data? {
        guard let p = side.photos.first else { return nil }
        return ServerAnalyzer.smallJPEG(InspectionStore.photoURL(side.point.reportID, p.fileName), maxSide: 640, quality: 0.55)
    }

    private static func judgeBatch(_ batch: [Change], key: String) async -> [String: ChangeVerdict] {
        var parts: [ClaudeAPI.Part] = []
        var ids: [String: String] = [:]
        for (n, c) in batch.enumerated() {
            guard let before = c.before, let a = jpeg(before), let b = jpeg(c.after) else { continue }
            let label = "C\(n + 1)"
            ids[label] = c.id
            parts.append(.text("""
            \(label): \(c.title). Earlier (\(before.point.label), \(Comparison.dateText(before.point.date))): \(before.text.isEmpty ? "nothing written" : before.text). \
            Later (\(c.after.point.label), \(Comparison.dateText(c.after.point.date))): \(c.after.text.isEmpty ? "nothing written" : c.after.text). \
            Earlier photo, then later photo:
            """))
            parts.append(.jpeg(a))
            parts.append(.jpeg(b))
        }
        guard !ids.isEmpty else { return [:] }
        parts.append(.text("""
        These are pairs of photos of the same item in a rental property, from two inspections. For each pair, judge whether the later \
        photo shows NEW damage or dirt that is not in the earlier photo ("new"), the SAME defect that was already there ("same"), or \
        you can't tell, for example the photos show different parts of the room ("unclear"). Fair wear and tear is not new damage.
        Reply with JSON only: {"C1": {"call": "new", "reason": "one short sentence"}}
        """))
        guard let text = try? await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil, parts: parts,
                                                   maxTokens: 900, timeout: 90) else { return [:] }
        return parse(text, ids: ids)
    }

    /// The verdicts in the reply, by change id. Anything unreadable is left out.
    static func parse(_ text: String, ids: [String: String]) -> [String: ChangeVerdict] {
        guard let lo = text.firstIndex(of: "{"), let hi = text.lastIndex(of: "}"), lo < hi,
              let data = String(text[lo...hi]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: ChangeVerdict] = [:]
        for (label, value) in json {
            guard let id = ids[label], let entry = value as? [String: Any],
                  let call = (entry["call"] as? String).flatMap({ ChangeVerdict.Call(rawValue: $0.lowercased()) }) else { continue }
            out[id] = ChangeVerdict(call: call, reason: entry["reason"] as? String ?? "")
        }
        return out
    }
}

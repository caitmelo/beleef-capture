import Foundation

// Tenant sign-off without a server: sign on this phone, or send the PDF and the interactive page to
// the tenant, who has 7 days to reply with comments and a signature (NSW: the tenant returns the
// ingoing report within 7 days). Once signed, or once the 7 days have passed, the report is locked as
// signed: read-only, its PDF kept as it was, and anything later is a dated addendum. Periodic reports
// are never sent to the tenant. Pure Foundation, tested with `swift test`.

/// The report was sent to the tenant for comments and signature.
public struct TenantSend: Codable, Equatable, Sendable {
    public var sentAt: Date
    /// The last day the tenant has to reply.
    public var replyBy: Date
    /// When the tenant's reply was recorded (comments or a signed copy).
    public var repliedAt: Date?
    /// The tenant's returned copy, in the report's "reference" folder.
    public var replyFiles: [String]?

    public init(sentAt: Date, replyBy: Date, repliedAt: Date? = nil, replyFiles: [String]? = nil) {
        self.sentAt = sentAt
        self.replyBy = replyBy
        self.repliedAt = repliedAt
        self.replyFiles = replyFiles
    }
}

/// Something added to a report after it was locked, with its date. The locked report itself never changes.
public struct ReportAddendum: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var text: String
    public var by: String

    public init(id: UUID = UUID(), date: Date = Date(), text: String, by: String = "") {
        self.id = id
        self.date = date
        self.text = text
        self.by = by
    }
}

/// Why a report was locked.
public enum LockReason: String, Codable, Sendable {
    /// The tenant signed (on this phone, or their signed copy came back).
    case signed
    /// The tenant was sent the report and 7 days passed without a reply.
    case periodPassed
    /// Finalised by the agent.
    case finalised

    public var text: String {
        switch self {
        case .signed: return "Locked as signed"
        case .periodPassed: return "Locked: the tenant's 7 days passed without a reply"
        case .finalised: return "Finalised"
        }
    }
}

public enum SignOffRules {
    /// Days the tenant has to return the report with comments and signature.
    public static let replyDays = 7

    /// The last day to reply: 7 days after the day it was sent (sent 1 Dec, reply by 8 Dec).
    public static func replyBy(sent: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: sent)
        return calendar.date(byAdding: .day, value: replyDays, to: day) ?? sent.addingTimeInterval(Double(replyDays) * 86_400)
    }

    /// The moment the reminder shows: the start of the day after the last day to reply.
    public static func reminderFrom(replyBy: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: replyBy)
        return calendar.date(byAdding: .day, value: 1, to: day) ?? replyBy.addingTimeInterval(86_400)
    }

    public static func send(at date: Date, calendar: Calendar = .current) -> TenantSend {
        TenantSend(sentAt: date, replyBy: replyBy(sent: date, calendar: calendar))
    }

    /// Ingoing and outgoing reports go to the tenant; periodic (routine) reports never do.
    public static func canSendToTenant(_ report: ConditionReport) -> Bool {
        report.kind != .periodic && !report.isLocked
    }

    /// The tenant signed: on this phone (the form's tenant line, or every named tenant), or their signed copy came back.
    public static func isSigned(_ report: ConditionReport) -> Bool {
        let line = report.phase == .start ? report.startTenant : report.endTenant
        if line.isSigned { return true }
        if report.tenantSign?.signedAt != nil { return true }
        let parties = report.edgeData.tenants ?? []
        if !parties.isEmpty, parties.allSatisfy({ $0.signature.isSigned }) { return true }
        return report.edgeData.tenantSend?.repliedAt != nil
    }

    /// The 7 days are over and nothing came back.
    public static func replyOverdue(_ report: ConditionReport, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let sent = report.edgeData.tenantSend, sent.repliedAt == nil else { return false }
        return now >= reminderFrom(replyBy: sent.replyBy, calendar: calendar)
    }

    /// Show "7 days have passed" on the report: sent, no reply, not yet locked.
    public static func showsReminder(_ report: ConditionReport, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        !report.isLocked && report.kind != .periodic && replyOverdue(report, now: now, calendar: calendar)
    }

    /// Why the report may be locked as signed now, or nil while it may not (or it is periodic, or already locked).
    public static func lockReason(_ report: ConditionReport, now: Date = Date(), calendar: Calendar = .current) -> LockReason? {
        guard !report.isLocked, report.kind != .periodic else { return nil }
        if isSigned(report) { return .signed }
        if replyOverdue(report, now: now, calendar: calendar) { return .periodPassed }
        return nil
    }

    /// "Sent to the tenant 1 Dec 2026 · reply by 8 Dec 2026".
    public static func sentLine(_ send: TenantSend) -> String {
        let reply = send.repliedAt.map { " · reply recorded " + Comparison.dateText($0) } ?? " · reply by " + Comparison.dateText(send.replyBy)
        return "Sent to the tenant " + Comparison.dateText(send.sentAt) + reply
    }

    /// The words that go with the PDF and the interactive page when the report is sent to the tenant.
    public static func tenantMessage(report: ConditionReport, sent: Date) -> String {
        let by = Comparison.dateText(replyBy(sent: sent))
        let what = report.kind == .outgoing ? "outgoing condition report" : "ingoing condition report"
        let place = report.address.isEmpty ? "the property" : report.address
        return """
        Hello,

        Attached is the \(what) for \(place): the PDF, and an interactive copy (open the .html file in any browser to see every photo).

        Please read each room. If you agree, sign and date the tenant's section of the PDF. If anything is not right, write your comments beside it (or reply to this email listing the room, the item and what you see), and attach photos if you have them.

        Please reply with your comments and signature within \(replyDays) days, by \(by). If no reply is received by then, the report will be kept as it is.

        Thank you.
        """
    }
}

extension ConditionReport {
    public var tenantSend: TenantSend? { edgeData.tenantSend }
    public var addenda: [ReportAddendum] { edgeData.addenda ?? [] }
    public var lockReason: LockReason? { edgeData.lockReason.flatMap(LockReason.init(rawValue:)) }

    /// Records that the report went to the tenant now. Not for a periodic or locked report.
    @discardableResult
    public mutating func markSentToTenant(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard SignOffRules.canSendToTenant(self) else { return false }
        let send = SignOffRules.send(at: date, calendar: calendar)
        editEdge { $0.tenantSend = send }
        return true
    }

    /// The tenant's reply came back (comments or a signed copy); `file` is kept in the reference folder.
    @discardableResult
    public mutating func recordTenantReply(at date: Date = Date(), file: String? = nil) -> Bool {
        guard !isLocked, var send = edgeData.tenantSend else { return false }
        send.repliedAt = date
        if let file {
            var list = send.replyFiles ?? []
            if !list.contains(file) { list.append(file) }
            send.replyFiles = list
        }
        editEdge { $0.tenantSend = send }
        return true
    }

    /// Locks the report: read-only from now on. The stamp (`hash`) is worked out by the caller from
    /// `sealData()` after this. Returns false when it may not be locked for `reason`.
    @discardableResult
    public mutating func lock(_ reason: LockReason, at date: Date = Date(), hash: (ConditionReport) -> String) -> Bool {
        guard !isLocked else { return false }
        switch reason {
        case .finalised: break
        case .signed: guard kind != .periodic, SignOffRules.isSigned(self) else { return false }
        case .periodPassed: guard kind != .periodic, SignOffRules.replyOverdue(self, now: date) else { return false }
        }
        editEdge { $0.lockReason = reason.rawValue }
        finalisedAt = date
        finalHash = hash(self)
        return true
    }

    /// Adds a dated note to a locked report. The locked contents, and its stamp, are untouched.
    @discardableResult
    public mutating func addAddendum(_ text: String, by: String = "", at date: Date = Date()) -> ReportAddendum? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLocked, !trimmed.isEmpty else { return nil }
        let note = ReportAddendum(date: date, text: trimmed, by: by.trimmingCharacters(in: .whitespaces))
        editEdge { $0.addenda = ($0.addenda ?? []) + [note] }
        return note
    }

    /// The PDF kept when the report was locked, in the report's folder.
    public var lockedPDF: String? { edgeData.lockedPDF }

    public mutating func setLockedPDF(_ name: String?) {
        editEdge { $0.lockedPDF = name }
    }

    /// "Addendum 12 Dec 2026: …" lines, oldest first, for the PDF and the screen.
    public var addendumLines: [String] {
        addenda.sorted { $0.date < $1.date }.map { a in
            "Addendum " + Comparison.dateText(a.date) + (a.by.isEmpty ? "" : " (\(a.by))") + ": " + a.text
        }
    }
}

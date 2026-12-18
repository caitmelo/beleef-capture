import CryptoKit
import SwiftUI
import UserNotifications

/// The date-and-fingerprint stamp put on a finalised report.
enum ReportSeal {
    /// SHA-256 of the report's contents, in hex.
    static func hash(_ report: ConditionReport) -> String {
        SHA256.hash(data: report.sealData()).map { String(format: "%02x", $0) }.joined()
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy, h:mm a"
        return f.string(from: date)
    }

    /// "Finalised 2 Dec 2026, 6:10 pm · SHA-256 3fa9…", or nil when the report is still open.
    static func stamp(_ report: ConditionReport) -> String? {
        guard let when = report.finalisedAt else { return nil }
        return "Finalised \(dateText(when)) · SHA-256 \(report.finalHash ?? "")"
    }

    /// False when a finalised report's contents no longer match its stamp.
    static func stillMatches(_ report: ConditionReport) -> Bool {
        guard let saved = report.finalHash else { return true }
        return saved == hash(report)
    }
}

/// A notification on this iPhone on the morning of the next inspection.
enum InspectionReminder {
    static func key(_ id: UUID) -> String { "inspection-\(id.uuidString)" }

    /// Asks for permission if needed. `done` is told on the main thread whether the reminder was set.
    static func schedule(for report: ConditionReport, on date: Date, done: @escaping @MainActor (Bool) -> Void) {
        let center = UNUserNotificationCenter.current()
        let id = key(report.id)
        let address = report.address
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                Task { @MainActor in done(false) }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Inspection due"
            content.body = address.isEmpty ? "The next inspection is due today." : "The next inspection of \(address) is due today."
            content.sound = .default
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            parts.hour = 9
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                let ok = error == nil
                Task { @MainActor in done(ok) }
            }
        }
    }

    static func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key(id)])
    }
}

/// The end of the report: a reminder for the next inspection, and finalising.
struct ReportFinishCard: View {
    @ObservedObject var model: ReportModel
    var makeCopy: () -> Void
    /// Opens the first row still blank, with "Needs attention" on.
    var jumpToBlank: () -> Void = {}
    @State private var date = Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date()
    @State private var confirming = false
    @State private var refused = false

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM yyyy"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Next inspection").padding(.top, 10)
            VStack(alignment: .leading, spacing: 10) {
                if let when = model.report.reminderOn {
                    Text("Reminder set for \(Self.day.string(from: when))").font(.system(.subheadline, weight: .medium))
                    Button("Remove reminder") {
                        InspectionReminder.cancel(model.id)
                        model.report.reminderOn = nil
                    }
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                } else {
                    DatePicker("Date", selection: $date, in: Date()..., displayedComponents: .date)
                        .font(.system(.subheadline))
                    Button("Remind me about the next inspection") { remind() }
                        .buttonStyle(SecondaryButton())
                    if refused {
                        Text("Turn on notifications for Beleef in the Settings app to get reminders.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(14)
            .cardStyle()

            sectionTitle("Finalise").padding(.top, 10)
            VStack(alignment: .leading, spacing: 10) {
                if let stamp = ReportSeal.stamp(model.report) {
                    Text(stamp).font(.system(.footnote)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(ReportSeal.stillMatches(model.report)
                         ? "This report is locked. Nothing in it has changed since it was finalised."
                         : "The contents no longer match the stamp.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Button("Make a copy to edit") { makeCopy() }.buttonStyle(SecondaryButton())
                } else {
                    Text("Finalising stamps the report with the date and time and locks it. You can still make a copy to edit.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    let missing = model.report.missingChecks
                    if !missing.isEmpty {
                        Text("Fill in the Checks card at the top first: \(missing.joined(separator: ", ")). Each can be marked Not applicable.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
                    }
                    let left = model.report.leftCount
                    let areasLeft = model.report.usesRoutineFormat ? model.report.routineMissing : []
                    if model.report.usesRoutineFormat {
                        // A routine report needs a note, or N/A, for each area, and the tenancy details
                        // (any of which can be "Not known").
                        let tenancyLeft = model.report.routineTenancyMissing
                        if areasLeft.isEmpty, tenancyLeft.isEmpty {
                            Button("Finalise report") { confirming = true }.buttonStyle(SecondaryButton())
                        }
                        if !tenancyLeft.isEmpty {
                            Text("Missing tenancy details (fill in or tap Not known, at the top): \(tenancyLeft.joined(separator: ", ")).")
                                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        if !areasLeft.isEmpty {
                            Text("Add a short note, or mark N/A: \(areasLeft.joined(separator: ", ")).")
                                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if model.report.applicableRooms.isEmpty {
                        // Nothing to sign off yet.
                        Text("Add a room before finalising. Use Add a room above the questions.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    } else if left > 0 {
                        // No blanks on a finalised report. Any answer will do, including N/A or Not inspected.
                        Text("Every row needs an answer before the report is finalised. N/A, Not inspected and Not tested all count.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        Button("\(left) left · show me") { jumpToBlank() }.buttonStyle(SecondaryButton())
                    } else {
                        Button("Finalise report") { confirming = true }.buttonStyle(SecondaryButton())
                            .disabled(!missing.isEmpty)
                            .opacity(missing.isEmpty ? 1 : 0.4)
                    }
                }
            }
            .padding(14)
            .cardStyle()
        }
        .confirmationDialog("Finalise this report?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Finalise") { finalise() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It can't be changed afterwards.")
        }
    }

    private func remind() {
        let chosen = date
        InspectionReminder.schedule(for: model.report, on: chosen) { ok in
            if ok {
                model.report.reminderOn = chosen
                refused = false
            } else {
                refused = true
            }
        }
    }

    private func finalise() {
        var r = model.report
        r.finalisedAt = Date()
        r.finalHash = ReportSeal.hash(r)
        model.report = r
        model.saveNow()
    }
}

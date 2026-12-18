import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

// Tenant sign-off without a server (rules in Core/SignOffRules.swift):
//   - sign on this phone: the existing hand-over (TenantSignOff.swift);
//   - "Send to tenant for comments": the PDF and the interactive page go by email or message with
//     instructions to reply within 7 days; the date sent is kept and a reminder shows when the 7 days pass;
//   - "Lock as signed": once signed, or once the 7 days have passed, the report is locked, its PDF is
//     kept as it was, and anything after that is a dated addendum.
// Periodic reports are never sent to the tenant.

/// A notification on the morning after the tenant's 7 days end.
enum TenantReplyReminder {
    static func key(_ id: UUID) -> String { "tenant-reply-\(id.uuidString)" }

    static func schedule(for report: ConditionReport) {
        guard let send = report.tenantSend else { return }
        let id = key(report.id)
        let address = report.address
        let when = SignOffRules.reminderFrom(replyBy: send.replyBy)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Tenant's 7 days are up"
            content.body = (address.isEmpty ? "The report" : "The report for \(address)") + " can be locked as it is, or with the tenant's reply."
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: when)
            parts.hour = 9
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key(id)])
    }
}

/// The share sheet that says whether it was sent, so the date sent is only recorded when it went.
struct TenantShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    var subject: String
    var finished: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [SubjectItem(subject: subject)] + items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in finished(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    /// Gives Mail its subject line; adds nothing to the message itself.
    final class SubjectItem: NSObject, UIActivityItemSource {
        let subject: String
        init(subject: String) { self.subject = subject }
        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { "" }
        func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { nil }
        func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String { subject }
    }
}

private struct TenantShareItems: Identifiable {
    let id = UUID()
    var items: [Any]
    var subject: String
}

/// Makes the PDF and the interactive page and opens the share sheet. Put on the report screen; `start` opens it.
struct TenantSendFlow: ViewModifier {
    @Binding var start: Bool
    @ObservedObject var model: ReportModel
    @State private var making = false
    @State private var sharing: TenantShareItems?

    func body(content: Content) -> some View {
        content
            .onChange(of: start) { _, on in if on { make() } }
            .overlay {
                if making {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("Making the PDF and the interactive page…").font(.system(.subheadline, weight: .medium)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 18).frame(height: 48)
                    .background(Theme.ink, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 90)
                }
            }
            .sheet(item: $sharing) { s in
                TenantShareSheet(items: s.items, subject: s.subject) { sent in
                    sharing = nil
                    guard sent else { return }
                    var r = model.report
                    guard r.markSentToTenant() else { return }
                    model.report = r
                    model.saveNow()
                    TenantReplyReminder.schedule(for: r)
                    model.show("Sent. The tenant has until \(Comparison.dateText(SignOffRules.replyBy(sent: Date()))) to reply")
                }
            }
    }

    private func make() {
        start = false
        guard !making, SignOffRules.canSendToTenant(model.report) else { return }
        model.saveNow()
        making = true
        let r = model.report
        let store = model.store
        let properties = PropertyStore.shared
        properties.sync(reports: store.reports)
        let property = properties.property(for: r)
        let changes = properties.changes(for: r, reports: store)
        Task { @MainActor in
            defer { making = false }
            guard let pdf = ConditionReportPDF.write(r, previous: nil) else {
                model.show("The PDF couldn't be made. Free up some space on this iPhone, then try again.")
                return
            }
            var items: [Any] = [SignOffRules.tenantMessage(report: r, sent: Date()), pdf]
            if let web = await ReportWeb.make(report: r, property: property, changes: changes) { items.append(web.html) }
            let subject = "\(r.kind == .outgoing ? "Outgoing" : "Ingoing") condition report" + (r.address.isEmpty ? "" : ": \(r.address)")
                + " (please reply within \(SignOffRules.replyDays) days)"
            sharing = TenantShareItems(items: items, subject: subject)
        }
    }
}

/// On an ingoing or outgoing report: sign here, send to the tenant, the 7-day reminder, lock as signed,
/// and after locking the kept PDF and the addenda.
struct TenantSignOffCard: View {
    @ObservedObject var model: ReportModel
    var signHere: () -> Void
    var send: () -> Void
    @State private var confirmingLock = false
    @State private var attaching = false
    @State private var addendum = ""
    @State private var shareFile: ShareFile?

    private var report: ConditionReport { model.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Tenant sign-off").padding(.top, 10)
            VStack(alignment: .leading, spacing: 10) {
                if report.isLocked { lockedPart } else { openPart }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
        .fileImporter(isPresented: $attaching, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            attachReply(url)
        }
        .sheet(item: $shareFile) { file in ShareSheet(items: [file.url]) }
        .confirmationDialog(lockTitle, isPresented: $confirmingLock, titleVisibility: .visible) {
            Button("Lock") { lock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This version becomes read-only and its PDF is kept. Anything later is added as a dated addendum.")
        }
    }

    private var lockTitle: String {
        SignOffRules.lockReason(report) == .periodPassed ? "Lock the report as it is?" : "Lock as signed?"
    }

    @ViewBuilder
    private var openPart: some View {
        if SignOffRules.isSigned(report) {
            Label("The tenant has signed", systemImage: "checkmark.circle").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
        } else {
            Button("Sign on this phone") { signHere() }.buttonStyle(SecondaryButton())
        }
        if let sent = report.tenantSend {
            Text(SignOffRules.sentLine(sent)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if SignOffRules.showsReminder(report) {
                Text("The tenant's 7 days have passed without a reply. The report can be locked as it is.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if sent.repliedAt == nil {
                HStack(spacing: 16) {
                    Button("Add the tenant's reply") { attaching = true }
                    Button("Replied, no file") { recordReply(file: nil) }
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            Button("Send again") { send() }.font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
        } else {
            Button("Send to tenant for comments") { send() }.buttonStyle(SecondaryButton())
            Text("Emails or messages the PDF and the interactive page, asking the tenant to reply with comments and their signature within 7 days.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        if let reason = SignOffRules.lockReason(report) {
            Button(reason == .periodPassed ? "Lock: 7 days have passed" : "Lock as signed") { confirmingLock = true }
                .buttonStyle(PrimaryButton())
            if report.leftCount > 0 {
                Text("\(report.leftCount) row\(report.leftCount == 1 ? " is" : "s are") still blank and will stay blank.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    @ViewBuilder
    private var lockedPart: some View {
        Text(report.lockReason?.text ?? LockReason.finalised.text).font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
        if let name = report.lockedPDF {
            Button("Share the locked PDF") { shareFile = ShareFile(url: InspectionStore.folder(report.id).appendingPathComponent(name)) }
                .buttonStyle(SecondaryButton())
        }
        ForEach(report.addendumLines, id: \.self) { line in
            Text(line).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        TextField("Add an addendum (dated today)", text: $addendum, axis: .vertical)
            .font(.system(.subheadline))
            .lineLimit(1...4)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        if !addendum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button("Save addendum") { saveAddendum() }.font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
        }
    }

    private func recordReply(file: String?) {
        var r = model.report
        guard r.recordTenantReply(file: file) else { return }
        model.report = r
        model.saveNow()
        TenantReplyReminder.cancel(r.id)
    }

    /// The tenant's returned copy (their signed PDF, or photos of it) is kept with the report.
    private func attachReply(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = "tenant-reply-\(Int(Date().timeIntervalSince1970))-\(url.lastPathComponent)"
        let target = InspectionStore.referenceURL(model.id, name)
        guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else {
            model.show("That file couldn't be added")
            return
        }
        recordReply(file: name)
    }

    private func lock() {
        guard let reason = SignOffRules.lockReason(model.report) else { return }
        var r = model.report
        guard r.lock(reason, hash: { ReportSeal.hash($0) }) else { return }
        // The locked version's PDF, kept beside the report as it was at this moment.
        if let pdf = ConditionReportPDF.write(r, previous: nil) {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmm"
            let name = "locked-\(f.string(from: Date())).pdf"
            let target = InspectionStore.folder(r.id).appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            if (try? FileManager.default.copyItem(at: pdf, to: target)) != nil { r.setLockedPDF(name) }
        }
        model.report = r
        model.saveNow()
        TenantReplyReminder.cancel(r.id)
    }

    private func saveAddendum() {
        var r = model.report
        guard r.addAddendum(addendum, by: InspectorProfile.name) != nil else { return }
        model.report = r
        model.saveNow()
        addendum = ""
    }
}

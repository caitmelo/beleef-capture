import SwiftUI
import UIKit

/// Which property and tenancy the landlord's view shows.
struct ChangesRoute: Identifiable, Hashable {
    var propertyID: String
    var tenancyID: UUID?
    var id: String { propertyID + "/" + (tenancyID?.uuidString ?? "") }

    /// The route for a report's tenancy, linking the reports first so a new report is included.
    @MainActor static func of(_ report: ConditionReport, store: InspectionStore) -> ChangesRoute? {
        let properties = PropertyStore.shared
        properties.sync(reports: store.reports)
        guard let p = properties.property(for: report) else { return nil }
        return ChangesRoute(propertyID: p.id, tenancyID: p.tenancy(of: report.id)?.id)
    }
}

/// The landlord's view: everything that changed since the ingoing report, room by room, each with the
/// photos and comments from both inspections side by side and the two inspections it happened between.
struct ChangesScreen: View {
    let route: ChangesRoute
    @EnvironmentObject private var store: InspectionStore
    @ObservedObject private var properties = PropertyStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var filter: ChangeFilter = .all
    @State private var timeline: PropertyTimeline?
    @State private var judging = false
    @State private var zoom: ZoomPhoto?
    @State private var shareStart = false

    private var property: PropertyRecord? { properties.property(id: route.propertyID) }

    /// The report the interactive page is made from: the tenancy's ingoing, or its latest report.
    private var shareReport: ConditionReport? {
        guard let p = property else { return nil }
        let entries = p.inspections.filter { $0.tenancyID == (route.tenancyID ?? p.currentTenancy?.id) }
        let id = entries.first { $0.kind == .ingoing }?.reportID ?? entries.last?.reportID
        return id.flatMap { store.report($0) }
    }

    private var findings: [Change] { timeline?.findings ?? [] }
    private var shown: [Change] { findings.filter { filter.matches($0.kind) } }

    var body: some View {
        VStack(spacing: 0) {
            ChangesTopBar(address: property?.address ?? "", canShare: shareReport != nil, back: { dismiss() },
                          share: { shareStart = true })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let points = timeline?.points, points.count > 1 { InspectionStrip(points: points) }
                    filterPicker
                    aiRow
                    if timeline != nil, shown.isEmpty { emptyNote }
                    ForEach(ChangeGroup.groups(shown)) { group in
                        Text(group.area).font(Theme.title(20)).padding(.top, 6)
                        ForEach(group.changes) { change in ChangeCard(change: change, zoom: $zoom) }
                    }
                }
                .padding(14)
                .padding(.bottom, 30)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: refresh)
        .fullScreenCover(item: $zoom) { z in PhotoZoomView(photo: z) }
        .reportWebShare(start: $shareStart, store: store) { shareReport ?? ConditionReport(kind: .ingoing, address: "") }
    }

    private func refresh() {
        properties.sync(reports: store.reports)
        guard let p = property else { return }
        timeline = properties.timeline(for: p, tenancy: route.tenancyID, reports: store)
    }

    private var filterPicker: some View {
        Picker("Show", selection: $filter) {
            ForEach(ChangeFilter.allCases) { f in
                Text("\(f.title) (\(findings.filter { f.matches($0.kind) }.count))").tag(f)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private var aiRow: some View {
        if InspectionAI.hasKey, !Comparison.needsJudging(findings).isEmpty {
            Button(judging ? "Checking the photo pairs…" : "Check photo pairs with AI") { judge() }
                .buttonStyle(SecondaryButton())
                .disabled(judging)
        }
    }

    private var emptyNote: some View {
        Text(findings.isEmpty
             ? "No changes found. Changes show here once a periodic or outgoing inspection is saved for this tenancy."
             : "Nothing of this kind changed.")
            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func judge() {
        judging = true
        let asked = findings
        Task { @MainActor in
            let verdicts = await ChangeAIJudge.judge(asked)
            properties.setVerdicts(verdicts)
            judging = false
            refresh()
        }
    }
}

/// Changes of one room, in order.
struct ChangeGroup: Identifiable {
    var id: String
    var area: String
    var changes: [Change]

    static func groups(_ changes: [Change]) -> [ChangeGroup] {
        var out: [ChangeGroup] = []
        for c in changes {
            if let i = out.firstIndex(where: { $0.id == c.areaKey }) {
                out[i].changes.append(c)
            } else {
                out.append(ChangeGroup(id: c.areaKey, area: c.area, changes: [c]))
            }
        }
        return out
    }
}

private struct ChangesTopBar: View {
    var address: String
    var canShare: Bool
    var back: () -> Void
    var share: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(.body, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text("Changes since ingoing").font(.system(.callout, weight: .semibold))
                Text(address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canShare {
                Button(action: share) {
                    Text("Share").font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 34).background(Theme.ink, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
    }
}

/// Ingoing → Periodic 1 → … → Outgoing, with dates.
struct InspectionStrip: View {
    var points: [InspectionPoint]
    var highlight: UUID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(points.enumerated()), id: \.offset) { n, p in
                    if n > 0 { Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.muted) }
                    VStack(spacing: 1) {
                        Text(p.label).font(.system(.footnote, weight: .semibold))
                        Text(Comparison.dateText(p.date)).font(.system(.caption)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.white, in: Capsule())
                    .overlay(Capsule().stroke(p.reportID == highlight ? Theme.ink : Theme.line))
                }
            }
        }
    }
}

/// One change: what it is, between which inspections, and both sides as proof.
struct ChangeCard: View {
    var change: Change
    @Binding var zoom: ZoomPhoto?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(change.item.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Whole area")
                    .font(.system(.callout, weight: .semibold))
                Spacer()
                KindBadge(change: change)
            }
            Text(change.betweenText(Comparison.dateText)).font(.footnote).foregroundStyle(Theme.muted)
            if change.baselineMissing {
                Text("Not recorded at the earlier inspection, so it can't be shown as new.").font(.footnote).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .top, spacing: 10) {
                ChangeSideView(side: change.before, heading: "Before", zoom: $zoom)
                ChangeSideView(side: change.after, heading: "After", zoom: $zoom)
            }
            if let seen = change.firstSeen { ChangeSideView(side: seen, heading: "First seen", zoom: $zoom) }
            if let why = change.aiReason, !why.isEmpty {
                Label(why, systemImage: "sparkles").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .cardStyle()
    }
}

private struct KindBadge: View {
    var change: Change
    var body: some View {
        let dark = change.kind.isDamage
        Text(change.summary)
            .font(.system(.caption, weight: .semibold))
            .lineLimit(2)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .foregroundStyle(dark ? Color.white : Theme.ink)
            .background(dark ? Theme.ink : Color.white, in: Capsule())
            .overlay(Capsule().stroke(Theme.ink))
    }
}

/// One inspection's record of the item: which inspection and when, what was written, its photos.
struct ChangeSideView: View {
    var side: ChangeSide?
    var heading: String
    @Binding var zoom: ZoomPhoto?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
            Text(side.map { $0.text.isEmpty ? "Nothing written" : $0.text } ?? "Nothing recorded")
                .font(.system(.subheadline)).fixedSize(horizontal: false, vertical: true)
            if let side {
                ForEach(side.photos.prefix(2)) { p in
                    ChangePhotoThumb(reportID: side.point.reportID, photo: p)
                        .onTapGesture { zoom = ZoomPhoto(reportID: side.point.reportID, photo: p, caption: caption(side, p)) }
                }
                if side.roomPhotos, !side.photos.isEmpty {
                    Text("Photo of the room").font(.system(.caption)).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var title: String {
        guard let side else { return heading }
        if side.point.label.contains(", dated ") { return "\(heading): \(side.point.label)" }
        return "\(heading): \(side.point.label), \(Comparison.dateText(side.point.date))"
    }

    private func caption(_ side: ChangeSide, _ p: ReportPhoto) -> String {
        let when = p.takenAt.map(Comparison.dateText) ?? Comparison.dateText(side.point.date)
        return [side.area + (side.item.map { " · " + $0 } ?? ""), side.point.label, when, p.caption].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A photo of a report, small.
struct ChangePhotoThumb: View {
    var reportID: UUID
    var photo: ReportPhoto
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.06))
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(height: 110)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .task(id: photo.fileName) {
            let url = InspectionStore.photoURL(reportID, photo.fileName)
            image = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 480, height: 480))
        }
    }
}

struct ZoomPhoto: Identifiable {
    let id = UUID()
    var reportID: UUID
    var photo: ReportPhoto
    var caption: String
}

/// A photo full screen, pinch to zoom, tap the cross to close.
struct PhotoZoomView: View {
    var photo: ZoomPhoto
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().scaleEffect(scale)
                        .gesture(MagnifyGesture().onChanged { scale = max(1, $0.magnification) }.onEnded { _ in withAnimation { scale = 1 } })
                }
                Text(photo.caption).font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            FloatingIconButton(system: "xmark", label: "Close") { dismiss() }.padding(16)
        }
        .task { image = UIImage(contentsOfFile: InspectionStore.photoURL(photo.reportID, photo.photo.fileName).path) }
    }
}

/// The ingoing report an outgoing one is compared with, read from disk (for the PDF, which is made
/// away from the screens). Nil when it was deleted or never on this iPhone.
enum ComparisonSource {
    static func load(_ id: UUID) -> ConditionReport? {
        guard let data = try? Data(contentsOf: InspectionStore.reportURL(id)) else { return nil }
        return try? InspectionExport.decoder.decode(ConditionReport.self, from: data)
    }

    /// An outgoing report's changes since the ingoing one: against the ingoing report when it is on
    /// this iPhone, otherwise against the outgoing report's own start columns.
    static func outgoingChanges(_ report: ConditionReport) -> (changes: [Change], ingoing: InspectionPoint?) {
        guard report.kind == .outgoing else { return ([], nil) }
        let after = InspectionPoint(reportID: report.id, kind: .outgoing, label: "Outgoing", date: report.createdAt)
        if let id = report.comparedWith, let ingoing = load(id) {
            let before = InspectionPoint(reportID: ingoing.id, kind: .ingoing, label: ingoing.ingoingLabel, date: ingoing.createdAt)
            return (Comparison.compare(ingoing, report, beforePoint: before, afterPoint: after), before)
        }
        return (Comparison.compare(nil, report, afterPoint: after), nil)
    }
}

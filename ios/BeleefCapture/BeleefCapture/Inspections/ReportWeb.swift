import SwiftUI
import UIKit

/// The interactive report as files: one self-contained HTML page (opens in any browser, nothing to
/// download) and the structured JSON beside it, which the Beleef app or server will take in.
/// Photos are made smaller until the page fits in `budget`.
enum ReportWeb {
    struct Files {
        var html: URL
        var json: URL
        /// The photos were made smaller than usual to keep the page small enough to send.
        var reduced: Bool
    }

    /// The most the page may weigh, so it still goes by email and message.
    static let budget = 25 * 1_000_000
    /// Photo sizes tried in turn: longest side in points and JPEG quality.
    static let steps: [(side: CGFloat, quality: CGFloat)] = [(1024, 0.6), (800, 0.5), (640, 0.45), (480, 0.4), (360, 0.35)]

    /// Makes the page and the JSON for a report, with the changes since the ingoing report.
    static func make(report: ConditionReport, property: PropertyRecord?, changes: [Change]) async -> Files? {
        let export = InspectionExport.make(report: report, property: property, changes: changes)
        let blur = report.edgeData.blurFaces == true
        let name = report.fileName(suffix: "html")
        let jsonName = report.fileName(suffix: "json")
        return await Task.detached(priority: .userInitiated) { () -> Files? in
            var uris: [UUID: String] = [:]
            var reduced = false
            // Everything but the photos' data takes about this much; each photo's data is written once
            // for every place it is shown.
            let base = ReportWebPage.html(export) { _ in "" }.utf8.count
            let uses = ReportWebPage.photoUses(export)
            for (n, step) in ReportWeb.steps.enumerated() {
                uris = ReportWeb.encode(export.photos, side: step.side, quality: step.quality, blur: blur)
                let size = base + uris.reduce(0) { $0 + $1.value.utf8.count * (uses[$1.key] ?? 0) }
                reduced = n > 0
                if size <= ReportWeb.budget { break }
            }
            let html = ReportWebPage.html(export) { uris[$0.id] }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let htmlURL = dir.appendingPathComponent(name), jsonURL = dir.appendingPathComponent(jsonName)
            guard let json = export.json(),
                  (try? Data(html.utf8).write(to: htmlURL, options: .atomic)) != nil,
                  (try? json.write(to: jsonURL, options: .atomic)) != nil else { return nil }
            return Files(html: htmlURL, json: jsonURL, reduced: reduced)
        }.value
    }

    /// The photo's picture: from its report's photos folder, or, for a record carried over from
    /// another report (an ingoing report's photo on the outgoing one), from the folder that has it.
    static func image(_ p: ExportPhoto) -> UIImage? {
        if let image = UIImage(contentsOfFile: InspectionStore.photoURL(p.reportID, p.fileName).path) { return image }
        let folders = (try? FileManager.default.contentsOfDirectory(at: InspectionStore.root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent != p.reportID.uuidString {
            let url = folder.appendingPathComponent("photos", isDirectory: true).appendingPathComponent(p.fileName)
            if FileManager.default.fileExists(atPath: url.path), let image = UIImage(contentsOfFile: url.path) { return image }
        }
        return nil
    }

    /// Each photo as a data URI, made smaller. Photos that can't be read are left out.
    static func encode(_ photos: [ExportPhoto], side: CGFloat, quality: CGFloat, blur: Bool) -> [UUID: String] {
        var out: [UUID: String] = [:]
        for p in photos {
            autoreleasepool {
                guard let image = ReportWeb.image(p) else { return }
                var small = ReportPhotoTools.fitted(image, side: side)
                if blur { small = ReportPhotoTools.facesBlurred(small) }
                guard let data = small.jpegData(compressionQuality: quality) else { return }
                out[p.id] = "data:image/jpeg;base64," + data.base64EncodedString()
            }
        }
        return out
    }
}

/// Where a finished report will be uploaded to get a unique link, once Beleef has a server for it.
///
/// PLACEHOLDER. There is no Beleef server yet. Set `BeleefReportUploadURL` in Info.plist (an https
/// address) to turn this on; while it is empty, as shipped, the page is shared as a file instead.
/// The contract is a proposal, written down in docs/inspection-data-schema.md, to be agreed with
/// whoever builds the server: POST the JSON export as application/json; the server keeps it (and
/// asks for the photos and the page in a follow-up it defines) and answers 200 with
/// `{"url": "https://..."}`, the report's own link, which is what gets shared.
enum BeleefReportUpload {
    static let infoKey = "BeleefReportUploadURL"

    static var endpoint: URL? {
        let s = (Bundle.main.object(forInfoDictionaryKey: infoKey) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let url = URL(string: s), url.scheme == "https" else { return nil }
        return url
    }

    /// The report's link, or nil when there is no server set or it didn't answer with one.
    static func upload(_ files: ReportWeb.Files) async -> URL? {
        guard let endpoint, let body = try? Data(contentsOf: files.json) else { return nil }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let answer = try? await URLSession.shared.data(for: request),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
              let link = (json["url"] as? String).flatMap(URL.init(string:)) else { return nil }
        return link
    }
}

/// Things to hand to the share sheet.
struct ShareItems: Identifiable {
    let id = UUID()
    var items: [Any]
}

/// "Share" → "Interactive page": makes the page, uploads it when a Beleef server is set (and shares
/// the link), otherwise shares the HTML file and its JSON. Set `start` to true to begin.
struct ReportWebShare: ViewModifier {
    @Binding var start: Bool
    var report: () -> ConditionReport
    var store: InspectionStore
    @ObservedObject private var properties = PropertyStore.shared
    @State private var making = false
    @State private var sharing: ShareItems?
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: start) { _, on in if on { make() } }
            .overlay { if making { WebMakingBanner() } }
            .sheet(item: $sharing) { s in ShareSheet(items: s.items) }
            .alert("The page couldn't be made", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
    }

    private func make() {
        start = false
        guard !making else { return }
        making = true
        let r = report()
        properties.sync(reports: store.reports)
        let property = properties.property(for: r)
        let changes = properties.changes(for: r, reports: store)
        Task { @MainActor in
            defer { making = false }
            guard let files = await ReportWeb.make(report: r, property: property, changes: changes) else {
                problem = "Free up some space on this iPhone, then try again."
                return
            }
            if let link = await BeleefReportUpload.upload(files) {
                sharing = ShareItems(items: [link])
            } else {
                sharing = ShareItems(items: ["Interactive report: open the .html file in any browser to search it and see every photo.", files.html, files.json])
            }
        }
    }
}

private struct WebMakingBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().tint(.white)
            Text("Making the interactive page…").font(.system(.subheadline, weight: .medium)).foregroundStyle(.white)
        }
        .padding(.horizontal, 18).frame(height: 48)
        .background(Theme.ink, in: Capsule())
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 90)
    }
}

extension View {
    /// Adds the interactive-page share to a screen. See `ReportWebShare`.
    func reportWebShare(start: Binding<Bool>, store: InspectionStore, report: @escaping () -> ConditionReport) -> some View {
        modifier(ReportWebShare(start: start, report: report, store: store))
    }
}

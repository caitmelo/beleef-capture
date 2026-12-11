import SwiftUI
import UIKit

/// Every inspection is a folder on this iPhone:
///
///     Documents/Inspections/<id>/report.json    the condition report
///     Documents/Inspections/<id>/video.mov      the walk-through
///     Documents/Inspections/<id>/track.json     where the camera was, when the video came from a scan
///     Documents/Inspections/<id>/photos/        stills from the video, and photos added later
///     Documents/Inspections/<id>/frames/        key frames kept for analysis
@MainActor
final class InspectionStore: ObservableObject {
    @Published private(set) var reports: [ConditionReport] = []
    /// Reports open on screen right now. Their own screen reads their video, so nothing here writes under them.
    var openReports = Set<UUID>()

    /// Reads the video of every report still waiting, one at a time, open or not, with the same ring
    /// and Retry as any other reading. Called when the connection comes back and when the app opens.
    func analysePending() {
        ScanReads.shared.readWaiting(self)
    }

    /// Where the video is analysed. Empty means the form is filled in by hand.
    @Published var analysisServer = UserDefaults.standard.string(forKey: "analysisServerURL") ?? "" {
        didSet { UserDefaults.standard.set(analysisServer, forKey: "analysisServerURL") }
    }

    /// Whether a Claude API key is saved in the Keychain. The key itself is never held here.
    @Published private(set) var hasAIKey = InspectionAI.hasKey
    @Published var aiModel = UserDefaults.standard.string(forKey: InspectionAI.modelKey) ?? "" {
        didSet { UserDefaults.standard.set(aiModel, forKey: InspectionAI.modelKey) }
    }
    /// On by default: names what is in view and spots damage while filming (off while the phone is hot).
    @Published var liveCues = InspectionAI.liveCues {
        didSet { UserDefaults.standard.set(liveCues, forKey: InspectionAI.liveKey) }
    }

    /// True when a walk-through will be read for the agent.
    var analysisOn: Bool { hasAIKey || ServerAnalyzer.endpoint(analysisServer) != nil }

    func setAIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        KeychainStore.set(trimmed, for: InspectionAI.keyAccount)
        hasAIKey = InspectionAI.hasKey
    }

    func removeAIKey() {
        KeychainStore.remove(InspectionAI.keyAccount)
        hasAIKey = false
        liveCues = false
    }

    init() {
        reload()
        recoverInterrupted()
        // A report saved as "Reading the video…" whose reading stopped when the app closed: offer Retry.
        for r in reports where r.analysisPending == ScanInspection.readingReason {
            var x = r
            x.analysisPending = "Reading the video stopped before it finished. Tap Retry to read it again."
            save(x)
        }
    }

    /// A report whose filming was cut short (the app closed, the battery died) keeps the video and
    /// stills up to that moment. It is marked as waiting so the video can be read with one tap.
    private func recoverInterrupted() {
        for report in reports where !report.hasVideo && report.analysisPending == nil && !report.isLocked {
            guard FileManager.default.fileExists(atPath: Self.videoURL(report.id).path),
                  let pending = PendingAnalysis.load(report.id), !pending.frames.isEmpty else { continue }
            var r = report
            r.hasVideo = true
            r.videoSeconds = pending.frames.last?.time ?? 0
            r.roomSpans = ConditionReport.spans(from: pending.frames.map { (time: $0.time, room: $0.room) })
            r.analysisPending = Self.interruptedReason
            save(r)
        }
        // Clips left behind (the app closed before a second stretch was joined on) are joined now.
        for report in reports where !report.isLocked && !ClipJoiner.clips(report.id).isEmpty {
            let id = report.id
            Task { @MainActor in
                guard let seconds = await ClipJoiner.joinClips(id), var r = self.report(id) else { return }
                r.hasVideo = true
                if seconds > r.videoSeconds + 0.5 {
                    r.addClip(endingAt: seconds)
                    r.videoSeconds = seconds
                    if r.analysisPending == nil, let pending = PendingAnalysis.load(id), !pending.frames.isEmpty {
                        r.analysisPending = Self.interruptedReason
                    }
                }
                self.save(r)
            }
        }
    }

    nonisolated static let interruptedReason = "Filming stopped before it was finished. The video up to then is here and can still be read."

    nonisolated static var root: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inspections", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func folder(_ id: UUID) -> URL {
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func subfolder(_ id: UUID, _ name: String) -> URL {
        let url = folder(id).appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func reportURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("report.json") }
    nonisolated static func videoURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("video.mov") }
    /// Where the camera was through the video, when it came from a scan. Lets bubbles follow the picture.
    nonisolated static func trackURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("track.json") }

    nonisolated static func track(_ id: UUID) -> WalkTrack? {
        guard let data = try? Data(contentsOf: trackURL(id)) else { return nil }
        return try? JSONDecoder().decode(WalkTrack.self, from: data)
    }
    nonisolated static func photoURL(_ id: UUID, _ fileName: String) -> URL { subfolder(id, "photos").appendingPathComponent(fileName) }
    nonisolated static func frameURL(_ id: UUID, _ index: Int) -> URL { subfolder(id, "frames").appendingPathComponent("frame-\(index).jpg") }
    nonisolated static func signatureURL(_ id: UUID, _ fileName: String) -> URL { folder(id).appendingPathComponent(fileName) }
    /// Files brought in for reference, such as an ingoing report made elsewhere.
    nonisolated static func referenceURL(_ id: UUID, _ fileName: String) -> URL { subfolder(id, "reference").appendingPathComponent(fileName) }
    /// A stretch of filming after the first, before it is joined onto the video.
    nonisolated static func clipURL(_ id: UUID, _ n: Int) -> URL { folder(id).appendingPathComponent("clip-\(n).mov") }
    /// Where the video came from (uploaded from the library, and when it was filmed); absent for one filmed in the app.
    nonisolated static func videoSourceURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("video-source.json") }

    nonisolated static func videoSource(_ id: UUID) -> VideoSource? {
        guard let data = try? Data(contentsOf: videoSourceURL(id)) else { return nil }
        return try? JSONDecoder().decode(VideoSource.self, from: data)
    }

    /// Keeps each clip's clock beside the video once it has more than one, so stills are stamped with
    /// when their own clip was filmed.
    nonisolated static func recordClips(of report: ConditionReport) {
        let list = report.clips
        // Filmed in the app in one go: its start is kept too, so each photo is stamped with the moment
        // it was filmed, not when the video was read.
        if list.count == 1, videoSource(report.id) == nil, let first = list.first {
            saveVideoSource(VideoSource(uploaded: false, filmedAt: ClipTimeline.startDate(first)), for: report.id)
            return
        }
        guard list.count > 1 else { return }
        var source = videoSource(report.id) ?? VideoSource(uploaded: false, filmedAt: list.first.map(ClipTimeline.startDate))
        source.clips = list
        saveVideoSource(source, for: report.id)
    }

    nonisolated static func saveVideoSource(_ source: VideoSource, for id: UUID) {
        guard let data = try? JSONEncoder().encode(source) else { return }
        try? data.write(to: videoSourceURL(id), options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        var found: [ConditionReport] = []
        for dir in dirs {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("report.json")),
                  let report = try? Self.decoder.decode(ConditionReport.self, from: data) else { continue }
            found.append(report)
        }
        reports = found.sorted { $0.updatedAt > $1.updatedAt }
    }

    func report(_ id: UUID) -> ConditionReport? { reports.first { $0.id == id } }

    func save(_ report: ConditionReport) {
        var r = report
        // An outgoing or periodic report keeps a copy of the ingoing appliance register to compare with,
        // with its photos copied in, so the comparison stands on its own once finalised.
        r.refreshApplianceBaseline(among: reports)
        if !r.isLocked, let base = r.applianceBaseline, base.reportID != r.id { copyPhotos(of: base, into: r.id) }
        r.updatedAt = Date()
        guard let data = try? Self.encoder.encode(r) else { return }
        try? data.write(to: Self.reportURL(r.id), options: .atomic)
        if let i = reports.firstIndex(where: { $0.id == r.id }) {
            reports[i] = r
        } else {
            reports.insert(r, at: 0)
        }
        // Copied to the backup folder a short while after the last change (ReportBackup.swift).
        BackupCenter.shared.reportChanged(r.id)
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(id.uuidString, isDirectory: true))
        reports.removeAll { $0.id == id }
        InspectionReminder.cancel(id)
    }

    /// A copy of a report, with its video and photos, that can be edited again.
    func duplicate(_ report: ConditionReport) -> ConditionReport {
        let copy = report.editableCopy()
        let from = Self.root.appendingPathComponent(report.id.uuidString, isDirectory: true)
        let to = Self.root.appendingPathComponent(copy.id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.copyItem(at: from, to: to)
        save(copy)
        return copy
    }

    /// The ingoing register's photos, into a later report's photos folder (same file names).
    private func copyPhotos(of base: ApplianceBaseline, into id: UUID) {
        let files = base.records.flatMap { [$0.photo, $0.platePhoto].compactMap { $0?.fileName } }
        for name in files {
            let to = Self.photoURL(id, name)
            guard !FileManager.default.fileExists(atPath: to.path) else { continue }
            try? FileManager.default.copyItem(at: Self.photoURL(base.reportID, name), to: to)
        }
    }

    /// The most recent ingoing report for this address, to compare an outgoing inspection with.
    /// "14 Short Street, Waterloo NSW 2017" and "14 short st waterloo" are the same place. With
    /// `exactOnly` off, an address that is probably the same (same numbers, most words shared) is
    /// offered too, for the user to confirm: a different unit number never matches.
    func ingoing(for address: String, exactOnly: Bool = true) -> ConditionReport? {
        let candidates = reports.filter { $0.kind == .ingoing }
            .map { (report: $0, likeness: ConditionReport.addressLikeness($0.address, address)) }
            .filter { $0.likeness >= (exactOnly ? 1 : 0.6) }
        return candidates.max { a, b in
            a.likeness != b.likeness ? a.likeness < b.likeness : a.report.createdAt < b.report.createdAt
        }?.report
    }

    /// Reports for the list: newest first, narrowed by what was typed, grouped by address.
    func grouped(matching search: String) -> [ReportGroup] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        let shown = reports.filter { r in
            let hay = (r.address + " " + r.kind.title).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }.sorted { $0.updatedAt > $1.updatedAt }
        var order: [String] = []
        var groups: [String: [ConditionReport]] = [:]
        var titles: [String: String] = [:]
        for r in shown {
            let key = r.address.isEmpty ? r.id.uuidString : ConditionReport.addressKey(r.address)
            if groups[key] == nil {
                order.append(key)
                titles[key] = r.address
            }
            groups[key, default: []].append(r)
        }
        return order.map { ReportGroup(id: $0, address: titles[$0] ?? "", reports: groups[$0] ?? []) }
    }

    /// Starts a report. An outgoing one carries over what was recorded at the start, with its photos.
    func newReport(kind: InspectionKind, address: String, comparing ingoing: ConditionReport?) -> ConditionReport {
        guard kind == .outgoing, let ingoing else {
            // The property type chosen before filming decides which form is used.
            return PropertyType.remembered == .commercial
                ? ConditionReport.commercialReport(kind: kind, address: address)
                : ConditionReport(kind: kind, address: address)
        }
        var r = ConditionReport.outgoing(from: ingoing)
        r.address = address
        let from = Self.subfolder(ingoing.id, "photos"), to = Self.subfolder(r.id, "photos")
        for file in (try? FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.copyItem(at: file, to: to.appendingPathComponent(file.lastPathComponent))
        }
        for name in [ingoing.startAgent.fileName, ingoing.startTenant.fileName, ingoing.promiseSignature.fileName].compactMap({ $0 }) {
            try? FileManager.default.copyItem(at: Self.signatureURL(ingoing.id, name), to: Self.signatureURL(r.id, name))
        }
        // An ingoing read from a PDF: the original PDF travels with the outgoing report too.
        if let source = ingoing.startFromPDF { copyOriginalPDF(source, from: ingoing.id, to: r.id) }
        return r
    }

    /// The ingoing report's original PDF, into another report's "reference" folder (same name).
    nonisolated func copyOriginalPDF(_ source: PDFBaselineSource, from: UUID, to: UUID) {
        let target = Self.referenceURL(to, source.fileName)
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        try? FileManager.default.copyItem(at: Self.referenceURL(from, source.fileName), to: target)
    }

    nonisolated static func image(_ id: UUID, _ photo: ReportPhoto) -> UIImage? {
        UIImage(contentsOfFile: photoURL(id, photo.fileName).path)
    }

    /// Saves a picture into the report's photos and returns its record.
    nonisolated static func addPhoto(_ image: UIImage, to id: UUID, time: Double?, phase: ReportPhase, caption: String = "",
                                     location: (latitude: Double, longitude: Double)? = nil) -> ReportPhoto? {
        // The date and time go into the file itself as well as onto the report; so does the place, when asked for.
        // A still from an uploaded video is stamped with when that moment was filmed, not when it was read.
        var now = Date()
        // A video in more than one clip: by the clock of the clip the moment is in.
        let source = time == nil ? nil : videoSource(id)
        if let t = time, let when = source?.date(at: t) { now = when }
        guard let data = ReportPhotoTools.jpeg(image, taken: now, location: location) else { return nil }
        let name = "\(UUID().uuidString).jpg"
        do { try data.write(to: photoURL(id, name), options: .atomic) } catch { return nil }
        var photo = ReportPhoto(fileName: name, time: time, phase: phase, caption: caption)
        photo.takenAt = now
        if VideoUpload.dayOnly(source) { photo.dayOnly = true }
        photo.latitude = location?.latitude
        photo.longitude = location?.longitude
        return photo
    }
}

/// The reports for one address, newest first.
struct ReportGroup: Identifiable {
    var id: String
    var address: String
    var reports: [ConditionReport]
}

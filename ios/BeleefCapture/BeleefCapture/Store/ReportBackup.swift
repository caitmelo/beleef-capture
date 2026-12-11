import Foundation
import Network
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Automatic backup of every scan and report to a folder the user picks once in Settings (their
/// iCloud Drive or Google Drive folder in Files), so a lost or broken phone loses nothing. No server
/// and no iCloud entitlement: the folder is kept with a security-scoped bookmark, and the Files
/// provider (iCloud Drive, Google Drive, OneDrive…) uploads what is copied in.
///
///     <folder>/14 Short St Waterloo 3F2A9C.beleefscan              a home's scan (as Share › Scan file, no video)
///     <folder>/14 Short St Waterloo - Ingoing 9B1C22.beleefreport   a report with its photos, signatures and PDFs (no video)
///
/// A copy is made a short while after each change, over Wi-Fi unless the user allowed mobile data.
/// Nothing ever waits on it; a failure is one quiet line in Settings.
@MainActor
final class BackupCenter: ObservableObject {
    static let shared = BackupCenter()

    @Published private(set) var folderName: String?
    @Published private(set) var lastBackup: Date?
    @Published private(set) var problem: String?
    @Published private(set) var running = false
    @Published var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: Keys.wifiOnly) }
    }

    private enum Keys {
        static let bookmark = "backup.bookmark"
        static let folderName = "backup.folderName"
        static let last = "backup.last"
        static let wifiOnly = "backup.wifiOnly"
        static let copied = "backup.copied"
        static let restored = "backup.restoredTags"
    }

    /// How long after the last change a copy is made, so an editing session makes one copy.
    private static let quiet: UInt64 = 30
    private let monitor = NWPathMonitor()
    private var online = true
    private var onWiFi = false
    private var waiting: Task<Void, Never>?
    /// Reports and homes changed since their last copy: id → when.
    private var dueReports: [UUID: Date] = [:]
    private var dueScans: [UUID: (name: String, at: Date)] = [:]
    private nonisolated static let queue = DispatchQueue(label: "beleef.backup", qos: .utility)

    private init() {
        let d = UserDefaults.standard
        wifiOnly = d.object(forKey: Keys.wifiOnly) as? Bool ?? true
        folderName = d.string(forKey: Keys.folderName)
        lastBackup = d.object(forKey: Keys.last) as? Date
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in self?.network(online: ok, wifi: wifi) }
        }
        monitor.start(queue: DispatchQueue(label: "beleef.backup.path"))
    }

    var hasFolder: Bool { UserDefaults.standard.data(forKey: Keys.bookmark) != nil }

    var statusLine: String { BackupPlanner.lastText(lastBackup) }

    private func network(online: Bool, wifi: Bool) {
        let could = mayRun
        self.online = online
        onWiFi = wifi
        if !could, mayRun, !dueReports.isEmpty || !dueScans.isEmpty { start(after: 2) }
    }

    private var mayRun: Bool { BackupPlanner.mayRun(online: online, onWiFi: onWiFi, wifiOnly: wifiOnly) }

    // MARK: The folder

    /// The folder the user picked. Keeps a bookmark so it can be reached again after the app restarts.
    func choose(_ url: URL, reports: [ConditionReport], homes: [(id: UUID, name: String)]) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            problem = "That folder can't be used for backups. Choose another one."
            return
        }
        UserDefaults.standard.set(data, forKey: Keys.bookmark)
        UserDefaults.standard.set(url.lastPathComponent, forKey: Keys.folderName)
        // A new folder starts empty: everything is copied again.
        UserDefaults.standard.removeObject(forKey: Keys.copied)
        folderName = url.lastPathComponent
        problem = nil
        backUpEverything(reports: reports, homes: homes)
    }

    func forget() {
        for key in [Keys.bookmark, Keys.folderName, Keys.copied, Keys.last] { UserDefaults.standard.removeObject(forKey: key) }
        folderName = nil
        lastBackup = nil
        problem = nil
        dueReports = [:]
        dueScans = [:]
    }

    /// The picked folder, or nil when none was picked or it can no longer be found.
    nonisolated static func resolveFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: Keys.bookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: Keys.bookmark)
        }
        return url
    }

    // MARK: Changes

    /// A report was saved. It is copied a short while after the last change.
    func reportChanged(_ id: UUID) {
        guard hasFolder else { return }
        dueReports[id] = Date()
        start(after: Self.quiet)
    }

    /// A home's scan was made or edited.
    func scanChanged(_ id: UUID, name: String) {
        guard hasFolder else { return }
        dueScans[id] = (name, Date())
        start(after: Self.quiet)
    }

    /// Everything on the phone that changed since its last copy (all of it, the first time).
    func backUpEverything(reports: [ConditionReport], homes: [(id: UUID, name: String)]) {
        guard hasFolder else { return }
        let copied = Self.copiedTimes()
        var changed: [UUID: Date] = [:]
        for r in reports { changed[r.id] = r.updatedAt }
        for id in BackupPlanner.due(changed: changed, copied: copied) { dueReports[id] = changed[id] }
        for home in homes where copied[home.id] == nil { dueScans[home.id] = (home.name, Date()) }
        start(after: 0)
    }

    /// Copies now, whatever the connection ("Back up now").
    func backUpNow(reports: [ConditionReport], homes: [(id: UUID, name: String)]) {
        guard hasFolder else { return }
        for r in reports { dueReports[r.id] = r.updatedAt }
        for home in homes { dueScans[home.id] = (home.name, Date()) }
        run(force: true)
    }

    private func start(after seconds: UInt64) {
        waiting?.cancel()
        waiting = Task { @MainActor in
            if seconds > 0 { try? await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            guard !Task.isCancelled else { return }
            self.run(force: false)
        }
    }

    private func run(force: Bool) {
        guard !running, force || mayRun else { return }
        let reports = dueReports, scans = dueScans
        guard !reports.isEmpty || !scans.isEmpty else { return }
        dueReports = [:]
        dueScans = [:]
        running = true
        Self.queue.async {
            let result = Self.copy(reports: reports.map(\.key), scans: scans.map { ($0.key, $0.value.name) })
            Task { @MainActor in
                self.running = false
                Self.markCopied(result.copied)
                if result.failed.isEmpty {
                    self.problem = nil
                    self.lastBackup = Date()
                    UserDefaults.standard.set(self.lastBackup, forKey: Keys.last)
                } else {
                    // Tried again at the next change, or the next time the connection comes back.
                    for id in result.failed {
                        if let r = reports[id] { self.dueReports[id] = r }
                        if let s = scans[id] { self.dueScans[id] = s }
                    }
                    self.problem = result.folderMissing
                        ? "Backup folder can't be reached. Choose it again."
                        : "Some items weren't backed up. Trying again later."
                }
            }
        }
    }

    // MARK: Copying (off the main thread)

    nonisolated private static func copiedTimes() -> [UUID: Date] {
        let raw = UserDefaults.standard.dictionary(forKey: Keys.copied) as? [String: Double] ?? [:]
        var out: [UUID: Date] = [:]
        for (k, v) in raw { if let id = UUID(uuidString: k) { out[id] = Date(timeIntervalSince1970: v) } }
        return out
    }

    private static func markCopied(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        var raw = UserDefaults.standard.dictionary(forKey: Keys.copied) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        for id in ids { raw[id.uuidString] = now }
        UserDefaults.standard.set(raw, forKey: Keys.copied)
    }

    nonisolated private static func copy(reports: [UUID], scans: [(UUID, String)]) -> (copied: [UUID], failed: [UUID], folderMissing: Bool) {
        let all = reports + scans.map(\.0)
        guard let folder = resolveFolder() else { return ([], all, true) }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: folder.path) else { return ([], all, true) }
        var copied: [UUID] = [], failed: [UUID] = []
        for id in reports {
            autoreleasepool {
                if writeReport(id, into: folder) { copied.append(id) } else { failed.append(id) }
            }
        }
        for (id, name) in scans {
            autoreleasepool {
                if writeScan(id, name: name, into: folder) { copied.append(id) } else { failed.append(id) }
            }
        }
        return (copied, failed, false)
    }

    /// Puts `made` into the folder as `fileName`, replacing the copy that was there. Removes `made`.
    nonisolated private static func place(_ made: URL, as fileName: String, in folder: URL) -> Bool {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: made) }
        let dest = folder.appendingPathComponent(fileName)
        var ok = false
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: dest, options: .forReplacing, error: &error) { url in
            try? fm.removeItem(at: url)
            ok = (try? fm.copyItem(at: made, to: url)) != nil
        }
        return ok && error == nil
    }

    nonisolated private static func reportTitle(_ id: UUID) -> (title: String, report: ConditionReport?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: InspectionStore.reportURL(id)),
              let r = try? decoder.decode(ConditionReport.self, from: data) else { return ("Report", nil) }
        return (BackupNaming.reportTitle(address: r.address, kindTitle: r.kind.title), r)
    }

    nonisolated private static func writeReport(_ id: UUID, into folder: URL) -> Bool {
        let source = InspectionStore.root.appendingPathComponent(id.uuidString, isDirectory: true)
        // Deleted since it changed: nothing to copy, and the old copy stays in the folder.
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("report.json").path) else { return true }
        let (title, report) = reportTitle(id)
        let files = ScanPackage.files(in: source, includeVideo: false)
            .filter(BeleefArchive.includes)
            .map { (name: $0, url: source.appendingPathComponent($0)) }
        let manifest = BeleefArchive.Manifest(reportID: id, address: report?.address ?? "", kind: report?.kind.rawValue ?? "",
                                              savedAt: Date())
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(id.uuidString).beleefreport")
        guard (try? BeleefArchive.write(manifest: manifest, files: files, to: made)) != nil else { return false }
        return place(made, as: BackupNaming.fileName(title: title, id: id, kind: .report), in: folder)
    }

    nonisolated private static func writeScan(_ id: UUID, name: String, into folder: URL) -> Bool {
        // Only homes made from a scan have a scan file to keep.
        guard FileManager.default.fileExists(atPath: ProjectStore.scanURL(id).path) else { return true }
        guard let made = try? ScanPackage.write(folder: ProjectStore.folder(id), fileName: "backup-" + id.uuidString, includeVideo: false) else {
            return false
        }
        return place(made, as: BackupNaming.fileName(title: name, id: id, kind: .scan), in: folder)
    }

    // MARK: Restore

    /// Brings back every report and home in the folder that isn't on this phone. Returns how many came back,
    /// or nil when the folder couldn't be read.
    func restore(inspections: InspectionStore, projects: ProjectStore) async -> Int? {
        guard let folder = Self.resolveFolder() else { return nil }
        let existing = inspections.reports.map(\.id) + projects.projects.map(\.id)
        let skip = Set(UserDefaults.standard.stringArray(forKey: Keys.restored) ?? [])
        // Reading and unpacking happen off the main thread; scans are built by the store afterwards.
        let found: (reports: [String], scans: [URL])? = await withCheckedContinuation { done in
            Self.queue.async { done.resume(returning: Self.unpackAll(folder: folder, existing: existing, skip: skip)) }
        }
        guard let found else { return nil }
        var count = found.reports.count
        var tags = skip.union(found.reports)
        for url in found.scans {
            if projects.importScan(at: url) != nil {
                count += 1
                if let tag = BackupNaming.idTag(url.lastPathComponent) { tags.insert(tag) }
            }
            try? FileManager.default.removeItem(at: url)
        }
        UserDefaults.standard.set(Array(tags), forKey: Keys.restored)
        inspections.reload()
        return count
    }

    /// Unpacks the reports straight into the inspections folder (their ids kept) and copies the scan
    /// files out to the temporary folder. Returns the tags of the reports brought back, and the scans.
    nonisolated private static func unpackAll(folder: URL, existing: [UUID], skip: Set<String>) -> (reports: [String], scans: [URL])? {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var names: [String] = []
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [], error: &error) { url in
            names = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        }
        guard error == nil else { return nil }
        var reports: [String] = [], scans: [URL] = []
        for name in BackupPlanner.toRestore(files: names, existing: existing, skipTags: skip) {
            let file = folder.appendingPathComponent(name)
            autoreleasepool {
                NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: nil) { url in
                    switch BackupNaming.kind(of: name) {
                    case .report?:
                        if unpackReport(url, existing: existing), let tag = BackupNaming.idTag(name) { reports.append(tag) }
                    case .scan?:
                        let temp = fm.temporaryDirectory.appendingPathComponent(name)
                        try? fm.removeItem(at: temp)
                        if (try? fm.copyItem(at: url, to: temp)) != nil { scans.append(temp) }
                    case nil:
                        break
                    }
                }
            }
        }
        return (reports, scans)
    }

    nonisolated private static func unpackReport(_ url: URL, existing: [UUID]) -> Bool {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        // Unpacked into a folder of its own first, then moved in whole, so a damaged file leaves nothing behind.
        let temp = fm.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: temp) }
        var wrote = true
        let manifest = BeleefArchive.read(data) { name, contents in
            let target = temp.appendingPathComponent(name)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? contents.write(to: target, options: .atomic)) == nil { wrote = false }
        }
        guard let manifest, wrote, !existing.contains(manifest.reportID),
              fm.fileExists(atPath: temp.appendingPathComponent("report.json").path) else { return false }
        let target = InspectionStore.root.appendingPathComponent(manifest.reportID.uuidString, isDirectory: true)
        guard !fm.fileExists(atPath: target.appendingPathComponent("report.json").path) else { return false }
        try? fm.removeItem(at: target)
        return (try? fm.moveItem(at: temp, to: target)) != nil
    }
}

/// The Files folder picker, for choosing where backups go.
struct BackupFolderPicker: UIViewControllerRepresentable {
    var picked: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(picked: picked) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        init(picked: @escaping (URL) -> Void) { self.picked = picked }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { picked(url) }
        }
    }
}

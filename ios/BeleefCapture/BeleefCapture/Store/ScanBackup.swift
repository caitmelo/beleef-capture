import Foundation

/// A copy of each home's `.beleefscan` file (without video), kept outside the app so a lost or
/// replaced phone, or a deleted app, never loses a scan. Written after each scan and after each
/// editing session (a short while after the last change).
///
/// Where it goes: iCloud Drive › Beleef › Beleef Scans when the app has an iCloud container
/// (the iCloud Documents capability on its App ID). Without one, Files › On My iPhone › Beleef ›
/// Beleef Scans, which needs "Supports Document Browser" / file sharing in Info.plist.
@MainActor
enum ScanBackup {
    enum Place: String {
        case iCloud
        case onDevice

        var text: String {
            switch self {
            case .iCloud: return "iCloud Drive › Beleef › Beleef Scans"
            case .onDevice: return "Files › On My iPhone › Beleef › Beleef Scans"
            }
        }
    }

    private static let placeKey = "beleef.backupPlace"
    private static let quiet: TimeInterval = 20
    private nonisolated static let queue = DispatchQueue(label: "scan.backup", qos: .utility)
    private static var pending: [UUID: Task<Void, Never>] = [:]

    /// Where the last copy went, for Settings.
    static var lastPlace: Place? {
        UserDefaults.standard.string(forKey: placeKey).flatMap(Place.init(rawValue:))
    }

    /// Backs the home up once it has been left alone for a little while, so an editing session
    /// makes one copy at its end rather than one for every change.
    static func schedule(_ id: UUID, name: String) {
        // Also to the backup folder picked in Settings, when there is one (ReportBackup.swift).
        BackupCenter.shared.scanChanged(id, name: name)
        pending[id]?.cancel()
        pending[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(quiet * 1_000_000_000))
            guard !Task.isCancelled else { return }
            backUpNow(id, name: name)
        }
    }

    /// Backs the home up now (after a scan).
    static func backUpNow(_ id: UUID, name: String) {
        BackupCenter.shared.scanChanged(id, name: name)
        pending[id] = nil
        queue.async { write(id, name: name) }
    }

    /// The folder for the copies, and which place it is. Not on the main thread: finding the
    /// iCloud container can take a moment.
    nonisolated static func folder() -> (url: URL, place: Place)? {
        let fm = FileManager.default
        if let container = fm.url(forUbiquityContainerIdentifier: nil) {
            let dir = container.appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Beleef Scans", isDirectory: true)
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil { return (dir, .iCloud) }
        }
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let dir = docs.appendingPathComponent("Beleef Scans", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        return (dir, .onDevice)
    }

    nonisolated private static func write(_ id: UUID, name: String) {
        let fm = FileManager.default
        // Only homes made from a scan have a scan file to keep.
        guard fm.fileExists(atPath: ProjectStore.scanURL(id).path), let target = folder() else { return }
        guard let made = try? ScanPackage.write(folder: ProjectStore.folder(id), fileName: "backup-" + id.uuidString, includeVideo: false) else { return }
        defer { try? fm.removeItem(at: made) }
        let base = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // The address, plus a short tag so two homes with one address never overwrite each other.
        let file = (base.isEmpty ? "Scan" : base) + " " + String(id.uuidString.prefix(6)) + ".beleefscan"
        let dest = target.url.appendingPathComponent(file)
        var ok = false
        NSFileCoordinator().coordinate(writingItemAt: dest, options: .forReplacing, error: nil) { url in
            try? fm.removeItem(at: url)
            ok = (try? fm.copyItem(at: made, to: url)) != nil
        }
        guard ok else { return }
        UserDefaults.standard.set(target.place.rawValue, forKey: placeKey)
    }
}

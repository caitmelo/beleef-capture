import Foundation

// Nothing a plan is built from is ever lost. Before any automatic change (a rebuild, the AI check, a big
// edit) the plan is kept as a dated copy beside it, in `plan-backups`. On every launch, a level that has
// been left as little more than a line is put back from the best of those copies (or from the AI check's
// "before" copy), or, with none, rebuilt from the home's scan file. A home that lost its scan video gets
// it back from the home it was rebuilt from.
//
//     Documents/Homes/<id>/project.json        the plan
//     Documents/Homes/<id>/plan-backups/       dated copies of the plan
//     Documents/Homes/<id>/ai-before.json      the plan just before the AI check's fixes
//     Documents/Homes/<id>/scan.json           the raw scan, never changed
//     Documents/Homes/<id>/frames.json         the camera track
//     Documents/Homes/<id>/video.mov           the scan video

extension ProjectStore {
    static func backupsFolder(_ id: UUID) -> URL {
        let url = folder(id).appendingPathComponent("plan-backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// Copies the plan file as it is on disk into the backups, then keeps only the newest few and the largest few.
    static func backupFile(_ id: UUID, reason: String) {
        let fm = FileManager.default
        let source = projectURL(id)
        guard fm.fileExists(atPath: source.path) else { return }
        let target = backupsFolder(id).appendingPathComponent("\(stamp())-\(reason).json")
        try? fm.removeItem(at: target)
        try? fm.copyItem(at: source, to: target)
        prune(id)
    }

    /// Saves this plan, as it is in memory, as a dated copy.
    static func writeBackup(_ project: Project, reason: String) {
        guard let data = try? encoder.encode(project) else { return }
        let target = backupsFolder(project.id).appendingPathComponent("\(stamp())-\(reason).json")
        try? data.write(to: target, options: .atomic)
        prune(project.id)
    }

    private static func prune(_ id: UUID) {
        let fm = FileManager.default
        let dir = backupsFolder(id)
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        let files = urls.filter { $0.pathExtension == "json" }
        guard files.count > 16 else { return }
        let newest = Set(files.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(6))
        let size: (URL) -> Int = { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        let largest = Set(files.sorted { size($0) > size($1) }.prefix(8))
        for url in files where !newest.contains(url) && !largest.contains(url) { try? fm.removeItem(at: url) }
    }

    /// Every saved version of this plan that can be read: the dated copies and the AI check's "before" copy.
    static func backupCandidates(_ id: UUID) -> [Project] {
        let fm = FileManager.default
        var urls = ((try? fm.contentsOfDirectory(at: backupsFolder(id), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        urls.append(PlanAICheck.beforeURL(id))
        return urls.compactMap { (url: URL) -> Project? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Project.self, from: data)
        }
    }

    /// Puts back any level that has been left as little more than a line. Returns plain lines for the home screen.
    func recoverEmptiedPlans() -> [String] {
        var notes: [String] = []
        for original in projects where original.sample == nil {
            var project = original
            var changed = false
            var rebuilt: Project?
            var tried = false
            var candidates: [Project]?
            for fi in project.floors.indices {
                let floor = project.floors[fi]
                guard PlanGate.isWiped(floor) else { continue }
                // Once per level: if it is wiped again on purpose, it stays that way.
                let key = "beleef.recovered.\(original.id.uuidString).\(floor.id.uuidString)"
                guard !UserDefaults.standard.bool(forKey: key) else { continue }
                var best: Floor?
                if candidates == nil { candidates = Self.backupCandidates(original.id) }
                for c in candidates ?? [] {
                    guard let f = c.floors.first(where: { $0.id == floor.id }), !PlanGate.isWiped(f), f.drawnWallLength >= 10 else { continue }
                    if best == nil || f.drawnWallLength > best!.drawnWallLength { best = f }
                }
                var how = "from a saved copy"
                if best == nil, hasScan(original.id) {
                    if !tried { tried = true; rebuilt = rebuildFromScan(original.id, apply: false) }
                    if let r = rebuilt, r.floors.indices.contains(fi), !PlanGate.isWiped(r.floors[fi]), r.floors[fi].drawnWallLength >= 10 {
                        var f = r.floors[fi]
                        f.id = floor.id
                        best = f
                        how = "rebuilt from the original scan"
                    }
                }
                guard let best else {
                    notes.append("\(original.addressLine1) · \(floor.name) is nearly empty and couldn't be restored automatically. The scan is safe: open the plan and choose Rebuild plan.")
                    continue
                }
                project.floors[fi] = best
                UserDefaults.standard.set(true, forKey: key)
                changed = true
                notes.append("Restored \(floor.name) of \(original.addressLine1) \(how).")
            }
            if changed {
                // The emptied plan is kept too, before it is replaced.
                Self.backupFile(original.id, reason: "emptied")
                project.aiCheck = .pending
                save(project)
            }
        }
        return notes
    }

    /// The name a home had before it was rebuilt or copied.
    private static func baseName(_ line: String) -> String {
        var s = line
        for suffix in [" (rebuilt)", " (copy)", " (imported)"] { s = s.replacingOccurrences(of: suffix, with: "") }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// A home that has no scan video but was rebuilt from (or is the source of) one that has gets it back.
    func recoverVideos() -> [String] {
        var notes: [String] = []
        let fm = FileManager.default
        for project in projects where project.sample == nil && !Self.hasVideo(project.id) && hasScan(project.id) {
            let name = Self.baseName(project.addressLine1)
            guard !name.isEmpty,
                  let source = projects.first(where: { $0.id != project.id && Self.hasVideo($0.id) && Self.baseName($0.addressLine1) == name })
            else { continue }
            for file in ["video.mov", "frames.json"] {
                let from = Self.folder(source.id).appendingPathComponent(file)
                let to = Self.folder(project.id).appendingPathComponent(file)
                guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
                if (try? fm.linkItem(at: from, to: to)) == nil { try? fm.copyItem(at: from, to: to) }
            }
            if Self.hasVideo(project.id) { notes.append("Found the scan video for \(project.addressLine1) again.") }
        }
        return notes
    }

    /// Everything the launch does to look after the plans, in order. Says plainly what it did.
    func recoverOnLaunch() {
        let notes = recoverEmptiedPlans() + recoverVideos()
        if !notes.isEmpty { recoveryNotes = notes }
    }
}

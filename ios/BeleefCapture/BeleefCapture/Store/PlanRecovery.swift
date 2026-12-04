import Foundation

// Nothing a plan is built from is ever lost. Before any automatic change (a rebuild, the AI check, a big
// edit) the plan is kept as a dated copy beside it, in `plan-backups`. On every launch, a level that has
// been left as little more than a line is put back by itself: from the best saved copy, from another copy
// of the same home, or rebuilt from the home's scan file (the full pipeline first, then gentler builds).
// What happened is written to `recovery-log.txt` in the home's folder and shown once, one line per home.
//
//     Documents/Homes/<id>/project.json        the plan
//     Documents/Homes/<id>/plan-backups/       dated copies of the plan
//     Documents/Homes/<id>/ai-before.json      the plan just before the AI check's fixes
//     Documents/Homes/<id>/scan.json           the raw scan, never changed
//     Documents/Homes/<id>/frames.json         the camera track
//     Documents/Homes/<id>/video.mov           the scan video
//     Documents/Homes-merged/<id>/             broken copies folded into their home (kept, not deleted)

/// One line on the home screen about what launch recovery did for a home.
struct RecoveryNotice: Identifiable, Equatable, Codable {
    var id: String
    var home: UUID
    var text: String
}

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

    /// The name a home had before it was rebuilt or copied.
    static func baseName(_ line: String) -> String {
        var s = line
        for suffix in [" (rebuilt)", " (copy)", " (imported)"] { s = s.replacingOccurrences(of: suffix, with: "") }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func isBroken(_ p: Project) -> Bool {
        p.floors.isEmpty || p.floors.contains(where: { PlanGate.isWiped($0) })
    }

    private static func log(_ id: UUID, _ lines: [String]) {
        let url = folder(id).appendingPathComponent("recovery-log.txt")
        let text = "\(stamp()) build \(ScanPackage.appBuild)\n" + lines.map { "  " + $0 }.joined(separator: "\n") + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    /// Puts back every level that has been left as little more than a line. Returns one plain line per home.
    func recoverEmptiedPlans() -> [RecoveryNotice] {
        var notices: [RecoveryNotice] = []
        for original in projects where original.sample == nil && Self.isBroken(original) {
            var project = original
            var restored: [String] = []
            var failed: [String] = []
            var lines: [String] = []
            var candidates: [Project]?
            var rebuilds: [[Floor]]?
            var scanReason: String?

            // A home with no levels at all takes the levels its scan gives.
            if project.floors.isEmpty, let full = rebuildFromScan(original.id, apply: false), full.floors.contains(where: { PlanRescue.usable($0) }) {
                project.floors = full.floors
                restored.append("the plan")
                lines.append("no levels: rebuilt all \(full.floors.count) from the scan")
            }
            for fi in project.floors.indices where PlanGate.isWiped(project.floors[fi]) {
                let floor = project.floors[fi]
                var best: Floor?
                var how = ""
                // 1. A saved copy of this plan, or another copy of the same home that is still good.
                if candidates == nil {
                    let base = Self.baseName(original.addressLine1)
                    candidates = Self.backupCandidates(original.id)
                        + projects.filter { $0.id != original.id && !base.isEmpty && Self.baseName($0.addressLine1) == base }
                }
                for c in candidates ?? [] {
                    guard let f = PlanRescue.match(floor, index: fi, in: c.floors), PlanRescue.usable(f) else { continue }
                    if best == nil || f.drawnWallLength > best!.drawnWallLength { best = f; how = "from a saved copy" }
                }
                // 2. The scan file: the full pipeline first, then the gentler builds.
                if best == nil {
                    if rebuilds == nil {
                        rebuilds = []
                        if !hasScan(original.id) {
                            scanReason = "no scan file was saved for this home"
                        } else if let data = try? Data(contentsOf: Self.scanURL(original.id)) {
                            if let scan = ScanParser.parse(data) {
                                let walls = PlanRescue.wallCounts(scan)
                                lines.append("scan.json \(data.count) bytes, walls per level \(walls)")
                                if let full = rebuildFromScan(original.id, apply: false) { rebuilds?.append(full.floors) }
                                rebuilds?.append(contentsOf: PlanRescue.rawBuilds(scan))
                                if walls.reduce(0, +) < 3 { scanReason = "the scan file has almost no walls in it" }
                            } else {
                                scanReason = "the scan file couldn't be read"
                                lines.append("scan.json \(data.count) bytes, did not parse")
                            }
                        } else {
                            scanReason = "the scan file couldn't be opened"
                        }
                    }
                    for (n, build) in (rebuilds ?? []).enumerated() {
                        let f = PlanRescue.match(floor, index: fi, in: build)
                        var what = "no such level"
                        if let f { what = "\(Int(f.drawnWallLength)) m wall, \(f.rooms.count) rooms" }
                        lines.append("rebuild \(n): " + what)
                        guard best == nil, let f, PlanRescue.usable(f) else { continue }
                        best = f
                        how = "rebuilt from the scan"
                    }
                    if best == nil, scanReason == nil { scanReason = "rebuilding from the scan also came out empty" }
                }
                guard var good = best else {
                    failed.append(floor.name)
                    lines.append("\(floor.name): not restored (\(scanReason ?? "no good copy"))")
                    continue
                }
                good.id = floor.id
                good.name = floor.name
                project.floors[fi] = good
                restored.append(floor.name)
                lines.append("\(floor.name): restored \(how), \(Int(good.drawnWallLength)) m of wall")
            }
            if !restored.isEmpty {
                Self.backupFile(original.id, reason: "emptied")
                project.aiCheck = .pending
                save(project)
            }
            if !lines.isEmpty { Self.log(original.id, lines) }
            let name = original.addressLine1.isEmpty ? "A home" : original.addressLine1
            if failed.isEmpty, !restored.isEmpty {
                notices.append(RecoveryNotice(id: "\(original.id.uuidString)-restored", home: original.id,
                                              text: "\(name): \(restored.joined(separator: ", ")) restored."))
            } else if !failed.isEmpty {
                notices.append(RecoveryNotice(id: "\(original.id.uuidString)-failed", home: original.id,
                                              text: "\(name): \(failed.joined(separator: ", ")) couldn't be restored (\(scanReason ?? "no good copy")). Tap to open."))
            }
        }
        return notices
    }

    /// A home that has no scan video gets it back from another copy of the same home. No notice: it just works.
    func recoverVideos() {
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
        }
    }

    /// Copies of a home that are still broken, beside another copy of it, are folded away so there is one home,
    /// not a row of empty duplicates. They are moved, not deleted. Returns the homes kept, with how many were folded in.
    func mergeBrokenDuplicates() -> [UUID: Int] {
        var merged: [UUID: Int] = [:]
        let homes = projects.filter { $0.sample == nil }
        let groups = Dictionary(grouping: homes) { Self.baseName($0.addressLine1) }
        for (base, group) in groups where !base.isEmpty && group.count > 1 {
            let broken = group.filter { Self.isBroken($0) }
            guard !broken.isEmpty else { continue }
            // The home kept: a good one if there is one, else the original (not a "(rebuilt)" copy), else the oldest.
            let keep = group.first(where: { !Self.isBroken($0) })
                ?? group.filter { $0.addressLine1 == base }.min(by: { $0.createdAt < $1.createdAt })
                ?? group.min(by: { $0.createdAt < $1.createdAt })!
            // Only copies are folded away; an original home with edits of its own always stays.
            for p in broken where p.id != keep.id && p.addressLine1 != base {
                // Its video goes to the home kept first, if that has none.
                for file in ["video.mov", "frames.json"] {
                    let from = Self.folder(p.id).appendingPathComponent(file)
                    let to = Self.folder(keep.id).appendingPathComponent(file)
                    if FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) {
                        try? FileManager.default.copyItem(at: from, to: to)
                    }
                }
                if !hasScan(keep.id), hasScan(p.id) {
                    try? FileManager.default.copyItem(at: Self.scanURL(p.id), to: Self.scanURL(keep.id))
                }
                foldAway(p.id)
                merged[keep.id, default: 0] += 1
            }
        }
        return merged
    }

    private static let seenKey = "beleef.recovery.seen"
    private static let pendingKey = "beleef.recovery.pending"
    private static var ranThisLaunch = false

    /// Everything the launch does to look after the plans, in order. Each notice is posted once; it stays
    /// until dismissed and is never posted again.
    func recoverOnLaunch() {
        let defaults = UserDefaults.standard
        var pending = (defaults.data(forKey: Self.pendingKey)).flatMap { try? JSONDecoder().decode([RecoveryNotice].self, from: $0) } ?? []
        if !Self.ranThisLaunch {
            Self.ranThisLaunch = true
            recoverVideos()
            var notices = recoverEmptiedPlans()
            for (home, count) in mergeBrokenDuplicates() {
                let name = project(home)?.addressLine1 ?? "A home"
                notices.append(RecoveryNotice(id: "\(home.uuidString)-merged", home: home,
                                              text: "\(name): \(count) empty cop\(count == 1 ? "y" : "ies") merged into this home."))
            }
            var seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
            for n in notices where !seen.contains(n.id) {
                seen.insert(n.id)
                pending.removeAll { $0.home == n.home }
                pending.append(n)
            }
            defaults.set(Array(seen), forKey: Self.seenKey)
        }
        // Only homes still on the phone, one line each.
        var byHome: [UUID: RecoveryNotice] = [:]
        for n in pending where project(n.home) != nil { byHome[n.home] = n }
        pending = pending.filter { byHome[$0.home] == $0 }
        defaults.set(try? JSONEncoder().encode(pending), forKey: Self.pendingKey)
        recoveryNotes = pending
    }

    func dismissRecovery(_ id: String) {
        recoveryNotes.removeAll { $0.id == id }
        UserDefaults.standard.set(try? JSONEncoder().encode(recoveryNotes), forKey: Self.pendingKey)
    }
}

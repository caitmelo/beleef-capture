import AVFoundation
import SwiftUI
import UIKit

/// Makes a condition report from the video of a floor plan scan, so the home is only walked once.
enum ScanInspection {
    /// Longest the AI may spend filling a report from a scan's video.
    /// The report opens straight away and fills in the background with a progress ring, so a long
    /// walk-through may take its time: 10 minutes left rooms of a 7-minute video unread.
    static let reportTimeLimit: TimeInterval = 1500
    /// Right after filming the agent waits on the progress screen, so that reading stops sooner; any
    /// room left unread gets "Analyse the rest" on the report.
    static let waitingTimeLimit: TimeInterval = 600

    /// Stills from the scan's video, each with the room the camera stood in on the plan. That room is
    /// only a hint: reading the video sorts every still by what it shows (see `ScanSorting`).
    struct Extracted {
        var frames: [KeyFrame] = []
        var positions: [Int: Point2] = [:]
        var seconds: Double = 0
        var damage: [DamageNote] = []
    }

    @MainActor
    static func make(from project: Project, kind: InspectionKind, inspections: InspectionStore,
                     progress: ((Double, String) -> Void)? = nil) async -> ConditionReport? {
        guard ProjectStore.hasVideo(project.id) else { return nil }
        progress?(0, "Taking stills from the video…")
        let address = [project.addressLine1, project.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
        let ingoing = kind == .outgoing ? inspections.ingoing(for: address) : nil
        // An address typed a little differently is not paired silently: the report asks, once it is open.
        let near = kind == .outgoing && ingoing == nil ? inspections.ingoing(for: address, exactOnly: false) : nil
        var report = inspections.newReport(kind: kind, address: address, comparing: ingoing)
        if let near { report.editEdge { $0.suggestedPair = near.id } }
        // A commercial plan gets the commercial form, whatever was last chosen before filming.
        if project.isCommercial, ingoing == nil, !report.isCommercial {
            report = ConditionReport.commercialReport(kind: kind, address: address, id: report.id)
        } else if !project.isCommercial, ingoing == nil, report.isCommercial {
            report = ConditionReport(kind: kind, address: address, id: report.id)
        }
        // The permission to film was given before the scan this report is made from.
        report.consent = project.filmingConsent
        // A new residential report gets the property's layout: the one remembered for the address, or
        // the plan's own rooms, with the reference report's area names and rows.
        if ingoing == nil, !report.isCommercial {
            let kinds = project.floors.flatMap { $0.rooms.map(\.kind) }
            let layout = LayoutMemory.remembered(for: address) ?? PropertyLayout.from(roomKinds: kinds)
            if !layout.areas.isEmpty {
                report.applyLayout(layout)
                LayoutMemory.remember(layout, for: address)
            }
        }

        // The report's rooms follow the plan's rooms: Bedroom 4 or a Study get their own section.
        var names: [UUID: String] = [:]
        // Report rooms a plan room has already been matched to by name.
        var claimed = Set<String>()
        for floor in project.floors {
            for room in floor.rooms where !report.isCommercial {
                let target = RoomLocator.reportRoom(for: room)
                if let r = report.roomIndex(named: target.name) { claimed.insert(ConditionReport.normalise(report.rooms[r].name)) }
            }
        }
        // Section names already given to a plan room, so two rooms never share one section.
        var taken = Set<String>()
        let levelled = project.floors.count > 1
        for floor in project.floors {
            for room in floor.rooms {
                // A room nobody could get into: "Not accessed (date)" on the report, nothing to inspect.
                if let stamp = room.notAccessed, room.isNotAccessed {
                    report.addNotAccessedArea(stamp: stamp, where: levelled ? floor.name : "")
                    continue
                }
                if report.isCommercial {
                    // An office plan: each room gets its own section with office rows. A second room of
                    // the same name (the first floor's open plan office) is a section of its own.
                    let plain = room.name.isEmpty ? (room.commercial?.title ?? "Office") : room.name
                    let title = ConditionReport.distinctAreaName(plain, levelName: levelled ? floor.name : "", taken: taken)
                    taken.insert(ConditionReport.normalise(title))
                    report.ensureCommercialRoom(named: title, kind: room.commercial)
                    names[room.id] = report.roomIndex(named: title).map { report.rooms[$0].name } ?? title
                    continue
                }
                let target = RoomLocator.reportRoom(for: room)
                let spot = ScanInspection.centre(of: room, on: floor)
                // A room renamed on the plan since the ingoing report is still the same room: where the
                // name is not on the report, the room recorded in the same place is used.
                if ingoing != nil, report.roomIndex(named: target.name) == nil, let spot,
                   let same = ScanInspection.room(at: spot, in: report, notNamed: claimed) {
                    names[room.id] = same.name
                    claimed.insert(ConditionReport.normalise(same.name))
                    report.setRoomCentre(same.id, x: spot.x, y: spot.y)
                    report.setPlanRoom(same.id, plan: room.id, home: project.id, size: ScanInspection.area(of: room, on: floor))
                    continue
                }
                report.ensureRoom(named: target.name, like: target.like)
                let name = report.roomIndex(named: target.name).map { report.rooms[$0].name } ?? target.name
                names[room.id] = name
                claimed.insert(ConditionReport.normalise(name))
                if let r = report.roomIndex(named: name) {
                    if let spot { report.setRoomCentre(report.rooms[r].id, x: spot.x, y: spot.y) }
                    // Which plan room it is, and its size: a room renamed by the next inspection is still matched.
                    report.setPlanRoom(report.rooms[r].id, plan: room.id, home: project.id, size: ScanInspection.area(of: room, on: floor))
                }
            }
        }
        if report.isCommercial, ingoing == nil { report.dropUnusedCommercialSections(keeping: Set(names.values)) }
        let fallback = report.rooms.first?.name ?? "General"
        let id = report.id
        let home = project
        // Stills from the video: the first 15% of the ring.
        let tell = progress
        let extracted = await Task.detached(priority: .userInitiated) {
            extract(home: home, into: id, roomNames: names, fallback: fallback) { done in
                guard let tell = tell else { return }
                Task { @MainActor in tell(0.15 * done, "Taking stills from the video…") }
            }
        }.value
        progress?(0.15, "Sorting the video into rooms…")
        guard !extracted.frames.isEmpty else {
            inspections.delete(id)
            return nil
        }
        // One copy of the video on disk, shared by the home and the report where the file system allows.
        let from = ProjectStore.videoURL(project.id), to = InspectionStore.videoURL(id)
        if (try? FileManager.default.linkItem(at: from, to: to)) == nil { try? FileManager.default.copyItem(at: from, to: to) }
        report.hasVideo = FileManager.default.fileExists(atPath: to.path)
        report.videoSeconds = extracted.seconds
        // Photos are stamped with when that moment of the scan was filmed (the scan's start plus the
        // moment), not when the report was made.
        let attributes = try? FileManager.default.attributesOfItem(atPath: from.path)
        let start = VideoUpload.scanStart(created: attributes?[.creationDate] as? Date, modified: attributes?[.modificationDate] as? Date,
                                          seconds: extracted.seconds)
        InspectionStore.saveVideoSource(VideoSource(uploaded: false, filmedAt: start), for: id)

        // Where the camera was, with the plan's walls, so bubbles on the video stay on what they point at.
        let track = walkTrack(for: project)
        if let track, let data = try? JSONEncoder().encode(track) { try? data.write(to: InspectionStore.trackURL(id), options: .atomic) }

        // Damage recorded with Mark during the scan goes on its row, in the room it was seen in.
        for damage in extracted.damage {
            let frame = extracted.frames.min { abs($0.time - damage.time) < abs($1.time - damage.time) }
            // The still taken at that moment goes on the row with the answer and the note.
            var fresh: ReportPhoto?
            if let frame, abs(frame.time - damage.time) <= 1.5,
               let image = UIImage(contentsOfFile: InspectionStore.frameURL(id, frame.index).path) {
                fresh = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: report.phase)
                if let spot = extracted.positions[frame.index] {
                    fresh?.planX = spot.x
                    fresh?.planY = spot.y
                    fresh?.homeID = project.id
                }
            }
            let before = report
            report.applyDamage(damage, room: frame?.room ?? fallback, photo: fresh)
            // A still that wasn't needed (the same moment was already there) is not left on disk.
            if let fresh, report.photoCount == before.photoCount { try? FileManager.default.removeItem(at: InspectionStore.photoURL(id, fresh.fileName)) }
        }
        // The report is saved and opened now, before the AI reads the video, so the Inspections card is never
        // held by a spinner. The reading runs on its own (see `read`), with a time limit, and the report shows
        // its progress and a Retry button if it fails.
        report.analysisPending = ScanInspection.readingReason
        inspections.save(report)
        PendingAnalysis.save(PendingAnalysis(frames: extracted.frames, positions: extracted.positions, homeID: project.id), for: id)
        progress?(1, "Opening the report…")
        return report
    }

    /// Shown on the report while its video is being read.
    static let readingReason = "Reading the video to fill in the report…"

    /// Reads the scan's video and fills the saved report. Safe to call again (Retry): rows already filled
    /// stay. Always ends: the whole reading has a time limit, and rooms not read are kept for Retry.
    @MainActor
    static func read(_ id: UUID, inspections: InspectionStore, progress: ((Double, String) -> Void)? = nil) async {
        guard var report = inspections.report(id), let pending = PendingAnalysis.load(id), !pending.frames.isEmpty else {
            // Nothing to read: don't leave the "Reading…" note on the report.
            if var r = inspections.report(id), r.analysisPending == ScanInspection.readingReason {
                r.analysisPending = nil
                inspections.save(r)
            }
            return
        }
        let before = report
        let tell = progress
        let (filled, note) = await InspectionAnalysis.run(report: report, frames: pending.frames, server: inspections.analysisServer,
                                                          positions: pending.positions, homeID: pending.homeID,
                                                          track: InspectionStore.track(id), keepFilled: true,
                                                          // Another video for the same inspection adds what it found.
                                                          addFindings: report.clips.count > 1,
                                                          timeLimit: ScanInspection.reportTimeLimit,
                                                          progress: { message in
            guard let tell = tell else { return }
            let value = ReportHandoff.fraction(for: message)
            Task { @MainActor in tell(value ?? -1, message) }
        })
        // Anything typed while the video was being read stays: only rows still empty take the new answers.
        report = inspections.report(id) ?? report
        var merged = ConditionReport.merging(filled, onto: report, since: before)
        if merged.analysisPending == ScanInspection.readingReason {
            merged.analysisPending = note ?? "The video couldn't be read. Tap Retry to try again."
        }
        inspections.save(merged)
        if let note { UserDefaults.standard.set(note, forKey: "inspectionNote-\(id.uuidString)") }
    }

    /// The middle of a room on the plan, in plan metres.
    static func centre(of room: Room, on floor: Floor) -> Point2? {
        let poly = floor.polygon(of: room)
        guard poly.count >= 3 else { return nil }
        let sx = poly.reduce(0.0) { $0 + $1.x }, sy = poly.reduce(0.0) { $0 + $1.y }
        return Point2(sx / Double(poly.count), sy / Double(poly.count))
    }

    /// A plan room's floor area in square metres.
    static func area(of room: Room, on floor: Floor) -> Double? {
        let poly = floor.polygon(of: room)
        guard poly.count >= 3 else { return nil }
        var twice = 0.0
        for i in poly.indices {
            let p = poly[i], q = poly[(i + 1) % poly.count]
            twice += p.x * q.y - q.x * p.y
        }
        return abs(twice) / 2
    }

    /// The report room recorded within 1.5 m of a spot on the plan, when its name has not been matched already.
    static func room(at spot: Point2, in report: ConditionReport, notNamed claimed: Set<String>) -> ReportRoom? {
        var best: (room: ReportRoom, d: Double)?
        for room in report.rooms where !claimed.contains(ConditionReport.normalise(room.name)) {
            guard let c = report.roomCentre(room) else { continue }
            let d = ((c.x - spot.x) * (c.x - spot.x) + (c.y - spot.y) * (c.y - spot.y)).squareRoot()
            if d <= 1.5, d < (best?.d ?? .infinity) { best = (room, d) }
        }
        return best?.room
    }

    /// The camera's path through the scan, with the home's walls and floors in the same coordinates.
    /// Nil when the scan's video was recorded before the camera's full position was kept.
    static func walkTrack(for home: Project) -> WalkTrack? {
        guard let data = try? Data(contentsOf: ProjectStore.framesURL(home.id)),
              let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data),
              let cameras = sidecar.cameras, cameras.count >= 2, let intrinsics = sidecar.intrinsics else { return nil }
        // The camera was recorded as scanned; the plan may have been scaled since by a laser measurement.
        let scale = home.calibrationScale > 0 ? home.calibrationScale : 1
        let heights = (sidecar.floors ?? []).sorted()
        var walls: [TrackWall] = []
        for (n, floor) in home.floors.sorted(by: { $0.level < $1.level }).enumerated() {
            // Without a recorded floor height, take the floor to be 1.4 m under where the camera started.
            let bottom = n < heights.count ? heights[n] : (heights.last ?? (cameras[0].position.y - 1.4))
            for wall in floor.walls where !wall.isDivider {
                guard case let (a, b)? = floor.ends(of: wall) else { continue }
                walls.append(TrackWall(ax: a.x / scale, az: a.y / scale, bx: b.x / scale, bz: b.y / scale,
                                       bottom: bottom, top: bottom + max(wall.height, 2.4)))
            }
        }
        return WalkTrack(cameras: cameras, intrinsics: intrinsics, walls: walls, floors: heights)
    }

    /// A still every `FrameSampling.keyFrameEvery` seconds, plus every marked moment.
    static func extract(home: Project, into reportID: UUID, roomNames: [UUID: String], fallback: String,
                        done: ((Double) -> Void)? = nil) -> Extracted {
        var out = Extracted()
        let sidecar = (try? Data(contentsOf: ProjectStore.framesURL(home.id)))
            .flatMap { try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: $0) } ?? ScanVideoRecorder.Sidecar()
        let asset = AVURLAsset(url: ProjectStore.videoURL(home.id))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
        let length = sidecar.duration > 0 ? sidecar.duration : (sidecar.poses.last?.time ?? 0)
        guard length > 0 else { return out }
        out.seconds = length
        out.damage = (sidecar.damageNotes ?? []).filter { $0.time <= length + 1 }

        var times: [(Double, Bool)] = []
        var t = 0.5
        while t < length {
            times.append((t, false))
            t += FrameSampling.keyFrameEvery
        }
        times += sidecar.marks.filter { $0 <= length }.map { ($0, true) }
        times.sort { $0.0 < $1.0 }
        // The plan may have been scaled since by a laser measurement.
        let scale = home.calibrationScale
        // The phone's height picks the level, so a room upstairs is never taken for the one under it.
        let poses = sidecar.posesWithHeights
        // The saved floor heights, or, when they don't match the levels, the ones the phone's heights show.
        let floorHeights = RoomLocator.usableFloorHeights(saved: sidecar.floors ?? [], levels: home.floors.count,
                                                          poseHeights: poses.compactMap(\.height))

        var lastRoom = fallback
        var lastLevel: Int?
        var taken = 0
        for (time, marked) in times {
            taken += 1
            // About twenty updates over the whole video is plenty for the ring.
            if taken % max(1, times.count / 20) == 0 { done?(Double(taken) / Double(times.count)) }
            guard let cg = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
                  let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8) else { continue }
            let index = out.frames.count
            do { try data.write(to: InspectionStore.frameURL(reportID, index), options: .atomic) } catch { continue }
            // The room the phone was standing in at that moment: inside its outline on the plan. In a
            // doorway or on the stairs the room before carries on.
            // A room on another level never carries on: upstairs, a still outside every room's outline
            // (a doorway, the top of the stairs) goes to the nearest room on that level.
            var placed = false
            var level: Int?
            if let pose = RoomLocator.pose(at: time, in: poses) {
                let spot = pose.point * scale
                out.positions[index] = spot
                if let hit = RoomLocator.stillRoom(at: spot, height: pose.height, floors: home.floors, floorHeights: floorHeights),
                   let name = roomNames[hit.room.id] {
                    level = hit.level
                    if hit.inside {
                        lastRoom = name
                        lastLevel = hit.level
                        placed = true
                    } else if let l = hit.level, lastLevel != l {
                        lastRoom = name
                        lastLevel = l
                    }
                }
            }
            out.frames.append(KeyFrame(index: index, time: time, room: lastRoom, marked: marked, chosen: true, placed: placed, level: level))
        }
        return out
    }
}

/// Homes whose scan saved a video, to make a report from without filming again.
struct PreviousScanPicker: View {
    var pick: (Project) -> Void
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss

    private var homes: [Project] { projects.projects.filter { ProjectStore.hasVideo($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if homes.isEmpty {
                    Text("No scans with a video yet. Scans made from this version on keep their video.")
                        .foregroundStyle(Theme.muted)
                }
                ForEach(homes) { home in
                    Button {
                        dismiss()
                        pick(home)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(home.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                            Text(home.updatedAt.formatted(date: .abbreviated, time: .omitted)).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .navigationTitle("Use a previous scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// A small outline of the floor with a dot where the photo was taken.
struct PlanDot: View {
    var homeID: UUID
    var x: Double
    var y: Double

    /// The level the photo was taken on, and its extent.
    private var located: (floor: Floor, lo: Point2, hi: Point2)? {
        guard let home = ProjectStore.load(homeID) else { return nil }
        // Plan metres as they were when the report was made.
        let spot = Point2(x, y)
        guard let floor = home.floors.first(where: { $0.room(containing: spot) != nil }) ?? home.floors.first,
              let b = floor.bounds else { return nil }
        return (floor, b.min, b.max)
    }

    var body: some View {
        Group {
            if let found = located {
                let floor = found.floor
                let spot = Point2(x, y)
                let bounds = (min: found.lo, max: found.hi)
                Canvas { context, size in
                    let w = max(bounds.max.x - bounds.min.x, 1), h = max(bounds.max.y - bounds.min.y, 1)
                    let s = min((size.width - 12) / CGFloat(w), (size.height - 12) / CGFloat(h))
                    let ox = (size.width - CGFloat(w) * s) / 2, oy = (size.height - CGFloat(h) * s) / 2
                    func at(_ p: Point2) -> CGPoint {
                        CGPoint(x: ox + CGFloat(p.x - bounds.min.x) * s, y: oy + CGFloat(p.y - bounds.min.y) * s)
                    }
                    for room in floor.rooms {
                        let poly = floor.polygon(of: room)
                        guard poly.count >= 3 else { continue }
                        var path = Path()
                        path.move(to: at(poly[0]))
                        for p in poly.dropFirst() { path.addLine(to: at(p)) }
                        path.closeSubpath()
                        context.stroke(path, with: .color(.white), lineWidth: 1)
                    }
                    let c = at(spot)
                    context.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white))
                }
                .frame(width: 120, height: 120)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Where this photo was taken on the floor plan")
            }
        }
    }
}

/// The reports whose video is being read right now, so the report screen can show it is working (not a
/// failure with Retry), and so a reading left over from a previous launch is recognised as interrupted.
@MainActor
final class ScanReads: ObservableObject {
    static let shared = ScanReads()
    @Published private(set) var running: Set<UUID> = []
    /// How far each report's reading is, for the ring on the report itself.
    private(set) var meters: [UUID: PrepProgress] = [:]

    func isRunning(_ id: UUID) -> Bool { running.contains(id) }

    /// The progress of a report being read, made on first ask so a screen can show it from the start.
    func meter(_ id: UUID) -> PrepProgress {
        if let m = meters[id] { return m }
        let m = PrepProgress()
        m.begin()
        meters[id] = m
        return m
    }

    /// Starts reading a report's video unless it is already being read. Always ends within the time limit.
    func start(_ id: UUID, inspections: InspectionStore) {
        guard !running.contains(id) else { return }
        running.insert(id)
        let m = PrepProgress()
        m.begin()
        meters[id] = m
        Task { @MainActor in
            await self.readKeepingAwake(id, inspections: inspections, meter: m)
            self.running.remove(id)
            self.meters[id] = nil
        }
    }

    /// Reports waiting to be read, in turn, once there is a connection.
    private(set) var queue: [UUID] = []
    private var draining = false

    /// Reads every report still waiting (filmed with no signal, or whose reading stopped), one after
    /// another, whether or not it is open. A report open on screen reads itself and is skipped here.
    func readWaiting(_ inspections: InspectionStore) {
        guard Connectivity.isOnline, inspections.analysisOn else { return }
        for r in inspections.reports where ScanReads.waits(r) && !queue.contains(r.id) && !running.contains(r.id) {
            queue.append(r.id)
        }
        guard !draining else { return }
        draining = true
        Task { @MainActor in
            while !self.queue.isEmpty {
                let id = self.queue.removeFirst()
                guard Connectivity.isOnline else {
                    self.queue.removeAll()
                    break
                }
                guard !inspections.openReports.contains(id), !self.running.contains(id),
                      let r = inspections.report(id), ScanReads.waits(r), PendingAnalysis.load(id) != nil else { continue }
                self.running.insert(id)
                let m = PrepProgress()
                m.begin()
                self.meters[id] = m
                await self.readKeepingAwake(id, inspections: inspections, meter: m)
                self.running.remove(id)
                self.meters[id] = nil
            }
            self.draining = false
        }
    }

    /// A report whose video is still to be read and that nothing is reading now.
    static func waits(_ r: ConditionReport) -> Bool {
        guard let why = r.analysisPending, !r.isLocked else { return false }
        return why != ScanInspection.readingReason
    }

    /// Reads with a little extra time from the system if the app is sent to the background meanwhile.
    private func readKeepingAwake(_ id: UUID, inspections: InspectionStore, meter m: PrepProgress) async {
        awake[id] = UIApplication.shared.beginBackgroundTask(withName: "Reading the video") { [weak self] in
            // Called on the main thread when the extra time runs out.
            MainActor.assumeIsolated { self?.letSleep(id) }
        }
        await ScanInspection.read(id, inspections: inspections) { value, step in m.advance(value, step: step) }
        letSleep(id)
    }

    /// Background time asked for, by report.
    private var awake: [UUID: UIBackgroundTaskIdentifier] = [:]

    private func letSleep(_ id: UUID) {
        guard let task = awake.removeValue(forKey: id), task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
    }
}

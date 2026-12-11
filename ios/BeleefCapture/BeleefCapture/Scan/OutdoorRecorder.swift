import ARKit
import CoreImage
import UIKit
import simd

/// Records what the phone sees outside during a scan: where it walked, stills for the overhead
/// picture, and fences, walls and steps the laser measured nearby. It starts and stops by itself.
/// Nothing here can stop or slow the scan: all the work is on its own queue and every failure is quiet.
final class OutdoorRecorder {
    /// Files of the scan in progress. Moved into the home's folder when the home is made.
    static var pendingFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-outdoor", isDirectory: true)
    }

    static var trackURL: URL { pendingFolder.appendingPathComponent("track.json") }

    private let queue = DispatchQueue(label: "beleef.outdoor", qos: .utility)
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    private var track = OutdoorTrack()
    private var began = Date()
    private var wired = false
    private var busy = false

    // Read and written on the main thread.
    private(set) var outside = false
    /// Set by the scan: a tracking problem in the last few seconds, on the stairs, or "I'm inside".
    var blocked = false
    /// The camera's light estimate for the current frame.
    var brightness: Double?
    private var skySince: CFTimeInterval?
    private var lastTick: CFTimeInterval = 0
    private var lastWallCount = -1
    private var wallsChangedAt: CFTimeInterval = 0
    private var ceiling: Bool?
    private var start: SIMD3<Float>?
    private var farthest: Float = 0
    private var arrived = false
    private var lastKey: GroundCamera?
    private var lastSave: CFTimeInterval = 0
    private var lastMeshAt: CFTimeInterval = 0
    private var lastPosition = SIMD3<Float>(0, 0, 0)
    private var keyCount = 0

    // Only on `queue`.
    private struct Cell {
        var low: Float = .greatestFiniteMagnitude
        var high: Float = -.greatestFiniteMagnitude
        var upright = 0
        var ground: Float = .greatestFiniteMagnitude
        var flat = 0
    }
    private var cells: [Int64: Cell] = [:]
    private let cellSize: Float = 0.2

    init() {
        let fm = FileManager.default
        try? fm.removeItem(at: Self.pendingFolder)
        try? fm.createDirectory(at: Self.pendingFolder, withIntermediateDirectories: true)
    }

    /// The user said they are indoors: what was recorded since "outside" began is not a yard.
    @MainActor
    func forgetOutside() {
        outside = false
        skySince = nil
        let since = outsideBegan
        queue.async {
            guard let since else { return }
            self.track.poses.removeAll { $0.time >= since }
        }
        outsideBegan = nil
    }
    private var outsideBegan: Double?

    /// Called from the scan's own tick, on the main thread. Does its own pacing.
    @MainActor
    func tick(_ frame: ARFrame, now: CFTimeInterval, session: ScanSession, tracking: Bool) {
        if !wired {
            wired = true
            session.onYardMark = { [weak self] kind in self?.mark(kind) }
        }
        guard now - lastTick >= 0.5 else { return }
        lastTick = now
        let t = frame.camera.transform
        let here = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        lastPosition = here
        guard tracking else { return }

        // Back at the front door.
        if start == nil { start = here }
        if let start {
            farthest = max(farthest, simd_distance(SIMD2(start.x, start.z), SIMD2(here.x, here.z)))
            let back = OutdoorRules.backAtStart(start: vec(start), here: vec(here), farthest: Double(farthest))
            if back, !arrived {
                arrived = true
                session.backAtStart = true
                queue.async { self.track.backAtStart = true }
            }
        }

        // Inside or outside.
        if session.wallCount != lastWallCount {
            lastWallCount = session.wallCount
            wallsChangedAt = now
        }
        if wallsChangedAt == 0 { wallsChangedAt = now }
        let quiet = now - wallsChangedAt
        // Outside needs to be shown, not assumed: floor with nothing overhead for a few seconds, no
        // new walls, and daylight. A black or very high ceiling alone looks the same as open sky.
        if ceiling == false {
            if skySince == nil { skySince = now }
        } else {
            skySince = nil
        }
        let nowOutside = OutsideRule.isOutside(openSkySeconds: skySince.map { now - $0 } ?? 0, quietSeconds: quiet,
                                               brightness: brightness, blocked: blocked, wasOutside: outside)
        if nowOutside != outside {
            outside = nowOutside
            session.outside = nowOutside
            outsideBegan = nowOutside ? Date().timeIntervalSince(began) : nil
        }

        // The laser's mesh, about once a second: is there a ceiling, and what stands nearby.
        if now - lastMeshAt >= 1.0, !busy {
            lastMeshAt = now
            let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }.filter { a in
                let p = a.transform.columns.3
                return simd_distance(SIMD3<Float>(p.x, p.y, p.z), here) < 7
            }
            let keep = outside
            busy = true
            queue.async { [weak self] in
                guard let self else { return }
                let found = self.readMesh(anchors, around: here, keep: keep)
                DispatchQueue.main.async {
                    self.ceiling = found
                    self.busy = false
                }
            }
        }

        guard outside else { return }
        let time = Date().timeIntervalSince(began)
        let pose = OutdoorTrack.Pose(time: time, x: Double(here.x), y: Double(here.y), z: Double(here.z))
        queue.async { self.track.poses.append(pose) }

        // A still, after half a metre or a turn.
        let camera = Self.camera(frame, width: 640)
        if keyCount < 900, OutdoorRules.needsKey(last: lastKey, now: camera) {
            lastKey = camera
            keyCount += 1
            let image = frame.capturedImage
            let depth = frame.sceneDepth?.depthMap
            let full = frame.camera.imageResolution
            let name = String(format: "k%04d.jpg", keyCount)
            queue.async { [weak self] in self?.keep(image: image, depth: depth, camera: camera, fullWidth: full.width, name: name) }
        }

        if now - lastSave > 5 {
            lastSave = now
            save()
        }
    }

    /// Posted on the main thread when something outside has been named, so the scan screen can say so.
    /// `userInfo["line"]`, when there, is what to say ("Pool found").
    static let namedNote = Notification.Name("beleef.outdoor.named")

    /// Drops a named point where the phone is.
    func mark(_ kind: String) {
        mark(kind, at: nil)
    }

    /// A named point at `at` (where the phone is when nil). `id` and `source` come from an outdoor sighting
    /// the app saw (a mark with the same id is replaced, never doubled); `unsure` is one never confirmed,
    /// kept for the site plan to ask about. `line` is said on the pill instead of "Named."; `quiet` says nothing.
    func mark(_ kind: String, at: SIMD3<Float>?, id: UUID? = nil, source: String? = nil, unsure: Bool = false, line: String? = nil,
              quiet: Bool = false) {
        if !unsure, !quiet {
            var info: [AnyHashable: Any]?
            if let words = line { info = ["line": words] }
            NotificationCenter.default.post(name: Self.namedNote, object: nil, userInfo: info)
        }
        let p = at ?? lastPosition
        let mark = OutdoorTrack.Mark(kind: kind, x: Double(p.x), z: Double(p.z), id: id?.uuidString, source: source,
                                     unsure: unsure ? true : nil)
        queue.async {
            if let key = mark.id, let i = self.track.marks.firstIndex(where: { $0.id == key }) {
                self.track.marks[i] = mark
            } else {
                self.track.marks.append(mark)
            }
            self.write()
        }
    }

    /// Takes off the mark an outdoor sighting made ("Not there" on the review, or "I'm inside").
    func unmark(_ id: UUID) {
        let key = id.uuidString
        queue.async {
            self.track.marks.removeAll { $0.id == key }
            self.write()
        }
    }

    /// Where the ground is outside: the height of the ground under the last still, or about 1.4 m under the phone.
    /// A ground height from another place (a balcony upstairs, the yard below) is not used.
    var groundY: Float {
        if let g = lastGround, lastPosition.y - g > 0.6, lastPosition.y - g < 2.2 { return g }
        return lastPosition.y - 1.4
    }
    /// Read and written on the main thread.
    private var lastGround: Float?

    /// Writes the record to disk. Safe to call at any time.
    func save() {
        queue.async { self.write() }
    }

    private func vec(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }

    /// The camera for a still `width` pixels wide, from the frame's own camera.
    static func camera(_ frame: ARFrame, width: CGFloat) -> GroundCamera {
        let t = frame.camera.transform
        let k = frame.camera.intrinsics
        let size = frame.camera.imageResolution
        let s = Double(width / max(size.width, 1))
        func v(_ c: SIMD4<Float>) -> Vec3 { Vec3(Double(c.x), Double(c.y), Double(c.z)) }
        return GroundCamera(position: v(t.columns.3), right: v(t.columns.0), up: v(t.columns.1), back: v(t.columns.2),
                            fx: Double(k.columns.0.x) * s, fy: Double(k.columns.1.y) * s,
                            cx: Double(k.columns.2.x) * s, cy: Double(k.columns.2.y) * s,
                            width: Double(size.width) * s, height: Double(size.height) * s)
    }

    // MARK: On the queue

    /// Every still offered for keeping this scan, kept or not. Only touched on the queue.
    private var stillsOffered = 0

    private func keep(image: CVPixelBuffer, depth: CVPixelBuffer?, camera: GroundCamera, fullWidth: CGFloat, name: String) {
        // A very long walk: past the budget only some stills are kept, so storage and memory hold.
        stillsOffered += 1
        guard ScanBudget.keeps(offered: stillsOffered - 1, budget: ScanBudget.outdoorStills) else { return }
        let scale = CGFloat(camera.width) / max(fullWidth, 1)
        let small = CIImage(cvPixelBuffer: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = ci.jpegRepresentation(of: small, colorSpace: space, options: [:]) else { return }
        do { try data.write(to: Self.pendingFolder.appendingPathComponent(name), options: .atomic) } catch { return }
        let ground = depth.map { Self.groundHeight(depth: $0, camera: camera) } ?? camera.position.y - 1.4
        track.keys.append(OutdoorTrack.Key(file: name, camera: camera, groundY: ground))
        DispatchQueue.main.async { self.lastGround = Float(ground) }
    }

    /// The ground's height from the depth picture: where most of the points below the phone lie.
    private static func groundHeight(depth: CVPixelBuffer, camera: GroundCamera) -> Double {
        guard CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32 else { return camera.position.y - 1.4 }
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depth) else { return camera.position.y - 1.4 }
        let w = CVPixelBufferGetWidth(depth), h = CVPixelBufferGetHeight(depth), row = CVPixelBufferGetBytesPerRow(depth)
        guard w > 8, h > 8 else { return camera.position.y - 1.4 }
        var ys: [Double] = []
        ys.reserveCapacity(600)
        var j = 2
        while j < h {
            var i = 2
            while i < w {
                let d = Double(base.advanced(by: j * row + i * 4).assumingMemoryBound(to: Float32.self).pointee)
                if d.isFinite, d > 0.3, d < 5 {
                    let u = (Double(i) + 0.5) / Double(w) * camera.width, v = (Double(j) + 0.5) / Double(h) * camera.height
                    let xc = (u - camera.cx) / camera.fx * d, yc = -(v - camera.cy) / camera.fy * d
                    ys.append(camera.position.y + camera.right.y * xc + camera.up.y * yc - camera.back.y * d)
                }
                i += 8
            }
            j += 8
        }
        return OutdoorRules.groundHeight(samples: ys, cameraY: camera.position.y)
    }

    /// Looks at the mesh near the phone. Returns whether there is a ceiling overhead (nil when the
    /// laser sees too little to say). When `keep` is set, also remembers upright things and ground heights.
    private func readMesh(_ anchors: [ARMeshAnchor], around here: SIMD3<Float>, keep: Bool) -> Bool? {
        guard !anchors.isEmpty else { return nil }
        let triangles = LidarMesh.triangles(from: anchors, limit: 5000)
        guard triangles.count > 40 else { return nil }
        var overhead = 0, near = 0
        for t in triangles {
            let c = (t.a + t.b + t.c) / 3
            let flat = simd_distance(SIMD2(c.x, c.z), SIMD2(here.x, here.z))
            if flat < 3 { near += 1 }
            if flat < 2.2, c.y > here.y + 0.5, abs(t.normal.y) > 0.7 { overhead += 1 }
            guard keep, flat < 5.5 else { continue }
            let key = Self.key(Int32((c.x / cellSize).rounded(.down)), Int32((c.z / cellSize).rounded(.down)))
            var cell = cells[key] ?? Cell()
            if abs(t.normal.y) < 0.3 {
                cell.upright += 1
                cell.low = min(cell.low, min(t.a.y, min(t.b.y, t.c.y)))
                cell.high = max(cell.high, max(t.a.y, max(t.b.y, t.c.y)))
            } else if abs(t.normal.y) > 0.9, c.y < here.y - 0.5 {
                cell.flat += 1
                cell.ground = min(cell.ground, c.y)
            }
            cells[key] = cell
        }
        if cells.count > 60_000 { cells.removeAll() } // a runaway scan never grows without limit
        guard near > 25 else { return nil }
        return overhead >= 6
    }

    /// One number for a cell of the grid.
    private static func key(_ column: Int32, _ row: Int32) -> Int64 {
        let high = Int64(column) << 32
        let low = Int64(UInt32(bitPattern: row))
        return high | low
    }

    /// Straight pieces from the remembered cells: uprights (fences, walls) and steps in the ground.
    private func lines() -> [OutdoorTrack.Line] {
        func split(_ key: Int64) -> (Int, Int) {
            let column = Int32(truncatingIfNeeded: key >> 32), row = Int32(truncatingIfNeeded: key)
            return (Int(column), Int(row))
        }
        func centre(_ c: (Int, Int)) -> Point2 { Point2((Double(c.0) + 0.5) * Double(cellSize), (Double(c.1) + 0.5) * Double(cellSize)) }
        var out: [OutdoorTrack.Line] = []

        var uprightCells: [(Int, Int)] = []
        var heights: [LineFit.Key: Double] = [:]
        for (key, cell) in cells where cell.upright >= 2 && cell.high - cell.low >= 0.6 {
            let c = split(key)
            uprightCells.append(c)
            heights[LineFit.Key(c: c.0, r: c.1)] = Double(cell.high - cell.low)
        }
        for group in LineFit.groups(uprightCells) where group.count >= 5 {
            let hs = group.compactMap { heights[LineFit.Key(c: $0.0, r: $0.1)] }.sorted()
            let height = hs.isEmpty ? 1 : hs[hs.count / 2]
            for seg in LineFit.segments(group.map(centre)) {
                out.append(OutdoorTrack.Line(ax: seg.a.x, az: seg.a.y, bx: seg.b.x, bz: seg.b.y, kind: "upright", height: height))
            }
        }

        var stepCells: [(Int, Int)] = []
        var drops: [LineFit.Key: Double] = [:]
        for (key, cell) in cells where cell.flat >= 2 {
            let c = split(key)
            var biggest: Float = 0
            for (dc, dr) in [(1, 0), (0, 1)] {
                let other = Self.key(Int32(c.0 + dc), Int32(c.1 + dr))
                if let n = cells[other], n.flat >= 2 { biggest = max(biggest, abs(n.ground - cell.ground)) }
            }
            if biggest >= 0.12, biggest <= 1.5 {
                stepCells.append(c)
                drops[LineFit.Key(c: c.0, r: c.1)] = Double(biggest)
            }
        }
        for group in LineFit.groups(stepCells) where group.count >= 5 {
            let ds = group.compactMap { drops[LineFit.Key(c: $0.0, r: $0.1)] }.sorted()
            let drop = ds.isEmpty ? 0.2 : ds[ds.count / 2]
            for seg in LineFit.segments(group.map(centre)) {
                out.append(OutdoorTrack.Line(ax: seg.a.x, az: seg.a.y, bx: seg.b.x, bz: seg.b.y, kind: "step", height: drop))
            }
        }
        return Array(out.prefix(300))
    }

    private func write() {
        guard !track.isEmpty else { return }
        var copy = track
        copy.lines = lines()
        guard let data = try? JSONEncoder().encode(copy) else { return }
        try? data.write(to: Self.trackURL, options: .atomic)
    }
}

import AVFoundation
import AVKit
import Metal
import SceneKit
import SwiftUI

/// A first-person walk through the home, room to room through the doorways, saved as an MP4.
enum WalkthroughVideo {
    static let size = CGSize(width: 1920, height: 1080)
    static let fps: Int32 = 30
    static let eye: Float = 1.6
    static let speed = 0.9           // metres per second
    static let turnRate = 1.6        // radians per second
    static let lookAround = 2.2      // seconds spent turning slowly in each room

    static func url(for id: UUID) -> URL { ProjectStore.folder(id).appendingPathComponent("walkthrough.mp4") }

    // MARK: Route

    /// One step of the tour.
    enum Move {
        case walk(to: Point2)
        case look(by: Double, seconds: Double)
    }

    struct Route {
        var start: Point2
        var startYaw: Double
        var moves: [Move]
    }

    /// Visits every room, walking through doors and open doorways between them.
    static func route(for floor: Floor) -> Route? {
        let rooms = floor.rooms.filter { floor.polygon(of: $0).count >= 3 }
        guard !rooms.isEmpty else { return nil }
        let centres = rooms.map { Geometry.centroid(floor.polygon(of: $0)) }
        func roomIndex(at p: Point2) -> Int? {
            rooms.indices.filter { Geometry.contains(floor.polygon(of: rooms[$0]), p) }
                .min { floor.area(of: rooms[$0]) < floor.area(of: rooms[$1]) }
        }

        // Rooms joined by a door or doorway, with the doorway's centre.
        var links: [Int: [(to: Int, via: Point2)]] = [:]
        for o in floor.openings where o.kind != .window {
            guard let wall = floor.wall(o.wallID), case let (a, b)? = floor.ends(of: wall) else { continue }
            let d = (b - a).normalized
            let c = a + d * o.offset
            let n = d.perpendicular * 0.45
            guard let r1 = roomIndex(at: c + n), let r2 = roomIndex(at: c - n), r1 != r2 else { continue }
            links[r1, default: []].append((r2, c))
            links[r2, default: []].append((r1, c))
        }

        // An open-plan divider is no barrier: the rooms either side of it are joined through its middle.
        for w in floor.walls where w.isDivider {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let c = (a + b) / 2
            let n = (b - a).normalized.perpendicular * 0.45
            guard let r1 = roomIndex(at: c + n), let r2 = roomIndex(at: c - n), r1 != r2 else { continue }
            links[r1, default: []].append((r2, c))
            links[r2, default: []].append((r1, c))
        }

        // Start in the biggest living space.
        let start = rooms.indices.max { score(rooms[$0], floor) < score(rooms[$1], floor) } ?? 0

        // Depth-first order, then walk between consecutive rooms along the shortest door path.
        var order: [Int] = []
        var seen = Set<Int>()
        func visit(_ r: Int) {
            seen.insert(r)
            order.append(r)
            for link in (links[r] ?? []).sorted(by: { centres[r].distance(to: centres[$0.to]) < centres[r].distance(to: centres[$1.to]) })
            where !seen.contains(link.to) {
                visit(link.to)
            }
        }
        visit(start)
        // Rooms no door reaches are visited last, walking straight there.
        for r in rooms.indices where !seen.contains(r) { visit(r) }

        func path(from a: Int, to b: Int) -> [Point2] {
            var prev: [Int: (Int, Point2)] = [:]
            var queue = [a]
            var found: Set<Int> = [a]
            while !queue.isEmpty {
                let r = queue.removeFirst()
                if r == b { break }
                for link in links[r] ?? [] where !found.contains(link.to) {
                    found.insert(link.to)
                    prev[link.to] = (r, link.via)
                    queue.append(link.to)
                }
            }
            guard found.contains(b) else { return [centres[b]] }
            var pts: [Point2] = [centres[b]]
            var cur = b
            while cur != a, case let (p, via)? = prev[cur] {
                pts.insert(via, at: 0)
                if p != a { pts.insert(centres[p], at: 0) }
                cur = p
            }
            return pts
        }

        var moves: [Move] = [.look(by: .pi * 0.6, seconds: lookAround)]
        for (i, r) in order.enumerated() where i > 0 {
            for p in path(from: order[i - 1], to: r) { moves.append(.walk(to: p)) }
            moves.append(.look(by: .pi * 0.6, seconds: lookAround))
        }
        let firstTarget: Point2? = moves.compactMap { m -> Point2? in
            if case .walk(let p) = m { return p }
            return nil
        }.first
        let yaw = firstTarget.map { yawFacing(from: centres[start], to: $0) } ?? 0
        return Route(start: centres[start], startYaw: yaw, moves: moves)
    }

    private static func score(_ room: Room, _ floor: Floor) -> Double {
        let bonus: Double
        switch room.kind {
        case .living, .family, .entry: bonus = 100
        case .dining, .kitchen: bonus = 50
        default: bonus = 0
        }
        return bonus + floor.area(of: room)
    }

    /// SceneKit yaw that faces from one plan point towards another (0 faces up the page, −z).
    static func yawFacing(from a: Point2, to b: Point2) -> Double {
        let d = b - a
        return atan2(-d.x, -d.y)
    }

    /// Camera position and yaw for every frame.
    static func frames(_ route: Route) -> [(Point2, Double)] {
        var out: [(Point2, Double)] = []
        var pos = route.start
        var yaw = route.startYaw
        let dt = 1 / Double(fps)
        func shortest(_ a: Double) -> Double {
            var x = a
            while x > .pi { x -= 2 * .pi }
            while x < -.pi { x += 2 * .pi }
            return x
        }
        for move in route.moves {
            switch move {
            case .walk(let target):
                // Turn towards the target while starting to move, then walk.
                var guardFrames = 0
                while pos.distance(to: target) > 0.02, guardFrames < Int(fps) * 120 {
                    guardFrames += 1
                    let want = yawFacing(from: pos, to: target)
                    let turn = shortest(want - yaw)
                    yaw += max(-turnRate * dt, min(turnRate * dt, turn))
                    // Slow down while turning hard, so corners feel natural.
                    let pace = speed * max(0.15, cos(min(abs(turn), .pi / 2)))
                    let step = min(pace * dt, pos.distance(to: target))
                    pos = pos + (target - pos).normalized * step
                    out.append((pos, yaw))
                }
            case .look(let by, let seconds):
                let n = Int(seconds * Double(fps))
                let start = yaw
                for i in 0..<max(n, 1) {
                    let t = Double(i + 1) / Double(max(n, 1))
                    // Ease in and out.
                    let e = t * t * (3 - 2 * t)
                    yaw = start + by * e
                    out.append((pos, yaw))
                }
            }
        }
        return out
    }

    // MARK: Rendering

    enum Failure: Error { case noRooms, writer }

    /// Renders the tour to an MP4. Calls `progress` with 0…1. Throws CancellationError if cancelled.
    static func render(floor: Floor, options: PlanScene.Options, to url: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let route = route(for: floor) else { throw Failure.noRooms }
        let shots = frames(route)
        guard !shots.isEmpty else { throw Failure.noRooms }

        let built = PlanScene.build(floor, options: options)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 72
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 200
        built.scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = built.scene
        renderer.pointOfView = camera

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw Failure.writer }
        writer.startSession(atSourceTime: .zero)

        for (i, shot) in shots.enumerated() {
            try Task.checkCancellation()
            camera.position = SCNVector3(Float(shot.0.x), eye, Float(shot.0.y))
            camera.eulerAngles = SCNVector3(-0.08, Float(shot.1), 0)
            let image = renderer.snapshot(atTime: Double(i) / Double(fps), with: size, antialiasingMode: .multisampling4X)
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pool = adaptor.pixelBufferPool, let buffer = pixelBuffer(from: image, pool: pool) else { continue }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
            if i % 10 == 0 { progress(Double(i) / Double(shots.count)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure.writer }
        progress(1)
    }

    private static func pixelBuffer(from image: UIImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        guard let cg = image.cgImage else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)))
        return buffer
    }
}

/// "Make a walk-through video" with progress, cancel, play and share. Used on Export and 3D.
struct WalkthroughVideoSection: View {
    @ObservedObject var model: EditorModel
    @State private var progress: Double?
    @State private var task: Task<Void, Never>?
    @State private var videoURL: URL?
    @State private var error: String?
    @State private var playing = false
    @State private var watching: RoomVideoTarget?

    /// The video filmed during the scan, when there is one. It is the walk-through people expect.
    private var hasScanVideo: Bool { ProjectStore.hasVideo(model.project.id) }

    var body: some View {
        if hasScanVideo { realVideo } else { generated }
    }

    /// The real footage: played room by room with each room's name, and shared as filmed.
    private var realVideo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Walk-through video").font(.headline)
            Text("The video filmed during your scan, played room by room with each room's name.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    let first = model.floor.rooms.max { model.floor.area(of: $0) < model.floor.area(of: $1) }
                    if let first { watching = RoomVideoTarget(roomID: first.id) }
                } label: { Label("Play", systemImage: "play.fill") }
                    .buttonStyle(SecondaryButton())
                    .disabled(model.floor.rooms.isEmpty)
                ShareLink(item: ProjectStore.videoURL(model.project.id)) { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(PrimaryButton())
            }
        }
        .padding(16)
        .cardStyle()
        .fullScreenCover(item: $watching) { target in
            RoomVideoScreen(project: model.project, floor: model.floor, roomID: target.roomID)
        }
    }

    /// No footage: a walk through the 3D model instead, clearly named as a preview.
    private var generated: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("3D preview").font(.headline)
            Text("A walk through a 3D model of \(model.floor.name.lowercased()), room to room through the doorways. It is drawn from the plan, not filmed.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let progress {
                HStack {
                    ProgressView(value: progress).tint(Theme.ink)
                    Text("\(Int(progress * 100))%").font(.footnote.monospacedDigit())
                    Button("Cancel") { task?.cancel() }.font(.footnote)
                }
            } else if let videoURL {
                HStack(spacing: 12) {
                    Button { playing = true } label: { Label("Play", systemImage: "play.fill") }
                        .buttonStyle(SecondaryButton())
                    ShareLink(item: videoURL) { Label("Share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButton())
                }
                Button("Make it again") { make() }.font(.footnote)
            } else {
                Button { make() } label: { Label("Make video", systemImage: "video") }
                    .buttonStyle(SecondaryButton())
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .padding(16)
        .cardStyle()
        .onAppear {
            let url = WalkthroughVideo.url(for: model.project.id)
            if FileManager.default.fileExists(atPath: url.path) { videoURL = url }
        }
        .sheet(isPresented: $playing) {
            if let videoURL { VideoPlayer(player: AVPlayer(url: videoURL)).ignoresSafeArea() }
        }
    }

    private func make() {
        self.error = nil
        progress = 0
        let floor = model.floor
        let options = PlanScene.Options.forProject(model.project, template: .iso3D)
        let url = WalkthroughVideo.url(for: model.project.id)
        task = Task { @MainActor in
            do {
                try await WalkthroughVideo.render(floor: floor, options: options, to: url) { p in
                    Task { @MainActor in progress = p }
                }
                videoURL = url
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: url)
            } catch WalkthroughVideo.Failure.noRooms {
                self.error = "There are no rooms on this level to walk through yet."
            } catch {
                self.error = "The video couldn't be made. Try again."
            }
            progress = nil
            task = nil
        }
    }
}

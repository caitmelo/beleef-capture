import ARKit
import RealityKit
import UIKit
import os

/// Outside, names the pool, the shed and the clothesline by itself. Only while the outdoor recorder says
/// the phone is outside (never through a window from inside): one small frame (512 px, JPEG 0.5) every 3 s
/// while cool, every 8 s while hot, none at critical, one at a time, goes to the quick model, which lists
/// the outdoor features in view from a fixed list. Each is placed where its box meets the laser's surface,
/// else where the camera ray meets the ground (bright sun, far away), and handed to `OutdoorSpotter`, whose
/// fixed rule names it or asks. Every failure is quiet: the coach line goes back to "tap +".
@MainActor
final class OutdoorNamer {
    static let log = Logger(subsystem: "com.beleef.capture", category: "OutdoorAI")
    private(set) var spotter = OutdoorSpotter()
    private var gate = OutdoorAIGate()
    private var asking: Task<Void, Never>?
    /// Changes each time the phone goes out or comes in: an answer from an earlier time outside is dropped.
    private var visitToken = 0
    private lazy var key: String? = InspectionAI.key
    private var lastWait: OutdoorAIGate.Wait?
    private var clockStart: CFTimeInterval?
    private var requests: [[String: Any]] = []
    /// Seconds into the scan video when each sighting was last seen.
    private var seenTimes: [UUID: Double] = [:]
    /// Seconds into the scan video now.
    var videoTime: () -> Double = { 0 }
    /// A kind was seen (for an inspection's prompts: hot water, air conditioner, meters).
    var onSeen: (String) -> Void = { _ in }

    private var hasKey: Bool { key != nil && !AIStatus.shared.isPaused }

    /// Whether the app can name things outside by itself now (key, signal, not too hot, not failing).
    func working(heat: HeatLevel) -> Bool {
        gate.working(heat: heat, online: Connectivity.isOnline, hasKey: hasKey)
    }

    /// Starts or ends a time outside. True when one has just ended (the phone came back in).
    func setOutside(_ out: Bool, openQuestion: UUID?) -> Bool {
        if out, !spotter.outside {
            spotter.beginVisit()
            visitToken += 1
            return false
        }
        if !out, spotter.outside {
            spotter.endVisit(open: openQuestion)
            stopAsking()
            return true
        }
        return false
    }

    /// "I'm inside": this time outside never was. Returns what the app had named on it, to take off again.
    func forgetVisit() -> [OutdoorSighting] {
        stopAsking()
        return spotter.forgetVisit()
    }

    private func stopAsking() {
        visitToken += 1
        asking?.cancel()
        asking = nil
    }

    /// The next thing to do with what was seen: name it, or ask.
    func next(now: CFTimeInterval, cardOpen: Bool) -> OutdoorStep? {
        spotter.next(now: now, cardOpen: cardOpen)
    }

    func answer(_ id: UUID, _ text: String) -> OutdoorAnswer {
        spotter.answer(id, text)
    }

    /// Sends a frame when it may.
    func tick(frame: ARFrame, view: ARView, heat: HeatLevel, groundY: Float, now: CFTimeInterval) {
        if clockStart == nil { clockStart = now }
        let wait = gate.wait(now: now, outside: spotter.outside, heat: heat, online: Connectivity.isOnline, hasKey: hasKey,
                             busy: asking != nil)
        note(wait)
        guard wait == nil, let key = key else { return }
        gate.sending(now: now)
        let picture = LiveLabelPicture.crop(frame, viewSize: view.bounds.size)
        let ray = LiveLabelRay(frame: frame, viewSize: view.bounds.size)
        let token = visitToken
        let prompt = OutdoorSpotting.prompt()
        asking = Task { [weak self, weak view] in
            let jpeg = await Task.detached(priority: .utility) { LiveLabelPicture.jpeg(picture) }.value
            var text: String?
            var failure: String?
            if let jpeg = jpeg {
                do {
                    text = try await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.jpeg(jpeg), .text(prompt)],
                                                    maxTokens: 300, timeout: 8)
                } catch {
                    failure = (error as? LocalizedError)?.errorDescription ?? "request failed"
                }
            } else {
                failure = "no picture"
            }
            self?.answered(text, failure: failure, ray: ray, token: token, sentAt: now, groundY: groundY, session: view?.session)
        }
    }

    private func note(_ wait: OutdoorAIGate.Wait?) {
        guard wait != lastWait else { return }
        lastWait = wait
        let lasting: [OutdoorAIGate.Wait] = [.hot, .used, .noKey, .offline, .failed]
        guard let wait = wait, lasting.contains(wait) else { return }
        Self.log.info("outdoor AI waiting: \(wait.rawValue, privacy: .public)")
    }

    private func answered(_ text: String?, failure: String?, ray: LiveLabelRay, token: Int, sentAt: CFTimeInterval, groundY: Float,
                          session: ARSession?) {
        // Back inside (or "I'm inside") since it was sent: nothing from it is used.
        guard token == visitToken, spotter.outside else { return }
        asking = nil
        let ms = Int((CACurrentMediaTime() - sentAt) * 1000)
        let t = Int(sentAt - (clockStart ?? sentAt))
        guard let text = text, let seen = OutdoorSpotting.read(text) else {
            gate.failed(now: CACurrentMediaTime())
            keep(["t": t, "ms": ms, "note": failure ?? "answer not read"])
            return
        }
        gate.worked()
        var used: [String] = []
        let time = videoTime()
        for item in seen {
            guard let placed = place(item, ray: ray, groundY: groundY, session: session) else {
                used.append(item.kind + ": not placed")
                continue
            }
            guard let id = spotter.see(item.kind, at: placed.point, confidence: item.confidence, now: sentAt) else { continue }
            seenTimes[id] = time
            onSeen(item.kind)
            used.append(item.kind + String(format: " %.2f", item.confidence) + (placed.laser ? "" : " (ground)"))
        }
        keep(["t": t, "ms": ms, "seen": used])
    }

    /// Where a feature is: where its box (the middle, or the foot of an upright thing) meets the laser's
    /// surface, else where the camera ray meets the ground. Nil when neither is close enough to trust.
    private func place(_ item: OutdoorSpotting.Seen, ray: LiveLabelRay, groundY: Float, session: ARSession?) -> (point: Vec3, laser: Bool)? {
        let a = OutdoorSpotting.anchor(item.kind, box: item.box)
        let r = ray.ray(x: a.x, y: a.y)
        let origin = Vec3(Double(r.origin.x), Double(r.origin.y), Double(r.origin.z))
        if let session = session,
           let hit = session.raycast(ARRaycastQuery(origin: r.origin, direction: r.direction, allowing: .estimatedPlane, alignment: .any)).first {
            let c = hit.worldTransform.columns.3
            let p = Vec3(Double(c.x), Double(c.y), Double(c.z))
            if OutdoorSpotting.usable(hit: p, from: origin) { return (p, true) }
        }
        let d = Vec3(Double(r.direction.x), Double(r.direction.y), Double(r.direction.z))
        guard let g = OutdoorSpotting.groundPoint(origin: origin, direction: d, groundY: Double(groundY)) else { return nil }
        return (g, false)
    }

    private func keep(_ entry: [String: Any]) {
        requests.append(entry)
        if requests.count > 300 { requests.removeFirst(requests.count - 300) }
    }

    /// Every sighting, with when it was last seen in the video: for the scan notes and the video's sidecar.
    var sightingNotes: [OutdoorSightingNote] {
        spotter.sightings.map { OutdoorSightingNote($0, time: seenTimes[$0.id] ?? 0) }
    }

    /// What goes in the scan notes: each request, and each sighting.
    var notes: [String: Any] {
        var out: [String: Any] = [:]
        if !requests.isEmpty { out["outdoorAI"] = requests }
        let list = sightingNotes
        if !list.isEmpty { out["outdoorSightings"] = list.map(\.json) }
        return out
    }
}

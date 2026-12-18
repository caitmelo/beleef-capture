import AVFoundation
import SwiftUI

/// "Practice (2 min)": start → scan one room with the coach → check → Ready → pretend Send, with
/// nothing kept. On a phone without LiDAR (or with a scan waiting to be recovered, which a practice
/// scan must not touch) it films one room instead, and nothing is recorded at all.
struct PracticeView: View {
    var close: () -> Void
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @AppStorage(PracticeRun.offeredKey) private var offered = false
    @State private var step = PracticeRun.Step.start
    @State private var practice: Project?
    private let canScan = Device.canScan && !ScanViewController.hasUnsavedPartial && !ScanViewController.hasDiscardedScan

    var body: some View {
        Group {
            switch step {
            case .start:
                PracticeStart(canScan: canScan, begin: { step = .capture }, close: finish)
            case .capture, .check:
                capture
            case .ready:
                PracticeReady(project: practice, send: { step = .send }, close: finish)
            case .send:
                PracticeSent(close: finish)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: step)
        .onAppear { offered = true }
    }

    @ViewBuilder private var capture: some View {
        if canScan {
            ScanFlowView(practiceDone: { floors in
                practice = PracticeRun.project(floors: floors)
                step = .ready
            }) { _ in finish() }
            .environmentObject(store)
            .environmentObject(inspections)
        } else {
            PracticeFilming(done: { step = .ready }, quit: finish)
        }
    }

    /// Nothing of the practice is left behind: the scan's files, and any practice home.
    private func finish() {
        if canScan { ScanViewController.forgetPracticeScan() }
        for id in PracticeRun.leftovers(store.projects) { store.delete(id) }
        practice = nil
        close()
    }
}

/// What the practice is, in four or five steps, and Start.
private struct PracticeStart: View {
    var canScan: Bool
    var begin: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Spacer()
                Button("Not now", action: close)
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Text(PracticeRun.title).font(Theme.title(30)).foregroundStyle(Theme.ink)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(PracticeRun.steps(canScan: canScan).enumerated()), id: \.offset) { pair in
                    stepRow(pair.offset + 1, pair.element.title(canScan: canScan))
                }
            }
            Text("Nothing is saved or sent.").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
            Spacer()
            Button("Start", action: begin).buttonStyle(PrimaryButton())
        }
        .padding(24)
        .background(Theme.paper.ignoresSafeArea())
    }

    private func stepRow(_ n: Int, _ title: String) -> some View {
        HStack(spacing: 14) {
            Text("\(n)").font(.system(.subheadline, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Theme.ink, in: Circle())
            Text(title).font(.system(.title3, weight: .semibold)).foregroundStyle(Theme.ink)
        }
    }
}

/// Film one room: the camera with the coach, and nothing recorded.
private struct PracticeFilming: View {
    var done: () -> Void
    var quit: () -> Void
    @State private var started = Date()
    @StateObject private var camera = PracticeCamera()

    var body: some View {
        ZStack {
            PracticeCameraPreview(session: camera.session).ignoresSafeArea()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                chrome(Date().timeIntervalSince(started), now: context.date)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            started = Date()
            camera.start()
        }
        .onDisappear { camera.stop() }
    }

    private func line(_ seconds: Double) -> String {
        if seconds < 6 { return "Walk slowly through the room" }
        if seconds < 14 { return CaptureCoach.areaTip }
        return "Tap Done when you're through"
    }

    private func chrome(_ seconds: Double, now: Date) -> some View {
        VStack(spacing: 14) {
            HStack {
                FloatingIconButton(system: "xmark", label: "Stop practice", action: quit)
                Spacer()
                CoachVoiceButton()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            Spacer()
            Text(line(seconds))
                .font(.system(.callout, weight: .semibold)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Color.black.opacity(0.6), in: Capsule())
                .coachVoice(line(seconds), talking: false)
            Button("Done", action: done)
                .buttonStyle(PrimaryButton())
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
    }
}

/// The pretend Ready screen: the plan (or a film icon), and Send.
private struct PracticeReady: View {
    var project: Project?
    var send: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Ready").font(Theme.title(30)).foregroundStyle(Theme.ink)
                Spacer()
                Text("Practice").font(.system(.footnote, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.ink, in: Capsule())
            }
            preview
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
            Spacer()
            Button("Send", action: send).buttonStyle(PrimaryButton())
            Button("Stop practice", action: close)
                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .background(Theme.paper.ignoresSafeArea())
    }

    @ViewBuilder private var preview: some View {
        if let floors = project?.floors.filter({ !$0.walls.isEmpty }), !floors.isEmpty {
            FloorPreview(floors: floors, template: .mono)
        } else {
            Image(systemName: "film").font(.system(size: 44)).foregroundStyle(Theme.muted)
        }
    }
}

/// "Sent!" — but nothing was.
private struct PracticeSent: View {
    var close: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Theme.ink)
            Text(PracticeRun.sentLine)
                .font(.system(.title3, weight: .semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Done", action: close).buttonStyle(PrimaryButton())
        }
        .padding(24)
        .background(Theme.paper.ignoresSafeArea())
    }
}

/// The back camera with nothing recorded: no file is ever written.
private final class PracticeCamera: ObservableObject {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "practice.camera")
    private var configured = false

    func start() {
        let session = self.session
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.configured = true
                session.beginConfiguration()
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                session.commitConfiguration()
            }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        let session = self.session
        queue.async {
            if session.isRunning { session.stopRunning() }
        }
    }
}

private struct PracticeCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

import SwiftUI
import UIKit
import AVFoundation
import Contacts
import ContactsUI

/// "Call agent": the tenant films the home while the agent watches.
/// This is a demo. Real calling will come from the Beleef app's own calling service, which only has
/// to provide a `CallService` and switch `isDemo` off.
enum CallAgent {
    static let isDemo = true

    static func makeService() -> CallService { DemoCallService() }

    /// "1:05"
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// Keeps the digits and a leading plus.
    static func tidy(_ number: String) -> String {
        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.filter { $0.isNumber }
        return trimmed.hasPrefix("+") ? "+" + digits : digits
    }
}

/// The seam a real calling service fills in later.
protocol CallService: AnyObject {
    /// Called on the main thread when the other side has answered.
    var onConnected: (() -> Void)? { get set }
    func start(number: String)
    func end()
}

/// Pretends to connect after two seconds. Nothing leaves the phone.
final class DemoCallService: CallService {
    var onConnected: (() -> Void)?
    private var ended = false

    func start(number: String) {
        ended = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.ended else { return }
            self.onConnected?()
        }
    }

    func end() { ended = true }
}

/// Who is being called.
struct CallTarget: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var number: String

    var title: String { name.isEmpty ? number : name }
}

/// The button and, once tapped, the two ways to choose who to call. It opens in place, under the button.
struct CallAgentCard: View {
    var onCall: (CallTarget) -> Void
    @State private var open = false
    @State private var dialling = false
    @State private var number = ""
    @State private var pickContact = false
    @FocusState private var numberFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
                if !open { dialling = false; numberFocused = false }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "video")
                    Text("Call agent").font(.system(.body, weight: .semibold))
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text("Film the home while your agent watches live.")
                    .font(.system(.subheadline)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { numberFocused = false; pickContact = true } label: {
                    optionRow("person.crop.circle", "Choose from contacts")
                }
                .buttonStyle(.plain)
                Button {
                    dialling = true
                    numberFocused = true
                } label: {
                    optionRow("circle.grid.3x3", "Dial a number")
                }
                .buttonStyle(.plain)
                if dialling {
                    HStack(spacing: 10) {
                        TextField("Phone number", text: $number)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .focused($numberFocused)
                            .font(.system(.body))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
                        Button("Call") {
                            numberFocused = false
                            onCall(CallTarget(name: "", number: CallAgent.tidy(number)))
                        }
                        .font(.system(.callout, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Theme.ink, in: Capsule())
                        .disabled(CallAgent.tidy(number).count < 6)
                        .opacity(CallAgent.tidy(number).count < 6 ? 0.4 : 1)
                    }
                }
                if CallAgent.isDemo {
                    Text("Demo: the call isn't sent to anyone yet.")
                        .font(.system(.caption)).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .cardStyle()
        .sheet(isPresented: $pickContact) {
            ContactNumberPicker { name, picked in
                pickContact = false
                // Let the picker close before the call screen opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    onCall(CallTarget(name: name, number: picked))
                }
            } onCancel: {
                pickContact = false
            }
            .ignoresSafeArea()
        }
    }

    private func optionRow(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 24)
            Text(title).font(.system(.callout, weight: .medium))
            Spacer()
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// Apple's contact picker, showing phone numbers only. It needs no permission: the app only receives the number that is tapped.
struct ContactNumberPicker: UIViewControllerRepresentable {
    var onPick: (_ name: String, _ number: String) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        // Tapping a contact opens their numbers; tapping a number picks it.
        picker.predicateForSelectionOfContact = NSPredicate(value: false)
        picker.predicateForSelectionOfProperty = NSPredicate(format: "key == 'phoneNumbers'")
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: (String, String) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
            guard let phone = contactProperty.value as? CNPhoneNumber else { onCancel(); return }
            let contact = contactProperty.contact
            var name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            if name.isEmpty { name = contact.organizationName }
            onPick(name, phone.stringValue)
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { onCancel() }
    }
}

/// Runs the back camera for the call screen.
final class CallCamera: ObservableObject {
    let session = AVCaptureSession()
    @Published var denied = false
    private let queue = DispatchQueue(label: "beleef.call.camera")
    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.run() } else { self?.denied = true }
                }
            }
        default:
            denied = true
        }
    }

    private func run() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.configured = true
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.session.commitConfiguration()
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}

/// The camera picture, filling the screen.
struct CallCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// The live call: the tenant's camera, who they are calling, a timer and End call.
struct CallAgentScreen: View {
    let target: CallTarget
    var onEnd: () -> Void

    @StateObject private var camera = CallCamera()
    @State private var service: CallService = CallAgent.makeService()
    @State private var connected = false
    @State private var seconds = 0
    @State private var cueIndex = 0
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Reminders shown in turn while filming, as on the inspection recorder.
    private let cues = ["Turn on the lights", "Move slowly through each room", "Show the floors, walls and ceiling", "Zoom in on any damage"]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.denied {
                Text("Allow the camera in Settings to film for your agent.")
                    .font(.system(.callout))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(40)
            } else {
                CallCameraPreview(session: camera.session).ignoresSafeArea()
            }
            VStack(spacing: 10) {
                VStack(spacing: 4) {
                    Text(target.title).font(.system(.title3, weight: .semibold)).lineLimit(1)
                    if !target.name.isEmpty {
                        Text(target.number).font(.system(.footnote)).opacity(0.8).lineLimit(1)
                    }
                    Text(status).font(.system(.subheadline, weight: .medium)).monospacedDigit()
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if CallAgent.isDemo {
                    Text("Demo – the agent can't see this yet")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                }
                Spacer()
                if connected {
                    Text(cues[cueIndex % cues.count])
                        .font(.system(.subheadline, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }
                Button {
                    finish()
                } label: {
                    Text("End call")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .statusBarHidden(true)
        .onAppear {
            camera.start()
            service.onConnected = { connected = true }
            service.start(number: target.number)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            camera.stop()
            service.end()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(tick) { _ in
            guard connected else { return }
            seconds += 1
            if seconds % 6 == 0 { cueIndex += 1 }
        }
    }

    private var status: String {
        if !connected { return "Calling…" }
        return (CallAgent.isDemo ? "Connected (demo)" : "Connected") + " · " + CallAgent.clock(seconds)
    }

    private func finish() {
        service.end()
        camera.stop()
        onEnd()
    }
}

import Foundation
import SwiftUI

/// Whether the AI account works. When it runs out of credit or its key is refused, the app stops
/// sending requests (so nothing waits on calls that will fail), says so once, and everything falls
/// back to filling in by hand. Once a launch it quietly tries again, and carries on if that works.
final class AIStatus: ObservableObject, @unchecked Sendable {
    static let shared = AIStatus()
    static let bannerText = "AI analysis is paused: the AI account needs attention"
    private static let storeKey = "beleef.aiPaused"

    private let lock = NSLock()
    private var paused: Bool
    private var triedThisLaunch = false
    private var bannerShown = false
    /// The banner, on the main thread.
    @Published var showBanner = false

    init() {
        paused = UserDefaults.standard.bool(forKey: Self.storeKey)
    }

    var isPaused: Bool { lock.withLock { paused } }

    /// Whether a request may go out: always while the account works; once a launch while it is paused.
    func mayTry() -> Bool {
        lock.withLock {
            if !paused { return true }
            if triedThisLaunch { return false }
            triedThisLaunch = true
            return true
        }
    }

    /// Out of credit, or the key was refused.
    func noteAccountProblem() {
        lock.withLock {
            paused = true
            triedThisLaunch = true
        }
        UserDefaults.standard.set(true, forKey: Self.storeKey)
        DispatchQueue.main.async {
            guard !self.bannerShown else { return }
            self.bannerShown = true
            self.showBanner = true
        }
    }

    func noteWorking() {
        let was = lock.withLock { () -> Bool in
            let was = paused
            paused = false
            return was
        }
        guard was else { return }
        UserDefaults.standard.set(false, forKey: Self.storeKey)
        DispatchQueue.main.async { self.showBanner = false }
    }

    /// The quiet once-a-launch check, when the account was paused last time.
    func checkOnLaunch() async {
        guard isPaused, let key = InspectionAI.key else { return }
        _ = await ClaudeAPI.test(key: key, model: InspectionAI.model)
    }
}

/// The one-line banner across the top, shown once when the AI account stops working.
struct AIPausedBanner: View {
    @ObservedObject var status = AIStatus.shared

    var body: some View {
        VStack { banner }.animation(.easeInOut(duration: 0.25), value: status.showBanner)
    }

    @ViewBuilder private var banner: some View {
        if status.showBanner {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(AIStatus.bannerText)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    status.showBanner = false
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold))
                }
                .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(red: 0.55, green: 0.18, blue: 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                status.showBanner = false
            }
        }
    }
}

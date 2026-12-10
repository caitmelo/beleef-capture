import Network
import SwiftUI

/// Whether the phone can reach the internet right now. Everything is saved on the phone, so being
/// offline never loses work; this only decides what the few internet-only features say and do.
final class Connectivity: ObservableObject {
    enum State: Equatable { case online, weak, offline }

    static let shared = Connectivity()

    @Published private(set) var state: State = .online
    /// Goes up each time the connection comes back, so screens can run what was waiting.
    @Published private(set) var cameBack = 0

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "connectivity")
    private var reachable = true
    private var lastTimeout: Date?
    private var weakTimer: Timer?

    private static let lock = NSLock()
    private static var onlineNow = true

    /// Safe to read from any thread, for code that is about to make a request.
    static var isOnline: Bool {
        lock.lock(); defer { lock.unlock() }
        return onlineNow
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Connectivity.lock.lock()
            Connectivity.onlineNow = ok
            Connectivity.lock.unlock()
            DispatchQueue.main.async { self?.setReachable(ok) }
        }
        monitor.start(queue: queue)
    }

    private func setReachable(_ ok: Bool) {
        let was = reachable
        reachable = ok
        refresh()
        if ok, !was { cameBack += 1 }
    }

    private func refresh() {
        let weak = lastTimeout.map { Date().timeIntervalSince($0) < 60 } ?? false
        let next: State = !reachable ? .offline : (weak ? .weak : .online)
        if next != state { state = next }
    }

    /// Recent connection failures. One alone is not a weak connection (a single dropped request happens on
    /// good Wi-Fi); two within a minute are.
    private var failures: [Date] = []

    /// Network callers report a request that lost its connection. Shows "Weak connection" for a minute once
    /// it has happened twice within a minute.
    static func noteTimeout() {
        DispatchQueue.main.async {
            let c = Connectivity.shared
            let now = Date()
            c.failures = c.failures.filter { now.timeIntervalSince($0) < 60 } + [now]
            guard c.failures.count >= 2 else { return }
            c.lastTimeout = now
            c.refresh()
            c.weakTimer?.invalidate()
            c.weakTimer = Timer.scheduledTimer(withTimeInterval: 61, repeats: false) { _ in c.refresh() }
        }
    }

    /// A request that worked clears the warning early.
    static func noteSuccess() {
        DispatchQueue.main.async {
            let c = Connectivity.shared
            c.failures = []
            guard c.lastTimeout != nil else { return }
            c.lastTimeout = nil
            c.refresh()
        }
    }

    /// Reports the error if it was the connection's fault. Returns true when it was.
    @discardableResult
    static func note(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        switch code {
        // Not .timedOut: the AI reading a batch of video stills can simply take longer than the request allows,
        // which says nothing about the phone's connection (it showed "Weak connection" on good Wi-Fi).
        case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            noteTimeout()
            return true
        default:
            return false
        }
    }
}

/// A thin strip at the top of a screen while there is no connection or a poor one. Nothing when online.
private struct ConnectionTag: ViewModifier {
    @ObservedObject private var net = Connectivity.shared

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            if net.state != .online {
                HStack(spacing: 6) {
                    Image(systemName: net.state == .offline ? "wifi.slash" : "wifi.exclamationmark")
                    Text(net.state == .offline ? "Offline. Your work is saved on this phone." : "Weak connection")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Theme.ink)
            }
        }
    }
}

extension View {
    /// Shows "Offline" or "Weak connection" at the top of this screen when that is the case.
    func connectionTag() -> some View { modifier(ConnectionTag()) }
}

/// A caption under a button that only works with a connection. Nothing when online.
struct NeedsInternetNote: View {
    @ObservedObject private var net = Connectivity.shared
    /// What happens if it is used now, e.g. "It will be fetched when you're back online."
    var queued: String = ""

    var body: some View {
        if net.state == .offline {
            Text(queued.isEmpty ? "Needs internet" : "Needs internet. \(queued)")
                .font(.caption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Saved on this phone", shown after each save, fading to just the tick.
struct SavedTick: View {
    /// When the last save finished. Nil before the first one.
    var savedAt: Date?
    @State private var showText = false

    var body: some View {
        HStack(spacing: 4) {
            if savedAt != nil {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
                if showText { Text("Saved on this phone").font(.system(size: 11, weight: .medium)).transition(.opacity) }
            }
        }
        .foregroundStyle(Theme.muted)
        .accessibilityLabel(savedAt == nil ? "" : "Saved on this phone")
        .onChange(of: savedAt) { _, _ in
            withAnimation(.easeOut(duration: 0.2)) { showText = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation(.easeOut(duration: 0.5)) { showText = false }
            }
        }
    }
}

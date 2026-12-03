import SwiftUI

// MARK: - How to scan

/// The cards shown before a scan (until "Don't show this again" is ticked) and in Settings → Help.
struct ScanGuideCards: View {
    private struct Card: Identifiable {
        var id: Int
        var symbol: String
        var title: String
        var detail: String
    }

    private let cards = [
        Card(id: 1, symbol: "door.left.hand.open", title: "Each floor ends where it started",
             detail: "1. Start inside at the front door. 2. Walk every room on the floor and finish back where you started on that floor. 3. On the next floor, do the same from where you come in. Finishing upstairs is fine: no need to walk back down. Step out onto balconies and into the yard as you come to them. Outside, just keep walking and filming; the yard is recorded by itself."),
        Card(id: 2, symbol: "figure.walk", title: "Walk slowly along each wall",
             detail: "Point the iPhone at the wall from floor to ceiling and keep moving at a slow, steady pace. Outside, walk along fences and around pools and garden beds."),
        Card(id: 3, symbol: "lightbulb", title: "Open doors and turn on lights",
             detail: "Do this before you start, so you can walk the whole home in one go."),
        Card(id: 4, symbol: "map", title: "Finish when the map shows no red dots",
             detail: "The small map shows the walls so far. A red dot is a wall end the scanner hasn't joined up yet."),
        Card(id: 5, symbol: "stairs", title: "Floors, balconies and things to label",
             detail: "Floors are tracked by themselves: walk up or down the stairs and the app starts or carries on with that floor. A few steps down to a sunken room stay on the same floor. Balconies and the yard are recorded when you step out. To name something the scanner won't know, like a fireplace or an indoor garden, press and hold on it and type or say what it is. If the scan loses its place on the stairs, tap Continue from here: floors are kept separate and lined up for you. If the iPhone gets hot, tap Pause and carry on when it has cooled."),
    ]

    var body: some View {
        VStack(spacing: 12) {
            ForEach(cards) { card in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: card.symbol)
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(Theme.paper, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(card.id). \(card.title)").font(.headline)
                        Text(card.detail).font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .cardStyle()
            }
        }
    }
}

// MARK: - Before filming

/// Shown before the camera opens: the guide the first time, then the permission tick.
/// `proceed` is called with the record once the box is ticked; closing the sheet any other way cancels.
struct BeforeFilmingSheet: View {
    /// "scan" or "inspection", for the wording.
    var purpose: String
    /// Show the three how-to-scan cards first.
    var showGuide: Bool
    var name: String
    /// For a scan: "" for no inspection report, or the kind to make from the same walk. Nil hides the row.
    var inspectionKind: Binding<String>? = nil
    var proceed: (FilmingConsent) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var onGuide = true
    @State private var ticked = false
    /// "Don't show this again" on the how-to-scan card. The card is always in Settings → Help.
    @AppStorage("hideScanGuide") private var hideGuide = false
    /// A scan shows the route card until the user says not to; an inspection only the first time.
    private var wantsGuide: Bool { purpose == "scan" ? !skipGuide : showGuide }
    /// Read once as the sheet opens, so ticking the box doesn't flip the page under the finger.
    @State private var skipGuide = UserDefaults.standard.bool(forKey: "hideScanGuide")
    /// Heat, charger and battery, checked as the sheet opens and every few seconds after.
    @State private var heat = BeforeFilmingSheet.heatAdvice()
    private let heatClock = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    static func heatAdvice() -> ThermalPolicy.BeforeScan {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        let charging = state == .charging || state == .full
        let level = ScanViewController.heatLevel(ProcessInfo.processInfo.thermalState)
        return ThermalPolicy.beforeScan(level, charging: charging, battery: UIDevice.current.batteryLevel)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if wantsGuide && onGuide {
                        Text("How to scan").font(Theme.title(28))
                        ScanGuideCards()
                        if purpose == "scan" {
                            Button { hideGuide.toggle() } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: hideGuide ? "checkmark.square.fill" : "square").font(.system(size: 20))
                                    Text("Don't show this again").font(.system(size: 15))
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(Theme.ink)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text("Before you film").font(Theme.title(28))
                        Text("This \(purpose) records video inside the property. The video stays on this iPhone unless you share it.")
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { ticked.toggle() } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: ticked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 24))
                                    .foregroundStyle(Theme.ink)
                                Text("I have permission to film inside this property")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(16)
                            .cardStyle()
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(ticked ? .isSelected : [])
                        Text("Saved with this \(purpose) as confirmed by \(name), with today's date and time.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let inspectionKind {
                            // Asked now, so nothing interrupts between the scan and the finished plan.
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Also make an inspection report from this scan")
                                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Picker("Inspection report", selection: inspectionKind) {
                                    Text("None").tag("")
                                    ForEach(InspectionKind.allCases) { Text($0.title).tag($0.rawValue) }
                                }
                                .pickerStyle(.segmented)
                                Text(inspectionKind.wrappedValue.isEmpty
                                     ? "Just the floor plan."
                                     : "It opens when you've finished the floor plan. No need to film again.")
                                    .font(.footnote).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(16)
                            .cardStyle()
                        }
                        PropertyTypeRow()
                    }
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if wantsGuide && onGuide {
                        Button("Next") { onGuide = false }.buttonStyle(PrimaryButton())
                    } else {
                        // A full or flat phone is said before the walk, not found out half way through.
                        if heat.blocked {
                            // Too hot to start: a live line that clears itself as the phone cools.
                            HStack(spacing: 10) {
                                ProgressView()
                                Text((heat.advice ?? "Too hot to scan safely — wait until it cools") + ". Checking as it cools…")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        } else if let line = DeviceReadiness.storage.message ?? heat.advice ?? DeviceReadiness.battery.message {
                            Text(line).font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button("Start filming") {
                            proceed(FilmingConsent(by: name))
                            dismiss()
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(!ticked || DeviceReadiness.storage.blocks || heat.blocked)
                        .opacity(ticked && !DeviceReadiness.storage.blocks && !heat.blocked ? 1 : 0.4)
                    }
                }
                .padding(20)
                .background(Theme.paper)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onReceive(heatClock) { _ in heat = BeforeFilmingSheet.heatAdvice() }
        }
    }
}

// MARK: - Accuracy

/// "Scanned", "Partly estimated" or "Calibrated". Tap for one line on what it means.
struct AccuracyTag: View {
    var accuracy: ScanAccuracy
    @State private var explained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { explained.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                    Text(accuracy.title).font(.footnote.weight(.semibold))
                    Image(systemName: "info.circle").font(.system(size: 12))
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.white, in: Capsule())
                .overlay(Capsule().stroke(Theme.line))
            }
            .buttonStyle(.plain)
            if explained {
                Text(accuracy.explanation).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var symbol: String {
        switch accuracy {
        case .scanned: return "checkmark.circle"
        case .partlyEstimated: return "exclamationmark.circle"
        case .calibrated: return "ruler"
        }
    }
}

// MARK: - Help

struct HelpScreen: View {
    private struct Question: Identifiable {
        var id: Int
        var ask: String
        var answer: String
    }

    private let questions = [
        Question(id: 1, ask: "Why is a room marked approximate?",
                 answer: "The scanner couldn't read every wall of that room, so the app finished it and estimated the missing wall. The room is listed in a red box before you save and when you export."),
        Question(id: 2, ask: "How do I fix a room's size?",
                 answer: "Tap the room's name in the red box, then choose Scan this room to scan only that room, or type its width and depth. On the plan you can also tap any wall and type its length."),
        Question(id: 3, ask: "How do I share a plan?",
                 answer: "After a scan, tap Share on the finished plan. For a saved home, open it, tap Next, then PDF or PNG."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("How to scan").font(Theme.title(22))
                ScanGuideCards()
                Text("Questions").font(Theme.title(22)).padding(.top, 6)
                VStack(spacing: 12) {
                    ForEach(questions) { q in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(q.ask).font(.headline)
                            Text(q.answer).font(.subheadline).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    }
                }
                Text("Beleef Capture \(AppInfo.version) (\(AppInfo.build))")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Help")
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
}

/// The phone's free space and battery, read when asked.
enum DeviceReadiness {
    static var freeBytes: Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let n = v.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        if let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]), let n = v.volumeAvailableCapacity { return Int64(n) }
        return nil
    }

    static var storage: CaptureGuard.Verdict { CaptureGuard.storage(freeBytes: freeBytes) }

    static var battery: CaptureGuard.Verdict {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        return CaptureGuard.battery(level: Double(UIDevice.current.batteryLevel), charging: state == .charging || state == .full)
    }
}

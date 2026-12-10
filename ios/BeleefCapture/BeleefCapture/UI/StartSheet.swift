import CoreLocation
import MapKit
import SwiftUI

/// What the Start sheet hands back: where, and what to do there.
struct StartChoice: Identifiable, Equatable {
    let id = UUID()
    var address: String
    var job: StartJob
    var kind: InspectionKind
    /// Open the layout sheet even though a layout is remembered for the address.
    var changeLayout = false

    /// The address split for the floor plan: street, then the rest.
    var lines: (String, String) {
        let parts = address.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }
}

/// The one Start button, shared by both tabs: the sheet is asked for here, and the choice made in
/// it waits here until the tab that runs it (scan or inspection) picks it up.
@MainActor
final class StartCenter: ObservableObject {
    static let shared = StartCenter()
    @Published var asking = false
    @Published var pending: StartChoice?

    /// Hands the pending choice to the caller once, if it is the caller's kind of job.
    func take(scans: Bool) -> StartChoice? {
        guard let p = pending, p.job.scans == scans else { return nil }
        pending = nil
        return p
    }
}

/// The big black Start button at the top of both tabs.
struct StartButton: View {
    var title = "Start"
    var icon = "play.fill"

    var body: some View {
        Button { StartCenter.shared.asking = true } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.system(size: 22, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Asks for the address and what to do")
    }
}

/// Asks only the address and what to do. The inspection kind is worked out from the address;
/// everything else uses last time's choices.
struct StartSheet: View {
    var start: (StartChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var properties = PropertyStore.shared
    @StateObject private var finder = AddressFinder()
    @AppStorage("startJob") private var jobRaw = ""
    @State private var address = ""
    /// Picked by hand; nil uses the guess.
    @State private var picked: InspectionKind?
    @State private var changeLayout = false
    @FocusState private var typing: Bool

    private var job: StartJob {
        let saved = StartJob(rawValue: jobRaw) ?? .floorPlan
        return saved.scans && !Device.canScan ? .inspection : saved
    }
    private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var guess: KindGuess { StartInference.kind(for: properties.property(forAddress: trimmed)) }
    private var kind: InspectionKind { picked ?? guess.kind }
    private var layoutKnown: Bool { LayoutMemory.remembered(for: trimmed) != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    addressSection
                    jobSection
                    if job.inspects, !trimmed.isEmpty { kindSection }
                    if job.inspects, layoutKnown { layoutLine }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { goButton }
            .navigationTitle("Start")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Theme.ink)
        .onChange(of: address) { _, text in
            finder.search(text)
            picked = nil
            changeLayout = false
        }
        .onChange(of: finder.located) { _, found in
            if let found, !found.isEmpty { address = found }
        }
        .onAppear { typing = true }
    }

    private var addressSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Address").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
            TextField("Street address", text: $address)
                .textContentType(.fullStreetAddress)
                .focused($typing)
                .submitLabel(.done)
                .fieldStyle()
            AddressSuggestions(recent: StartInference.recentAddresses(properties.properties, matching: trimmed),
                               found: finder.results, current: trimmed) { chosen in
                address = chosen
                typing = false
            }
            Button { finder.locate() } label: {
                Label(finder.locating ? "Finding you…" : "Use my location", systemImage: "location")
                    .font(.system(size: 15, weight: .medium))
                    .frame(minHeight: 40)
            }
            .disabled(finder.locating)
            if let problem = finder.problem {
                Text(problem).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var jobSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What to do").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(StartJob.allCases) { j in
                    ChoiceBox(title: j.title, on: job == j) { jobRaw = j.rawValue }
                        .disabled(j.scans && !Device.canScan)
                        .opacity(j.scans && !Device.canScan ? 0.4 : 1)
                }
            }
            if !Device.canScan {
                Text("Floor plans need an iPhone Pro.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    /// The kind worked out from the address, with the alternatives a tap away.
    private var kindSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Inspection").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach([guess.kind] + guess.alternatives) { k in
                    ChoiceBox(title: k.title, on: kind == k) { picked = k }
                }
            }
            Text(guess.reason).font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    /// A repeat visit: the layout sheet is skipped.
    private var layoutLine: some View {
        HStack(spacing: 4) {
            Text(changeLayout ? "Layout will be asked" : "Same layout as last time")
                .foregroundStyle(Theme.ink)
            Text("·").foregroundStyle(Theme.muted)
            Button(changeLayout ? "Keep" : "Change") { changeLayout.toggle() }
                .font(.footnote.weight(.semibold))
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var goButton: some View {
        Button("Start") {
            let choice = StartChoice(address: trimmed, job: job, kind: kind, changeLayout: changeLayout)
            dismiss()
            start(choice)
        }
        .buttonStyle(PrimaryButton())
        .disabled(trimmed.isEmpty)
        .opacity(trimmed.isEmpty ? 0.4 : 1)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.paper)
    }
}

/// One of a row of equal boxes, the chosen one outlined in black.
struct ChoiceBox: View {
    var title: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? Theme.ink : Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Theme.ink : Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Recent addresses first, then what the map finds, without repeats or the address already typed.
private struct AddressSuggestions: View {
    var recent: [String]
    var found: [String]
    var current: String
    var pick: (String) -> Void

    struct Row: Hashable {
        var text: String
        var recent: Bool
    }

    private var rows: [Row] {
        var seen = Set([ConditionReport.addressKey(current)])
        var out: [Row] = []
        for a in recent where seen.insert(ConditionReport.addressKey(a)).inserted { out.append(Row(text: a, recent: true)) }
        for a in found where seen.insert(ConditionReport.addressKey(a)).inserted { out.append(Row(text: a, recent: false)) }
        return Array(out.prefix(6))
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(rows, id: \.text) { row in
                    Button { pick(row.text) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: row.recent ? "clock.arrow.circlepath" : "mappin")
                                .font(.system(size: 13)).foregroundStyle(Theme.muted).frame(width: 18)
                            Text(row.text).font(.system(size: 15)).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
        }
    }
}

/// Address autocomplete (MapKit) and "Use my location" (one fix, reverse geocoded).
final class AddressFinder: NSObject, ObservableObject, MKLocalSearchCompleterDelegate, CLLocationManagerDelegate {
    @Published var results: [String] = []
    @Published var located: String?
    @Published var locating = false
    @Published var problem: String?
    private let completer = MKLocalSearchCompleter()
    private let manager = CLLocationManager()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func search(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.count < 3 {
            results = []
            return
        }
        completer.queryFragment = t
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let found = completer.results.prefix(5).map { r in r.subtitle.isEmpty ? r.title : "\(r.title), \(r.subtitle)" }
        DispatchQueue.main.async { self.results = Array(found) }
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        DispatchQueue.main.async { self.results = [] }
    }

    func locate() {
        problem = nil
        switch manager.authorizationStatus {
        case .denied, .restricted:
            problem = "Location is off for this app. Type the address instead."
        case .notDetermined:
            locating = true
            manager.requestWhenInUseAuthorization()
        default:
            locating = true
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard locating else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            locating = false
            problem = "Location is off for this app. Type the address instead."
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        CLGeocoder().reverseGeocodeLocation(location) { marks, _ in
            let mark = marks?.first
            let line1 = [mark?.subThoroughfare, mark?.thoroughfare].compactMap { $0 }.joined(separator: " ")
            let line2 = [mark?.locality, mark?.administrativeArea, mark?.postalCode].compactMap { $0 }.joined(separator: " ")
            let text = [line1, line2].filter { !$0.isEmpty }.joined(separator: ", ")
            DispatchQueue.main.async {
                self.locating = false
                if text.isEmpty {
                    self.problem = "The address couldn't be found here. Type it instead."
                } else {
                    self.located = text
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.locating = false
            self.problem = "Your location couldn't be found. Type the address instead."
        }
    }
}

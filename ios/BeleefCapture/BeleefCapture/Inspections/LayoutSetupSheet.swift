import SwiftUI

/// Before filming: how many bedrooms, bathrooms, ensuites and toilets, and which other areas the
/// property has. The report's areas are built from this, with the reference report's names, and
/// shown for the agent to confirm. The layout is remembered for the address.
struct LayoutSetupSheet: View {
    let address: String
    /// Where the starting layout came from, in a few words.
    let source: String
    let confirm: (PropertyLayout) -> Void
    let cancel: () -> Void
    @State private var layout: PropertyLayout
    @State private var newOther = ""

    init(address: String, initial: PropertyLayout, source: String,
         confirm: @escaping (PropertyLayout) -> Void, cancel: @escaping () -> Void) {
        self.address = address
        self.source = source
        self.confirm = confirm
        self.cancel = cancel
        _layout = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AreaType.allCases.filter(\.isCounted)) { type in counter(type) }
                } header: {
                    Text("Rooms")
                } footer: {
                    Text(source)
                }
                Section("Other areas") {
                    ForEach(AreaType.allCases.filter { !$0.isCounted && $0 != .other }) { type in counter(type) }
                    othersList
                }
                Section("The report will have these \(layout.areas.count) areas") {
                    AreaPreviewList(names: layout.areaNames)
                }
            }
            .navigationTitle("Property layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { confirm(layout) }.disabled(layout.areas.isEmpty)
                }
            }
        }
    }

    private func counter(_ type: AreaType) -> some View {
        LayoutCounterRow(title: type.setupTitle, value: Binding(get: { layout.count(type) }, set: { layout.set(type, $0) }))
    }

    @ViewBuilder
    private var othersList: some View {
        ForEach(layout.others, id: \.self) { name in
            HStack {
                Text(name)
                Spacer()
                Button(role: .destructive) { layout.others.removeAll { $0 == name } } label: {
                    Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .accessibilityLabel("Remove \(name)")
            }
        }
        HStack {
            TextField("Add an area, e.g. Sunroom", text: $newOther)
                .submitLabel(.done)
                .onSubmit { addOther() }
            Button("Add") { addOther() }
                .disabled(newOther.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func addOther() {
        let name = RoomMatcher.tidyName(newOther)
        guard !name.isEmpty, !layout.others.contains(name) else { return }
        layout.others.append(name)
        newOther = ""
    }
}

/// "Bedrooms   −  3  +", from 0 to 10.
struct LayoutCounterRow: View {
    let title: String
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer()
            stepButton("minus", enabled: value > 0) { value -= 1 }
            Text(value == 0 ? "None" : "\(value)")
                .font(.system(.callout, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 44)
                .foregroundStyle(value == 0 ? Theme.muted : Theme.ink)
            stepButton("plus", enabled: value < PropertyLayout.maxCount) { value += 1 }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            if direction == .increment, value < PropertyLayout.maxCount { value += 1 }
            if direction == .decrement, value > 0 { value -= 1 }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(.subheadline, weight: .bold))
                .frame(width: 36, height: 36)
                .background(Theme.ink.opacity(enabled ? 0.08 : 0.03), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .foregroundStyle(enabled ? Theme.ink : Theme.muted)
    }
}

/// The areas the layout makes, as small capsules that wrap.
struct AreaPreviewList: View {
    let names: [String]

    var body: some View {
        if names.isEmpty {
            Text("No areas yet. Add at least one.").foregroundStyle(Theme.muted)
        } else {
            Text(names.joined(separator: " · "))
                .font(.system(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Where a new inspection's layout starts: the last one used at this address, the floor plan scan
/// of the same address, or a usual house.
enum LayoutStart {
    @MainActor
    static func initial(address: String, projects: [Project]) -> (layout: PropertyLayout, source: String) {
        if let remembered = LayoutMemory.remembered(for: address) {
            return (remembered, "Remembered from the last inspection at this address.")
        }
        let match = projects.map { p in
            (project: p, likeness: ConditionReport.addressLikeness([p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", "), address))
        }
        .filter { $0.likeness >= 0.6 }
        .max { $0.likeness < $1.likeness }
        if let project = match?.project {
            let kinds = project.floors.flatMap { $0.rooms.map(\.kind) }
            if !kinds.isEmpty {
                return (PropertyLayout.from(roomKinds: kinds), "From the floor plan scan of this address. Check the numbers.")
            }
        }
        return (PropertyLayout.typical, "Set the number of each room to match the property.")
    }
}

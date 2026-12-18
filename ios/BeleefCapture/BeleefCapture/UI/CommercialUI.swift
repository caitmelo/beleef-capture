import SwiftUI

// The few controls commercial premises add: the choice before a scan, office room chips,
// the NLA switch on a room, and the area card in Export.

/// "Property type: Residential | Commercial" on the step before the camera opens.
/// The choice is remembered for the next scan.
struct PropertyTypeRow: View {
    @AppStorage(PropertyType.defaultsKey) private var raw = PropertyType.residential.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Property type")
                .font(.system(.callout, weight: .semibold)).foregroundStyle(Theme.ink)
            Picker("Property type", selection: $raw) {
                ForEach(PropertyType.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Text(raw == PropertyType.commercial.rawValue
                 ? "Offices, shops and warehouses: office room names, and lettable area (NLA) on the plan. Walk the outside walls first, then cross big open areas every few metres. Scan a large floor in zones: pause between them, or add a zone later with Scan another room."
                 : raw == PropertyType.apartment.rawValue
                 ? "Just the unit: the building's corridor and lift lobby are left off the plan, and the balcony is counted on its own line."
                 : "Houses and townhouses.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .cardStyle()
    }
}

extension PropertyType {
    /// The type chosen before the last scan.
    static var remembered: PropertyType {
        PropertyType(rawValue: UserDefaults.standard.string(forKey: PropertyType.defaultsKey) ?? "") ?? .residential
    }
}

extension EditorModel {
    /// Sets a room's commercial kind, and names and numbers it.
    func setCommercialKind(_ id: UUID, _ kind: CommercialKind) {
        edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            f.setCommercial(kind, at: i)
            f.renumberCommercialRooms()
        }
    }

    func setExcludedFromNLA(_ id: UUID, _ excluded: Bool) {
        edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            f.rooms[i].nlaExcluded = excluded
        }
    }

    /// Residential or commercial for this plan. Rooms the app named itself are renamed to suit.
    func setProperty(_ type: PropertyType) {
        guard type != project.property else { return }
        editProject { p in
            p.setProperty(type)
            for i in p.floors.indices { p.floors[i].useOfficeFurniture(type == .commercial) }
        }
        show(type == .commercial ? "Commercial: office room names and NLA." : "Residential: home room names and Internal Size.")
    }
}

/// One row of office room kinds in the room panel, and whether the room counts towards the NLA.
struct CommercialRoomChips: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @Binding var name: String

    var body: some View {
        if let room = model.floor.rooms.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(CommercialKind.allCases) { kind in
                            let on = room.commercial == kind
                            Button {
                                model.setCommercialKind(id, kind)
                                name = model.floor.rooms.first(where: { $0.id == id })?.name ?? name
                            } label: {
                                Text(kind.title)
                                    .font(.system(.footnote, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? Color.white : Theme.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(on ? Theme.ink : Color.white, in: Capsule())
                                    .overlay(Capsule().stroke(Color(white: 0.87)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Toggle("Count in NLA", isOn: Binding(get: { !room.isExcludedFromNLA },
                                                     set: { model.setExcludedFromNLA(id, !$0) }))
                    .font(.system(.subheadline))
                    .tint(Theme.ink)
            }
        }
    }
}

/// Export's card for a commercial plan: which area is printed, and the area schedule.
struct CommercialAreaCard: View {
    @ObservedObject var model: EditorModel
    var changed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lettable area").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
            Picker("Area shown", selection: Binding(get: { model.project.basis }, set: { v in
                model.editProject { $0.basis = v }
                changed()
            })) {
                ForEach(AreaBasis.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("NLA \(Int(model.project.netLettableArea.rounded())) m² · GLA \(Int(model.project.grossLettableArea.rounded())) m². To leave a room out of the NLA, tap it on the plan and switch off Count in NLA.")
                .font(.caption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Area schedule on the sheet", isOn: Binding(get: { model.project.showAreaTable }, set: { v in
                model.editProject { $0.showAreaTable = v }
                changed()
            }))
            .font(.subheadline)
            .tint(Theme.ink)
            Text("Approximate. Have lettable areas confirmed by a surveyor before they are relied on for a lease.")
                .font(.caption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

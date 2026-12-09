import Foundation

// The structured export of an inspection: the report, the property it belongs to and the changes
// since the ingoing report, with stable keys for every area and item and the file name of every
// photo. This is what the Beleef app or server will take in to host real links later; the
// interactive web page carries the same JSON inside it. The schema is described in
// docs/inspection-data-schema.md. Bump `version` for any change that is not purely additive.
// Pure Foundation, tested with `swift test`.

public struct InspectionExport: Codable, Equatable, Sendable {
    public static let schemaName = "beleef.inspection-export"
    public static let version = 1

    public var schema: String
    public var schemaVersion: Int
    public var exportedAt: Date
    public var generator: String
    public var property: ExportProperty?
    public var report: ExportReport
    /// Changes since the ingoing report, across the tenancy (empty when there is nothing to compare with).
    public var changes: [Change]
    /// Every photo the report and the changes refer to.
    public var photos: [ExportPhoto]

    public init(report: ExportReport, property: ExportProperty?, changes: [Change], photos: [ExportPhoto], now: Date = Date()) {
        self.schema = InspectionExport.schemaName
        self.schemaVersion = InspectionExport.version
        self.exportedAt = now
        self.generator = "Beleef Capture (iOS)"
        self.property = property
        self.report = report
        self.changes = changes
        self.photos = photos
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func json() -> Data? { try? InspectionExport.encoder.encode(self) }
}

public struct ExportProperty: Codable, Equatable, Sendable {
    public var id: String
    public var address: String
    public var addressKey: String
    public var beleefPropertyID: String?
    public var tenancies: [TenancyRecord]
    public var inspections: [ExportInspection]
    public var floorPlanIDs: [UUID]

    public init(_ p: PropertyRecord) {
        id = p.id
        address = p.address
        addressKey = p.addressKey
        beleefPropertyID = p.beleefPropertyID
        tenancies = p.tenancies
        inspections = p.inspections.map(ExportInspection.init)
        floorPlanIDs = p.floorPlanIDs
    }
}

public struct ExportInspection: Codable, Equatable, Sendable {
    public var reportID: UUID
    public var kind: InspectionKind
    public var label: String
    public var date: Date
    public var tenancyID: UUID?
    public var finalised: Bool
    public init(_ e: InspectionEntry) {
        reportID = e.reportID
        kind = e.kind
        label = e.label
        date = e.date
        tenancyID = e.tenancyID
        finalised = e.finalised
    }
}

public struct ExportState: Codable, Equatable, Sendable {
    public var clean: Tri
    public var undamaged: Tri
    public var working: Tri
    public var comment: String
    public var tenantAgrees: Tri
    public var tenantComment: String
    public init(_ s: ItemState) {
        clean = s.clean
        undamaged = s.undamaged
        working = s.working
        comment = s.comment
        tenantAgrees = s.tenantAgrees
        tenantComment = s.tenantComment
    }
    public var isEmpty: Bool { !ItemState(clean: clean, undamaged: undamaged, working: working, comment: comment).isChecked && comment.isEmpty }
}

public struct ExportItem: Codable, Equatable, Sendable {
    /// `ComparisonKeys.itemKey`, unique within the area.
    public var key: String
    public var id: UUID
    public var name: String
    /// START of tenancy (ingoing, and periodic) and END (outgoing). Nil when nothing was recorded.
    public var start: ExportState?
    public var end: ExportState?
    public var notInspected: Bool
    public var notApplicable: Bool
    /// Photo ids, in `InspectionExport.photos`.
    public var photoIDs: [UUID]
}

public struct ExportArea: Codable, Equatable, Sendable {
    /// `ComparisonKeys.areaKey`, unique within the report.
    public var key: String
    public var id: UUID
    public var name: String
    public var notApplicable: Bool
    public var items: [ExportItem]
    /// Photos of the room not attached to one item.
    public var photoIDs: [UUID]
}

/// An area of a routine (periodic) report, as printed.
public struct ExportRoutineArea: Codable, Equatable, Sendable {
    /// "area-kitchen", or "area-<slug>" for an area the inspector added.
    public var key: String
    public var name: String
    public var note: String
    public var changed: Tri
    public var needsWork: Tri
    public var bondClaim: Tri
    public var notApplicable: Bool
    public var photoIDs: [UUID]
}

public struct ExportReport: Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: InspectionKind
    /// "Ingoing", "Periodic 2", "Outgoing".
    public var label: String
    public var title: String
    public var address: String
    public var createdAt: Date
    public var finalisedAt: Date?
    public var finalHash: String?
    public var inspectedBy: String?
    public var tenants: [String]
    /// The ingoing report an outgoing one was started from.
    public var comparedWith: UUID?
    public var areas: [ExportArea]
    /// Periodic reports only: the areas as the routine report prints them.
    public var routineAreas: [ExportRoutineArea]?
    public var recommendations: String?
}

public struct ExportPhoto: Codable, Equatable, Sendable {
    public var id: UUID
    public var reportID: UUID
    /// The file in the report's photos folder on the phone.
    public var fileName: String
    /// Where the file is in an exported bundle: "photos/<reportID>/<fileName>".
    public var path: String
    public var takenAt: Date?
    public var caption: String
    public var phase: ReportPhase
    public var areaKey: String?
    public var itemKey: String?
    /// "Kitchen · Oven", for the web page.
    public var label: String

    public static func path(reportID: UUID, fileName: String) -> String { "photos/\(reportID.uuidString)/\(fileName)" }
}

extension InspectionExport {
    /// The export of a report, with its property and the changes since the ingoing report.
    public static func make(report r: ConditionReport, property: PropertyRecord?, changes: [Change], now: Date = Date()) -> InspectionExport {
        var photos: [ExportPhoto] = []
        var seen = Set<String>()
        func add(_ p: ReportPhoto, reportID: UUID, areaKey: String?, itemKey: String?, label: String) {
            let key = reportID.uuidString + "/" + p.fileName
            guard !seen.contains(key) else { return }
            seen.insert(key)
            photos.append(ExportPhoto(id: p.id, reportID: reportID, fileName: p.fileName, path: ExportPhoto.path(reportID: reportID, fileName: p.fileName),
                                      takenAt: p.takenAt, caption: p.caption, phase: p.phase, areaKey: areaKey, itemKey: itemKey, label: label))
        }
        let areaKeys = r.areaKeysByRoom
        var areas: [ExportArea] = []
        for room in r.rooms {
            let areaKey = areaKeys[room.id] ?? ComparisonKeys.areaKey(room.name)
            let itemKeys = r.itemKeysByItem(in: room)
            var items: [ExportItem] = []
            for item in room.items {
                let key = itemKeys[item.id] ?? ComparisonKeys.itemKey(item.name)
                // A photo whose row name wasn't checked against the picture isn't shared under that row.
                let shown = item.photos.filter(\.labelShown)
                for p in shown { add(p, reportID: r.id, areaKey: areaKey, itemKey: key, label: "\(room.name) · \(item.title)") }
                let start = ExportState(item.start), end = ExportState(item.end)
                items.append(ExportItem(key: key, id: item.id, name: item.name, start: start.isEmpty ? nil : start, end: end.isEmpty ? nil : end,
                                        notInspected: r.isNotInspected(item), notApplicable: r.isRowNotApplicable(item),
                                        photoIDs: shown.map(\.id)))
            }
            for p in room.loosePhotos { add(p, reportID: r.id, areaKey: areaKey, itemKey: nil, label: room.name) }
            areas.append(ExportArea(key: areaKey, id: room.id, name: room.name, notApplicable: r.isNotApplicable(room), items: items,
                                    photoIDs: room.loosePhotos.map(\.id)))
        }
        var routine: [ExportRoutineArea]?
        var recommendations: String?
        if r.usesRoutineFormat {
            let views = r.routineAreas(previous: nil)
            routine = views.map { a in
                let key = "area-" + (a.kind?.rawValue ?? ComparisonKeys.slug(a.name))
                for p in a.photos { add(p, reportID: r.id, areaKey: key, itemKey: nil, label: a.name) }
                return ExportRoutineArea(key: key, name: a.name, note: a.note, changed: a.changed, needsWork: a.needsWork,
                                         bondClaim: a.bondClaim, notApplicable: a.notApplicable, photoIDs: a.photos.map(\.id))
            }
            recommendations = r.routineRecommendations(views)
        }
        for c in changes {
            for side in [c.before, c.after, c.firstSeen].compactMap({ $0 }) {
                for p in side.photos {
                    add(p, reportID: side.point.reportID, areaKey: c.areaKey, itemKey: c.itemKey,
                        label: "\(c.title) · \(side.point.label) \(Comparison.dateText(side.point.date))")
                }
            }
        }
        let entry = property?.inspections.first { $0.reportID == r.id }
        let tenants = r.tenants.map(\.name).filter { !$0.isEmpty }
        let report = ExportReport(id: r.id, kind: r.kind, label: entry?.label ?? r.kind.title, title: r.displayTitle, address: r.address,
                                  createdAt: r.createdAt, finalisedAt: r.finalisedAt, finalHash: r.finalHash,
                                  inspectedBy: r.edgeData.inspectedBy, tenants: tenants, comparedWith: r.comparedWith,
                                  areas: areas, routineAreas: routine, recommendations: recommendations)
        return InspectionExport(report: report, property: property.map(ExportProperty.init), changes: changes, photos: photos, now: now)
    }
}

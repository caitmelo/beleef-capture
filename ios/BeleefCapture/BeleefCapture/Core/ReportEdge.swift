import Foundation

// The cases a real inspection throws up that the printed form has no box for. Pure Foundation.

/// One piece of furniture or equipment let with the premises.
public struct InventoryItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var count: Int
    public var condition: String
    public var photo: ReportPhoto?
    public init(id: UUID = UUID(), name: String = "", count: Int = 1, condition: String = "", photo: ReportPhoto? = nil) {
        self.id = id
        self.name = name
        self.count = count
        self.condition = condition
        self.photo = photo
    }
}

/// Keys, remotes and swipe cards handed over.
public struct KeyItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: String
    public var count: Int
    public var photo: ReportPhoto?
    public init(id: UUID = UUID(), kind: String = "", count: Int = 1, photo: ReportPhoto? = nil) {
        self.id = id
        self.kind = kind
        self.count = count
        self.photo = photo
    }
    public static let suggestions = ["Front door key", "Back door key", "Security door key", "Window key", "Garage remote",
                                     "Building swipe or fob", "Letterbox key", "Storage cage key", "Alarm code given"]
}

/// One tenant on the report: who they are and whether they signed.
public struct TenantParty: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var signature: ReportSignature
    /// "" when signed or still to sign; otherwise why there is no signature ("Not present", "Declined to sign").
    public var notSigned: String
    public var notSignedOn: String
    public var comment: String
    public init(id: UUID = UUID(), name: String = "", signature: ReportSignature = ReportSignature(), notSigned: String = "",
                notSignedOn: String = "", comment: String = "") {
        self.id = id
        self.name = name
        self.signature = signature
        self.notSigned = notSigned
        self.notSignedOn = notSignedOn
        self.comment = comment
    }
    /// Signed, or the reason there is no signature has been recorded.
    public var isSettled: Bool { signature.isSigned || !notSigned.isEmpty }
    public static let reasons = ["Not present", "Declined to sign"]
}

/// What the tenant says about one row, beside the agent's answer.
public struct TenantRowNote: Codable, Equatable, Sendable {
    public var comment: String
    public var photo: ReportPhoto?
    public init(comment: String = "", photo: ReportPhoto? = nil) {
        self.comment = comment
        self.photo = photo
    }
}

/// One stretch of filming. A report filmed in two goes has two.
public struct ReportClip: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Seconds into the joined video where this stretch starts.
    public var start: Double
    public var seconds: Double
    public var filmedAt: Date
    /// When filming of this stretch began, by the clock. Nil for stretches saved before this was kept:
    /// they ended at `filmedAt`. A video from the library starts at its own date.
    public var startedAt: Date?
    public init(id: UUID = UUID(), start: Double, seconds: Double, filmedAt: Date = Date(), startedAt: Date? = nil) {
        self.id = id
        self.start = start
        self.seconds = seconds
        self.filmedAt = filmedAt
        self.startedAt = startedAt
    }
    public var label: String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

public struct ReportEdgeData: Codable, Equatable, Sendable {
    /// Ids of rooms the property doesn't have. Printed as N/A.
    public var notApplicableRooms: [String]?
    /// Ids of rooms that could not be seen properly (dark, power off, locked).
    public var notVisibleRooms: [String]?
    /// Ids of the form's areas the video never went into, marked when its stills were sorted: shown
    /// once as "Not in this property / not filmed" and printed as one line until filled in.
    public var notFilmedRooms: [String]?
    /// Ids of rows whose "working" could not be tested (power or water off).
    public var notTested: [String]?
    /// Ids of rows that were not inspected at all this time (locked, blocked, out of reach). Printed "NI".
    public var notInspected: [String]?
    /// Fair wear and tear, by row id, for an outgoing row that is worse than at the start.
    public var wearNotes: [String: String]?
    /// Ids of rows the video filled in that nobody has confirmed yet.
    public var aiFilled: [String]?
    public var tenantRowNotes: [String: TenantRowNote]?
    public var inventory: [InventoryItem]?
    public var keys: [KeyItem]?
    /// Short notes with a fixed heading: "Pets", "Garden and lawn", "Bins".
    public var siteNotes: [String: String]?
    /// Meters that could not be reached ("water", "electricity", "gas").
    public var meterNoAccess: [String]?
    public var tenants: [TenantParty]?
    public var landlord: ReportSignature?
    public var landlordName: String?
    public var inspectedBy: String?
    public var inspectedOn: String?
    /// The finalised report this one is an amended copy of, and how to name it.
    public var amends: UUID?
    public var amendsLabel: String?
    /// The home is lived in: blur faces in exported photos.
    public var blurFaces: Bool?
    public var occupied: Bool?
    /// Files brought in for reference (an ingoing report made elsewhere). Names in the report's "reference" folder.
    public var referenceFiles: [String]?
    /// How much of the video was read, when a limit applied.
    public var analysedRooms: Int?
    public var totalRooms: Int?
    /// The earlier report the user confirmed this one is compared with, when the address was typed differently.
    public var pairingDeclined: [String]?
    /// Rooms whose footage was not read because a limit applied. "Analyse the rest" reads them.
    public var unreadRooms: [String]?
    /// Why a meter could not be read, by meter ("water", "electricity", "gas").
    public var meterNoAccessReasons: [String: String]?
    /// Photos under a fixed heading: a key's id, an inventory item's id, or "Pets", "Garden and lawn", "Bins".
    public var sitePhotos: [String: [ReportPhoto]]?
    /// An ingoing report for what is probably the same address, waiting for the user to say yes or no.
    public var suggestedPair: UUID?
    /// Where each room sits on the plan (room id → x, y in plan metres), when the report came from a scan.
    public var roomCentres: [String: [Double]]?
    /// The scanned plan the rooms were made from, each report room's plan room (room id → plan room id)
    /// and its floor area in square metres: rooms renamed between inspections are still matched.
    public var planHome: String?
    public var planRooms: [String: String]?
    public var roomSizes: [String: Double]?
    /// "Compare with": the earlier report's room the user picked for a room (room id → earlier room id,
    /// "" for a room that is new).
    public var comparePicks: [String: String]?
    /// Why start and end are not compared, when an ingoing report made elsewhere was attached instead.
    public var comparisonOff: String?
    /// Every stretch of filming that makes up the video.
    public var clips: [ReportClip]?
    /// Put where each photo was taken in its caption and in the file.
    public var addLocation: Bool?
    /// Page 1 of the reference report: the lease's end date, the rent, and where the water meter is
    /// (the lease start is kept with the capture, see `frontDetails`).
    public var leaseEnd: String?
    public var rent: String?
    public var waterMeterLocation: String?
    /// The start of tenancy came from an ingoing report supplied as a PDF (another agency's, or a scanned paper form).
    public var startFromPDF: PDFBaselineSource?
    /// When the report was sent to the tenant for comments and signature (SignOffRules.swift).
    public var tenantSend: TenantSend?
    /// Why the report was locked ("signed", "periodPassed", "finalised").
    public var lockReason: String?
    /// Dated notes added after locking. Not part of the locked contents or their stamp.
    public var addenda: [ReportAddendum]?
    /// The PDF as it was when locked, in the report's folder. Not part of the stamp.
    public var lockedPDF: String?
    /// A photo the tenant attached to their comment on a row is kept in `tenantRowNotes`.
    /// Rows whose order was changed by hand keep that order; nothing to store.

    public init() {}

    public static let siteNoteHeadings = ["Pets", "Garden and lawn", "Bins"]
}

extension ConditionReport {
    var edgeData: ReportEdgeData { edge ?? ReportEdgeData() }

    mutating func editEdge(_ change: (inout ReportEdgeData) -> Void) {
        var e = edge ?? ReportEdgeData()
        change(&e)
        edge = e == ReportEdgeData() ? nil : e
    }

    static func toggled(_ list: [String]?, _ id: String, on: Bool) -> [String]? {
        var out = list ?? []
        out.removeAll { $0 == id }
        if on { out.append(id) }
        return out.isEmpty ? nil : out
    }

    // MARK: Rooms

    public func isNotApplicable(_ room: ReportRoom) -> Bool { edgeData.notApplicableRooms?.contains(room.id.uuidString) == true }
    public func isNotVisible(_ room: ReportRoom) -> Bool { edgeData.notVisibleRooms?.contains(room.id.uuidString) == true }

    public mutating func setNotApplicable(_ on: Bool, room id: UUID) {
        editEdge { $0.notApplicableRooms = ConditionReport.toggled($0.notApplicableRooms, id.uuidString, on: on) }
    }

    public mutating func setNotVisible(_ on: Bool, room id: UUID) {
        editEdge { $0.notVisibleRooms = ConditionReport.toggled($0.notVisibleRooms, id.uuidString, on: on) }
    }

    /// Moves a room one place up or down the form. Returns false at either end.
    @discardableResult
    public mutating func moveRoom(_ id: UUID, by step: Int) -> Bool {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return false }
        let j = i + step
        guard rooms.indices.contains(j) else { return false }
        rooms.swapAt(i, j)
        return true
    }

    /// A second room with the same rows, blank, named with the next free number ("Bedroom 2" → "Bedroom 3").
    @discardableResult
    public mutating func duplicateRoom(_ id: UUID) -> UUID? {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return nil }
        let source = rooms[i]
        let copy = ReportRoom(name: ConditionReport.nextName(after: source.name, taken: rooms.map(\.name)),
                              items: source.items.map { ReportItem(name: $0.name) })
        rooms.insert(copy, at: i + 1)
        return copy.id
    }

    static func nextName(after name: String, taken: [String]) -> String {
        let parts = name.split(separator: " ")
        var stem = name
        var n = 1
        if let last = parts.last, let k = Int(last) {
            stem = parts.dropLast().joined(separator: " ")
            n = k
        }
        let lower = Set(taken.map { $0.lowercased() })
        var candidate = ""
        repeat {
            n += 1
            candidate = "\(stem) \(n)"
        } while lower.contains(candidate.lowercased())
        return candidate
    }

    /// Rooms that count towards "left to do": the ones the property has.
    public var applicableRooms: [ReportRoom] { rooms.filter { !isNotApplicable($0) && !isNotFilmed($0) } }

    // MARK: Rows

    public func isNotTested(_ item: ReportItem) -> Bool { edgeData.notTested?.contains(item.id.uuidString) == true }

    /// "Not tested" clears the working answer: it was neither seen working nor seen broken.
    public mutating func setNotTested(_ on: Bool, item id: UUID) {
        editEdge { $0.notTested = ConditionReport.toggled($0.notTested, id.uuidString, on: on) }
        guard on else { return }
        for r in rooms.indices {
            guard let i = rooms[r].items.firstIndex(where: { $0.id == id }) else { continue }
            var s = rooms[r].items[i].state(phase)
            s.working = .unset
            rooms[r].items[i].setState(s, phase)
        }
    }

    public func wearNote(_ item: ReportItem) -> String { edgeData.wearNotes?[item.id.uuidString] ?? "" }

    public mutating func setWearNote(_ text: String, item id: UUID) {
        editEdge {
            var notes = $0.wearNotes ?? [:]
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { notes[id.uuidString] = nil } else { notes[id.uuidString] = text }
            $0.wearNotes = notes.isEmpty ? nil : notes
        }
    }

    public func tenantNote(_ item: ReportItem) -> TenantRowNote? { edgeData.tenantRowNotes?[item.id.uuidString] }

    public mutating func setTenantNote(_ note: TenantRowNote?, item id: UUID) {
        editEdge {
            var notes = $0.tenantRowNotes ?? [:]
            if let note, !(note.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && note.photo == nil) {
                notes[id.uuidString] = note
            } else {
                notes[id.uuidString] = nil
            }
            $0.tenantRowNotes = notes.isEmpty ? nil : notes
        }
    }

    // MARK: Filled in from the video

    public func isAIFilled(_ item: ReportItem) -> Bool { edgeData.aiFilled?.contains(item.id.uuidString) == true }

    public mutating func setAIFilled(_ on: Bool, item id: UUID) {
        editEdge { $0.aiFilled = ConditionReport.toggled($0.aiFilled, id.uuidString, on: on) }
    }

    /// Marks every row whose answers differ from `before` as filled in from the video.
    public mutating func markAIFilled(since before: ConditionReport) {
        var ids = edgeData.aiFilled ?? []
        for room in rooms {
            let old = before.rooms.first { $0.id == room.id }
            for item in room.items {
                let was = old?.items.first { $0.id == item.id }?.state(phase) ?? ItemState()
                let now = item.state(phase)
                if now != was, now.isChecked || !now.comment.isEmpty, !ids.contains(item.id.uuidString) { ids.append(item.id.uuidString) }
            }
        }
        editEdge { $0.aiFilled = ids.isEmpty ? nil : ids }
    }

    /// A row someone has changed by hand is theirs: it is no longer "from the video" or "not clear".
    public mutating func noteHandEdits(since before: ConditionReport) {
        guard let ai = edgeData.aiFilled, !ai.isEmpty else { return }
        var keep = ai
        for room in rooms {
            guard let old = before.rooms.first(where: { $0.id == room.id }) else { continue }
            for item in room.items where ai.contains(item.id.uuidString) {
                if let was = old.items.first(where: { $0.id == item.id }), was.state(phase) != item.state(phase) {
                    keep.removeAll { $0 == item.id.uuidString }
                }
            }
        }
        if keep != ai { editEdge { $0.aiFilled = keep.isEmpty ? nil : keep } }
    }

    /// Rows the video filled in that nobody has looked at yet, as "Room: item".
    public var unconfirmedAI: [(room: String, item: ReportItem)] {
        var out: [(room: String, item: ReportItem)] = []
        for room in applicableRooms {
            for item in room.items where isAIFilled(item) { out.append((room.name, item)) }
        }
        return out
    }

    /// The video can show damage; it cannot show that something works unless it was seen running.
    /// A "working: yes" from the video with nothing in the comment to back it goes back to blank, for the
    /// inspector to answer. "Not tested" is never switched on by the app.
    public mutating func temperAIWorking() {
        let proof = "(turned on|switched on|\\blit\\b|running|operat|flush|ignit|heats|heating|cooling|spinning|opens and closes|tested|is on\\b|illuminated)"
        for r in rooms.indices {
            for i in rooms[r].items.indices {
                let item = rooms[r].items[i]
                guard isAIFilled(item) else { continue }
                var s = item.state(phase)
                guard s.working == .yes else { continue }
                if s.comment.lowercased().range(of: proof, options: .regularExpression) == nil {
                    s.working = .unset
                    rooms[r].items[i].setState(s, phase)
                }
            }
        }
    }

    /// A "No" from the video with no comment and no photo is a guess: it goes back to unanswered and is
    /// flagged as not clear, rather than standing as a finding.
    public mutating func dropUnbackedAINos() {
        for r in rooms.indices {
            for i in rooms[r].items.indices {
                let item = rooms[r].items[i]
                guard isAIFilled(item) else { continue }
                var s = item.state(phase)
                let backed = !s.comment.trimmingCharacters(in: .whitespaces).isEmpty || item.photos.contains { $0.phase == phase }
                guard !backed, s.needsAttention else { continue }
                if s.clean == .no { s.clean = .unset }
                if s.undamaged == .no { s.undamaged = .unset }
                if s.working == .no { s.working = .unset }
                rooms[r].items[i].setState(s, phase)
                setUncertain(true, item: item.id)
            }
        }
    }

    // MARK: Before finalising

    /// Rows answered "No" with neither a comment nor a photo. A reminder, never a block.
    public var needsEvidence: [(room: String, item: ReportItem)] {
        var out: [(room: String, item: ReportItem)] = []
        for room in applicableRooms {
            for item in room.items {
                let s = item.state(phase)
                guard s.needsAttention else { continue }
                let hasPhoto = item.photos.contains { $0.phase == phase }
                if s.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasPhoto { out.append((room.name, item)) }
            }
        }
        return out
    }

    /// Damaged rows with no photo.
    public var damagedWithoutPhoto: [(room: String, item: ReportItem)] {
        var out: [(room: String, item: ReportItem)] = []
        for room in applicableRooms {
            for item in room.items where item.state(phase).undamaged == .no && !item.photos.contains(where: { $0.phase == phase }) {
                out.append((room.name, item))
            }
        }
        return out
    }

    /// Plain lines to read before finalising. Empty when there is nothing to say.
    public var finaliseReminders: [String] {
        var out: [String] = []
        let evidence = needsEvidence
        if !evidence.isEmpty { out.append("\(evidence.count) row\(evidence.count == 1 ? "" : "s") marked No with no comment or photo") }
        let noPhoto = damagedWithoutPhoto.count
        if noPhoto > 0 { out.append("\(noPhoto) damaged row\(noPhoto == 1 ? "" : "s") with no photo") }
        let ai = unconfirmedAI.count
        if ai > 0 { out.append("\(ai) row\(ai == 1 ? "" : "s") filled in from the video and not yet confirmed") }
        let unsettled = (edgeData.tenants ?? []).filter { !$0.isSettled }.count
        if unsettled > 0 { out.append("\(unsettled) tenant\(unsettled == 1 ? "" : "s") has not signed, and no reason is recorded") }
        let dark = rooms.filter { isNotVisible($0) }.count
        if dark > 0 { out.append("\(dark) room\(dark == 1 ? "" : "s") marked as not clearly visible") }
        return out
    }

    // MARK: Moving things

    /// Moves a row's photo to another row, for when it was put in the wrong place.
    @discardableResult
    public mutating func movePhoto(_ photoID: UUID, toRoom roomID: UUID, item itemID: UUID?) -> Bool {
        var found: ReportPhoto?
        for r in rooms.indices {
            if let k = rooms[r].loosePhotos.firstIndex(where: { $0.id == photoID }) { found = rooms[r].loosePhotos.remove(at: k) }
            for i in rooms[r].items.indices {
                if let k = rooms[r].items[i].photos.firstIndex(where: { $0.id == photoID }) { found = rooms[r].items[i].photos.remove(at: k) }
            }
        }
        guard let photo = found, let r = rooms.firstIndex(where: { $0.id == roomID }) else { return false }
        if let itemID, let i = rooms[r].items.firstIndex(where: { $0.id == itemID }) {
            rooms[r].items[i].photos.append(photo)
        } else {
            rooms[r].loosePhotos.append(photo)
        }
        return true
    }

    /// Moves a whole finding (answers, comment, photos of this inspection) from one row to another, in
    /// any room. The row it came from is left blank. The target's own answers are only replaced where empty.
    @discardableResult
    public mutating func moveFinding(from itemID: UUID, toRoom roomID: UUID, item targetID: UUID) -> Bool {
        guard itemID != targetID,
              let sr = rooms.firstIndex(where: { $0.items.contains { $0.id == itemID } }),
              let si = rooms[sr].items.firstIndex(where: { $0.id == itemID }),
              let tr = rooms.firstIndex(where: { $0.id == roomID }),
              let ti = rooms[tr].items.firstIndex(where: { $0.id == targetID }) else { return false }
        let source = rooms[sr].items[si]
        let moved = source.state(phase)
        var target = rooms[tr].items[ti].state(phase)
        if target.clean == .unset { target.clean = moved.clean }
        if target.undamaged == .unset { target.undamaged = moved.undamaged }
        if target.working == .unset { target.working = moved.working }
        if !moved.comment.isEmpty { target.comment = target.comment.isEmpty ? moved.comment : target.comment + " " + moved.comment }
        let photos = source.photos.filter { $0.phase == phase }
        // Copy first so source and target rows can be updated without overlapping access to rooms.
        var updated = rooms
        updated[tr].items[ti].setState(target, phase)
        updated[tr].items[ti].photos.append(contentsOf: photos)
        updated[sr].items[si].photos.removeAll { $0.phase == phase }
        updated[sr].items[si].setState(ItemState(), phase)
        rooms = updated
        if isAIFilled(source) {
            setAIFilled(false, item: itemID)
            setAIFilled(true, item: targetID)
        }
        if isUncertain(source) {
            setUncertain(false, item: itemID)
            setUncertain(true, item: targetID)
        }
        return true
    }

    // MARK: Damage marked while filming

    /// Puts damage marked with Mark on its row with its photo. The still comes from the room's waiting
    /// photos when the moment is already there (within a second), otherwise `fresh` is used.
    /// Returns true when it went on a row; otherwise the photo waits in the room with the note.
    @discardableResult
    public mutating func applyDamage(_ damage: DamageNote, room roomName: String, photo fresh: ReportPhoto?) -> Bool {
        let onRow = applyDamage(damage, room: roomName)
        guard let r = roomIndex(named: roomName) ?? rooms.indices.first else { return onRow }
        var photo: ReportPhoto?
        if let k = rooms[r].loosePhotos.firstIndex(where: { p in p.time.map { abs($0 - damage.time) <= 1.0 } ?? false }) {
            photo = rooms[r].loosePhotos[k]
            if onRow { rooms[r].loosePhotos.remove(at: k) }
        } else {
            photo = fresh
            if !onRow, let fresh { rooms[r].loosePhotos.append(fresh) }
        }
        guard onRow, var p = photo,
              let i = ReportCommandParser.findItem(ReportCommandParser.prepare(damage.item), room: r, in: self) else { return onRow }
        // The same moment may already be on the row from the reading of the video.
        if rooms[r].items[i].photos.contains(where: { q in q.phase == phase && (q.time.map { abs($0 - damage.time) <= 1.0 } ?? false) }) { return true }
        if p.caption.isEmpty { p.caption = damage.note.isEmpty ? "Marked as damaged" : damage.note }
        rooms[r].items[i].photos.append(p)
        return true
    }

    // MARK: People

    public var tenants: [TenantParty] { edgeData.tenants ?? [] }

    public mutating func setTenants(_ list: [TenantParty]) { editEdge { $0.tenants = list.isEmpty ? nil : list } }

    /// The form: "The tenant must return one copy of the completed condition report, or a completed
    /// electronic copy, to the landlord or landlord's agent within 7 days after taking possession of
    /// the residential premises". The date is counted from the day the tenant was given the report.
    public static let returnCopyWording = "The tenant must return one copy of the completed condition report, or a completed electronic copy, to the landlord or landlord\u{2019}s agent within 7 days after taking possession of the residential premises and is to keep the other copy or a completed electronic copy."

    /// Seven days after `given` (dd/MM/yyyy), as dd/MM/yyyy. Nil when the date can't be read.
    public static func returnBy(given: String) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.dateFormat = "dd/MM/yyyy"
        guard let date = f.date(from: given.trimmingCharacters(in: .whitespaces)),
              let due = Calendar(identifier: .gregorian).date(byAdding: .day, value: 7, to: date) else { return nil }
        return f.string(from: due)
    }

    // MARK: Matching reports and rooms

    /// An address reduced to what identifies it: "Unit 3/14 Short Street, Waterloo NSW 2017" and
    /// "3/14 short st waterloo" give the same key.
    public static func addressKey(_ address: String) -> String {
        var text = " " + address.lowercased() + " "
        text = text.replacingOccurrences(of: "[,.]", with: " ", options: .regularExpression)
        let swaps = ["street": "st", "road": "rd", "avenue": "ave", "av": "ave", "drive": "dr", "place": "pl", "court": "ct", "crescent": "cres",
                     "parade": "pde", "highway": "hwy", "lane": "ln", "boulevard": "blvd", "terrace": "tce", "close": "cl",
                     "unit": "", "apartment": "", "apt": "", "flat": "", "no": "", "number": "",
                     "nsw": "", "vic": "", "qld": "", "act": "", "sa": "", "wa": "", "tas": "", "nt": "", "australia": ""]
        var words: [String] = []
        for w in text.split(separator: " ").map(String.init) {
            if let s = swaps[w] { if !s.isEmpty { words.append(s) }; continue }
            if w.count == 4, Int(w) != nil, !words.isEmpty { continue } // a postcode after the street
            words.append(w)
        }
        return words.joined(separator: " ").replacingOccurrences(of: " / ", with: "/")
    }

    /// 1 when two addresses are the same place as typed; lower as they differ. Unit and street numbers must agree.
    public static func addressLikeness(_ a: String, _ b: String) -> Double {
        let ka = addressKey(a), kb = addressKey(b)
        if ka.isEmpty || kb.isEmpty { return 0 }
        if ka == kb { return 1 }
        let na = ka.split(separator: " ").filter { $0.contains(where: \.isNumber) }
        let nb = kb.split(separator: " ").filter { $0.contains(where: \.isNumber) }
        if na != nb { return 0 }
        let wa = Set(ka.split(separator: " ").map(String.init)), wb = Set(kb.split(separator: " ").map(String.init))
        let shared = Double(wa.intersection(wb).count)
        return shared / Double(max(wa.count, wb.count))
    }

    /// How this outgoing report's rooms line up with the ingoing one: by name, ignoring case and spacing.
    /// Rooms only in this report are "new"; rooms only in the earlier one are "no longer listed".
    public func roomMatches(against earlier: ConditionReport) -> (new: [String], gone: [String]) {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let mine = Set(rooms.map { key($0.name) }), theirs = Set(earlier.rooms.map { key($0.name) })
        return (rooms.filter { !theirs.contains(key($0.name)) }.map(\.name),
                earlier.rooms.filter { !mine.contains(key($0.name)) }.map(\.name))
    }

    /// A room added to an outgoing report has nothing recorded at the start: say so rather than show blanks as "fine".
    public func hasStartRecord(_ room: ReportRoom) -> Bool {
        room.items.contains { $0.start.isChecked || !$0.start.comment.isEmpty }
    }

    // MARK: Output

    /// "14 Short Street Waterloo - Outgoing condition report - 2026-12-03.pdf", safe as a file name.
    public func fileName(now: Date = Date(), suffix: String = "pdf") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let place = address.replacingOccurrences(of: "[/\\\\:*?\"<>|\\n\\r]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let head = place.isEmpty ? "Property" : String(place.prefix(60))
        return "\(head) - \(kind.reportTitle) - \(f.string(from: finalisedAt ?? now)).\(suffix)"
    }

    /// The damage and cleaning points as plain text, for an email.
    public func damagesText() -> String {
        var lines = ["\(kind.reportTitle): \(address)", ""]
        var any = false
        for room in applicableRooms {
            var rows: [String] = []
            for item in room.items {
                let s = item.state(phase)
                guard s.needsAttention else { continue }
                var words: [String] = []
                if s.clean == .no { words.append("not clean") }
                if s.undamaged == .no { words.append("damaged") }
                if s.working == .no { words.append("not working") }
                var line = "- \(item.title): \(words.joined(separator: ", "))"
                if !s.comment.isEmpty { line += ". \(s.comment)" }
                let wear = wearNote(item)
                if !wear.isEmpty { line += " (Fair wear and tear: \(wear))" }
                let photos = item.photos.filter { $0.phase == phase }.count
                if photos > 0 { line += " [\(photos) photo\(photos == 1 ? "" : "s")]" }
                rows.append(line)
            }
            if !rows.isEmpty {
                any = true
                lines.append(room.name)
                lines.append(contentsOf: rows)
                lines.append("")
            }
        }
        if !any { lines.append("Nothing was marked as not clean, damaged or not working.") }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The amended copy of a finalised report says which report it amends.
    public func amendedCopy(id: UUID = UUID(), now: Date = Date(), label: String) -> ConditionReport {
        var copy = editableCopy(id: id, now: now)
        let source = self.id
        copy.editEdge {
            $0.amends = source
            $0.amendsLabel = label
        }
        return copy
    }
}

import Foundation

// More of what a real inspection throws up: dark rooms, rows in the wrong order, a video only partly
// read, a second go at filming, reports that have to be matched to earlier ones. Pure Foundation.

/// Whether a room was too dark to judge from its footage.
public enum ReportDarkness {
    /// Average brightness (0...1) under which a frame is too dark to judge.
    public static let darkBelow = 0.16

    /// Rooms filmed for at least four seconds that were too dark for 60% or more of that time.
    public static func darkRooms(filmed: [String: Double], dark: [String: Double]) -> [String] {
        filmed.keys.sorted().filter { name in
            let total = filmed[name] ?? 0
            guard total >= 4 else { return false }
            return (dark[name] ?? 0) / total >= 0.6
        }
    }
}

/// One row as it was at the last visit, for a periodic report.
public struct LastVisitValue: Equatable, Sendable {
    public var words: String
    public var comment: String
    public var state: ItemState
    public var changed: Bool
}

extension ConditionReport {
    // MARK: What an outgoing report keeps from the ingoing one

    /// The facts about the property and the people that still hold at the end of the tenancy. What
    /// belonged to the ingoing inspection itself (how its video was read, who signed it, its notes on
    /// rows) is left behind.
    var edgeCarriedToOutgoing: ReportEdgeData? {
        guard let old = edge else { return nil }
        var e = ReportEdgeData()
        e.notApplicableRooms = old.notApplicableRooms
        e.inventory = old.inventory
        e.keys = old.keys
        e.landlordName = old.landlordName
        e.roomCentres = old.roomCentres
        e.occupied = old.occupied
        e.blurFaces = old.blurFaces
        e.addLocation = old.addLocation
        // The same tenants, who have yet to sign the end of the tenancy.
        e.tenants = old.tenants.map { list in list.map { TenantParty(id: $0.id, name: $0.name) } }
        return e == ReportEdgeData() ? nil : e
    }

    // MARK: Dark rooms

    /// Marks rooms as "could not be seen clearly". Rooms already answered by hand are left alone.
    public mutating func markNotVisible(roomsNamed names: [String]) {
        for name in names {
            guard let r = roomIndex(named: name) else { continue }
            let room = rooms[r]
            if isNotApplicable(room) { continue }
            // Someone has already been through this room row by row: their answers stand.
            let handDone = room.items.allSatisfy { $0.state(phase).isChecked && !isAIFilled($0) }
            if handDone, !room.items.isEmpty { continue }
            setNotVisible(true, room: room.id)
        }
    }

    // MARK: Row order

    /// Moves a row one place up or down within its room. Returns false at either end.
    @discardableResult
    public mutating func moveItem(_ id: UUID, by step: Int) -> Bool {
        for r in rooms.indices {
            guard let i = rooms[r].items.firstIndex(where: { $0.id == id }) else { continue }
            let j = i + step
            guard rooms[r].items.indices.contains(j) else { return false }
            rooms[r].items.swapAt(i, j)
            return true
        }
        return false
    }

    // MARK: What needs attention

    /// A "No" with neither a comment nor a photo.
    public func lacksEvidence(_ item: ReportItem) -> Bool {
        let s = item.state(phase)
        guard s.needsAttention else { return false }
        let hasPhoto = item.photos.contains { $0.phase == phase }
        return s.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasPhoto
    }

    /// Why a row is in the needs-attention list, in a few words. Nil when it isn't.
    public func attentionReason(_ item: ReportItem) -> String? {
        let s = item.state(phase)
        if lacksEvidence(item) { return "Marked No: add a comment or a photo" }
        if isUncertain(item) { return "The video wasn't clear here" }
        if isAIFilled(item) { return "Filled in from the video: check it" }
        if s.needsAttention { return nil }
        if !s.isChecked { return "Not filled in" }
        return nil
    }

    // MARK: How much of the video was read

    public var unreadRooms: [String] { edgeData.unreadRooms ?? [] }

    /// Records which rooms' footage was read and which were left because a limit applied.
    public mutating func noteAnalysed(read: [String], unread: [String]) {
        let already = (edgeData.totalRooms ?? 0) > 0 ? (edgeData.analysedRooms ?? 0) : 0
        let wasUnread = Set(unreadRooms)
        // A second pass over rooms left last time adds to the count rather than starting again.
        let newlyRead = wasUnread.isEmpty ? read.count : read.filter { wasUnread.contains($0) }.count
        let total = wasUnread.isEmpty ? read.count + unread.count : (edgeData.totalRooms ?? read.count + unread.count)
        let done = wasUnread.isEmpty ? read.count : min(total, already + newlyRead)
        editEdge {
            $0.unreadRooms = unread.isEmpty ? nil : unread
            if unread.isEmpty {
                $0.analysedRooms = nil
                $0.totalRooms = nil
            } else {
                $0.analysedRooms = done
                $0.totalRooms = total
            }
        }
    }

    /// "Analysed 6 of 9 rooms", when a limit stopped the video being read in full.
    public var analysedLine: String? {
        guard let n = edgeData.analysedRooms, let m = edgeData.totalRooms, m > n else { return nil }
        return "Analysed \(n) of \(m) rooms. Not read yet: \(unreadRooms.joined(separator: ", "))."
    }

    /// Splits the rooms that have footage into those that fit the still budget and those that don't.
    /// `counts` is stills per room, in the order of the form.
    public static func roomsWithinBudget(_ counts: [(room: String, stills: Int)], perRoom: Int, budget: Int) -> (read: [String], unread: [String]) {
        var left = budget
        var read: [String] = [], unread: [String] = []
        for c in counts where c.stills > 0 {
            let need = min(c.stills, perRoom)
            if need <= left {
                left -= need
                read.append(c.room)
            } else {
                unread.append(c.room)
            }
        }
        return (read, unread)
    }

    // MARK: Meters that could not be reached

    public func meterNoAccess(_ meter: String) -> Bool { edgeData.meterNoAccess?.contains(meter) == true }
    public func meterNoAccessReason(_ meter: String) -> String { edgeData.meterNoAccessReasons?[meter] ?? "" }

    public mutating func setMeterNoAccess(_ on: Bool, meter: String, reason: String = "") {
        editEdge {
            $0.meterNoAccess = ConditionReport.toggled($0.meterNoAccess, meter, on: on)
            var reasons = $0.meterNoAccessReasons ?? [:]
            let said = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            reasons[meter] = on && !said.isEmpty ? said : nil
            $0.meterNoAccessReasons = reasons.isEmpty ? nil : reasons
        }
    }

    public static let meterNames = ["water", "electricity", "gas"]
    public static let noAccessReasons = ["Locked", "Could not find it", "Shared meter room", "Unsafe to reach"]

    /// "Water meter: no access (Locked)" lines for the report.
    public var meterNoAccessLines: [String] {
        ConditionReport.meterNames.filter { meterNoAccess($0) }.map { m in
            let why = meterNoAccessReason(m)
            return "\(m.prefix(1).uppercased() + m.dropFirst()) meter: no access" + (why.isEmpty ? "" : " (\(why))")
        }
    }

    // MARK: Photos under a heading (keys, furniture, pets, garden, bins)

    public func sitePhotos(_ key: String) -> [ReportPhoto] { edgeData.sitePhotos?[key] ?? [] }

    public mutating func addSitePhoto(_ photo: ReportPhoto, key: String) {
        editEdge {
            var all = $0.sitePhotos ?? [:]
            all[key, default: []].append(photo)
            $0.sitePhotos = all
        }
    }

    public mutating func removeSitePhoto(_ id: UUID, key: String) {
        editEdge {
            var all = $0.sitePhotos ?? [:]
            all[key]?.removeAll { $0.id == id }
            if all[key]?.isEmpty == true { all[key] = nil }
            $0.sitePhotos = all.isEmpty ? nil : all
        }
    }

    /// Every heading that has photos, with its printed title, in a fixed order: keys, furniture, then notes.
    public var sitePhotoGroups: [(title: String, photos: [ReportPhoto])] {
        var out: [(title: String, photos: [ReportPhoto])] = []
        for key in edgeData.keys ?? [] {
            let p = sitePhotos(key.id.uuidString)
            if !p.isEmpty { out.append(("Keys: " + (key.kind.isEmpty ? "key" : key.kind), p)) }
        }
        for thing in edgeData.inventory ?? [] {
            let p = sitePhotos(thing.id.uuidString)
            if !p.isEmpty { out.append(("Furniture: " + (thing.name.isEmpty ? "item" : thing.name), p)) }
        }
        for heading in ReportEdgeData.siteNoteHeadings {
            let p = sitePhotos(heading)
            if !p.isEmpty { out.append((heading, p)) }
        }
        return out
    }

    // MARK: Tenants signing in turn

    /// The next tenant on the report who has neither signed nor had a reason recorded.
    public var nextTenantToSign: TenantParty? { tenants.first { !$0.isSettled } }

    /// "Tenant 2 of 3", for the hand-over screen.
    public func tenantTurn(_ tenant: TenantParty) -> String {
        let list = tenants
        guard list.count > 1, let i = list.firstIndex(where: { $0.id == tenant.id }) else { return "" }
        return "Tenant \(i + 1) of \(list.count)"
    }

    // MARK: Matching rooms between two reports

    public func roomCentre(_ room: ReportRoom) -> (x: Double, y: Double)? {
        guard let c = edgeData.roomCentres?[room.id.uuidString], c.count == 2 else { return nil }
        return (c[0], c[1])
    }

    public mutating func setRoomCentre(_ room: UUID, x: Double, y: Double) {
        editEdge {
            var all = $0.roomCentres ?? [:]
            all[room.uuidString] = [x, y]
            $0.roomCentres = all
        }
    }

    static func roomKey(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Pairs this report's rooms with an earlier report's: by name first, then, for rooms still
    /// unmatched on both sides, by where they sit on the plan (centres within `reach` metres, nearest
    /// first). Returns this report's room id → the earlier report's room id.
    public func roomPairs(with earlier: ConditionReport, reach: Double = 1.5) -> [UUID: UUID] {
        var pairs: [UUID: UUID] = [:]
        var taken = Set<UUID>()
        for room in rooms {
            if let match = earlier.rooms.first(where: { ConditionReport.roomKey($0.name) == ConditionReport.roomKey(room.name) && !taken.contains($0.id) }) {
                pairs[room.id] = match.id
                taken.insert(match.id)
            }
        }
        var candidates: [(mine: UUID, theirs: UUID, d: Double)] = []
        for room in rooms where pairs[room.id] == nil {
            guard let a = roomCentre(room) else { continue }
            for other in earlier.rooms where !taken.contains(other.id) {
                guard let b = earlier.roomCentre(other) else { continue }
                let d = ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
                if d <= reach { candidates.append((room.id, other.id, d)) }
            }
        }
        for c in candidates.sorted(by: { $0.d < $1.d }) where pairs[c.mine] == nil && !taken.contains(c.theirs) {
            pairs[c.mine] = c.theirs
            taken.insert(c.theirs)
        }
        return pairs
    }

    /// Rooms new since `earlier` and rooms no longer listed, after pairing by name and then by position.
    public func roomDifferences(against earlier: ConditionReport) -> (new: [String], gone: [String], renamed: [String]) {
        let pairs = roomPairs(with: earlier)
        let matchedTheirs = Set(pairs.values)
        var renamed: [String] = []
        for room in rooms {
            guard let other = pairs[room.id].flatMap({ id in earlier.rooms.first { $0.id == id } }) else { continue }
            if ConditionReport.roomKey(other.name) != ConditionReport.roomKey(room.name) { renamed.append("\(other.name) is now \(room.name)") }
        }
        return (rooms.filter { pairs[$0.id] == nil }.map(\.name),
                earlier.rooms.filter { !matchedTheirs.contains($0.id) }.map(\.name),
                renamed)
    }

    /// Takes on what an ingoing report recorded at the start, for an outgoing report that was begun
    /// without it. Rooms are paired by name, then by plan position; rows by name. This report's own END
    /// answers are never touched. Returns how many rows took a start record.
    @discardableResult
    public mutating func adoptStart(from ingoing: ConditionReport) -> Int {
        guard kind == .outgoing else { return 0 }
        let pairs = roomPairs(with: ingoing)
        var taken = 0
        for r in rooms.indices {
            guard let otherID = pairs[rooms[r].id], let other = ingoing.rooms.first(where: { $0.id == otherID }) else { continue }
            for i in rooms[r].items.indices {
                let key = ConditionReport.roomKey(rooms[r].items[i].name)
                guard let match = other.items.first(where: { ConditionReport.roomKey($0.name) == key }) else { continue }
                if match.start.isChecked || !match.start.comment.isEmpty {
                    rooms[r].items[i].start = match.start
                    taken += 1
                }
                let startPhotos = match.photos.filter { $0.phase == .start }
                for p in startPhotos where !rooms[r].items[i].photos.contains(where: { $0.fileName == p.fileName }) {
                    rooms[r].items[i].photos.append(p)
                }
            }
        }
        comparedWith = ingoing.id
        startAgent = ingoing.startAgent
        startTenant = ingoing.startTenant
        if tenantReceivedCopyOn.isEmpty { tenantReceivedCopyOn = ingoing.tenantReceivedCopyOn }
        editEdge {
            $0.suggestedPair = nil
            $0.comparisonOff = nil
        }
        return taken
    }

    /// "Not the same address": the suggestion goes and is not offered again.
    public mutating func declinePair(_ id: UUID) {
        editEdge {
            $0.suggestedPair = nil
            var list = $0.pairingDeclined ?? []
            if !list.contains(id.uuidString) { list.append(id.uuidString) }
            $0.pairingDeclined = list
        }
    }

    // MARK: An ingoing report made elsewhere

    public static let referenceOffLine = "An ingoing report made elsewhere is attached for reference. Its answers are not in this report, so start and end are not compared row by row."

    public var referenceFiles: [String] { edgeData.referenceFiles ?? [] }

    public mutating func addReferenceFile(_ name: String) {
        editEdge {
            var list = $0.referenceFiles ?? []
            if !list.contains(name) { list.append(name) }
            $0.referenceFiles = list
            $0.comparisonOff = ConditionReport.referenceOffLine
        }
    }

    public mutating func removeReferenceFile(_ name: String) {
        editEdge {
            var list = $0.referenceFiles ?? []
            list.removeAll { $0 == name }
            $0.referenceFiles = list.isEmpty ? nil : list
            if list.isEmpty { $0.comparisonOff = nil }
        }
    }

    // MARK: Periodic reports: last time's value

    /// The report to show "last time" from: the newest earlier periodic report for this address, or
    /// failing that the ingoing one. `all` is every report on the phone.
    public func lastVisit(among all: [ConditionReport]) -> ConditionReport? {
        guard kind == .periodic else { return nil }
        let same = all.filter { $0.id != id && $0.createdAt < createdAt && ConditionReport.addressLikeness($0.address, address) >= 1 }
        return same.filter { $0.kind == .periodic }.max { $0.createdAt < $1.createdAt }
            ?? same.filter { $0.kind == .ingoing }.max { $0.createdAt < $1.createdAt }
    }

    /// What a row said at the last visit, and whether it differs from now. Nil when there is nothing to show.
    public func lastValue(for item: ReportItem, in room: ReportRoom, from earlier: ConditionReport, pairs: [UUID: UUID]) -> LastVisitValue? {
        guard let otherRoom = pairs[room.id].flatMap({ id in earlier.rooms.first { $0.id == id } }),
              let match = otherRoom.items.first(where: { ConditionReport.roomKey($0.name) == ConditionReport.roomKey(item.name) }) else { return nil }
        let was = match.state(earlier.phase)
        guard was.isChecked || !was.comment.isEmpty else { return nil }
        let now = item.state(phase)
        let changed = now.isChecked && (now.clean != was.clean || now.undamaged != was.undamaged || now.working != was.working)
        return LastVisitValue(words: was.words, comment: was.comment, state: was, changed: changed)
    }

    // MARK: Photo numbers

    /// Every photo on the report in the order the appendix prints them, numbered from 1:
    /// room by room, each row's photos, then the room's loose ones.
    public var numberedPhotos: [(number: Int, room: String, row: String, photo: ReportPhoto)] {
        var out: [(number: Int, room: String, row: String, photo: ReportPhoto)] = []
        var n = 0
        for room in rooms {
            for item in room.items {
                for p in item.photos {
                    n += 1
                    out.append((n, room.name, item.title, p))
                }
            }
            for p in room.loosePhotos {
                n += 1
                out.append((n, room.name, "", p))
            }
        }
        return out
    }

    /// "Photo 4", "Photos 12–14", "Photos 3, 7". Empty for no numbers.
    public static func photoRangeText(_ numbers: [Int]) -> String {
        let sorted = Array(Set(numbers)).sorted()
        guard let first = sorted.first else { return "" }
        if sorted.count == 1 { return "Photo \(first)" }
        let run = zip(sorted, sorted.dropFirst()).allSatisfy { $1 == $0 + 1 }
        if run, let last = sorted.last { return "Photos \(first)\u{2013}\(last)" }
        return "Photos " + sorted.map(String.init).joined(separator: ", ")
    }

    /// "33.8990° S, 151.2070° E".
    public static func locationText(latitude: Double, longitude: Double) -> String {
        String(format: "%.4f\u{00B0} %@, %.4f\u{00B0} %@", abs(latitude), latitude < 0 ? "S" : "N", abs(longitude), longitude < 0 ? "W" : "E")
    }

    // MARK: Filming in more than one go

    public var clips: [ReportClip] { edgeData.clips ?? [] }

    /// Adds a stretch of filming that ended at `total` seconds into the joined video.
    public mutating func addClip(endingAt total: Double, now: Date = Date()) {
        var list = clips
        // A report filmed before clips were kept has one stretch: everything up to now.
        if list.isEmpty, videoSeconds > 0, total > videoSeconds + 0.5 {
            list.append(ReportClip(start: 0, seconds: videoSeconds, filmedAt: createdAt))
        }
        let start = list.last.map { $0.start + $0.seconds } ?? 0
        guard total > start + 0.5 else { return }
        list.append(ReportClip(start: start, seconds: total - start, filmedAt: now))
        editEdge { $0.clips = list }
    }

    /// "Filmed in 2 parts: 6:10 and 2:05".
    public var clipsLine: String? {
        let list = clips
        guard list.count > 1 else { return nil }
        return "Filmed in \(list.count) parts: " + list.map(\.label).joined(separator: " and ")
    }
}

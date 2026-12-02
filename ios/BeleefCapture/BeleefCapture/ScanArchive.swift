import Foundation
import RoomPlan

struct SavedScan: Codable, Identifiable, Equatable {
    var id: String
    var createdAt: String
    var addressLine1: String
    var addressLine2: String
    var uploadState: String
}

enum ScanArchive {
    static let partialName = "partial-scan.room"

    static func documents() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func scansRoot() -> URL {
        let url = documents().appendingPathComponent("Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func folder(_ id: String) -> URL {
        scansRoot().appendingPathComponent(id, isDirectory: true)
    }

    static func partialURL() -> URL {
        documents().appendingPathComponent(partialName)
    }

    static func recoveredMark() -> URL {
        documents().appendingPathComponent("partial-scan.recovered")
    }

    static func hasUnrecoveredPartial() -> Bool {
        FileManager.default.fileExists(atPath: partialURL().path)
            && !FileManager.default.fileExists(atPath: recoveredMark().path)
    }

    static func usdzURL(_ id: String) -> URL {
        folder(id).appendingPathComponent("home.usdz")
    }

    static func jsonURL(_ id: String) -> URL {
        folder(id).appendingPathComponent("structure.json")
    }

    static func list() -> [SavedScan] {
        let url = scansRoot().appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: url),
              let scans = try? JSONDecoder().decode([SavedScan].self, from: data) else { return [] }
        return scans.sorted { $0.createdAt > $1.createdAt }
    }

    static func upsert(_ scan: SavedScan) {
        var all = list().filter { $0.id != scan.id }
        all.insert(scan, at: 0)
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: scansRoot().appendingPathComponent("index.json"), options: .atomic)
    }

    static func updateState(id: String, state: String) {
        guard var scan = list().first(where: { $0.id == id }) else { return }
        scan.uploadState = state
        upsert(scan)
    }

    static func updateAddress(id: String, line1: String, line2: String) {
        guard var scan = list().first(where: { $0.id == id }) else { return }
        scan.addressLine1 = line1.isEmpty ? "Untitled home" : line1
        scan.addressLine2 = line2
        upsert(scan)
        patchBeleef(id: id) { beleef in
            beleef["addressLine1"] = scan.addressLine1
            beleef["addressLine2"] = line2
        }
    }

    static func saveOrder(id: String, templates: [String], views: [String]) {
        let order: [String: Any] = [
            "templates": templates,
            "views": views,
            "submitted": true,
            "checkout": false,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: order, options: [.sortedKeys]) {
            try? data.write(to: folder(id).appendingPathComponent("order.json"), options: .atomic)
        }
        patchBeleef(id: id) { beleef in
            beleef["templates"] = templates
            beleef["views"] = views
            beleef["submitted"] = true
            beleef["checkout"] = false
        }
    }

    private static func patchBeleef(id: String, mutate: (inout [String: Any]) -> Void) {
        let url = jsonURL(id)
        guard let data = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var beleef = root["beleef"] as? [String: Any] ?? [:]
        mutate(&beleef)
        root["beleef"] = beleef
        guard let next = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return }
        try? next.write(to: url, options: .atomic)
    }

    @discardableResult
    static func saveExport(usdz: Data, json: Data, addressLine1: String, addressLine2: String) -> SavedScan {
        let id = UUID().uuidString
        let dir = folder(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? usdz.write(to: usdzURL(id), options: .atomic)
        try? json.write(to: jsonURL(id), options: .atomic)
        let scan = SavedScan(
            id: id,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            addressLine1: addressLine1.isEmpty ? "Untitled home" : addressLine1,
            addressLine2: addressLine2,
            uploadState: "saved"
        )
        upsert(scan)
        return scan
    }

    static func loadPartial() -> CapturedRoomData? {
        guard let data = try? Data(contentsOf: partialURL()) else { return nil }
        return try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? CapturedRoomData
    }

    static func markPartialRecovered() {
        try? Data("recovered".utf8).write(to: recoveredMark(), options: .atomic)
    }

    static func jobsFile() -> URL {
        scansRoot().appendingPathComponent("jobs.json")
    }

    static func loadJobs() -> [ScanJob] {
        guard let data = try? Data(contentsOf: jobsFile()),
              let jobs = try? JSONDecoder().decode([ScanJob].self, from: data) else { return [] }
        return jobs
    }

    static func saveJobs(_ jobs: [ScanJob]) {
        guard let data = try? JSONEncoder().encode(jobs) else { return }
        try? data.write(to: jobsFile(), options: .atomic)
    }

    static func roomsFile(_ id: String) -> URL {
        folder(id).appendingPathComponent("rooms.json")
    }

    static func saveRooms(id: String, rooms: [PlanRoom]) {
        try? FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(rooms) else { return }
        try? data.write(to: roomsFile(id), options: .atomic)
    }

    static let syntheticSampleID = "sample-cremorne-synthetic"

    /// Copies the bundled synthetic Cremorne structure once. Never replaces a scan that is already on the phone.
    static func installSyntheticSampleIfMissing() {
        let destination = folder(syntheticSampleID)
        if FileManager.default.fileExists(atPath: destination.path) { return }
        guard let bundled = Bundle.main.url(forResource: "cremorne-roomplan", withExtension: "json"),
              let structure = try? Data(contentsOf: bundled),
              let object = try? JSONSerialization.jsonObject(with: structure) else { return }
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let wrapped: [String: Any] = [
            "structure": object,
            "beleef": [
                "addressLine1": "SAMPLE synthetic — 42 Willoughby Road, Cremorne",
                "addressLine2": "Not a real scan. Not 166 Belmore Rd.",
                "captureMethod": "synthetic-roomplan-json",
                "source": "samples/cremorne-roomplan.json",
                "actualScan": false,
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: wrapped, options: [.sortedKeys]) {
            try? data.write(to: jsonURL(syntheticSampleID), options: .atomic)
        }
        let note = """
        SYNTHETIC sample. Source: samples/cremorne-roomplan.json.
        This is not a LiDAR scan and it is not 166 Belmore Rd, Riverwood.
        There is no capture video. Use it only to exercise scan JSON -> floor plan.
        """
        try? Data(note.utf8).write(to: destination.appendingPathComponent("SOURCE.txt"), options: .atomic)
        upsert(SavedScan(
            id: syntheticSampleID,
            createdAt: "2026-10-12T23:40:00Z",
            addressLine1: "SAMPLE synthetic — 42 Willoughby Road, Cremorne",
            addressLine2: "Not a real scan. Not Belmore Rd.",
            uploadState: "sample"
        ))
    }

    static func loadRooms(id: String) -> [PlanRoom] {
        guard let data = try? Data(contentsOf: roomsFile(id)),
              let rooms = try? JSONDecoder().decode([PlanRoom].self, from: data) else { return [] }
        return rooms
    }

    static func brandFile() -> URL {
        documents().appendingPathComponent("brand.json")
    }

    static func loadBrand() -> AgencyBrand? {
        guard let data = try? Data(contentsOf: brandFile()) else { return nil }
        return try? JSONDecoder().decode(AgencyBrand.self, from: data)
    }

    static func saveBrand(_ brand: AgencyBrand) {
        guard let data = try? JSONEncoder().encode(brand) else { return }
        try? data.write(to: brandFile(), options: .atomic)
    }

    /// Shareable package for a job: RoomPlan data, any capture video, sheets, and the address.
    static func exportPackage(id: String, addressLine1: String, addressLine2: String) -> URL? {
        let folder = folder(id)
        var files: [(String, Data)] = []
        let meta: [String: Any] = [
            "id": id,
            "addressLine1": addressLine1,
            "addressLine2": addressLine2,
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "note": "RoomPlan structure, USDZ, rooms, sheets, keyframe stills, and any capture video stored with this job.",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            files.append(("job.json", data))
        }
        let fm = FileManager.default
        if let names = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for url in names {
                appendFile(url, prefix: "", into: &files)
            }
        }
        if fm.fileExists(atPath: partialURL().path), let data = try? Data(contentsOf: partialURL()) {
            files.append(("partial-scan.room", data))
        }
        let safe = addressLine1.isEmpty ? id : addressLine1
        let slug = safe.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let dest = fm.temporaryDirectory.appendingPathComponent("beleef-\(slug.isEmpty ? "scan" : slug).zip")
        try? fm.removeItem(at: dest)
        guard ZipStore.write(files: files, to: dest) else { return nil }
        return dest
    }

    private static func appendFile(_ url: URL, prefix: String, into files: inout [(String, Data)]) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        let name = prefix.isEmpty ? url.lastPathComponent : "\(prefix)/\(url.lastPathComponent)"
        if isDir.boolValue {
            guard let children = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { return }
            for child in children { appendFile(child, prefix: name, into: &files) }
            return
        }
        let ext = url.pathExtension.lowercased()
        let keep = ["json", "usdz", "pdf", "png", "jpg", "jpeg", "mov", "mp4", "m4v", "room"].contains(ext)
        guard keep, let data = try? Data(contentsOf: url) else { return }
        files.append((name, data))
    }
}

enum ZipStore {
    static func write(files: [(String, Data)], to url: URL) -> Bool {
        var local = Data()
        var central = Data()
        var offset: UInt32 = 0
        for file in files {
            let name = Data(file.0.utf8)
            guard name.count < 65535, file.1.count < Int(UInt32.max) else { continue }
            let crc = crc32(file.1)
            let size = UInt32(file.1.count)
            var header = Data()
            header.append(le(UInt32(0x04034b50)))
            header.append(le(UInt16(20)))
            header.append(le(UInt16(0)))
            header.append(le(UInt16(0)))
            header.append(le(UInt16(0)))
            header.append(le(UInt16(0)))
            header.append(le(crc))
            header.append(le(size))
            header.append(le(size))
            header.append(le(UInt16(name.count)))
            header.append(le(UInt16(0)))
            header.append(name)
            header.append(file.1)
            local.append(header)
            var dir = Data()
            dir.append(le(UInt32(0x02014b50)))
            dir.append(le(UInt16(20)))
            dir.append(le(UInt16(20)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(crc))
            dir.append(le(size))
            dir.append(le(size))
            dir.append(le(UInt16(name.count)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt16(0)))
            dir.append(le(UInt32(0)))
            dir.append(le(offset))
            dir.append(name)
            central.append(dir)
            offset += UInt32(header.count)
        }
        var end = Data()
        end.append(le(UInt32(0x06054b50)))
        end.append(le(UInt16(0)))
        end.append(le(UInt16(0)))
        end.append(le(UInt16(UInt16(min(files.count, 65535)))))
        end.append(le(UInt16(UInt16(min(files.count, 65535)))))
        end.append(le(UInt32(central.count)))
        end.append(le(offset))
        end.append(le(UInt16(0)))
        local.append(central)
        local.append(end)
        do {
            try local.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func le(_ value: UInt16) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 2)
    }

    private static func le(_ value: UInt32) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 4)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}

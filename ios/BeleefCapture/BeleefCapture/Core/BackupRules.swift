import Foundation

// Backing up scans and reports to a folder the user picked once (their iCloud Drive or Google Drive
// folder in Files). The rules here are pure Foundation, tested with `swift test`: what each copy is
// called, which homes and reports need copying, which copies to bring back on a new phone, and the
// small compressed file a report is kept in.

/// What a backup file holds.
public enum BackupKind: String, Sendable, CaseIterable {
    /// A home's scan: the same `.beleefscan` file as Share › Scan file.
    case scan = "beleefscan"
    /// A condition report with its photos, signatures and attached files (no video).
    case report = "beleefreport"
}

public enum BackupNaming {
    static let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")

    /// A name that is safe as a file name everywhere: no slashes or colons, single spaces, not too long.
    public static func safe(_ text: String) -> String {
        let words = text.components(separatedBy: unsafe).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
        var out = words.joined(separator: " ")
        if out.count > 80 { out = String(out.prefix(80)).trimmingCharacters(in: .whitespaces) }
        while out.hasPrefix(".") { out.removeFirst() }
        return out
    }

    /// The short tag that keeps two homes or reports with one address apart: the id's first six characters.
    public static func tag(_ id: UUID) -> String { String(id.uuidString.prefix(6)) }

    /// "14 Short St Waterloo 3F2A9C.beleefscan". The same thing always gets the same name, so a new copy
    /// replaces the old one rather than piling up beside it.
    public static func fileName(title: String, id: UUID, kind: BackupKind) -> String {
        var base = safe(title)
        if base.isEmpty { base = kind == .scan ? "Scan" : "Report" }
        return base + " " + tag(id) + "." + kind.rawValue
    }

    /// "14 Short St Waterloo - Ingoing".
    public static func reportTitle(address: String, kindTitle: String) -> String {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? kindTitle : a + " - " + kindTitle
    }

    public static func kind(of fileName: String) -> BackupKind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return BackupKind(rawValue: ext)
    }

    /// The id tag in a backup file's name ("3F2A9C"), or nil when the name wasn't made by the app.
    public static func idTag(_ fileName: String) -> String? {
        guard kind(of: fileName) != nil else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        guard let last = stem.split(separator: " ").last, last.count == 6 else { return nil }
        let hex = CharacterSet(charactersIn: "0123456789ABCDEF")
        guard String(last).unicodeScalars.allSatisfy({ hex.contains($0) }) else { return nil }
        return String(last)
    }
}

public enum BackupPlanner {
    /// The ids whose latest change hasn't been copied yet, oldest change first.
    public static func due(changed: [UUID: Date], copied: [UUID: Date]) -> [UUID] {
        changed.filter { id, when in
            guard let last = copied[id] else { return true }
            return when > last
        }
        .sorted { $0.value < $1.value }
        .map(\.key)
    }

    /// Backups go over Wi-Fi only unless the user said mobile data is fine.
    public static func mayRun(online: Bool, onWiFi: Bool, wifiOnly: Bool) -> Bool {
        online && (onWiFi || !wifiOnly)
    }

    /// The backup files to bring back: made by the app, of a known kind, and not already on this phone
    /// (by the id tag in the name). `skipTags` are tags restored before.
    public static func toRestore(files: [String], existing: [UUID], skipTags: Set<String> = []) -> [String] {
        let have = Set(existing.map(BackupNaming.tag)).union(skipTags)
        var seen = Set<String>()
        var out: [String] = []
        for name in files.sorted() {
            guard let tag = BackupNaming.idTag(name), let kind = BackupNaming.kind(of: name) else { continue }
            guard !have.contains(tag), seen.insert(kind.rawValue + tag).inserted else { continue }
            out.append(name)
        }
        return out
    }

    /// "Last backed up today, 3:10 pm", "Last backed up 2 Dec 2026, 6:10 pm", or "Not backed up yet".
    public static func lastText(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "Not backed up yet" }
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_AU_POSIX")
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.dateFormat = "h:mm a"
        let t = time.string(from: date).lowercased()
        if calendar.isDate(date, inSameDayAs: now) { return "Last backed up today, \(t)" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) {
            return "Last backed up yesterday, \(t)"
        }
        time.dateFormat = "d MMM yyyy"
        return "Last backed up \(time.string(from: date)), \(t)"
    }
}

// MARK: - The report file

/// A report folder in one file: a short manifest, then each file, compressed where that helps
/// (the report's JSON shrinks a lot; photos are already JPEG and are stored as they are).
///
///     "BLFREP1\n"
///     then for each entry: name length (UInt32), name (UTF-8), method (UInt8: 0 stored, 1 zlib),
///     original size (UInt64), stored size (UInt64), bytes
///
/// The first entry is "manifest.json".
public enum BeleefArchive {
    public static let magic = Data("BLFREP1\n".utf8)
    public static let manifestName = "manifest.json"

    public struct Manifest: Codable, Equatable, Sendable {
        public var format: String
        public var version: Int
        public var reportID: UUID
        public var address: String
        public var kind: String
        public var savedAt: Date
        public init(reportID: UUID, address: String, kind: String, savedAt: Date) {
            self.format = "beleef-report"
            self.version = 1
            self.reportID = reportID
            self.address = address
            self.kind = kind
            self.savedAt = savedAt
        }
    }

    /// True for a path that stays inside the folder it is unpacked into.
    public static func isSafePath(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("/") && !name.contains("\\")
            && !name.split(separator: "/").contains { $0 == ".." || $0 == "." }
    }

    static func appendInt<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    static func readInt<T: FixedWidthInteger>(_ type: T.Type, _ data: Data, at offset: inout Int) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset + size <= data.count else { return nil }
        var v: T = 0
        for i in 0..<size { v = (v << 8) | T(data[data.startIndex + offset + i]) }
        offset += size
        return v
    }

    /// One entry's bytes: compressed when that saves at least a tenth.
    public static func entry(name: String, contents: Data) -> Data {
        var out = Data()
        let nameData = Data(name.utf8)
        appendInt(UInt32(nameData.count), to: &out)
        out.append(nameData)
        var method: UInt8 = 0
        var body = contents
        if contents.count > 256, let packed = try? (contents as NSData).compressed(using: .zlib) as Data,
           packed.count < contents.count * 9 / 10 {
            method = 1
            body = packed
        }
        out.append(method)
        appendInt(UInt64(contents.count), to: &out)
        appendInt(UInt64(body.count), to: &out)
        out.append(body)
        return out
    }

    /// The whole file, from a manifest and files (path relative to the report's folder → bytes).
    public static func pack(manifest: Manifest, files: [(name: String, data: Data)]) -> Data {
        var out = magic
        out.append(entry(name: manifestName, contents: encodedManifest(manifest)))
        for f in files where isSafePath(f.name) && f.name != manifestName {
            out.append(entry(name: f.name, contents: f.data))
        }
        return out
    }

    static func encodedManifest(_ manifest: Manifest) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(manifest)) ?? Data()
    }

    /// Writes the file entry by entry, reading one file at a time, so a report with hundreds of photos
    /// never has to fit in memory. `files` is (path in the report's folder, where it is now).
    public static func write(manifest: Manifest, files: [(name: String, url: URL)], to target: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: target)
        guard fm.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: target)
        defer { try? out.close() }
        try out.write(contentsOf: magic)
        try out.write(contentsOf: entry(name: manifestName, contents: encodedManifest(manifest)))
        for f in files where isSafePath(f.name) && f.name != manifestName {
            guard let data = try? Data(contentsOf: f.url, options: .mappedIfSafe) else { continue }
            try out.write(contentsOf: entry(name: f.name, contents: data))
        }
    }

    /// Goes through a report file entry by entry: the manifest first, then `each` for every file.
    /// Returns the manifest, or nil when it isn't a report file or is damaged.
    @discardableResult
    public static func read(_ data: Data, each: (String, Data) -> Void) -> Manifest? {
        guard data.count > magic.count, data.prefix(magic.count) == magic else { return nil }
        var offset = magic.count
        var manifest: Manifest?
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        while offset < data.count {
            guard let nameLength = readInt(UInt32.self, data, at: &offset), offset + Int(nameLength) <= data.count else { return nil }
            let nameStart = data.startIndex + offset
            let name = String(decoding: data[nameStart..<(nameStart + Int(nameLength))], as: UTF8.self)
            offset += Int(nameLength)
            guard offset < data.count else { return nil }
            let method = data[data.startIndex + offset]
            offset += 1
            guard let size = readInt(UInt64.self, data, at: &offset), let stored = readInt(UInt64.self, data, at: &offset),
                  stored <= UInt64(data.count - offset) else { return nil }
            let start = data.startIndex + offset
            let body = Data(data[start..<(start + Int(stored))])
            offset += Int(stored)
            var contents = body
            if method == 1 {
                guard let raw = try? (body as NSData).decompressed(using: .zlib) as Data else { return nil }
                contents = raw
            } else if method != 0 {
                return nil
            }
            guard UInt64(contents.count) == size else { return nil }
            if manifest == nil {
                // The manifest comes first; without it this is not a report file.
                guard name == manifestName, let m = try? decoder.decode(Manifest.self, from: contents), m.format == "beleef-report" else { return nil }
                manifest = m
            } else if isSafePath(name), name != manifestName {
                each(name, contents)
            }
        }
        return manifest
    }

    /// The manifest and files of a report file, or nil when it isn't one or is damaged.
    public static func unpack(_ data: Data) -> (manifest: Manifest, files: [String: Data])? {
        var files: [String: Data] = [:]
        guard let manifest = read(data, each: { files[$0] = $1 }) else { return nil }
        return (manifest, files)
    }

    /// Which files of a report folder go into its backup: everything but video and leftovers.
    public static func includes(_ path: String) -> Bool {
        let lower = path.lowercased()
        if lower.hasSuffix(".mov") || lower.hasSuffix(".mp4") || lower.hasSuffix(".m4v") { return false }
        if lower.hasPrefix("frames/") { return false }
        let name = (lower as NSString).lastPathComponent
        return !name.hasPrefix(".") && !name.hasSuffix(".tmp")
    }
}

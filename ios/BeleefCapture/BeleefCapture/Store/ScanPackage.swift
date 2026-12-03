import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A whole scan in one file, to keep, send, or open again in a newer version of the app.
    static let beleefScan = UTType(exportedAs: "com.beleef.scan", conformingTo: .data)
}

/// One `.beleefscan` file holding everything a home was built from: RoomPlan's raw structure and every
/// stretch, the camera's record, the mesh grid, marks and their photos, the yard, and optionally the
/// video. Opening it makes a new home built afresh by this version, so a house is scanned once and
/// rebuilt with every improvement.
///
/// The file is plain JSON: `{"format": "beleef-scan", "version": 1, "appBuild", "deviceModel",
/// "exportedAt", "files": {"scan.json": "<base64>", …}}`. Paths are relative to the home's folder.
enum ScanPackage {
    static let format = "beleef-scan"

    /// The files the new home makes for itself; everything else is copied in as it was.
    static let builtFiles: Set<String> = ["project.json", "scan.json", "model.usdz", "mesh.bin"]

    static var appBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown"
    }

    struct Contents {
        var scan: Data
        var files: [String: Data]
        var addressLine1: String
        var addressLine2: String
    }

    /// Every file in a home's folder, as paths relative to it.
    static func files(in folder: URL, includeVideo: Bool) -> [String] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let base = folder.standardizedFileURL.path
        var out: [String] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            var path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            path.removeFirst(base.count)
            while path.hasPrefix("/") { path.removeFirst() }
            if !includeVideo, path.hasSuffix(".mov") || path.hasSuffix(".mp4") { continue }
            out.append(path)
        }
        return out.sorted()
    }

    /// How big the file will be, roughly, in bytes.
    static func size(of folder: URL, includeVideo: Bool) -> Int64 {
        var total: Int64 = 0
        for name in files(in: folder, includeVideo: includeVideo) {
            let url = folder.appendingPathComponent(name)
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total * 4 / 3 + 1024
    }

    /// Writes the home's folder into one `.beleefscan` file in the temporary folder and returns it.
    /// Written piece by piece, so a long video does not have to fit in memory.
    static func write(folder: URL, fileName: String, includeVideo: Bool) throws -> URL {
        let safe = fileName.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Scan" : safe) + ".beleefscan")
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        func put(_ text: String) { out.write(Data(text.utf8)) }
        func quoted(_ text: String) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
            let s = String(decoding: data, as: UTF8.self)
            return String(s.dropFirst().dropLast())
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        put("{\"format\":\(quoted(format)),\"version\":1,\"appBuild\":\(quoted(appBuild)),")
        put("\"deviceModel\":\(quoted(ProblemReport.deviceModel)),\"exportedAt\":\(quoted(stamp)),\"files\":{")
        var first = true
        for name in files(in: folder, includeVideo: includeVideo) {
            guard let input = try? FileHandle(forReadingFrom: folder.appendingPathComponent(name)) else { continue }
            put((first ? "" : ",") + quoted(name) + ":\"")
            first = false
            // Base64 in chunks that are a multiple of three bytes joins up exactly.
            while true {
                let chunk = input.readData(ofLength: 3 * 256 * 1024)
                if chunk.isEmpty { break }
                out.write(chunk.base64EncodedData())
            }
            try? input.close()
            put("\"")
        }
        put("}}")
        return url
    }

    /// Reads a `.beleefscan` file, or a bare `scan.json` from an older "Report a problem" message.
    static func read(_ url: URL) -> Contents? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           (root["format"] as? String) == format,
           let list = root["files"] as? [String: String] {
            var files: [String: Data] = [:]
            for (name, text) in list {
                // Never write outside the new home's folder.
                guard !name.contains(".."), !name.hasPrefix("/") else { continue }
                if let bytes = Data(base64Encoded: text) { files[name] = bytes }
            }
            guard let scan = files["scan.json"] else { return nil }
            var line1 = "", line2 = ""
            if let project = files["project.json"],
               let fields = (try? JSONSerialization.jsonObject(with: project)) as? [String: Any] {
                line1 = fields["addressLine1"] as? String ?? ""
                line2 = fields["addressLine2"] as? String ?? ""
            }
            return Contents(scan: scan, files: files, addressLine1: line1, addressLine2: line2)
        }
        // An older shared scan.json on its own.
        if ScanParser.parse(data) != nil {
            return Contents(scan: data, files: [:], addressLine1: "", addressLine2: "")
        }
        return nil
    }

    /// Copies a home's extra files (video, marks, yard, site picture) into another home's folder,
    /// leaving the files the new home built for itself alone.
    static func copyExtras(from source: URL, to target: URL) {
        let fm = FileManager.default
        for name in files(in: source, includeVideo: true) where !builtFiles.contains(name) {
            let to = target.appendingPathComponent(name)
            guard !fm.fileExists(atPath: to.path) else { continue }
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: source.appendingPathComponent(name), to: to)
        }
    }

    /// True when the home was built by an older version of the app than this one.
    static func isOlder(_ build: String?) -> Bool {
        guard let build, let mine = Double(appBuild), let theirs = Double(build) else { return build == nil }
        return theirs < mine
    }
}

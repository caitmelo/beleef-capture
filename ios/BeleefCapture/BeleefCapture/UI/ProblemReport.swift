import SwiftUI
import UIKit

/// "Report a problem with this scan": the scan file, the plan file and a short summary, ready to send.
/// The video is left out unless the user ticks "Include video".
struct ProblemReportSheet: View {
    var project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var includeVideo = false
    @State private var note = ""
    @State private var files: [URL] = []

    private var hasVideo: Bool { ProjectStore.hasVideo(project.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Send the scan to whoever supports your app, so they can see exactly what the scanner read.")
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("What's included").font(.headline)
                        ForEach(ProblemReport.fileNames(project, includeVideo: includeVideo), id: \.self) { name in
                            Label(name, systemImage: "doc").font(.subheadline)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()

                    TextField("What went wrong? (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .padding(14)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))

                    if hasVideo {
                        Toggle("Include video", isOn: $includeVideo)
                            .tint(Theme.ink)
                            .padding(16)
                            .cardStyle()
                        Text("The video shows the inside of the home. It is only sent if you switch this on.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(ProblemReport.summary(project, note: note))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Group {
                    if files.isEmpty {
                        Button("Prepare report") { prepare() }.buttonStyle(PrimaryButton())
                    } else {
                        ShareLink(items: files) { Text("Share report") }.buttonStyle(PrimaryButton())
                    }
                }
                .padding(20)
                .background(Theme.paper)
            }
            .navigationTitle("Report a problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            // Any change means the files must be made again before sharing.
            .onChange(of: includeVideo) { _, _ in files = [] }
            .onChange(of: note) { _, _ in files = [] }
        }
    }

    private func prepare() {
        files = ProblemReport.files(project, note: note, includeVideo: includeVideo)
    }
}

enum ProblemReport {
    /// The file names in the report, for the list on the sheet.
    static func fileNames(_ p: Project, includeVideo: Bool) -> [String] {
        var names = ["summary.txt"]
        let fm = FileManager.default
        if fm.fileExists(atPath: ProjectStore.scanURL(p.id).path) { names.append("scan.json") }
        if fm.fileExists(atPath: ProjectStore.projectURL(p.id).path) { names.append("project.json") }
        if includeVideo, ProjectStore.hasVideo(p.id) { names.append("video.mov") }
        return names
    }

    /// Copies of the files in a temporary folder. The originals are never touched.
    static func files(_ p: Project, note: String, includeVideo: Bool) -> [URL] {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Problem report \(p.id.uuidString.prefix(8))", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [URL] = []
        let text = dir.appendingPathComponent("summary.txt")
        if (try? summary(p, note: note).data(using: .utf8)?.write(to: text, options: .atomic)) != nil { out.append(text) }
        var sources = [ProjectStore.scanURL(p.id), ProjectStore.projectURL(p.id)]
        if includeVideo, ProjectStore.hasVideo(p.id) { sources.append(ProjectStore.videoURL(p.id)) }
        for source in sources where fm.fileExists(atPath: source.path) {
            let copy = dir.appendingPathComponent(source.lastPathComponent)
            if (try? fm.copyItem(at: source, to: copy)) != nil { out.append(copy) }
        }
        return out
    }

    static func summary(_ p: Project, note: String) -> String {
        let rooms = p.floors.reduce(0) { $0 + $1.rooms.count }
        let walls = p.floors.reduce(0) { $0 + $1.walls.count }
        let loose = p.floors.reduce(0) { $0 + $1.looseEnds.count }
        let approximate = p.approximateRooms.map { ApproximateText.name($0.room) }
        var lines = [
            "Beleef Capture problem report",
            "App: \(AppInfo.version) (\(AppInfo.build))",
            "Device: \(deviceModel)",
            "iOS: \(UIDevice.current.systemVersion)",
            "Levels: \(p.floors.count)",
            "Rooms: \(rooms)",
            "Walls: \(walls)",
            "Loose wall ends: \(loose)",
            "Approximate rooms: \(approximate.isEmpty ? "none" : approximate.joined(separator: ", "))",
            "Accuracy: \(p.accuracy.title)",
            "Scan file: \(FileManager.default.fileExists(atPath: ProjectStore.scanURL(p.id).path) ? "yes" : "no")",
        ]
        if let record = p.scanDiagnostic {
            lines.append("")
            lines.append("How the scan became the plan")
            lines.append(record.text)
        }
        if let pieces = p.loosePieces, !pieces.isEmpty { lines.append("Parts waiting to be lined up: \(pieces.count)") }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { lines.append("Note: \(trimmed)") }
        return lines.joined(separator: "\n")
    }

    /// The hardware name, e.g. "iPhone16,1".
    static var deviceModel: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return UIDevice.current.model }
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }
}

import SwiftUI
import SceneKit
import Photos

/// Everything that exists for one home, each thing shareable: the plans, the scan video, the 3D
/// scan, the scan file, photos, and any inspection reports made at the same address.
struct HomeFileItem: Identifiable, Hashable {
    enum Kind: String { case document, image, video, model, data }
    var id: String
    var title: String
    var detail: String
    var kind: Kind
    var urls: [URL]

    var bytes: Int64 {
        urls.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    var sizeText: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: bytes)
    }
}

enum HomeFiles {
    private static let imageTypes: Set<String> = ["jpg", "jpeg", "png", "heic"]
    private static let videoTypes: Set<String> = ["mov", "mp4", "m4v"]

    /// Every file under a folder, deepest last. Never throws: a missing folder is an empty list.
    static func files(under folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let url as URL in walker {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(url) }
        }
        return out.sorted { $0.path < $1.path }
    }

    /// What is already on the phone for this home. Plans are made separately, by `makePlans`.
    static func stored(for project: Project) -> [HomeFileItem] {
        let folder = ProjectStore.folder(project.id)
        let all = files(under: folder)
        func named(_ name: String) -> URL? { all.first { $0.lastPathComponent == name && $0.deletingLastPathComponent().path == folder.path } }
        var items: [HomeFileItem] = []

        // The footage filmed while scanning: every part, in order.
        let scanVideos = all.filter { videoTypes.contains($0.pathExtension.lowercased()) && $0.lastPathComponent != "walkthrough.mp4" }
        if !scanVideos.isEmpty {
            items.append(HomeFileItem(id: "scanVideo", title: "Scan video",
                                      detail: scanVideos.count == 1 ? "The footage filmed while scanning" : "The footage filmed while scanning, in \(scanVideos.count) parts",
                                      kind: .video, urls: scanVideos))
        }
        if let preview = named("walkthrough.mp4") {
            items.append(HomeFileItem(id: "preview", title: "3D preview video", detail: "A walk through the 3D plan", kind: .video, urls: [preview]))
        }
        if let model = named("model.usdz") {
            items.append(HomeFileItem(id: "model", title: "3D scan", detail: "USDZ, opens in Files and AR Quick Look", kind: .model, urls: [model]))
        }
        let scanFile = ["scan.json", "project.json"].compactMap { named($0) }
        if !scanFile.isEmpty {
            items.append(HomeFileItem(id: "scanFile", title: "Scan file", detail: "The raw scan and the plan, for support or a backup", kind: .data, urls: scanFile))
        }
        if let walk = named("walk.png") {
            items.append(HomeFileItem(id: "yard", title: "Yard picture", detail: "The overhead picture made from your walk outside", kind: .image, urls: [walk]))
        }
        if let site = named("site.jpg") {
            items.append(HomeFileItem(id: "site", title: "Site image", detail: "The satellite or drone image behind the site plan", kind: .image, urls: [site]))
        }
        let skip: Set<String> = ["walk.png", "site.jpg", "logo.png"]
        let photos = all.filter { imageTypes.contains($0.pathExtension.lowercased()) && !skip.contains($0.lastPathComponent) }
        if !photos.isEmpty {
            items.append(HomeFileItem(id: "photos", title: photos.count == 1 ? "1 photo" : "\(photos.count) photos",
                                      detail: "Photos taken of things you marked while scanning", kind: .image, urls: photos))
        }
        return items
    }

    /// Why there is no scan video, in one line. Nil when there is one, or the home was never scanned.
    static func missingVideoNote(for project: Project, items: [HomeFileItem]) -> String? {
        guard !items.contains(where: { $0.id == "scanVideo" }) else { return nil }
        let scanned = FileManager.default.fileExists(atPath: ProjectStore.scanURL(project.id).path)
        guard scanned else { return "No scan video: this plan was drawn by hand." }
        return "No scan video: this scan was made before video was kept, or the video could not be saved."
    }

    /// The finished plans, written to a temporary folder: a PDF and a PNG and JPEG in each 2D style.
    @MainActor
    static func makePlans(for project: Project, store: ProjectStore, imageScale: CGFloat = 2) -> [HomeFileItem] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(project.id.uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let address = project.addressLine1.isEmpty ? "Floor plan" : project.addressLine1
        var pdfs: [URL] = []
        var images: [URL] = []
        // A plan with something still to fix (walls crossing, a part turned, rooms unnamed) is never
        // written out: the same rule as the export screen.
        let blocked = !project.exportBlockers.isEmpty
        let styles: [(PlanTemplate, String)] = blocked ? [] : [(.colour, "Floor plan"), (.mono, "Floor plan BW")]
        for (style, suffix) in styles {
            // The same site drawing as the export screen: only when it is switched on, with its picture.
            var input = SheetRenderer.Input(project: project, template: style,
                                            includeSite: project.site.source != .none && project.site.showOnPlan,
                                            siteImage: store.siteImage(project))
            input.logo = store.logo(for: project)
            input.logoPlacement = project.logo ?? store.logoPlacement
            let base = PlanNumbers.fileName(from: "\(address) - \(suffix)")
            let pdf = dir.appendingPathComponent("\(base).pdf")
            if (try? SheetRenderer.pdf(input).write(to: pdf, options: .atomic)) != nil { pdfs.append(pdf) }
            let pageTotal = SheetRenderer.pageCount(input)
            for n in 0..<pageTotal {
                let image = SheetRenderer.image(input, scale: imageScale, page: n)
                let name = pageTotal > 1 ? "\(base) page \(n + 1)" : base
                let png = dir.appendingPathComponent("\(name).png")
                if let data = image.pngData(), (try? data.write(to: png, options: .atomic)) != nil { images.append(png) }
                let jpg = dir.appendingPathComponent("\(name).jpg")
                if let data = image.jpegData(compressionQuality: 0.92), (try? data.write(to: jpg, options: .atomic)) != nil { images.append(jpg) }
            }
        }
        var items: [HomeFileItem] = []
        if !pdfs.isEmpty {
            items.append(HomeFileItem(id: "pdf", title: "Floor plan PDF", detail: "Colour, and black and white", kind: .document, urls: pdfs))
        }
        if !images.isEmpty {
            items.append(HomeFileItem(id: "images", title: "Floor plan images", detail: "PNG and JPEG in each style", kind: .image, urls: images))
        }
        // The 3D plan as a model file, one per level. Skipped for a very large home, where writing
        // it would hold the screen up.
        let levels = project.floors.filter { !$0.walls.isEmpty }
        let wallTotal = levels.reduce(0) { $0 + $1.walls.count }
        if !levels.isEmpty, wallTotal <= 600 {
            var models: [URL] = []
            for level in levels {
                let built = PlanScene.build(level, options: .cutaway(project))
                let label = levels.count > 1 ? " \(level.name)" : ""
                let file = dir.appendingPathComponent(PlanNumbers.fileName(from: "\(address) - 3D plan\(label)") + ".usdz")
                try? FileManager.default.removeItem(at: file)
                if built.scene.write(to: file, options: nil, delegate: nil, progressHandler: nil),
                   FileManager.default.fileExists(atPath: file.path) {
                    models.append(file)
                }
            }
            if !models.isEmpty {
                items.append(HomeFileItem(id: "planModel", title: "3D plan model", detail: "USDZ of the drawn plan, opens in Files and AR Quick Look", kind: .model, urls: models))
            }
        }
        return items
    }

    /// Inspection reports made at this address: each one's PDF, video and photos.
    @MainActor
    static func inspections(for project: Project) -> [HomeFileItem] {
        // The same matching the reports use between themselves: "12 Smith St" is "12 Smith Street",
        // and a different unit or street number is never the same place.
        let home = [project.addressLine1, project.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
        guard !project.addressLine1.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let root = InspectionStore.root
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var items: [HomeFileItem] = []
        for folder in folders {
            let file = folder.appendingPathComponent("report.json")
            guard let data = try? Data(contentsOf: file),
                  let report = try? JSONDecoder().decode(ConditionReport.self, from: data) else { continue }
            let likeness = max(ConditionReport.addressLikeness(home, report.address),
                               ConditionReport.addressLikeness(project.addressLine1, report.address))
            guard likeness >= 0.6 else { continue }
            var urls: [URL] = []
            if let pdf = ConditionReportPDF.write(report) { urls.append(pdf) }
            let all = files(under: folder)
            urls += all.filter { videoTypes.contains($0.pathExtension.lowercased()) }
            urls += all.filter { imageTypes.contains($0.pathExtension.lowercased()) && $0.path.contains("/photos/") }
            guard !urls.isEmpty else { continue }
            let day = report.createdAt.formatted(date: .abbreviated, time: .omitted)
            items.append(HomeFileItem(id: "inspection-\(report.id.uuidString)", title: report.kind.reportTitle,
                                      detail: "\(day) · report, video and photos", kind: .document, urls: urls))
        }
        return items
    }

    /// Saves videos and pictures to the Photos app. Asks for add-only access the first time.
    static func saveToPhotos(_ urls: [URL], done: @escaping (String) -> Void) {
        let media = urls.filter { videoTypes.contains($0.pathExtension.lowercased()) || imageTypes.contains($0.pathExtension.lowercased()) }
        guard !media.isEmpty else { done("Nothing here can go to Photos."); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { done("Allow Photos access in Settings to save here.") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                for url in media {
                    if videoTypes.contains(url.pathExtension.lowercased()) {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                    }
                }
            }, completionHandler: { ok, _ in
                DispatchQueue.main.async { done(ok ? "Saved to Photos" : "Couldn't save to Photos.") }
            })
        }
    }
}

/// The "Files" page for a home.
struct HomeFilesScreen: View {
    var project: Project
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [HomeFileItem] = []
    @State private var preparing = true
    @State private var note: String?
    @State private var message: String?
    /// How big the plan images are made: for the web, or for print.
    @State private var imageSize: ExportImageSize = .web

    private var everything: [URL] { items.flatMap(\.urls) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(project.addressLine1.isEmpty ? "This home" : project.addressLine1)
                        .font(.system(size: 20, weight: .semibold))
                    Text("Everything kept for this home. Share sends a file to Mail, Messages, AirDrop or Save to Files.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !everything.isEmpty {
                        ShareLink(items: everything) {
                            Label("Share everything", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButton())
                    }
                    if preparing {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Making the floor plan files…").font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Image size").font(.footnote).foregroundStyle(Theme.muted)
                        Picker("Image size", selection: $imageSize) {
                            ForEach(ExportImageSize.allCases) { size in Text(size.title).tag(size) }
                        }
                        .pickerStyle(.segmented)
                        Text(imageSize.detail).font(.caption).foregroundStyle(Theme.muted)
                    }
                    .onChange(of: imageSize) { _, _ in
                        preparing = true
                        Task { await load() }
                    }
                    ForEach(items) { item in row(item) }
                    if let note {
                        Text(note).font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let message {
                        Text(message).font(.footnote.weight(.semibold))
                    }
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await load() }
    }

    private func row(_ item: HomeFileItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon(item.kind)).frame(width: 26).foregroundStyle(Theme.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("\(item.detail) · \(item.sizeText)").font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                ShareLink(items: item.urls) { Text("Share") }.buttonStyle(SecondaryButton())
                if item.kind == .video || item.kind == .image {
                    Button("Save to Photos") {
                        message = "Saving…"
                        HomeFiles.saveToPhotos(item.urls) { message = $0 }
                    }
                    .buttonStyle(SecondaryButton())
                }
            }
        }
        .padding(16)
        .cardStyle()
        .accessibilityElement(children: .contain)
    }

    private func icon(_ kind: HomeFileItem.Kind) -> String {
        switch kind {
        case .document: return "doc.richtext"
        case .image: return "photo"
        case .video: return "video"
        case .model: return "cube"
        case .data: return "doc.zipper"
        }
    }

    private func load() async {
        let stored = HomeFiles.stored(for: project)
        items = stored
        note = HomeFiles.missingVideoNote(for: project, items: stored)
        // The plans take a moment to draw; the rest of the list is already up.
        try? await Task.sleep(nanoseconds: 80_000_000)
        let pageSize = SheetRenderer.page(SheetRenderer.settled(project, template: .colour))
        let plans = HomeFiles.makePlans(for: project, store: store, imageScale: imageSize.scale(for: pageSize))
        let reports = HomeFiles.inspections(for: project)
        items = plans + stored + reports
        preparing = false
    }
}

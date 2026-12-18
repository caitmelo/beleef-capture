import CoreGraphics
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

/// "Use an ingoing report from a PDF": when someone else did the ingoing inspection (another agency,
/// or a paper form that was scanned), its PDF becomes this property's ingoing report. Each page is
/// read on the phone (its text, or OCR when the page is a scan) and its photos are taken out; Claude
/// turns the text into rooms and rows a batch of pages at a time; the photos go in the room whose
/// heading is on their page. The new report is marked "from PDF" and keeps the original PDF. The
/// mapping itself is in Core/IngoingFromPDF.swift.
enum IngoingPDFReader {
    enum Failure: LocalizedError {
        case unreadable
        case noKey
        case nothingFound
        case ai(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: return "That PDF couldn't be opened."
            case .noKey: return "Reading a PDF needs AI. Add your Claude key in Settings, then try again."
            case .nothingFound: return "No rooms could be read from this PDF."
            case .ai(let message): return message
            }
        }
    }

    /// What was read from the pages on the phone.
    struct Pages {
        var texts: [String]
        var photos: [PDFPagePhoto]
        var scanned: Int
    }

    /// Below this many characters a page is treated as a scan and read by OCR.
    static let scanBelow = 40
    /// Smaller pictures are logos, ticks and icons, not photos.
    static let minPhotoSide = 200

    /// Reads the PDF into a new ingoing report, saves it, and returns it. `progress` gets 0…1 and what is happening.
    @MainActor
    static func run(pdf: URL, address: String, store: InspectionStore,
                    progress: @escaping @MainActor (Double, String) -> Void) async throws -> ConditionReport {
        guard let key = InspectionAI.key else { throw Failure.noKey }
        let id = UUID()
        var name = pdf.lastPathComponent
        if !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
        let original = InspectionStore.referenceURL(id, name)
        do {
            let scoped = pdf.startAccessingSecurityScopedResource()
            defer { if scoped { pdf.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: original)
            try FileManager.default.copyItem(at: pdf, to: original)
        } catch {
            throw Failure.unreadable
        }
        do {
            return try await read(original: original, name: name, id: id, key: key, address: address, store: store, progress: progress)
        } catch {
            // Nothing half-made is left behind.
            try? FileManager.default.removeItem(at: InspectionStore.root.appendingPathComponent(id.uuidString, isDirectory: true))
            throw error
        }
    }

    @MainActor
    private static func read(original: URL, name: String, id: UUID, key: String, address: String, store: InspectionStore,
                             progress: @escaping @MainActor (Double, String) -> Void) async throws -> ConditionReport {
        progress(0, "Opening the PDF…")
        let pages = try await Task.detached(priority: .userInitiated) { () -> Pages in
            try await IngoingPDFReader.readPages(original, id: id, progress: progress)
        }.value
        let count = pages.texts.count
        guard pages.texts.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw Failure.nothingFound }

        // Claude, a batch of pages at a time.
        let batches = IngoingPDF.batches(pages.texts.map(\.count))
        var parts: [[PDFRoom]] = []
        var dated: Date?
        for (n, range) in batches.enumerated() {
            try Task.checkCancellation()
            progress(0.6 + 0.38 * Double(n) / Double(max(1, batches.count)),
                     count == 1 ? "Reading the rooms…" : "Reading the rooms: pages \(range.lowerBound + 1)–\(range.upperBound) of \(count)")
            let batch = range.map { (number: $0 + 1, text: pages.texts[$0]) }
                .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !batch.isEmpty else { continue }
            let reply: String
            do {
                reply = try await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil,
                                                 parts: [.text(IngoingPDF.prompt(pages: batch))], maxTokens: 12_000, timeout: 240)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw Failure.ai((error as? LocalizedError)?.errorDescription ?? "The PDF couldn't be read. Try again.")
            }
            let parsed = IngoingPDF.parseReply(reply)
            if dated == nil { dated = parsed.date }
            parts.append(parsed.rooms)
        }
        let rooms = IngoingPDF.merge(parts)
        guard !rooms.isEmpty else { throw Failure.nothingFound }

        progress(0.99, "Putting the photos in their rooms…")
        var headings: [Int: String] = [:]
        let names = rooms.map(\.name)
        for (i, text) in pages.texts.enumerated() {
            if let h = IngoingPDF.heading(of: text, rooms: names) { headings[i + 1] = h }
        }
        let pageRooms = IngoingPDF.pageRooms(pageCount: count, rooms: rooms, headings: headings)
        let byRoom = IngoingPDF.assign(pages.photos, pageRooms: pageRooms)
        let photos = byRoom.mapValues { list in
            list.map { p -> ReportPhoto in
                var photo = ReportPhoto(fileName: p.fileName, time: nil, phase: .start, caption: "From the PDF, page \(p.page)")
                photo.takenAt = dated
                return photo
            }
        }
        let source = PDFBaselineSource(fileName: name, dated: dated, pages: count, scannedPages: pages.scanned)
        let report = IngoingPDF.report(id: id, address: address, rooms: rooms, photos: photos, source: source)
        store.save(report)
        progress(1, "Done")
        return report
    }

    // MARK: Pages, on the phone

    private static func readPages(_ url: URL, id: UUID, progress: @escaping @MainActor (Double, String) -> Void) async throws -> Pages {
        guard let document = PDFDocument(url: url) else { throw Failure.unreadable }
        let count = document.pageCount
        var texts: [String] = []
        var photos: [(photo: PDFPagePhoto, hash: Int)] = []
        var scanned = 0
        for i in 0..<count {
            try Task.checkCancellation()
            let read: (text: String, scan: Bool, images: [(Data, Int)]) = autoreleasepool {
                guard let page = document.page(at: i) else { return ("", false, []) }
                let text = page.string ?? ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= scanBelow {
                    return (text, false, pageImages(page))
                }
                // A scanned page: its picture is the page itself, so no photos are taken from it.
                return (ocr(page), true, [])
            }
            texts.append(read.text)
            if read.scan { scanned += 1 }
            for (n, image) in read.images.enumerated() {
                let file = "pdf-p\(i + 1)-\(n + 1)-\(UUID().uuidString.prefix(8)).jpg"
                guard (try? image.0.write(to: InspectionStore.photoURL(id, file), options: .atomic)) != nil else { continue }
                photos.append((PDFPagePhoto(fileName: file, page: i + 1), image.1))
            }
            await progress(0.6 * Double(i + 1) / Double(max(1, count)), "Reading page \(i + 1) of \(count)" + (read.scan ? " (scanned)" : ""))
        }
        // The same picture on three or more pages is a logo or a letterhead.
        var seen: [Int: Int] = [:]
        for p in photos { seen[p.hash, default: 0] += 1 }
        var kept: [PDFPagePhoto] = []
        for p in photos {
            if (seen[p.hash] ?? 0) >= 3 {
                try? FileManager.default.removeItem(at: InspectionStore.photoURL(id, p.photo.fileName))
            } else {
                kept.append(p.photo)
            }
        }
        return Pages(texts: texts, photos: kept, scanned: scanned)
    }

    /// The text of a scanned page, line by line; cells on one line are joined with " | " so tables keep their rows.
    static func ocr(_ page: PDFPage) -> String {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return "" }
        let scale = min(3, 2200 / max(bounds.width, bounds.height))
        let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        guard let cg = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-AU", "en-GB", "en-US"]
        guard (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])) != nil else { return "" }
        let found = (request.results ?? []).compactMap { obs -> (box: CGRect, text: String)? in
            guard let s = obs.topCandidates(1).first?.string else { return nil }
            return (obs.boundingBox, s)
        }
        // Top of the page first (Vision's y goes up), then left to right.
        let sorted = found.sorted { $0.box.midY > $1.box.midY }
        var lines: [[(box: CGRect, text: String)]] = []
        for item in sorted {
            if let last = lines.last?.first, abs(last.box.midY - item.box.midY) < max(last.box.height, item.box.height) * 0.5 {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        return lines.map { line in line.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " | ") }.joined(separator: "\n")
    }

    /// The photos drawn on a page, as JPEG, each with a fingerprint to spot logos.
    static func pageImages(_ page: PDFPage) -> [(Data, Int)] {
        guard let cgPage = page.pageRef, let dict = cgPage.dictionary else { return [] }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources), let resources else { return [] }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return [] }
        final class Box { var images: [(Data, Int)] = [] }
        let box = Box()
        CGPDFDictionaryApplyBlock(xobjects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let info = CGPDFStreamGetDictionary(stream) else { return true }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(info, "Subtype", &subtype), let subtype, String(cString: subtype) == "Image" else { return true }
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0, bits: CGPDFInteger = 8
            _ = CGPDFDictionaryGetInteger(info, "Width", &width)
            _ = CGPDFDictionaryGetInteger(info, "Height", &height)
            _ = CGPDFDictionaryGetInteger(info, "BitsPerComponent", &bits)
            guard width >= IngoingPDFReader.minPhotoSide || height >= IngoingPDFReader.minPhotoSide, min(width, height) >= 120 else { return true }
            var format = CGPDFDataFormat.raw
            guard let raw = CGPDFStreamCopyData(stream, &format) as Data? else { return true }
            let image: UIImage?
            switch format {
            case .jpegEncoded, .JPEG2000: image = UIImage(data: raw)
            case .raw: image = IngoingPDFReader.rawImage(raw, width: Int(width), height: Int(height), bits: Int(bits))
            @unknown default: image = nil
            }
            guard let image, let jpeg = IngoingPDFReader.smaller(image).jpegData(compressionQuality: 0.8) else { return true }
            box.images.append((jpeg, raw.count &* 31 &+ raw.prefix(4096).hashValue))
            return true
        }, nil)
        return box.images
    }

    /// An uncompressed 8-bit RGB or grey picture.
    static func rawImage(_ data: Data, width: Int, height: Int, bits: Int) -> UIImage? {
        guard bits == 8, width > 0, height > 0 else { return nil }
        let components: Int
        if data.count == width * height * 3 {
            components = 3
        } else if data.count == width * height {
            components = 1
        } else {
            return nil
        }
        let space = components == 3 ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray()
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * components,
                               bytesPerRow: width * components, space: space,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// At most 2000 points on the longest side.
    static func smaller(_ image: UIImage) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > 2000 else { return image }
        let s = 2000 / side
        let size = CGSize(width: (image.size.width * s).rounded(), height: (image.size.height * s).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// The sheet: choose the PDF, then a ring while it is read. Keeps the screen awake; Cancel stops it.
struct IngoingPDFSheet: View {
    var address: String
    var store: InspectionStore
    var done: (ConditionReport) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var choosing = false
    @State private var fraction = 0.0
    @State private var step = ""
    @State private var task: Task<Void, Never>?
    @State private var problem: String?

    private var running: Bool { task != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Ingoing report from a PDF").font(Theme.title(22)).foregroundStyle(Theme.ink)
                Spacer()
                Button(running ? "Stop" : "Cancel") { stop() }.font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
            }
            if running {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Theme.line, lineWidth: 5)
                        Circle().trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                            .stroke(Theme.ink, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((fraction * 100).rounded()))%").font(.system(.body, weight: .semibold)).foregroundStyle(Theme.ink)
                    }
                    .frame(width: 92, height: 92)
                    .animation(.easeInOut(duration: 0.2), value: fraction)
                    Text(step).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    Text("Keep Beleef open until it finishes. A long PDF takes a few minutes.")
                        .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            } else {
                Text("For an outgoing inspection when the ingoing was done by someone else. The PDF's rooms, ticks, comments and photos become this property's ingoing report, marked \u{201C}from PDF\u{201D}, and the outgoing is compared with it. The original PDF is kept.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                TextField("Address of the property", text: $typed)
                    .font(.system(.subheadline))
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                Button("Choose the PDF") { choosing = true }
                    .buttonStyle(PrimaryButton())
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(typed.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
            Spacer()
        }
        .padding(18)
        .background(Theme.paper.ignoresSafeArea())
        .interactiveDismissDisabled(running)
        .onAppear { if typed.isEmpty { typed = address } }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            start(url)
        }
    }

    private func start(_ url: URL) {
        problem = nil
        fraction = 0
        step = "Opening the PDF…"
        UIApplication.shared.isIdleTimerDisabled = true
        let place = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task { @MainActor in
            defer {
                task = nil
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let report = try await IngoingPDFReader.run(pdf: url, address: place, store: store) { f, s in
                    fraction = f
                    step = s
                }
                done(report)
                dismiss()
            } catch is CancellationError {
                problem = nil
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "The PDF couldn't be read."
            }
        }
    }

    private func stop() {
        if let task {
            task.cancel()
        } else {
            dismiss()
        }
    }
}

/// On a report whose start of tenancy came from a PDF: "Ingoing (from PDF, dated …)", and the original to open.
struct PDFBaselineLine: View {
    var report: ConditionReport
    @State private var viewing = false

    var body: some View {
        if let source = report.startFromPDF {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").foregroundStyle(Theme.muted)
                Text("\(report.ingoingLabel) · \(source.pages) page\(source.pages == 1 ? "" : "s")")
                    .font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if FileManager.default.fileExists(atPath: InspectionStore.referenceURL(report.id, source.fileName).path) {
                    Button("Open PDF") { viewing = true }.font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                }
            }
            .padding(.top, 6)
            .sheet(isPresented: $viewing) {
                NavigationStack {
                    PDFPreview(url: InspectionStore.referenceURL(report.id, source.fileName))
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(source.fileName)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { viewing = false } } }
                }
            }
        }
    }
}

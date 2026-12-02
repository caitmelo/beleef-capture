import PDFKit
import UIKit

/// Reads a reference floor plan and works out how it is drawn, using the AI analysis built into the app.
enum TemplateMatcher {
    enum Outcome {
        case matched(BrandTemplate)
        /// This build has no AI analysis.
        case noAI
        case failed(String)
    }

    static var canMatch: Bool { InspectionAI.hasKey }

    static let noAIMessage = "Matching a reference needs AI analysis, which isn't in this version"

    static func match(_ image: UIImage, style: PlanTemplate) async -> Outcome {
        guard let key = InspectionAI.key else { return .noAI }
        guard let jpeg = shrink(image, maxSide: 1600).jpegData(compressionQuality: 0.8) else {
            return .failed("That image couldn't be read. Try another.")
        }
        do {
            let reply = try await ClaudeAPI.send(key: key, model: ClaudeAPI.defaultModel, system: nil,
                                                 parts: [.jpeg(jpeg), .text(TemplateParser.prompt(style: style.title))],
                                                 maxTokens: 1500, timeout: 90)
            guard let template = TemplateParser.parse(reply) else {
                return .failed("The style couldn't be read from that plan. Set it by hand below, or try a clearer image.")
            }
            return .matched(template)
        } catch is CancellationError {
            return .failed("Cancelled.")
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? "The style couldn't be read. Check the internet connection and try again.")
        }
    }

    static func shrink(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide, longest > 0 else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// An image file, or the first page of a PDF, as a picture.
    static func image(fromFile url: URL) -> UIImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: url), let page = document.page(at: 0) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 1, box.height > 1 else { return nil }
            let scale = min(2000 / max(box.width, box.height), 3)
            return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

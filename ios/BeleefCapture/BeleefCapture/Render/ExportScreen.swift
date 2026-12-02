import SwiftUI

struct ExportScreen: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var template: PlanTemplate = .colour
    @State private var includeSite = true
    @State private var preview: UIImage?
    @State private var pdfURL: URL?
    @State private var pngURL: URL?
    @State private var working = false

    private var hasSite: Bool { model.siteImage != nil && model.project.site.source != .none }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Template", selection: $template) {
                        ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if hasSite {
                        Toggle("Include the site plan", isOn: $includeSite)
                    }

                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                        if let preview {
                            Image(uiImage: preview).resizable().scaledToFit().padding(6)
                        }
                        if working { ProgressView() }
                    }
                    .aspectRatio(SheetRenderer.pageSize.width / SheetRenderer.pageSize.height, contentMode: .fit)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
                    .shadow(color: .black.opacity(0.06), radius: 10, y: 4)

                    HStack(spacing: 12) {
                        if let pdfURL {
                            ShareLink(item: pdfURL) { Label("PDF", systemImage: "doc.richtext") }
                                .buttonStyle(PrimaryButton())
                        }
                        if let pngURL {
                            ShareLink(item: pngURL) { Label("PNG", systemImage: "photo") }
                                .buttonStyle(SecondaryButton())
                        }
                    }
                    .disabled(working)

                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("Internal", value: MeasureFormat.area(model.project.internalArea))
                        LabeledContent("External", value: MeasureFormat.area(model.project.externalArea))
                        if model.project.agencyName.isEmpty {
                            Text("Add your agency name under More → Address and branding.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    .font(.subheadline)
                }
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                template = model.project.template
                includeSite = model.project.site.showOnPlan
                render()
            }
            .onChange(of: template) { _, t in
                if model.project.template != t { model.editProject { $0.template = t } }
                render()
            }
            .onChange(of: includeSite) { _, _ in render() }
        }
    }

    private func render() {
        working = true
        model.saveNow()
        let project = model.project
        let t = template
        let site = includeSite && hasSite
        let siteImage = model.siteImage
        Task { @MainActor in
            // Let the spinner show before the work starts.
            try? await Task.sleep(nanoseconds: 50_000_000)
            var input = SheetRenderer.Input(project: project, template: t, includeSite: site, siteImage: siteImage)
            if t == .iso3D {
                input.isoImages = project.floors.filter { !$0.walls.isEmpty }.compactMap {
                    PlanScene.snapshot($0, template: t, size: CGSize(width: 1800, height: 1400))
                }
            }
            preview = SheetRenderer.image(input, scale: 1)
            let base = fileName(project, t)
            let dir = FileManager.default.temporaryDirectory
            let pdf = dir.appendingPathComponent("\(base).pdf")
            let png = dir.appendingPathComponent("\(base).png")
            try? SheetRenderer.pdf(input).write(to: pdf, options: .atomic)
            try? SheetRenderer.image(input, scale: 3).pngData()?.write(to: png, options: .atomic)
            pdfURL = pdf
            pngURL = png
            working = false
        }
    }

    private func fileName(_ p: Project, _ t: PlanTemplate) -> String {
        let name = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1
        let suffix: String
        switch t {
        case .colour: suffix = "Floor plan"
        case .mono: suffix = "Floor plan BW"
        case .iso3D: suffix = "3D plan"
        }
        let raw = "\(name) - \(suffix)"
        return raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
    }
}

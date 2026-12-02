import SwiftUI

/// The last step after a scan: the finished sheet, with one button to share it.
/// Everything else (template, site plan, logo, north symbol, disclaimer) is behind "Change settings".
struct FinishedPlanStep: View {
    @ObservedObject var model: EditorModel
    /// Open the plan in the editor.
    var edit: () -> Void
    /// Back to the list of homes.
    var close: () -> Void
    @State private var preview: UIImage?
    @State private var pdfURL: URL?
    @State private var working = true
    @State private var showSettings = false
    @State private var siteSetup = false
    @State private var showYard = false

    private var pageSize: CGSize {
        let p = model.project
        return SheetRenderer.page(SheetRenderer.settled(p, template: p.template,
                                                        showSite: p.site.showOnPlan && p.site.source != SiteSource.none))
    }

    /// The site plan chosen last time, if this home doesn't have one yet. It needs lining up, so it is offered, not added.
    private var siteToOffer: SiteSource? {
        let wanted = model.store.rememberedSiteSource
        guard wanted != SiteSource.none, model.project.site.source == SiteSource.none else { return nil }
        return wanted
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Your plan is ready").font(Theme.title(26))
                        Spacer()
                        Button("Done") { close() }.font(.system(size: 17, weight: .semibold))
                    }
                    AccuracyTag(accuracy: model.project.accuracy)
                    // What the walk outside found for the site plan. Never in the way of sharing.
                    YardRow(model: model) { showYard = true }
                        .sheet(isPresented: $showYard) { YardScreen(model: model) }
                    ZStack {
                        Color.white
                        if let preview { Image(uiImage: preview).resizable().scaledToFit() }
                        if working { ProgressView() }
                    }
                    .aspectRatio(pageSize.width / pageSize.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                    if let source = siteToOffer {
                        Button(siteOfferTitle(source)) { siteSetup = true }
                            .font(.system(size: 15, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(20)
            }
            VStack(spacing: 10) {
                if let pdfURL {
                    ShareLink(item: pdfURL) { Text("Share") }.buttonStyle(PrimaryButton())
                } else {
                    Button("Share") {}.buttonStyle(PrimaryButton()).disabled(true).opacity(0.4)
                }
                HStack(spacing: 10) {
                    Button("Edit plan") { edit() }.buttonStyle(SecondaryButton())
                    Button("Change settings") { showSettings = true }.buttonStyle(SecondaryButton())
                }
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear { render() }
        .sheet(isPresented: $showSettings, onDismiss: { render() }) { ExportScreen(model: model) }
        .sheet(isPresented: $siteSetup, onDismiss: {
            model.store.rememberChoices(from: model.project)
            render()
        }) {
            SitePlanScreen(model: model, initial: siteToOffer ?? .satellite)
        }
    }

    private func siteOfferTitle(_ source: SiteSource) -> String {
        switch source {
        case .photo: return "Add a drone photo site plan"
        case .lot: return "Add the lot boundary site plan"
        default: return "Add the satellite site plan"
        }
    }

    /// Draws the sheet exactly as Export does, with the logo where it was last put.
    private func render() {
        working = true
        model.saveNow()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            let project = model.project
            var input = SheetRenderer.Input(project: project, template: project.template,
                                            includeSite: project.site.showOnPlan && project.site.source != SiteSource.none,
                                            siteImage: model.siteImage)
            if project.template == .iso3D {
                var images: [UIImage] = []
                for floor in project.floors where !floor.walls.isEmpty {
                    if let image = PlanScene.snapshot(floor, options: .cutaway(project), size: CGSize(width: 1800, height: 1400)) {
                        images.append(image)
                    }
                }
                input.isoImages = images
            }
            input.logo = model.store.logo(for: project)
            input.logoPlacement = project.logo ?? model.store.logoPlacement
            preview = SheetRenderer.image(input, scale: 1.5)
            let name = project.addressLine1.isEmpty ? "Floor plan" : project.addressLine1
            let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) - Floor plan.pdf")
            do {
                try SheetRenderer.pdf(input).write(to: url, options: .atomic)
                pdfURL = url
            } catch {
                pdfURL = nil
            }
            working = false
        }
    }
}

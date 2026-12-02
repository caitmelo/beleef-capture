import MapKit
import PDFKit
import PhotosUI
import RoomPlan
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import simd

struct RootView: View {
    @StateObject private var model = CaptureModel()

    var body: some View {
        Group {
            if !RoomCaptureSession.isSupported && !PreviewFixture.enabled {
                FallbackView()
            } else {
                switch model.phase {
                case .home:
                    HomeShell(model: model)
                case .tips:
                    TipsView(model: model)
                case .address:
                    AddressConfirmView(model: model)
                case .site:
                    SiteStepView(model: model)
                case .templates:
                    TemplatePickView(model: model)
                case .outdoor:
                    OutdoorDrawView(model: model)
                case .details:
                    JobDetailsView(model: model)
                case .drawing:
                    DrawingView(model: model)
                case .plans, .job:
                    JobView(model: model)
                case .scanning:
                    if PreviewFixture.enabled {
                        FixtureScanView(model: model)
                    } else {
                        CaptureStage(model: model)
                    }
                case .review:
                    if PreviewFixture.enabled {
                        ReviewScene(model: model)
                    } else {
                        CaptureStage(model: model)
                    }
                case .saved:
                    SavedScanView(model: model)
                case .done(let id):
                    ResultView(id: id, server: model.serverURL) {
                        model.backHome()
                        model.reviewWalls = []
                        _ = id
                    }
                case .failed(let message):
                    FailureView(message: message) { model.backHome() }
                }
            }
        }
        .preferredColorScheme(.light)
        .onAppear {
            model.place.onPlace = { line1, line2, coordinate in
                Task { @MainActor in
                    if model.addressLine1.isEmpty {
                        let full = [line1, line2].filter { !$0.isEmpty }.joined(separator: ", ")
                        if !full.isEmpty { model.addressLine1 = full }
                    }
                    model.pin = AddressPin(latitude: coordinate.latitude, longitude: coordinate.longitude)
                }
            }
            if !PreviewFixture.enabled {
                model.place.start()
            }
            model.savedScans = ScanArchive.list()
            model.canRecover = ScanArchive.hasUnrecoveredPartial()
            PreviewFixture.prepare(model)
        }
    }
}

private struct HomeShell: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.homeTab == .account {
                    AccountPage(model: model)
                } else {
                    HomePage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                tab("Home", selected: model.homeTab == .home) { model.homeTab = .home }
                tab("Scan", selected: false) { model.startScan() }
                tab("Account", selected: model.homeTab == .account) { model.homeTab = .account }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(Color.white)
        }
        .background(Color.white)
    }

    private func tab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .foregroundStyle(selected ? Color.white : Color.black)
                .background(selected ? Color.black : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct HomePage: View {
    @ObservedObject var model: CaptureModel

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(greeting)
                    .font(.custom("Times New Roman", size: 36))
                Text("Walk the whole home in one go. White lines show what the phone has seen.")
                    .foregroundStyle(.secondary)
                if model.statusLine == "Your floor plan is ready." || model.statusLine == "Draft saved on this iPhone." {
                    Text(model.statusLine)
                        .font(.subheadline.weight(.semibold))
                }
                if !model.jobs.isEmpty || !model.jobQuery.isEmpty {
                    TextField("Search jobs", text: $model.jobQuery)
                        .textFieldStyle(.roundedBorder)
                }
                Button("Scan") { model.startScan() }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                if model.canRecover {
                    Button("Recover last scan") { model.recoverLastScan() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !listedJobs.isEmpty {
                    Text("Jobs")
                        .font(.caption)
                        .textCase(.uppercase)
                    ForEach(listedJobs) { job in
                        Button {
                            model.openJob(job)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(job.address)
                                    if !job.client.isEmpty || !job.agent.isEmpty {
                                        Text([job.agent, job.client].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(job.status)
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !model.savedScans.isEmpty {
                    Text("Saved scans")
                        .font(.caption)
                        .textCase(.uppercase)
                    ForEach(model.savedScans) { scan in
                        Button {
                            model.openSavedAndPlan(scan)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(scan.addressLine1)
                                Text(scan.uploadState == "queued" ? "Saved, uploading in the background." : "Saved on this iPhone.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(24)
        }
    }

    private var listedJobs: [ScanJob] {
        let query = model.jobQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.jobs }
        return model.jobs.filter { job in
            "\(job.address) \(job.agent) \(job.client) \(job.notes) \(job.status)".localizedCaseInsensitiveContains(query)
        }
    }
}

private struct AccountPage: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("This iPhone")
                    .font(.custom("Times New Roman", size: 36))
                Text("\(model.savedScans.count) scan\(model.savedScans.count == 1 ? "" : "s") saved here.")
                Text("Scans and floor plans stay on this iPhone. An upload address is optional.")
                    .foregroundStyle(.secondary)
                TextField("Upload address, optional", text: $model.serverURL)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                Text("Branding")
                    .font(.caption)
                    .textCase(.uppercase)
                    .padding(.top, 8)
                TextField("Agency", text: $model.brand.agency)
                    .textFieldStyle(.roundedBorder)
                TextField("Logo word", text: $model.brand.logoText)
                    .textFieldStyle(.roundedBorder)
                TextField("Disclaimer", text: $model.brand.disclaimer, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)
                Text("A logo word replaces the mark on Stone sheets. A disclaimer replaces the line under the plan.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Developer")
                    .font(.caption)
                    .textCase(.uppercase)
                    .padding(.top, 8)
                Toggle("Test mode", isOn: Binding(
                    get: { model.testMode },
                    set: { model.setTestMode($0) }
                ))
                Text(model.testMode ? "On. One scan can make Ausrealty, Stone, and Stone 3D together. Turn this off for a single plan." : "Off. Each scan makes one plan.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Help") { model.showHelp = true }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(24)
            .onChange(of: model.brand) { _, brand in
                ScanArchive.saveBrand(brand)
            }
        }
        .sheet(isPresented: $model.showHelp) {
            HelpChatView(model: model, jobID: model.activeScanID)
        }
    }
}

private struct AddressConfirmView: View {
    @ObservedObject var model: CaptureModel
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        VStack(spacing: 0) {
            Map(position: $position) {
                if let pin = model.pin {
                    Marker("", coordinate: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: model.pin) { _, pin in
                guard let pin else { return }
                position = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude), span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)))
            }
            VStack(spacing: 12) {
                TextField("Enter address", text: $model.addressLine1)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.words)
                    .keyboardType(.default)
                    .autocorrectionDisabled()
                Button("Save my scan") { model.saveMyScan() }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .disabled(model.addressLine1.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
            .background(Color.white)
        }
        .background(Color.white)
    }
}

private struct CaptureStage: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        ZStack {
            CaptureRepresentable(model: model)
                .ignoresSafeArea()
            switch model.phase {
            case .scanning:
                ScanChrome(model: model)
            case .review:
                ReviewScene(model: model)
            default:
                EmptyView()
            }
        }
    }
}

private struct ScanChrome: View {
    @ObservedObject var model: CaptureModel

    private var tip: String? {
        if !model.coach.isEmpty { return model.coach }
        return model.warning
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.scanPaused ? Color.white.opacity(0.7) : Color.red)
                        .frame(width: 8, height: 8)
                    Text(model.scanPaused ? "Paused" : "Scanning...")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.5), in: Capsule())
                Spacer(minLength: 12)
                Button {
                    model.cancelScan()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close scan")
            }
            Spacer()
            if let tip {
                Text(tip)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.5), in: Capsule())
                    .padding(.bottom, 14)
            }
            if model.rescanning {
                Text("Rescanning the open wall. It will merge into this scan.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.9), in: Capsule())
                    .padding(.bottom, 10)
            }
            if model.scanPaused {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.pauseMessage)
                        .font(.subheadline.weight(.semibold))
                    if model.partialSaved {
                        Text("Saved on this iPhone.")
                            .font(.footnote)
                    }
                    Button("Resume") { model.resumeScan() }
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.black, in: Capsule())
                        .foregroundStyle(.white)
                    Button("Keep this scan") { model.keepScan() }
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .overlay(Capsule().stroke(Color.black, lineWidth: 1))
                }
                .padding(16)
                .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 18))
            } else {
                Button {
                    if model.rescanning {
                        model.finishRescan()
                    } else {
                        model.completeScan()
                    }
                } label: {
                    Text("Complete scan")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Color(red: 0.32, green: 0.14, blue: 0.62), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

private struct ReviewScene: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.showPlan2D ? "Top-down map" : "3D model")
                    .font(.caption)
                    .textCase(.uppercase)
                Spacer()
                Button(model.showPlan2D ? "3D model" : "Top-down map") {
                    model.showPlan2D.toggle()
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(16)
            .background(Color.white)
            Group {
                if model.showPlan2D {
                    PlanCanvas(model: model)
                } else if let id = model.activeScanID, FileManager.default.fileExists(atPath: ScanArchive.usdzURL(id).path) {
                    ModelPreview(url: ScanArchive.usdzURL(id))
                } else {
                    VStack(spacing: 8) {
                        Text(model.statusLine)
                        Text("The camera scan is kept. The model appears here as soon as it is saved.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.96))
                }
            }
            if model.reviewWalls.contains(where: \.gap) || model.planRooms.contains(where: { $0.confidence < 0.7 }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.reviewWalls.contains(where: \.gap) ? "One wall is open. The scan missed this spot." : "A room is a weak read.")
                        .font(.subheadline.weight(.semibold))
                    ForEach(model.planIssues.filter { !$0.contains("open") }, id: \.self) { issue in
                        Text(issue).font(.footnote)
                    }
                    Button("Rescan this area") { model.rescanArea() }
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.orange.opacity(0.15))
            }
            if model.showPlan2D, !model.planRooms.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tap a room to rename it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(model.planRooms) { room in
                                Button(room.name) { model.renamingRoomID = room.id }
                                    .buttonStyle(.bordered)
                                    .tint(room.confidence < 0.7 ? .orange : .black)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            if let note = model.keyframes.first {
                Text("Photo read: \(note.label)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            HStack(spacing: 10) {
                Button("Add a floor") { model.addFloor() }
                    .font(.footnote.weight(.semibold))
                Button("Outdoor area") { model.phase = .outdoor }
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            HStack(spacing: 10) {
                Button("Resume scanning") { model.resumeScan() }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .overlay(Capsule().stroke(Color.black, lineWidth: 1))
                Button("Complete scan") { model.openAddress() }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black, in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(16)
            .background(Color.white)
        }
        .sheet(isPresented: Binding(
            get: { model.renamingRoomID != nil },
            set: { if !$0 { model.renamingRoomID = nil } }
        )) {
            RenameSheet(model: model)
        }
    }
}

private struct TemplatePickView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Plans")
                .font(.caption)
                .textCase(.uppercase)
            Text(model.testMode ? "Choose one or more plans" : "Choose one plan")
                .font(.custom("Times New Roman", size: 32))
                .onLongPressGesture {
                    model.setTestMode(!model.testMode)
                }
            Text(model.testMode ? "Test mode is on, so every style can be made from this scan." : "Ausrealty is black and white. Stone is in colour. Stone 3D is the furnished view.")
                .foregroundStyle(.secondary)
            ForEach(PlanStyle.allCases) { style in
                Button {
                    model.chooseStyle(style)
                } label: {
                    HStack {
                        Text(style.title)
                        Spacer()
                        Text(style.detail)
                            .font(.footnote)
                        Image(systemName: model.selectedStyles.contains(style) ? "checkmark.circle.fill" : "circle")
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(model.selectedStyles.contains(style) ? Color.black : Color.white, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(model.selectedStyles.contains(style) ? Color.white : Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Toggle("Include site plan", isOn: $model.includeSite)
            if model.includeSite {
                HStack {
                    Button("Satellite") { model.siteSource = "satellite" }
                        .buttonStyle(.bordered)
                        .tint(model.siteSource == "satellite" ? .black : .gray)
                    Button("Drone photo") { model.siteSource = "drone" }
                        .buttonStyle(.bordered)
                        .tint(model.siteSource == "drone" ? .black : .gray)
                }
            }
            if model.statusLine == "Choose a plan." {
                Text(model.statusLine).font(.footnote)
            }
            HStack {
                Button("Job details") { model.phase = .details }
                Button("Save draft") { model.saveDraft() }
            }
            Spacer()
            Button("Submit") { model.submitOrder() }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
        }
        .padding(24)
        .background(Color.white)
    }
}

private struct SiteStepView: View {
    @ObservedObject var model: CaptureModel
    @State private var photoItem: PhotosPickerItem?
    @State private var showFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Site plan")
                .font(.caption)
                .textCase(.uppercase)
            Text("Add the land around the house, or skip.")
                .font(.custom("Times New Roman", size: 32))
            Button("Use satellite") {
                model.useSatellite()
                model.phase = .templates
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.black, in: Capsule())
            .foregroundStyle(.white)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Text("Upload a photo")
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .overlay(Capsule().stroke(Color.black, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        model.useSitePhoto(image)
                        model.phase = .templates
                    }
                }
            }
            Button("Upload a PDF") { showFile = true }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .overlay(Capsule().stroke(Color.black, lineWidth: 1))
            Button("Skip") {
                model.includeSite = false
                model.showSiteOnOutput = false
                model.sitePhoto = nil
                model.phase = .templates
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            Spacer()
        }
        .padding(24)
        .background(Color.white)
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if url.pathExtension.lowercased() == "pdf", let page = PDFDocument(url: url)?.page(at: 0) {
                model.useSitePhoto(page.thumbnail(of: CGSize(width: 1200, height: 1200), for: .cropBox))
            } else if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                model.useSitePhoto(image)
            }
            model.phase = .templates
        }
    }
}

private struct DrawingView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Processing")
                .font(.title3)
            Text(model.addressLine1.isEmpty ? "Drawing the floor plan on this iPhone." : model.addressLine1)
            Text("You can leave this screen. A notification arrives when it is ready.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }
}

private struct JobView: View {
    @ObservedObject var model: CaptureModel
    @State private var tab = "plan"
    @State private var page = 0
    @State private var scale: CGFloat = 1
    @State private var zipShare: SharedFile?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Jobs") { model.backHome() }
                Spacer()
                Text(model.addressLine1.isEmpty ? "Floor plan" : model.addressLine1)
                    .font(.headline)
                    .lineLimit(1)
                HelpMark(model: model, jobID: model.activeScanID)
                if tab == "plan", !model.planPages.isEmpty {
                    ShareLink(item: shareURL) { Text("Share") }
                }
            }
            .padding(16)
            Picker("Section", selection: $tab) {
                Text("Scan").tag("scan")
                Text("Floor plan").tag("plan")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            if tab == "scan" {
                if let id = model.activeScanID, FileManager.default.fileExists(atPath: ScanArchive.usdzURL(id).path) {
                    ModelPreview(url: ScanArchive.usdzURL(id))
                } else {
                    Text("The 3D scan is kept with this job.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if model.editing {
                editor
            } else if model.planPages.isEmpty {
                Text("The plan is not ready yet.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView(selection: $page) {
                    ForEach(Array(model.planPages.enumerated()), id: \.offset) { index, item in
                        VStack {
                            Text(item.0.title).font(.caption).textCase(.uppercase)
                            Image(uiImage: item.1)
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(scale)
                                .gesture(MagnifyGesture().onChanged { value in
                                    scale = min(4, max(1, value.magnification))
                                })
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page)
                VStack(spacing: 8) {
                    Toggle("Site plan", isOn: $model.showSiteOnOutput)
                        .padding(.horizontal, 16)
                        .onChange(of: model.showSiteOnOutput) { _, _ in
                            model.regeneratePlans()
                        }
                    if !model.includeSite {
                        Button("Add site plan") {
                            model.includeSite = true
                            model.showSiteOnOutput = true
                            model.phase = .site
                        }
                    }
                    HStack {
                        Button("Edit") { model.editing = true }
                        Button("Details") { model.phase = .details }
                        Button("Download again") { model.regeneratePlans() }
                        Button("Redraw from scan") {
                            if model.rebuildFromSavedScan() { model.regeneratePlans() }
                        }
                        if let id = model.activeScanID, page < model.planPages.count {
                            let style = model.planPages[page].0
                            ShareLink(item: ScanArchive.folder(id).appendingPathComponent("plan-\(style.rawValue).pdf")) { Text("PDF") }
                            ShareLink(item: ScanArchive.folder(id).appendingPathComponent("plan-\(style.rawValue).png")) { Text("PNG") }
                            Button("Download ZIP") {
                                zipShare = ScanArchive.exportPackage(id: id, addressLine1: model.addressLine1, addressLine2: model.addressLine2).map { SharedFile(url: $0) }
                            }
                        }
                    }
                    Text("Internal \(String(format: "%.1f", model.shownInternal)) m² · External \(String(format: "%.1f", model.shownExternal)) m²")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 12)
            }
        }
        .background(Color.white)
        .sheet(item: $zipShare) { file in
            ActivityShare(url: file.url)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Width and depth move the walls, in steps of 0.1 m. Type a change in Help, check the preview, then Apply.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !model.planIssues.isEmpty {
                Text(model.planIssues.joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Undo") { model.undoEdit() }
                Button("Redo") { model.redoEdit() }
                Spacer()
                HelpMark(model: model, jobID: model.activeScanID)
                Button("Save") { model.regeneratePlans() }
                    .fontWeight(.semibold)
            }
            if let id = model.selectedRoomID, let room = model.planRooms.first(where: { $0.id == id }) {
                Text(room.name).font(.headline)
                TextField("Name", text: nameBinding(id))
                    .textFieldStyle(.roundedBorder)
                Stepper("Width \(String(format: "%.1f", room.width)) m", value: widthBinding(id), in: 1...20, step: 0.1)
                Stepper("Depth \(String(format: "%.1f", room.depth)) m", value: depthBinding(id), in: 1...20, step: 0.1)
                HStack {
                    Button("Move left") { nudge(id, dx: -0.2, dy: 0) }
                    Button("Move right") { nudge(id, dx: 0.2, dy: 0) }
                }
                HStack {
                    Button("Split") { split(id) }
                    Button("Merge next") { merge(id) }
                    Button(room.objects.contains("door") ? "Remove door" : "Add door") { toggleOpening(id, "door") }
                    Button(room.objects.contains("window") ? "Remove window" : "Add window") { toggleOpening(id, "window") }
                }
                .font(.footnote)
            }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(model.planRooms) { room in
                        Button(room.name) { model.selectedRoomID = room.id }
                            .buttonStyle(.bordered)
                    }
                }
            }
            Spacer()
        }
        .padding(16)
    }

    private var shareURL: URL {
        guard let id = model.activeScanID, page < model.planPages.count else {
            return URL(fileURLWithPath: "/")
        }
        return ScanArchive.folder(id).appendingPathComponent("plan-\(model.planPages[page].0.rawValue).pdf")
    }

    private func nameBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { model.planRooms.first { $0.id == id }?.name ?? "" },
            set: { newValue in
                guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
                model.rememberRooms()
                model.planRooms[index].name = newValue
            }
        )
    }

    private func widthBinding(_ id: String) -> Binding<Double> {
        Binding(
            get: { model.planRooms.first { $0.id == id }?.width ?? 1 },
            set: { newValue in
                guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
                model.rememberRooms()
                model.planRooms[index].width = newValue
            }
        )
    }

    private func depthBinding(_ id: String) -> Binding<Double> {
        Binding(
            get: { model.planRooms.first { $0.id == id }?.depth ?? 1 },
            set: { newValue in
                guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
                model.rememberRooms()
                model.planRooms[index].depth = newValue
            }
        )
    }

    private func nudge(_ id: String, dx: Double, dy: Double) {
        guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
        model.rememberRooms()
        model.planRooms[index].x += dx
        model.planRooms[index].y += dy
    }

    private func split(_ id: String) {
        guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
        model.rememberRooms()
        var room = model.planRooms[index]
        let half = room.width / 2
        room.width = half
        var other = room
        other.id = UUID().uuidString
        other.name = "Room"
        other.x += half
        model.planRooms[index] = room
        model.planRooms.insert(other, at: index + 1)
    }

    private func merge(_ id: String) {
        guard let index = model.planRooms.firstIndex(where: { $0.id == id }), index + 1 < model.planRooms.count else { return }
        model.rememberRooms()
        model.planRooms[index].width += model.planRooms[index + 1].width
        model.planRooms.remove(at: index + 1)
    }

    private func toggleOpening(_ id: String, _ kind: String) {
        guard let index = model.planRooms.firstIndex(where: { $0.id == id }) else { return }
        model.rememberRooms()
        if model.planRooms[index].objects.contains(kind) {
            model.planRooms[index].objects.removeAll { $0 == kind }
        } else {
            model.planRooms[index].objects.append(kind)
        }
    }
}

private struct SavedScanView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scan saved")
                .font(.custom("Times New Roman", size: 36))
            Text(model.statusLine)
            Text("This iPhone already has the scan. The upload continues in the background.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let id = model.activeScanID, FileManager.default.fileExists(atPath: ScanArchive.usdzURL(id).path) {
                ModelPreview(url: ScanArchive.usdzURL(id))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let id = model.activeScanID {
                Button("Make floor plan from this scan") {
                    let scan = model.savedScans.first { $0.id == id } ?? SavedScan(id: id, createdAt: "", addressLine1: model.addressLine1, addressLine2: model.addressLine2, uploadState: "saved")
                    model.openSavedAndPlan(scan)
                }
                .buttonStyle(.borderedProminent)
                .tint(.black)
            }
            Button("Home") { model.backHome() }
                .buttonStyle(.borderedProminent)
                .tint(.black)
        }
        .padding(24)
        .background(Color.white)
    }
}

private struct PlanCanvas: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        Canvas { context, size in
            let walls = model.reviewWalls
            guard !walls.isEmpty else { return }
            let xs = walls.flatMap { [$0.x1, $0.x2] }
            let ys = walls.flatMap { [$0.y1, $0.y2] }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
            let pad = 28.0
            let scale = min((size.width - pad * 2) / max(maxX - minX, 0.1), (size.height - pad * 2) / max(maxY - minY, 0.1))
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: pad + (x - minX) * scale, y: pad + (y - minY) * scale)
            }
            for wall in walls {
                var path = Path()
                path.move(to: point(wall.x1, wall.y1))
                path.addLine(to: point(wall.x2, wall.y2))
                context.stroke(path, with: .color(wall.gap ? .orange : .black), style: StrokeStyle(lineWidth: wall.gap ? 5 : 3, dash: wall.gap ? [7, 5] : []))
            }
            if let here = model.youAreHere {
                let dot = point(here.x, here.y)
                let rect = CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16)
                context.fill(Path(ellipseIn: rect), with: .color(.blue))
            }
        }
        .background(Color.white)
    }
}

private struct CaptureRepresentable: UIViewControllerRepresentable {
    @ObservedObject var model: CaptureModel

    func makeUIViewController(context: Context) -> CaptureViewController {
        let controller = CaptureViewController()
        controller.model = model
        return controller
    }

    func updateUIViewController(_ uiViewController: CaptureViewController, context: Context) {}
}

private struct ResultView: View {
    var id: String
    var server: String
    var again: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scan uploaded")
                .font(.title)
            Text("Your plan will be ready in a few minutes.")
            Text("\(server)/scans/\(id)")
                .textSelection(.enabled)
            Button("Scan another home", action: again)
                .buttonStyle(.borderedProminent)
                .tint(.black)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct FailureView: View {
    var message: String
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("The scan didn't finish")
                .font(.title)
            Text(message)
            Button("Back", action: dismiss)
                .buttonStyle(.borderedProminent)
                .tint(.black)
        }
        .padding(24)
    }
}

private struct TipsView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before you scan")
                .font(.caption)
                .textCase(.uppercase)
            Text("A short walk gives a cleaner plan.")
                .font(.custom("Times New Roman", size: 32))
            Text("Open doors. Turn on the lights. Walk slowly, and cover each wall once.")
            Text("White lines stay on what the phone has seen.")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Start scan") { model.beginCapture() }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black, in: Capsule())
                .foregroundStyle(.white)
            Button("Back") { model.phase = .home }
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .background(Color.white)
    }
}

private struct OutdoorDrawView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Outdoor area")
                .font(.caption)
                .textCase(.uppercase)
            Text("Add it beside the house. It draws in grey.")
                .font(.custom("Times New Roman", size: 32))
            ForEach(["balcony", "patio", "deck", "alfresco", "garage", "pool"], id: \.self) { kind in
                Button(kind == "garage" ? "Garage" : String(kind.prefix(1)).uppercased() + String(kind.dropFirst())) {
                    model.addOutdoor(kind)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .overlay(Capsule().stroke(Color.black, lineWidth: 1))
            }
            Spacer()
            Button("Back") { model.phase = .review }
        }
        .padding(24)
        .background(Color.white)
    }
}

private struct JobDetailsView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Job details")
                    .font(.custom("Times New Roman", size: 32))
                TextField("Agent", text: $model.agent)
                    .textFieldStyle(.roundedBorder)
                TextField("Client or listing", text: $model.client)
                    .textFieldStyle(.roundedBorder)
                TextField("Notes", text: $model.notes, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Stepper("Internal \(String(format: "%.1f", model.shownInternal)) m²", onIncrement: {
                    model.internalOverride = PlanGeometry.round1(model.shownInternal + 0.1)
                }, onDecrement: {
                    model.internalOverride = PlanGeometry.round1(model.shownInternal - 0.1)
                })
                Stepper("External \(String(format: "%.1f", model.shownExternal)) m²", onIncrement: {
                    model.externalOverride = PlanGeometry.round1(model.shownExternal + 0.1)
                }, onDecrement: {
                    model.externalOverride = PlanGeometry.round1(model.shownExternal - 0.1)
                })
                Text("Areas start from the rooms. Change them if the listing needs a rounded figure.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Save") {
                    model.prepareGeometry()
                    model.autosave()
                    model.phase = model.planPages.isEmpty ? .templates : .job
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black, in: Capsule())
                .foregroundStyle(.white)
            }
            .padding(24)
        }
        .background(Color.white)
    }
}

private struct RenameSheet: View {
    @ObservedObject var model: CaptureModel
    @State private var custom = ""

    private let names = ["Living", "Lounge Room", "Kitchen", "Dining", "Bed 1", "Bed 2", "Bed 3", "Ensuite", "Bath", "WC", "Laundry", "Study", "Garage", "Balcony", "Alfresco", "Hall", "Entry", "Robe"]

    var body: some View {
        NavigationStack {
            List {
                Section("Australian names") {
                    ForEach(names, id: \.self) { name in
                        Button(name) { apply(name) }
                    }
                }
                Section("Custom") {
                    TextField("Room name", text: $custom)
                    Button("Use this name") { apply(custom) }
                        .disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Rename room")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { model.renamingRoomID = nil }
                }
            }
        }
    }

    private func apply(_ name: String) {
        guard let id = model.renamingRoomID else { return }
        model.renameRoom(id: id, to: name)
    }
}

/// Scanner HUD on sample mesh triangles. Used when the simulator has no LiDAR.
private struct FixtureScanView: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.32), Color(white: 0.12)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            Canvas { context, size in
                var path = Path()
                for triangle in PreviewFixture.meshTriangles {
                    let points = [triangle.0, triangle.1, triangle.2].map { project($0, size: size) }
                    path.move(to: points[0])
                    path.addLine(to: points[1])
                    path.move(to: points[1])
                    path.addLine(to: points[2])
                    path.move(to: points[2])
                    path.addLine(to: points[0])
                }
                context.stroke(path, with: .color(.white.opacity(0.92)), lineWidth: 1.1)
            }
            .ignoresSafeArea()
            RadialGradient(
                colors: [Color(red: 0.62, green: 0.70, blue: 0.98).opacity(0.16), Color.clear],
                center: .center,
                startRadius: 10,
                endRadius: 320
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            ScanChrome(model: model)
        }
    }

    private func project(_ point: SIMD3<Float>, size: CGSize) -> CGPoint {
        let relative = SIMD3<Float>(point.x, point.y - 1.45, point.z - 3.5)
        let depth = max(0.35, -relative.z)
        let scale: Float = 1.2
        let x = CGFloat(relative.x / depth * scale) * size.width + size.width / 2
        let y = CGFloat(-relative.y / depth * scale) * size.height + size.height * 0.48
        return CGPoint(x: x, y: y)
    }
}

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShare: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

import Foundation
import CoreLocation
import SwiftUI
import UIKit

/// Every home is a folder on this iPhone:
///
///     Documents/Homes/<id>/project.json   the editable plan
///     Documents/Homes/<id>/scan.json      RoomPlan's raw structure, never changed
///     Documents/Homes/<id>/model.usdz     RoomPlan's 3D model
///     Documents/Homes/<id>/site.jpg       the site photo or satellite image
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    /// What the launch-time recovery did, in plain words, for the home screen.
    @Published var recoveryNotes: [RecoveryNotice] = []

    /// Agency details reused on every new plan.
    @Published var agencyName = UserDefaults.standard.string(forKey: "agencyName") ?? "" {
        didSet { UserDefaults.standard.set(agencyName, forKey: "agencyName") }
    }
    @Published var accentHex = UserDefaults.standard.string(forKey: "accentHex") ?? "#14B3B8" {
        didSet { UserDefaults.standard.set(accentHex, forKey: "accentHex") }
    }
    @Published var defaultTemplateRaw = UserDefaults.standard.string(forKey: "defaultTemplate") ?? PlanTemplate.colour.rawValue {
        didSet { UserDefaults.standard.set(defaultTemplateRaw, forKey: "defaultTemplate") }
    }

    /// The disclaimer new plans start with: the wording, and whether it is printed.
    @Published var defaultDisclaimer = UserDefaults.standard.string(forKey: "defaultDisclaimer") ?? Project.defaultDisclaimer {
        didSet { UserDefaults.standard.set(defaultDisclaimer, forKey: "defaultDisclaimer") }
    }
    @Published var defaultShowDisclaimer = (UserDefaults.standard.object(forKey: "defaultShowDisclaimer") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(defaultShowDisclaimer, forKey: "defaultShowDisclaimer") }
    }
    /// The agency logo, uploaded once in Settings and used on every plan.
    @Published private(set) var logo: UIImage? = UIImage(contentsOfFile: ProjectStore.logoURL.path)
    /// Where the logo goes on new plans.
    @Published var logoPlacement: LogoPlacement = ProjectStore.loadLogoPlacement() {
        didSet {
            if let data = try? JSONEncoder().encode(logoPlacement) { UserDefaults.standard.set(data, forKey: "logoPlacement") }
        }
    }

    init() {
        migrateBrandsOnce()
        migrateOldScans()
        reload()
        addSampleOnce()
    }

    // MARK: Brands

    /// Saved brands. The default one is what every new plan starts with: its logo, agency name, colour
    /// and disclaimer are the values kept above, so the rest of the app reads them as before.
    @Published private(set) var brands: [Brand] = ProjectStore.loadBrands()
    @Published private(set) var defaultBrandID: UUID? = UUID(uuidString: UserDefaults.standard.string(forKey: "defaultBrandID") ?? "")

    nonisolated private static func loadBrands() -> [Brand] {
        guard let data = UserDefaults.standard.data(forKey: "brands"),
              let list = try? JSONDecoder().decode([Brand].self, from: data) else { return [] }
        return list
    }

    private func persistBrands() {
        if let data = try? JSONEncoder().encode(brands) { UserDefaults.standard.set(data, forKey: "brands") }
        UserDefaults.standard.set(defaultBrandID?.uuidString, forKey: "defaultBrandID")
    }

    nonisolated static func brandLogoURL(_ id: UUID) -> URL {
        logoURL.deletingLastPathComponent().appendingPathComponent("brand-\(id.uuidString).png")
    }

    func brandLogo(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: Self.brandLogoURL(id).path) }

    var defaultBrand: Brand? { brands.first { $0.id == defaultBrandID } ?? brands.first }

    /// The single logo, agency name and disclaimer kept before brands become the first brand, once.
    private func migrateBrandsOnce() {
        guard brands.isEmpty else { return }
        let first = BrandBook.migrated(agencyName: agencyName, disclaimer: defaultDisclaimer, accentHex: accentHex,
                                       logoPlacement: logoPlacement, hasLogo: logo != nil)
        if first.hasLogo { try? FileManager.default.copyItem(at: Self.logoURL, to: Self.brandLogoURL(first.id)) }
        brands = [first]
        defaultBrandID = first.id
        persistBrands()
    }

    /// Copies what is in use now (changed in Export or here) back into the default brand, so the list is current.
    func refreshDefaultBrand() {
        guard let id = defaultBrand?.id, let i = brands.firstIndex(where: { $0.id == id }) else { return }
        var b = brands[i]
        b.agencyName = agencyName
        b.disclaimer = defaultDisclaimer
        b.accentHex = accentHex
        b.logoPlacement = logoPlacement
        b.hasLogo = logo != nil
        let fm = FileManager.default
        try? fm.removeItem(at: Self.brandLogoURL(id))
        if b.hasLogo { try? fm.copyItem(at: Self.logoURL, to: Self.brandLogoURL(id)) }
        if b != brands[i] {
            brands[i] = b
            persistBrands()
        }
    }

    /// Saves a brand's name, agency, colour, disclaimer and logo position.
    func saveBrand(_ brand: Brand) {
        var b = brand
        // Whether it has a logo is decided by `setBrandLogo`, not by the caller's copy.
        b.hasLogo = FileManager.default.fileExists(atPath: Self.brandLogoURL(b.id).path)
        // Templates are changed only by `setTemplate`, so an older copy of the brand can't wipe them.
        if let i = brands.firstIndex(where: { $0.id == b.id }) { b.templates = brands[i].templates }
        if let i = brands.firstIndex(where: { $0.id == b.id }) { brands[i] = b } else { brands.append(b) }
        if defaultBrandID == nil { defaultBrandID = b.id }
        persistBrands()
        if b.id == defaultBrand?.id { useAsCurrent(b) }
    }

    /// Sets or removes a brand's logo.
    func setBrandLogo(_ image: UIImage?, for id: UUID) {
        let url = Self.brandLogoURL(id)
        try? FileManager.default.removeItem(at: url)
        if let image, let data = image.resized(maxSide: 1200).pngData() {
            try? data.write(to: url, options: .atomic)
        }
        guard let i = brands.firstIndex(where: { $0.id == id }) else { return }
        brands[i].hasLogo = FileManager.default.fileExists(atPath: url.path)
        persistBrands()
        if id == defaultBrand?.id { useAsCurrent(brands[i]) }
    }

    // MARK: Plan styles (templates)

    /// True once any brand has a look matched for any plan style.
    var hasAnyTemplate: Bool { brands.contains { $0.hasTemplate } }

    /// The brand a plan is drawn in: the one it was dressed in, otherwise the default.
    func brand(for project: Project) -> Brand? {
        if let id = project.brandID, let b = brands.first(where: { $0.id == id }) { return b }
        return defaultBrand
    }

    /// Saves (or, with nil, removes) a brand's look for one plan style.
    func setTemplate(_ template: BrandTemplate?, for style: PlanTemplate, brand id: UUID) {
        guard let i = brands.firstIndex(where: { $0.id == id }) else { return }
        brands[i].setTemplate(template, for: style)
        persistBrands()
    }

    /// Gives a plan its brand's templates, so it draws in the brand's look. Returns true if anything changed.
    @discardableResult
    func dress(_ project: inout Project) -> Bool {
        guard let b = brand(for: project) else { return false }
        return project.adopt(templates: b.templates, currentLogo: project.logo ?? logoPlacement)
    }

    func addBrand() -> Brand {
        let b = Brand(name: "New brand")
        brands.append(b)
        persistBrands()
        return b
    }

    func deleteBrand(_ id: UUID) {
        refreshDefaultBrand()
        let result = BrandBook.removing(id, from: brands, defaultID: defaultBrand?.id)
        guard result.brands.count != brands.count else { return }
        try? FileManager.default.removeItem(at: Self.brandLogoURL(id))
        let changedDefault = result.defaultID != defaultBrandID
        brands = result.brands
        defaultBrandID = result.defaultID
        persistBrands()
        if changedDefault, let b = defaultBrand { useAsCurrent(b) }
    }

    /// Makes a brand the one every new plan starts with.
    func makeDefaultBrand(_ id: UUID) {
        refreshDefaultBrand()
        guard let b = brands.first(where: { $0.id == id }) else { return }
        defaultBrandID = id
        persistBrands()
        useAsCurrent(b)
    }

    /// Loads a brand into the values new plans are made from.
    private func useAsCurrent(_ b: Brand) {
        agencyName = b.agencyName
        defaultDisclaimer = b.disclaimer
        accentHex = b.accentHex
        logoPlacement = b.logoPlacement
        setLogo(b.hasLogo ? brandLogo(b.id) : nil)
    }

    /// Dresses one plan in a saved brand: its agency name, colour, disclaimer and logo.
    func applyBrand(_ id: UUID, to project: inout Project) {
        refreshDefaultBrand()
        guard let b = brands.first(where: { $0.id == id }) else { return }
        project.brandID = b.id
        project.agencyName = b.agencyName
        project.accentHex = b.accentHex
        project.disclaimer = b.disclaimer
        project.logo = b.logoPlacement
        project.styleOverrides = nil
        project.adopt(templates: b.templates, currentLogo: b.logoPlacement)
        // A logo kept with this home alone would hide the brand's.
        setHomeLogo(nil, for: project.id)
    }

    /// The logo a plan prints: its own if it has one, then its brand's, then the default brand's.
    /// A plan dressed in a brand that has no logo prints none (the agency name is printed instead).
    func logo(for project: Project) -> UIImage? {
        if let own = homeLogo(project.id) { return own }
        if let id = project.brandID, id != defaultBrand?.id, brands.contains(where: { $0.id == id }) {
            return brandLogo(id)
        }
        return logo
    }

    // MARK: First run

    /// The example home, added the first time the app opens with nothing in it. Deleting it is final.
    private func addSampleOnce() {
        let key = "sampleHomeAdded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard projects.isEmpty else { return }
        save(SampleHome.project())
    }

    // MARK: Remembered choices

    /// True once the user has been through the choices after a scan. Later scans skip straight to the finished plan.
    var hasRememberedChoices: Bool { UserDefaults.standard.bool(forKey: "choicesRemembered") }

    /// The site plan the user last chose: "satellite", "photo", "lot" or "none".
    var rememberedSiteSource: SiteSource {
        SiteSource(rawValue: UserDefaults.standard.string(forKey: "choiceSite") ?? "") ?? SiteSource.none
    }

    /// Keeps this plan's choices as the starting point for the next scan.
    /// The logo and the disclaimer's wording are already kept when they are changed.
    func rememberChoices(from p: Project) {
        guard !p.isSample else { return }
        let d = UserDefaults.standard
        d.set(true, forKey: "choicesRemembered")
        if defaultTemplateRaw != p.template.rawValue { defaultTemplateRaw = p.template.rawValue }
        d.set(p.orientation.rawValue, forKey: "choiceOrientation")
        d.set(p.orientationFixed == true, forKey: "choiceOrientationFixed")
        d.set(p.northStyle.rawValue, forKey: "choiceNorthStyle")
        d.set(p.northSide.rawValue, forKey: "choiceNorthSide")
        d.set(p.showFixtures, forKey: "choiceFixtures")
        d.set(p.showFurniture, forKey: "choiceFurniture")
        d.set(p.showInternalSize, forKey: "choiceInternalSize")
        d.set(p.showLandSize, forKey: "choiceLandSize")
        d.set(p.showAreaTable, forKey: "choiceAreaTable")
        d.set(p.site.showOnPlan ? p.site.source.rawValue : SiteSource.none.rawValue, forKey: "choiceSite")
        if defaultShowDisclaimer != p.showDisclaimer { defaultShowDisclaimer = p.showDisclaimer }
    }

    /// Starts a new plan from the choices made last time.
    private func applyRememberedChoices(to p: inout Project) {
        let d = UserDefaults.standard
        guard d.bool(forKey: "choicesRemembered") else { return }
        // Landscape or portrait is carried over only if it was chosen; otherwise each plan picks its own.
        if d.bool(forKey: "choiceOrientationFixed"),
           let o = SheetOrientation(rawValue: d.string(forKey: "choiceOrientation") ?? "") {
            p.orientation = o
            p.orientationFixed = true
        }
        if let n = NorthStyle(rawValue: d.string(forKey: "choiceNorthStyle") ?? "") { p.northStyle = n }
        if let n = NorthSide(rawValue: d.string(forKey: "choiceNorthSide") ?? "") { p.northSide = n }
        if let v = d.object(forKey: "choiceFixtures") as? Bool { p.showFixtures = v }
        if let v = d.object(forKey: "choiceFurniture") as? Bool { p.showFurniture = v }
        if let v = d.object(forKey: "choiceInternalSize") as? Bool { p.showInternalSize = v }
        if let v = d.object(forKey: "choiceLandSize") as? Bool { p.showLandSize = v }
        if let v = d.object(forKey: "choiceAreaTable") as? Bool { p.showAreaTable = v }
    }

    /// The name recorded with a filming-permission tick: the agency if set, otherwise this device.
    var consentName: String {
        let name = agencyName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? UIDevice.current.name : name
    }

    nonisolated static var logoURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Branding", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("logo.png")
    }

    nonisolated private static func loadLogoPlacement() -> LogoPlacement {
        guard let data = UserDefaults.standard.data(forKey: "logoPlacement"),
              let p = try? JSONDecoder().decode(LogoPlacement.self, from: data) else { return .corner(.topRight) }
        return p
    }

    func setLogo(_ image: UIImage?) {
        if let image, let data = image.resized(maxSide: 1200).pngData() {
            try? data.write(to: Self.logoURL, options: .atomic)
            logo = UIImage(data: data)
        } else {
            try? FileManager.default.removeItem(at: Self.logoURL)
            logo = nil
        }
    }

    // MARK: Files

    nonisolated static var root: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Homes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func folder(_ id: UUID) -> URL {
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func projectURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.json") }
    nonisolated static func scanURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("scan.json") }

    /// What the saved scan of a home gave on each level, for the faithful-to-scan guard. Empty without a scan.
    nonisolated static func faithfulAnchors(_ id: UUID) -> [Int: FaithfulAnchor] {
        guard let made = builtScan(id) else { return [:] }
        return ScanPlan.anchors(made.built, mode: made.mode)
    }

    /// The home's saved scan, built the way its plan was built (Apple walls or the full clean-up), so a point in the
    /// scan (the camera, a mark, the yard) lands where the plan has it. Nil without a scan file.
    nonisolated static func builtScan(_ id: UUID) -> (scan: ScanData, built: PlanBuilder.Result, mode: PlanMode)? {
        let mode = load(id)?.builtWith ?? PlanMode.current
        guard let data = try? Data(contentsOf: scanURL(id)), let scan = ScanPlan.parse(data, mode: mode) else { return nil }
        return (scan, ScanPlan.build(scan, mode: mode), mode)
    }
    nonisolated static func modelURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("model.usdz") }
    nonisolated static func meshURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("mesh.bin") }
    nonisolated static func siteURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("site.jpg") }
    /// A logo used on this home only ("Save this for future scans" switched off).
    nonisolated static func homeLogoURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("logo.png") }

    func homeLogo(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: Self.homeLogoURL(id).path) }

    /// Saves or clears the logo kept with one home.
    func setHomeLogo(_ image: UIImage?, for id: UUID) {
        if let image, let data = image.resized(maxSide: 1200).pngData() {
            try? data.write(to: Self.homeLogoURL(id), options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Self.homeLogoURL(id))
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        // A stray NaN or infinity in the geometry must never stop a home being saved.
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return d
    }()

    // MARK: Reading and writing

    /// A home whose file is on the phone but could not be read. It is never deleted: it is listed so
    /// it can be sent to support and recovered.
    struct UnopenedHome: Identifiable, Hashable {
        var id: URL { folder }
        var folder: URL
        var reason: String
        var files: [URL] {
            ["project.json", "scan.json"].map { folder.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }
    @Published var unopened: [UnopenedHome] = []

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        var failed: [UnopenedHome] = []
        projects = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")) else { return nil }
            do {
                return try Self.decoder.decode(Project.self, from: data)
            } catch {
                failed.append(UnopenedHome(folder: dir, reason: String(describing: error)))
                return nil
            }
        }
        .sorted { $0.updatedAt > $1.updatedAt }
        unopened = failed
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    /// Homes scanned with no connection have a spot but no address. Looks each one up now and fills it in,
    /// only where the address is still blank.
    func fillMissingAddresses() {
        guard Connectivity.isOnline else { return }
        let waiting = projects.filter { $0.addressLine1.isEmpty && $0.addressLine2.isEmpty && !$0.isSample
            && $0.site.latitude != nil && $0.site.longitude != nil }
        guard !waiting.isEmpty else { return }
        Task { @MainActor in
            for home in waiting {
                guard let lat = home.site.latitude, let lon = home.site.longitude,
                      let mark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)).first else { continue }
                let line1 = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
                let line2 = [mark.locality, mark.administrativeArea, mark.postalCode].compactMap { $0 }.joined(separator: " ")
                guard var now = self.project(home.id), now.addressLine1.isEmpty, now.addressLine2.isEmpty,
                      !(line1.isEmpty && line2.isEmpty) else { continue }
                now.addressLine1 = line1
                now.addressLine2 = line2
                self.save(now)
            }
        }
    }

    func save(_ project: Project) {
        // A practice home is never written down: Practice keeps nothing.
        guard PracticeRun.mayKeep(project) else { return }
        var p = project
        p.updatedAt = Date()
        // Never leave a home unsaved: a model that won't encode is repaired, then saved.
        var encoded = try? Self.encoder.encode(p)
        if encoded == nil {
            p.repairIntegrity()
            encoded = try? Self.encoder.encode(p)
        }
        guard let data = encoded else { return }
        // A save that takes away more than 30% of a level keeps the plan as it was, as a dated copy first.
        if let old = projects.first(where: { $0.id == p.id }), p.emptierReason(than: old) != nil {
            Self.backupFile(p.id, reason: "before-big-change")
        }
        try? data.write(to: Self.projectURL(p.id), options: .atomic)
        // A copy outside the app once editing stops for a moment (homes from a scan only).
        if p.sample == nil { ScanBackup.schedule(p.id, name: p.addressLine1) }
        if let i = projects.firstIndex(where: { $0.id == p.id }) {
            projects[i] = p
        } else {
            projects.insert(p, at: 0)
        }
    }

    /// Moves a home out of the list without deleting it: it goes to Documents/Homes-merged.
    func foldAway(_ id: UUID) {
        let fm = FileManager.default
        let target = Self.root.deletingLastPathComponent().appendingPathComponent("Homes-merged", isDirectory: true)
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        let to = target.appendingPathComponent(id.uuidString, isDirectory: true)
        try? fm.removeItem(at: to)
        guard (try? fm.moveItem(at: Self.root.appendingPathComponent(id.uuidString, isDirectory: true), to: to)) != nil else { return }
        projects.removeAll { $0.id == id }
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(id.uuidString, isDirectory: true))
        projects.removeAll { $0.id == id }
    }

    func duplicate(_ id: UUID) -> Project? {
        guard var copy = project(id) else { return nil }
        let oldID = copy.id
        copy.id = UUID()
        copy.sample = nil
        copy.addressLine1 += " (copy)"
        copy.createdAt = Date()
        for file in ["scan.json", "model.usdz", "mesh.bin", "site.jpg"] {
            let from = Self.folder(oldID).appendingPathComponent(file)
            let to = Self.folder(copy.id).appendingPathComponent(file)
            try? FileManager.default.copyItem(at: from, to: to)
        }
        save(copy)
        return copy
    }

    // MARK: New homes

    /// Builds a new editable plan from a finished scan. The raw scan and model are kept untouched,
    /// so the plan can always be rebuilt from them.
    /// `floors` is the plan as checked on the review screen (gaps closed there), when there is one.
    nonisolated static func videoURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("video.mov") }
    nonisolated static func framesURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("frames.json") }
    nonisolated static func hasVideo(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: videoURL(id).path) }

    /// Reads a home straight from disk, for screens that only need to look at it.
    nonisolated static func load(_ id: UUID) -> Project? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: projectURL(id)) else { return nil }
        return try? decoder.decode(Project.self, from: data)
    }

    /// Moves the video recorded during the scan into the home's folder, and rewrites where the camera
    /// was from the scan's coordinates to the plan's. Does nothing if no video was saved.
    nonisolated static func adoptScanVideo(for id: UUID) {
        let fm = FileManager.default
        let video = ScanVideoRecorder.pendingVideoURL, side = ScanVideoRecorder.pendingSidecarURL
        guard fm.fileExists(atPath: video.path) else { return }
        try? fm.removeItem(at: videoURL(id))
        do { try fm.moveItem(at: video, to: videoURL(id)) } catch { return }
        var sidecar = (try? Data(contentsOf: side)).flatMap { try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: $0) }
            ?? ScanVideoRecorder.Sidecar()
        if let made = builtScan(id) {
            let scan = made.scan
            let transform = made.built.transform
            sidecar.poses = sidecar.poses.map { pose in
                let p = transform.apply(pose.point)
                return RoomLocator.Pose(time: pose.time, x: p.x, y: p.y, heading: pose.heading + transform.angle, height: pose.height)
            }
            // The full camera record turns with the plan; heights stay as scanned.
            let cs = cos(transform.angle), sn = sin(transform.angle)
            func turn(_ d: Vec3) -> Vec3 { Vec3(d.x * cs - d.z * sn, d.y, d.x * sn + d.z * cs) }
            sidecar.cameras = sidecar.cameras?.map { c in
                let p = transform.apply(Point2(c.position.x, c.position.z))
                return CameraSample(time: c.time, position: Vec3(p.x, c.position.y, p.y),
                                    right: turn(c.right), up: turn(c.up), back: turn(c.back))
            }
            // Each level's floor is where its walls start.
            var floors: [Double] = []
            for story in scan.stories {
                let bottoms = scan.surfaces.filter { $0.kind == .wall && $0.story == story }.map { $0.centerY - $0.height / 2 }.sorted()
                if !bottoms.isEmpty { floors.append(bottoms[bottoms.count / 2]) }
            }
            sidecar.floors = floors
        }
        if let data = try? JSONEncoder().encode(sidecar) { try? data.write(to: framesURL(id), options: .atomic) }
        try? fm.removeItem(at: side)
    }

    /// Puts stairs where the scan video shows the camera climbing, and takes away flights it never climbed.
    /// Does nothing when no video was saved or the scan has one level.
    @discardableResult
    nonisolated static func applyVideoStairs(_ project: inout Project) -> [String] {
        guard let data = try? Data(contentsOf: framesURL(project.id)),
              let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data),
              let heights = sidecar.floors else { return [] }
        let lines = project.placeStairsFromVideo(poses: sidecar.posesWithHeights, floorHeights: heights)
        if !lines.isEmpty { project.markVoidsOverStairs() }
        return lines
    }

    func createProject(scanJSON: Data, usdz: Data?, mesh: Data? = nil, floors: [Floor]? = nil,
                       addressLine1: String, addressLine2: String, consent: FilmingConsent? = nil) -> Project? {
        // Apple walls or the full clean-up (Settings → Plan cleanup). Levels from the scan review keep the mode they
        // were made in.
        let mode: PlanMode
        if let floors, !floors.isEmpty {
            mode = floors.contains(where: \.isAppleWalls) ? .appleWalls : .fullCleanup
        } else {
            mode = PlanMode.current
        }
        let apple = mode == .appleWalls
        guard let scan = ScanPlan.parse(scanJSON, mode: mode) else { return nil }
        var built = ScanPlan.build(scan, mode: mode)
        // What the app closed by itself, for the scan's record (nothing with Apple walls).
        var closures: [Double] = []
        if !apple {
            var probe = built.floors
            for i in probe.indices { probe[i].completePlan(log: &closures) }
        }
        let commercial = PropertyType.remembered == .commercial
        // Every automatic step is checked against what the scan gave (FaithfulGuard): the review's floors
        // already went through the same steps, so they are taken as they are.
        var faithfulNotes: [String] = []
        var openPlan: [String] = []
        let anchors: [Int: FaithfulAnchor]
        if let floors, !floors.isEmpty {
            anchors = ScanPlan.anchors(built, mode: mode)
            built.floors = floors
        } else {
            let out = ScanPlan.finish(built, mode: mode, commercial: commercial)
            built.floors = out.floors
            anchors = out.anchors
            faithfulNotes = out.notes
            openPlan = out.openPlan
        }
        guard !built.floors.isEmpty else { return nil }
        // What the plan looks like before the automatic steps: they may never take away more than 30% of a level.
        let checkpoint = built.floors
        var project = Project(
            addressLine1: addressLine1,
            addressLine2: addressLine2,
            floors: built.floors,
            planUpBearing: built.planUpBearing,
            template: PlanTemplate(rawValue: defaultTemplateRaw) ?? .colour,
            agencyName: agencyName,
            accentHex: accentHex,
            disclaimer: defaultDisclaimer
        )
        project.showDisclaimer = defaultShowDisclaimer
        applyRememberedChoices(to: &project)
        // A matched plan style wins over remembered choices: the sheet comes out in the brand's look.
        dress(&project)
        project.filmingConsent = consent
        project.openPlanNote = OpenPlanText.note(openPlan)
        var record = built.diagnostic
        record.closures = closures
        record.rooms = built.floors.reduce(0) { $0 + $1.rooms.count }
        record.openEnds = built.floors.reduce(0) { $0 + $1.openEnds.count }
        project.scanDiagnostic = record
        // A part of the scan that couldn't be placed waits to be lined up by hand.
        project.loosePieces = built.loosePieces.isEmpty ? nil : built.loosePieces
        // The AI check runs by itself once there is signal.
        project.aiCheck = .pending
        // Offices, shops and warehouses: office room names, office furniture and the lettable-area wording.
        if commercial { project.setProperty(.commercial) }
        // Voids, room rules, separate buildings, office names and leftovers: each checked against the scan.
        // With Apple walls only the steps that name things or ask a question run.
        ScanPlan.finishProject(&project, anchors: anchors, mode: mode, log: &faithfulNotes)
        for i in project.floors.indices where !apple {
            // A locked or dark room behind an open wall end: asked once, added by hand in one tap.
            // With an AI key the AI looks at each open end first and asks only about what it can't settle.
            if !InspectionAI.hasKey { project.floors[i].flagUnscannedSpaces() }
        }
        project.addScanNotes(faithfulNotes)
        // The quality gate: any level the automatic steps made worse goes back, then a gentler pass is tried.
        // Apple walls has no automatic steps to put back.
        if !apple { project.enforceGate(against: checkpoint) }
        // Rooms the user named while scanning keep that name, whatever the automatic steps thought.
        for i in project.floors.indices { built.applyUserRooms(to: &project.floors[i]) }
        // One Bed 1 for the whole home, a sound model, and the units used last time.
        project.repairIntegrity()
        project.renumberRoomsAcrossLevels()
        if UserDefaults.standard.string(forKey: "beleef.units") == "imperial" { project.units = "imperial" }
        project.createdAt = Date()
        project.madeWithBuild = ScanPackage.appBuild
        try? scanJSON.write(to: Self.scanURL(project.id), options: .atomic)
        if let usdz { try? usdz.write(to: Self.modelURL(project.id), options: .atomic) }
        if let mesh { try? mesh.write(to: Self.meshURL(project.id), options: .atomic) }
        save(project)
        // Straight after a scan, a copy outside the app (without the video).
        ScanBackup.backUpNow(project.id, name: project.addressLine1)
        return project
    }

    /// A blank plan for drawing by hand.
    func createBlank(addressLine1: String, addressLine2: String) -> Project {
        var project = Project(
            addressLine1: addressLine1,
            addressLine2: addressLine2,
            floors: [Floor(name: Floor.defaultName(level: 0))],
            template: PlanTemplate(rawValue: defaultTemplateRaw) ?? .colour,
            agencyName: agencyName,
            accentHex: accentHex,
            disclaimer: defaultDisclaimer
        )
        project.showDisclaimer = defaultShowDisclaimer
        dress(&project)
        save(project)
        return project
    }

    /// Throws away edits and rebuilds the plan from the saved scan. Address, site and branding are kept.
    /// Why the last rebuild was not applied (it would have left the plan emptier than the original), if it wasn't.
    private(set) var lastRebuildRefusal: String?

    /// With `apply` false the rebuilt plan is only returned: nothing is saved and nothing is replaced.
    func rebuildFromScan(_ id: UUID, apply: Bool = true) -> Project? {
        lastRebuildRefusal = nil
        // Rebuild uses the mode chosen in Settings → Plan cleanup (Apple walls unless changed).
        let mode = PlanMode.current
        let apple = mode == .appleWalls
        guard var project = project(id),
              let data = try? Data(contentsOf: Self.scanURL(id)),
              let scan = ScanPlan.parse(data, mode: mode) else { return nil }
        let original = project
        let built = ScanPlan.build(scan, mode: mode)
        guard !built.floors.isEmpty else { return nil }
        var closures: [Double] = []
        if !apple {
            var probe = built.floors
            for i in probe.indices where !probe[i].walls.isEmpty { probe[i].completePlan(log: &closures) }
        }
        // Rebuild runs the same guarded steps as a new scan: nothing may undo what the scanner saw.
        let out = ScanPlan.finish(built, mode: mode, commercial: project.isCommercial)
        project.floors = out.floors
        let anchors = out.anchors
        var faithfulNotes = out.notes
        // Balconies and decks are never lost to a rebuild: any the plan had and the rebuild has nothing for come back.
        Self.keepOutdoorAreas(&project, from: original)
        // What the plan looks like before the automatic steps, for the quality gate.
        let checkpoint = project.floors
        var record = built.diagnostic
        record.closures = closures
        record.rooms = project.floors.reduce(0) { $0 + $1.rooms.count }
        record.openEnds = project.floors.reduce(0) { $0 + $1.openEnds.count }
        project.scanDiagnostic = record
        project.loosePieces = built.loosePieces.isEmpty ? nil : built.loosePieces
        project.planUpBearing = built.planUpBearing ?? project.planUpBearing
        project.calibrationScale = 1
        // The same finishing steps as a new scan: voids, separate buildings, office naming,
        // rooms nothing leads into offered as keep or remove, a sound model and one run of room numbers.
        // Stairs go where the video shows the camera climbing; a flight it never climbed is taken away.
        // Apple walls draws the stairs RoomPlan saw, and only those.
        if !apple {
            _ = project.faithfulStep("the stairs from the video", anchors: anchors, log: &faithfulNotes) { (p: inout Project) -> Int in
                Self.applyVideoStairs(&p).count
            }
        }
        project.aiCheck = .pending
        ScanPlan.finishProject(&project, anchors: anchors, mode: mode, log: &faithfulNotes)
        for i in project.floors.indices where !apple {
            // A locked or dark room behind an open wall end: asked once, added by hand in one tap.
            // With an AI key the AI looks at each open end first and asks only about what it can't settle.
            if !InspectionAI.hasKey { project.floors[i].flagUnscannedSpaces() }
        }
        project.addScanNotes(faithfulNotes)
        if !apple { project.enforceGate(against: checkpoint) }
        // Rooms the user named while scanning keep that name through every rebuild.
        for i in project.floors.indices { built.applyUserRooms(to: &project.floors[i]) }
        project.repairIntegrity()
        project.renumberRoomsAcrossLevels()
        guard apply else { return project }
        // The plan must also hold up against the raw scan: every level there, a believable amount of wall and rooms.
        // Apple walls draws what the scanner returned, so it is only refused when nothing at all was drawn.
        if apple, project.floors.allSatisfy({ $0.walls.isEmpty }) {
            lastRebuildRefusal = "The rebuild drew no walls from the scan, so your plan was not changed."
            return nil
        }
        if !apple, let why = PlanGate.scanFailures(project.floors, scan: scan).first {
            lastRebuildRefusal = "The rebuild didn't pass the quality check (\(why)), so your plan was not changed."
            return nil
        }
        // A rebuild is never allowed to leave the plan emptier than the one it replaces. Switching to Apple walls is
        // meant to leave out what the clean-up guessed, so that change of mode is let through.
        let switching = apple && original.builtWith != .appleWalls
        if !switching, let why = project.emptierReason(than: original) {
            lastRebuildRefusal = why
            return nil
        }
        // The plan as it is now is kept as a dated copy before anything replaces it.
        Self.writeBackup(original, reason: "before-rebuild")
        project.madeWithBuild = ScanPackage.appBuild
        save(project)
        PlanAICheck.shared.run(project.id, store: self)
        return project
    }

    /// Each level's balconies, decks and terraces from `old`, put back where `project` has nothing there.
    nonisolated static func keepOutdoorAreas(_ project: inout Project, from old: Project) {
        for i in project.floors.indices {
            let level = project.floors[i].level, building = project.floors[i].building
            guard let before = old.floors.first(where: { $0.level == level && $0.building == building }) else { continue }
            project.floors[i].keepOutdoorAreas(from: before)
        }
    }

    /// A copy of the home, rebuilt from its scan with this version. The original is left as it was.
    func rebuildAsCopy(_ id: UUID) -> Project? {
        lastRebuildRefusal = nil
        guard let original = project(id),
              let data = try? Data(contentsOf: Self.scanURL(id)) else { return nil }
        let usdz = try? Data(contentsOf: Self.modelURL(id))
        let mesh = try? Data(contentsOf: Self.meshURL(id))
        guard var copy = createProject(scanJSON: data, usdz: usdz, mesh: mesh,
                                       addressLine1: original.addressLine1 + " (rebuilt)",
                                       addressLine2: original.addressLine2,
                                       consent: original.filmingConsent) else { return nil }
        ScanPackage.copyExtras(from: Self.folder(id), to: Self.folder(copy.id))
        copy.site = original.site
        let apple = copy.builtWith == .appleWalls
        if !apple, let scan = ScanParser.parse(data) {
            var notes: [String] = []
            _ = copy.faithfulStep("the stairs from the video", anchors: PlanPipeline.anchors(PlanBuilder.build(scan)), log: &notes) {
                (p: inout Project) -> Int in Self.applyVideoStairs(&p).count
            }
            copy.addScanNotes(notes)
        }
        // The original's balconies and decks, where the rebuilt copy has nothing for them.
        Self.keepOutdoorAreas(&copy, from: original)
        // A rebuilt copy is never emptier than the original without saying so: it isn't made at all.
        if !(apple && original.builtWith != .appleWalls), let why = copy.emptierReason(than: original) {
            delete(copy.id)
            lastRebuildRefusal = why
            return nil
        }
        if !apple, let scan = ScanParser.parse(data), let why = PlanGate.scanFailures(copy.floors, scan: scan).first {
            delete(copy.id)
            lastRebuildRefusal = "The rebuilt copy didn't pass the quality check (\(why)), so it wasn't made. Your original is untouched."
            return nil
        }
        save(copy)
        PlanAICheck.shared.run(copy.id, store: self)
        return copy
    }

    /// Makes a new home from a shared scan file, built afresh by this version.
    func importScan(at url: URL) -> Project? {
        guard let package = ScanPackage.read(url) else { return nil }
        guard let project = createProject(scanJSON: package.scan, usdz: package.files["model.usdz"],
                                          mesh: package.files["mesh.bin"],
                                          addressLine1: (package.addressLine1.isEmpty ? "Imported scan" : package.addressLine1) + " (imported)",
                                          addressLine2: package.addressLine2) else { return nil }
        let folder = Self.folder(project.id)
        let fm = FileManager.default
        for (name, data) in package.files where !ScanPackage.builtFiles.contains(name) {
            let target = folder.appendingPathComponent(name)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: target.path) { try? data.write(to: target, options: .atomic) }
        }
        reload()
        return self.project(project.id) ?? project
    }

    func hasScan(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: Self.scanURL(id).path) }
    func hasModel(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: Self.modelURL(id).path) }

    func siteImage(_ project: Project) -> UIImage? {
        guard project.site.imageFileName != nil else { return nil }
        return UIImage(contentsOfFile: Self.siteURL(project.id).path)
    }

    func saveSiteImage(_ image: UIImage, for id: UUID) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: Self.siteURL(id), options: .atomic)
    }

    // MARK: Scans from the previous version of the app

    /// The earlier app kept scans in Documents/Scans. Each one becomes an editable home, once.
    private func migrateOldScans() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let oldRoot = docs.appendingPathComponent("Scans", isDirectory: true)
        let mark = docs.appendingPathComponent("homes-migrated")
        guard !FileManager.default.fileExists(atPath: mark.path),
              FileManager.default.fileExists(atPath: oldRoot.path) else { return }

        struct OldScan: Decodable {
            var id: String
            var addressLine1: String
            var addressLine2: String
        }
        let index = (try? Data(contentsOf: oldRoot.appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode([OldScan].self, from: $0) } ?? []
        for old in index {
            let dir = oldRoot.appendingPathComponent(old.id, isDirectory: true)
            guard let json = try? Data(contentsOf: dir.appendingPathComponent("structure.json")) else { continue }
            let usdz = try? Data(contentsOf: dir.appendingPathComponent("home.usdz"))
            let line1 = old.addressLine1 == "Untitled home" ? "" : old.addressLine1
            _ = createProject(scanJSON: json, usdz: usdz, addressLine1: line1, addressLine2: old.addressLine2)
        }
        try? Data().write(to: mark)
    }
}

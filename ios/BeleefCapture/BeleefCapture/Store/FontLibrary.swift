import CoreText
import UIKit

/// Typefaces for brand templates: ones iOS already has, free ones fetched from Google Fonts, and
/// files the user uploads. Everything fails quietly to the system font.
enum FontLibrary {
    /// Application Support/Fonts, one folder per family.
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Fonts", isDirectory: true)
    }

    private static var registered = false
    private static let lock = NSLock()

    /// Registers every saved font file with the app. Safe to call often; the work happens once.
    static func registerSaved() {
        lock.lock()
        let done = registered
        registered = true
        lock.unlock()
        if done { return }
        let fm = FileManager.default
        guard let families = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for dir in families {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where ["ttf", "otf"].contains(file.pathExtension.lowercased()) {
                register(file)
            }
        }
    }

    @discardableResult
    private static func register(_ url: URL) -> Bool {
        var error: Unmanaged<CFError>?
        // A file that is already registered reports an error; that is fine.
        let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        lock.lock()
        missing.removeAll()
        lock.unlock()
        return ok
    }

    /// Answers already looked up, so drawing a plan doesn't list every font for each label.
    private static var known: [String: String] = [:]
    private static var missing: Set<String> = []

    /// The family as iOS spells it, if the app can draw with it now.
    static func available(_ family: String?) -> String? {
        guard let wanted = family?.trimmingCharacters(in: .whitespaces).lowercased(), !wanted.isEmpty else { return nil }
        registerSaved()
        lock.lock()
        let hit = known[wanted]
        let miss = missing.contains(wanted)
        lock.unlock()
        if let hit { return hit }
        if miss { return nil }
        let found = UIFont.familyNames.first { $0.lowercased() == wanted }
        lock.lock()
        if let found { known[wanted] = found } else { missing.insert(wanted) }
        lock.unlock()
        return found
    }

    /// A font in the family at the nearest weight, or the system font when the family isn't there.
    static func font(family: String?, weight: UIFont.Weight, size: CGFloat) -> UIFont {
        guard let name = available(family) else { return UIFont.systemFont(ofSize: size, weight: weight) }
        let traits: [UIFontDescriptor.TraitKey: Any] = [.weight: weight.rawValue]
        let descriptor = UIFontDescriptor(fontAttributes: [.family: name, .traits: traits])
        let font = UIFont(descriptor: descriptor, size: size)
        // Make sure the match really is in the family, not a silent substitute.
        if font.familyName.lowercased() == name.lowercased() { return font }
        if let first = UIFont.fontNames(forFamilyName: name).first, let plain = UIFont(name: first, size: size) { return plain }
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    /// Fetches a family from Google Fonts and registers it. Returns the family as iOS spells it, or nil.
    static func fetchGoogle(_ family: String) async -> String? {
        if let have = available(family) { return have }
        var files: [(weight: Int, url: URL)] = []
        for cssURL in [GoogleFonts.cssURL(family: family), GoogleFonts.plainCSSURL(family: family)].compactMap({ $0 }) {
            var request = URLRequest(url: cssURL)
            request.timeoutInterval = 15
            request.setValue(GoogleFonts.userAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let css = String(data: data, encoding: .utf8) else { continue }
            files = GoogleFonts.fontFiles(inCSS: css)
            if !files.isEmpty { break }
        }
        guard !files.isEmpty else { return nil }
        let dir = folder.appendingPathComponent(GoogleFonts.folderName(family), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var saved = 0
        for file in files.prefix(6) {
            var request = URLRequest(url: file.url)
            request.timeoutInterval = 30
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1000, data.count < 8_000_000 else { continue }
            let target = dir.appendingPathComponent("\(file.weight).\(file.url.pathExtension.lowercased())")
            guard (try? data.write(to: target, options: .atomic)) != nil else { continue }
            register(target)
            saved += 1
        }
        guard saved > 0 else { return nil }
        if let have = available(family) { return have }
        // The file may name its family a little differently from how it was asked for.
        return familyName(inFolder: dir)
    }

    /// Copies an uploaded .ttf or .otf into the library and registers it. Returns its family name, or nil.
    static func importFile(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard ext == "ttf" || ext == "otf" else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count > 1000, data.count < 20_000_000 else { return nil }
        let name = GoogleFonts.folderName(url.deletingPathExtension().lastPathComponent)
        let dir = folder.appendingPathComponent("uploaded-" + name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("font." + ext)
        guard (try? data.write(to: target, options: .atomic)) != nil else { return nil }
        register(target)
        return familyName(inFolder: dir)
    }

    /// The family name inside the first font file of a folder.
    private static func familyName(inFolder dir: URL) -> String? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        for file in files {
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor],
                  let first = descriptors.first,
                  let name = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String else { continue }
            if let have = available(name) { return have }
        }
        return nil
    }
}

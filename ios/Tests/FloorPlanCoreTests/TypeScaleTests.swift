import XCTest

/// The app's screens use Apple's text styles only (UI/Theme.swift lists the scale): no hand-set sizes under
/// 30 pt and nothing smaller than .caption (12 pt). Caitlin, 18 Dec 2026: text sizes were uneven across the
/// report (11, 12, 13, 14 and 15 pt side by side). Plan drawings and PDFs keep their own fixed sizes.
final class TypeScaleTests: XCTestCase {
    private var appDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BeleefCapture/BeleefCapture")
    }

    private func swiftFiles() throws -> [URL] {
        let all = FileManager.default.enumerator(at: appDir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let files = all.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "app sources not found at \(appDir.path)")
        return files
    }

    /// Drawing code (a Canvas, the plan view, the plan and PDF renderers) sizes text to the drawing, not to the reader.
    private func isDrawing(_ file: URL, _ line: Substring) -> Bool {
        let p = file.path
        if p.contains("/Render/") && !p.hasSuffix("ExportScreen.swift") { return true }
        if p.hasSuffix("PlanCanvas.swift") { return true }
        return line.contains("context.") || line.contains("UIFont")
    }

    func testScreensUseTheTypeScale() throws {
        let fixed = try NSRegularExpression(pattern: #"\.system\(size:\s*([0-9.]+)"#)
        var bad: [String] = []
        for file in try swiftFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !isDrawing(file, line) {
                let s = String(line)
                for m in fixed.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                    let size = Double((s as NSString).substring(with: m.range(at: 1))) ?? 0
                    if size < 30 { bad.append("\(file.lastPathComponent):\(i + 1) \(size) pt") }
                }
                if s.contains(".caption2") { bad.append("\(file.lastPathComponent):\(i + 1) .caption2") }
            }
        }
        XCTAssertEqual(bad, [], "use a text style from Theme.swift's scale instead")
    }

    /// One menu for editing the plan: no floating "+" beside a separate "More" (Caitlin, 18 Dec 2026).
    func testThePlanEditorHasOneEditMenu() throws {
        let editor = try String(contentsOf: appDir.appendingPathComponent("UI/Editor/EditorScreen.swift"), encoding: .utf8)
        let add = try String(contentsOf: appDir.appendingPathComponent("UI/Editor/AddMenu.swift"), encoding: .utf8)
        XCTAssertFalse(editor.contains("AddMenuButton"))
        XCTAssertFalse(add.contains("struct AddMenuButton"))
        XCTAssertTrue(editor.contains("AddMenuItems(model: model)"), "what can be added is inside the Edit menu")
        XCTAssertTrue(editor.contains(#"Text("Edit")"#))
        XCTAssertFalse(editor.contains(#"Text("More").font"#))
        // Everything that was in either menu is still there.
        for item in ["\"Room\"", "\"Wall\"", "\"Door\"", "\"Window\"", "\"Opening\"", "\"Built-in\"", "\"Fixtures and furniture\"", "\"Stairs\"", "\"Text\"", "\"Measure\""] {
            XCTAssertTrue(add.contains(item), item)
        }
        for item in ["\"Rebuild plan\"", "\"Fit plan to screen\"", "\"Plan pack settings\"", "\"Floors\"", "\"Advanced editing\"", "\"Files\""] {
            XCTAssertTrue(editor.contains(item), item)
        }
    }

    /// The Finalise card says what finalising does in words, not behind a lone "?".
    func testFinaliseExplainsItselfInWords() throws {
        let finish = try String(contentsOf: appDir.appendingPathComponent("Inspections/ReportFinish.swift"), encoding: .utf8)
        XCTAssertTrue(finish.contains(#"Text("Finalising stamps the report"#))
        XCTAssertTrue(finish.contains(#"Text("Every row needs an answer before the report is finalised."#))
        XCTAssertFalse(finish.contains(#"HelpDot(text: "Finalising"#))
    }
}

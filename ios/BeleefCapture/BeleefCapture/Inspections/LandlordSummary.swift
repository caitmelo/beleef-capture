import UIKit

extension InspectionStore {
    /// The report made before this one for the same address, to say what changed since.
    func previous(for report: ConditionReport) -> ConditionReport? {
        guard !ConditionReport.addressKey(report.address).isEmpty else { return nil }
        return reports
            .filter { $0.id != report.id && $0.createdAt < report.createdAt
                && ConditionReport.addressLikeness($0.address, report.address) == 1 }
            .max { $0.createdAt < $1.createdAt }
    }
}

/// A one or two page summary for the landlord: how the home is, what changed since the last
/// report, the checks and when the next inspection is due. Shared as a PDF; a link needs the server
/// behind `TenantSignOff.link`.
enum LandlordSummaryPDF {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)

    /// "6 85 Dora Street Hurstville - Landlord summary (routine inspection) - 2026-12-08.pdf": never
    /// mistaken for the full report.
    static func fileName(_ report: ConditionReport) -> String {
        let what = report.usesRoutineFormat ? "Landlord summary (routine inspection)" : "Landlord summary (\(report.kind.title.lowercased()) inspection)"
        return report.fileName().replacingOccurrences(of: report.kind.reportTitle, with: what)
    }

    static func write(_ report: ConditionReport, previous: ConditionReport?) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(report))
        let changes = report.changes(since: previous)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            let m: CGFloat = 44, w = page.width - 88
            let ink = UIColor.black, grey = UIColor(white: 0.45, alpha: 1), red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)
            var y: CGFloat = 0

            func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }
            func textHeight(_ text: String, _ f: UIFont, _ width: CGFloat) -> CGFloat {
                NSAttributedString(string: text, attributes: [.font: f])
                    .boundingRect(with: CGSize(width: width, height: 4000), options: [.usesLineFragmentOrigin], context: nil).height
            }
            func newPage() {
                ctx.beginPage()
                y = 44
            }
            func room(_ needed: CGFloat) { if y + needed > page.height - 50 { newPage() } }
            func put(_ text: String, _ f: UIFont, color: UIColor = ink, x: CGFloat = m, width: CGFloat = w, gap: CGFloat = 4) {
                let h = textHeight(text, f, width)
                room(h)
                NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: color])
                    .draw(with: CGRect(x: x, y: y, width: width, height: h + 2), options: [.usesLineFragmentOrigin], context: nil)
                y += h + gap
            }
            func rule() {
                let c = ctx.cgContext
                c.setStrokeColor(UIColor(white: 0.8, alpha: 1).cgColor)
                c.setLineWidth(0.5)
                c.move(to: CGPoint(x: m, y: y))
                c.addLine(to: CGPoint(x: m + w, y: y))
                c.strokePath()
                y += 10
            }
            func thumb(_ p: ReportPhoto, _ frame: CGRect) {
                autoreleasepool {
                    guard let raw = InspectionStore.image(report.id, p) else { return }
                    let image = report.edgeData.blurFaces == true ? ReportPhotoTools.facesBlurred(raw) : raw
                    ReportPhotoTools.filled(image, to: frame.size).draw(in: frame)
                }
            }
            /// A periodic visit: each area's note, its three answers and a photo or two, then the
            /// recommendations, the video and the next inspection. One or two pages.
            func routinePage() {
                let areas = report.routineAreas(previous: previous)
                if let logo = RoutineReportPDF.logo, logo.size.width > 0, logo.size.height > 0 {
                    let s = min(130 / logo.size.width, 44 / logo.size.height)
                    logo.draw(in: CGRect(x: m + w - logo.size.width * s, y: 36, width: logo.size.width * s, height: logo.size.height * s))
                } else if !RoutineReportPDF.agencyName.isEmpty {
                    NSAttributedString(string: RoutineReportPDF.agencyName.uppercased(), attributes: [.font: font(12, .semibold), .foregroundColor: ink])
                        .draw(with: CGRect(x: m + w - 220, y: 44, width: 220, height: 16), options: [.usesLineFragmentOrigin], context: nil)
                }
                put("Landlord summary", font(22, .semibold), width: w - 150, gap: 4)
                put("Routine inspection", font(12, .medium), color: grey, width: w - 150, gap: 6)
                put(report.address.isEmpty ? "Address not entered" : report.address, font(12, .medium))
                let day = DateFormatter()
                day.dateFormat = "d MMMM yyyy"
                let by = RoutineReportPDF.inspector(report)
                put("Inspected \(day.string(from: report.createdAt))" + (by.isEmpty ? "" : " by \(by)"), font(10), color: grey, gap: 10)
                rule()
                put(report.routineHeadline(previous: previous), font(12, .semibold), gap: 10)
                for a in areas where !a.notApplicable {
                    let photos = Array(a.photos.prefix(2))
                    let sizes = photos.map { RoutineReportPDF.size(report, $0) ?? CGSize(width: 4, height: 3) }
                    let widths: [CGFloat] = sizes.map { $0.height > $0.width * 1.05 ? 54 : 96 }
                    let photoW = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 6
                    let textW = w - (photoW > 0 ? photoW + 12 : 0)
                    func yn(_ t: Tri) -> String { t == .yes ? "Yes" : "No" }
                    let answers = "Changed since last inspection: \(yn(a.changed))   Needs work: \(yn(a.needsWork))   Potential bond claim: \(yn(a.bondClaim))"
                    let note = a.note.isEmpty ? "No notes." : a.note
                    let textH = textHeight(a.name, font(11, .semibold), textW) + textHeight(answers, font(8.5), textW) + textHeight(note, font(10), textW) + 8
                    let h = max(photos.isEmpty ? 0 : 72, textH)
                    room(h + 12)
                    let top = y
                    put(a.name, font(11, .semibold), width: textW, gap: 2)
                    put(answers, font(8.5), color: a.needsWork == .yes || a.bondClaim == .yes ? red : grey, width: textW, gap: 3)
                    put(note, font(10), width: textW, gap: 0)
                    var x = m + w - photoW
                    for (k, p) in photos.enumerated() {
                        thumb(p, CGRect(x: x, y: top, width: widths[k], height: 72))
                        x += widths[k] + 6
                    }
                    y = max(y, top + h) + 8
                    rule()
                }
                y += 4
                put("RECOMMENDATIONS", font(9, .bold), color: grey, gap: 6)
                for line in report.routineRecommendations(areas).components(separatedBy: "\n") where !line.isEmpty {
                    put(line, font(10.5), gap: 5)
                }
                y += 8
                let link = report.routineData.videoLink.trimmingCharacters(in: .whitespacesAndNewlines)
                put("WALKTHROUGH VIDEO", font(9, .bold), color: grey, gap: 6)
                put(!link.isEmpty ? link : report.hasVideo ? "Available on request." : "No video was recorded.", font(10.5), gap: 12)
                put("NEXT INSPECTION", font(9, .bold), color: grey, gap: 6)
                put(report.reminderOn.map { day.string(from: $0) } ?? "Not scheduled yet.", font(10.5), gap: 12)
                put("The full routine inspection report, with every photo, is sent separately.", font(8.5), color: grey, gap: 4)
                if let stamp = ReportSeal.stamp(report) { put(stamp, font(7.5), color: grey) }
            }

            newPage()
            if report.usesRoutineFormat {
                routinePage()
                return
            }
            put("Landlord summary", font(22, .semibold), gap: 6)
            put(report.address.isEmpty ? "Address not entered" : report.address, font(12, .medium))
            let day = DateFormatter()
            day.dateFormat = "d MMMM yyyy"
            put("\(report.kind.title) inspection · \(day.string(from: report.createdAt))", font(10), color: grey, gap: 12)
            rule()
            let routine = report.usesRoutineFormat
            if routine {
                // A routine visit: each area that needs attention by name, no meters.
                put(report.routineHeadline(previous: previous), font(12, .semibold), gap: 14)
                let lines = report.routineAttentionLines(previous: previous)
                if !lines.isEmpty {
                    put("WHAT NEEDS ATTENTION", font(9, .bold), color: grey, gap: 8)
                    for line in lines { put("\u{2022} " + line, font(10.5), color: red, gap: 6) }
                    y += 8
                }
            } else {
                put(report.landlordHeadline(changes: changes, hadPrevious: previous != nil), font(12, .semibold), gap: 14)
            }

            put("WHAT CHANGED SINCE THE LAST REPORT", font(9, .bold), color: grey, gap: 8)
            if changes.isEmpty {
                put(previous == nil && !report.hasComparison ? "There is no earlier report for this address to compare with."
                    : "Nothing is recorded as changed.", font(10.5), gap: 12)
            }
            for change in changes {
                let title: String
                switch change.kind {
                case .worse: title = "Worse"
                case .better: title = "Improved"
                case .newDamage: title = "New damage"
                }
                let rawPhoto = change.photo.flatMap { UIImage(contentsOfFile: InspectionStore.photoURL(report.id, $0.fileName).path) }
                let image = report.edgeData.blurFaces == true ? rawPhoto.map { ReportPhotoTools.facesBlurred($0) } : rawPhoto
                let textW = image == nil ? w : w - 96
                let line1 = "\(change.room) · \(change.item)"
                let line2 = change.before.isEmpty ? "Now: \(change.now)" : "Was: \(change.before)\nNow: \(change.now)"
                let h = max(image == nil ? 0 : 66, textHeight(line1, font(10.5, .semibold), textW) + textHeight(line2, font(10), textW) + 16)
                room(h + 8)
                let top = y
                put(title.uppercased(), font(7.5, .bold), color: change.kind == .better ? grey : red, width: textW, gap: 1)
                put(line1, font(10.5, .semibold), width: textW, gap: 1)
                put(line2, font(10), width: textW, gap: 0)
                if let image, image.size.width > 0, image.size.height > 0 {
                    let s = min(86 / image.size.width, 62 / image.size.height)
                    image.draw(in: CGRect(x: m + w - 86, y: top, width: image.size.width * s, height: image.size.height * s))
                }
                y = max(y, top + h) + 4
                rule()
            }

            if !routine {
            y += 6
            put("CHECKS", font(9, .bold), color: grey, gap: 8)
            let checks = report.checkList
            if checks.alarmsNotApplicable {
                put("Smoke alarms: not applicable", font(10.5))
            } else {
                for (i, alarm) in checks.alarms.enumerated() {
                    let place = alarm.location.isEmpty ? "Smoke alarm \(i + 1)" : "Smoke alarm, \(alarm.location)"
                    let state = alarm.present == .no ? "missing" : alarm.working == .yes ? "working" : alarm.working == .no ? "not working" : "not checked"
                    put("\(place): \(state)\(alarm.tested.isEmpty ? "" : ", tested \(alarm.tested)")", font(10.5),
                        color: alarm.present == .no || alarm.working == .no ? red : ink)
                }
            }
            func meterLine(_ title: String, _ reading: String, _ check: MeterCheck) {
                put("\(title): \(check.notApplicable ? "not applicable" : reading.isEmpty ? "not read" : reading)", font(10.5))
            }
            meterLine("Water meter", report.waterReading, checks.water)
            meterLine("Electricity meter", checks.electricity.reading, checks.electricity)
            meterLine("Gas meter", checks.gas.reading, checks.gas)
            }

            y += 12
            put("NEXT INSPECTION", font(9, .bold), color: grey, gap: 8)
            put(report.reminderOn.map { day.string(from: $0) } ?? "Not scheduled yet.", font(10.5), gap: 14)
            if let stamp = ReportSeal.stamp(report) { put(stamp, font(7.5), color: grey) }
        }
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }
}

import XCTest
@testable import FloorPlanCore

/// Temporary: where does 8 Short St come out two ways?
final class DeterminismDiagTests: XCTestCase {
    static func print2(_ s: String) { for l in s.split(separator: "\n") { print("PLAN| NDET " + l) } }

    static func fp(_ floors: [Floor]) -> [String] {
        var out: [String] = []
        for f in floors {
            var lines: [String] = []
            for w in f.walls {
                guard case let (a, b)? = f.ends(of: w) else { continue }
                let p = [a, b].sorted { ($0.x, $0.y) < ($1.x, $1.y) }
                lines.append(String(format: "w %.2f,%.2f-%.2f,%.2f %@%@", p[0].x, p[0].y, p[1].x, p[1].y, w.isAssumed ? "A" : "", w.isDivider ? "D" : ""))
            }
            for r in f.rooms { lines.append(String(format: "r %@ %@ %.1f", r.name, r.kind.rawValue, f.area(of: r))) }
            for i in f.icons { lines.append(String(format: "i %@ %.1f,%.1f", i.symbol, i.position.x, i.position.y)) }
            for o in f.openings { lines.append(String(format: "o %@ %.2f", o.kind.rawValue, o.width)) }
            out.append("L\(f.level): " + lines.sorted().joined(separator: "; "))
        }
        return out
    }

    func testDiagShortStStages() throws {
        var stages: [[String: [String]]] = []
        for _ in 0..<6 {
            var s: [String: [String]] = [:]
            guard let scan = ScanParser.parse(try FaithfulPlanTests.fixture("ShortSt")) else { return XCTFail("parse") }
            let built = PlanBuilder.build(scan)
            s["1built"] = Self.fp(built.floors)
            var f2 = built.floors
            for i in f2.indices where !f2[i].walls.isEmpty { _ = f2[i].completePlan() }
            s["2completed"] = Self.fp(f2)
            let closed = PlanPipeline.closed(built)
            s["3closed"] = Self.fp(closed)
            let out = PlanPipeline.finish(built, commercial: false)
            s["4finished"] = Self.fp(out.floors)
            s["4notes"] = out.notes
            var project = Project(floors: out.floors)
            var notes: [String] = []
            PlanPipeline.finishProject(&project, anchors: out.anchors, log: &notes)
            s["5project"] = Self.fp(project.floors)
            s["5notes"] = notes
            stages.append(s)
        }
        for key in stages[0].keys.sorted() {
            let variants = Set(stages.map { ($0[key] ?? []).joined(separator: "\n") })
            Self.print2("\(key): \(variants.count) variant(s)")
            if variants.count > 1 {
                let v = Array(variants)
                let a = Set(v[0].split(separator: "\n").flatMap { $0.split(separator: ";") }.map { String($0) })
                let b = Set(v[1].split(separator: "\n").flatMap { $0.split(separator: ";") }.map { String($0) })
                Self.print2("  only A: " + a.subtracting(b).sorted().prefix(25).joined(separator: " |"))
                Self.print2("  only B: " + b.subtracting(a).sorted().prefix(25).joined(separator: " |"))
            }
        }
    }

    func testDiagShortStGroundSteps() throws { try steps("ShortSt") }
    func testDiagUhrigGroundSteps() throws { try steps("UhrigRd") }

    func steps(_ name: String) throws {
        Self.print2("== \(name)")
        var runs: [[(String, String)]] = []
        for _ in 0..<8 {
            guard let scan = ScanParser.parse(try FaithfulPlanTests.fixture(name)) else { return XCTFail("parse") }
            let built = PlanBuilder.build(scan)
            let closed = PlanPipeline.closed(built)
            guard var f = closed.first(where: { $0.level == 0 }) else { return XCTFail("ground") }
            var steps: [(String, String)] = []
            func mark(_ name: String, _ lines: [String] = []) { steps.append((name, Self.fp([f]).joined() + " NOTES " + lines.joined(separator: ","))) }
            mark("0closed")
            _ = built.applyMesh(to: &f); mark("1mesh")
            var l = f.refitDriftedParts(); mark("2drift", l)
            let n = f.squareToMainDirections(within: FloorRepair.squareWithin); mark("3square", ["\(n)"])
            l = f.removeJunkDiagonals(); mark("4junk", l)
            l = f.removeFakeRooms(); mark("5fake", l)
            let m = f.squareItemsToMainDirections(within: FloorRepair.squareWithin); mark("6items", ["\(m)"])
            l = f.attachStairs(); mark("7stairs", l)
            l = f.findMissingEnsuite(); mark("8ensuite", l)
            let pw = f.separatePowderRooms(); mark("9powder", ["\(pw)"])
            l = f.tidyOpenPlan(); mark("A openplan", l)
            l = f.tidyForQuality(atBuild: true); mark("B tidy", l)
            l = f.settleForReview(); mark("C settle", l)
            runs.append(steps)
        }
        for k in runs[0].indices {
            let variants = Array(Set(runs.map { $0[k].1 }))
            Self.print2("step \(runs[0][k].0): \(variants.count) variant(s)")
            if variants.count > 1 {
                let a = Set(variants[0].split(separator: ";").map(String.init)), b = Set(variants[1].split(separator: ";").map(String.init))
                Self.print2("  only A: " + a.subtracting(b).sorted().prefix(30).joined(separator: " |"))
                Self.print2("  only B: " + b.subtracting(a).sorted().prefix(30).joined(separator: " |"))
                break
            }
        }
    }
}

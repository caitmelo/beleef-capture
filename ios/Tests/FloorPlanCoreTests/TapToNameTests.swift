import XCTest
@testable import FloorPlanCore

/// "Tap anything to say what it is" while scanning: the list a tapped thing gets (the guess first), how
/// each answer is stored (the same corrections a tapped label or glass answer makes), and which tracked
/// thing a tap lands on.
final class TapToNameTests: XCTestCase {
    private func thing(_ kind: LiveThing.Kind, _ category: String, x: Double = 0, z: Double = -2, w: Double = 1, h: Double = 1,
                       d: Double = 0.6, y: Double? = nil, heading: Double = 0, confidence: Int? = 2, sill: Double? = nil) -> LiveThing {
        LiveThing(id: UUID(), kind: kind, category: category, x: x, y: y ?? h / 2, z: z, width: w, height: h, depth: d,
                  heading: heading, confidence: confidence, sill: sill)
    }

    // MARK: Which list, guess first

    func testWallsAndGlassGetTheSurfaceList() {
        let wall = thing(.wall, "wall", w: 4, h: 2.6, d: 0)
        let list = TapName.choices(for: .thing(wall), room: nil)
        XCTAssertEqual(TapName.menu(for: .thing(wall)), .surface)
        XCTAssertEqual(list.guess, "Wall")
        XCTAssertEqual(list.choices, ["Wall", "Glass wall", "Window", "Sliding door", "Swing door", "Bi-fold door", "Opening", "Balustrade"])

        let glass = thing(.window, "window", w: 2.4, h: 2.2, d: 0.05, sill: 0.02)
        let g = TapName.choices(for: .thing(glass), room: nil)
        XCTAssertEqual(g.guess, "Sliding door", "full-height glass is guessed a sliding door")
        XCTAssertEqual(g.choices.first, "Sliding door")
        XCTAssertEqual(Set(g.choices), Set(TapName.surfaceChoices))
        let window = thing(.window, "window", w: 1.2, h: 1.2, d: 0.05, sill: 0.9)
        XCTAssertEqual(TapName.choices(for: .thing(window), room: nil).choices.first, "Window")
        // A user's earlier answer comes first, in the card's words.
        XCTAssertEqual(TapName.choices(for: .thing(glass), room: nil, current: "Glass wall").choices.first, "Glass wall")
        XCTAssertEqual(TapName.choices(for: .thing(glass), room: nil, current: "Sliding glass door").choices.first, "Sliding door")
    }

    func testDoorsGetTheDoorList() {
        let door = thing(.door, "door", w: 0.82, h: 2.04, d: 0.05, sill: 0)
        let list = TapName.choices(for: .thing(door), room: nil)
        XCTAssertEqual(TapName.menu(for: .thing(door)), .door)
        XCTAssertEqual(list.choices, ["Swing door", "Sliding door", "Double doors", "Bi-fold door", "Cavity slider", "Window", "Opening",
                                      "Wardrobe doors", "Room behind here not accessed"])
        XCTAssertEqual(list.guess, "Swing door")
        XCTAssertEqual(TapName.choices(for: .thing(thing(.door, "door", w: 1.5, h: 2.04, d: 0.05, sill: 0)), room: nil).guess, "Double doors")
        XCTAssertEqual(TapName.choices(for: .thing(thing(.opening, "opening", w: 0.9, h: 2.1, d: 0.05, sill: 0)), room: nil).guess, "Opening")
        // A very wide door is glass: the surface list.
        XCTAssertEqual(TapName.menu(for: .thing(thing(.door, "door", w: 2.4, h: 2.1, d: 0.05, sill: 0))), .surface)
    }

    func testObjectsGetLikelyNamesForTheirKindAndRoom() {
        let bedroom = LiveRoomFacts(area: 12, perimeter: 14, categories: ["bed", "storage"], section: "bedroom")
        let kitchen = LiveRoomFacts(area: 12, perimeter: 14, categories: ["stove", "storage"], section: "kitchen")
        let cupboard = thing(.object, "storage", w: 1.8, h: 2.2)
        let inBedroom = TapName.choices(for: .thing(cupboard), room: bedroom)
        XCTAssertEqual(inBedroom.guess, "Built-in robe", "a tall cupboard in a bedroom is a robe")
        XCTAssertEqual(inBedroom.choices.first, "Built-in robe")
        XCTAssertTrue(inBedroom.choices.contains("Walk-in robe"))
        XCTAssertEqual(inBedroom.choices.last, LiveLabels.notThere)
        let inKitchen = TapName.choices(for: .thing(thing(.object, "storage", w: 0.9, h: 0.9)), room: kitchen)
        XCTAssertEqual(inKitchen.choices.first, "Cupboard")
        XCTAssertEqual(inKitchen.choices[1], "Kitchen cupboards")
        XCTAssertTrue(inKitchen.choices.contains("Pantry"))

        for (category, want) in [("toilet", "Shower"), ("sink", "Basin"), ("refrigerator", "Dishwasher"), ("stairs", "Shelves"),
                                 ("television", "Fireplace"), ("bed", "Walk-in robe"), ("sofa", "Pantry")] {
            let list = TapName.choices(for: .thing(thing(.object, category)), room: nil)
            XCTAssertTrue(list.choices.contains(want), category)
            XCTAssertEqual(list.choices.first, list.guess, category)
            let names = list.choices.filter { $0 != LiveLabels.notThere }
            XCTAssertTrue(names.count >= 4 && names.count <= TapName.mostNames, category)
            XCTAssertEqual(Set(list.choices).count, list.choices.count, "no word twice: \(category)")
            XCTAssertEqual(list.choices.last, LiveLabels.notThere)
        }
        // The AI's name goes first ("Lounge" is "Sofa" on the card).
        XCTAssertEqual(TapName.choices(for: .thing(thing(.object, "bed")), room: nil, current: "Lounge").choices.first, "Sofa")
    }

    func testABarePointGetsTheRoomDefiningList() {
        let list = TapName.choices(for: .point(x: 1, y: 0.5, z: 2), room: nil)
        XCTAssertEqual(TapName.menu(for: .point(x: 1, y: 0.5, z: 2)), .point)
        XCTAssertNil(list.guess)
        XCTAssertEqual(list.choices, ["Toilet", "Shower", "Bath", "Basin", "Oven", "Fridge", "Washer", "Stairs", "Shelves", "Built-in robe",
                                      "Not accessed"])
    }

    // MARK: How answers are stored

    func testSurfaceAnswersBecomeThePlansWords() {
        let wall = thing(.wall, "wall", w: 4, h: 2.6, d: 0)
        let glass = thing(.window, "window", w: 2.4, h: 2.2, d: 0.05, sill: 0.02)
        XCTAssertEqual(TapName.stored("Wall", for: .thing(wall)), .keep, "a wall called a wall: nothing changes")
        XCTAssertEqual(TapName.stored("Wall", for: .thing(glass)), .label(LiveLabels.notThere), "no glass there: the wall is solid")
        XCTAssertEqual(TapName.stored("Sliding door", for: .thing(glass)), .label("Sliding glass door"))
        XCTAssertEqual(TapName.stored("Swing door", for: .thing(glass)), .label("Glass swing door"))
        XCTAssertEqual(TapName.stored("Sliding door", for: .thing(wall)), .label("Sliding door"))
        XCTAssertEqual(TapName.stored("Swing door", for: .thing(wall)), .label("Door"))
        XCTAssertEqual(TapName.stored("Glass wall", for: .thing(wall)), .label("Glass wall"))
        XCTAssertEqual(TapName.stored("Balustrade", for: .thing(glass)), .label("Balustrade"))
        // Glass answers match the glass card's.
        for answer in LiveGlass.choices {
            XCTAssertEqual(TapName.stored(answer, for: .thing(glass)), .label(LiveGlass.label(forAnswer: answer)!), answer)
        }
    }

    /// 164A Belmore Rd (15 Dec): a window with its blind down was asked about as a door, with only door choices,
    /// and a folding door was on no list. A door's list has "Window" (the plan then draws a window) and every
    /// door and glass list has "Bi-fold door"; a name typed after "Something else…" labels the thing as a tap does.
    func testWindowAndBiFoldOnTheDoorAndGlassLists() {
        let door = thing(.door, "door", w: 1.1, h: 2.0, d: 0.05, sill: 0)
        XCTAssertTrue(TapName.doorChoices.contains("Window"))
        XCTAssertTrue(TapName.doorChoices.contains(TapName.biFold))
        XCTAssertTrue(TapName.surfaceChoices.contains(TapName.biFold))
        XCTAssertTrue(LiveGlass.choices.contains(TapName.biFold))
        XCTAssertEqual(TapName.stored("Window", for: .thing(door)), .label("Window"))
        XCTAssertEqual(TapName.stored("Bi-fold door", for: .thing(door)), .label("Bi-fold door"))
        XCTAssertEqual(TapName.stored("Folding door", for: .thing(door)), .label("Bi-fold door"), "typed: the plan's one word")
        XCTAssertEqual(LiveGlass.label(forAnswer: "Bi-fold door"), "Bi-fold door")
        XCTAssertEqual(TapName.choiceWord("Bi-fold door", menu: .door), "Bi-fold door")

        // The auto-asked "What's this?" about a door has the window choice.
        let unsure = thing(.door, "door", w: 1.1, h: 2.0, d: 0.05, confidence: 0, sill: 0)
        let q = LiveAutoAsk.question(for: unsure, room: nil, eye: Point2(0, 0))
        XCTAssertEqual(q?.text, TapName.title)
        XCTAssertTrue(q?.choices.contains("Window") ?? false)
        XCTAssertTrue(q?.choices.contains(TapName.biFold) ?? false)
        // "Something else…" typed: labelled as a tap on it would be.
        XCTAssertEqual(q?.typedLabel("Folding door"), "Bi-fold door")
        XCTAssertEqual(q?.typedLabel("Barn door"), "Barn door")
        XCTAssertNil(q?.typedLabel("  "))
        XCTAssertNil(q?.typedLabel(TapName.notSure))
        let glass = LiveGlass.question(for: thing(.window, "window", w: 2.4, h: 2.2, d: 0.05, sill: 0.02), eye: Point2(0, 0))
        XCTAssertEqual(glass?.typedLabel("Folding door"), "Bi-fold door")
        XCTAssertEqual(glass?.typedLabel("Louvres"), "Louvres")

        // On the scan: "Window" on a door makes it a window; a bi-fold is a door named so.
        var scan = ScanData()
        var s = ScanSurface(kind: .door, center: Point2(0, -2), axis: Point2(1, 0), width: 1.1, height: 2.0, centerY: 1.0, story: 0)
        s.identifier = door.id
        scan.surfaces = [s]
        var asWindow = scan
        ScanCorrections.apply([TapName.correction("Window", for: door, axes: 0, level: 0)!], to: &asWindow, axes: 0)
        XCTAssertEqual(asWindow.surfaces.first?.kind, .window)
        var asFold = scan
        ScanCorrections.apply([TapName.correction("Folding door", for: door, axes: 0, level: 0)!], to: &asFold, axes: 0)
        XCTAssertEqual(asFold.surfaces.first?.kind, .door)
        XCTAssertEqual(asFold.surfaces.first?.userLabel, "Bi-fold door")
        XCTAssertTrue(MarkCatalog.namesBuildingShell("Bi-fold door"), "never drawn as a box")
    }

    func testDoorObjectAndPointAnswers() {
        let door = thing(.door, "door", w: 0.82, h: 2.04, d: 0.05, sill: 0)
        XCTAssertEqual(TapName.stored("Swing door", for: .thing(door)), .label("Door"))
        XCTAssertEqual(TapName.stored("Double doors", for: .thing(door)), .label("Double door"))
        XCTAssertEqual(TapName.stored("Cavity slider", for: .thing(door)), .label("Cavity slider"))
        XCTAssertEqual(TapName.stored("Wardrobe doors", for: .thing(door)), .label("Wardrobe doors"))
        let cupboard = thing(.object, "storage")
        XCTAssertEqual(TapName.stored("Pantry", for: .thing(cupboard)), .label("Pantry"))
        XCTAssertEqual(TapName.stored(LiveLabels.notThere, for: .thing(cupboard)), .label(LiveLabels.notThere))
        XCTAssertEqual(TapName.stored("Wine fridge", for: .thing(cupboard)), .label("Wine fridge"), "typed: kept as typed")
        XCTAssertEqual(TapName.stored(TapName.notSure, for: .thing(cupboard)), .keep)
        XCTAssertEqual(TapName.stored("Toilet", for: .point(x: 1, y: 0.4, z: 2)), .mark("Toilet"))

        let c = TapName.correction("Pantry", for: cupboard, axes: 1, level: 0)
        XCTAssertEqual(c?.target, .object)
        XCTAssertEqual(c?.id, cupboard.id)
        XCTAssertEqual(c?.label, "Pantry")
        XCTAssertEqual(c?.source, "tap")
        XCTAssertEqual(TapName.correction(LiveLabels.notThere, for: cupboard, axes: 0, level: 0)?.removes, true)
        let w = TapName.correction("Window", for: thing(.wall, "wall", w: 4, h: 2.6, d: 0), axes: 0, level: 0)
        XCTAssertEqual(w?.target, .surface)
        XCTAssertEqual(w?.original, "wall")
        XCTAssertNil(TapName.correction("Wall", for: thing(.wall, "wall", w: 4, h: 2.6, d: 0), axes: 0, level: 0))
    }

    func testAnswersReachThePlan() {
        func wallSurface() -> ScanSurface {
            var s = ScanSurface(kind: .wall, center: Point2(0, -2), axis: Point2(1, 0), width: 4, height: 2.6, centerY: 1.3, story: 0)
            s.confidence = 2
            return s
        }
        // A window said to be in a plain wall: put in that wall where it was tapped.
        var scan = ScanData()
        scan.surfaces = [wallSurface()]
        let tappedWall = thing(.wall, "wall", x: 0.8, z: -2, w: 4, h: 2.6, d: 0, y: 1.3)
        ScanCorrections.apply([TapName.correction("Window", for: tappedWall, axes: 0, level: 0)!], to: &scan, axes: 0)
        XCTAssertEqual(scan.surfaces.count, 2)
        XCTAssertEqual(scan.surfaces[1].kind, .window)
        XCTAssertEqual(scan.surfaces[1].center.x, 0.8, accuracy: 0.01)
        XCTAssertEqual(scan.surfaces[1].userLabel, "Window")
        // A sliding door in the same wall: a door of a slider's width.
        var scan2 = ScanData()
        scan2.surfaces = [wallSurface()]
        ScanCorrections.apply([TapName.correction("Sliding door", for: tappedWall, axes: 0, level: 0)!], to: &scan2, axes: 0)
        XCTAssertEqual(scan2.surfaces.last?.kind, .door)
        XCTAssertEqual(scan2.surfaces.last?.width ?? 0, 2.1, accuracy: 0.01)
        // A balustrade: that wall is low glass.
        var scan3 = ScanData()
        scan3.surfaces = [wallSurface()]
        ScanCorrections.apply([TapName.correction("Balustrade", for: tappedWall, axes: 0, level: 0)!], to: &scan3, axes: 0)
        XCTAssertTrue(scan3.surfaces[0].glass)
        XCTAssertLessThanOrEqual(scan3.surfaces[0].height, 1.0)

        // A RoomPlan door said to be a cavity slider.
        var scan4 = ScanData()
        let id = UUID()
        var door = ScanSurface(kind: .door, center: Point2(0, -2), axis: Point2(1, 0), width: 0.82, height: 2.04, centerY: 1.02, story: 0)
        door.identifier = id
        scan4.surfaces = [wallSurface(), door]
        let live = LiveThing(id: id, kind: .door, category: "door", x: 0, y: 1.02, z: -2, width: 0.82, height: 2.04, depth: 0.05, sill: 0)
        ScanCorrections.apply([TapName.correction("Cavity slider", for: live, axes: 0, level: 0)!], to: &scan4, axes: 0)
        XCTAssertEqual(scan4.surfaces[1].kind, .door)
        XCTAssertEqual(scan4.surfaces[1].userLabel, "Cavity slider")

        // An object said not to be there: removed.
        var scan5 = ScanData()
        let oid = UUID()
        scan5.objects = [ScanObject(category: "storage", center: Point2(1, 1), rotation: 0, width: 1, depth: 0.6, story: 0,
                                    centerY: 0.5, confidence: 1, height: 1, identifier: oid)]
        let box = LiveThing(id: oid, kind: .object, category: "storage", x: 1, y: 0.5, z: 1, width: 1, height: 1, depth: 0.6)
        ScanCorrections.apply([TapName.correction(LiveLabels.notThere, for: box, axes: 0, level: 0)!], to: &scan5, axes: 0)
        XCTAssertTrue(scan5.objects.isEmpty)
        // Relabelled: drawn as the user said.
        scan5.objects = [ScanObject(category: "storage", center: Point2(1, 1), rotation: 0, width: 1, depth: 0.6, story: 0,
                                    centerY: 0.5, confidence: 1, height: 1, identifier: oid)]
        ScanCorrections.apply([TapName.correction("Kitchen cupboards", for: box, axes: 0, level: 0)!], to: &scan5, axes: 0)
        XCTAssertEqual(scan5.objects[0].userLabel, "Kitchen cupboards")
        XCTAssertEqual(LiveLabels.symbol(forLabel: "Kitchen cupboards"), "joinery.builtin")
        XCTAssertEqual(LiveLabels.symbol(forLabel: "Built-in robe"), "robe.builtin")
    }

    // MARK: Where a tap lands

    func testATapLandsOnTheNearestBoxAndADoorBeatsItsWall() {
        let eye = [0.0, 1.5, 0.0]
        let ahead = [0.0, 0.0, -1.0]
        let wall = thing(.wall, "wall", x: 0, z: -4, w: 6, h: 2.6, d: 0, y: 1.3)
        let door = thing(.door, "door", x: 0, z: -4, w: 0.9, h: 2.1, d: 0.02, y: 1.05, sill: 0)
        let chair = thing(.object, "chair", x: 3, z: -2, w: 0.5, h: 1, d: 0.5, y: 0.5)
        XCTAssertEqual(TapHitTest.pick(origin: eye, direction: ahead, things: [wall, door, chair])?.id, door.id, "the door, not the wall it is in")
        XCTAssertEqual(TapHitTest.pick(origin: eye, direction: [0.5, 0, -1], things: [wall, door])?.id, wall.id, "beside the door: the wall")
        let table = thing(.object, "table", x: 0, z: -2, w: 1.2, h: 0.8, d: 0.8, y: 0.4)
        XCTAssertEqual(TapHitTest.pick(origin: eye, direction: [0, -0.5, -1], things: [wall, door, table])?.id, table.id, "the table in front")
        XCTAssertNil(TapHitTest.pick(origin: eye, direction: [0, 0, 1], things: [wall, door, table]), "behind the phone: nothing")
        let room = LiveThing(id: UUID(), kind: .room, category: "room", x: 0, y: 1, z: -2, width: 8, height: 3, depth: 8)
        XCTAssertNil(TapHitTest.pick(origin: eye, direction: [0, 1, 0], things: [room]), "rooms are never hit")
        // A turned box is hit where it stands.
        let turned = thing(.object, "storage", x: 2, z: -2, w: 2, h: 2, d: 0.4, y: 1, heading: Double.pi / 2)
        XCTAssertEqual(TapHitTest.pick(origin: eye, direction: [2, -0.25, -1.4], things: [turned])?.id, turned.id)
    }
}

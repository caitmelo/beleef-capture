# The plan pipeline

How a scan becomes the floor plan, and what each automatic step may and may not change.

The rule over everything: **the plan matches what the scanner saw.** RoomPlan (and Apple's
StructureBuilder, which joins the room captures) is the truth. The app may tidy that drawing, never
rewrite it. Code: `Core/PlanPipeline.swift` (the steps, in order) and `Core/FaithfulGuard.swift`
(the check run on every step).

## 0. Two ways to build: Apple walls (default) and Full cleanup

Settings → Plan cleanup picks how new scans and Rebuild make the plan (`PlanMode`, `Core/AppleWalls.swift`).
Every caller goes through `ScanPlan` (parse, build, finish), so the review, a new home, Rebuild and the video,
photo and yard placement all use the same mode. A home remembers the mode it was built with
(`ScanDiagnostic.planMode`, `Floor.appleWalls`).

**Apple walls** (the default) draws Apple's walls, doors, windows and openings exactly as Apple returned them:

- Everything scanned in one camera session (one set of axes) shares one world. Per level, Apple's joined
  structure is drawn as StructureBuilder returned it (as Beleef Floorplans does; the join may move walls), unless
  it is clearly broken: a room capture came out turned more than 8°, or moved more than 1 m, against another in the join (166 Belmore Rd, 18 Dec: about
  75°), a capture was dropped from it, it kept under half the captured wall, or none was saved. Only then are the
  room captures (`beleef.rawStretches`) drawn exactly as RoomPlan returned them, in their shared coordinates, with
  no turning or fitting. A part scanned after the camera lost its place (axes of its own) on a level that already
  has walls is never stitched on: the part with the most wall is drawn and each other is listed on the level as
  "couldn't be joined — rescan it".
- Wall ends that already meet within 10 cm are one corner; an end within 10 cm of another wall's side meets it
  there; two walls that cross are split where they cross. Lines within 5 cm end to end (one wall seen in two captures) are one wall; walls side by
  side further apart are both kept and asked about. A door or opening with no wall under it is drawn as itself.
- No gap closing, mesh glass, run-ons, kept scraps, corner-face drops, outdoor-stretch re-adds, squaring,
  stair guesses from the video, tidy or gate passes. Each level is only turned as a whole so its main walls run
  square to the page. The AI check may rename rooms; it changes nothing drawn.
- Every wall that bounds no closed room has its length on the plan (a measurement line, as scanned); closed
  rooms show their size and area. Nothing the scanner saw (furniture, fittings) is taken away.
- A room is made only where the walls (and Apple's doors and openings) close; it is named by the same rules
  (what the user said, RoomPlan's word, what stands in it). Space the walls don't close gets no room and no
  area, and one note: "Open area — walls not closed". The total counts closed rooms only and says so.
- "This floor did not scan well" asks for a rescan when no room closed at all, or when much of the level is open.

**Full cleanup** is everything below, unchanged.

## 1. Capture (Scan/ScanEngine.swift, Core/StretchRules.swift)

One ARSession for the whole walk. RoomPlan runs in short *stretches* on it; each stretch is ended with
`stop(pauseARSession: false)` and the next starts straight away in the same axes, with no question and
no pop-up. A stretch ends by itself when:

| Cue | Limit | Why |
| --- | --- | --- |
| Time | 180 s | Apple advises against single scans over about 5 minutes |
| Walk spread | 8 m | RoomPlan stops itself on spaces much over 9 m |
| Box of the stretch's walls | 9 m a side | Apple documents one room scan up to about 30 × 30 ft |
| Out through a door | 1.2 m past the door, outside the room's walls | one stretch per room |
| Outside / back inside | camera sees open sky, no new walls, daylight | the yard never joins the house |
| `exceedSceneSizeLimit`, `deviceTooHot` | — | saved and carried on (three in a row pauses) |

Stretches captured outside are kept apart (`outdoorStretches` in the scan file) and never joined with the
house, so a walk through the yard can't scramble the plan. They are kept for the site plan.

## 2. Build (Core/ScanImport.swift: ScanParser, RawStretches, PlanBuilder)

- `ScanParser.parse` reads the joined structure, pieces and the raw stretches. `RawStretches.rejoin`
  rebuilds a part that StructureBuilder turned against its own raw stretches (the 8 Short St 31–35°
  turn; keep this fix). Before that, `RawStretches.fitToMesh` puts a stretch RoomPlan gave in axes of its
  own back on the LiDAR mesh (8 Asimus Cct). Then, only to refine, `RawStretches.anchorOnDoors` joins a
  stretch the mesh does not place (or every stretch but the biggest, with no mesh) on a door it shares with a
  placed one: same width (±10 cm), centres within 0.6 m and walls within 15° as joined (or the walk went
  through it), the door walls give the turn and the centres the move, one wall's thickness apart. All its
  door pairs must agree (5°, 15 cm) and its walls must then sit better on the placed walls, or it is left.
- `PlanBuilder.build`: levels settled, pieces fitted, doubles from walking a room twice removed
  (`ScanDoubles.clean`), walls within a few degrees snapped to the house's axes, stairs added from the
  walk up them, then each level drawn: walls, doors and windows on their walls, rooms from the closed
  rings named from RoomPlan's section labels, the objects inside and the room's shape.
  - One wall seen in two stretches of the walk (a capture saved and restarted partway along it) is one wall
    (`StretchSeams`, after `ScanDoubles.mergeWalls`): each wall knows its raw stretch by its RoomPlan identifier
    (`RawStretches.tagStretches`), and pieces from different stretches of the same part, within 5°, 15 cm off
    each other's line where they meet, and end to end within 30 cm or overlapping, are joined along their
    length-weighted line. Pieces of one stretch, glass, curved and unsure walls, and low walls are never joined.
  - Walls keep RoomPlan's confidence (`Wall.scanConfidence`). Glass walls are walls: when the user said
    "Glass wall" and RoomPlan has since dropped that glass, a glass wall is drawn there, across to the walls
    either side (ScanCorrections.addGlassWall).
  - Stairs RoomPlan reported are always drawn. Only a copy of our own (the top of a flight on the level
    above) is dropped when it lands in a bedroom or wet room. The one exception is shelves read as stairs
    (`StairShelves`, 8 Asimus Cct's pantry): the floor tracker kept a record and the walk never changed floor
    (stairs back on the same floor within 10 s don't count), the box is under 0.7 m deep or under a 1.8 m run,
    and it stands in, or within 0.6 m of a door of, a room under 4 m² (or a cupboard, robe or laundry). It is
    drawn as pantry shelves and the room named Pantry, before the anchor is taken.
  - A narrow, path-like space (under 1.6 m wide, 2.5 times as long) is a hall/corridor whatever chair
    stands in it — never a room with a toilet, bath, or a basin in a small room (`ScanRoomNames.isWet`).
  - What stands in a room beats RoomPlan's word for it (`roomKind`): a toilet or bath makes a wet room; a bed
    makes a bedroom only with no kitchen or dining setting in the same space; RoomPlan's "bedroom" is not kept
    for a space with a kitchen, a dining setting or a big lounge. A big space (20 m²+) with more than one of a
    kitchen, lounge and dining setting is **Kitchen / Living / Dining** (or Living / Dining…), kind living.
  - A glass, low-confidence, part-height or free-ended short wall standing inside a bathroom (toilet or bath
    beside it, walls close across it both ways, nothing dry beside it, no door in it, never glass the user
    named) is a **shower screen** (`ShowerScreens`): left out of the walls and drawn as a thin `screen.glass`
    line, so the bathroom stays one room. This happens before the anchor, so the guard never sees a wall go.
  - A small room (under 8 m²) opening straight into the kitchen with joinery, a sink or a fridge is the
    **Butler's Pantry** (a plain **Pantry** under 2 m² with no sink).
  - Glass between two rooms is a **glass wall** (`glassPartitions`): on a wall with a room of 4 m²+ and 1.5 m+
    across on each side (never a bedroom, robe, wet room, laundry, store, stairs, garage or outdoor), covering 60%
    of the wall, a window from the floor to door height (1.3 m+ wide), or an opening where the scanner saw no wall, with a door between the same
    two rooms right beside it (within 40 cm). The window or opening goes; the door stays a swing (glass) door.
  - Storage in an **office** (a room with 3+ swivel chairs), away from any sink, cooktop, oven, fridge or
    dishwasher (1.5 m), is not drawn as cupboards when it runs over 4 m, runs 2.5 m+ along 70% of the room, is a
    low-confidence run of 2 m+, or is a low-confidence unit under a table or chair (`notOfficeJoinery`).
  - An object or mark named for part of the shell (Window, Glass wall, Door…) is never drawn as a labelled box:
    the object is drawn as scanned, a mark is left off (`MarkCatalog.namesBuildingShell`).
  - Stair boxes RoomPlan reported end to end, lined up, are one flight (`StairPieces`); a flight whose top is
    at its level's floor is drawn going down (DN) there. A flight belongs to the room its middle stands in.
  - A flight with a shorter box against one end (within 0.6 m; turned, or standing out to one side) turns there
    (`StairPieces.turning`, 8 Short St's winders): the flight's arrow climbs towards the higher box, and that box
    is drawn as the turn (`stairs.turn`: treads fanning round the corner, the arrow bending to the side it
    stands out on; mirrored for a left turn), on both levels, and as steps in 3D. A higher (or lower) box beside
    the flight, up to 1.2 m across, is the run back of a U (8 Short St): the flight climbs towards the end it
    stands at (away from it when it is lower) and the run back climbs the other way. Boxes out to one side at
    another height are never joined into one flight. A single flight the walk went up has its arrow set the way
    the walk climbed.
  - Tall kitchen cupboards RoomPlan gave as a wall with no storage object (`TallCupboardWalls`), in a kitchen
    (a cooktop, oven, fridge or dishwasher within 2.5 m) and with no door or window in it: a 0.6–4 m wall
    0.25–0.7 m in front of a longer wall, joined to nothing at either end, goes; a 1–3 m wall from a corner to a
    0.25–0.7 m step back to the kitchen wall, with a fridge, oven, cooktop, dishwasher or base cupboard against
    that wall right beside the step, goes back onto the wall's line. The cupboards are drawn as joinery.
- `completePlan` closes the gaps the scanner left (dashed, "assumed" walls).
- **Mirrored robe doors** (`MirrorRobes`, in `PlanPipeline.closed`, so before the anchor): a door or opening
  1.2–3.8 m wide in an outside wall (one room beside it, no outdoor area past it; never a wet room, kitchen,
  laundry, garage or stairs) whose far side is not outside: the LiDAR mesh saw glass 0.15–0.6 m past the wall
  (40%+) and no floor 0.3–1.2 m past it (under 20%), or two or more of the room's items appear again past the
  wall, mirrored across it. The door becomes sliding robe doors, a 0.6 m robe (BIR) is drawn behind them, the
  mirrored items go, and a room the app named is a bedroom (8 Short St's Bed 2 was "Living" with a 1.8 m door to
  nowhere). On the scan, a wide door upstairs offers "Mirrored robe doors" and "Mirror" first on the tap card.

- **Apartments** (property type Apartment/Unit on Start; `ApartmentRules`, in `PlanPipeline.closed` with
  `apartment: true`): a corridor outside the unit's front door (5 m+ long, 2.6 m or narrower, reached from the unit
  through one door, and 8 m+ long or with another door in it to somewhere not scanned) is the building's, not the
  unit's: its walls (but the unit's front wall and door) and everything in it are left out before the anchor, as
  the yard is kept apart from a house. The balcony is its own line in the areas (`AreaBreakdown`).

**The anchor.** The levels as built and closed (`PlanPipeline.closed`) are what every later step is
checked against (`FaithfulAnchor`): the walls the scanner was sure of (medium/high confidence, 0.5 m or
longer), the doors, windows and openings, the stairs, a point inside each room, and the room count.

## 3. The guard (Core/FaithfulGuard.swift)

Every step below runs on a copy. The copy is kept only if it adds none of these breaks:

| A step may not… | Measured as |
| --- | --- |
| remove or move a scanned wall | 60% of the wall still has a wall within 35 cm, turned 16° or less |
| join two spaces a wall separates | two rooms of the anchor land in one room |
| take away or carry off stairs | fewer stair symbols than the anchor, or a flight more than 1 m from where it was scanned |
| take away a door, window or opening | none of the same sort within 60 cm |
| change the room count beyond the scan | fewer spaces than the anchor, or more than one extra (an open-plan space split only by dividers counts once) |

A step that breaks a rule is put back whole and the scan's notes get
`Kept as scanned (First Floor): the review settle would have joined two spaces a wall keeps apart`.
Breaks that were already there (or made by the user's own edits) are never blamed on the next step.

What steps **may** do: square walls that are nearly square (Polycam-style: main direction from the
longest walls, smallest movement, walls meant to be angled left alone), set items flush and square to
the walls, move or trim items that overlap (stairs never lose; fixtures win over storage), close short
gaps, name rooms.

## 4. The steps, in order (Core/PlanPipeline.swift)

Per level (`PlanPipeline.finishLevel`):

1. **Inside/outside pass** (MeshGridPass) — balconies, glass, voids from the LiDAR mesh. Guarded.
2. **Scan repair** (`repairScan`, FloorRepair) — squaring, drifted parts, junk diagonals, fake rooms,
   stairs joined, missing ensuite. Guarded; if put back, only *squaring the walls*, *squaring the
   items*, *joining the stairs* and *looking for an ensuite* are tried, each guarded.
3. **Powder room split** (`separatePowderRooms`) — a toilet at the end of a big room gets a divider, but
   never one that puts a table, chair or desk in the powder room; failing that, the corner the fixtures
   stand in becomes a Powder Room zone. Guarded.
4. **Open-plan split** (`tidyOpenPlan`) — names kitchen/dining/living zones with dividers, never walls.
   Guarded.
5. **Review tidy** (`tidyForQuality`, PlanTidy) — turned parts, near-square walls, doubled walls
   (within 20 cm), overshoots, slivers, stray walls. Guarded; if put back, only straightening (5°).
6. **Review settle** (`settleForReview`, PlanQuality) — items scanned twice, item overlaps, yard over
   the house, spurs, `mergeDoubleWalls` (an outside wall seen twice, 45 cm or less apart, never a
   corridor side: two walls 0.7–1.6 m apart are a corridor), room seen twice, strays. Guarded; if put
   back, only the item doubles and overlaps.
7. **Commercial names** (`nameCommercialRooms`) — names only.

For the whole home (`PlanPipeline.finishProject`): voids over stairs, the room rules
(`applyScanAutoRules`, guarded per level: garages; empty unnamed rooms — 7–22 m² with a window are a bedroom
behind a door or a living space through a doorless opening, a windowless 2.5–10 m² room with a door out and
two more ways in is the entry; a small closed-off dining room with only a desk is a study; ensuites and robes), separate buildings, office names and furniture, doorless
rooms flagged (never removed), the leftover clean-up (`tidyScanLeftovers`, incl. the benchmark rules,
guarded per level; a shallow space is a cupboard or robe, but a strip glazed along its outside wall behind
glass doors is a balcony). Then `enforceGate` (no level may lose 30% of itself), the user's own room names
from the scan, and room numbering.

The same guard is used for: the stairs placed from the video, the editor's tidy, and the AI check's
fixes (each against the anchors rebuilt from the saved scan).

The scan review shows the plan exactly as the pipeline left it; it runs no clean-up of its own.

**Not accessed.** A room nobody could get into (the + on the camera: "Not accessed", or a tap on a closed door:
"Room behind here not accessed") is a hatched outline behind the nearest door (`Floor.addNotAccessed`, 2.4 m, on
the side no scanned room is on), named "Not accessed" with the date (`Room.notAccessed`). It is a section: never
approximate, never in the internal size, never flagged as missing (the open-wall question is not asked there),
and the inspection report gets an area "Not accessed (11 Dec 2026)" with nothing to fill in.

**Levels.** A floor change of a few steps (a sunken lounge, a split level up to about 1.8 m) is the same level:
the floor tracker suggests a new floor only after a 2.2 m climb, and the plan draws the steps where the floor height
changes (`LevelSteps`). When it does ask, the card offers "Upstairs", "Downstairs" and "Same floor (a few steps)"
(`FloorQuestion`), the way it thinks the phone went first. After the build (`Project.nameLoftsAndBasements`, homes
only, only levels still called by their number): a top floor under half the size of the one below (or under 70% with
most rooms under a raked ceiling) is the **Loft**; the level below ground with no garage and no window is the
**Basement** (with a garage it stays Lower Ground Floor).

## 5. Room names

Scored by what stands in the room **and** its shape:

- narrow and path-like → Hallway / **Corridor**
- stairs in a small room → **Stairs**
- small room with a toilet or basin → **Powder Room** (Amenities with more than one toilet)
- a large space (25 m² or more, or most of the level) is never named for one fixture: with desks,
  tables or chairs it is an **Open Plan Office**; a kitchen corner in it gets a small **Kitchenette**
  zone label, not the room's name
- one or two tables with four or more chairs → **Meeting Room** (Boardroom over 20 m²)
- a small room with a cooktop, or a sink and a fridge or dishwasher → **Kitchenette**
- a kitchen name the app gave itself (RoomPlan's "kitchen") is only a hint: the room is named from its contents
  and size, and a space of 25 m² or more is never a Kitchenette unless the user typed it. The Kitchenette zone
  label needs two different kitchen fittings (sink, cooktop/oven, fridge, dishwasher), never a sink or cupboards alone
- an office strip under 1 m wide that nothing opens into is a **Store**; a room closed off after the office
  names were given is named the same way when rooms are renumbered, never left "ROOM"

Stairs stay stairs: the old rule that turned a short "stair" into a cupboard or robe is gone.

## 6. The quality flag (`PlanFlag`)

Before the plan is shown it is checked, never silently fixed. The first of these is shown as one calm
line on the scan review with **Rescan this room** (no pop-up over the plan):

- 3 or more rooms with no name ("ROOM")
- walls that cross
- 2 or more rooms the app had to estimate
- more than 25% of a level's walls dashed (filled in by the app)

Export is blocked only by what makes the export wrong or unreadable: walls crossing, a turned part, a small
piece away from the plan, a tangled room outline, overlapping rooms, a sure scale error, an empty level, no
address, a level that scanned badly. A big room closed by a guessed wall and an item outside the rooms are
notes; the quality gate still counts them (`PlanIssue.serious`), so the automatic steps decide as before.

The one area quoted for a plan is `Project.headlineArea` (internal size for a home; the sheet's basis,
NLA by default, for an office); `Project.headlineArea(_:commercial:)` gives it for levels not yet saved.

## 7. Tests

`Tests/FloorPlanCoreTests/FaithfulPlanTests.swift` runs the real scans through the pipeline:
`Fixtures/Belmore.json` (166 Belmore Rd, two-storey office) and `Fixtures/ShortStFirstFloor.json`
(8 Short St, both floors). `RealScanHomeTests.swift` runs `Fixtures/Asimus.json` (8 Asimus Cct, empty
single-storey house) and `Fixtures/UhrigRd.json` (5 Uhrig Rd, apartment) and prints their plans to the CI log
(lines starting `PLAN|`).

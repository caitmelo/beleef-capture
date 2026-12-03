# Beleef Floorplans

Scan a home on an iPhone with LiDAR. The listing floor plan, a 3D model, and a drone site plan come back ready to approve. A reviewer can rename a room, flip or slide a door or window, nudge a wall by at most 300 mm, or delete a stray object. There is no drawing tool.

The sample home is **42 Willoughby Road, Cremorne NSW 2090**.

Apple only. Android is not supported. RoomPlan needs a LiDAR device (iPhone 12 Pro or later, or an iPad Pro). Phones without LiDAR show a stop screen instead of a hand-drawn fallback. A photo-only capture cannot hold the accuracy bar.

## Run the review app

```bash
cd processor && npm install
cd ../web && npm install
cd ../web && npm run dev
```

Open [http://127.0.0.1:3847](http://127.0.0.1:3847). The first load builds the Cremorne sample, including the nadir site plan.

### Help and support mail

The phone sends help and “Contact support” to `{upload address}/api/help`. The upload address is Account → Upload address in the app, or the `BeleefUploadURL` value baked into a build. The Resend key stays on the server. It is never in the iPhone app.

Set these on the host that runs the Next.js app in `web/` (`npm run dev` or `npm start`). For a local run, copy `web/.env.example` to `web/.env.local`. On a deployed host, put the same names in that service’s environment variables.

| Name | Required | What it does |
| --- | --- | --- |
| `BELEEF_EMAIL_API_KEY` | to send mail | Resend API key. Until it is set, the message is kept as queued and is not dropped. |
| `BELEEF_EMAIL_FROM` | no | Sender. Defaults to `Beleef Capture <onboarding@resend.dev>` so a test can go out before beleef.com.au is verified in Resend. |
| `BELEEF_LLM_API_KEY` | no | Optional model for help replies. Without it, Help uses the built-in answers. |
| `BELEEF_LLM_BASE_URL` | no | Defaults to `https://api.openai.com/v1`. |
| `BELEEF_LLM_MODEL` | no | Defaults to `gpt-4o-mini`. |

Support mail is addressed to `caitlin.micallef@beleef.com.au`.

The phone demo, with captions for every step, plays itself at [http://127.0.0.1:3847/demo/index.html](http://127.0.0.1:3847/demo/index.html). The same demo is hosted at [https://beleef-floorplans-walkthrough.deed.page/](https://beleef-floorplans-walkthrough.deed.page/). The scan in that demo is labelled simulated. Rebuild the pictures with `npx tsx src/build-demo.ts` from `processor/`.

Exports from a scan: SVG, PNG, and PDF for the floor plan, a glTF model, and SVG, PNG, and PDF for the site plan.

### Desktop app

This repo does not ship an Electron or Tauri shell. Point either one at the running app:

```bash
# Tauri or Electron webview
http://127.0.0.1:3847
```

## Processor

```bash
cd processor
npm test
npm run seed          # writes samples/cremorne-roomplan.json and samples/cremorne-nadir.jpg
npm run process -- ../samples/cremorne-roomplan.json ../out
```

Tests check a public RoomPlan wall (the Stack Overflow sample), wall and room dimensions within 2% of the Cremorne scan, label presets, the 300 mm nudge cap, and the site-plan reconstruction.

### How a scan becomes a plan

1. Parse CapturedRoom or CapturedStructure JSON. A short low-confidence fragment is dropped.
2. Rotate to the dominant wall axis, snap near-orthogonal walls, and merge duplicates.
3. Solve wall lengths against the scanned dimensions, then walk the closed rooms.
4. Label rooms with the Beleef Australia preset (Bed 1, Ens, WIR, …). A second preset, `beleef-full`, uses longer names.
5. Score confidence separately from dimensions. The review app says “High confidence · dimensions within 2% of the scan” only when both the blended scan confidence is at least 0.9 and every kept wall is within 2% of its scanned length.

North on a LiDAR plan uses `trueNorthClockwiseFromPlanUpDeg` when the capture supplies it. Otherwise it uses the compass heading of the camera at the start of the scan. The iOS app records that heading. The assumption is that ARKit’s world −Z at session start matches the direction the phone was facing.

On the plan, **North up** rotates the sheet so that arrow points up the page, and the page stays landscape or turns portrait to fit. **North as scanned** leaves the arrow at the compass angle. The street sentence (for example “Willoughby Road runs east–west”) comes from the address geocode and the nearest road. It sits beside the compass. It does not replace north.

### Templates

The view has two listing sheets. **Ausrealty** is black and white, set in a wide sans wordmark. **Stone** fills bedrooms, bathrooms, kitchen, and living rooms on warm paper with a gold rule, and the model tab becomes the Stone 3D isometric (orthographic, fixed angle, timber doors, coloured floors). Review stays on the plain Beleef sheet. **Site plan on** places the current site drawing under the floor plan. Exports follow the template and the north-up choice.

### Site plan

On the Site plan tab, choose a source. **Drone photo upload** takes a nadir (straight down) photo. The processor classifies pixels by colour, closes the fence across the driveway gate, and fits the lot. Scale prefers the scanned house footprint, with 400 mm of eaves. GPS altitude and the camera intrinsics are a cross-check. If they disagree by more than 3%, the first tap keeps the scan scale or switches to GPS. A canopy under 0.9 m is the second tap: count it as a tree, or drop it. Oblique photos (gimbal pitch more than 12° off −90) are rejected. A missing pitch does not add a tap.

**Satellite** geocodes the scan address and pulls aerial imagery (Nearmap, Mapbox, or Google when that key is set, otherwise Esri World Imagery). In New South Wales the lot boundary comes from the state cadastre and is checked against the scanned house. A `GEOSCAPE_API_KEY` is optional. Covered patios, sheds, and anything else the aerial photo is unsure about stay dashed until one Confirm tap. The house outline is always the LiDAR scan, not the satellite roof.

The sample photo is a synthetic nadir of the Cremorne lot, with EXIF and DJI XMP, so the demo does not need a drone. The detector does not read the authored coordinates. It is tuned for a daylight nadir shot with distinct materials. A production version would use a trained segmenter. It will not invent a pool or a granny flat that is not in the photo.

The drawing is the Beleef site-plan template: lot, house, dashed eaves, granny flat, driveway, pool, alfresco, garden, trees, fences, setbacks, site coverage, north arrow, scale bar, and the agency slot.

## iOS app

Open `ios/BeleefCapture.xcodeproj` in Xcode 15 or 16. Scheme `BeleefCapture`, bundle id `com.beleef.floorplans.capture`, iOS 17. Scanning needs a LiDAR iPhone or iPad. On other devices the app still opens, edits and exports homes, and can draw a plan by hand.

Everything happens on the phone. Nothing waits on the network.

1. **Scan.** One continuous RoomPlan walk for the whole home, stairs and upper levels included. A fine white LiDAR wireframe shows what has been seen.
2. **Check the scan.** Finish opens a 3D review: the raw LiDAR shape, RoomPlan's model, or the plan. It warns if walls didn't join or no rooms were found. Keep scanning adds to the same walk.
3. **Address, site plan, and what's shown.** Then the address, a site plan (Apple Maps satellite to scale, a drone photo scaled with two taps, or none), and two toggles: fixtures (toilet, bath, basin, cooktop…) and furniture (beds, sofas, tables and desks…).
4. **Plan.** Walls share corners; walls that stop short are joined, and gaps in a straight wall become open doorways, so rooms close. Rooms are traced from the enclosed areas and named from RoomPlan's room types and what is inside.
5. **Edit.** Nothing opens on top of the plan. Tap a room name, wall, door, fixture or text and one edit panel appears under the plan, in place of the type bar: a room shows Name, Width and Depth with one Save; doors show Flip swing, Swap hinge, Sliding and Delete. Drag anything to move it. Press and hold an empty spot to add a room name, text, fixture, door or window. The ⋯ button opens the same panel with Site plan, Logo, 3D walk-through, Draw wall, Measure and Reset labels. The type bar takes plain English ("add two cars in the garage", "make Living 5.2 m wide") and forgives typos and everyday words ("a couple of vehicles in the garge"). When it isn't sure it shows a card of answers to tap; on iPhones with Apple's on-device model it can also suggest a rewording, which only runs if you tap it. Undo and redo cover every change.
6. **Calibrate.** Enter one laser-measured wall and the whole home is scaled to match.
7. **3D.** A furnished model built from the edited plan (timber, tile and paver floors, furniture photos from `processor/assets/cutouts`), with an orbit view, a first-person walk, and a walk-through video rendered on the phone as a 1080p MP4.
   **Site plan.** The site plan is a drawing, never the photo, and the floor plan is never laid over a photo. The satellite image or drone photo is only the source: on the Site plan screen you line the house up over it, tap the corners of the block, then Preview shows the drawing made from it. The app reads the photo by colour on the phone (`Site/SiteDetect.swift`) to find paving, a driveway, a pool, garden beds and trees; the house is always the scanned footprint. Tap anything in Preview to change what it is or remove it, drag it to move it, or add a tree, pool, driveway, paving, garden bed or deck. On the sheet the drawing sits in its own block beside the floor plan (landscape) or under it (portrait), in the sheet's style: green lawn, grey paving and a hatched RESIDENCE in colour; greys and "SITE PLAN (NOT TO SCALE)" in black and white.
8. **Export.** An A3 sheet, landscape or portrait, in 2D colour, 2D black and white, or 3D, as PDF or PNG. Under the preview: orientation, north symbol (Arrow, Circle, Line or None, with a direction slider), site plan (Satellite, Drone photo or None), logo (upload, corner, size, or drag it on the preview), the "Internal Size : N m² (approx.)" line, and a disclaimer strip along the bottom that can be switched off or rewritten. The disclaimer wording is remembered for new plans.

North comes from the compass on the first steady frame of the scan, corrected for which way the camera faced.

**Always measured.** A plan is only useful with room sizes:

- While scanning, the status pill counts gaps in the walls.
- In the editor, loose wall ends show as red dots; tap two to join them.
- Every room prints its size unless the user hides it; text shrinks rather than dropping a size.
- The finished scan is written to disk as soon as scanning stops and kept until a home is made from it or the user discards it.

**Every plan has measurements, and nothing is blocked.** When a scan finishes (and when an older home is opened or rebuilt), the app completes the plan itself: it closes any gaps the scanner left, makes a room of every enclosed area, and marks a room as approximate if it had to fill in one of its walls. The scan check shows one red box listing those rooms ("2 rooms are approximate because the scanner couldn't complete them: Bed 3, Deck."). Tap a name to scan just that room or type its size; or save as it is. Approximate rooms keep a thin red outline and an "approx." tag in the editor until they are rescanned, given a size or marked as correct, and the red box shows again on Export as a reminder. The exported sheet never marks them.

Code layout under `ios/BeleefCapture/BeleefCapture`:

- `Core/` plan model, editing, scan import (no Apple-only frameworks)
- `Scan/` RoomPlan capture, LiDAR wireframe, coaching
- `Store/` homes saved in Documents/Homes
- `UI/` home, scan flow, editor
- `Render/` plan drawing, listing sheet, export
- `Model3D/` SceneKit model and walk-through
- `Site/` satellite and drone site plan

Scans saved by the previous version of the app are imported as editable homes on first launch.

Tests for `Core/` (every Cremorne room within 2%, and all ten rooms still found with every wall pulled back 30 cm) run on a Mac:

```bash
cd ios && swift test
```

### Scanning and finishing

- **Map while scanning.** A small map (bottom left, tap to enlarge) shows the walls read so far from above. Red dots are wall ends that don't meet anything yet; the white dot and wedge are the phone and the way it faces. It updates at most twice a second.
- **Scan flow (as in the mockup).** Scan → *Check your scan* (the 3D scan, always shown; Looks right / Keep scanning) → *Where is it?* → *Site plan* (Satellite, Drone photo, Lot boundary (NSW), Your walk outside, No site plan; one selected, then Continue) → *What goes on the plan?* (Fixtures, Furniture) → the editor → **Next** → Export → **Next** → the inspection report if one was chosen. Last time's choices are already selected, so each step is one tap, and every step has a back button. There is no separate finished-sheet screen.
- **First run.** A sample home (tagged "Sample", deletable) is added once, and a three-card "How to scan" guide is shown before the first scan. The guide is also in Settings → Help with a short FAQ.
- **Permission to film.** Before the camera opens for a scan or an inspection, the user ticks "I have permission to film inside this property". Who and when is saved with the home (`filmingConsent`) or the report (`consent`).
- **Accuracy.** Each scanned home is labelled Scanned, Partly estimated or Calibrated, on the home row and at the top of Export (tap for what it means). No percentages.
- **Lot boundary (NSW).** A third site plan source beside Satellite and Drone: the block's outline from the public NSW Spatial Services cadastre, fetched for the home's coordinates (`Site/LotBoundary.swift`; the two service addresses are in `LotBoundary.endpoints`, each tried with a 12 second timeout). The outline is converted to metres around the home (`Core/LotGeometry.swift`), drawn by the same site renderer, and the block is dragged and turned under the house on the line-up step. Any failure shows "Couldn't get the lot boundary. Use satellite or drone instead." and changes nothing. Hidden for addresses outside NSW.
- **Land size and areas table.** Export has a "Land Size : N m² (approx.)" switch (from the lot boundary, or typed) and, when a home has more than one kind of area, an areas table (each level, Garage, Outdoor, Total). Both stack above the internal size in the bottom right; the north symbol, logo, scale bar and plan all keep clear of the stack (`SheetRenderer.sizeStack`).
- **Brands.** Settings → Branding is a list of brands (name, logo, agency name, accent colour, disclaimer), one marked default. The logo, agency name and disclaimer saved before this version become the first brand. Export shows a brand picker once there are two.
- **More formats.** Export shares PDF as before, plus PNG and JPEG at Web (2000 px), A3 print or A4 print (300 dpi), an SVG of the walls and lettering only, and "Share all".
- **Report a problem with this scan.** In a home's menu: shares `summary.txt`, `scan.json` and `project.json`. The video is only added if "Include video" is switched on.

### Plan styles matched to a reference plan

Each brand can carry its own look for 2D colour, 2D black & white and 3D (`BrandTemplate`, saved in `Brand.templates` and copied into each home as `Project.styleOverrides`, so every value is optional and older homes and brands load unchanged).

- **Where.** Before the first scan the app asks once: "Upload my plan style" or "Use the standard style". Afterwards it is under Settings → Branding → Change style, and in each brand's editor.
- **Matching.** Pick a photo, image file or PDF (first page). The image goes to Claude with the built-in key and comes back as JSON; `TemplateParser` (Core, tested) clamps every number and drops anything odd. Without the key the same fields are set by hand. A review screen shows the reference, the sample home drawn in the style, and the fields.
- **What is honoured.** Wall colour and thickness, page and room fills, line and label colours, capitals, weight, size, the size-line format, font, orientation, north style and corner, logo position and size, address top or bottom with alignment, capitals, colour and size, internal size, disclaimer; for 3D wall height, wall colour, a flat floor colour and camera pitch. The boxes Claude reports for the plan, size line, disclaimer and site plan are stored but the sheet keeps its own no-overlap layout for those.
- **Fonts.** `FontLibrary` uses a family iOS already has, otherwise fetches it from Google Fonts (`fonts.googleapis.com/css2` with a plain User-Agent, files from `fonts.gstatic.com` only) into Application Support/Fonts and registers it at launch. If it isn't there: upload a .ttf/.otf (with a licence tick) or use the closest free match. Any failure falls back to the system font.
- **Export.** A home in a brand with a template is drawn in it automatically; Export shows "Template: <brand>" with a switch to turn it off for that home.

## Inspections

The app's second tab. A rental agent films the home for an ingoing or outgoing inspection, and the NSW condition report (Residential Tenancies Regulation 2019, Schedule 2) is laid out ready to check, sign and export.

1. **New inspection.** Ingoing or Outgoing, and the address. An outgoing inspection can start from the ingoing report for the same address: the start-of-tenancy answers and photos are kept and this inspection fills the end-of-tenancy columns.
2. **Video walk-through.** Saved to `Documents/Inspections/<id>/video.mov` with no sound. One cue shows at a time, each for at least three seconds:
   - "Turn on the lights" when the picture is dark.
   - "Clean your lens" when a steady picture is soft and flat.
   - "Walk slowly" and "Hold steady" from the phone's motion and how fast the picture changes.
   - "Open the cupboards and the oven" in a kitchen, "Point at the ceiling and the floor" elsewhere, once per room.
   - "Potential damage detected. Zoom in" only when the analysis server is set up (below).
   The room is worked out from the picture and can be set by hand. **Mark this** keeps a still of anything the agent wants on the report. There is a torch button.
3. **The report.** Every room and item on the form with Clean / Undamaged / Working, comments, the tenant's agreement and comments, start and end columns, the standards, health, smoke alarm, safety, communication and water questions, meter readings, work dates, the landlord's promise, additional comments and four signatures. Rooms and items can be added and renamed. Photos come from the video (a frame picker), the camera, or the analysis. Everything saves as you go to `report.json`.
4. **Export.** A landscape A4 PDF in the Schedule 2 layout, then the photos with their room, item and video time.

### What is and isn't automatic

On its own the phone sorts the video into rooms, gives the filming cues and keeps the marked stills. **It does not fill in the form or detect damage**: every row starts as "not checked". Telling a stain from a shadow needs a vision model, which the phone doesn't have.

With an analysis server set (Settings → Inspections, or "Set up video analysis" on the Inspections tab) the app sends stills to it and fills in the rows it returns, with a photo for each. The standards and safety questions are never filled in automatically. The agent checks every row before signing: photos and video are not a substitute for an accurate written description.

### AI analysis with a built-in Claude API key

The key is built into the app at build time from the EAS secret `BELEEF_LLM_API_KEY` (create it with `eas env:create`, environment `production`, visibility `secret`). The store lane writes it into `Info.plist` as `BeleefAIKey` without logging it; it is never in the repo. There is no key field in Settings. The app calls the Anthropic Messages API itself, with no server in between:

- **Risk.** A key inside an app can be extracted from the ipa. Keep a spend limit on the key and move analysis to the server below before public release. Without the secret the build still works and reports are filled in by hand.
- **What is sent.** After a walk-through, up to 12 stills per room (about 1024 px, JPEG) go to Anthropic with that room's rows from the form. The model answers in JSON: clean / undamaged / working per row, a short comment, and which photo shows it. Rows it can't clearly see are left blank. Nothing is sent without a key. **When a key is set, stills from the video go to Anthropic**; tell the tenant or owner if your agency's policy needs that.
- **Model.** `claude-sonnet-5-5` unless another is typed in the Model field.
- **Live damage cues while filming** (off by default). One small still every 4 seconds goes to `claude-haiku-5-5`; a likely mark or crack shows "Potential damage detected. Zoom in". This uses the key continuously while filming, so it costs more.
- **If it fails** (wrong key, rate limit, no signal) the app says so in plain words, keeps whatever rooms were already filled in, and the rest is filled in by hand.

Order of preference: Claude API key, then the analysis server below, then on-device sorting only.

### One recording for the floor plan and the inspection

Every LiDAR scan now also saves its camera video to the home's folder (`video.mov`, HEVC, about 6 Mbit/s, no sound: roughly 45 MB per minute, so a 10-minute scan is about 450 MB) with `frames.json`, the camera's position on the plan twice a second. The video comes from the scan's own camera frames, so the room capture is not interrupted.

- After a scan is saved the app asks **"Need an inspection report for this home?"** (Ingoing / Outgoing / Not now). The report's rooms come from the plan's rooms, each still is put in the room the camera was standing in, and the analysis runs as above.
- Inspections → New inspection → **Use a previous scan** does the same for any home that has a video.
- **Also make an inspection report** on the scan start screen adds inspection reminders in quiet moments of the scan (open the cupboards, point at the floor and ceiling), a **Mark this** button, and the live damage cue if it is on.
- Photos made this way remember where on the plan they were taken; the photo viewer shows a small plan with a dot.

Scans made before this version have no video. Duplicating a home does not copy its video.

### Walk-through tab and room videos

A condition report has two tabs, **Form** and **Walk-through**. The walk-through plays the inspection's video with bubbles ("pins") on it; each pin belongs to a line of the form.

- **Tap a bubble** to edit its line under the video: Clean / Undamaged / Working, the comment, Request maintenance, Draw on photo (the frame at that moment, marked up with a finger and saved as the item's photo), Remove.
- **Tap the video** to pause and add one: "What is this?" lists that room's items.
- **Room chips** jump to the first moment the camera was in each room.
- Rows the AI flags get a pin at the frame it pointed to (the middle of its box). Every "Mark this" moment becomes a pin waiting to be named.
- **Tracking.** A video recorded during a LiDAR scan saves the camera's full position, direction and lens ten times a second in `frames.json` (`cameras`, `intrinsics`, `floors`; older files still load). A report made from that scan copies it, with the plan's walls, to `Documents/Inspections/<id>/track.json`. A tap is then cast as a ray onto the nearest wall or the floor (or 2 m out if nothing is within 8 m), and the pin is redrawn on every frame from where the camera is. Videos without that record (plain inspection recordings, scans made before this version) show each pin for three seconds either side of its moment, where it was tapped. The maths is in `Core/PinGeometry.swift` and `Core/ReportPins.swift`, with tests.
- **PDF.** The export ends with a "Maintenance requests" page and a "Walk-through pins" appendix: each pin's frame with its bubble, room, item, time and comment.

**Room videos.** In the editor's 3D view and on the 3D screen, tap a room to watch the part of the scan video filmed inside it (visits less than 1.5 s apart are joined; the longest plays first), with Previous room / Next room and Back to plan. A room's panel in the 2D editor has **Watch video** when the home has one. A home scanned without video says "Scan this home again to get room videos".

### Working on the report

- **Type bar.** Along the bottom of the report: "mark kitchen walls damaged", "bathroom clean", "add note to bedroom 2 carpet: stain near door", or "note …" for the additional comments. Rules on the phone go first (`ReportCommandParser` in `Core/ReportExtras.swift`, with typo matching). If they can't place it and the build has the AI key, Claude is asked which row it belongs to; otherwise the app asks which room. Each change shows one line with Undo.
- **Area notes.** On the Walk-through tab, tap the box button, drag over the video and type a label (default "Damaged"). The box shows for a few seconds around its moment, is listed under its room on the form, and is printed on its frame in the PDF.
- **Needs attention.** A switch at the top shows only rows that are damaged, unsure (the analysis marks rows it couldn't see clearly) or blank. **Confirm room** fills the blank answers of every unflagged row in a room.
- **Spoken notes.** The microphone button on the recorder turns on speech-to-text (Apple's Speech framework, on the phone where supported). Each sentence is kept with its time and room. If permission is refused it stays off. Not available when the report is made from a scan.
- **Start against end.** An outgoing report made from an ingoing one shows the ingoing answer beside each row, marks rows that got worse, has a **Changes only** switch, and prints a changes page in the PDF.
- **Reminder.** "Remind me about the next inspection" sets a local notification for 9 am on the chosen day (six months ahead by default).
- **Finalise.** Stamps the report with the date, time and a SHA-256 of its contents, makes it read-only and prints the stamp on every PDF page. **Make a copy to edit** copies the report with its video and photos.

### Inspection analysis server

`web/src/app/api/inspections/analyse/route.ts` in the Next.js app. It needs a vision-capable model: set `BELEEF_LLM_API_KEY`, and `BELEEF_LLM_VISION_MODEL` (or `BELEEF_LLM_MODEL`) and `BELEEF_LLM_BASE_URL` if not the defaults. Without a key it answers 501 and the app falls back to filling in by hand. The key is never in the iPhone app.

The app posts to `{server}/api/inspections/analyse`:

```json
{ "kind": "ingoing", "address": "1 Test St",
  "rooms": [{ "name": "Kitchen", "items": ["oven/griller", "dishwasher"],
              "frames": [{ "index": 12, "time": 24.0, "marked": false, "jpegBase64": "…" }] }] }
```

At most one still every two seconds and 150 in all, each no wider than 768 px. The reply:

```json
{ "findings": [{ "room": "Kitchen", "item": "oven/griller", "clean": false, "undamaged": true, "working": true,
                 "comment": "Grease on oven door glass", "frameIndex": 12, "box": [0.2, 0.3, 0.4, 0.2] }] }
```

`clean`, `undamaged`, `working`, `comment`, `frameIndex` and `box` are optional. `box` is x, y, width, height from 0 to 1. While filming, the app also posts one still every three seconds as `{ "live": true, "room": "Kitchen", "jpegBase64": "…" }` and expects `{ "damage": true, "box": [..] }`.

## TestFlight

Caitlin does not need a Mac. The iPhone app is the native RoomPlan project `ios/BeleefCapture` (bundle ID `com.beleef.floorplans.capture`, on-device name Beleef Capture). It is not a React Native app. `eas build -p ios --profile production` runs `.eas/build/ios-production.yml`, which archives that Xcode project. `eas submit -p ios --profile production` uploads the ipa. The `.p8` is never committed.

Set these in the environment before those commands. Do not put the `.p8` in the repo.

| Name | What it is |
| --- | --- |
| `EXPO_TOKEN` | Expo access token for the account that will own the EAS project `beleef-capture`. |
| `EXPO_ASC_API_KEY_PATH` | Path to the App Store Connect `.p8` on the machine that runs EAS. Alternative: `APP_STORE_CONNECT_KEY_P8_BASE64`, the file as one base64 line. |
| `EXPO_APPLE_TEAM_ID` | The 10-character Team ID from Apple Developer → Membership. This is not the Issuer ID. |

Key ID `XV79F3RL3A` and Issuer ID `fe87372c-4137-4e75-be3b-20b722c465a6` are already in `eas.json`. Optional `BELEEF_UPLOAD_URL` replaces the review-app address baked into the build. Optional `BUILD_NUMBER` overrides the UTC timestamp used as the build number.

The App Store Connect account currently lists Beleef and Snap & Ad. This build uses a different bundle ID, so it needs a new app record named Beleef Capture unless the existing Beleef app already uses `com.beleef.floorplans.capture`. A pending Developer Program License Agreement blocks that creation and the upload until the Account Holder accepts it. An App Manager key can upload a build, but creating the distribution certificate usually requires an Admin key.

`.github/workflows/testflight.yml` is the older match-based path. It still needs `APPLE_TEAM_ID`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_KEY_P8_BASE64`, and `MATCH_PASSWORD`, and an Admin key. Local Xcode signing stays automatic with an empty team.

## Sample data

`samples/cremorne-roomplan.json` is a three-bedroom CapturedStructure in Apple’s export shape. Apple does not publish a full multi-room capture, so this file is synthesized to that schema, with the same noise a scan produces. The public wall fixture covered by the tests is the Stack Overflow RoomPlan wall `1786EBF8-1C92-486A-9B99-D6168FDF6052`. `samples/cremorne-nadir.jpg` is the matching top-down photo.

## Layout

- `processor/` — parse, straighten, label, SVG, glTF, site detection, PNG/PDF
- `web/` — Next.js review app
- `ios/` — SwiftUI RoomPlan capture
- `samples/` — Cremorne capture and nadir photo

### Call agent (demo)

The Inspections tab has a **Call agent** card: choose a contact or dial a number, then a call screen shows the camera, "Connected (demo)" and a timer. Nothing is sent anywhere yet.
Real calling replaces `DemoCallService` behind the `CallService` protocol (`start(number:)`, `end()`) in `Inspections/CallAgent.swift`; set `CallAgent.isDemo` to false when it does.

### Sheet layout

The sheet picks landscape or portrait by itself (Export → Orientation → Auto), whichever draws the plan larger; choosing Landscape or Portrait fixes it. The plan fills its share of the page and the site plan sits beside a tall plan or under a wide one (`SheetFit` in `Core/Geometry.swift`, tested). On the Export preview the plan and the site plan can be dragged, the site plan resized with a slider, and "Reset layout" puts them back; nothing can leave the page or enter the footer. After a scan is completed, short wall stubs that stick out past the rooms and enclose nothing are removed (`Floor.removeStubs`).

## Flow, roles and what was removed (2 Dec 2026)

- **Inspection chosen before the scan.** The filming-permission step has "Also make an inspection report from this scan" (None / Ingoing / Outgoing / Periodic, remembered). The report is made in the background from the scan video and opens after the floor plan is finished. The old question between the scan and the plan is gone.
- **Floorplanner.** Editor "…" → *Scan another room* scans one room and lines it up over the plan (`Core/PlanMerge.swift`, `UI/AddRoomScan.swift`). The wall panel's *This is exact* scales the whole plan from one measured wall. The room panel has one-tap room-type chips.
- **Property manager.** A *Checks* card (smoke alarms, water/electricity/gas meters, each with Not applicable) is required before Finalise. *Hand to tenant to sign* locks the report into a tenant view on this phone. Rows that got worse show the ingoing and outgoing photos side by side, on screen and in the PDF.
- **Tenant.** *Tenant mode* (Settings, or "I'm a tenant" on first run) shows only the inspection. Filming is guided room by room; agents can switch the guide on from the start card.
- **Landlord.** *Landlord summary (PDF)* on a report: what changed since the last report for the address, the checks and the next inspection date.
- **Needs a server, not built.** Sending the tenant or landlord a link: `TenantSignOff.isRemoteAvailable` is false and `TenantSignOff.link` returns nil. No button is shown for it.
- **Removed or hidden.** Settings: Analysis server field and New plans → Template. Brand editor: Accent colour. Export: SVG. Home: "Draw a plan by hand" is under "…". Inspections: Call agent is hidden while `CallAgent.isDemo` is true. Stored values are kept.

## Offline (2 Dec 2026)

Everything is saved on the phone, so no connection is needed to scan, edit, export, film or fill in a report.

- **Offline tag.** `Store/Connectivity.swift` watches the connection (`NWPathMonitor`). Home, editor, Export, Inspections and the report show a strip at the top when offline, or "Weak connection" for a minute after a request times out (`Connectivity.note(error)`). Internet-only actions carry a "Needs internet" caption (`NeedsInternetNote`).
- **Analyse later.** A report whose video could not be read keeps `analysisPending` (the reason) and the stills list in `Inspections/<id>/frames.json`. Its summary card shows the reason and **Analyse now**; pending reports read themselves one at a time when the connection returns while the app is open. Rows already answered or commented on are never changed (`ConditionReport.apply(keepFilled:)`, `ConditionReport.merging`, both tested).
- **Site plan later.** Choosing satellite or the lot boundary offline sets `Project.pendingSite`; the editor shows "Site plan is ready to line up" once online, and the fetch runs when that is tapped.
- **Saved tick.** The editor and the report show "Saved on this phone" after each save, and both save when the app leaves the foreground.
- **Closed mid-scan.** Every 20 seconds, and whenever a stretch ends (pause, background), every room scanned so far is written to `Documents/scan-checkpoint.json`; the scan video is written in 5-second fragments with its camera record saved every 20 seconds. The home screen offers "Recover your last scan".
- **Closed mid-filming.** The inspection video is written in 5-second fragments and the stills list is saved as it grows. On the next launch the report is marked as having its video, ready for Analyse now.
- **Address later.** If the address can't be looked up, the scan's coordinates are kept and the address is filled in when online, only if it is still blank.

## Open plan, sections and built-ins (2 Dec 2026)

- **Dividers.** `Wall.isDivider` is a wall that splits a space into rooms for names and sizes and is never drawn on a sheet, image, 3D model or walk-through (the editor shows it dashed). Room panel → Split room, the "+" row → Divider, or type "split living into kitchen and dining". Deleting one joins the rooms. After a scan, `Floor.tidyOpenPlan()` splits a big kitchen/dining/living space by its fixtures and names a kitchen that is part of another room.
- **Sections.** `Room.isSection` is a hand-drawn box (no walls) for an area that was not scanned: dark grey fill, a name from chips, no size by default, not in Internal Size unless its kind is an indoor room.
- **"+" in the type bar** opens one row under the plan: Wall, Divider, Join walls, Label, Section, Door, Window, Fixture.
- **Built-ins.** Storage the scanner saw is drawn as a light grey box named ROBE, CUPBOARDS, PANTRY or STORE (kitchen joinery has no name); slivers under 30 cm are dropped.
- **Doors.** `Opening.drawnKind`: a hinged door wider than 1.1 m is drawn as a pair, wider than 1.9 m as a sliding door.
- **Report.** A note typed with a bubble open goes on that row; "Working" is only asked of things that work; answers are read from the AI's comment when it left the boxes empty.

### Editing walls and fittings (December 2026)

- **Flow:** Next on the plan pushes Export as a page (back returns to the plan); Export's Next goes straight to the inspection report chosen before the scan (`ReportHandoff`), otherwise Done returns home.
- **Walls:** select a wall and drag it to move it sideways (`Floor.moveWall`), with snapping onto other walls' lines (`wallAlignment`); the wall panel has Move, Line up with… and Straighten; Straighten all is in More (`Floor.straighten`).
- **Fittings:** a selected fixture or built-in has four grips; dragging one stretches that side and snaps to walls and neighbours (`Floor.resizeIcon`, `fillGap`). Something added while its kind is hidden is `pinned` rather than switching the whole kind back on.
- **Also:** scan video with the phone's position on the plan (`ScanVideoScreen`), sections can be hidden (`Room.hidden`), Fixtures/Furniture switches in More and Export, 2D colour fills rooms by kind (`PlanStyle.softFill`), the 3D camera never rolls (`OrbitMath`), and Export's preview stays pinned above the options.


### Whole-house capture and plan accuracy

- **Gaps close squarely or not at all.** `Floor.autoClose` only runs a wall straight on to the wall ahead (3 m), joins two ends on one line (6 m), squares a corner (3 m) or caps a room whose end wall was missed. It never draws a slanted wall between two loose ends; a last straight run-on of up to 12 m is marked as estimated. Ends with nothing in front of them stay open.
- **Before the plan is built** (`Core/ScanCleanup.swift`): walls within 7° of the house's two directions are squared onto them; walls are put on the level whose floor they stand on; a door or window with no wall under it gets its wall back (so a room stops at a glass door); low walls are balustrades and the space they edge is a balcony.
- **A stretch that lost its place** (the camera could not relocalise after a pause) is exported as its own structure under `pieces` in the scan file and fitted back by shared walls (`StretchAligner`). If the fit is weak or ambiguous it is kept as a `LoosePiece` for the user to line up in the editor; it is never laid over the plan.
- **Scan screen:** Pause (always), a heat card at `.serious` and an automatic pause at `.critical`, Upstairs/Downstairs with a level switcher on the map, Outdoor area (walk the edge or tap the corners), a whole-house checklist, and a list of what is missing before Finish. `sessionShouldAttemptRelocalization` returns true so a resumed scan keeps its axes.
- **Stairs** draw on both levels (UP / DN); footage shot while the phone's height is changing is tagged Stairs.
- **Scan record:** `Project.scanDiagnostic` keeps counts of stretches, lost places, heat pauses, walls squared, level moves and each gap closed; "Report a problem" includes it.
- **Editor:** a selected wall is its whole straight run (`Floor.run(of:)`, `moveRun`), glass walls (`Wall.material`), shapes and skylights (icons with `shape.*` symbols), turn handles, voids, "Part of this is outside".
- **Checks off the phone:** `check/mirror.py` (sample: 10 rooms, 144.8 m² against 144.9 m² true, every room within 0.4%) and `check/cleanup_check.py` (square joins, squaring, stretch fitting).

### Inside, outside and glass from the LiDAR mesh

While scanning, `Scan/MeshGridRecorder.swift` reads the ARKit mesh (labelled where the phone supports `meshWithClassification`) into a 10 cm floor-plan grid per level: floor, ceiling above, glass (window/door faces), and how tall things stand. It is saved in the scan file as `beleef.meshGrid`. After the plan is completed, `MeshGridPass` (`Core/MeshGrid.swift`, pure and tested) uses it to: split a room where the ceiling stops and make the outer part a balcony (out of Internal Size), put a glass wall where glass was seen and no wall was, mark walls under 1.3 m as balustrades, and draw a void where an upper floor has no floor. Each result is applied and listed once on the review and in the editor with **Keep / Remove** (`Floor.checks`). Nothing is called outside unless ceilings were captured over at least 40% of that level's floor.
### Yard capture, select-and-type and more than one building

- **Outside is recorded by itself** during a scan (`Scan/OutdoorRecorder.swift`): when there is no ceiling overhead (LiDAR mesh) or the room scanner has gone quiet, the phone's path, a still every 0.5 m or 20°, and nearby fences, walls and ground steps from the mesh are kept in `outdoor/` beside the scan. An "Outside" tag shows, with optional "Mark here" chips.
- **Overhead picture from the walk** (`Site/GroundMosaic.swift`, maths in `Core/GroundProjection.swift`): each still is laid onto the ground plane into `walk.png` at 2.5 cm a pixel, in the plan's axes, within 4 m of the path.
- **The AI reads the picture** (`Site/YardTracer.swift`, `Core/YardParser.swift`) with the built-in key and returns outlines; sizes come from the picture's scale. Offline it waits (`SitePlan.yardPending == "offline"`) and runs when a connection returns. `YardBuilder` (`Store/YardStore.swift`) runs the steps in the background after a scan.
- **Yard shapes** are `SiteFeature`s with a `shape` (rect, ellipse, circle, polygon, line), `frame`, `turn` and `border`; drawing styles are in `Site/SiteShapeDrawing.swift`. `SiteSource.walk` puts the yard on the sheet with no satellite image.
- **Yard screen** (`Site/YardScreen.swift`): layers (shapes, walk picture, satellite or drone, lot), Select (draw around an area; `Core/ShapeRecognizer.swift` makes it a rectangle, circle, oval, outline or line), a type bar ("What goes here?"; `YardWords`, `ShapeCommand`, the AI for unknown words) and one panel per shape. The same Select area is in the editor's "+" (`UI/Editor/AreaSelect.swift`).
- **Buildings:** `Project.separateBuildings()` moves a group of walls standing 3 m or more from the house into its own level with `Floor.building` ("Granny Flat"); the site plan draws every footprint, the sheet gives each its own block, and "Add building" scans one later.
- **Start guide:** the first how-to card is "Start and finish at the front door", with "Don't show this again"; the scan checklist ticks "Back at the front door".

### Commercial premises

A plan is residential unless "Property type: Commercial" is chosen on the step before filming (remembered for the next scan) or in the editor's More menu. A commercial plan gets office room kinds (`CommercialKind` in `Core/Commercial.swift`, each borrowing a residential kind for colour), names from what the scanner saw (boardroom, open plan, office, kitchenette, amenities), office fixtures and columns, and "NLA : N m² (approx.)" on the sheet with a switch to GLA or Internal Size and an optional area schedule. Rooms can be left out of the NLA one by one; lifts, fire stairs, plant, amenities, lobbies and corridors are left out to begin with. The figures are approximate and the default disclaimer says to have them confirmed by a surveyor. Inspections use `Core/CommercialReport.swift`: a commercial condition report, a make-good report (outgoing) or a periodic report, printed without the residential Schedule 2 wording.

### Steps inside a level, larger-home rooms, built-in features

- Floors within about a metre of each other are one level. Each wall keeps the height it stands on (`Wall.baseHeight`), each room gets a `floorOffset` when it sits lower or higher, and `Floor.addLevelSteps()` draws a `steps.level` symbol (1 to 6 treads, about 17 cm a riser) at the doorway between the two heights. The 3D view drops that room's floor. "+" → Fixture → Steps and "add 3 steps to the living room" add them by hand.
- Room chips gain Sauna, Sun Room, Gym, Theatre, Cellar and the rest (`HomeRooms`), each borrowing an existing kind.
- Fixtures gain Zen garden, Indoor garden, Wine wall, Water feature, Built-in bench and Bar; a fireplace prints "FP".

### Scan screen: hold to label, floor tracking, damage Mark

- **Press and hold** on the camera view drops a mark on what was touched (ARKit raycast, or 2 m along the line of sight) and asks "What is this?" (type, say it, or tap a chip). Marks ride in the scan file as `beleef.marks` and become plan items after the scan (`Core/ScanMarks.swift`, `Store/FeatureSpotter.swift`): a library symbol when the label matches one, otherwise a small labelled box.
- **Feature spotting:** after a scan, up to 24 stills from its video go to Claude to find built-in features the room scanner doesn't report. Each is placed by its line of sight and added with a Keep / Remove row. Waits for a connection when offline.
- **Floor tracking** (`Core/FloorTracker.swift`): the floor comes from the phone's height. Under 1.2 m of change stays on the same floor; settling more than 1.2 m from every known floor starts a new one; within 0.6 m of a known floor carries on with it. There are no Upstairs or Downstairs buttons. The pill under the top bar shows the floor and opens the checklist, where a floor can be renamed or merged.
- **Damage Mark (inspections only):** when the live check sees damage it shows a glow over that part of the picture and a card with Dismiss and Mark. Mark records the moment in the video (the still comes from there), takes an optional note, and the report marks that row as damaged.


### Inspection edge cases

- **Damage Mark** keeps its still on the report row with the answer and note (scan and recorder).
- **Rows filled from the video** carry an "AI" tag until confirmed (Confirm, Confirm room, or editing the row). The video never sets "working" unless the comment shows it was seen operating (it becomes "Not tested"), and a "No" with no comment or photo goes back to a question.
- **Rooms** can be marked not applicable (printed N/A, left out of counts), not clearly visible, reordered, or duplicated. **Rows** have Not tested, a fair-wear note on outgoing rows that got worse, a tenant comment, and "Move to…".
- **People:** several tenants, each signing or with a recorded reason (not present / declined); landlord signature; inspected by/on; the form's own 7-day return wording with the date worked out.
- **Also recorded:** keys and remotes, furniture, pets, garden, bins; all in `ConditionReport.edge` (optional, older reports load).
- **Output:** PDF written straight to file with "page x of y", date on every page, signatures last, numbered photo appendix with timestamps, optional face blur (Vision, on device); file name from address, type and date; damage summary as text.
- **List:** search, grouped by address, duplicate; addresses typed differently still pair (a different unit number never does).
- **Undo** for any change on the report (top bar).
- **Second pass** (`Core/ReportMore.swift`, `Inspections/ReportMoreCards.swift`, `Inspections/ClipJoiner.swift`): a note field after Mark in the recorder; "Analysed N of M rooms" with "Analyse the rest" when the 150-still limit applied; rooms too dark for most of their footage marked "could not be seen clearly"; rows move up and down; a No with nothing to back it shows under "needs attention" with its reason; each named tenant signs in turn and can add a photo to a row comment; photos on keys, furniture, pets, garden and bins; meters with "No access" and a reason; a near-match ingoing report is offered once ("same address?") and rooms renamed on the plan pair by position; an ingoing report made elsewhere can be attached (PDF or photos) and is appended as "Ingoing report supplied", with comparison off; periodic reports show last visit's value per row and a "Changed since last visit" filter; "Continue filming" adds a clip to the same video, and filming picks up after a call or lock; rows print "Photos 12–14", photos can carry location (off by default), face blur covers pin, area, comparison and landlord-summary pictures; photos can be drawn on (saved as a copy); commercial reports say Lessee and Lessor.

### Edge cases the app now guards against

- **Model check after every edit** (`Core/PlanIntegrity.swift`): walls with a lost corner or no length, doors wider than their wall, rooms with fewer than three corners and anything with no position are repaired before the plan is saved.
- **Listing areas**: Internal Size leaves out garage, carport, outdoor areas, voids and hidden sections, and counts a stairwell once. Sizes round to 0.1 m and areas to a whole m² in one place (`PlanNumbers`); Export has a Metres / Feet choice.
- **Room numbers** run across every level of a building (one Bed 1).
- **Scanner oddities** (`Core/ScanEdgeCases.swift`): curved walls become short straight walls; a room nothing leads into is offered as Keep / Remove (mirrors and glass can invent rooms); a wide door on a garage is drawn as a dashed line.
- **Capture guards** (`Core/CaptureGuard.swift`): no scan is started with under 1.5 GB free, storage is watched while scanning with a safe pause, and a scan with hardly any walls stays on the scan screen.
- **Sheets**: levels that would be drawn too small flow onto more PDF pages; a long address shrinks to fit; file names are made safe.
- **Files page** (`UI/HomeFiles.swift`): every file kept for a home, each with Share and, for videos and images, Save to Photos.
- **Undo history** is kept while the app is open, so leaving a plan and coming back does not lose it.

## Plan style spec

The standard 2D and 3D looks are taken from the reference listing plans (53 Llewellyn Street, the Spagnolo Place plan and the Isabella Street 3D render). A brand's own template still overrides any of this.

**2D drawing** (`Render/PlanRenderer.swift`, `ReferenceDrawing.swift`, `FixtureDrawing.swift`)
- Walls: solid black. Outside walls 0.25 m, walls between rooms 0.11 m, squared ends, corners closed. Low walls and balustrades a fine line; glass a fine double line.
- Thin lines (doors, windows, fixtures): about 1/10 of an inside wall (0.011–0.012 m at plan scale, never under 0.5 pt). Fixtures `#454545`, door and window lines `#1F1F1F`.
- Windows: the wall is cut to white, with the two frame lines and a glass line. Sliding doors: two offset panels with two small red arrows. Doors: a thin leaf and a thin quarter arc; double doors two arcs.
- Lettering: Helvetica Neue Regular capitals, room name over size, size written `5.2 x 4.8m`. Room names are at least 1.6% of the page's short side; small rooms use the short forms (ROBE, WC, ENS, L'DRY, PTY). Level titles and SITE PLAN are Helvetica Neue Bold 14 pt.
- Direction arrows (stairs, sliding doors): red `#D6211C`.
- Wet areas (bath, ensuite, WC, laundry): tile grid at 0.3 m, `#D6D6D6` hairlines.
- Outdoor fills on every 2D plan, black and white included: deck and alfresco `#E9D5C5`, balcony `#E6E8D8`, patio `#EFEFEB`. Garage white with a top-view car.
- Site plan: lawn `#94CC78`, planting `#70AD5C` with tree circles `#429438`, paving and driveway `#EFEFEB`, deck `#E9D5C5`, pool `#9ED6ED` with a `#4D94B8` edge, the house a white block in a black outline labelled RESIDENCE.

**Sheet** (`Render/SheetRenderer.swift`, `Core/SheetColumns.swift`)
- Levels are set out in columns at one scale: tall levels side by side, short levels stacked in a column, the site plan as the last block.
- Footer on the black and white sheet: north symbol in a circle bottom left, the address in large light type (Helvetica Neue Light 26 pt), a hairline rule, then the disclaimer at 10.5 pt. Internal Size sits right-aligned on the address baseline.

**3D plan** (`Model3D/PlanScene.swift`, `Furniture3D.swift`)
- Camera: orthographic, 62° down from the horizon, square to the page. Walls cut at 1.2 m with black tops (`#0F0F0F`) and white faces (`#F7F7F7`); outside walls 0.25 m, inside walls 0.11 m, as on the 2D plan.
- Floors: warm sand carpet `#F3E0A5` in living areas and bedrooms, blue-green tiles `#9EC7CC` in wet areas and the kitchen, grey pavers on balconies and patios, timber boards on decks, concrete `#B8B8B8` in garages.
- Glass is pale cyan and see-through, doors are thin white leaves standing open, balustrades are slatted rails. One soft sun shadow plus screen-space ambient occlusion; white paper behind.
- Furniture is built in code from soft-edged boxes in greys, whites and timber (beds, sofas, dining sets, vanities, baths, shower screens, robes with a hanging rail, cars). Rooms the scan left empty stay empty unless "Dress empty rooms" is turned on in Export.
- 3D sheet: address top left, logo top right, disclaimer centred along the bottom.

### Levels never overlap

A scan that loses its place on the stairs used to come back with the upper floor drawn over the ground floor. Now each part of a scan is tagged with the floor it was scanned on (`trackedLevel`) and the axes it was scanned in (`axes`); the barometer (`HeightFusion` in `Core/FloorTracker.swift`) carries the floor across a lost place; the room scanner rests while the camera is lost and the user can tap "Continue from here" or use "Finish this floor" / "Start next floor". `Core/LevelSeparation.swift` is the safety net for any scan, old ones included ("Rebuild from the scan"): walls at two angles lying over each other on one level are split into two levels, each squared, and a floor in its own axes is set over the one below by the stairs, the outline or the compass. Outside is only shown with open sky, no new walls and daylight.

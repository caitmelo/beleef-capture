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

## iOS capture app

Open `ios/BeleefCapture.xcodeproj` in Xcode 15 or 16 on a Mac only if you want a local run. The shared scheme is `BeleefCapture`. Bundle id `com.beleef.floorplans.capture`. Deployment target iOS 17. A LiDAR iPhone or iPad is required. `FallbackView` stops phones without LiDAR.

The scan is one continuous `RoomCaptureSession` for the whole home, including stairs and the next level. There is no per-room stop.

1. Home opens with a greeting and Home, Scan, and Account tabs. Scan starts the walk. Account holds the optional upload address.
2. The camera stays clear. A fine white LiDAR wireframe is the scan. A faint blue tint sits on the surfaces in view. There is no strong purple wash, and no object boxes, wall outlines, or grid. The controls are a dark **Scanning...** pill with a red dot, a separate dark circular close button, and a dark purple **Complete scan** pill.
3. The first line is “Move iPhone to start”. After the phone moves, one short tip appears, then coaching stays quiet unless tracking, light, heat, or battery needs it. The screen stays awake. Locking the phone pauses the scan and offers Resume.
4. Complete scan opens a review with a 3D model and a top-down map toggle. **Resume scanning** continues the same walk. **Complete scan** goes to the address.
5. The address screen is a map with a pin, one field filled from GPS, and **Save my scan**. Nothing else sits under the field. The scan is written on this iPhone and does not wait on the network.
6. Save my scan opens the site plan (satellite, a photo or PDF, or skip), then one plan style. Test mode, on by default in this build and switched under Account → Developer, can make Ausrealty, Stone, and Stone 3D together. Submit draws the sheets on the phone, shows Processing, then Ready, and lists the job. Share, PDF, and PNG are on the finished plan.

`Info.plist` key `BeleefUploadURL` is the public HTTPS review app, not `127.0.0.1`. Account can still edit it when the tunnel changes. The same screens are rehearsed in the browser at `/capture`, because this environment cannot launch the iOS simulator.

This environment cannot compile the iOS target. On a Mac:

```bash
xcodebuild -project ios/BeleefCapture.xcodeproj -scheme BeleefCapture -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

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

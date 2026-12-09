# Inspection data schema (`beleef.inspection-export`, version 1)

Beleef Capture exports every finished report as structured JSON next to the interactive web page
(and embedded inside it). This is the data the Beleef app or server will take in to host real
report links, keep each property's history and show landlords what changed during a tenancy.

Source of truth in code:

| What | File |
| --- | --- |
| Export types (`InspectionExport`, `ExportReport`, …) | `ios/BeleefCapture/BeleefCapture/Core/InspectionExport.swift` |
| Property profile (`PropertyRecord`, `TenancyRecord`, `InspectionEntry`) and linking | `Core/PropertyRecord.swift` |
| Change records and the comparison rules | `Core/Comparison.swift` |
| Area and item keys | `Core/ComparisonKeys.swift` (built on `Core/InspectionLayout.swift`) |
| Interactive page and its search index | `Core/ReportWebPage.swift`, `Inspections/ReportWeb.swift` |
| Upload placeholder (`BeleefReportUploadURL`) | `Inspections/ReportWeb.swift` |

## Versioning

* `schema` is always `"beleef.inspection-export"`; `schemaVersion` is an integer (now `1`).
* Adding an optional field does not change the version. Readers must ignore fields they don't know.
* Renaming or removing a field, or changing what a value means, bumps the version.
* Dates are ISO 8601 strings in UTC (`2027-03-14T01:30:00Z`). Ids are upper-case UUID strings unless
  noted.
* Missing optional values are left out of the JSON rather than written as `null`.

## Files

Sharing **Interactive page** writes two files with the same name:

* `<address> - <report title> - <yyyy-MM-dd>.html`: the page. Self-contained: CSS, script and
  photos (JPEG data, at most about 1024 px, made smaller until the page is under 25 MB) are inline.
  It holds three `<script type="application/json">` elements:
  * `#beleef-data`: the full export described below (`<` written as `<`),
  * `#beleef-index`: the search index (`[{id, tab, area, text}]`),
  * `#beleef-photos`: photo id → `data:image/jpeg;base64,…`.
* `<address> - <report title> - <yyyy-MM-dd>.json`: the export alone.

Photos are referred to by `path` (`photos/<reportID>/<fileName>`). The phone keeps them at
`Documents/Inspections/<reportID>/photos/<fileName>`; a server upload will carry them at those
paths. The page itself carries smaller copies only.

## Top level

```json
{
  "schema": "beleef.inspection-export",
  "schemaVersion": 1,
  "exportedAt": "2027-12-01T03:00:00Z",
  "generator": "Beleef Capture (iOS)",
  "property": { … },
  "report": { … },
  "changes": [ … ],
  "photos": [ … ]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `property` | ExportProperty, optional | Left out when the report has no address. |
| `report` | ExportReport | The report being shared. |
| `changes` | [Change] | Changes since the ingoing report, across the report's tenancy (see below). Empty when there is nothing to compare with. |
| `photos` | [ExportPhoto] | Every photo the report and the changes refer to, each once. |

## Property

A property is one home, identified by its normalised address. Every inspection made there belongs
to it, split into tenancies.

| Field | Type | Notes |
| --- | --- | --- |
| `id` | string | `"addr:" + addressKey`. Stable while the address is. |
| `address` | string | As first typed. |
| `addressKey` | string | `ConditionReport.addressKey`: lower case, street types shortened (`street` → `st`), state, postcode and words such as `unit` dropped. `"Unit 3/14 Short Street, Waterloo NSW 2017"` → `"3/14 short st waterloo"`. |
| `beleefPropertyID` | string, optional | Beleef's own id for the property, typed on the Property screen or set by the Beleef app. **The server should match on this first and on `addressKey` second.** |
| `tenancies` | [TenancyRecord] | Oldest first. |
| `inspections` | [ExportInspection] | Every inspection of the property, oldest first. |
| `floorPlanIDs` | [UUID] | Floor plans (scans) of the same address in the Floor plans tab. |

**TenancyRecord**

| Field | Type | Notes |
| --- | --- | --- |
| `id` | UUID | The ingoing report's id, or the first report's when there is no ingoing one. Stable when reports are linked again. |
| `tenants` | [string] | Names. |
| `start`, `end` | string | As written on the reports (`dd/MM/yyyy`). |
| `startDate`, `endDate` | date, optional | When the text could be read. |
| `rent` | string | As written (`"$650 pw"`). |
| `ingoingReportID`, `outgoingReportID` | UUID, optional | An open tenancy has no outgoing report. |
| `editedByHand` | bool, optional | Typed on the phone: kept as typed when reports are linked again. |

How tenancies are formed: inspections are put in date order; an ingoing report starts a tenancy; a
periodic or outgoing report joins the open tenancy (an outgoing report made from an ingoing one
joins that ingoing report's tenancy); an outgoing report closes it. A periodic or outgoing report
with no ingoing report before it starts a tenancy whose start is not on the phone.

**ExportInspection**

| Field | Type | Notes |
| --- | --- | --- |
| `reportID` | UUID | |
| `kind` | `"ingoing"` \| `"periodic"` \| `"outgoing"` | |
| `label` | string | `"Ingoing"`, `"Periodic 1"`, `"Periodic 2"`, `"Outgoing"`. Periodic visits are numbered within their tenancy. |
| `date` | date | When the inspection was made (the report's `createdAt`). |
| `tenancyID` | UUID, optional | |
| `finalised` | bool | Finalised reports are read-only and carry a SHA-256 fingerprint. |

## Report

| Field | Type | Notes |
| --- | --- | --- |
| `id` | UUID | |
| `kind` | string | As above. |
| `label` | string | Its place on the property's timeline (`"Periodic 2"`). |
| `title` | string | `"Ingoing condition report"`, `"Periodic inspection report"`, `"Make-good report"`, … |
| `address` | string | |
| `createdAt` | date | |
| `finalisedAt`, `finalHash` | date, string, optional | `finalHash` is the SHA-256 (hex) of the report when it was finalised. |
| `inspectedBy` | string, optional | |
| `tenants` | [string] | |
| `comparedWith` | UUID, optional | The ingoing report an outgoing one was started from. |
| `areas` | [ExportArea] | Every room of the form, in order (NSW Schedule 2 layout or the layout set before filming). |
| `routineAreas` | [ExportRoutineArea], optional | Periodic reports only: the areas as the routine report prints them. |
| `recommendations` | string, optional | Periodic reports only. |

**ExportArea**

| Field | Type | Notes |
| --- | --- | --- |
| `key` | string | Stable area key (see Keys), unique within the report. |
| `id` | UUID | The room's id in this report (not stable across reports: use `key`). |
| `name` | string | As printed (`"Bedroom 2"`). |
| `notApplicable` | bool | The home has no such room. |
| `items` | [ExportItem] | |
| `photoIDs` | [UUID] | Photos of the room not attached to an item. |

**ExportItem**

| Field | Type | Notes |
| --- | --- | --- |
| `key` | string | Stable item key, unique within the area. |
| `id` | UUID | |
| `name` | string | As printed (`"walls/picture hooks"`). |
| `start` | ExportState, optional | START of tenancy: what an ingoing or periodic inspection recorded (an outgoing report carries the ingoing values here). Left out when blank. |
| `end` | ExportState, optional | END of tenancy: what an outgoing inspection recorded. |
| `notInspected` | bool | Not looked at this time (locked, blocked). |
| `notApplicable` | bool | |
| `photoIDs` | [UUID] | |

**ExportState**: `clean`, `undamaged`, `working`, `tenantAgrees` are each `"unset"`, `"yes"`,
`"no"` or `"notApplicable"`; `comment` and `tenantComment` are strings.

**ExportRoutineArea**: `key` (`"area-exterior"`, `"area-living"`, `"area-kitchen"`,
`"area-bathroom"`, `"area-bedrooms"`, `"area-pool"`, or `"area-<slug>"` for an area the inspector
added), `name`, `note`, `changed` / `needsWork` / `bondClaim` (as ExportState values),
`notApplicable`, `photoIDs`.

## Keys

Areas and items are matched across inspections by key, never by id or exact name.

* **Area key**: the kind of area and its number: `bedroom-1`, `bedroom-2`, `bathroom-1`,
  `kitchen-1`, `lounge-1`, `entranceHall-1`, `exterior-1`; `other-<name>` for an area of no known
  kind (`other-winecellar`). `"Bedroom 2"`, `"Bed 2"` and `"Second bedroom"` are all `bedroom-2`;
  `"Bedroom"`, `"Bedroom 1"` and `"Master bedroom"` are `bedroom-1`. A report built from a layout
  stores the key on the room; older reports get it from the name.
* **Item key**: the reference row's key: `walls`, `floor`, `door`, `windows`, `ceiling`, `lights`,
  `blinds`, `robes`, `toilet`, `toiletRoll`, `benchtops`, `oven`, … `"walls/picture hooks"`,
  `"Walls"` and `"Walls/Tiles"` are all `walls`; `"floor coverings"` is `floor`.
* When two areas of one report would get the same key (`"General"` and `"Security / safety"` are
  both exterior), the later one gets its own name added (`exterior-1-securitysafety`), so keys are
  unique within a report and the same names give the same keys in every report.
* Routine areas use their own `area-…` keys.

## Changes

A change is one item (or, for periodic reports, one area) that differs between two inspections,
with both sides as proof.

```json
{
  "id": "<beforeReportID>><afterReportID>/bedroom-2/walls",
  "areaKey": "bedroom-2", "area": "Bedroom 2",
  "itemKey": "walls", "item": "walls/picture hooks",
  "kind": "newDamage",
  "terms": ["scratch", "hole"],
  "before": { "point": {…}, "area": "Bedroom 2", "item": "walls/picture hooks",
              "clean": "yes", "undamaged": "yes", "working": "unset",
              "comment": "Clean, no damage", "photos": [ReportPhoto], "roomPhotos": false },
  "after":  { … },
  "from": { "reportID": "…", "kind": "periodic", "label": "Periodic 1", "date": "…" },
  "to":   { "reportID": "…", "kind": "periodic", "label": "Periodic 2", "date": "…" },
  "firstSeen": { … },
  "decidedBy": "rules",
  "aiReason": "…"
}
```

| Field | Notes |
| --- | --- |
| `id` | Stable for the same two reports and the same item. AI verdicts are stored against it. |
| `itemKey`, `item` | Left out for a change to a whole area (periodic reports record areas). |
| `kind` | `newDamage` (Undamaged went to No, or the comment names new damage), `notWorking`, `cleaning`, `repaired` (was damaged or dirty, now fine), `notInspected` (recorded before, not this time), `preExisting` (the rules flagged it but the AI judged both photos show the same defect). |
| `terms` | Damage or cleaning words in the later comment that the earlier one didn't have (`scratch`, `dent`, `hole`, `mould`, `stain`, `grease`, …). Negated words ("no marks, scuffs or holes") are not counted. |
| `before`, `after` | ChangeSide: which inspection (`point`), the ticks, the comment and up to four photos. `before` is left out when the earlier report had nothing for the item. `roomPhotos` is true when the item had no photo of its own and the room's photos stand in. Photos are files of `point.reportID`. |
| `from`, `to` | Between which inspections it happened. Usually `before` and `after`. For an outgoing change that a periodic visit saw first, they are that periodic visit and the one before it; for an outgoing change no periodic visit saw, `from` is the last periodic visit. |
| `firstSeen` | The periodic visit's record of it, when one saw it first. |
| `decidedBy` | `"rules"`, or `"ai"` once an AI verdict was applied. |

What is compared with what:

* **Outgoing** against the **ingoing** report of its tenancy, room by room (area key) and item by
  item (item key). Without an ingoing report on the phone, against the outgoing report's own START
  columns.
* **Periodic** against the **inspection before it** (the previous periodic, or the ingoing),
  area by area in the routine layout.
* The report's `changes` are the tenancy's changes up to this report (for an ingoing report: the
  whole tenancy, which is the landlord's "changes since ingoing" view).

## ExportPhoto

| Field | Type | Notes |
| --- | --- | --- |
| `id` | UUID | |
| `reportID` | UUID | The report whose folder holds the file. |
| `fileName` | string | |
| `path` | string | `photos/<reportID>/<fileName>` |
| `takenAt` | date, optional | |
| `caption` | string | |
| `phase` | `"start"` \| `"end"` | Which half of the form it was taken for. |
| `areaKey`, `itemKey` | string, optional | Where it is shown. |
| `label` | string | `"Kitchen · Oven/griller"`, for display. |

## The property file on the phone

`Documents/Properties/properties.json`: `{ "schemaVersion": 1, "properties": [PropertyRecord],
"verdicts": { "<change id>": { "call": "new" | "same" | "unclear", "reason": "…" } } }`. It is
rebuilt from the saved reports each time the Inspections tab opens (which also links reports saved
before profiles existed); typed values and AI verdicts are kept.

## Uploading for a link (not built yet)

There is no Beleef server yet, so the page is shared as a file. The app has a placeholder:
`BeleefReportUploadURL` in Info.plist (empty as shipped). When it is set to an https address,
**Share → Interactive page** first POSTs the JSON export (`Content-Type: application/json`) to it,
and if the answer is `200` with `{"url": "https://…"}`, shares that link instead of the files.
This contract is a proposal for whoever builds the server; it will need at least:

* authentication (an agency token in a header),
* a way to send the photos (for example a follow-up upload per `path`, or pre-signed upload URLs in
  the response),
* hosting the page at a unique, unguessable URL, with the same search and Changes tab,
* matching the property by `beleefPropertyID`, then `addressKey`, and keeping every inspection of
  it so the landlord view can be served from the server.

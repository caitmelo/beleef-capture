#!/usr/bin/env python3
"""Print what is inside a Beleef scan, to see why a plan came out jumbled.

    python3 tools/scan_inspect.py House.beleefscan
    python3 tools/scan_inspect.py scan.json

Reads a .beleefscan (JSON with base64 files) or a bare scan.json. Plain Python 3, no packages.
Shows each stretch and piece with its level, axes and heading, wall counts, wall length and heights,
the capture notes and tracker/thermal events, and flags pieces that are rotated against the main
plan by more than 5 degrees and footprints that lie over each other.
"""
import base64
import json
import math
import sys

ROTATED_DEG = 5.0


def load(path):
    with open(path, "rb") as f:
        root = json.load(f)
    if isinstance(root, dict) and root.get("format") == "beleef-scan":
        files = root.get("files", {})
        print(f"Scan file v{root.get('version')} · app build {root.get('appBuild')} · "
              f"{root.get('deviceModel')} · exported {root.get('exportedAt')}")
        print("Files: " + ", ".join(f"{k} ({len(v) * 3 // 4 // 1024} KB)" for k, v in sorted(files.items())))
        scan = json.loads(base64.b64decode(files["scan.json"])) if "scan.json" in files else None
        project = json.loads(base64.b64decode(files["project.json"])) if "project.json" in files else None
        return scan, project
    if isinstance(root, dict) and "structure" not in root and "walls" in root:
        root = {"structure": root}  # a bare RoomPlan CapturedStructure
    return root, None


def walls_of(structure):
    """(length, height, (x1, z1), (x2, z2), angle_deg, foot_y) for each wall, in the structure's own frame."""
    out = []
    for w in (structure or {}).get("walls", []):
        d = w.get("dimensions") or [0, 0, 0]
        t = w.get("transform") or []
        if len(t) < 16:
            continue
        length, height = float(d[0]), float(d[1])
        cx, cy, cz = t[12], t[13], t[14]
        ax, az = t[0], t[2]
        n = math.hypot(ax, az) or 1.0
        ax, az = ax / n, az / n
        half = length / 2
        a = (cx - ax * half, cz - az * half)
        b = (cx + ax * half, cz + az * half)
        out.append((length, height, a, b, math.degrees(math.atan2(az, ax)), cy - height / 2))
    return out


def dominant_axis(walls):
    """Main wall direction in degrees within 0..90, weighted by length (circular mean of 4θ)."""
    sx = sy = 0.0
    for length, _, _, _, ang, _ in walls:
        r = math.radians(ang) * 4
        sx += math.cos(r) * length
        sy += math.sin(r) * length
    if abs(sx) + abs(sy) < 1e-9:
        return None
    return (math.degrees(math.atan2(sy, sx)) / 4) % 90


def axis_diff(a, b):
    d = abs(a - b) % 90
    return min(d, 90 - d)


def box(walls):
    xs = [p[0] for w in walls for p in (w[2], w[3])]
    zs = [p[1] for w in walls for p in (w[2], w[3])]
    return (min(xs), min(zs), max(xs), max(zs)) if xs else None


def overlap(a, b):
    w = min(a[2], b[2]) - max(a[0], b[0])
    h = min(a[3], b[3]) - max(a[1], b[1])
    return w * h if w > 0 and h > 0 else 0.0


def describe(label, structure, extras=None):
    walls = walls_of(structure)
    axis = dominant_axis(walls)
    total = sum(w[0] for w in walls)
    heights = sorted(round(w[1], 2) for w in walls)
    extras = extras or {}
    bits = [f"{len(walls)} walls", f"{total:.1f} m of wall"]
    if heights:
        bits.append(f"height {heights[0]}–{heights[-1]} m (median {heights[len(heights) // 2]})")
    if axis is not None:
        bits.append(f"axis {axis:.1f}°")
    for key in ("level", "trackedLevel", "axes", "heading", "part"):
        if key in extras:
            bits.append(f"{key} {extras[key]}")
    for key in ("doors", "windows", "openings", "objects", "floors"):
        if structure and structure.get(key):
            bits.append(f"{len(structure[key])} {key}")
    print(f"  {label}: " + " · ".join(str(b) for b in bits))
    return walls, axis


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(1)
    scan, project = load(sys.argv[1])
    if scan is None:
        print("No scan.json in this file.")
        sys.exit(1)
    meta = scan.get("beleef", {})
    print(f"\nCaptured {meta.get('capturedAt')} on {meta.get('deviceModel')} · app build {meta.get('appBuild', '?')}")
    if "cameraFacingHeadingDeg" in meta:
        print(f"Heading of the main axes: {meta['cameraFacingHeadingDeg']:.0f}°")

    print("\nBuilt structures (what the plan is made from):")
    main_walls, main_axis = describe("main", scan.get("structure"))
    groups = [("main", 0, main_walls)]
    flags = []
    for i, piece in enumerate(scan.get("pieces", []) or []):
        walls, axis = describe(f"piece {i + 1}", piece.get("structure"), piece)
        groups.append((f"piece {i + 1}", piece.get("level", 0), walls))
        if axis is not None and main_axis is not None and axis_diff(axis, main_axis) > ROTATED_DEG:
            flags.append(f"piece {i + 1} is rotated {axis_diff(axis, main_axis):.1f}° against the main plan")

    raw = meta.get("rawStretches") or []
    if raw:
        print(f"\nRaw RoomPlan stretches ({len(raw)}):")
        for i, item in enumerate(raw):
            describe(f"stretch {i + 1}", item.get("room"), item)
    else:
        print("\nNo raw stretches (scan made before they were saved).")

    # Footprints at the same level that lie over each other. Pieces are in their own axes, so an
    # overlap here means they were drawn in the same place before fitting.
    for i in range(len(groups)):
        for j in range(i + 1, len(groups)):
            a, b = groups[i], groups[j]
            if a[1] != b[1] or not a[2] or not b[2]:
                continue
            ba, bb = box(a[2]), box(b[2])
            o = overlap(ba, bb)
            small = min((ba[2] - ba[0]) * (ba[3] - ba[1]), (bb[2] - bb[0]) * (bb[3] - bb[1])) or 1
            if o > 0.25 * small:
                flags.append(f"{a[0]} and {b[0]} overlap {o:.1f} m² ({o / small:.0%} of the smaller) on level {a[1]}")

    print("\nCapture notes:")
    for key in sorted(meta):
        if key in ("rawStretches",):
            continue
        value = meta[key]
        if isinstance(value, list):
            print(f"  {key}: {len(value)} entries")
            if key in ("thermalLog", "trackerLog", "events"):
                for e in value:
                    print(f"    {e}")
        elif isinstance(value, dict):
            print(f"  {key}: {', '.join(sorted(value))[:120]}")
        else:
            print(f"  {key}: {value}")

    if project:
        diag = project.get("scanDiagnostic")
        if diag:
            print("\nScan diagnostic:")
            for key in sorted(diag):
                print(f"  {key}: {diag[key]}")
        print(f"\nHome: {project.get('addressLine1', '')} · made with build {project.get('madeWithBuild', 'unknown')}")

    print("\nFlags:" if flags else "\nFlags: none")
    for f in flags:
        print(f"  ! {f}")


if __name__ == "__main__":
    main()

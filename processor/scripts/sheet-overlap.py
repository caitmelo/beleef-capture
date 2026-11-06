"""Flag text/box collisions on the Ausrealty and Stone listing SVGs.

Coordinates are millimetres in the 420×297 viewBox. A hit is a real overlap
deeper than 0.15 mm, a room label within 1.5 mm of a wall, or a floor-plan
shape within 4 mm of the site caption. Room labels are also tested against
every other room's label.
"""

from __future__ import annotations

import math
import re
import sys
from pathlib import Path

PAGE = (420.0, 297.0)
MARGIN = 8.0
MIN_OVERLAP = 0.15
WALL_CLEAR = 1.5
CAPTION_GAP = 4.0

TEXT_RE = re.compile(r"<text\b([^>]*)>(.*?)</text>", re.S)
ATTR_RE = re.compile(r'([\w:-]+)="([^"]*)"')
POLY_RE = re.compile(r"<polygon\b([^>]*)/?>")
LINE_RE = re.compile(r"<polyline\b([^>]*)/?>")
RECT_RE = re.compile(r"<rect\b([^>]*?)/>")
GROUP_RE = re.compile(r'<g\b([^>]*data-kind="floorplan"[^>]*)>(.*?)</g>', re.S)
NORTH_RE = re.compile(r'<g\b([^>]*data-kind="north"[^>]*)>')


def attrs(raw: str) -> dict[str, str]:
    return {key: value for key, value in ATTR_RE.findall(raw)}


def num(raw: str, key: str, default: float = 0.0) -> float:
    value = attrs(raw).get(key)
    return float(value) if value else default


def text_box(raw: str, body: str) -> tuple[float, float, float, float, str, str, str]:
    meta = attrs(raw)
    text = re.sub(r"<[^>]+>", "", body)
    text = text.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
    kind = meta.get("data-kind", "text")
    room = meta.get("data-room", "")
    boxed = meta.get("data-box")
    if boxed:
        left, top, width, depth = (float(v) for v in boxed.split(","))
        return (left, top, width, depth, kind, text.strip(), room)
    size = float(meta.get("font-size", "3"))
    x = float(meta["x"])
    y = float(meta["y"])
    anchor = meta.get("text-anchor", "start")
    width = max(1.2, len(text) * size * (0.62 if meta.get("font-weight", "400") not in ("400", "normal") else 0.56))
    if "letter-spacing" in meta:
        width += float(meta["letter-spacing"]) * max(0, len(text) - 1)
    cap = size * 0.74
    depth = cap + size * 0.22
    if anchor == "middle":
        left = x - width / 2
    elif anchor == "end":
        left = x - width
    else:
        left = x
    top = y - cap
    corners = [(left, top), (left + width, top), (left + width, top + depth), (left, top + depth)]
    transform = meta.get("transform", "")
    rotated = re.search(r"rotate\(([-\d.]+) ([-\d.]+) ([-\d.]+)\)", transform)
    if rotated:
        angle = float(rotated.group(1)) * math.pi / 180
        cx, cy = float(rotated.group(2)), float(rotated.group(3))
        turned = []
        for px, py in corners:
            dx, dy = px - cx, py - cy
            turned.append((cx + dx * math.cos(angle) - dy * math.sin(angle), cy + dx * math.sin(angle) + dy * math.cos(angle)))
        xs = [p[0] for p in turned]
        ys = [p[1] for p in turned]
        left, top = min(xs), min(ys)
        width, depth = max(xs) - left, max(ys) - top
    return (left, top, width, depth, kind, text.strip(), room)


def intersects(a: tuple[float, float, float, float], b: tuple[float, float, float, float], gap: float = 0.0) -> float:
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    overlap_x = min(ax + aw, bx + bw) - max(ax, bx)
    overlap_y = min(ay + ah, by + bh) - max(ay, by)
    if overlap_x > gap and overlap_y > gap:
        return min(overlap_x, overlap_y)
    return 0.0


def polygon_points(raw: str) -> list[tuple[float, float]]:
    points = attrs(raw).get("points")
    if not points:
        return []
    coords = [float(v) for v in re.split(r"[,\s]+", points.strip()) if v]
    return list(zip(coords[0::2], coords[1::2]))


def point_in_poly(x: float, y: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    j = len(poly) - 1
    for i, (xi, yi) in enumerate(poly):
        xj, yj = poly[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi or 1e-9) + xi:
            inside = not inside
        j = i
    return inside


def segments_cross(a: tuple[float, float], b: tuple[float, float], c: tuple[float, float], d: tuple[float, float]) -> bool:
    def cross(p: tuple[float, float], q: tuple[float, float], r: tuple[float, float]) -> float:
        return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])

    c1, c2 = cross(a, b, c), cross(a, b, d)
    c3, c4 = cross(c, d, a), cross(c, d, b)
    return c1 * c2 < 0 and c3 * c4 < 0


def rect_corners(rect: tuple[float, float, float, float]) -> list[tuple[float, float]]:
    x, y, w, h = rect
    return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]


def rect_hits_poly(rect: tuple[float, float, float, float], poly: list[tuple[float, float]]) -> bool:
    if len(poly) < 3:
        return False
    x, y, w, h = rect
    if any(point_in_poly(px, py, poly) for px, py in rect_corners(rect)):
        return True
    if any(x <= px <= x + w and y <= py <= y + h for px, py in poly):
        return True
    corners = rect_corners(rect)
    rect_edges = list(zip(corners, corners[1:] + corners[:1]))
    poly_edges = list(zip(poly, poly[1:] + poly[:1]))
    return any(segments_cross(a, b, c, d) for a, b in poly_edges for c, d in rect_edges)


def point_seg_distance(p: tuple[float, float], a: tuple[float, float], b: tuple[float, float]) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = dx * dx + dy * dy
    if length < 1e-12:
        return math.hypot(p[0] - a[0], p[1] - a[1])
    t = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length))
    return math.hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dy))


def wall_clearance(rect: tuple[float, float, float, float], poly: list[tuple[float, float]]) -> float:
    if rect_hits_poly(rect, poly):
        return 0.0
    corners = rect_corners(rect)
    edges = list(zip(poly, poly[1:] + poly[:1]))
    gap = min(point_seg_distance(corner, a, b) for corner in corners for a, b in edges)
    x, y, w, h = rect
    for px, py in poly:
        dx = 0.0 if x <= px <= x + w else min(abs(px - x), abs(px - (x + w)))
        dy = 0.0 if y <= py <= y + h else min(abs(py - y), abs(py - (y + h)))
        if dx == 0.0 and dy == 0.0:
            return 0.0
        gap = min(gap, dx if dy == 0 else dy if dx == 0 else math.hypot(dx, dy))
    return gap


def polygon_box(raw: str) -> tuple[float, float, float, float] | None:
    points = attrs(raw).get("points")
    if not points:
        return None
    coords = [float(v) for v in re.split(r"[,\s]+", points.strip()) if v]
    xs = coords[0::2]
    ys = coords[1::2]
    if not xs:
        return None
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    return (min_x, min_y, max_x - min_x, max_y - min_y)


def check(path: Path) -> list[str]:
    svg = path.read_text()
    hits: list[str] = []
    texts = [text_box(raw, body) for raw, body in TEXT_RE.findall(svg)]
    for index, box in enumerate(texts):
        left, top, width, height, _kind, label, room = box
        if left < MARGIN - 0.4 or top < MARGIN - 0.4 or left + width > PAGE[0] - MARGIN + 0.4 or top + height > PAGE[1] - MARGIN + 0.4:
            hits.append(f"margin {label!r} at ({left:.1f},{top:.1f}) {width:.1f}x{height:.1f}")
        for other in texts[index + 1 :]:
            if room and room == other[6]:
                continue
            if other[5] == label and abs(other[0] - left) < 0.2:
                continue
            depth = intersects(box[:4], other[:4], MIN_OVERLAP)
            if depth:
                hits.append(f"text {label!r} overlaps {other[5]!r} by {depth:.2f}mm")

    norths = []
    for raw in NORTH_RE.findall(svg):
        box = attrs(raw).get("data-box")
        if not box:
            continue
        x, y, w, h = (float(v) for v in box.split(","))
        norths.append((x, y, w, h))
    for north in norths:
        for left, top, width, height, _kind, label, _room in texts:
            if label == "N":
                continue
            depth = intersects((left, top, width, height), north, 0.8)
            if depth:
                hits.append(f"north overlaps {label!r} by {depth:.2f}mm")

    labels = [item for item in texts if item[4] == "label"]
    obstacles = []
    for raw in RECT_RE.findall(svg):
        meta = attrs(raw)
        if meta.get("data-kind") not in ("obstacle", "fixture"):
            continue
        obstacles.append((float(meta["x"]), float(meta["y"]), float(meta["width"]), float(meta["height"]), meta.get("data-kind", "box")))
    for left, top, width, height, _kind, label, _room in labels:
        for ox, oy, ow, oh, kind in obstacles:
            depth = intersects((left, top, width, height), (ox, oy, ow, oh), MIN_OVERLAP)
            if depth:
                hits.append(f"label {label!r} overlaps {kind} by {depth:.2f}mm")
                break

    walls: list[list[tuple[float, float]]] = []
    for raw in POLY_RE.findall(svg) + LINE_RE.findall(svg):
        if attrs(raw).get("data-kind") != "wall":
            continue
        poly = polygon_points(raw)
        if len(poly) >= 2:
            walls.append(poly)
    seen_wall: set[str] = set()
    for left, top, width, height, _kind, label, room in labels:
        gap = min((wall_clearance((left, top, width, height), poly) for poly in walls), default=99.0)
        if gap < WALL_CLEAR - 0.05:
            key = f"{room}:{label}"
            if key not in seen_wall:
                seen_wall.add(key)
                hits.append(f"label {label!r} is {gap:.2f}mm from a wall (need {WALL_CLEAR:.1f}mm)")

    captions = [item for item in texts if item[4] == "caption" and "SITE PLAN" in item[5]]
    plans = []
    for _raw, body in GROUP_RE.findall(svg):
        for poly in POLY_RE.findall(body):
            box = polygon_box(poly)
            if box and box[2] > 2 and box[3] > 2:
                plans.append(box)
    for caption in captions:
        for plan in plans:
            gap_y = plan[1] - (caption[1] + caption[3])
            horizontal = intersects((caption[0], 0, caption[2], 1), (plan[0], 0, plan[2], 1), 0)
            if horizontal and gap_y < CAPTION_GAP:
                hits.append(
                    f"caption {caption[5]!r} is {gap_y:.2f}mm from a plan shape (need {CAPTION_GAP:.0f}mm)"
                )
                break
    return hits


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "../out/dot3d-house")
    failed = False
    for name in ("ausrealty.svg", "stone2d.svg"):
        path = root / name
        hits = check(path)
        print(f"{name}: {len(hits)} collision(s)")
        for hit in hits:
            print(f"  - {hit}")
        failed = failed or bool(hits)
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())

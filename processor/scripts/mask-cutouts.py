"""Turn chroma-key furniture photos into trimmed transparent PNGs."""

from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

SRC = Path("/opt/cursor/artifacts/assets")
OUT = Path("/workspace/processor/assets/cutouts")

# name, source file, keep interior greens (plants), apply warm grade
JOBS = [
    ("sofa", "sofa.jpg", False, True),
    ("armchair", "armchair.jpg", False, True),
    ("bed", "bed.jpg", False, True),
    ("dining-table", "dining-table.jpg", False, True),
    ("dining-chair", "dining-chair-photo.jpg", False, True),
    ("coffee-table", "coffee-table.jpg", False, True),
    ("nightstand", "nightstand.jpg", False, True),
    ("rug-living", "rug-living.jpg", False, True),
    ("rug-dining", "rug-dining.jpg", False, True),
    ("rug-bed", "rug-bed.jpg", False, True),
    ("plant", "plant.jpg", True, True),
    ("toilet", "toilet.jpg", False, False),
    ("vanity", "vanity.jpg", False, False),
    ("bath", "bath.jpg", False, False),
    ("cooktop", "cooktop.jpg", False, False),
    ("sink", "sink.jpg", False, False),
]


def is_screen(rgb: np.ndarray) -> np.ndarray:
    r = rgb[:, :, 0]
    g = rgb[:, :, 1]
    b = rgb[:, :, 2]
    bright = (g > 145) & (r < 110) & (b < 140) & (g > r + 80) & (g > b + 40)
    # Some shots use a darker chroma green.
    dark = (g > 95) & (r < 45) & (b < 45) & (g > r + 70)
    return bright | dark


def flood_from_edges(screen: np.ndarray) -> np.ndarray:
    h, w = screen.shape
    seen = np.zeros((h, w), np.bool_)
    stack = []
    for x in range(w):
        stack.append((x, 0))
        stack.append((x, h - 1))
    for y in range(h):
        stack.append((0, y))
        stack.append((w - 1, y))
    kill = np.zeros((h, w), np.bool_)
    while stack:
        x, y = stack.pop()
        if x < 0 or y < 0 or x >= w or y >= h or seen[y, x]:
            continue
        seen[y, x] = True
        if not screen[y, x]:
            continue
        kill[y, x] = True
        stack.append((x + 1, y))
        stack.append((x - 1, y))
        stack.append((x, y + 1))
        stack.append((x, y - 1))
    return kill


def grade(rgb: np.ndarray) -> np.ndarray:
    x = rgb.astype(np.float32)
    x = x * 0.94 + 8.0
    x[:, :, 0] = np.clip(x[:, :, 0] * 1.045, 0, 255)
    x[:, :, 1] = np.clip(x[:, :, 1] * 1.01, 0, 255)
    x[:, :, 2] = np.clip(x[:, :, 2] * 0.94, 0, 255)
    return x


def cut(name: str, src: Path, protect: bool, warm: bool) -> None:
    rgb = np.asarray(Image.open(src).convert("RGB"))
    screen = is_screen(rgb)
    kill = flood_from_edges(screen) if protect else screen
    alpha = np.where(kill, 0, 255).astype(np.uint8)
    # Feather the matte without bringing the green screen back.
    soft = Image.fromarray(alpha, "L").filter(ImageFilter.GaussianBlur(0.8))
    alpha = np.asarray(soft)
    alpha = np.where(kill, np.minimum(alpha, 18), alpha)
    pixels = rgb.astype(np.float32)
    if warm:
        pixels = grade(pixels)
    # Pull green spill off the fringe.
    spill = alpha < 250
    g = pixels[:, :, 1]
    cap = np.maximum(pixels[:, :, 0], pixels[:, :, 2]) + 6
    pixels[:, :, 1] = np.where(spill, np.minimum(g, cap), g)
    rgba = np.dstack([np.clip(pixels, 0, 255).astype(np.uint8), alpha])
    image = Image.fromarray(rgba, "RGBA")
    box = image.getchannel("A").point(lambda p: 255 if p > 12 else 0).getbbox()
    if box:
        image = image.crop(box)
    # Keep the plan textures sharp but not huge.
    limit = 1400
    if max(image.size) > limit:
        image.thumbnail((limit, limit), Image.Resampling.LANCZOS)
    dest = OUT / f"{name}.png"
    image.save(dest, "PNG", optimize=True)
    print(name, image.size, dest.stat().st_size)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, filename, protect, warm in JOBS:
        cut(name, SRC / filename, protect, warm)


if __name__ == "__main__":
    main()

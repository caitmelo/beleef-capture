"""Place each reference sheet beside the plan rendered on the phone."""

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

pairs = [
    ("ausrealty-apex-avenue.jpg", "ausrealty.png", "Ausrealty 2D — Apex Avenue reference | this phone"),
    ("ausrealty-akkoomie-street.jpg", "ausrealty.png", "Ausrealty 2D — Akkoomie Street reference | this phone"),
    ("stone-2d-5b-reservoir-road-ourimbah.jpg", "stone2d.png", "Stone 2D — Reservoir Road reference | this phone"),
    ("stone-3d-isabella-street.jpg", "stone3d.png", "Stone 3D — Isabella Street reference | this phone"),
]


def fit(image: Image.Image, height: int) -> Image.Image:
    scale = height / image.height
    return image.resize((max(1, int(image.width * scale)), height), Image.Resampling.LANCZOS)


def main() -> None:
    references = Path(sys.argv[1])
    out = Path(sys.argv[2])
    font = ImageFont.load_default()
    for reference_name, render_name, title in pairs:
        reference_path = references / reference_name
        render_path = out / render_name
        if not reference_path.exists() or not render_path.exists():
            print(f"skip {title}")
            continue
        reference = Image.open(reference_path).convert("RGB")
        rendered = Image.open(render_path).convert("RGB")
        height = 900
        left = fit(reference, height)
        right = fit(rendered, height)
        gap = 24
        header = 36
        canvas = Image.new("RGB", (left.width + right.width + gap, height + header), "white")
        canvas.paste(left, (0, header))
        canvas.paste(right, (left.width + gap, header))
        ImageDraw.Draw(canvas).text((8, 8), title, fill=(20, 20, 20), font=font)
        destination = out / f"side-by-side-{reference_path.stem}.png"
        canvas.save(destination)
        print(destination.name, canvas.size)


if __name__ == "__main__":
    main()

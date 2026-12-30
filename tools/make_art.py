#!/usr/bin/env python3
"""Make the watch's exercise drawings, art/png/<drawing>-<pose>.png, from the sources named in watch/drawings.json.

`mise run art` runs it with Pillow. The outputs are committed: the watch build and the tests need neither Pillow
nor the network. See art/README.md for the sources, their licence and what is changed.
"""
import json
import subprocess
from pathlib import Path

from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
TABLE = ROOT / "watch" / "drawings.json"
ART = ROOT / "art"
CACHE = ROOT / "build" / "art-sources"
SOURCES = {
    "workout-guide": ("https://github.com/bryllim/workout-guide", "aac599224bb9780305239607ef98540b7e0ce389"),
    "open-exercise-art": ("https://github.com/AlexMollard/Open-Exercise-Art", "8d996e27802000873ac6d51f052a6e68a3033e5e"),
}
# The room left between the name and the reps on the round 454 px screen, within the 300x240 the plan allows.
MAX_W, MAX_H = 300, 200
# The sets draw at different sizes and weights; after scaling, every line is brought to this width in pixels.
STROKE = 2.0
# Work at this multiple of the output size, so that a line can be thickened or thinned by less than a pixel.
SCALE = 4
GREYS = 16


def checkout(name):
    url, commit = SOURCES[name]
    path = CACHE / name
    git = ["git", "-C", str(path)]
    if not (path / ".git").exists():
        subprocess.run(["git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", url, str(path)], check=True)
    subprocess.run(git + ["checkout", "--quiet", commit], check=True)
    return path


def pose_files(source, drawing):
    if source == "own":
        return sorted((ART / "own").glob(f"{drawing}-[0-9].png"))
    if source == "workout-guide":
        return sorted((checkout(source) / "packages/workout-guide/assets" / drawing).glob("frame-*.png"))
    return [checkout(source) / "png" / f"{drawing}.png"]


def lines(path):
    """The drawing as white lines on black: the sets store them in the alpha channel, ours as grey levels."""
    im = Image.open(path)
    return im.copy() if im.mode == "L" else im.convert("RGBA").getchannel("A")


def stroke_width(mask):
    """Mean line width of a black and white image: a long stroke has area = width x length, and twice that
    length of outline."""
    area = mask.histogram()[255]
    inner = mask.filter(ImageFilter.MinFilter(3)).histogram()[255]
    return 2 * area / (area - inner) if area > inner else 0


def even_stroke(im):
    mask = im.point(lambda v: 255 if v >= 100 else 0)
    grow = round((STROKE * SCALE - stroke_width(mask)) / 2)
    if grow == 0:
        return im
    pick = ImageFilter.MaxFilter if grow > 0 else ImageFilter.MinFilter
    return im.filter(pick(2 * abs(grow) + 1))


def render(files):
    poses = [lines(f) for f in files]
    # One crop for all poses, so that the figure does not jump from one to the next.
    boxes = [p.point(lambda v: 255 if v > 40 else 0).getbbox() for p in poses]
    box = (min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes))
    margin = 3
    w, h = box[2] - box[0], box[3] - box[1]
    k = min((MAX_W - 2 * margin) / w, (MAX_H - 2 * margin) / h)
    size = (round(w * k) + 2 * margin, round(h * k) + 2 * margin)
    out = []
    for pose in poses:
        big = Image.new("L", (size[0] * SCALE, size[1] * SCALE), 0)
        big.paste(pose.crop(box).resize((round(w * k * SCALE), round(h * k * SCALE)), Image.LANCZOS),
                  (margin * SCALE, margin * SCALE))
        small = even_stroke(big).resize(size, Image.BOX)
        grey = small.point(lambda v: round(v * (GREYS - 1) / 255))
        grey.putpalette([c for i in range(GREYS) for c in [i * 255 // (GREYS - 1)] * 3])
        out.append(grey)
    return out


def main():
    table = json.loads(TABLE.read_text())
    out = ART / "png"
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.png"):
        old.unlink()
    for source, drawing in sorted({tuple(v.split("/")) for v in table["exercises"].values()}):
        files = pose_files(source, drawing)
        if not files or not all(f.exists() for f in files):
            raise SystemExit(f"error: no drawing {source}/{drawing}")
        for n, im in enumerate(render(files), 1):
            im.save(out / f"{drawing}-{n}.png", bits=4, optimize=True)
    print(f"{len(list(out.glob('*.png')))} images in {out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()

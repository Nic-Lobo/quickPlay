#!/usr/bin/env python3
"""
Creates a uniform 1280x960 game view from images with the same name
in snaps/, boxes/ and carts/.

Version: 2026-12-12-box-rotate-setting

Landscape boxes are rotated 90° counter-clockwise when the view is made
(BOX_ROTATE = True; the original file in boxes/ stays unchanged). With CART_ROTATE = True
the same is done for landscape cartridges.

With BOX_TYPE = "cd" CD covers are not rotated; spines scanned along on the
left/right are detected and cut off automatically. Portrait CD covers
(e.g. US) are shown in the regular layout.

Small screenshots are enlarged pixel-sharp (nearest neighbour by an integer
factor, then a minimal adjustment to the target size).
KEEP_ASPECT_RATIO (in the basic settings at the top) chooses whether the
screenshot is stretched or inserted in its original aspect ratio.

Box and cartridge are both optional: if only one of them exists, the view
is created anyway. If both are missing, only the screenshot is copied.
Existing files in mix3images/ are always overwritten.

Usage:
    python miximages.py
    python miximages.py "D:\\Emulation\\ColecoVision"
    python miximages.py "/home/user/games"

Without a parameter the folder of this script is used.

Requires:
    pip install Pillow
"""

from pathlib import Path
import argparse
import math
import sys
from typing import Optional

from PIL import Image, ImageDraw, ImageFilter, ImageOps


# ------------------------------------------------------------
# Basic settings
# ------------------------------------------------------------

# Keep the aspect ratio of the screenshot?
#   True  = do not stretch, the screenshot is centred, borders in the frame colour
#   False = the screenshot is stretched to the full screen area
KEEP_ASPECT_RATIO = False

# Kind of cases in boxes/
#   "cart" = cartridge boxes: landscape images are rotated 90°
#            counter-clockwise, portrait box area
#   "cd"   = CD covers: never rotate.
#            Landscape: cut off scanned spines left/right automatically,
#            wider box area, the cartridge/disc moves to the right
#            Portrait (e.g. US covers): regular layout as for "cart"
BOX_TYPE = "cart"

# Rotate landscape boxes? (only with BOX_TYPE = "cart"; CD covers are never rotated)
#   True  = landscape box images are rotated 90° counter-clockwise
#   False = boxes are used as they are
BOX_ROTATE = True

# Rotate cartridges?
#   True  = landscape cartridge images are rotated 90° counter-clockwise
#           (like the boxes; the original file in carts/ stays unchanged)
#   False = cartridges are used as they are
CART_ROTATE = False

CANVAS_SIZE = (1280, 960)
BACKGROUND = (0, 0, 0, 0)

# Screenshot frame (only the outer coloured frame, no grey inner frame)
FRAME_OUTER = (138, 0, 1280, 842)
SCREEN_AREA = (151, 13, 1267, 829)  # the screenshot goes right up to the outer frame

# Box and cartridge - each aligned at the bottom and centred in its area
# BOX_TYPE = "cart" (and portrait CD covers):
BOX_AREA  = (0,   390, 353, 918)   # bottom aligned with the CD cover
CART_AREA = (280, 625, 532, 954)   # bottom aligned with the disc (6 px room for the shadow)
# BOX_TYPE = "cd", landscape covers:
# CD_BOX_AREA  = (0,   560, 405, 918) - if the CD is larger
CD_BOX_AREA  = (0,   352, 294, 918)
CD_CART_AREA = (249, 626, 500, 954)

# Display of landscape CD covers (after removing the spines)
#   True  = keep the aspect ratio of the cover
#   False = squeeze the cover to CD_DISPLAY_RATIO (e.g. 1.0 = square)
CD_KEEP_ASPECT_RATIO = False
CD_DISPLAY_RATIO     = 1.0    # width/height, only used with CD_KEEP_ASPECT_RATIO = False

# Spine detection (only with BOX_TYPE = "cd")
# CD_COVER_RATIO is the real format of the scan without spines and is only
# used for the detection - do NOT change it to make covers smaller (use CD_DISPLAY_RATIO).
CD_COVER_RATIO        = 1.18  # aspect ratio of a cover without spines (width/height)
SPINE_RATIO_TOLERANCE = 0.04  # ±4 %: images up to 1.18 × 1.04 count as "without spine"
SPINE_SEARCH_WIDTH    = 0.12  # search in the outer 12 % left and right
SPINE_EDGE_MIN        = 40    # brightness step that counts as an edge (0-255)
SPINE_LINE_MIN        = 0.55  # the edge must run through at least 55 % of the image height

FRAME_RADIUS = 12

# Shadow
SHADOW_OFFSET = (6, 6)    # shadow offset: 6 px to the right, 6 px down
SHADOW_BLUR = 5           # fixed blur -> short but diffuse shadow
SHADOW_OPACITY = 120

IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}


# ------------------------------------------------------------
# Finding and preparing images
# ------------------------------------------------------------

def image_index(folder: Path) -> dict:
    result = {}
    if not folder.is_dir():
        return result
    for path in sorted(folder.iterdir(), key=lambda p: p.name.lower()):
        if path.is_file() and path.suffix.lower() in IMAGE_EXTENSIONS:
            result.setdefault(path.stem.casefold(), path)
    return result


def load_image(path: Path) -> Image.Image:
    with Image.open(path) as source:
        return ImageOps.exif_transpose(source).convert("RGBA")


def crop_spines(image: Image.Image) -> Image.Image:
    """Cut off spines scanned along on the left/right of a CD cover.

    Method:
      1. If the image is not clearly wider than a normal cover
         (CD_COVER_RATIO), there are no spines -> leave it unchanged.
         So covers with e.g. a "MEGA-CD" stripe in the design stay whole.
      2. Search the outer border strips for all vertical lines
         (a hard edge over most of the image height). These are
         possible cut positions - spine edges, but maybe also frames
         in the cover picture.
      3. Choose the combination of left and right cut whose result is
         closest to the cover aspect ratio. A frame in the picture would
         remove too much and therefore loses against the real spine edge.
      4. If no combination fits well enough, the image stays unchanged.
    """
    gray = image.convert("L")
    w, h = gray.size
    if w < 20 or h < 20:
        return image

    target = CD_COVER_RATIO
    tolerance = target * SPINE_RATIO_TOLERANCE
    if w / h <= target + tolerance:
        return image

    data = gray.tobytes()
    zone = max(4, int(w * SPINE_SEARCH_WIDTH))
    rows = range(0, h, 2)  # every 2nd line is enough

    def line_strength(x: int) -> float:
        # edge between column x and x+1, measured over 3 px
        # (scanned edges are often 1-2 px soft)
        hits = 0
        for y in rows:
            i = y * w + x
            if abs(data[i + 2] - data[i - 1]) > SPINE_EDGE_MIN:
                hits += 1
        return hits / len(rows)

    lefts = [0] + [x + 2 for x in range(1, zone)
                   if line_strength(x) >= SPINE_LINE_MIN]
    rights = [w] + [x for x in range(w - zone, w - 3)
                    if line_strength(x) >= SPINE_LINE_MIN]

    best = None
    for left in lefts:
        for right in rights:
            ratio = (right - left) / h
            diff = abs(ratio - target)
            # on a tie, the wider result (cut off less)
            key = (round(diff, 3), -(right - left))
            if best is None or key < best[0]:
                best = (key, left, right, diff)

    _, left, right, diff = best
    if diff > tolerance or (left, right) == (0, w):
        return image
    return image.crop((left, 0, right, h))


def contain(image: Image.Image, area: tuple) -> Image.Image:
    x1, y1, x2, y2 = area
    result = image.copy()
    result.thumbnail((x2 - x1, y2 - y1), Image.Resampling.LANCZOS)
    return result


def scale_screenshot(image: Image.Image, target_w: int, target_h: int) -> Image.Image:
    """Bring the screenshot to the target size.

    Small (pixel art) screenshots are scaled "sharp bilinear":
      1. enlarge with nearest neighbour by an integer factor
         (every pixel becomes a block of exactly the same size, nothing gets soft),
      2. then adjust the result only minimally to the exact target size
         (area averaging). So the pixels stay sharp and there are no
         pixel rows of unequal width.
    Larger images are reduced with LANCZOS.
    """
    if image.width < target_w or image.height < target_h:
        factor = max(math.ceil(target_w / image.width),
                     math.ceil(target_h / image.height))
        big = image.resize((image.width * factor, image.height * factor),
                           Image.Resampling.NEAREST)
        if big.size == (target_w, target_h):
            return big
        return big.resize((target_w, target_h), Image.Resampling.BOX)

    return image.resize((target_w, target_h), Image.Resampling.LANCZOS)


def paste_screenshot(canvas: Image.Image, image: Image.Image, area: tuple) -> None:
    x1, y1, x2, y2 = area
    area_w, area_h = x2 - x1, y2 - y1

    if KEEP_ASPECT_RATIO:
        ratio = min(area_w / image.width, area_h / image.height)
        target_w = max(1, round(image.width * ratio))
        target_h = max(1, round(image.height * ratio))
    else:
        target_w, target_h = area_w, area_h

    fitted = scale_screenshot(image, target_w, target_h)
    x = x1 + (area_w - target_w) // 2
    y = y1 + (area_h - target_h) // 2
    canvas.alpha_composite(fitted, (x, y))


# ------------------------------------------------------------
# Automatic frame colour
# ------------------------------------------------------------

def derive_frame_color(screenshot: Image.Image) -> tuple:
    sample = screenshot.convert("RGB")
    sample.thumbnail((180, 140), Image.Resampling.LANCZOS)

    quantized = sample.quantize(colors=24, method=Image.Quantize.MEDIANCUT)
    palette = quantized.getpalette()
    color_counts = quantized.getcolors(180 * 140) or []

    candidates = []
    for count, palette_index in color_counts:
        i = palette_index * 3
        r, g, b = palette[i:i + 3]
        maximum = max(r, g, b)
        minimum = min(r, g, b)
        saturation = (maximum - minimum) / maximum if maximum else 0
        brightness = (r + g + b) / 3
        if brightness < 35 or brightness > 235 or saturation < 0.18:
            continue
        candidates.append((count, r, g, b))

    if candidates:
        _, r, g, b = max(candidates, key=lambda item: item[0])
    else:
        r, g, b = (125, 135, 120)

    gray = (r + g + b) // 3
    mix = 0.48
    r = int(r * (1 - mix) + gray * mix)
    g = int(g * (1 - mix) + gray * mix)
    b = int(b * (1 - mix) + gray * mix)
    r = int(r * 0.78)
    g = int(g * 0.78)
    b = int(b * 0.78)
    return (r, g, b, 255)


# ------------------------------------------------------------
# Frame and shadow
# ------------------------------------------------------------

def draw_screenshot_frame(canvas: Image.Image, screenshot: Image.Image) -> None:
    draw = ImageDraw.Draw(canvas)
    frame_color = derive_frame_color(screenshot)

    # only the outer coloured frame
    draw.rounded_rectangle(FRAME_OUTER, radius=FRAME_RADIUS, fill=frame_color)

    # screenshot right up to the outer frame
    paste_screenshot(canvas, screenshot, SCREEN_AREA)


def paste_with_shadow(canvas: Image.Image,
                      image: Image.Image,
                      area: tuple,
                      align_bottom: bool = True,
                      left: Optional[int] = None) -> tuple:
    """Scale proportionally + align at the bottom.

    left: fixed left edge; without it the image is centred in the area.
    Returns the area used (x1, y1, x2, y2).
    """
    fitted = contain(image, area)

    x1, y1, x2, y2 = area
    x = left if left is not None else x1 + ((x2 - x1) - fitted.width) // 2

    if align_bottom:
        y = y2 - fitted.height
    else:
        y = y1 + ((y2 - y1) - fitted.height) // 2

    blur = SHADOW_BLUR
    pad = blur * 3 + max(abs(SHADOW_OFFSET[0]), abs(SHADOW_OFFSET[1])) + 8

    alpha = fitted.getchannel("A")
    padded = Image.new("L", (fitted.width + pad * 2, fitted.height + pad * 2), 0)
    padded.paste(alpha, (pad, pad))
    shadow_mask = padded.filter(ImageFilter.GaussianBlur(blur))

    shadow = Image.new("RGBA", shadow_mask.size, (0, 0, 0, 0))
    shadow.putalpha(shadow_mask.point(lambda v: v * SHADOW_OPACITY // 255))

    canvas.alpha_composite(shadow, (x + SHADOW_OFFSET[0] - pad, y + SHADOW_OFFSET[1] - pad))
    canvas.alpha_composite(fitted, (x, y))
    return (x, y, x + fitted.width, y + fitted.height)


# ------------------------------------------------------------
# Create one game view
# ------------------------------------------------------------

def create_view(name: str,
                snap_path: Path,
                box_path: Optional[Path],
                cart_path: Optional[Path],
                output_folder: Path) -> str:

    screenshot = load_image(snap_path)

    canvas = Image.new("RGBA", CANVAS_SIZE, BACKGROUND)
    draw_screenshot_frame(canvas, screenshot)

    # box first, then the cartridge (lies on top) - both aligned at the bottom
    is_cd = BOX_TYPE.lower() == "cd"
    # default: regular layout (also for portrait covers, e.g. US longbox)
    box_area = BOX_AREA
    cart_area = CART_AREA

    # all changes only in memory - the original files stay unchanged
    used = []
    box = load_image(box_path) if box_path is not None else None
    if box is not None:
        if is_cd and box.height >= box.width:
            # portrait CD cover: regular layout, no rotation,
            # no spine detection
            label = "box, portrait"
        elif is_cd:
            # landscape CD cover: no rotation, cut off spines,
            # wider box area, the cart moves to the right
            cropped = crop_spines(box)
            label = "box, spine removed" if cropped.size != box.size else "box"
            box = cropped
            if not CD_KEEP_ASPECT_RATIO:
                # squeeze to the wanted format (nothing is cut off)
                new_w = max(1, round(box.height * CD_DISPLAY_RATIO))
                if new_w != box.width:
                    box = box.resize((new_w, box.height), Image.Resampling.LANCZOS)
                    label += ", squeezed"
            box_area = CD_BOX_AREA
            cart_area = CD_CART_AREA
        else:
            label = "box"
            # rotate landscape boxes 90° counter-clockwise (only in memory)
            if BOX_ROTATE and box.width > box.height:
                box = box.rotate(90, expand=True)
                label = "box, rotated"
        paste_with_shadow(canvas, box, box_area, align_bottom=True)
        used.append(label)
    if cart_path is not None:
        cart = load_image(cart_path)
        cart_label = "cart"
        if CART_ROTATE and cart.width > cart.height:
            # rotate landscape cartridges 90° counter-clockwise (only in memory)
            cart = cart.rotate(90, expand=True)
            cart_label = "cart, rotated"
        paste_with_shadow(canvas, cart, cart_area, align_bottom=True)
        used.append(cart_label)

    output_path = output_folder / f"{snap_path.stem}.png"
    canvas.save(output_path, "PNG")  # overwrites an existing file
    return f"{output_path.name} ({' + '.join(used)})"


# ------------------------------------------------------------
# Main program
# ------------------------------------------------------------

def main() -> int:
    print("=" * 50)
    print("  miximages.py  -  version 2026-12-12-box-rotate-setting")
    print("=" * 50)
    print()

    parser = argparse.ArgumentParser(
        description="Creates game views from snaps, boxes and carts."
    )
    parser.add_argument("folder", nargs="?", help="folder with snaps, boxes and carts")
    args = parser.parse_args()

    base_folder = (
        Path(args.folder).expanduser().resolve()
        if args.folder
        else Path(__file__).resolve().parent
    )

    snaps_folder = base_folder / "snaps"
    boxes_folder = base_folder / "boxes"
    carts_folder = base_folder / "carts"
    output_folder = base_folder / "mix3images"

    for folder in (snaps_folder, boxes_folder, carts_folder):
        if not folder.is_dir():
            print(f"Error: folder not found: {folder}", file=sys.stderr)
            return 1

    output_folder.mkdir(parents=True, exist_ok=True)

    snaps = image_index(snaps_folder)
    boxes = image_index(boxes_folder)
    carts = image_index(carts_folder)

    if not snaps:
        print("No screenshot images found in the snaps folder.")
        return 0

    created = 0
    copied = 0
    errors = 0

    for key, snap_path in sorted(snaps.items()):
        box_path = boxes.get(key)
        cart_path = carts.get(key)

        if box_path is None and cart_path is None:
            try:
                dest = output_folder / f"{snap_path.stem}.png"
                img = load_image(snap_path)
                img.save(dest, "PNG")  # overwrites an existing file
                print(f"Copied (neither box nor cart): {dest.name}")
                copied += 1
            except Exception as error:
                print(f"Error copying {snap_path.name}: {error}", file=sys.stderr)
                errors += 1
            continue

        try:
            info = create_view(snap_path.stem, snap_path, box_path, cart_path, output_folder)
            print(f"Created: {info}")
            created += 1
        except Exception as error:
            print(f"Error with {snap_path.name}: {error}", file=sys.stderr)
            errors += 1

    print()
    print(f"Box type: {BOX_TYPE}")
    print(f"Done. Created: {created} | Copied: {copied} | Errors: {errors}")
    print(f"Results: {output_folder}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

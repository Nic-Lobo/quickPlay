#!/usr/bin/env python3
"""
Erstellt aus gleichnamigen Bildern aus snaps/, boxes/ und carts/
eine einheitliche 1280x960-Spielansicht.

Version: 2026-12-09-layout3

Boxen im Querformat werden beim Erzeugen 90° gegen den Uhrzeigersinn
gedreht (die Originaldatei in boxes/ bleibt unverändert).

Mit BOX_TYPE = "cd" werden CD-Cover nicht gedreht; mitgescannte Spines
links/rechts werden automatisch erkannt und abgeschnitten. Hochformatige
CD-Cover (z. B. US) werden im regulären Layout dargestellt.

Kleine Screenshots werden pixelscharf vergrößert (Nearest Neighbor um
einen ganzzahligen Faktor, danach minimale Angleichung an die Zielgröße).
Mit KEEP_ASPECT_RATIO (oben bei den Grundeinstellungen) lässt sich wählen,
ob der Screenshot verzerrt oder im Originalseitenverhältnis eingefügt wird.

Box und Cartridge sind jeweils optional: Ist nur eines davon vorhanden,
wird die Ansicht trotzdem erzeugt. Fehlen beide, wird nur der Screenshot
kopiert. Vorhandene Dateien in mix3images/ werden immer überschrieben.

Aufruf:
    python miximages.py
    python miximages.py "D:\\Emulation\\ColecoVision"
    python miximages.py "/home/user/games"

Ohne Parameter wird der Ordner verwendet, in dem dieses Script liegt.

Benötigt:
    pip install Pillow
"""

from pathlib import Path
import argparse
import math
import sys
from typing import Optional

from PIL import Image, ImageDraw, ImageFilter, ImageOps


# ------------------------------------------------------------
# Grundeinstellungen
# ------------------------------------------------------------

# Seitenverhältnis des Screenshots beibehalten?
#   True  = nicht verzerren, Screenshot wird zentriert, Ränder in Rahmenfarbe
#   False = Screenshot wird auf die volle Bildschirmfläche gezogen
KEEP_ASPECT_RATIO = False

# Art der Hüllen in boxes/
#   "cart" = Modul-Boxen: Querformat-Bilder werden 90° gegen den
#            Uhrzeigersinn gedreht, Box-Bereich hochkant (wie bisher)
#   "cd"   = CD-Cover: nie drehen.
#            Querformat: mitgescannte Spines links/rechts automatisch
#            abschneiden, breiterer Box-Bereich, Cartridge/Disc rückt nach rechts
#            Hochformat (z. B. US-Cover): reguläres Layout wie bei "cart"
BOX_TYPE = "cart"

CANVAS_SIZE = (1280, 960)
BACKGROUND = (0, 0, 0, 0)

# Screenshot-Rahmen (nur noch äußerer farbiger Rahmen, kein grauer Innenrahmen)
FRAME_OUTER = (138, 0, 1280, 842)
SCREEN_AREA = (151, 13, 1267, 829)  # Screenshot geht direkt bis an den äußeren Rahmen

# Box und Cartridge – jeweils unten bündig und mittig in ihrem Bereich
# BOX_TYPE = "cart" (und hochformatige CD-Cover):
BOX_AREA  = (0,   390, 353, 918)   # unten bündig mit dem CD-Cover
CART_AREA = (280, 625, 532, 954)   # unten bündig mit der Disc (6 px Platz für Schatten)
# BOX_TYPE = "cd", querformatige Cover:
# CD_BOX_AREA  = (0,   560, 405, 918) - wenn CD grösser
CD_BOX_AREA  = (0,   352, 294, 918)
CD_CART_AREA = (249, 626, 500, 954)

# Darstellung querformatiger CD-Cover (nach dem Entfernen der Spines)
#   True  = Seitenverhältnis des Covers beibehalten
#   False = Cover auf CD_DISPLAY_RATIO stauchen (z. B. 1.0 = quadratisch)
CD_KEEP_ASPECT_RATIO = False
CD_DISPLAY_RATIO     = 1.0    # Breite/Höhe, nur wirksam bei CD_KEEP_ASPECT_RATIO = False

# Spine-Erkennung (nur bei BOX_TYPE = "cd")
# CD_COVER_RATIO ist das echte Format des Scans ohne Spines und dient nur
# der Erkennung – NICHT zum Verkleinern ändern (dafür CD_DISPLAY_RATIO).
CD_COVER_RATIO        = 1.18  # Seitenverhältnis eines Covers ohne Spines (Breite/Höhe)
SPINE_RATIO_TOLERANCE = 0.04  # ±4 %: Bilder bis 1,18 × 1,04 gelten als "ohne Spine"
SPINE_SEARCH_WIDTH    = 0.12  # in den äußeren 12 % links und rechts suchen
SPINE_EDGE_MIN        = 40    # Helligkeitssprung, der als Kante zählt (0–255)
SPINE_LINE_MIN        = 0.55  # Kante muss über mind. 55 % der Bildhöhe durchgehen

FRAME_RADIUS = 12

# Schatten
SHADOW_OFFSET = (6, 6)    # Schatten-Versatz: 6 px nach rechts, 6 px nach unten
SHADOW_BLUR = 5           # fester Blur → kurzer, aber diffuser Schatten
SHADOW_OPACITY = 120

IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}


# ------------------------------------------------------------
# Bildsuche und Bildvorbereitung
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
    """Mitgescannte Spines links/rechts eines CD-Covers abschneiden.

    Vorgehen:
      1. Ist das Bild nicht deutlich breiter als ein normales Cover
         (CD_COVER_RATIO), gibt es keine Spines -> unverändert lassen.
         So bleiben z. B. Cover mit "MEGA-CD"-Streifen im Design ganz.
      2. In den äußeren Randstreifen alle senkrechten Linien suchen
         (harte Kante über einen Großteil der Bildhöhe). Das sind
         mögliche Schnittstellen – Spine-Kanten, aber evtl. auch Rahmen
         im Coverbild.
      3. Die Kombination aus linkem und rechtem Schnitt wählen, deren
         Ergebnis dem Cover-Seitenverhältnis am nächsten kommt. Ein Rahmen
         im Bild würde zu viel wegnehmen und verliert deshalb gegen die
         echte Spine-Kante.
      4. Passt keine Kombination gut genug, bleibt das Bild unverändert.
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
    rows = range(0, h, 2)  # jede 2. Zeile reicht

    def line_strength(x: int) -> float:
        # Kante zwischen Spalte x und x+1, über 3 px gemessen
        # (gescannte Kanten sind oft 1–2 px weich)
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
            # bei Gleichstand das breitere Ergebnis (weniger abschneiden)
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
    """Screenshot auf die Zielgröße bringen.

    Kleine (Pixel-Art-)Screenshots werden "sharp bilinear" skaliert:
      1. mit Nearest Neighbor um einen ganzzahligen Faktor vergrößern
         (jeder Pixel wird zu einem exakt gleich großen Block, nichts wird weich),
      2. dann das Ergebnis nur noch minimal auf die exakte Zielgröße
         angleichen (Flächenmittelung). Dadurch bleiben die Pixel scharf,
         und es entstehen keine ungleich breiten Pixelreihen.
    Größere Bilder werden wie bisher mit LANCZOS verkleinert.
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
# Automatische Rahmenfarbe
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
# Rahmen und Schatten
# ------------------------------------------------------------

def draw_screenshot_frame(canvas: Image.Image, screenshot: Image.Image) -> None:
    draw = ImageDraw.Draw(canvas)
    frame_color = derive_frame_color(screenshot)

    # Nur noch der äußere farbige Rahmen
    draw.rounded_rectangle(FRAME_OUTER, radius=FRAME_RADIUS, fill=frame_color)

    # Screenshot direkt bis an den äußeren Rahmen
    paste_screenshot(canvas, screenshot, SCREEN_AREA)


def paste_with_shadow(canvas: Image.Image,
                      image: Image.Image,
                      area: tuple,
                      align_bottom: bool = True,
                      left: Optional[int] = None) -> tuple:
    """Proportional skalieren + unten bündig.

    left: feste linke Kante; ohne Angabe wird im Bereich zentriert.
    Gibt die belegte Fläche (x1, y1, x2, y2) zurück.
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
# Eine Spielansicht erstellen
# ------------------------------------------------------------

def create_view(name: str,
                snap_path: Path,
                box_path: Optional[Path],
                cart_path: Optional[Path],
                output_folder: Path) -> str:

    screenshot = load_image(snap_path)

    canvas = Image.new("RGBA", CANVAS_SIZE, BACKGROUND)
    draw_screenshot_frame(canvas, screenshot)

    # Box zuerst, dann Cartridge (liegt darüber) – beide unten bündig
    is_cd = BOX_TYPE.lower() == "cd"
    # Standard: reguläres Layout (auch für hochformatige Cover, z. B. US-Longbox)
    box_area = BOX_AREA
    cart_area = CART_AREA

    # Alle Änderungen nur im Speicher – die Originaldateien bleiben unverändert
    used = []
    box = load_image(box_path) if box_path is not None else None
    if box is not None:
        if is_cd and box.height >= box.width:
            # Hochformatiges CD-Cover: reguläres Layout, nicht drehen,
            # keine Spine-Erkennung
            label = "Box, Hochformat"
        elif is_cd:
            # Querformatiges CD-Cover: nicht drehen, Spines abschneiden,
            # breiterer Box-Bereich, Cart rückt nach rechts
            cropped = crop_spines(box)
            label = "Box, Spine entfernt" if cropped.size != box.size else "Box"
            box = cropped
            if not CD_KEEP_ASPECT_RATIO:
                # auf das gewünschte Format stauchen (nichts wird abgeschnitten)
                new_w = max(1, round(box.height * CD_DISPLAY_RATIO))
                if new_w != box.width:
                    box = box.resize((new_w, box.height), Image.Resampling.LANCZOS)
                    label += ", gestaucht"
            box_area = CD_BOX_AREA
            cart_area = CD_CART_AREA
        else:
            # Querformat-Boxen 90° gegen den Uhrzeigersinn drehen
            if box.width > box.height:
                box = box.rotate(90, expand=True)
            label = "Box"
        paste_with_shadow(canvas, box, box_area, align_bottom=True)
        used.append(label)
    if cart_path is not None:
        paste_with_shadow(canvas, load_image(cart_path), cart_area, align_bottom=True)
        used.append("Cart")

    output_path = output_folder / f"{snap_path.stem}.png"
    canvas.save(output_path, "PNG")  # überschreibt vorhandene Datei
    return f"{output_path.name} ({' + '.join(used)})"


# ------------------------------------------------------------
# Hauptprogramm
# ------------------------------------------------------------

def main() -> int:
    print("=" * 50)
    print("  miximages.py  –  Version 2026-12-09-layout3")
    print("=" * 50)
    print()

    parser = argparse.ArgumentParser(
        description="Erstellt Spielansichten aus snaps, boxes und carts."
    )
    parser.add_argument("folder", nargs="?", help="Ordner mit snaps, boxes und carts")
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
            print(f"Fehler: Ordner nicht gefunden: {folder}", file=sys.stderr)
            return 1

    output_folder.mkdir(parents=True, exist_ok=True)

    snaps = image_index(snaps_folder)
    boxes = image_index(boxes_folder)
    carts = image_index(carts_folder)

    if not snaps:
        print("Keine Screenshot-Bilder im Ordner snaps gefunden.")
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
                img.save(dest, "PNG")  # überschreibt vorhandene Datei
                print(f"Kopiert (weder Box noch Cart): {dest.name}")
                copied += 1
            except Exception as error:
                print(f"Fehler beim Kopieren von {snap_path.name}: {error}", file=sys.stderr)
                errors += 1
            continue

        try:
            info = create_view(snap_path.stem, snap_path, box_path, cart_path, output_folder)
            print(f"Erstellt: {info}")
            created += 1
        except Exception as error:
            print(f"Fehler bei {snap_path.name}: {error}", file=sys.stderr)
            errors += 1

    print()
    print(f"Hüllen-Typ: {BOX_TYPE}")
    print(f"Fertig. Erstellt: {created} | Kopiert: {copied} | Fehler: {errors}")
    print(f"Ergebnisse: {output_folder}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

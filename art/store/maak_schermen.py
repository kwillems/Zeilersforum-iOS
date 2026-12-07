#!/usr/bin/env python3
"""
Maakt van de schermafbeeldingen in art/store/schermen/ de afbeeldingen voor de App Store, in dezelfde
opmaak als die voor de Google Play Store (Android-repo, art/store/maak_schermen.py):
- iPhone 6,9 inch: 1320 x 2868, staand, het scherm in een telefoonrand
- iPad 13 inch:    2752 x 2064, liggend, het scherm in een tabletrand
met een korte tekst erboven, op het blauw van zeilersforum.nl. Uitvoer in art/store/appstore/.

De schermafbeeldingen komen uit de simulators iPhone 18 Pro Max en iPad Pro 13-inch (liggend), in de
stijl Classic, met de statusbalk op 9:41 (xcrun simctl status_bar ... override).

Gebruik (vanuit de hoofdmap van het project):
    python3 art/store/maak_schermen.py            alle schermen
    python3 art/store/maak_schermen.py recent     alleen de schermen waarvan de naam zo begint
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
SRC = HERE / "schermen"
OUT = HERE / "appstore"

TOP, BOTTOM = "#729DC1", "#5388B4"  # kopbalk van zeilersforum.nl
FRAME = "#1F2B38"
AVENIR = "/System/Library/Fonts/Avenir Next.ttc"

# naam van het scherm -> tekst erboven, en de volgorde in de App Store
CAPTIONS = {
    "recent": "Zien wat er nieuw is",
    "forum": "Alle categorieën van het forum",
    "reageren": "Reageren met foto's en bestanden",
    "instellingen": "Kies je eigen stijl",
}


def gradient(size):
    w, h = size
    col = Image.new("RGB", (1, h))
    a = [int(TOP[i:i + 2], 16) for i in (1, 3, 5)]
    b = [int(BOTTOM[i:i + 2], 16) for i in (1, 3, 5)]
    for y in range(h):
        t = y / (h - 1)
        col.putpixel((0, y), tuple(round(a[c] + (b[c] - a[c]) * t) for c in range(3)))
    return col.resize(size)


def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius, fill=255)
    return m


def compose(shot, canvas_size, screen_h, bezel, radius, caption, caption_size, caption_y):
    """Zet het scherm (geschaald naar hoogte screen_h) in een rand op het canvas, met de tekst erboven."""
    canvas = gradient(canvas_size)
    sh = screen_h
    sw = round(shot.width * sh / shot.height)
    screen = shot.convert("RGB").resize((sw, sh), Image.LANCZOS)
    fw, fh = sw + 2 * bezel, sh + 2 * bezel
    fx = (canvas_size[0] - fw) // 2
    # rand onder de tekst, verticaal gecentreerd in de ruimte die overblijft
    space_top = caption_y + caption_size // 2
    fy = space_top + (canvas_size[1] - space_top - fh) // 2
    # zachte schaduw
    shadow = Image.new("L", canvas_size, 0)
    s = canvas_size[0] / 1080  # schaduw meeschalen met het canvas
    ImageDraw.Draw(shadow).rounded_rectangle(
        (fx + 6 * s, fy + 14 * s, fx + fw + 6 * s, fy + fh + 14 * s), radius, fill=90)
    shadow = shadow.filter(ImageFilter.GaussianBlur(18 * s))
    canvas.paste("#22384F", (0, 0), shadow)
    canvas.paste(FRAME, (fx, fy), rounded_mask((fw, fh), radius))
    canvas.paste(screen, (fx + bezel, fy + bezel), rounded_mask((sw, sh), max(4, radius - bezel)))
    dr = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(AVENIR, caption_size, index=2)  # Demi Bold
    dr.text((canvas_size[0] // 2, caption_y), caption, font=font, fill="#FFFFFF", anchor="mm")
    return canvas


def iphone(shot, caption):
    # Zelfde verhoudingen als de Play-telefoon (1080 x 1920), op 1320 x 2868.
    return compose(shot, (1320, 2868), 2400, 30, 150, caption, 82, 190)


def ipad(shot, caption):
    # Zelfde verhoudingen als de Play-tablet (1920 x 1080), op 2752 x 2064.
    return compose(shot, (2752, 2064), 1640, 38, 80, caption, 100, 175)


def main(only=None):
    OUT.mkdir(exist_ok=True)
    order = list(CAPTIONS)
    for f in sorted(SRC.iterdir()):
        if f.suffix.lower() not in (".png", ".jpg", ".jpeg"):
            continue
        name, _, kind = f.stem.rpartition("-")
        if only and not f.stem.startswith(only):
            continue
        caption = CAPTIONS.get(name, name.capitalize())
        shot = Image.open(f)
        img = iphone(shot, caption) if kind == "iphone" else ipad(shot, caption)
        nr = order.index(name) + 1 if name in order else 9
        outs = [(OUT / f"{kind}-{nr}-{name}.png", img)]
        if kind == "iphone":
            # App Store Connect vraagt (eind 2026) om "iPhone with Dynamic Island (medium display)":
            # 6,1/6,3 inch, 1206 x 2622. Zelfde verhouding als 1320 x 2868, dus alleen verkleinen.
            outs.append((OUT / f"iphone63-{nr}-{name}.png", img.resize((1206, 2622), Image.LANCZOS)))
        for out, im in outs:
            im.save(out, optimize=True)
            print("gemaakt:", out.relative_to(HERE.parents[1]), im.size)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else None)

#!/usr/bin/env python3
"""Calender app icon, STEP 4 (no fake date) + STEP 5 clips.

The icon used to print "FRIDAY 25" — a date that is wrong 364 days
a year. iOS cannot change an app icon's artwork at midnight, so the
icon now carries no weekday, no numeral and no month: just the
spiral-clipped desk page and the progress ring (red arc, ink track,
centre dot) where the numeral sat. The live date lives in the
small Live Date widget (CalenderDateWidget), whose timeline swaps
entries at 00:00.

Variants, all 1024x1024 opaque RGB (App Store / asset-catalog
requirement), drawn at 4x and downsampled:
  AppIcon.png        warm paper, red arc
  AppIcon-Dark.png   AMOLED page, light-red arc
  AppIcon-Tinted.png grayscale only (system applies the tint);
                     same luminance structure as the previous
                     tinted icon: light page, dark mark

Outputs are written to the asset catalog and to
~/workspace/your_files/. NOTE: the PNGs are binary — Muse's
GitHub connector is UTF-8-text-only and cannot push them; they
must reach the repo by a local commit / Xcode, like the previous
icon set. Nothing here pushes anything.

Usage: python3 scripts/make-app-icon.py
"""

import math
import os

from PIL import Image, ImageDraw, ImageFilter

SS = 4            # supersampling factor
S = 1024 * SS     # canvas edge

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(
    ROOT, "App/Calender/Assets.xcassets/AppIcon.appiconset")
DELIVER = os.path.expanduser("~/workspace/your_files")

VARIANTS = {
    "AppIcon.png": dict(
        top=(255, 255, 255), bottom=(243, 239, 230),   # paperTop/Bottom
        edge=(26, 23, 18, 26), wire=(138, 127, 106, 90),
        hole=(53, 48, 42), hole_rim=None,
        desk=(233, 227, 215), desk2=(214, 205, 188),
        track=(205, 195, 172), arc=(180, 35, 24),      # overdue light
        dot=(26, 23, 18), shadow=(60, 50, 35, 70),
    ),
    "AppIcon-Dark.png": dict(
        top=(26, 26, 32), bottom=(12, 12, 16),          # paperTop/Bottom dark
        edge=(255, 255, 255, 31), wire=(255, 255, 255, 46),
        hole=(0, 0, 0), hole_rim=(255, 255, 255, 70),
        desk=(8, 8, 10), desk2=(0, 0, 0),
        track=(66, 66, 76), arc=(255, 138, 128),       # overdue dark
        dot=(245, 242, 234), shadow=(0, 0, 0, 120),
    ),
    "AppIcon-Tinted.png": dict(
        grayscale=True,  # clips' blue-gray metal must not survive
        top=(242, 242, 242), bottom=(227, 227, 227),
        edge=(0, 0, 0, 26), wire=(0, 0, 0, 70),
        hole=(34, 34, 34), hole_rim=None,
        desk=(216, 216, 216), desk2=(196, 196, 196),
        track=(201, 201, 201), arc=(26, 26, 26),
        dot=(26, 26, 26), shadow=(0, 0, 0, 60),
    ),
}


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


# STEP 5 geometry (1024 space), mirroring SpiralClips in
# App/Shared/DesignTokensShared.swift: leg centre = hole centre
# by construction. Loop top 56, paper top edge 148, wire 36
# wide, leg tip 203, so hole centre y = 56 + 147 - 18 = 185,
# the centre of the leg's rounded end cap. Seven clips, centres
# unchanged (128 + 128i).
CLIP_CENTRES = [128 + 128 * i for i in range(7)]
EDGE_Y = 148
LOOP_TOP = 56
WIRE = 36
HOLE_CY = LOOP_TOP + 147 - WIRE // 2   # 185
HOLE_R = WIRE // 2 + 8                 # rim shows around the leg
BACK_DX = 20                           # back-leg depth offset

# Metal across the wire: same stops as the Swift front leg.
METAL_STOPS = [(0.0, (51, 51, 59)), (0.22, (133, 133, 143)),
               (0.42, (235, 237, 245)), (0.50, (255, 255, 255)),
               (0.64, (173, 173, 184)), (0.84, (97, 97, 105)),
               (1.0, (41, 41, 46))]
METAL_DARK = [(0.0, (36, 36, 41)), (0.35, (97, 97, 105)),
              (0.55, (148, 148, 158)), (1.0, (61, 61, 69))]


def metal_x(t, stops=METAL_STOPS):
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t <= t1:
            return lerp(c0, c1, (t - t0) / (t1 - t0))
    return stops[-1][1]


def capsule_mask(box):
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).rounded_rectangle(
        [v * SS for v in box], radius=(box[2] - box[0]) * SS // 2,
        fill=255)
    return m


def draw_leg(img, cx, top, bottom, width, stops=METAL_STOPS,
             jaw=False):
    """One vertical wire leg: metal gradient across its width,
    specular streak, optional jaw darkening into the hole."""
    box = [cx - width / 2, top, cx + width / 2, bottom]
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for x in range(int(box[0] * SS), int(box[2] * SS)):
        d.line([(x, box[1] * SS), (x, box[3] * SS)],
               fill=metal_x((x / SS - box[0]) / width, stops) + (255,))
    # Specular streak down the spine.
    sx = (cx - width * 0.08) * SS
    d.line([(sx, (top + 6) * SS), (sx, (bottom - 10) * SS)],
           fill=(255, 255, 255, 150), width=max(2, int(width * 0.16)) * SS)
    if jaw:
        for y in range(int((bottom - 52) * SS), int(bottom * SS)):
            a = int(120 * (y / SS - (bottom - 52)) / 52)
            d.line([(box[0] * SS, y), (box[2] * SS, y)],
                   fill=(0, 0, 0, a))
    layer.putalpha(capsule_mask(box))
    img.paste(Image.alpha_composite(img.convert("RGBA"), layer)
              .convert("RGB"), (0, 0))
    d = ImageDraw.Draw(img, "RGBA")
    d.rounded_rectangle([v * SS for v in box],
                        radius=width * SS // 2,
                        outline=(0, 0, 0, 56), width=2 * SS)
    return img


def draw_icon(p):
    img = Image.new("RGB", (S, S))
    d = ImageDraw.Draw(img, "RGBA")

    # Desk behind/above the page (the loop rises over the edge
    # against this, the back leg disappears behind the sheet).
    for y in range(S):
        d.line([(0, y), (S, y)],
               fill=lerp(p["desk"], p["desk2"], y / S))

    # Loop crown + back leg per clip, drawn BEFORE the sheet so
    # the paper hides the back leg below the top edge (STEP 5).
    for cx in CLIP_CENTRES:
        img = draw_leg(img, cx + BACK_DX, LOOP_TOP + 8, HOLE_CY,
                       WIRE - 2, stops=METAL_DARK)
        d = ImageDraw.Draw(img, "RGBA")
        d.rounded_rectangle(
            [(cx - WIRE // 2) * SS, LOOP_TOP * SS,
             (cx + BACK_DX + WIRE // 2) * SS, (LOOP_TOP + WIRE) * SS],
            radius=WIRE * SS // 2, fill=(168, 169, 178, 255),
            outline=(0, 0, 0, 56), width=2 * SS)
        d.line([((cx - 8) * SS, (LOOP_TOP + 9) * SS),
                ((cx + BACK_DX + 8) * SS, (LOOP_TOP + 9) * SS)],
               fill=(255, 255, 255, 170), width=5 * SS)

    # Stacked sheets under the front page, offset down.
    for dy, inset in ((28, 16), (14, 8)):
        d.rounded_rectangle(
            [(36 + inset) * SS, (EDGE_Y + dy) * SS,
             (S // SS - 36 - inset) * SS, (988 + dy) * SS],
            radius=64 * SS, fill=p["bottom"], outline=p["edge"],
            width=3 * SS)

    # Front sheet: paper gradient from the top edge down. This
    # is what hides the back legs below EDGE_Y.
    sheet = Image.new("RGB", (S, S))
    sd = ImageDraw.Draw(sheet)
    for y in range(S):
        sd.line([(0, y), (S, y)],
                fill=lerp(p["top"], p["bottom"],
                          max(0.0, (y / SS - EDGE_Y) / (988 - EDGE_Y))))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [36 * SS, EDGE_Y * SS, (S // SS - 36) * SS, 988 * SS],
        radius=64 * SS, fill=255)
    img.paste(sheet, (0, 0), mask)
    d = ImageDraw.Draw(img, "RGBA")
    d.rounded_rectangle(
        [36 * SS, EDGE_Y * SS, (S // SS - 36) * SS, 988 * SS],
        radius=64 * SS, outline=p["edge"], width=3 * SS)
    # Lit top edge of the sheet.
    d.line([(110 * SS, (EDGE_Y + 3) * SS),
            ((S // SS - 110) * SS, (EDGE_Y + 3) * SS)],
           fill=(255, 255, 255, 90), width=3 * SS)

    # Paper lift + punch hole + tight contact shadow, then the
    # front leg over the paper into the hole centre.
    for cx in CLIP_CENTRES:
        lift = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ld = ImageDraw.Draw(lift)
        ld.ellipse([(cx - HOLE_R - 10) * SS, (HOLE_CY - HOLE_R - 4) * SS,
                    (cx + HOLE_R + 10) * SS, (HOLE_CY + HOLE_R + 10) * SS],
                   fill=p["shadow"])
        ld.ellipse([(cx - HOLE_R - 8) * SS, (HOLE_CY - HOLE_R - 10) * SS,
                    (cx + HOLE_R + 8) * SS, (HOLE_CY + HOLE_R + 2) * SS],
                   fill=(255, 255, 255, 80))
        img.paste(Image.alpha_composite(
            img.convert("RGBA"),
            lift.filter(ImageFilter.GaussianBlur(5 * SS))).convert("RGB"),
            (0, 0))
        d = ImageDraw.Draw(img, "RGBA")
        # Hole: dark centre, inner shadow on the upper wall,
        # lit lower rim.
        d.ellipse([(cx - HOLE_R) * SS, (HOLE_CY - HOLE_R) * SS,
                   (cx + HOLE_R) * SS, (HOLE_CY + HOLE_R) * SS],
                  fill=p["hole"], outline=p["hole_rim"], width=2 * SS)
        d.arc([(cx - HOLE_R + 3) * SS, (HOLE_CY - HOLE_R + 3) * SS,
               (cx + HOLE_R - 3) * SS, (HOLE_CY + HOLE_R - 3) * SS],
              200, 340, fill=(0, 0, 0, 170), width=6 * SS)
        d.arc([(cx - HOLE_R + 3) * SS, (HOLE_CY - HOLE_R + 3) * SS,
               (cx + HOLE_R - 3) * SS, (HOLE_CY + HOLE_R - 3) * SS],
              25, 155, fill=(255, 255, 255, 130), width=5 * SS)
        # Small tight dark contact shadow under the leg.
        shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(shadow).rounded_rectangle(
            [(cx - WIRE // 2 + 4) * SS, (LOOP_TOP + 5) * SS,
             (cx + WIRE // 2 + 4) * SS, (HOLE_CY + WIRE // 2 + 5) * SS],
            radius=WIRE * SS // 2, fill=(0, 0, 0, 95))
        img.paste(Image.alpha_composite(
            img.convert("RGBA"),
            shadow.filter(ImageFilter.GaussianBlur(3 * SS))).convert("RGB"),
            (0, 0))
        img = draw_leg(img, cx, LOOP_TOP, HOLE_CY + WIRE // 2,
                       WIRE, jaw=True)
        d = ImageDraw.Draw(img, "RGBA")

    # The ring where the numeral was: ink track, red arc swept
    # 288 degrees from the top, round caps, centre dot. No text,
    # no numeral — nothing that can be wrong tomorrow.
    cx, cy, r, w = 512, 592, 232, 38
    box = [(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS]
    d.arc(box, 0, 360, fill=p["track"], width=w * SS)
    d.arc(box, 270, 270 + 288, fill=p["arc"], width=w * SS)
    for a in (270, 270 + 288):
        ex = cx + r * math.cos(math.radians(a))
        ey = cy + r * math.sin(math.radians(a))
        d.ellipse([(ex - w / 2) * SS, (ey - w / 2) * SS,
                   (ex + w / 2) * SS, (ey + w / 2) * SS], fill=p["arc"])
    d.ellipse([(cx - 16) * SS, (cy - 16) * SS,
               (cx + 16) * SS, (cy + 16) * SS], fill=p["dot"])

    icon = img.resize((1024, 1024), Image.LANCZOS)
    if p.get("grayscale"):
        icon = icon.convert("L").convert("RGB")
    return icon


def main():
    os.makedirs(CATALOG, exist_ok=True)
    os.makedirs(DELIVER, exist_ok=True)
    icons = {}
    for name, palette in VARIANTS.items():
        icon = draw_icon(palette)
        assert icon.size == (1024, 1024) and icon.mode == "RGB", name
        icons[name] = icon
        for dest in (os.path.join(CATALOG, name),
                     os.path.join(DELIVER, name)):
            icon.save(dest, "PNG", optimize=True)
            print(f"{dest}  {icon.size[0]}x{icon.size[1]} {icon.mode} "
                  f"{os.path.getsize(dest)} bytes")

    # Preview sheet: the three variants at 256, plus the light icon
    # at home-screen-ish 120 and 60, on a neutral ground.
    sheet = Image.new("RGB", (3 * 256 + 4 * 24, 256 + 160 + 3 * 24),
                      (128, 128, 128))
    for i, name in enumerate(VARIANTS):
        sheet.paste(icons[name].resize((256, 256), Image.LANCZOS),
                    (24 + i * (256 + 24), 24))
    sheet.paste(icons["AppIcon.png"].resize((120, 120), Image.LANCZOS),
                (24, 256 + 48))
    sheet.paste(icons["AppIcon.png"].resize((60, 60), Image.LANCZOS),
                (24 + 120 + 24, 256 + 48 + 60))
    sheet.paste(icons["AppIcon-Dark.png"].resize((120, 120), Image.LANCZOS),
                (24 + 240, 256 + 48))
    preview = os.path.join(DELIVER, "calender-icon-nodate-preview.png")
    sheet.save(preview, "PNG", optimize=True)
    print(f"{preview}  {sheet.size[0]}x{sheet.size[1]}")


if __name__ == "__main__":
    main()

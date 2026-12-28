#!/usr/bin/env python3
# ---------------------------------------------------------------------------
# Datei:        scripts/logo/make_mdm_logo.py
# Projekt:      RIMPERIO-App
# Autor:        Phydran6
# Version:      2026.12.28.21.00.00
# Beschreibung: Logo von RIMPERIO-MDM aus dem von RIMPERIO-MGMT ableiten:
#               gleiche Wortmarke in Gold, aber grüner statt blauer Grund und
#               ein Handy mit Schild statt des Monitors. So sind die Apps auf
#               dem Handy auf einen Blick zu unterscheiden.
#
# Aufruf:       python3 scripts/logo/make_mdm_logo.py    (braucht Pillow, numpy)
# Schreibt:     assets/icon/mdm_logo.png, mdm_icon_foreground.png und die
#               beiden Bilder in android-agent/src/shared/res
# ---------------------------------------------------------------------------
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
ICON, RES = ROOT / "assets/icon", ROOT / "android-agent/src/shared/res"


def green(img: Image.Image) -> Image.Image:
    """Blau wird Grün, Gold bleibt: umgefärbt wird nur, wo Blau überwiegt."""
    a = np.asarray(img).astype(float)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    w = np.clip((b - np.maximum(r, g * .8)) / 14, 0, 1)
    out = a.copy()
    out[..., 0] = r * (1 - w) + r * .7 * w
    out[..., 1] = g * (1 - w) + np.minimum(b * 1.12 + 4, 255) * w
    out[..., 2] = b * (1 - w) + (g * .75 + b * .33) * w
    return Image.fromarray(out.clip(0, 255).astype("uint8"), "RGBA")


def without_monitor(img: Image.Image, box, free) -> Image.Image:
    """Den Monitor überdecken, Rand weich: Farbe von links und rechts daneben, Struktur aus den leeren Zeilen ``free``."""
    x0, y0, x1, y1 = box
    a = np.asarray(img.convert("RGB")).astype(float)
    left, right = (np.median(a[y0:y1, x:x + 6], (0, 1)) for x in (x0 - 6, x1))
    t = np.linspace(0, 1, x1 - x0)[None, :, None]
    grain = a[free[0]:free[1], x0:x1]
    grain = np.concatenate([grain, grain[::-1], grain])[:y1 - y0] - grain.mean((0, 1))
    fill = Image.fromarray((left * (1 - t) + right * t + grain * .6).clip(0, 255).astype("uint8"))
    mask = Image.new("L", fill.size, 0)
    ImageDraw.Draw(mask).rectangle((5, 5, fill.width - 6, fill.height - 6), fill=255)
    out, alpha = img.copy(), img.getchannel("A")
    out.paste(fill, (x0, y0), mask.filter(ImageFilter.GaussianBlur(3)))
    out.putalpha(alpha)
    return out


def gold(size) -> Image.Image:
    w, h = size
    y, x = np.mgrid[0:h, 0:w]
    t = (x / w * .45 + y / h * .55)
    stops = [(0, (250, 222, 150)), (.35, (222, 172, 88)), (.6, (190, 134, 58)), (.8, (236, 194, 112)), (1, (176, 122, 52))]
    p, c = [s[0] for s in stops], np.array([s[1] for s in stops])
    return Image.fromarray(np.stack([np.interp(t, p, c[:, i]) for i in range(3)], -1).astype("uint8"), "RGB")


def phone(height: int) -> Image.Image:
    """Handy mit Schild und Haken, als Maske vierfach gezeichnet und dann verkleinert."""
    s, H = 4, height * 4
    W = int(H * .6)
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    line = int(H * .05)
    d.rounded_rectangle((0, 0, W - 1, H - 1), int(H * .11), fill=255)
    d.rounded_rectangle((line, line, W - 1 - line, H - 1 - line), int(H * .07), fill=0)
    d.rounded_rectangle((W * .38, H * .895, W * .62, H * .92), int(H * .012), fill=255)
    # Schild wie im Symbol ic_agent.xml: 24er Raster, M12,1 L3,5 v6 c0,5.55 3.84,10.74 9,12 …
    k, ox, oy = H * .62 / 22, W / 2, H * .47
    curve = [(3 + 3 * 3.84 * t * t * (1 - t) + 9 * t ** 3, 11 + 3 * 5.55 * t * (1 - t) ** 2 + 3 * 10.74 * t * t * (1 - t) + 12 * t ** 3)
             for t in np.linspace(0, 1, 40)]
    half = [(12, 1), (3, 5), *curve]
    pts = half + [(24 - x, y) for x, y in reversed(half)]
    d.polygon([(ox + (x - 12) * k, oy + (y - 12) * k) for x, y in pts], fill=255)
    d.line([(ox + (x - 12) * k, oy + (y - 12) * k) for x, y in ((7.3, 12.3), (10.6, 15.6), (16.9, 8.9))], fill=0, width=int(k * 2.3), joint="curve")
    m = m.resize((W // s, height), Image.LANCZOS)
    out = gold(m.size).convert("RGBA")
    out.putalpha(m)
    return out


def make(source: Path, monitor, free, center, height: int) -> Image.Image:
    img = green(without_monitor(Image.open(source).convert("RGBA"), monitor, free))
    sign = phone(height)
    at = (center[0] - sign.width // 2, center[1] - height // 2)
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 190), (at[0] + 2, at[1] + 4), sign.getchannel("A"))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(5)))
    img.alpha_composite(sign, at)
    return img


logo = make(ICON / "rimperio_logo.png", (194, 318, 318, 416), (92, 140), (256, 372), 124)
fore = make(ICON / "icon_foreground.png", (434, 594, 590, 722), (285, 362), (511, 668), 158)
logo.save(ICON / "mdm_logo.png", optimize=True)
fore.save(ICON / "mdm_icon_foreground.png", optimize=True)
logo.resize((288, 288), Image.LANCZOS).save(RES / "drawable-nodpi/logo.webp", quality=90, method=6)
fore.resize((432, 432), Image.LANCZOS).save(RES / "mipmap-xxxhdpi/ic_launcher_foreground.webp", quality=90, method=6)
print("Grund für ic_launcher (colors.xml, icon): #%02X%02X%02X" % green(Image.new("RGBA", (1, 1), "#030B1A")).getpixel((0, 0))[:3])

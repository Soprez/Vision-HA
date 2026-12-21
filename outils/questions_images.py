"""Dessine les figures de la banque intégrée des questions bonus (custom_components/pc_parental/questions_banque/images).

    python outils/questions_images.py

Figures simples, au trait, sur fond clair (comme un manuel), 640 × 360, PNG de quelques kilo-octets. Les noms sont
neutres (« 6e-a.png ») : le nom d'une image ne doit pas donner la réponse.
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

DOSSIER = Path(__file__).resolve().parent.parent / "custom_components" / "pc_parental" / "questions_banque" / "images"
L, H = 640, 360
FOND = (250, 248, 242)
TRAIT = (30, 42, 72)
ACCENT = (214, 90, 48)
DOUX = (120, 130, 150)


def _police(taille: int, gras: bool = False) -> ImageFont.FreeTypeFont:
    nom = "DejaVuSans-Bold.ttf" if gras else "DejaVuSans.ttf"
    for base in ("/usr/share/fonts/truetype/dejavu/", "C:/Windows/Fonts/"):
        try:
            return ImageFont.truetype(base + nom, taille)
        except OSError:
            continue
    return ImageFont.load_default()


def _toile() -> tuple[Image.Image, ImageDraw.ImageDraw]:
    img = Image.new("RGB", (L, H), FOND)
    return img, ImageDraw.Draw(img)


def _texte(d: ImageDraw.ImageDraw, xy, texte: str, taille: int = 24, couleur=TRAIT, centre: bool = True, gras=False):
    f = _police(taille, gras)
    x, y = xy
    if centre:
        g, h_, dr, b = d.textbbox((0, 0), texte, font=f)
        x, y = x - (dr - g) / 2, y - (b - h_) / 2
    d.text((x, y), texte, font=f, fill=couleur)


def _sauver(img: Image.Image, nom: str) -> None:
    DOSSIER.mkdir(parents=True, exist_ok=True)
    img.save(DOSSIER / nom, optimize=True)


def _marque(d, a, b, n=1):
    """Petits traits de codage (côtés égaux) au milieu de [ab]."""
    mx, my = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    ang = math.atan2(b[1] - a[1], b[0] - a[0]) + math.pi / 2
    for i in range(n):
        dec = (i - (n - 1) / 2) * 7
        cx, cy = mx + dec * math.cos(ang - math.pi / 2), my + dec * math.sin(ang - math.pi / 2)
        d.line([(cx - 9 * math.cos(ang), cy - 9 * math.sin(ang)), (cx + 9 * math.cos(ang), cy + 9 * math.sin(ang))],
               fill=ACCENT, width=3)


# ------------------------------------------------------------------ 6e


def fraction_disque():
    img, d = _toile()
    c, r = (320, 180), 140
    for i in range(8):
        a0, a1 = -90 + i * 45, -90 + (i + 1) * 45
        d.pieslice([c[0] - r, c[1] - r, c[0] + r, c[1] + r], a0, a1, fill=ACCENT if i < 3 else FOND, outline=TRAIT, width=3)
    _sauver(img, "6e-a.png")


def angle_aigu():
    img, d = _toile()
    o = (170, 290)
    d.line([o, (520, 290)], fill=TRAIT, width=4)
    a = math.radians(40)
    d.line([o, (o[0] + 360 * math.cos(a), o[1] - 360 * math.sin(a))], fill=TRAIT, width=4)
    d.arc([o[0] - 70, o[1] - 70, o[0] + 70, o[1] + 70], -40, 0, fill=ACCENT, width=4)
    _sauver(img, "6e-b.png")


def triangle_equilateral():
    img, d = _toile()
    a, b = (200, 310), (440, 310)
    c = (320, 310 - 240 * math.sqrt(3) / 2)
    d.polygon([a, b, c], outline=TRAIT, width=4)
    for p, q in ((a, b), (b, c), (c, a)):
        _marque(d, p, q, 2)
    _sauver(img, "6e-c.png")


def droite_graduee():
    img, d = _toile()
    y, x0, x1 = 200, 70, 570
    d.line([(40, y), (600, y)], fill=TRAIT, width=3)
    d.polygon([(600, y), (588, y - 7), (588, y + 7)], fill=TRAIT)
    for i in range(11):
        x = x0 + i * (x1 - x0) / 10
        haut = 18 if i in (0, 10) else 10
        d.line([(x, y - haut), (x, y + haut)], fill=TRAIT, width=3 if i in (0, 10) else 2)
    _texte(d, (x0, y + 40), "2", 28)
    _texte(d, (x1, y + 40), "3", 28)
    xa = x0 + 5 * (x1 - x0) / 10
    d.ellipse([xa - 7, y - 7, xa + 7, y + 7], fill=ACCENT)
    _texte(d, (xa, y - 45), "A", 30, ACCENT, gras=True)
    _sauver(img, "6e-d.png")


def rectangle():
    img, d = _toile()
    d.rectangle([150, 100, 490, 270], outline=TRAIT, width=4)
    _sauver(img, "6e-e.png")


# ------------------------------------------------------------------ 5e


def triangle_angles():
    img, d = _toile()
    a, b = (170, 320), (470, 320)
    # Angles en A = 50°, en B = 70° : C à l'intersection.
    ta, tb = math.tan(math.radians(50)), math.tan(math.radians(70))
    xc = (a[0] * ta + b[0] * tb) / (ta + tb)
    c = (xc, a[1] - (xc - a[0]) * ta)
    d.polygon([a, b, c], outline=TRAIT, width=4)
    d.arc([a[0] - 60, a[1] - 60, a[0] + 60, a[1] + 60], -50, 0, fill=ACCENT, width=3)
    d.arc([b[0] - 60, b[1] - 60, b[0] + 60, b[1] + 60], 180, 250, fill=ACCENT, width=3)
    d.arc([c[0] - 40, c[1] - 40, c[0] + 40, c[1] + 40], 50, 110, fill=DOUX, width=3)
    _texte(d, (a[0] + 95, a[1] - 22), "50°", 24, ACCENT)
    _texte(d, (b[0] - 92, b[1] - 22), "70°", 24, ACCENT)
    _texte(d, (c[0], c[1] + 62), "?", 28, DOUX, gras=True)
    _sauver(img, "5e-a.png")


def parallelogramme():
    img, d = _toile()
    d.polygon([(140, 270), (440, 270), (520, 100), (220, 100)], outline=TRAIT, width=4)
    _sauver(img, "5e-b.png")


def diagramme_barres():
    img, d = _toile()
    mois, valeurs = ("Janv.", "Févr.", "Mars", "Avril"), (55, 40, 85, 62)
    base, haut = 300, 230
    d.line([(80, base), (590, base)], fill=TRAIT, width=3)
    d.line([(80, base), (80, 50)], fill=TRAIT, width=3)
    for g in (25, 50, 75, 100):
        yy = base - g / 100 * haut
        d.line([(76, yy), (590, yy)], fill=(225, 222, 214), width=1)
        _texte(d, (52, yy), str(g), 16, DOUX)
    for i, (m, v) in enumerate(zip(mois, valeurs)):
        x = 130 + i * 120
        d.rectangle([x, base - v / 100 * haut, x + 70, base], fill=(70, 120, 190), outline=TRAIT, width=2)
        _texte(d, (x + 35, base + 24), m, 20)
    _texte(d, (330, 28), "Pluie (mm)", 20, DOUX)
    _sauver(img, "5e-c.png")


def circuit_serie():
    img, d = _toile()
    g, h_, dr, b = 120, 80, 520, 290
    d.rectangle([g, h_, dr, b], outline=TRAIT, width=4)
    # Pile à gauche (coupe le trait).
    d.rectangle([g - 6, 160, g + 6, 210], fill=FOND)
    d.line([(g - 30, 170), (g + 30, 170)], fill=TRAIT, width=5)
    d.line([(g - 16, 200), (g + 16, 200)], fill=TRAIT, width=5)
    _texte(d, (g - 48, 185), "+", 24)
    # Deux lampes en haut, sur le même fil.
    for cx in (260, 400):
        d.ellipse([cx - 26, h_ - 26, cx + 26, h_ + 26], fill=FOND, outline=TRAIT, width=4)
        k = 26 / math.sqrt(2)
        d.line([(cx - k, h_ - k), (cx + k, h_ + k)], fill=TRAIT, width=3)
        d.line([(cx - k, h_ + k), (cx + k, h_ - k)], fill=TRAIT, width=3)
    # Interrupteur fermé en bas.
    d.ellipse([310, b - 6, 322, b + 6], fill=TRAIT)
    _sauver(img, "5e-d.png")


# ------------------------------------------------------------------ 4e


def triangle_rectangle():
    img, d = _toile()
    u = 55
    a, b, c = (170, 300), (170 + 4 * u, 300), (170, 300 - 3 * u)
    d.polygon([a, b, c], outline=TRAIT, width=4)
    d.rectangle([a[0], a[1] - 22, a[0] + 22, a[1]], outline=ACCENT, width=3)
    _texte(d, ((a[0] + b[0]) / 2, a[1] + 26), "4 cm", 24)
    _texte(d, (a[0] - 50, (a[1] + c[1]) / 2), "3 cm", 24)
    _texte(d, ((b[0] + c[0]) / 2 + 40, (b[1] + c[1]) / 2 - 20), "?", 30, ACCENT, gras=True)
    _sauver(img, "4e-a.png")


def _repere(d, x0, y0, u, nx, ny):
    for i in range(nx + 1):
        d.line([(x0 + i * u, y0), (x0 + i * u, y0 - ny * u)], fill=(225, 222, 214), width=1)
    for j in range(ny + 1):
        d.line([(x0, y0 - j * u), (x0 + nx * u, y0 - j * u)], fill=(225, 222, 214), width=1)
    d.line([(x0, y0), (x0 + nx * u + 12, y0)], fill=TRAIT, width=3)
    d.line([(x0, y0), (x0, y0 - ny * u - 12)], fill=TRAIT, width=3)
    for i in range(1, nx + 1):
        _texte(d, (x0 + i * u, y0 + 18), str(i), 16, DOUX)
    for j in range(1, ny + 1):
        _texte(d, (x0 - 18, y0 - j * u), str(j), 16, DOUX)
    _texte(d, (x0 - 14, y0 + 16), "0", 16, DOUX)


def proportionnalite():
    img, d = _toile()
    x0, y0, u = 200, 330, 40
    _repere(d, x0, y0, u, 6, 7)
    d.line([(x0, y0), (x0 + 7 / 3 * u, y0 - 7 * u)], fill=ACCENT, width=4)
    d.ellipse([x0 + 2 * u - 6, y0 - 6 * u - 6, x0 + 2 * u + 6, y0 - 6 * u + 6], fill=TRAIT)
    _sauver(img, "4e-b.png")


# ------------------------------------------------------------------ 3e


def thales():
    img, d = _toile()
    a = (110, 60)
    b, c = (110 + 120, 60 + 270), (110 + 470, 60 + 270)
    m = (a[0] + (b[0] - a[0]) / 3, a[1] + (b[1] - a[1]) / 3)
    n = (a[0] + (c[0] - a[0]) / 3, a[1] + (c[1] - a[1]) / 3)
    d.polygon([a, b, c], outline=TRAIT, width=4)
    d.line([m, n], fill=ACCENT, width=4)
    for p, nom, dx, dy in ((a, "A", -10, -22), (b, "B", -22, 14), (c, "C", 18, 14), (m, "M", -26, 0), (n, "N", 22, -6)):
        _texte(d, (p[0] + dx, p[1] + dy), nom, 24, gras=True)
    _texte(d, ((a[0] + m[0]) / 2 - 62, (a[1] + m[1]) / 2 + 4), "AM = 2", 20, DOUX)
    _texte(d, ((m[0] + b[0]) / 2 - 78, (m[1] + b[1]) / 2 + 30), "AB = 6", 20, DOUX)
    _texte(d, ((m[0] + n[0]) / 2, m[1] + 22), "MN = 3", 20, ACCENT)
    _texte(d, ((b[0] + c[0]) / 2, b[1] - 20), "BC = ?", 20, DOUX)
    _sauver(img, "3e-a.png")


def affine():
    img, d = _toile()
    x0, y0, u = 220, 330, 42
    _repere(d, x0, y0, u, 5, 7)
    d.line([(x0, y0 - u), (x0 + 3 * u, y0 - 7 * u)], fill=ACCENT, width=4)
    for x in (0, 1, 2):
        d.ellipse([x0 + x * u - 6, y0 - (2 * x + 1) * u - 6, x0 + x * u + 6, y0 - (2 * x + 1) * u + 6], fill=TRAIT)
    _sauver(img, "3e-b.png")


# ------------------------------------------------------------------ CM1, CM2 (2.5.12.48)


def horloge():
    """Une horloge à aiguilles : 3 h 45 (petite aiguille presque sur le 4)."""
    img, d = _toile()
    c, r = (320, 180), 150
    d.ellipse([c[0] - r, c[1] - r, c[0] + r, c[1] + r], outline=TRAIT, width=5)
    for i in range(60):
        a = math.radians(i * 6 - 90)
        r0 = r - (18 if i % 5 == 0 else 8)
        d.line([(c[0] + r0 * math.cos(a), c[1] + r0 * math.sin(a)), (c[0] + (r - 3) * math.cos(a), c[1] + (r - 3) * math.sin(a))],
               fill=TRAIT, width=4 if i % 5 == 0 else 1)
    for h in range(1, 13):
        a = math.radians(h * 30 - 90)
        _texte(d, (c[0] + (r - 40) * math.cos(a), c[1] + (r - 40) * math.sin(a)), str(h), 24)
    # Les aiguilles passent au-dessus des chiffres, la grande s'arrête avant eux.
    a = math.radians((3 + 45 / 60) * 30 - 90)
    d.line([c, (c[0] + 70 * math.cos(a), c[1] + 70 * math.sin(a))], fill=TRAIT, width=9)
    a = math.radians(45 * 6 - 90)
    d.line([c, (c[0] + 92 * math.cos(a), c[1] + 92 * math.sin(a))], fill=ACCENT, width=5)
    d.ellipse([c[0] - 8, c[1] - 8, c[0] + 8, c[1] + 8], fill=TRAIT)
    _sauver(img, "cm1-a.png")


def fraction_bande():
    """Une bande partagée en 5, dont 2 parts coloriées."""
    img, d = _toile()
    x0, y0, w, h = 95, 130, 450, 100
    for i in range(5):
        d.rectangle([x0 + i * w / 5, y0, x0 + (i + 1) * w / 5, y0 + h], fill=ACCENT if i < 2 else FOND, outline=TRAIT, width=4)
    _sauver(img, "cm1-b.png")


def angle_droit():
    img, d = _toile()
    o = (200, 290)
    d.line([o, (500, 290)], fill=TRAIT, width=4)
    d.line([o, (200, 50)], fill=TRAIT, width=4)
    d.line([(200, 250), (240, 250), (240, 290)], fill=ACCENT, width=4)
    _sauver(img, "cm1-c.png")


def symetrie():
    """Un axe en pointillés, un triangle de chaque côté : celui de droite est le symétrique de celui de gauche."""
    img, d = _toile()
    d.line([(320, 20), (320, 340)], fill=DOUX, width=3)
    for y in range(20, 340, 22):
        d.line([(320, y), (320, y + 11)], fill=FOND, width=4)
    gauche = [(300, 80), (300, 200), (200, 200)]
    d.polygon(gauche, outline=TRAIT, width=4, fill=(236, 214, 200))
    d.polygon([(340, 80), (340, 200), (440, 200)], outline=TRAIT, width=4)
    _sauver(img, "cm1-d.png")


def droite_decimale():
    img, d = _toile()
    y, x0, x1 = 200, 70, 570
    d.line([(40, y), (600, y)], fill=TRAIT, width=3)
    d.polygon([(600, y), (588, y - 7), (588, y + 7)], fill=TRAIT)
    for i in range(11):
        x = x0 + i * (x1 - x0) / 10
        haut = 18 if i in (0, 10) else 10
        d.line([(x, y - haut), (x, y + haut)], fill=TRAIT, width=3 if i in (0, 10) else 2)
    _texte(d, (x0, y + 40), "1", 28)
    _texte(d, (x1, y + 40), "2", 28)
    xa = x0 + 3 * (x1 - x0) / 10
    d.ellipse([xa - 7, y - 7, xa + 7, y + 7], fill=ACCENT)
    _texte(d, (xa, y - 45), "B", 30, ACCENT, gras=True)
    _sauver(img, "cm2-a.png")


def aire_carreaux():
    """Une figure en L sur quadrillage : 8 carreaux."""
    img, d = _toile()
    u, x0, y0 = 40, 160, 60
    for i in range(9):
        d.line([(x0 + i * u, y0), (x0 + i * u, y0 + 6 * u)], fill=(214, 218, 226), width=1)
    for j in range(7):
        d.line([(x0, y0 + j * u), (x0 + 8 * u, y0 + j * u)], fill=(214, 218, 226), width=1)
    cases = [(1, 1), (1, 2), (1, 3), (1, 4), (2, 4), (3, 4), (4, 4), (2, 3)]
    for cx, cy in cases:
        d.rectangle([x0 + cx * u, y0 + cy * u, x0 + (cx + 1) * u, y0 + (cy + 1) * u], fill=ACCENT, outline=TRAIT, width=2)
    _sauver(img, "cm2-b.png")


def rectangle_cotes():
    img, d = _toile()
    d.rectangle([130, 110, 510, 250], outline=TRAIT, width=4)
    _texte(d, (320, 85), "8 cm", 26)
    _texte(d, (560, 180), "3 cm", 26)
    _sauver(img, "cm2-c.png")


def pave():
    img, d = _toile()
    a, b, c, e = (170, 140), (420, 140), (420, 300), (170, 300)
    dx, dy = 90, -70
    d.polygon([a, b, c, e], outline=TRAIT, width=4)
    d.line([a, (a[0] + dx, a[1] + dy), (b[0] + dx, b[1] + dy), b], fill=TRAIT, width=4)
    d.line([(b[0] + dx, b[1] + dy), (c[0] + dx, c[1] + dy), c], fill=TRAIT, width=4)
    for t in range(0, 100, 14):
        p0 = (e[0] + dx * t / 100, e[1] + dy * t / 100)
        p1 = (e[0] + dx * (t + 7) / 100, e[1] + dy * (t + 7) / 100)
        d.line([p0, p1], fill=DOUX, width=3)
    for t in range(0, 100, 7):
        p0 = (e[0] + dx + (c[0] - e[0]) * t / 100, e[1] + dy)
        p1 = (e[0] + dx + (c[0] - e[0]) * min(100, t + 3.5) / 100, e[1] + dy)
        d.line([p0, p1], fill=DOUX, width=3)
    _sauver(img, "cm2-d.png")


if __name__ == "__main__":
    for f in (fraction_disque, angle_aigu, triangle_equilateral, droite_graduee, rectangle, triangle_angles,
              parallelogramme, diagramme_barres, circuit_serie, triangle_rectangle, proportionnalite, thales, affine,
              horloge, fraction_bande, angle_droit, symetrie, droite_decimale, aire_carreaux, rectangle_cotes, pave):
        f()
    print(sorted(p.name for p in DOSSIER.glob("*.png")))

"""Illustrations des leçons (aide « notion ») montrées à droite de la question, tant que la notion n'est pas acquise.

Une figure par notion, au trait, sur fond clair, 480 × 320. Elles montrent la règle avec des lettres (L, l, a, b…),
jamais avec les nombres d'une question : elles ne donnent pas de réponse. Noms « l-<notion>.png ».
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from questions_images import ACCENT, DOUX, FOND, TRAIT, _texte  # noqa: E402

DOSSIER = Path(__file__).resolve().parent.parent.parent / "custom_components" / "pc_parental" / "questions_banque" / "images"
L, H = 480, 320
CLAIR = (247, 226, 214)


def _toile():
    img = Image.new("RGB", (L, H), FOND)
    return img, ImageDraw.Draw(img)


def _sauver(img, nom: str) -> str:
    DOSSIER.mkdir(parents=True, exist_ok=True)
    img.save(DOSSIER / nom)
    return nom


def _formule(d, texte: str, y: int = 288):
    _texte(d, (L / 2, y), texte, 24, gras=True)


def _angle_droit(d, x, y, sx=1, sy=-1, c=16):
    d.line([(x + sx * c, y), (x + sx * c, y + sy * c), (x, y + sy * c)], fill=TRAIT, width=2)


def rectangle():
    img, d = _toile()
    x0, y0, x1, y1 = 60, 50, 320, 220
    d.rectangle([x0, y0, x1, y1], fill=CLAIR, outline=TRAIT, width=4)
    _texte(d, ((x0 + x1) / 2, y1 + 22), "L (longueur)", 20, ACCENT, gras=True)
    _texte(d, (x1 + 75, (y0 + y1) / 2), "l (largeur)", 20, ACCENT, gras=True)
    _texte(d, ((x0 + x1) / 2, (y0 + y1) / 2 - 16), "Aire = L × l", 22, gras=True)
    _texte(d, ((x0 + x1) / 2, (y0 + y1) / 2 + 18), "Périmètre = 2 × (L + l)", 18)
    return _sauver(img, "l-rectangle.png")


def carre():
    img, d = _toile()
    x0, y0, c = 160, 40, 180
    d.rectangle([x0, y0, x0 + c, y0 + c], fill=CLAIR, outline=TRAIT, width=4)
    _texte(d, (x0 + c / 2, y0 + c + 20), "c (côté)", 20, ACCENT, gras=True)
    _texte(d, (x0 + c / 2, y0 + c / 2 - 14), "Aire = c × c", 22, gras=True)
    _texte(d, (x0 + c / 2, y0 + c / 2 + 18), "Périmètre = 4 × c", 18)
    return _sauver(img, "l-carre.png")


def triangle_aire():
    img, d = _toile()
    a, b, s = (70, 230), (410, 230), (290, 50)
    d.polygon([a, b, s], fill=CLAIR, outline=TRAIT)
    d.line([a, b, s, a], fill=TRAIT, width=4)
    d.line([s, (s[0], 230)], fill=ACCENT, width=3)
    _angle_droit(d, s[0], 230)
    _texte(d, (s[0] + 18, 140), "h", 24, ACCENT, gras=True)
    _texte(d, (240, 252), "b (base)", 20, ACCENT, gras=True)
    _formule(d, "Aire = b × h ÷ 2")
    return _sauver(img, "l-triangle-aire.png")


def triangle_angles():
    img, d = _toile()
    a, b, s = (60, 230), (420, 230), (180, 50)
    d.line([a, b, s, a], fill=TRAIT, width=4)
    import math

    def arc(p, q1, q2, r=34):
        a1 = math.degrees(math.atan2(q1[1] - p[1], q1[0] - p[0]))
        a2 = math.degrees(math.atan2(q2[1] - p[1], q2[0] - p[0]))
        lo, hi = sorted((a1, a2))
        if hi - lo > 180:
            lo, hi = hi, lo + 360
        d.arc([p[0] - r, p[1] - r, p[0] + r, p[1] + r], lo, hi, fill=ACCENT, width=4)

    arc(a, b, s)
    arc(b, a, s)
    arc(s, a, b)
    _texte(d, (a[0] + 44, a[1] - 18), "a", 22, ACCENT, gras=True)
    _texte(d, (b[0] - 44, b[1] - 16), "b", 22, ACCENT, gras=True)
    _texte(d, (s[0] + 4, s[1] + 46), "c", 22, ACCENT, gras=True)
    _formule(d, "a + b + c = 180°")
    return _sauver(img, "l-triangle-angles.png")


def pave():
    img, d = _toile()
    x0, y0, w, h, dx, dy = 110, 100, 220, 130, 60, -50
    face = [(x0, y0), (x0 + w, y0), (x0 + w, y0 + h), (x0, y0 + h)]
    d.polygon(face, fill=CLAIR)
    d.line(face + [face[0]], fill=TRAIT, width=4)
    haut = [(x0, y0), (x0 + dx, y0 + dy), (x0 + w + dx, y0 + dy), (x0 + w, y0)]
    d.line(haut, fill=TRAIT, width=4)
    d.line([(x0 + w + dx, y0 + dy), (x0 + w + dx, y0 + dy + h), (x0 + w, y0 + h)], fill=TRAIT, width=4)
    _texte(d, (x0 + w / 2, y0 + h + 20), "L", 22, ACCENT, gras=True)
    _texte(d, (x0 + w + dx / 2 + 14, y0 + h + dy / 2 + 12), "l", 22, ACCENT, gras=True)
    _texte(d, (x0 - 18, y0 + h / 2), "h", 22, ACCENT, gras=True)
    _formule(d, "Volume = L × l × h")
    return _sauver(img, "l-pave.png")


def pythagore():
    img, d = _toile()
    a, b, c = (90, 230), (390, 230), (90, 50)
    d.polygon([a, b, c], fill=CLAIR)
    d.line([a, b, c, a], fill=TRAIT, width=4)
    _angle_droit(d, a[0], a[1], sx=1, sy=-1, c=20)
    _texte(d, (240, 252), "a", 24, ACCENT, gras=True)
    _texte(d, (68, 140), "b", 24, ACCENT, gras=True)
    _texte(d, (330, 92), "c (hypoténuse)", 20, ACCENT, gras=True)
    _formule(d, "c² = a² + b²")
    return _sauver(img, "l-pythagore.png")


def relatifs():
    img, d = _toile()
    y = 150
    d.line([(30, y), (450, y)], fill=TRAIT, width=3)
    d.polygon([(450, y), (436, y - 8), (436, y + 8)], fill=TRAIT)
    for i in range(-5, 6):
        x = 240 + i * 38
        d.line([(x, y - 10), (x, y + 10)], fill=TRAIT, width=3 if i == 0 else 2)
        if i in (-4, -2, 0, 2, 4):
            _texte(d, (x, y + 28), f"{i}" if i <= 0 else f"+{i}", 18, ACCENT if i == 0 else TRAIT, gras=i == 0)
    _texte(d, (130, 90), "négatifs", 20, DOUX)
    _texte(d, (350, 90), "positifs", 20, DOUX)
    _formule(d, "(−) × (−) = +    (+) × (−) = −", 260)
    return _sauver(img, "l-relatifs.png")


def phrase():
    """Une phrase d'exemple hors du corpus des questions : elle montre la méthode, pas une réponse."""
    img, d = _toile()
    groupes = [("La pluie", "Sujet", "qui est-ce qui ?"), ("mouille", "Verbe", "change avec hier"),
               ("la route", "COD", "… quoi ?")]
    x = 30
    for mot, fonction, question in groupes:
        w = 120 if fonction != "COD" else 130
        d.rounded_rectangle([x, 90, x + w, 150], radius=10, fill=CLAIR, outline=TRAIT, width=3)
        _texte(d, (x + w / 2, 120), mot, 22, gras=True)
        _texte(d, (x + w / 2, 175), fonction, 20, ACCENT, gras=True)
        _texte(d, (x + w / 2, 205), question, 15, DOUX)
        x += w + 15
    _texte(d, (L / 2, 50), "Analyser une phrase", 22, gras=True)
    _formule(d, "CC : où ? quand ? comment ?", 268)
    return _sauver(img, "l-phrase.png")


# La leçon illustrée de chaque type de question (même clé que maths.AIDES) et de l'analyse de phrase.
FIGURES = {
    "perimetre_rectangle": rectangle, "aire_rectangle": rectangle, "aire_carre": carre, "perimetre_carre": carre,
    "aire_triangle": triangle_aire, "angles_triangle": triangle_angles, "volume_pave": pave, "pythagore": pythagore,
    "relatifs_add": relatifs, "relatifs_sous": relatifs, "relatifs_mul": relatifs,
    "analyse": phrase,
}
_FAITES: dict[str, str] = {}


def image(cle: str) -> str:
    """Le nom de l'illustration d'une notion (dessinée une fois), ou « »."""
    f = FIGURES.get(cle)
    if not f:
        return ""
    if f.__name__ not in _FAITES:
        _FAITES[f.__name__] = f()
    return _FAITES[f.__name__]

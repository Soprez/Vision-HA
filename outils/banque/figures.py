"""Questions illustrées générées : horloges, fractions coloriées, drapeaux de l'Union européenne, points d'un repère.

Dessine les figures (style de outils/questions_images.py : au trait, fond clair, 640 × 360) et rend les questions
qui les citent. Noms d'images neutres et numérotés (« g-cm1-03.png ») : le nom ne donne jamais la réponse.
"""
from __future__ import annotations

import math
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from questions_images import ACCENT, DOUX, FOND, TRAIT, _texte, _toile, _police  # noqa: E402

from .commun import Q  # noqa: E402

DOSSIER = Path(__file__).resolve().parent.parent.parent / "custom_components" / "pc_parental" / "questions_banque" / "images"
_ECRITES: list[str] = []


def _sauver(img, nom: str) -> str:
    DOSSIER.mkdir(parents=True, exist_ok=True)
    img.save(DOSSIER / nom)
    _ECRITES.append(nom)
    return nom


def _nom(niveau: str, compteur: list[int]) -> str:
    compteur[0] += 1
    return f"g-{niveau}-{compteur[0]:02d}.png"


# ------------------------------------------------------------------ horloge (CM1)


def horloge(h: int, m: int, nom: str) -> str:
    img, d = _toile()
    cx, cy, R = 320, 180, 150
    d.ellipse([cx - R, cy - R, cx + R, cy + R], outline=TRAIT, width=6, fill=(255, 255, 255))
    for i in range(60):
        a = math.radians(i * 6 - 90)
        r1 = R - (16 if i % 5 == 0 else 8)
        d.line([(cx + r1 * math.cos(a), cy + r1 * math.sin(a)), (cx + (R - 4) * math.cos(a), cy + (R - 4) * math.sin(a))],
               fill=TRAIT, width=4 if i % 5 == 0 else 1)
    for n in range(1, 13):
        a = math.radians(n * 30 - 90)
        _texte(d, (cx + (R - 38) * math.cos(a), cy + (R - 38) * math.sin(a)), str(n), 24, gras=True)
    ah = math.radians((h % 12) * 30 + m * 0.5 - 90)
    am = math.radians(m * 6 - 90)
    d.line([(cx, cy), (cx + 75 * math.cos(ah), cy + 75 * math.sin(ah))], fill=TRAIT, width=10)
    d.line([(cx, cy), (cx + 120 * math.cos(am), cy + 120 * math.sin(am))], fill=ACCENT, width=6)
    d.ellipse([cx - 8, cy - 8, cx + 8, cy + 8], fill=TRAIT)
    return _sauver(img, nom)


def _heure(h, m):
    return f"{h} h {m:02d}"


def horloges(r, niveau, compteur) -> list[Q]:
    sortie = []
    vus = set()
    while len(sortie) < 12:
        h, m = r.randint(1, 11), r.choice([0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55])
        if (h, m) in vus:
            continue
        vus.add((h, m))
        nom = horloge(h, m, _nom(niveau, compteur))
        # Erreurs typiques : aiguilles inversées, heure voisine, minutes lues sur les chiffres.
        inv_h = (m // 5) or 12
        inv_m = (h % 12) * 5
        faux = {_heure(inv_h, inv_m), _heure(h % 12 + 1, m), _heure(h, (m + 15) % 60), _heure(h, (m // 5) if m else 12)}
        faux.discard(_heure(h, m))
        faux = sorted(faux)[:3]
        sortie.append(Q("Quelle heure indique cette horloge (le matin) ?", _heure(h, m), faux, img=nom,
                        x=f"La petite aiguille donne l'heure ({h}) ; la grande donne les minutes : chaque chiffre vaut 5 min, "
                        f"elle montre le {m // 5 or 12}, donc {m} min." if m else
                        f"La petite aiguille donne l'heure ({h}) ; la grande est sur le 12, donc pile : {h} h 00."))
    return sortie


# ------------------------------------------------------------------ fraction coloriée (CM1, CM2)


def bande(num: int, den: int, nom: str) -> str:
    img, d = _toile()
    x0, y0, lo, ha = 60, 130, 520, 100
    pas = lo / den
    for i in range(den):
        fill = ACCENT if i < num else (255, 255, 255)
        d.rectangle([x0 + i * pas, y0, x0 + (i + 1) * pas, y0 + ha], fill=fill, outline=TRAIT, width=3)
    return _sauver(img, nom)


def fractions(r, niveau, compteur) -> list[Q]:
    sortie, vus = [], set()
    dens = [2, 3, 4, 5, 6, 8] if niveau == "cm1" else [5, 6, 7, 8, 9, 10, 12]
    while len(sortie) < 10:
        den = r.choice(dens)
        num = r.randint(1, den - 1)
        if (num, den) in vus:
            continue
        vus.add((num, den))
        nom = bande(num, den, _nom(niveau, compteur))
        faux = {f"{den - num}/{den}", f"{num}/{den + 1}", f"{den}/{num}", f"{num}/{den - num}" if den - num != num else f"{num + 1}/{den}"}
        faux.discard(f"{num}/{den}")
        sortie.append(Q("Quelle fraction de la bande est coloriée ?", f"{num}/{den}", sorted(faux)[:3], img=nom,
                        x=f"La bande est partagée en {den} parts égales (le dénominateur) et {num} sont coloriées (le numérateur) : {num}/{den}."))
    return sortie


# ------------------------------------------------------------------ drapeaux de l'UE (CM2)

BLEU, BLANC, ROUGE = (0, 85, 164), (255, 255, 255), (239, 65, 53)
VERT, NOIR, JAUNE, OR, ORANGE = (0, 146, 70), (20, 20, 20), (253, 218, 36), (255, 206, 0), (255, 136, 62)
# (pays, sens, bandes) : drapeaux à trois bandes, sans armoiries ni motif.
DRAPEAUX = [
    ("La France", "v", (BLEU, BLANC, ROUGE)),
    ("L'Italie", "v", (VERT, BLANC, ROUGE)),
    ("La Belgique", "v", (NOIR, JAUNE, ROUGE)),
    ("L'Irlande", "v", (VERT, BLANC, ORANGE)),
    ("La Roumanie", "v", ((0, 43, 127), (252, 209, 22), (206, 17, 38))),
    ("L'Allemagne", "h", (NOIR, (221, 0, 0), OR)),
    ("Les Pays-Bas", "h", ((174, 28, 40), BLANC, (33, 70, 139))),
    ("L'Autriche", "h", ((200, 16, 46), BLANC, (200, 16, 46))),
    ("La Hongrie", "h", ((206, 41, 57), BLANC, (71, 112, 80))),
    ("La Bulgarie", "h", (BLANC, (0, 150, 110), (214, 38, 18))),
    ("La Lituanie", "h", ((253, 185, 19), (0, 106, 68), (193, 39, 45))),
    ("L'Estonie", "h", ((0, 114, 206), NOIR, BLANC)),
]

X_DRAPEAU = {
    "La France": "Trois bandes verticales bleu, blanc, rouge : le drapeau tricolore de la France.",
    "L'Italie": "Trois bandes verticales vert, blanc, rouge : l'Italie (la France a du bleu à la place du vert).",
    "La Belgique": "Trois bandes verticales noir, jaune, rouge : la Belgique (l'Allemagne a les mêmes couleurs, mais à l'horizontale).",
    "L'Irlande": "Trois bandes verticales vert, blanc, orange : l'Irlande (l'Italie a du rouge à la place de l'orange).",
    "La Roumanie": "Trois bandes verticales bleu, jaune, rouge : la Roumanie.",
    "L'Allemagne": "Trois bandes horizontales noir, rouge, or : l'Allemagne (la Belgique a des couleurs proches, mais à la verticale).",
    "Les Pays-Bas": "Trois bandes horizontales rouge, blanc, bleu : les Pays-Bas.",
    "L'Autriche": "Rouge, blanc, rouge à l'horizontale : l'Autriche.",
    "La Hongrie": "Trois bandes horizontales rouge, blanc, vert : la Hongrie.",
    "La Bulgarie": "Trois bandes horizontales blanc, vert, rouge : la Bulgarie (la Hongrie a l'ordre rouge, blanc, vert).",
    "La Lituanie": "Trois bandes horizontales jaune, vert, rouge : la Lituanie.",
    "L'Estonie": "Trois bandes horizontales bleu, noir, blanc : l'Estonie.",
}


def drapeau(sens, bandes, nom: str) -> str:
    img, d = _toile()
    x0, y0, lo, ha = 170, 80, 300, 200
    for i, c in enumerate(bandes):
        if sens == "v":
            d.rectangle([x0 + i * lo / 3, y0, x0 + (i + 1) * lo / 3, y0 + ha], fill=c)
        else:
            d.rectangle([x0, y0 + i * ha / 3, x0 + lo, y0 + (i + 1) * ha / 3], fill=c)
    d.rectangle([x0, y0, x0 + lo, y0 + ha], outline=DOUX, width=2)
    return _sauver(img, nom)


def drapeaux(r, niveau, compteur) -> list[Q]:
    sortie = []
    pays = [p for p, _, _ in DRAPEAUX]
    for p, sens, bandes in DRAPEAUX:
        nom = drapeau(sens, bandes, _nom(niveau, compteur))
        autres = [x for x in pays if x != p]
        r.shuffle(autres)
        sortie.append(Q("De quel pays de l'Union européenne est ce drapeau ?", p, autres[:3], img=nom, theme="Géographie",
                        x=f"{X_DRAPEAU[p]}"))
    return sortie


# ------------------------------------------------------------------ points dans un repère (5e)


def repere(points, nom: str) -> str:
    img, d = _toile()
    cx, cy, u = 320, 180, 30
    for i in range(-6, 7):
        d.line([(cx + i * u, cy - 5 * u), (cx + i * u, cy + 5 * u)], fill=(225, 225, 225), width=1)
    for j in range(-5, 6):
        d.line([(cx - 6 * u, cy + j * u), (cx + 6 * u, cy + j * u)], fill=(225, 225, 225), width=1)
    d.line([(cx - 6 * u, cy), (cx + 6 * u + 10, cy)], fill=TRAIT, width=2)
    d.line([(cx, cy + 5 * u), (cx, cy - 5 * u - 10)], fill=TRAIT, width=2)
    for i in range(-6, 7):
        if i:
            _texte(d, (cx + i * u, cy + 12), str(i), 12, couleur=DOUX)
    for j in range(-5, 6):
        if j:
            _texte(d, (cx - 14, cy - j * u), str(j), 12, couleur=DOUX)
    for lettre, (x, y) in points:
        px, py = cx + x * u, cy - y * u
        d.line([(px - 6, py - 6), (px + 6, py + 6)], fill=ACCENT, width=3)
        d.line([(px - 6, py + 6), (px + 6, py - 6)], fill=ACCENT, width=3)
        _texte(d, (px + 14, py - 14), lettre, 20, couleur=ACCENT, gras=True)
    return _sauver(img, nom)


def reperes(r, niveau, compteur) -> list[Q]:
    sortie = []
    for _ in range(8):
        while True:
            x, y = r.randint(-5, 5), r.randint(-4, 4)
            if x and y and abs(x) != abs(y):
                break
        nom = repere([("A", (x, y))], _nom(niveau, compteur))
        bon = f"({x} ; {y})".replace("-", "−")
        faux = [f"({y} ; {x})", f"({-x} ; {y})", f"({x} ; {-y})"]
        sortie.append(Q("Quelles sont les coordonnées du point A ?", bon, [f.replace("-", "−") for f in faux], img=nom,
                        x=f"On lit d'abord l'abscisse sur l'axe horizontal ({x}), puis l'ordonnée sur l'axe vertical ({y}) : A{bon}.".replace("-", "−")))
    return sortie


PAR_NIVEAU = {
    "cm1": [horloges, fractions],
    "cm2": [fractions, drapeaux],
    "5e": [reperes],
}


def generer(niveau: str) -> list[Q]:
    r = random.Random(f"figures-{niveau}")
    compteur = [0]
    sortie: list[Q] = []
    for f in PAR_NIVEAU.get(niveau, []):
        sortie += f(r, niveau, compteur)
    return sortie

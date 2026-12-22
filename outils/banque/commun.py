"""Outils partagés des générateurs de la banque : fiche de question, écriture des nombres, mauvais choix."""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from fractions import Fraction


@dataclass
class Q:
    q: str
    r: str
    faux: list[str]
    img: str = ""
    theme: str = ""
    x: str = ""  # explication courte, montrée après la réponse (« pourquoi »)
    aide: str = ""  # la notion (règle, formule) montrée à côté de la question tant qu'elle n'est pas acquise
    aide_img: str = ""  # l'illustration de cette notion (outils/banque/lecons.py), montrée avec elle
    extra: dict = field(default_factory=dict)


def pgcd(a: int, b: int) -> int:
    return math.gcd(a, b)


def nb(x) -> str:
    """Un nombre à la française : 12 345,6 (espace des milliers, virgule décimale)."""
    x = Fraction(x)
    signe = "−" if x < 0 else ""
    x = abs(x)
    if x.denominator == 1:
        entier, dec = x.numerator, ""
    else:
        d = x.denominator
        k = 0
        while d % 2 == 0 or d % 5 == 0:
            d //= 2 if d % 2 == 0 else 5
        # pas décimal (1/3…) : arrondi à 3 chiffres, ne devrait pas arriver dans la banque
        n = 0
        while (x * 10 ** n).denominator != 1 and n < 6:
            n += 1
        v = x * 10 ** n
        entier_total = v.numerator // v.denominator
        entier, frac = divmod(entier_total, 10 ** n)
        dec = "," + str(frac).zfill(n).rstrip("0")
        if dec == ",":
            dec = ""
    s = f"{entier:,}".replace(",", " ") if entier >= 10000 else (f"{entier:,}".replace(",", " ") if entier >= 1000 else str(entier))
    return signe + s + dec


def choix_num(r, bon, candidats, n: int = 3) -> list:
    """Jusqu'à n mauvais choix distincts, positifs ou nuls si la bonne réponse l'est, jamais égaux à la bonne."""
    vus, sortie = {Fraction(bon)}, []
    positif = Fraction(bon) >= 0
    for c in candidats:
        if c is None:
            continue
        c = Fraction(c)
        if c in vus or (positif and c < 0):
            continue
        vus.add(c)
        sortie.append(c)
    pas = max(1, abs(Fraction(bon)) // 10) if Fraction(bon).denominator == 1 else Fraction(1, Fraction(bon).denominator)
    k = 1
    while len(sortie) < n:
        c = Fraction(bon) + pas * k * (1 if k % 2 else -1) * ((k + 1) // 2)
        k += 1
        if c in vus or (positif and c < 0):
            continue
        vus.add(c)
        sortie.append(c)
    r.shuffle(sortie)
    return sortie[:n]

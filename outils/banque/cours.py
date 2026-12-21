"""Questions de cours écrites à la main (outils/banque/cours_<niveau>.txt), par thème.

Une ligne : « question | bonne réponse | mauvais choix… || explication (le pourquoi, montré après la réponse) ».
"""
from __future__ import annotations

from pathlib import Path

from .commun import Q

ICI = Path(__file__).resolve().parent


def generer(niveau: str) -> list[Q]:
    f = ICI / f"cours_{niveau}.txt"
    if not f.exists():
        return []
    sortie, theme = [], ""
    for n, ligne in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
        ligne = ligne.strip()
        if ligne.startswith("### "):
            theme = ligne[4:].strip()
            continue
        if not ligne or ligne.startswith("#"):
            continue
        ligne, _, explication = ligne.partition(" || ")  # « … || pourquoi » en fin de ligne
        morceaux = [m.strip() for m in ligne.split(" | ")]
        if len(morceaux) < 4:
            raise ValueError(f"{f.name}:{n} : il faut une question, une bonne réponse et au moins 2 mauvais choix")
        sortie.append(Q(morceaux[0], morceaux[1], morceaux[2:], theme=theme, x=explication.strip()))
    return sortie

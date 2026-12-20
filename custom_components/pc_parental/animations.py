"""Animations jointes aux messages (2.5.12.32, agent 1.97.0) : une petite scène par-dessus ce qui est ouvert.

Comme l'animation « trop de bruit » (agent 1.95.0) : une fenêtre transparente en bas à droite, qui ne prend ni le
clavier ni la souris, ne ferme et ne met rien en pause. Un Décideur la choisit quand il envoie un message
(`pc_parental.envoyer`, champ `animation`) ; un type de message v2 peut avoir la sienne par défaut.

Une animation est une planche d'images 32 bits (PNG avec transparence, 4 × 4 images de 256 px, 12 images par seconde,
en boucle), dessinée en cel shading façon anime (décision du 19/12/2026 : images plutôt que dessin vectoriel ; la 3D
viendra plus tard). Les planches sont dans animations_images/ et servies sans compte (`/api/pc_parental/animation/<id>.png`) :
ce sont des dessins publics du dépôt, rien de personnel. L'appareil la télécharge une fois (l'adresse change avec le
contenu) ; il joue lui-même l'entrée, la bulle de texte et le son, synthétisé, sans fichier.

L'identifiant est une intention (« bravo », « table »…) : plus tard, l'appareil la jouera avec le personnage du thème
choisi sur l'appareil. Un appareil peut refuser les animations (`ecran_regler`, `animations: false`) : le message
s'affiche alors seul.
"""
from __future__ import annotations

import hashlib
import os
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView

from . import textes

SONS = ("aucun", "fanfare", "cloche", "pouf", "tictac", "sifflet", "carillon")
DUREE_DEFAUT = 6
DOSSIER = os.path.join(os.path.dirname(__file__), "animations_images")
URL = "/api/pc_parental/animation/{ident}.png"
PLANCHE = {"images": 16, "colonnes": 4, "taille": 256, "ips": 12}
DUREE_MAX = 20
# 2.5.12.40 : le texte de la bulle quand il vient du message (animation seule) ; la durée suit sa longueur.
BULLE_MAX = 80

# Les 12 animations de départ (maquette validée le 19/12/2026). Le texte de la bulle est dans le catalogue serveur
# (« anim.<id> »), dans la langue de l'appareil.
CATALOGUE: dict[str, dict[str, Any]] = {
    "bravo": {"son": "fanfare"},
    "table": {"son": "cloche"},
    "poubelle": {"son": "pouf"},
    "chrono": {"son": "tictac"},
    "colere": {"son": "sifflet"},
    "dodo": {"son": "carillon"},
    "dehors": {"son": "cloche"},
    "devoirs": {"son": "cloche"},
    "ranger": {"son": "pouf"},
    "viens": {"son": "cloche"},
    "coucou": {"son": "carillon"},
    "merci": {"son": "carillon"},
}
IDS = tuple(CATALOGUE)


def _version(ident: str) -> str:
    """Les 8 premiers caractères du SHA-256 de la planche : l'adresse change quand le dessin change."""
    try:
        with open(os.path.join(DOSSIER, f"{ident}.png"), "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()[:8]
    except OSError:
        return "0"


# Lu une fois, à l'import (fait hors de la boucle d'événements de Home Assistant).
VERSIONS = {ident: _version(ident) for ident in CATALOGUE}


def recette(ident: str | None, langue: str | None = None) -> dict[str, Any] | None:
    """La recette envoyée à l'appareil, ou None (pas d'animation). ValueError si l'identifiant est inconnu."""
    ident = (ident or "").strip().lower()
    if not ident or ident == "aucune":
        return None
    base = CATALOGUE.get(ident)
    if base is None:
        raise ValueError(ident)
    return {"id": ident, **base, "texte": textes.t(f"anim.{ident}", langue), "duree": DUREE_DEFAUT, "image": URL.format(ident=ident) + "?v=" + VERSIONS[ident],
            "version": VERSIONS[ident], **PLANCHE}


def acceptees(pc: dict[str, Any]) -> bool:
    """L'appareil accepte-t-il les animations ? Oui par défaut (réglage `ecran.animations`)."""
    ecran = pc.get("ecran") if isinstance(pc.get("ecran"), dict) else {}
    return bool(ecran.get("animations", True))


class PcParentalAnimationView(HomeAssistantView):
    """La planche d'une animation du catalogue. Sans compte : un dessin du dépôt public, rien de la maison."""

    url = URL
    name = "api:pc_parental:animation"
    requires_auth = False

    async def get(self, request: web.Request, ident: str) -> web.StreamResponse:
        if ident not in CATALOGUE:
            return web.Response(status=404)
        return web.FileResponse(os.path.join(DOSSIER, f"{ident}.png"), headers={
            "Content-Type": "image/png", "Cache-Control": "public, max-age=31536000, immutable"})

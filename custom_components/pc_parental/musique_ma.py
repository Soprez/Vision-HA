"""« Music Assistant » à l'accueil (1.94, demande de l'auteur) : une tuile qui ouvre l'interface de Music Assistant.

Depuis la 2.5.12.86, Vision n'a plus de musique à lui (écran, soirée, invités, lecteur des télés, musique de veille) : tout se fait
dans Music Assistant, et cette tuile y mène en un geste.

Ce que Home Assistant dit à l'appareil (bloc `musique_ma` de /veille, jamais d'adresse interne ni de jeton) :
- `installe` : l'intégration Music Assistant est chargée (sinon, ni tuile ni bloc : « invisible si Music Assistant n'est pas là ») ;
- `ingress` : le chemin du panneau de l'extension dans Home Assistant (« /d5369777_music_assistant »), quand il existe : on s'y connecte
  avec la session Home Assistant, d'où qu'on soit ;
- `port` : le port de l'interface de Music Assistant (8095) : l'appareil le joint directement sur le réseau local, à l'adresse
  locale de Home Assistant qu'il connaît déjà (l'adresse interne de l'extension, elle, n'est pas joignable d'un appareil).

Droit : la fonction de rôle « Ouvrir Music Assistant » (`musique_ma`), sensible ★ : l'interface de Music Assistant change la musique,
les comptes et les réglages de tout le lieu. Par défaut, seul le rôle Décideur l'a ; un Demandeur n'a ni la tuile ni le bloc.
"""
from __future__ import annotations

import re
from typing import Any
from urllib.parse import urlparse

from homeassistant.core import HomeAssistant

from . import modules, roles

FONCTION = "musique_ma"
PORT_DEFAUT = 8095
MA = "music_assistant"


def entree(hass: HomeAssistant):
    """L'intégration Music Assistant chargée, ou None."""
    for e in hass.config_entries.async_entries(MA):
        if getattr(e.state, "value", str(e.state)) == "loaded":
            return e
    return None


def installe(hass: HomeAssistant) -> bool:
    return entree(hass) is not None


def panneau(hass: HomeAssistant) -> str:
    """Le chemin du panneau de l'extension Music Assistant dans la barre latérale de Home Assistant (« » s'il n'y en a pas)."""
    panneaux = hass.data.get("frontend_panels") or {}
    try:
        items = list(panneaux.items())
    except AttributeError:
        return ""
    for chemin, p in items:
        chemin = str(chemin or "")
        titre = str(getattr(p, "sidebar_title", "") or "")
        if re.sub(r"[^a-z]", "", chemin.lower()).endswith("musicassistant") or re.sub(r"[^a-z]", "", titre.lower()) == "musicassistant":
            return "/" + chemin.strip("/")
    return ""


def port(hass: HomeAssistant) -> int:
    """Le port de l'interface de Music Assistant d'après l'entrée d'intégration (8095 par défaut)."""
    e = entree(hass)
    url = str(((getattr(e, "data", None) or {}).get("url")) or "")
    try:
        p = urlparse(url).port
    except ValueError:
        p = None
    return int(p) if p and 1 <= int(p) <= 65535 else PORT_DEFAUT


def autorise(store, pc: dict[str, Any] | None) -> bool:
    """Cet appareil peut-il ouvrir Music Assistant ? Module Accueil actif ; puis le choix de la personne (oui / non, posé par un
    administrateur) s'il y en a un, sinon la fonction de rôle (Décideur par défaut ; jamais un Demandeur d'office)."""
    if pc is None or modules.coupe(store, "accueil"):
        return False
    choix = store.musique_ma_personne(pc)
    return choix if choix is not None else roles.a(store, pc, FONCTION)


def infos(hass: HomeAssistant, coord, pc: dict[str, Any] | None) -> dict[str, Any] | None:
    """Le bloc `musique_ma` de /veille pour cet appareil, ou None (Music Assistant absent, module coupé, droit refusé)."""
    if not installe(hass) or not autorise(coord.store, pc):
        return None
    return {"installe": True, "port": port(hass), "ingress": panneau(hass)}

"""Réveil du relevé (2.5.12.41, agent 1.100.3) : un message part, l'appareil vient le chercher tout de suite.

Avant, un message attendait le relevé suivant de l'appareil : jusqu'à 20 secondes (POLL_SECONDS), plus le temps du
relevé lui-même. Un relevé plus fréquent aurait chargé Home Assistant (le relevé calcule tout ce que l'appareil doit
appliquer) ; on garde donc 20 secondes, et on ajoute une attente légère à côté.

L'appareil ouvre `POST /api/pc_parental/attendre` avec son identifiant, son secret et le dernier numéro de réveil
qu'il connaît (`v`). Home Assistant garde la requête ouverte, sans rien calculer, jusqu'à ce qu'un message soit mis
dans sa file (ou au plus `delai` secondes, 25 par défaut). Il répond alors `{"v": nouveau numéro, "nouveau": true}`,
et l'appareil fait son relevé habituel aussitôt. Sans `v` (premier appel), la réponse donne le numéro courant tout
de suite, sans réveil.

Coût côté Home Assistant : une coroutine endormie par appareil, aucun calcul, aucune écriture. Le numéro vit en
mémoire : après un redémarrage, il repart de 0 et le premier appel d'un appareil voit un numéro différent du sien,
d'où un seul relevé en plus. Au plus ATTENTES_MAX attentes ouvertes par appareil : une de plus répond tout de suite.
"""
from __future__ import annotations

import asyncio
import threading
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant

from .const import DOMAIN

URL = "/api/pc_parental/attendre"
CLE = f"{DOMAIN}_attente"
DELAI_DEFAUT = 25
DELAI_MAX = 55
ATTENTES_MAX = 3


class _Etat:
    """Le numéro de réveil de chaque appareil, et l'évènement que ses attentes surveillent."""

    def __init__(self) -> None:
        self.versions: dict[str, int] = {}
        self.evenements: dict[str, asyncio.Event] = {}
        self.ouvertes: dict[str, int] = {}

    def version(self, pc_id: str) -> int:
        return self.versions.get(pc_id, 0)

    def evenement(self, pc_id: str) -> asyncio.Event:
        ev = self.evenements.get(pc_id)
        if ev is None:
            ev = self.evenements[pc_id] = asyncio.Event()
        return ev

    def reveiller(self, pc_id: str) -> None:
        self.versions[pc_id] = self.version(pc_id) + 1
        # Les attentes en cours gardent l'ancien évènement et se réveillent ; les suivantes en prennent un neuf.
        ancien = self.evenements.pop(pc_id, None)
        if ancien is not None:
            ancien.set()


def _etat(hass: HomeAssistant) -> _Etat:
    etat = hass.data.get(CLE)
    if etat is None:
        etat = hass.data[CLE] = _Etat()
    return etat


def reveiller(hass: HomeAssistant | None, pc_id: str) -> None:
    """Un message (ou une levée) attend l'appareil : ses attentes ouvertes répondent tout de suite.

    Sans risque depuis n'importe quel fil : hors de la boucle, le réveil y est renvoyé."""
    if hass is None or not pc_id:
        return
    if threading.get_ident() == getattr(hass, "loop_thread_id", None):
        _etat(hass).reveiller(pc_id)
    else:
        hass.loop.call_soon_threadsafe(_etat(hass).reveiller, pc_id)


class PcParentalAttenteView(HomeAssistantView):
    """L'appareil attend ici qu'un message lui soit destiné, puis fait son relevé."""

    url = URL
    name = "api:pc_parental:attendre"
    requires_auth = False

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
        try:
            corps: dict[str, Any] = await request.json()
        except ValueError:
            return self.json({"ok": False, "error": "json"}, status_code=400)
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        entrees = list(self.hass.data.get(DOMAIN, {}).values())
        if not entrees:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        pc_id = str(corps.get("id") or "")
        if entrees[0].store.by_secret(pc_id, str(corps.get("secret") or "")) is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        etat = _etat(self.hass)
        try:
            connue = int(corps["v"])
        except (KeyError, TypeError, ValueError):
            connue = None
        try:
            delai = max(1, min(DELAI_MAX, int(corps.get("delai") or DELAI_DEFAUT)))
        except (TypeError, ValueError):
            delai = DELAI_DEFAUT
        if connue is None or connue != etat.version(pc_id) or etat.ouvertes.get(pc_id, 0) >= ATTENTES_MAX:
            v = etat.version(pc_id)
            return self.json({"ok": True, "v": v, "nouveau": connue is not None and connue != v})
        ev = etat.evenement(pc_id)
        etat.ouvertes[pc_id] = etat.ouvertes.get(pc_id, 0) + 1
        try:
            await asyncio.wait_for(ev.wait(), timeout=delai)
        except asyncio.TimeoutError:
            pass
        finally:
            etat.ouvertes[pc_id] = max(0, etat.ouvertes.get(pc_id, 1) - 1)
        v = etat.version(pc_id)
        return self.json({"ok": True, "v": v, "nouveau": v != connue})

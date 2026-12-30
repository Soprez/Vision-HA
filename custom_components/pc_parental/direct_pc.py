"""2.5.12.122 : les caméras en direct dans la fenêtre Vision du PC d'un Décideur (docs/fenetre-pc.md).

    POST /api/pc_parental/maison/plan      {"id", "secret", "direct": [clé, …]}  → {"jeton", "chemin"}
    GET  /api/pc_parental/maison/direct    en-tête X-Vision-Direct: jeton        → les images, jusqu'à la fermeture

La fenêtre n'a pas le secret de l'appareil : le service de Vision demande pour elle un jeton, qui n'ouvre que ces caméras,
une seule fois, dans la minute. Le flux est une suite d'images : une ligne « clé longueur », puis autant d'octets.
« clé 0 » : la caméra ne répond pas.

Le droit est revu en route : un rôle qui perd « Gérer », un bloc décoché ou une caméra retirée du plan arrête le direct.
Rien n'est gardé, ni sur le PC ni dans Home Assistant.
"""
from __future__ import annotations

import asyncio
import logging
import secrets
import time
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import HomeAssistantError

from . import espace_personne as ep, fenetre_pc, maison_pc, roles
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

URL = "/api/pc_parental/maison/direct"
ENTETE = "X-Vision-Direct"
JETON_S = 60
DUREE_S = 600
DROIT_S = 10
CAMERAS_MAX = 8
# Une caméra seule : la cadence d'une surveillance ; plusieurs : une image de temps en temps suffit à voir ce qui bouge.
CADENCE_SEULE, CADENCE_MOSAIQUE = 0.2, 1.5
LARGEUR_SEULE, LARGEUR_MOSAIQUE = 1280, 480
IMAGE_OCTETS = 4_000_000
_DIRECTS = f"{DOMAIN}_directs"


async def _capturer(hass: HomeAssistant, camera: str, largeur: int) -> bytes:
    # Au moment de s'en servir : un Home Assistant sans caméra n'a pas ce composant.
    from homeassistant.components.camera import async_get_image

    return (await async_get_image(hass, camera, timeout=8, width=largeur, height=largeur * 9 // 16)).content


def _permises(hass: HomeAssistant, store, pc: dict[str, Any]) -> dict[str, str]:
    """{clé: caméra} que ce PC peut ouvrir maintenant."""
    if not roles.a(store, pc, "gerer") or not fenetre_pc.montre(store, pc, "maison", "plan"):
        return {}
    return {ep.cle(c): c for vue in maison_pc.cameras(hass, store, pc).values() for c in vue}


def _etat(hass: HomeAssistant) -> dict[str, Any]:
    return hass.data.setdefault(_DIRECTS, {"jetons": {}, "ouverts": {}})


def ouvrir(hass: HomeAssistant, store, pc: dict[str, Any], voulues: Any) -> str:
    """Un jeton pour ces caméras ; vide si aucune n'est permise."""
    permises = _permises(hass, store, pc)
    cles = [k for k in dict.fromkeys(str(x) for x in voulues) if k in permises][:CAMERAS_MAX] if isinstance(voulues, list) else []
    if not cles:
        return ""
    jetons, maintenant = _etat(hass)["jetons"], time.monotonic()
    # Un seul jeton en attente par PC, et rien de périmé.
    for j in [j for j, x in jetons.items() if x["pc"] == pc["id"] or maintenant - x["a"] > JETON_S]:
        del jetons[j]
    jeton = secrets.token_urlsafe(32)
    jetons[jeton] = {"pc": pc["id"], "cles": cles, "a": maintenant}
    return jeton


class DirectView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:maison_direct"
    requires_auth = False  # un jeton à usage unique, donné à un appareil qui a « Gérer »

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def get(self, request: web.Request) -> web.StreamResponse:
        etat = _etat(self.hass)
        x = etat["jetons"].pop(request.headers.get(ENTETE) or "", None)
        coord = next(iter(self.hass.data.get(DOMAIN, {}).values()), None)
        if x is None or coord is None or time.monotonic() - x["a"] > JETON_S:
            return self.json({"ok": False, "error": "jeton"}, status_code=403)
        # Un direct à la fois par PC : le nouveau arrête l'ancien.
        marque = etat["ouverts"][x["pc"]] = object()
        reponse = web.StreamResponse(headers={"Content-Type": "application/octet-stream", "Cache-Control": "no-store",
                                              "X-Accel-Buffering": "no"})
        reponse.content_type = "application/octet-stream"
        await reponse.prepare(request)
        try:
            await self._diffuser(reponse, coord.store, x, lambda: etat["ouverts"].get(x["pc"]) is marque)
            await reponse.write_eof()
        except (ConnectionError, asyncio.TimeoutError):
            pass  # la fenêtre s'est fermée
        finally:
            if etat["ouverts"].get(x["pc"]) is marque:
                del etat["ouverts"][x["pc"]]
        return reponse

    async def _diffuser(self, reponse: web.StreamResponse, store, x: dict[str, Any], garde) -> None:
        debut, revu, permises = time.monotonic(), 0.0, {}
        seule = len(x["cles"]) == 1
        cadence, largeur = (CADENCE_SEULE, LARGEUR_SEULE) if seule else (CADENCE_MOSAIQUE, LARGEUR_MOSAIQUE)
        avant: dict[str, bytes] = {}
        while garde() and not self.hass.is_stopping and (tour := time.monotonic()) - debut < DUREE_S:
            if not revu or tour - revu >= DROIT_S:
                pc = store.pcs.get(x["pc"])
                permises, revu = _permises(self.hass, store, pc) if pc is not None else {}, tour
            cles = [k for k in x["cles"] if k in permises]
            if not cles:
                return
            images = await asyncio.gather(*(self._image(permises[k], largeur) for k in cles))
            for k, octets in zip(cles, images):
                if avant.get(k) == octets:
                    continue
                avant[k] = octets
                await asyncio.wait_for(reponse.write(f"{k} {len(octets)}\n".encode("ascii") + octets), 15)
            # Une caméra muette ne se relance pas cinq fois par seconde.
            pause = cadence if any(images) else 3.0
            await asyncio.sleep(max(0.02, pause - (time.monotonic() - tour)))

    async def _image(self, camera: str, largeur: int) -> bytes:
        try:
            octets = await _capturer(self.hass, camera, largeur)
        except (HomeAssistantError, asyncio.TimeoutError, ValueError) as err:
            _LOGGER.debug("Direct : pas d'image (%s)", type(err).__name__)
            return b""
        return octets if len(octets) <= IMAGE_OCTETS else b""

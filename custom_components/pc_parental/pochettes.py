"""La pochette d'un lecteur montré en widget (docs/widgets-ha.md) : lue par Home Assistant pour l'appareil, sans exposer son jeton.

`POST /api/pc_parental/party/pochette` {id, secret, entite} : l'image, 204 s'il n'y en a pas, 403 si cet appareil ne voit pas
cette entité. L'adresse date de la musique de Vision (retirée en 2.5.12.86) : les applis déjà installées la connaissent.
"""
from __future__ import annotations

import logging

from aiohttp import web

from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant

from . import textes, widgets
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)


async def pochette(hass: HomeAssistant, eid: str) -> tuple[bytes, str] | None:
    """L'image de ce qui passe sur ce lecteur, lue par Home Assistant lui-même."""
    comp = hass.data.get("media_player")
    ent = comp.get_entity(eid) if comp is not None and hasattr(comp, "get_entity") else None
    if ent is None:
        return None
    try:
        img, type_ = await ent.async_get_media_image()
    except Exception as e:  # noqa: BLE001 - pas d'image : la case du thème
        _LOGGER.debug("Pochette de %s illisible : %s", eid, e)
        return None
    return (img, type_ or "image/jpeg") if img else None


class PcParentalPochetteView(HomeAssistantView):
    requires_auth = False
    url = "/api/pc_parental/party/pochette"
    name = "api:pc_parental:party_pochette"

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        entrees = list(self.hass.data.get(DOMAIN, {}).values())
        coord = entrees[0] if entrees else None
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        pc = coord.store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        textes.noter_langue(pc, corps)
        eid = str(corps.get("entite") or "")
        if not (eid.startswith("media_player.") and widgets.peut_voir(coord.store, pc) and eid in widgets.visibles(coord.store, pc)):
            return self.json({"ok": False, "error": "entite"}, status_code=403)
        image = await pochette(self.hass, eid)
        if image is None:
            return web.Response(status=204)
        return web.Response(body=image[0], content_type=image[1].split(";")[0],
                            headers={"Cache-Control": "private, max-age=300"})

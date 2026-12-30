"""2.5.12.120 : Home Assistant dans l'onglet « Tableau de bord » de la fenêtre d'un PC de Décideur (docs/fenetre-pc.md).

Le mode du lieu, le chauffage de toutes les pièces et les enregistrements des caméras, dessinés par la fenêtre elle-même :
ni navigateur, ni compte à connecter. Le PC s'annonce avec son identifiant et son secret, comme pour le relevé.

    POST /api/pc_parental/maison/tableau   {"id", "secret"}                       → {"mode", "chauffage", "enregistrements"}
                                           {"id", "secret", "page", "vue"}  → une page choisie (pages_pc.py)
                                           {"id", "secret", "vignette": clé}      → l'image d'un enregistrement (base64)
                                           {"id", "secret", "video": clé, "leger": bool}  → la vidéo (MP4)

Règles :
- « Gérer » pour lire, et le bloc doit être montré par l'onglet (fenetre_pc.py) ; « Piloter » pour changer quelque chose
  (gestes : POST /api/pc_parental/maison/geste, maison_pc.py) ;
- le mode du lieu est une liste déroulante de Home Assistant choisie par un administrateur ; sans choix, rien n'est montré ;
- les enregistrements sont ceux de Frigate, lus à travers Home Assistant. Le PC ne connaît ni l'adresse de Frigate, ni le
  nom d'une caméra dans Frigate : il désigne un enregistrement par une clé, cherchée parmi ceux qu'on lui a montrés.
"""
from __future__ import annotations

import asyncio
import base64
import json
import logging
import re
import time
from typing import Any

import aiohttp
from aiohttp import web
from homeassistant.core import HomeAssistant
from homeassistant.helpers import area_registry as ar, entity_registry as er
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from . import espace_personne as ep, fenetre_pc, maison_pc, pages_pc, roles, textes
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

URL_TABLEAU = "/api/pc_parental/maison/tableau"
JOURS = 7
LISTE_MAX = 60
GARDE_S = 20
# Autour du passage : quelques secondes avant et après ; un passage sans fin connue est coupé.
MARGE_S = 3
DUREE_MAX_S = 180
VIDEO_OCTETS = 200_000_000
VIGNETTE_OCTETS = 400_000
_CACHE = f"{DOMAIN}_enregistrements"
_CAMERA = re.compile(r"^[A-Za-z0-9_\-]{1,64}$")
_EVENEMENT = re.compile(r"^[A-Za-z0-9_.\-]{1,80}$")


# ------------------------------------------------------------------ Mode du lieu


def mode(hass: HomeAssistant, store, pc: dict[str, Any]) -> dict[str, Any] | None:
    etat = hass.states.get(store.fenetre_pc.get("mode") or "")
    if etat is None:
        return None
    options = [str(o) for o in etat.attributes.get("options") or []][:12]
    if not options:
        return None
    return {"nom": str(etat.name)[:40], "options": options, "choisi": str(etat.state), "la": etat.state not in ep.ABSENTS,
            "piloter": roles.a(store, pc, "entites_piloter")}


async def choisir_mode(hass: HomeAssistant, store, option: str) -> str:
    """Choisit une option de la liste ; rend le nom du réglage. ep.Refus sinon."""
    entite = store.fenetre_pc.get("mode") or ""
    etat = hass.states.get(entite)
    if etat is None or option not in [str(o) for o in etat.attributes.get("options") or []]:
        raise ep.Refus("espace.inconnu", 404)
    await ep._appeler(hass, entite.split(".", 1)[0], "select_option", {"entity_id": entite, "option": option})
    return f"{etat.name} : {option}"


# ------------------------------------------------------------------ Chauffage


def chauffage(hass: HomeAssistant, store, pc: dict[str, Any]) -> list[dict[str, Any]]:
    """Le chauffage de chaque pièce, dans l'ordre des noms de pièce."""
    piloter = roles.a(store, pc, "entites_piloter")
    areas = {a.id: a.name for a in ar.async_get(hass).async_list_areas()}
    sortie = []
    for area, entites in maison_pc._commandables(hass, set(areas)).items():
        for e in entites:
            if e.startswith("climate.") and (x := maison_pc._appareil(hass, store, e, piloter)) is not None:
                sortie.append({**x, "piece": areas[area]})
    return sorted(sortie, key=lambda x: (x["piece"].lower(), x["nom"].lower()))[:24]


# ------------------------------------------------------------------ Enregistrements (Frigate)


def _instances(hass: HomeAssistant) -> list[Any]:
    return [e for e in hass.config_entries.async_entries("frigate")
            if getattr(e.state, "value", str(e.state)) == "loaded" and str(e.data.get("url") or "").startswith(("http://", "https://"))]


async def _demander(hass: HomeAssistant, entree: Any, chemin: str, params: dict[str, Any] | None = None, delai: int = 15):
    """Une demande à Frigate, avec l'adresse et la connexion de son intégration."""
    client = ((hass.data.get("frigate") or {}).get(entree.entry_id) or {}).get("client")
    entetes = dict(await client.get_auth_headers()) if hasattr(client, "get_auth_headers") else {}
    session = async_get_clientsession(hass, verify_ssl=entree.data.get("validate_ssl") is not False)
    return await session.get(str(entree.data["url"]).rstrip("/") + chemin, params=params, headers=entetes,
                             timeout=aiohttp.ClientTimeout(total=delai))


def _nom_camera(hass: HomeAssistant, entree: Any, camera: str) -> str:
    entite = er.async_get(hass).async_get_entity_id("camera", "frigate", f"{entree.entry_id}:camera:{camera}")
    etat = hass.states.get(entite) if entite else None
    return str(etat.name)[:40] if etat is not None else camera.replace("_", " ").capitalize()


async def enregistrements(hass: HomeAssistant) -> dict[str, dict[str, Any]] | None:
    """{clé: enregistrement}, du plus récent au plus ancien ; None sans Frigate. Relu toutes les vingt secondes au plus."""
    entrees = _instances(hass)
    if not entrees:
        return None
    cache = hass.data.setdefault(_CACHE, {"a": 0.0, "liste": {}, "verrou": asyncio.Lock()})
    async with cache["verrou"]:
        if cache["a"] and time.monotonic() - cache["a"] < GARDE_S:
            return cache["liste"]
        trouves = []
        for entree in entrees:
            try:
                rep = await _demander(hass, entree, "/api/review", {"after": int(time.time()) - JOURS * 86400, "limit": LISTE_MAX})
                async with rep:
                    rep.raise_for_status()
                    lignes = await rep.json()
            except (aiohttp.ClientError, asyncio.TimeoutError, ValueError) as err:
                _LOGGER.warning("Enregistrements : Frigate ne répond pas (%s)", type(err).__name__)
                # Une panne d'un instant ne vide pas la page ; les clés déjà montrées restent bonnes.
                trouves += [(k, x) for k, x in cache["liste"].items() if x["entree"] is entree]
                continue
            for r in lignes if isinstance(lignes, list) else []:
                if (x := _ligne(hass, entree, r)) is not None:
                    trouves.append((ep.cle(f"{entree.entry_id}/{r['id']}"), x))
        trouves.sort(key=lambda kx: kx[1]["debut"], reverse=True)
        cache["liste"] = dict(trouves[:LISTE_MAX])
        cache["a"] = time.monotonic()
        return cache["liste"]


def _ligne(hass: HomeAssistant, entree: Any, r: Any) -> dict[str, Any] | None:
    try:
        camera, debut, donnees = str(r["camera"]), float(r["start_time"]), r.get("data") or {}
        fin = float(r["end_time"]) if r.get("end_time") else None
        str(r["id"])
    except (TypeError, KeyError, ValueError, AttributeError):
        return None
    if not _CAMERA.match(camera):
        return None
    detections = [str(d) for d in donnees.get("detections") or [] if _EVENEMENT.match(str(d))]
    # « person-verified » : le même objet, reconnu.
    objets = list(dict.fromkeys(str(o).removesuffix("-verified") for o in donnees.get("objects") or []))
    return {"entree": entree, "frigate": camera, "camera": _nom_camera(hass, entree, camera), "debut": debut, "fin": fin,
            "detection": detections[0] if detections else "", "objets": objets[:4], "alerte": r.get("severity") == "alert"}


async def pour_fenetre(hass: HomeAssistant, langue: str) -> dict[str, Any] | None:
    from .veille_cases import _objet

    liste = await enregistrements(hass)
    if liste is None:
        return None
    return {"jours": JOURS, "liste": [
        {"cle": k, "camera": x["camera"], "debut": int(x["debut"]), "duree": max(1, round(x["fin"] - x["debut"])) if x["fin"] else 0,
         "objets": ", ".join(_objet(o, langue) for o in x["objets"]), "alerte": x["alerte"], "image": bool(x["detection"])}
        for k, x in liste.items()]}


# ------------------------------------------------------------------ Porte


class TableauView(maison_pc._Porte):
    url = URL_TABLEAU
    name = "api:pc_parental:maison_tableau"

    def _montre(self, store, pc: dict[str, Any]) -> bool:
        return any(fenetre_pc.montre(store, pc, "tableau", b) for b in fenetre_pc.ONGLETS["tableau"])

    async def post(self, request: web.Request) -> web.StreamResponse:
        store, pc, corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        voulu = {b: fenetre_pc.montre(store, pc, "tableau", b) for b in fenetre_pc.ONGLETS["tableau"]}
        if "vignette" in corps or "video" in corps:
            liste = await enregistrements(self.hass) if voulu["enregistrements"] else None
            x = (liste or {}).get(str(corps.get("vignette") or corps.get("video") or ""))
            if x is None:
                return self.json({"ok": False, "error": "enregistrement"}, status_code=404)
            return await (self._vignette(x) if "vignette" in corps else self._video(request, x, bool(corps.get("leger"))))
        if "page" in corps:
            if not voulu["pages"]:
                return self.json({"ok": False, "error": "inconnu"}, status_code=404)
            try:
                page = await pages_pc.pour_fenetre(self.hass, store, pc, str(corps["page"]), str(corps.get("vue") or ""),
                                                   roles.a(store, pc, "entites_piloter"))
                # En texte : le PC l'écrit tel quel.
                return self.json({"ok": True, "page": json.dumps(page, ensure_ascii=False)})
            except ep.Refus as e:
                return self.json({"ok": False, "error": e.code.split(".", 1)[1]}, status_code=e.statut)
        langue = textes.pour(self.hass, pc)
        return self.json({
            "ok": True,
            "pages": await pages_pc.liste(self.hass, store, pc) if voulu["pages"] else [],
            "mode": mode(self.hass, store, pc) if voulu["mode"] else None,
            "chauffage": chauffage(self.hass, store, pc) if voulu["chauffage"] else None,
            "enregistrements": await pour_fenetre(self.hass, langue) if voulu["enregistrements"] else None,
        })

    async def _vignette(self, x: dict[str, Any]) -> web.Response:
        if not x["detection"]:
            return self.json({"ok": False, "error": "image"}, status_code=404)
        try:
            rep = await _demander(self.hass, x["entree"], f"/api/events/{x['detection']}/thumbnail.jpg")
            async with rep:
                octets = await rep.content.read(VIGNETTE_OCTETS + 1) if rep.status == 200 else b""
        except (aiohttp.ClientError, asyncio.TimeoutError):
            octets = b""
        if not octets.startswith(b"\xff\xd8") or len(octets) > VIGNETTE_OCTETS:
            return self.json({"ok": False, "error": "image"}, status_code=404)
        return self.json({"ok": True, "image": base64.b64encode(octets).decode("ascii")})

    async def _video(self, request: web.Request, x: dict[str, Any], leger: bool) -> web.StreamResponse:
        """La vidéo passe par Home Assistant sans y être gardée. `leger` : l'aperçu de Frigate, que tout Windows sait lire."""
        debut = int(x["debut"]) - MARGE_S
        fin = int(min(x["fin"] or time.time(), x["debut"] + DUREE_MAX_S)) + MARGE_S
        chemin = f"/api/{x['frigate']}/start/{debut}/end/{fin}/{'preview' if leger else 'clip'}.mp4"
        reponse: web.StreamResponse | None = None
        try:
            rep = await _demander(self.hass, x["entree"], chemin, delai=120)
            async with rep:
                if rep.status != 200 or (rep.content_length or 0) > VIDEO_OCTETS:
                    return self.json({"ok": False, "error": "video"}, status_code=404)
                reponse = web.StreamResponse(headers={"Content-Type": "video/mp4", "Cache-Control": "no-store"})
                if rep.content_length:
                    reponse.content_length = rep.content_length
                await reponse.prepare(request)
                recu = 0
                async for bloc in rep.content.iter_chunked(256 * 1024):
                    recu += len(bloc)
                    if recu > VIDEO_OCTETS:
                        raise aiohttp.ClientError
                    await reponse.write(bloc)
                await reponse.write_eof()
                return reponse
        except (aiohttp.ClientError, asyncio.TimeoutError) as err:
            if reponse is None or not reponse.prepared:
                return self.json({"ok": False, "error": "video"}, status_code=404)
            # Déjà commencée : la liaison se coupe, le PC voit une vidéo incomplète et la jette.
            _LOGGER.warning("Enregistrement coupé en route (%s)", type(err).__name__)
            if request.transport is not None:
                request.transport.close()
            return reponse


def enregistrer_vues(hass: HomeAssistant) -> None:
    hass.http.register_view(TableauView(hass))

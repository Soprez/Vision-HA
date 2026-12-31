"""2.5.12.110 : le plan du lieu, sur l'accueil et l'écran de veille d'un appareil (docs/plan-du-lieu.md).

Un administrateur crée des vues. Une vue montre un niveau (un étage de Home Assistant) : ses pièces, leur température,
leurs lumières et leurs écrans allumés, et les caméras choisies (jamais, à la détection, ou toujours). Rien n'est écrit en dur : les niveaux, les
pièces et les capteurs viennent des étages et des pièces de Home Assistant ; l'image du plan est facultative et importée
par l'administrateur. Sans image, l'appareil montre une carte par pièce.

- `store.plan_vues` : {identifiant: vue} (voir `nettoyer`). Une vue ne va qu'aux appareils cochés (`appareils`).
- Les images vivent dans <config>/pc_parental/plans/<vue>/ (eteint.webp, allume.webp) : ce sont des données de
  l'installation, jamais du dépôt, et elles ne sont servies qu'aux appareils de la vue (jamais par /local).
- Caméras : en mode « détection », un appareil n'obtient l'image et le flux d'une caméra que pendant la détection et les
  secondes réglées ensuite. C'est vérifié ici, pas seulement dans l'appli.
- 2.5.12.125 : une vue peut défiler pièce par pièce (`defile`), montrer le mode du lieu et la box internet (`infos`), et
  s'ouvrir en grand pour commander (`piloter`, plan_appli.py) ; ses caméras se regardent alors en direct à la demande.

    POST /api/pc_parental/plan        {"id", "secret"}                    → les vues de cet appareil
    POST /api/pc_parental/plan/image  {"id", "secret", "vue", "genre"}    → l'image (eteint ou allume)
    POST /api/pc_parental/plan/flux   {"id", "secret"}                    → SSE : les vues à chaque changement utile
    POST /api/pc_parental/plan/maison, /plan/geste                        → la page en grand (plan_appli.py)
    GET, POST /api/pc_parental/plan/admin                                 → les réglages (administrateurs)
"""
from __future__ import annotations

import asyncio
import base64
import binascii
import io
import json
import logging
import re
import shutil
import time
from pathlib import Path
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.const import EVENT_HOMEASSISTANT_STOP, EVENT_STATE_CHANGED
from homeassistant.core import Event, HomeAssistant, State, callback
from homeassistant.helpers import area_registry as ar, device_registry as dr, entity_registry as er, floor_registry as fr

from . import modules, roles, textes
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

URL = "/api/pc_parental/plan"
INFOS = ("temperature", "lumieres", "ecrans", "mode", "reseau")
DEFILES = ("niveau", "pieces")
# La place de la box internet sur l'image, rangée avec celles des pièces (un identifiant de pièce n'a pas de « @ »).
BOX = "@reseau"
TELE_ALLUMEE = ("on", "playing", "paused", "buffering")  # « idle » ne dit rien : bien des télés éteintes y restent
MODES = ("jamais", "detection", "toujours")
LIEUX = ("accueil", "veille")
GENRES = ("eteint", "allume")
APPAREILS_PIECE = 10
VUES_MAX, PIECES_MAX, CAMERAS_MAX, POINTS_MAX = 12, 40, 8, 40
APRES_MIN, APRES_MAX, APRES_DEFAUT = 10, 60, 20
DUREE_MIN, DUREE_MAX, DUREE_DEFAUT = 5, 120, 30
PIECE_MIN, PIECE_MAX, PIECE_DEFAUT = 5, 60, 10
DUREE_TOTALE = 900
# Une même caméra ne revient pas en grand plus souvent que cela : un capteur bavard ne prend pas l'écran.
PAUSE_S = 60
# Le temps que l'appareil ferme la vidéo de lui-même, après les secondes réglées.
MARGE_S = 10
IMAGE_OCTETS, IMAGE_COTE, IMAGE_PIXELS = 8_000_000, 1600, 40_000_000
BATTEMENT_S, REGROUPER_S = 25.0, 0.4

_VUE = re.compile(r"^[a-z0-9_-]{1,40}$")
_FINS = f"{DOMAIN}_plan_fins"


class Refus(ValueError):
    """Un réglage impossible ; le code part tel quel dans la réponse, la carte l'écrit dans la langue de chacun."""


# ------------------------------------------------------------------ Réglages


def _entier(v: Any, defaut: int, mini: int, maxi: int) -> int:
    try:
        return max(mini, min(maxi, int(v)))
    except (TypeError, ValueError, OverflowError):
        return defaut


def _pourcent(v: Any) -> float | None:
    if isinstance(v, bool):
        return None
    try:
        n = float(v)
    except (TypeError, ValueError):
        return None
    return round(n, 2) if 0 <= n <= 100 else None


def _textes(v: Any, maxi: int) -> list[str]:
    return list(dict.fromkeys(str(x) for x in v if isinstance(x, str) and x))[:maxi] if isinstance(v, (list, tuple)) else []


def _piece(p: Any) -> dict[str, Any] | None:
    """La place d'une pièce sur l'image (en %), et son contour s'il est connu (il éclaire la pièce quand c'est allumé)."""
    if not isinstance(p, dict):
        return None
    x, y = _pourcent(p.get("x")), _pourcent(p.get("y"))
    if x is None or y is None:
        return None
    sortie: dict[str, Any] = {"x": x, "y": y}
    forme = []
    for point in (p.get("forme") or [])[:POINTS_MAX] if isinstance(p.get("forme"), list) else []:
        if isinstance(point, (list, tuple)) and len(point) == 2:
            a, b = _pourcent(point[0]), _pourcent(point[1])
            if a is not None and b is not None:
                forme.append([a, b])
    if len(forme) >= 3:
        sortie["forme"] = forme
    return sortie


def nettoyer(v: dict[str, Any]) -> dict[str, Any]:
    """Une vue telle qu'elle est enregistrée : complète, et rien d'autre que ce qu'on connaît."""
    pieces = {}
    for area, p in list((v.get("pieces") or {}).items())[:PIECES_MAX] if isinstance(v.get("pieces"), dict) else []:
        if (n := _piece(p)) is not None:
            pieces[str(area)] = n
    cameras = {}
    for cam, detecteur in list((v.get("cameras") or {}).items())[:CAMERAS_MAX] if isinstance(v.get("cameras"), dict) else []:
        if str(cam).startswith("camera."):
            cameras[str(cam)] = str(detecteur) if str(detecteur or "").startswith("binary_sensor.") else ""
    infos = v.get("infos")
    return {
        "nom": " ".join(str(v.get("nom") or "").split())[:40],
        "niveau": str(v.get("niveau") or "")[:120],
        "infos": [i for i in INFOS if i in infos] if isinstance(infos, (list, tuple)) else list(INFOS),
        "pieces": pieces,
        "cameras_mode": v.get("cameras_mode") if v.get("cameras_mode") in MODES else "detection",
        "cameras": cameras,
        "apres": _entier(v.get("apres"), APRES_DEFAUT, APRES_MIN, APRES_MAX),
        "duree": _entier(v.get("duree"), DUREE_DEFAUT, DUREE_MIN, DUREE_MAX),
        "defile": v.get("defile") if v.get("defile") in DEFILES else "niveau",
        "duree_piece": _entier(v.get("duree_piece"), PIECE_DEFAUT, PIECE_MIN, PIECE_MAX),
        "piloter": bool(v.get("piloter")),
        "ou": [o for o in LIEUX if o in v["ou"]] if isinstance(v.get("ou"), (list, tuple)) else list(LIEUX),
        "seul": bool(v.get("seul")),
        "appareils": _textes(v.get("appareils"), 60),
    }


def _nouvel_id(store) -> str:
    n = 1
    while f"vue-{n}" in store.plan_vues:
        n += 1
    return f"vue-{n}"


def enregistrer(store, ident: str, champs: dict[str, Any]) -> str:
    """Crée (`ident` vide) ou change une vue : les champs absents gardent leur valeur."""
    if ident:
        if ident not in store.plan_vues:
            raise Refus("vue")
    else:
        if len(store.plan_vues) >= VUES_MAX:
            raise Refus("trop")
        ident = _nouvel_id(store)
    voulu = {**store.plan_vues.get(ident, {}), **{k: v for k, v in champs.items() if k != "id"}}
    voulu["appareils"] = [a for a in _textes(voulu.get("appareils"), 60) if a in store.pcs]
    store.plan_vues[ident] = nettoyer(voulu)
    return ident


def vues_de(store, pc: dict[str, Any] | None) -> dict[str, dict[str, Any]]:
    """Les vues de cet appareil (celles où un administrateur l'a coché)."""
    moi = str((pc or {}).get("id") or "")
    return {k: v for k, v in store.plan_vues.items() if moi and moi in v["appareils"]}


# ------------------------------------------------------------------ Caméras et détections


def _fins(hass: HomeAssistant) -> dict[str, float]:
    return hass.data.setdefault(_FINS, {})


def ecouter(hass: HomeAssistant, coord) -> Any:
    """Note la fin de chaque détection (actif → inactif). Un redémarrage ou un capteur revenu n'en est pas une."""

    @callback
    def _change(event: Event) -> None:
        eid = str(event.data.get("entity_id") or "")
        avant, apres = event.data.get("old_state"), event.data.get("new_state")
        if not eid.startswith("binary_sensor.") or avant is None or avant.state != "on" or (apres and apres.state == "on"):
            return
        if any(eid in v["cameras"].values() for v in coord.store.plan_vues.values()):
            _fins(hass)[eid] = time.monotonic()

    return hass.bus.async_listen(EVENT_STATE_CHANGED, _change)


def _detection(hass: HomeAssistant, detecteur: str, apres: float) -> dict[str, Any] | None:
    """La détection en cours, ou finie depuis moins de `apres` secondes ; None sinon."""
    etat = hass.states.get(detecteur) if detecteur else None
    if etat is None:
        return None
    if etat.state == "on":
        return {"actif": True, "depuis": etat.last_changed.isoformat(timespec="seconds"), "reste": apres}
    fin = _fins(hass).get(detecteur)
    reste = apres - (time.monotonic() - fin) if fin is not None else 0
    return {"actif": False, "depuis": etat.last_changed.isoformat(timespec="seconds"), "reste": round(reste, 1)} if reste > 0 else None


def camera_permise(hass: HomeAssistant, store, pc: dict[str, Any] | None, camera: str) -> bool:
    """Une vue de cet appareil montre-t-elle cette caméra maintenant ?"""
    for v in vues_de(store, pc).values():
        if camera not in v["cameras"] or not v["ou"]:
            continue
        # Une vue que l'on peut ouvrir en grand : la personne devant l'écran demande la caméra, elle la voit.
        if v["cameras_mode"] == "toujours" or (v["piloter"] and v["cameras_mode"] != "jamais"):
            return True
        if v["cameras_mode"] == "detection" and _detection(hass, v["cameras"][camera], v["apres"] + MARGE_S):
            return True
    return False


def detecteurs(hass: HomeAssistant, camera: str) -> list[dict[str, str]]:
    """Les capteurs de détection de l'appareil de la caméra, le plus précis d'abord : personne, présence, mouvement."""
    registre = er.async_get(hass)
    fiche = registre.async_get(camera)
    if fiche is None or not fiche.device_id:
        return []
    trouves = []
    for e in er.async_entries_for_device(registre, fiche.device_id):
        if e.domain != "binary_sensor":
            continue
        etat = hass.states.get(e.entity_id)
        classe = str(e.device_class or e.original_device_class or (etat.attributes.get("device_class") if etat else "") or "")
        mots = set(re.split(r"[^a-z]+", f"{e.entity_id} {e.unique_id} {e.translation_key or ''}".lower()))
        rang = 0 if mots & {"person", "personne", "people", "human"} else {"occupancy": 1, "presence": 1, "motion": 2}.get(classe)
        if rang is not None:
            trouves.append((rang, e.entity_id, etat.name if etat is not None else e.entity_id))
    return [{"id": i, "nom": n} for _r, i, n in sorted(trouves)]


# ------------------------------------------------------------------ Ce que montre une vue


def _pieces_du_niveau(hass: HomeAssistant, niveau: str) -> list[Any]:
    """Les pièces d'un étage de Home Assistant ; sans niveau choisi, toutes."""
    return sorted((a for a in ar.async_get(hass).async_list_areas() if not niveau or a.floor_id == niveau),
                  key=lambda a: a.name.lower())


def _est_ecran(registre: er.EntityRegistry, e: er.RegistryEntry) -> bool:
    """Une télé de Home Assistant, l'écran d'un appareil Vision, ou un PC Vision (qui n'a pas de capteur d'écran)."""
    if e.domain == "media_player":
        return (e.device_class or e.original_device_class) == "tv"
    if e.domain != "binary_sensor" or e.platform != DOMAIN:
        return False
    if e.unique_id.startswith(f"{DOMAIN}_ecran_"):
        return True
    prefixe = f"{DOMAIN}_agent_"
    return e.unique_id.startswith(prefixe) and not registre.async_get_entity_id(
        "binary_sensor", DOMAIN, f"{DOMAIN}_ecran_{e.unique_id[len(prefixe):]}")


def _entites_par_piece(hass: HomeAssistant, pieces: set[str]) -> dict[str, list[str]]:
    """Les entités de chaque pièce : la leur, sinon celle de leur appareil. Ni cachées, ni de diagnostic."""
    appareils = dr.async_get(hass)
    registre = er.async_get(hass)
    sortie: dict[str, list[str]] = {}
    for e in registre.entities.values():
        if e.disabled_by or e.hidden_by:
            continue
        if not _est_ecran(registre, e) and (e.entity_category or e.domain not in ("light", "sensor", "climate")):
            continue
        area = e.area_id
        if not area and e.device_id and (d := appareils.async_get(e.device_id)) is not None:
            area = d.area_id
        if area in pieces:
            sortie.setdefault(area, []).append(e.entity_id)
    return sortie


def _nombre(v: Any) -> float | None:
    try:
        n = float(str(v).replace(",", "."))
    except (TypeError, ValueError):
        return None
    return round(n, 1) if n == n and abs(n) < 1000 else None


def _source_temperature(hass: HomeAssistant, area: Any, entites: list[str]) -> str:
    """Le capteur réglé pour la pièce dans Home Assistant, sinon le premier capteur, sinon le thermostat."""
    choisi = getattr(area, "temperature_entity_id", None)
    if choisi:
        return str(choisi)
    etats = [s for s in (hass.states.get(e) for e in sorted(entites)) if s is not None]
    for s in etats:
        if s.domain == "sensor" and s.attributes.get("device_class") == "temperature" and _nombre(s.state) is not None:
            return s.entity_id
    return next((s.entity_id for s in etats if s.domain == "climate" and _nombre(s.attributes.get("current_temperature")) is not None), "")


def _temperature(etat: State | None) -> float | None:
    if etat is None:
        return None
    return _nombre(etat.attributes.get("current_temperature") if etat.domain == "climate" else etat.state)


def resoudre(hass: HomeAssistant, ident: str, v: dict[str, Any], images: dict[str, Any]) -> tuple[dict[str, Any], set[str]]:
    """Une vue prête à dessiner, et les entités dont un changement la modifie."""
    suivies: set[str] = set()
    areas = _pieces_du_niveau(hass, v["niveau"])
    entites = _entites_par_piece(hass, {a.id for a in areas})
    pieces = []
    for a in areas:
        place = v["pieces"].get(a.id)
        if images and place is None:
            continue  # sur une image, seulement les pièces placées par l'administrateur
        p: dict[str, Any] = {"id": a.id, "nom": a.name, **(place or {})}
        siennes = entites.get(a.id, [])
        if "temperature" in v["infos"] and (source := _source_temperature(hass, a, siennes)):
            suivies.add(source)
            p["temperature"] = _temperature(hass.states.get(source))
        if "lumieres" in v["infos"] and (lampes := [e for e in siennes if e.startswith("light.")]):
            suivies.update(lampes)
            p["allumees"] = sum(1 for e in lampes if (s := hass.states.get(e)) is not None and s.state == "on")
        if "ecrans" in v["infos"] and (ecrans := [e for e in siennes if e.startswith(("media_player.", "binary_sensor."))]):
            suivies.update(ecrans)
            p["ecrans"] = sum(1 for e in ecrans if (s := hass.states.get(e)) is not None and s.state in TELE_ALLUMEE)
        if images or "temperature" in p or "allumees" in p or "ecrans" in p:
            pieces.append(p)
    if v["defile"] == "pieces" and pieces:
        from . import maison_pc

        # Pièce par pièce, chacune dit ce qui est allumé et ce qui est éteint. Ni clé ni geste : ici on regarde.
        details = maison_pc.appareils_des_pieces(hass, None, {p["id"] for p in pieces}, False, suivies)
        for p in pieces:
            p["appareils"] = [{k: x[k] for k in ("nom", "genre", "la", "allume", "mesure", "consigne") if x.get(k) is not None}
                              for x in details.get(p["id"], [])][:APPAREILS_PIECE]
    cameras, detections = [], []
    for cam, detecteur in (v["cameras"].items() if v["cameras_mode"] != "jamais" else ()):
        etat = hass.states.get(cam)
        suivies.update(x for x in (cam, detecteur) if x)
        if etat is None or etat.state in ("unavailable", "unknown"):
            continue
        fiche = {"id": cam, "nom": etat.name}
        if v["cameras_mode"] == "toujours":
            cameras.append(fiche)
        if (d := _detection(hass, detecteur, v["apres"])) is not None:
            detections.append({**fiche, **d})
    detections.sort(key=lambda d: d["depuis"], reverse=True)
    return {
        "id": ident, "nom": nom_de(hass, v), "ou": v["ou"], "images": images,
        "unite": hass.config.units.temperature_unit, "pieces": pieces[:PIECES_MAX], "cameras_mode": v["cameras_mode"],
        "cameras": cameras, "detections": detections, "apres": v["apres"], "pause": PAUSE_S,
        "duree": min(DUREE_TOTALE, len(pieces) * v["duree_piece"]) if v["defile"] == "pieces" and pieces else v["duree"],
        "defile": v["defile"], "duree_piece": v["duree_piece"], "piloter": v["piloter"],
    }, suivies


def duree_de(hass: HomeAssistant, ident: str, v: dict[str, Any]) -> int:
    """Le temps que la vue garde l'écran : le sien, ou celui de toutes ses pièces l'une après l'autre."""
    return resoudre(hass, ident, v, {"image": True} if v["pieces"] else {})[0]["duree"] if v["defile"] == "pieces" else v["duree"]


# ------------------------------------------------------------------ Box internet

RESEAU = ("etat", "descendant", "montant", "wifi")
_RESEAU_OUI = ("on", "up", "connected", "online", "home", "true")


def nettoyer_reseau(brut: Any) -> dict[str, str]:
    """Les entités de la box, choisies par l'administrateur ; vide : rien n'est montré."""
    brut = brut if isinstance(brut, dict) else {}
    domaines = {"etat": ("binary_sensor", "sensor", "device_tracker"), "descendant": ("sensor",), "montant": ("sensor",),
                "wifi": ("switch", "binary_sensor")}
    return {k: str(brut[k]) for k in RESEAU if str(brut.get(k) or "").partition(".")[0] in domaines[k]}


def _debit(etat: State | None) -> float | None:
    """En mégabits par seconde, quelle que soit l'unité du capteur."""
    from homeassistant.exceptions import HomeAssistantError
    from homeassistant.util.unit_conversion import DataRateConverter

    try:
        n = float(etat.state) if etat is not None else None
        return None if n is None or n != n else round(DataRateConverter.convert(
            n, etat.attributes.get("unit_of_measurement"), "Mbit/s"), 1)
    except (ValueError, HomeAssistantError):
        return None


def reseau(hass: HomeAssistant, store) -> tuple[dict[str, Any] | None, set[str]]:
    """La box : connectée ou non, son Wi-Fi, ses débits. `connecte` à None : elle ne répond pas (éteinte, ou injoignable)."""
    choix = store.plan_reseau
    if not choix:
        return None, set()

    def vrai(cle: str) -> bool | None:
        e = hass.states.get(choix.get(cle, ""))
        return None if e is None or e.state in ("unavailable", "unknown", "") else e.state.lower() in _RESEAU_OUI

    return {"suivi": [k for k in RESEAU if k in choix], "connecte": vrai("etat"), "wifi": vrai("wifi"),
            "descendant": _debit(hass.states.get(choix.get("descendant", ""))),
            "montant": _debit(hass.states.get(choix.get("montant", "")))}, set(choix.values())


def _reseau_admin(hass: HomeAssistant, store) -> dict[str, Any]:
    """Les entités proposées pour la box, et ce que Vision en devine quand un même appareil les a toutes."""
    registre, appareils = er.async_get(hass), dr.async_get(hass)
    listes: dict[str, list[dict[str, str]]] = {"etat": [], "debit": [], "wifi": []}
    par_appareil: dict[str, dict[str, str]] = {}
    for e in registre.entities.values():
        if e.disabled_by or (etat := hass.states.get(e.entity_id)) is None:
            continue
        classe = str(etat.attributes.get("device_class") or "")
        mots = f"{e.entity_id} {e.unique_id} {e.translation_key or ''} {e.original_name or ''}".lower().replace(" ", "_")
        ligne = {"id": e.entity_id, "nom": str(etat.name)}
        cle = ""
        if (e.domain == "binary_sensor" and classe == "connectivity") or (e.domain == "sensor" and "up" in (etat.attributes.get("options") or [])):
            listes["etat"].append(ligne)
            cle = "etat" if re.search(r"wan|internet|connection_state", mots) else ""
        elif e.domain == "sensor" and classe == "data_rate":
            listes["debit"].append(ligne)
            # Le débit du moment, pas la capacité de la ligne.
            if not re.search(r"bandwidth|link|max|capacit", mots):
                cle = "descendant" if re.search(r"rate_down|download|received|telecharg|descend", mots) else \
                      "montant" if re.search(r"rate_up|upload|sent|envoi|montant", mots) else ""
        elif e.domain == "switch" and re.search(r"wi[-_]?fi|wlan", mots):
            listes["wifi"].append(ligne)
            cle = "wifi"
        if cle and e.device_id and appareils.async_get(e.device_id) is not None:
            par_appareil.setdefault(e.device_id, {}).setdefault(cle, e.entity_id)
    devine = max(par_appareil.values(), key=len, default={})
    connus = {x["id"] for l in listes.values() for x in l}
    for cle, eid in store.plan_reseau.items():
        if eid not in connus:
            listes["debit" if cle in ("descendant", "montant") else cle].append({"id": eid, "nom": eid})
    return {"choix": store.plan_reseau, "devine": devine if {"descendant", "montant"} <= set(devine) else {},
            **{k: sorted(l, key=lambda x: x["nom"].lower()) for k, l in listes.items()}}


def _lieu(hass: HomeAssistant, store, v: dict[str, Any]) -> tuple[dict[str, Any], set[str]]:
    """Ce qui vaut pour tout le lieu : son mode et sa box, si la vue les montre."""
    sortie, suivies = {}, set()
    if "mode" in v["infos"] and (etat := hass.states.get(store.fenetre_pc.get("mode") or "")) is not None:
        suivies.add(etat.entity_id)
        sortie["mode"] = {"nom": str(etat.name)[:40], "choisi": str(etat.state)}
    if "reseau" in v["infos"]:
        box, entites = reseau(hass, store)
        if box is not None:
            suivies |= entites
            sortie["reseau"] = {**box, **{k: v["pieces"][BOX][k] for k in ("x", "y") if BOX in v["pieces"]}}
    return sortie, suivies


async def pour_appareil(hass: HomeAssistant, store, pc: dict[str, Any] | None) -> tuple[list[dict[str, Any]], set[str]]:
    sortie, suivies = [], set()
    for ident, v in vues_de(store, pc).items():
        if not v["ou"]:
            continue
        images = await hass.async_add_executor_job(_images, dossier(hass, ident))
        vue, entites = resoudre(hass, ident, v, images)
        lieu, autres = _lieu(hass, store, v)
        sortie.append({**vue, **lieu})
        suivies |= entites | autres
    return sortie, suivies


def nom_de(hass: HomeAssistant, v: dict[str, Any]) -> str:
    """Le nom donné à la vue, sinon celui de son niveau dans Home Assistant."""
    niveau = fr.async_get(hass).async_get_floor(v["niveau"]) if v["niveau"] else None
    return v["nom"] or (niveau.name if niveau is not None else "")


def tableaux(hass: HomeAssistant, store, pc: dict[str, Any] | None) -> list[dict[str, Any]]:
    """Les tableaux de veille de cet appareil (veille_tableaux) ; le contenu arrive par /plan et son flux."""
    return [{"code": "plan", "id": k, "titre": nom_de(hass, v), "duree": duree_de(hass, k, v), "seul": v["seul"]}
            for k, v in vues_de(store, pc).items() if "veille" in v["ou"]]


def legers(hass: HomeAssistant, store, pc: dict[str, Any] | None) -> list[dict[str, Any]]:
    """Les mêmes, pour la liste des réglages de l'appareil (il choisit lesquels il montre, et combien de temps)."""
    return [{"code": t["code"], "id": t["id"], "nom": t["titre"] or textes.t("plan.titre", textes.pour(hass, pc)),
             "actif": True, "duree": t["duree"]} for t in tableaux(hass, store, pc)]


def sur_accueil(store, pc: dict[str, Any] | None) -> bool:
    return any("accueil" in v["ou"] for v in vues_de(store, pc).values())


# ------------------------------------------------------------------ Images


def dossier(hass: HomeAssistant, ident: str) -> Path:
    if not _VUE.match(ident):
        raise Refus("vue")
    return Path(hass.config.path("pc_parental", "plans", ident))


def _images(d: Path) -> dict[str, Any]:
    """{genre: version, "ratio": largeur / hauteur} ; vide sans image éteinte (la seule indispensable)."""
    from PIL import Image

    sortie: dict[str, Any] = {}
    for genre in GENRES:
        f = d / f"{genre}.webp"
        if f.is_file():
            s = f.stat()
            sortie[genre] = f"{s.st_mtime_ns // 1_000_000}-{s.st_size}"
    if "eteint" not in sortie:
        return {}
    with Image.open(d / "eteint.webp") as im:
        sortie["ratio"] = round(im.width / im.height, 4)
    return sortie


def _poser_image(d: Path, genre: str, octets: bytes | None) -> None:
    """Relit et réécrit l'image (réduite, sans métadonnées : une photo peut porter le lieu où elle a été prise)."""
    from PIL import Image, ImageOps

    f = d / f"{genre}.webp"
    if octets is None:
        f.unlink(missing_ok=True)
        return
    try:
        with Image.open(io.BytesIO(octets)) as brute:
            if brute.format not in ("PNG", "JPEG", "WEBP") or brute.width * brute.height > IMAGE_PIXELS:
                raise Refus("image")
            im = ImageOps.exif_transpose(brute).convert("RGBA")
    except Refus:
        raise
    except Exception as err:  # noqa: BLE001 - un fichier illisible, quel que soit le défaut
        raise Refus("image") from err
    im.thumbnail((IMAGE_COTE, IMAGE_COTE))
    propre = Image.new("RGBA", im.size)
    propre.paste(im)
    d.mkdir(parents=True, exist_ok=True)
    temporaire = d / f"{genre}.tmp"
    propre.save(temporaire, "WEBP", quality=88)
    temporaire.replace(f)


def _lire_image(d: Path, genre: str) -> bytes | None:
    f = d / f"{genre}.webp"
    return f.read_bytes() if genre in GENRES and f.is_file() else None


# ------------------------------------------------------------------ Portes des appareils


def _coord(hass: HomeAssistant):
    return next(iter(hass.data.get(DOMAIN, {}).values()), None)


class _Porte(HomeAssistantView):
    requires_auth = False  # l'identifiant et le secret de l'appareil, comme l'écran de veille

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def _ouvrir(self, request: web.Request):
        """(coord, appareil, corps, None) ou (None, None, None, réponse d'erreur)."""
        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return None, None, None, self.json({"ok": False, "error": "json"}, status_code=400)
        coord = _coord(self.hass)
        if coord is None:
            return None, None, None, self.json({"ok": False, "error": "loading"}, status_code=503)
        pc = coord.store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return None, None, None, self.json({"ok": False, "error": "auth"}, status_code=401)
        if refus := modules.refus(self, coord.store, "veille", langue=textes.pour(self.hass, pc)):
            return None, None, None, refus
        return coord, pc, corps, None


class PlanView(_Porte):
    url = URL
    name = "api:pc_parental:plan"

    async def post(self, request: web.Request) -> web.Response:
        coord, pc, _corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        vues, _suivies = await pour_appareil(self.hass, coord.store, pc)
        return self.json({"ok": True, "vues": vues})


class PlanImageView(_Porte):
    url = URL + "/image"
    name = "api:pc_parental:plan_image"

    async def post(self, request: web.Request) -> web.Response:
        coord, pc, corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        ident, genre = str(corps.get("vue") or ""), str(corps.get("genre") or "eteint")
        octets = None
        if ident in vues_de(coord.store, pc) and genre in GENRES:
            octets = await self.hass.async_add_executor_job(_lire_image, dossier(self.hass, ident), genre)
        if octets is None:
            return self.json({"ok": False, "error": "image"}, status_code=404)
        return web.Response(body=octets, content_type="image/webp", headers={"Cache-Control": "no-store"})


class PlanFluxView(_Porte):
    """Les vues de l'appareil, envoyées dès qu'une de leurs entités change : une détection n'attend pas un relevé."""

    url = URL + "/flux"
    name = "api:pc_parental:plan_flux"
    battement = BATTEMENT_S

    async def post(self, request: web.Request) -> web.StreamResponse:
        coord, pc, _corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        hass, store = self.hass, coord.store
        pc_id, secret = str(pc.get("id")), str(pc.get("secret") or "")
        reveil = asyncio.Event()
        fini = False
        suivies: set[str] = set()

        @callback
        def _change(event: Event) -> None:
            # Avant le premier envoi, les entités de la vue ne sont pas encore connues : tout changement compte.
            if not envoye or event.data.get("entity_id") in suivies:
                reveil.set()

        @callback
        def _arret(_event: Event) -> None:
            nonlocal fini
            fini = True
            reveil.set()

        reponse = web.StreamResponse(headers={
            "Content-Type": "text/event-stream", "Cache-Control": "no-store", "X-Accel-Buffering": "no"})
        desabonner = [hass.bus.async_listen(EVENT_STATE_CHANGED, _change), coord.async_add_listener(reveil.set),
                      hass.bus.async_listen(EVENT_HOMEASSISTANT_STOP, _arret)]
        envoye = ""
        try:
            await reponse.prepare(request)
            await reponse.write(b"retry: 5000\n\n")
            ecrit = hass.loop.time()
            while not fini:
                reveil.clear()
                courant = store.pcs.get(pc_id)
                if courant is None or str(courant.get("secret") or "") != secret or modules.coupe(store, "veille"):
                    await reponse.write(b"event: fin\ndata: {}\n\n")
                    break
                vues, nouvelles = await pour_appareil(hass, store, courant)
                suivies = nouvelles
                # « reste » baisse à chaque lecture : ce n'est pas un changement.
                signe = json.dumps([{**v, "detections": [{**d, "reste": 0} for d in v["detections"]]} for v in vues])
                if signe != envoye:
                    envoye = signe
                    await reponse.write(("data: " + json.dumps({"vues": vues}, ensure_ascii=False) + "\n\n").encode())
                    ecrit = hass.loop.time()
                elif hass.loop.time() - ecrit >= self.battement:
                    await reponse.write(b": battement\n\n")
                    ecrit = hass.loop.time()
                # Compté depuis le dernier envoi : un réveil sans rien de nouveau (le relevé passe toutes les 15 s) ne
                # repousse pas le battement, sinon l'appareil croit la connexion coupée.
                try:
                    await asyncio.wait_for(reveil.wait(), timeout=max(0.0, ecrit + self.battement - hass.loop.time()))
                except asyncio.TimeoutError:
                    continue
                await asyncio.sleep(REGROUPER_S)  # une scène allume dix lampes : un seul envoi
        except (ConnectionResetError, RuntimeError):
            pass  # l'appareil a raccroché
        finally:
            for f in desabonner:
                f()
        return reponse


# ------------------------------------------------------------------ Réglages (administrateurs)


def _etat_admin(hass: HomeAssistant, store, images: dict[str, Any]) -> dict[str, Any]:
    from . import son
    from .veille_tableaux import PUBLICS

    cameras = [{"id": s.entity_id, "nom": s.name, "detecteurs": detecteurs(hass, s.entity_id)}
               for s in hass.states.async_all("camera")]
    return {
        "ok": True,
        "vues": [{"id": k, **v, "images": images.get(k) or {}} for k, v in store.plan_vues.items()],
        "reseau": _reseau_admin(hass, store), "mode_choisi": store.fenetre_pc.get("mode") or "",
        "niveaux": [{"id": f.floor_id, "nom": f.name} for f in fr.async_get(hass).async_list_floors()],
        "pieces": [{"id": a.id, "nom": a.name, "niveau": a.floor_id or ""} for a in _pieces_du_niveau(hass, "")],
        "cameras": sorted(cameras, key=lambda c: c["nom"].lower()),
        # Un PC montre le plan dans sa fenêtre Vision, réservé au rôle qui a « Gérer » (maison_pc.py).
        "appareils": sorted(({"id": i, "nom": str(pc.get("name") or i)} for i, pc in store.pcs.items()
                             if not son.est_pc(pc) or roles.a(store, pc, "gerer")),
                            key=lambda a: a["nom"].lower()),
        "publics": list(PUBLICS),
        "cameras_publics": list(PUBLICS) if store.veille_cameras_publics is None else store.veille_cameras_publics,
        "max": VUES_MAX,
    }


def _avancer(store, ident: str, pas: int) -> None:
    """Déplace une vue d'un rang : les vues défilent dans cet ordre, sur l'accueil comme en veille."""
    ordre = list(store.plan_vues)
    i = ordre.index(ident)
    j = max(0, min(len(ordre) - 1, i + pas))
    ordre.insert(j, ordre.pop(i))
    store.plan_vues = {k: store.plan_vues[k] for k in ordre}


class PlanAdminView(HomeAssistantView):
    url = URL + "/admin"
    name = "api:pc_parental:plan_admin"
    requires_auth = True

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _entrer(self, request: web.Request):
        utilisateur = request.get("hass_user")
        if utilisateur is None or not utilisateur.is_admin:
            return None, self.json({"ok": False, "error": "admin"}, status_code=403)
        coord = _coord(self.hass)
        if coord is None:
            return None, self.json({"ok": False, "error": "loading"}, status_code=503)
        if refus := modules.refus(self, coord.store, "veille"):
            return None, refus
        return coord, None

    async def _etat(self, coord) -> web.Response:
        store = coord.store
        images = {k: await self.hass.async_add_executor_job(_images, dossier(self.hass, k)) for k in store.plan_vues}
        return self.json(_etat_admin(self.hass, store, images))

    async def get(self, request: web.Request) -> web.Response:
        coord, err = self._entrer(request)
        if err is not None:
            return err
        # L'aperçu de l'éditeur : /local ne sert jamais ces images.
        if ident := request.query.get("image"):
            genre = request.query.get("genre", "eteint")
            octets = None
            if ident in coord.store.plan_vues and genre in GENRES:
                octets = await self.hass.async_add_executor_job(_lire_image, dossier(self.hass, ident), genre)
            if octets is None:
                return self.json({"ok": False, "error": "image"}, status_code=404)
            return self.json({"ok": True, "image": base64.b64encode(octets).decode("ascii")})
        return await self._etat(coord)

    async def post(self, request: web.Request) -> web.Response:
        coord, err = self._entrer(request)
        if err is not None:
            return err
        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        try:
            await self._faire(coord.store, corps)
        except Refus as e:
            return self.json({"ok": False, "error": str(e)}, status_code=400)
        await coord.async_ecrire()
        return await self._etat(coord)

    async def _faire(self, store, corps: dict[str, Any]) -> None:
        action, ident = corps.get("action"), str(corps.get("id") or "")
        if action == "vue":
            enregistrer(store, ident, corps.get("vue") if isinstance(corps.get("vue"), dict) else {})
            return
        if action == "cameras_publics":
            from .veille_tableaux import PUBLICS

            choix = [p for p in PUBLICS if p in _textes(corps.get("publics"), 9)]
            store.veille_cameras_publics = None if len(choix) == len(PUBLICS) else choix
            return
        if action == "reseau":
            store.plan_reseau = nettoyer_reseau(corps.get("reseau"))
            return
        if ident not in store.plan_vues:
            raise Refus("vue")
        if action == "ordre":
            _avancer(store, ident, -1 if corps.get("sens") == "avant" else 1)
            return
        d = dossier(self.hass, ident)
        if action == "supprimer":
            del store.plan_vues[ident]
            await self.hass.async_add_executor_job(lambda: shutil.rmtree(d, ignore_errors=True))
            return
        if action == "image" and corps.get("genre") in GENRES:
            octets = None
            if corps.get("image"):
                try:
                    octets = base64.b64decode(str(corps["image"]).split(",", 1)[-1], validate=True)
                except (binascii.Error, ValueError) as e:
                    raise Refus("image") from e
                if len(octets) > IMAGE_OCTETS:
                    raise Refus("image_lourde")
            await self.hass.async_add_executor_job(_poser_image, d, corps["genre"], octets)
            return
        raise Refus("action")


def enregistrer_vues(hass: HomeAssistant) -> None:
    from . import plan_appli

    plan_appli.enregistrer_vues(hass)
    for vue in (PlanView, PlanImageView, PlanFluxView, PlanAdminView):
        hass.http.register_view(vue(hass))

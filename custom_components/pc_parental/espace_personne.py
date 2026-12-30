"""2.5.12.102 : l'espace d'une personne, sur l'écran de blocage et dans la fenêtre Vision de son PC (agent 1.121.0).

En plus de ce que montre `ecran_personne.py` (pièce, devoirs, notes), la personne règle le chauffage de sa pièce, dans
une marge autour de la consigne prévue, et commande les appareils de sa pièce. Tout se règle avec le service
`pc_parental.ecran_personne_regler` ; rien n'est proposé sans réglage.

    POST /api/pc_parental/ecran/action  {"id", "secret", "geste": "consigne", "valeur": 20.5}
                                        {"id", "secret", "appareil": "<clé>", "geste": "allumer"}

Règles :
- la personne vient de l'appareil, jamais de la requête, et l'appareil n'envoie jamais d'entity_id : il désigne un
  appareil de la pièce par sa clé, et seuls ceux de SA personne répondent ;
- un PC partagé ne commande rien (un autre pourrait s'en servir) ;
- chauffage : la consigne reste entre la consigne prévue et l'écart choisi (2 °C par défaut), au demi-degré. Vision
  n'écrit que sur le radiateur ; ce qui pose la consigne prévue reprend la main tout seul. Consigne prévue inconnue,
  réglage suspendu (`chauffage_permis`) ou radiateur hors du mode manuel : lecture seule ;
- une télé suivie par Vision et fermée ne se rouvre pas d'ici : on peut seulement l'éteindre ou baisser le son.
"""
from __future__ import annotations

import asyncio
import hashlib
import logging
import re
import time
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import HomeAssistantError

from . import textes
from .const import AGENT_TIMEOUT, DOMAIN

_LOGGER = logging.getLogger(__name__)

URL = "/api/pc_parental/ecran/action"
ENTITES = ("chauffage", "chauffage_base", "chauffage_permis")
ECART_DEFAUT = 2.0
ECART_MAX = 5.0
PAS = 0.5
APPAREILS_MAX = 12
ABSENTS = ("unavailable", "unknown", "")
INTERRUPTEURS = ("light", "switch", "fan", "input_boolean")
DOMAINES = (*INTERRUPTEURS, "media_player", "climate")
# Au plus ce nombre de gestes par minute et par appareil : une touche restée enfoncée ne noie pas Home Assistant.
GESTES_MINUTE = 60
# 2.5.12.108 : le nom d'un calque de la vue (ecran_personne.py) : ce qui s'allume sur le plan avec l'appareil.
CALQUE = re.compile(r"^[a-z][a-z0-9_]{0,19}$")
DELAI = 10
_GESTES = f"{DOMAIN}_espace_gestes"

# Les touches d'une télécommande Android TV (remote.send_command).
TOUCHES = {
    "haut": "DPAD_UP", "bas": "DPAD_DOWN", "gauche": "DPAD_LEFT", "droite": "DPAD_RIGHT", "ok": "DPAD_CENTER",
    "retour": "BACK", "accueil": "HOME", "plus": "VOLUME_UP", "moins": "VOLUME_DOWN", "muet": "MUTE",
    "lecture": "MEDIA_PLAY_PAUSE",
}
# Sans télécommande : geste → (service du lecteur, fonction exigée du lecteur dans supported_features).
LECTEUR = {
    "allumer": ("turn_on", 128), "eteindre": ("turn_off", 256), "plus": ("volume_up", 1024 | 4),
    "moins": ("volume_down", 1024 | 4), "muet": ("volume_mute", 8), "lecture": ("media_play_pause", 16384 | 1),
    "precedent": ("media_previous_track", 16), "suivant": ("media_next_track", 32),
}
# Ce qui reste permis sur une télé que Vision garde fermée.
SI_FERMEE = ("eteindre", "moins")


class Refus(Exception):
    """Un geste refusé : une clé du catalogue serveur, montrée à la personne."""

    def __init__(self, code: str, statut: int = 409, **champs: Any) -> None:
        super().__init__(code)
        self.code, self.statut, self.champs = code, statut, champs


def _domaine(entite: str) -> str:
    return entite.split(".", 1)[0]


def cle(entite: str) -> str:
    """Le nom court d'un appareil pour le PC : stable, et sans rien dire de l'entité."""
    return hashlib.sha256(entite.encode()).hexdigest()[:10]


# ------------------------------------------------------------------ Réglage


def valider_appareils(brut: Any) -> list[dict[str, Any]]:
    """La liste réglée par l'administrateur. ValueError si une ligne est illisible."""
    if not isinstance(brut, list) or len(brut) > APPAREILS_MAX:
        raise ValueError("appareils")
    sortie, vus = [], set()
    for a in brut:
        if not isinstance(a, dict) or not set(a) <= {"entite", "nom", "telecommande", "vision", "calque", "x", "y"}:
            raise ValueError("appareils")
        entite = str(a.get("entite") or "").strip()
        if entite.count(".") != 1 or _domaine(entite) not in DOMAINES or entite in vus:
            raise ValueError(entite or "appareils")
        vus.add(entite)
        ligne: dict[str, Any] = {"entite": entite, "nom": str(a.get("nom") or "").strip()[:40]}
        telecommande = str(a.get("telecommande") or "").strip()
        if telecommande:
            if _domaine(telecommande) != "remote" or _domaine(entite) != "media_player":
                raise ValueError(telecommande)
            ligne["telecommande"] = telecommande
        if a.get("vision"):
            ligne["vision"] = str(a["vision"])[:60]
        if a.get("calque"):
            if not CALQUE.match(str(a["calque"])):
                raise ValueError("calque")
            ligne["calque"] = str(a["calque"])
        # La place sur la première image de la vue, en pour cent (0 à 100) ; sans place, l'appareil est dans la liste.
        if a.get("x") is not None and a.get("y") is not None:
            x, y = float(a["x"]), float(a["y"])
            if not (0 <= x <= 100 and 0 <= y <= 100):
                raise ValueError("x, y")
            ligne["x"], ligne["y"] = round(x, 1), round(y, 1)
        sortie.append(ligne)
    return sortie


def valider_ecart(brut: Any) -> float:
    ecart = float(brut)
    if not PAS <= ecart <= ECART_MAX:
        raise ValueError("chauffage_ecart")
    return round(ecart * 2) / 2


# ------------------------------------------------------------------ Chauffage


def _nombre(brut: Any) -> float | None:
    try:
        n = float(str(brut).replace(",", "."))
    except (TypeError, ValueError):
        return None
    return n if -60 < n < 120 else None


def chauffage(hass: HomeAssistant, r: dict[str, Any], langue: str | None = None) -> dict[str, Any] | None:
    """Le radiateur de la pièce et ce que la personne peut y régler. None : pas de radiateur réglé."""
    entite = str(r.get("chauffage") or "")
    etat = hass.states.get(entite) if entite else None
    if etat is None:
        return None
    ecart = float(r.get("chauffage_ecart") or ECART_DEFAUT)
    base_etat = hass.states.get(str(r.get("chauffage_base") or ""))
    base = _nombre(base_etat.state) if base_etat is not None else None
    permis = str(r.get("chauffage_permis") or "")
    permis_etat = hass.states.get(permis) if permis else None
    raison = ""
    if etat.state in ABSENTS:
        raison = "injoignable"
    elif base is None:
        raison = "sans_prevu"
    elif permis and (permis_etat is None or permis_etat.state != "on"):
        raison = "suspendu"  # dans le doute (entité absente), on ne règle pas
    elif etat.state != "heat":
        raison = "mode"
    sortie: dict[str, Any] = {
        "mesure": _nombre(etat.attributes.get("current_temperature")),
        "consigne": _nombre(etat.attributes.get("temperature")),
        "prevu": base, "ecart": ecart, "pas": PAS, "reglable": not raison,
        "raison": textes.t(f"espace.chauffage_{raison}", langue) if raison else "",
        "chauffe": etat.attributes.get("hvac_action") == "heating",
        "unite": str(hass.config.units.temperature_unit),
    }
    if base is not None:
        sortie["min"] = max(base - ecart, _nombre(etat.attributes.get("min_temp")) or base - ecart)
        sortie["max"] = min(base + ecart, _nombre(etat.attributes.get("max_temp")) or base + ecart)
    return sortie


async def regler_chauffage(hass: HomeAssistant, r: dict[str, Any], valeur: Any) -> tuple[float | None, float]:
    """Pose la consigne demandée, dans la marge. Rend (avant, après)."""
    c = chauffage(hass, r)
    if c is None:
        raise Refus("espace.inconnu", 404)
    if not c["reglable"]:
        raise Refus("espace.chauffage_ferme")
    n = None if isinstance(valeur, bool) else _nombre(valeur)
    if n is None:
        raise Refus("espace.inconnu", 400)
    n = round(n * 2) / 2
    if not c["min"] <= n <= c["max"]:
        raise Refus("espace.chauffage_marge", mini=_degres(c["min"]), maxi=_degres(c["max"]))
    if n != c["consigne"]:
        await _appeler(hass, "climate", "set_temperature", {"entity_id": r["chauffage"], "temperature": n})
    return c["consigne"], n


def _degres(n: float) -> str:
    return f"{n:g}"


# ------------------------------------------------------------------ Appareils de la pièce


def _fermee(store, a: dict[str, Any]) -> bool:
    """La télé est suivie par Vision et fermée en ce moment. Fiche disparue : on la tient pour fermée."""
    if not a.get("vision"):
        return False
    pc = store.pcs.get(a["vision"])
    return pc is None or bool(store.evaluate(pc).get("locked"))


def gestes(hass: HomeAssistant, store, a: dict[str, Any]) -> list[str]:
    """Ce que cet appareil accepte en ce moment, dans l'ordre d'affichage."""
    etat = hass.states.get(a["entite"])
    domaine = _domaine(a["entite"])
    if domaine in INTERRUPTEURS:
        return [] if etat is None or etat.state in ABSENTS else ["allumer", "eteindre"]
    if domaine != "media_player":
        return []
    remote = hass.states.get(a["telecommande"]) if a.get("telecommande") else None
    if remote is not None and remote.state not in ABSENTS:
        permis = ["allumer", "eteindre", *TOUCHES]
    elif etat is not None and etat.state not in ABSENTS:
        fonctions = int(etat.attributes.get("supported_features") or 0)
        permis = [g for g, (_s, bits) in LECTEUR.items() if fonctions & bits]
    else:
        return []
    return [g for g in permis if g in SI_FERMEE] if _fermee(store, a) else permis


def appareils(hass: HomeAssistant, store, r: dict[str, Any], langue: str | None = None) -> list[dict[str, Any]]:
    """Les appareils de la pièce, pour le PC. Le radiateur réglé y figure pour sa place sur le plan."""
    sortie = []
    for a in r.get("appareils") or []:
        domaine = _domaine(a["entite"])
        if domaine == "climate" and a["entite"] != r.get("chauffage"):
            continue
        etat = hass.states.get(a["entite"])
        remote = hass.states.get(a["telecommande"]) if a.get("telecommande") else None
        la = any(e is not None and e.state not in ABSENTS for e in (etat, remote))
        source = etat if etat is not None and etat.state not in ABSENTS else remote
        fermee = domaine == "media_player" and _fermee(store, a)
        ligne = {
            "cle": cle(a["entite"]), "nom": a.get("nom") or (str(etat.name)[:40] if etat is not None else ""),
            "genre": "chauffage" if domaine == "climate" else "tele" if a.get("telecommande") else
                     "lecteur" if domaine == "media_player" else "lampe" if domaine == "light" else "prise",
            "la": la, "allume": la and source.state not in ("off", "standby"), "gestes": gestes(hass, store, a),
            "raison": textes.t("espace.appareil_injoignable", langue) if not la else
                      textes.t("espace.tele_fermee", langue) if fermee else "",
        }
        if domaine == "media_player" and etat is not None:
            volume = etat.attributes.get("volume_level")
            ligne["volume"] = round(volume * 100) if isinstance(volume, (int, float)) else None
            ligne["titre"] = str(etat.attributes.get("media_title") or etat.attributes.get("app_name") or "")[:80]
        calque = a.get("calque") or ("radiateur" if domaine == "climate" else "")
        if calque:
            ligne["calque"] = calque
        if "x" in a:
            ligne["x"], ligne["y"] = a["x"], a["y"]
        sortie.append(ligne)
    return sortie


async def commander(hass: HomeAssistant, store, r: dict[str, Any], cle_appareil: str, geste: str) -> dict[str, Any]:
    a = next((x for x in r.get("appareils") or [] if cle(x["entite"]) == cle_appareil), None)
    if a is None or _domaine(a["entite"]) == "climate":
        raise Refus("espace.inconnu", 404)
    permis = gestes(hass, store, a)
    if geste not in permis:
        if _domaine(a["entite"]) == "media_player" and _fermee(store, a):
            raise Refus("espace.tele_fermee")
        raise Refus("espace.appareil_injoignable" if not permis else "espace.inconnu")
    domaine = _domaine(a["entite"])
    if domaine in INTERRUPTEURS:
        await _appeler(hass, domaine, "turn_on" if geste == "allumer" else "turn_off", {"entity_id": a["entite"]})
        return a
    remote = hass.states.get(a["telecommande"]) if a.get("telecommande") else None
    if remote is not None and remote.state not in ABSENTS:
        if geste in TOUCHES:
            await _appeler(hass, "remote", "send_command", {"entity_id": a["telecommande"], "command": [TOUCHES[geste]]})
        else:
            await _appeler(hass, "remote", "turn_on" if geste == "allumer" else "turn_off", {"entity_id": a["telecommande"]})
        return a
    donnees: dict[str, Any] = {"entity_id": a["entite"]}
    if geste == "muet":
        etat = hass.states.get(a["entite"])
        donnees["is_volume_muted"] = not (etat is not None and etat.attributes.get("is_volume_muted"))
    await _appeler(hass, "media_player", LECTEUR[geste][0], donnees)
    return a


async def _appeler(hass: HomeAssistant, domaine: str, service: str, donnees: dict[str, Any]) -> None:
    try:
        async with asyncio.timeout(DELAI):
            await hass.services.async_call(domaine, service, donnees, blocking=True)
    except (HomeAssistantError, ValueError, TimeoutError) as err:
        _LOGGER.warning("Espace : %s.%s sans effet : %s", domaine, service, err)
        raise Refus("espace.echec", 502) from err


# ------------------------------------------------------------------ Pour l'écran et la fenêtre


def seul(store, pc: dict[str, Any]) -> bool:
    """Le PC n'appartient qu'à sa personne principale."""
    personne = str(pc.get("person") or "")
    return bool(personne) and store.proprietaires(pc) == [personne]


def donnees(hass: HomeAssistant, store, pc: dict[str, Any], r: dict[str, Any]) -> dict[str, Any]:
    langue = textes.pour(hass, pc)
    if not seul(store, pc):
        return {"chauffage": None, "appareils": [], "allumes": []}
    chaud, liste = chauffage(hass, r, langue), appareils(hass, store, r, langue)
    return {"chauffage": chaud, "appareils": liste, "allumes": allumes(store, pc, chaud, liste)}


def _pc_allume(store, pc: dict[str, Any]) -> bool:
    """Le PC qui demande est forcément allumé ; depuis un téléphone, un PC de la même personne a donné signe de vie."""
    from . import son

    if son.est_pc(pc):
        return True
    recent = time.time() - AGENT_TIMEOUT.total_seconds()
    return any(son.est_pc(x) and x.get("person") == pc.get("person") and seul(store, x)
               and float(x.get("last_seen") or 0) > recent for x in store.pcs.values())


def allumes(store, pc: dict[str, Any], chaud: dict[str, Any] | None, liste: list[dict[str, Any]]) -> list[str]:
    """Les calques à poser sur le plan : le PC de la personne, le radiateur quand il chauffe, les appareils allumés."""
    sortie = {"pc"} if _pc_allume(store, pc) else set()
    if chaud is not None and chaud["chauffe"]:
        sortie.add("radiateur")
    sortie.update(a["calque"] for a in liste if a.get("calque") and a["genre"] != "chauffage" and a["allume"])
    return sorted(sortie)


def a_faire(hass: HomeAssistant, store, pc: dict[str, Any]) -> list[dict[str, Any]]:
    """Les tâches de la personne et celles de tout le monde, avec de quoi les déclarer faites, même PC ouvert."""
    from . import taches_gestion

    try:
        return taches_gestion.pour_appareil(hass, store, pc)
    except Exception:  # noqa: BLE001 - l'espace s'affiche même sans ses tâches
        _LOGGER.exception("Espace : tâches")
        return []


def _trop(hass: HomeAssistant, pc_id: str) -> bool:
    maintenant = time.monotonic()
    tous = hass.data.setdefault(_GESTES, {})
    recents = [t for t in tous.get(pc_id, []) if maintenant - t < 60]
    trop = len(recents) >= GESTES_MINUTE
    if not trop:
        recents.append(maintenant)
    tous[pc_id] = recents
    return trop


class EspaceActionView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:espace_action"
    requires_auth = False  # le secret de l'appareil, comme les autres vues d'agent

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
        from . import ecran_personne, journal_gestes

        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        coords = list(self.hass.data.get(DOMAIN, {}).values())
        if not coords:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        store = coords[0].store
        pc = store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        textes.noter_langue(pc, corps)
        langue = textes.pour(self.hass, pc)
        personne = str(pc.get("person") or "")
        r = ecran_personne.reglage(store, personne)
        geste = str(corps.get("geste") or "")
        try:
            if not r or not seul(store, pc):
                raise Refus("espace.inconnu", 403)
            if _trop(self.hass, str(pc.get("id") or corps["id"])):
                raise Refus("espace.trop", 429)
            fiche = self.hass.states.get(personne)
            qui = str(fiche.name) if fiche is not None else str(pc.get("name") or "")
            if geste == "consigne":
                avant, apres = await regler_chauffage(self.hass, r, corps.get("valeur"))
                if avant != apres:
                    journal_gestes.noter(self.hass, qui, "chauffage", str(r.get("piece") or r["chauffage"]),
                                         str(pc.get("name") or ""), "" if avant is None else _degres(avant),
                                         _degres(apres), par="appareil")
            else:
                a = await commander(self.hass, store, r, str(corps.get("appareil") or ""), geste)
                if geste in ("allumer", "eteindre"):
                    journal_gestes.noter(self.hass, qui, geste, a.get("nom") or a["entite"], str(pc.get("name") or ""),
                                         par="appareil")
        except Refus as err:
            return self.json({"ok": False, "error": err.code.split(".", 1)[1],
                              "retour": textes.t(err.code, langue, **err.champs), **donnees(self.hass, store, pc, r)},
                             status_code=err.statut)
        rep = donnees(self.hass, store, pc, r)
        if geste == "consigne" and rep["chauffage"] is not None:
            rep["chauffage"]["consigne"] = apres  # le radiateur répond parfois quelques secondes plus tard
        return self.json({"ok": True, "retour": "", **rep})

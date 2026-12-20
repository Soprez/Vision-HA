"""Questions bonus : les points d'accès (appareil et administrateur), voir questions.py.

Appareil (secret de l'appareil, comme les autres vues d'agent) :
    POST /api/pc_parental/questions  {"id", "secret", "op": "etat"}                       → le réglage, ce qui reste
                                     {"id", "secret", "op": "commencer"}                  → la série (question + jeton)
                                     {"id", "secret", "op": "repondre", "jeton", "reponse"} → corrigé, suite ou fin
    Chaque réponse porte "retour" : la phrase à afficher, dans la langue de l'appareil.

Administrateur (compte Home Assistant administrateur) :
    GET  /api/pc_parental/questions/admin                    → banque, réglages, compte du jour, niveaux
    POST /api/pc_parental/questions/admin  {"op": "regler", "personne", "niveau", "mode", "objectif", "minutes", "max", "tables"}
                                           {"op": "ajouter", "question", "reponses", "niveaux", "personnes", "id"?}
                                           {"op": "retirer", "id"} · {"op": "activer", "id", "actif"}
                                           {"op": "importer", "csv", "remplacer"} · {"op": "exporter"}
"""
from __future__ import annotations

import logging
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant
from homeassistant.util import dt as dt_util

from . import modules, questions as qz, textes
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

URL = "/api/pc_parental/questions"
URL_ADMIN = "/api/pc_parental/questions/admin"
EVENEMENT = f"{DOMAIN}_questions"


def _coord(hass: HomeAssistant):
    entrees = list(hass.data.get(DOMAIN, {}).values())
    return entrees[0] if entrees else None


def _jour() -> str:
    return dt_util.now().strftime("%Y-%m-%d")


def _appareils(store, personne: str) -> list[dict[str, Any]]:
    return [pc for pc in store.pcs.values() if str(pc.get("person") or "") == personne]


def _coupe(store) -> bool:
    return modules.coupe(store, "temps_gagne") or modules.coupe(store, "temps")


def _possible(store, personne: str) -> tuple[str | None, list[dict[str, Any]]]:
    r = qz.reglage(store, personne) or {}
    return qz.possible(store, _appareils(store, personne), str(r.get("mode") or "immediat"), int(r.get("minutes") or 0),
                       dt_util.now().replace(tzinfo=None), qz.maintenant())


def _refus(cle: str, langue: str, **champs: Any) -> str:
    return textes.t(f"qz.{cle}", langue, **champs)


async def donner(hass: HomeAssistant, coord, personne: str) -> tuple[int, float, str | None]:
    """Une série gagnée : donne le temps (rogné au plafond). Rend (minutes, heure de fin, raison si rien donné)."""
    store = coord.store
    raison, cibles = _possible(store, personne)
    if raison:
        return 0, 0.0, raison
    minutes = qz.accorder(store, personne, _jour())
    if minutes <= 0:
        return 0, 0.0, "plafond"
    fin = 0.0
    for pc in cibles:
        fin = max(fin, store.ajouter_temps(pc, minutes))
    hass.bus.async_fire(EVENEMENT, {"personne": personne, "minutes": minutes, "fin": fin})
    _LOGGER.info("Vision (questions) : %s a gagné %s min.", personne, minutes)
    await coord.async_ecrire(structurel=False)
    return minutes, fin, None


def pour_releve(store, pc: dict[str, Any]) -> dict[str, Any] | None:
    """Le bloc « questions » du relevé : None si rien à proposer à cet appareil."""
    personne = str(pc.get("person") or "")
    r = qz.reglage(store, personne) if personne else None
    if not r or _coupe(store):
        return None
    raison, _ = _possible(store, personne)
    reste = qz.reste(store, personne, _jour())
    return {"mode": r["mode"], "objectif": r["objectif"], "minutes": r["minutes"], "reste": reste,
            "possible": raison is None and reste > 0, "raison": raison or ("plafond" if reste <= 0 else "")}


class PcParentalQuestionsView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:questions"
    requires_auth = False

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _etat(self, store, personne: str, langue: str) -> dict[str, Any]:
        r = qz.reglage(store, personne)
        if not r:
            return {"ok": True, "actif": False, "retour": _refus("inactif", langue)}
        jour = _jour()
        suivi = qz.donnees(store)["suivi"].get(personne) or {}
        raison, _ = _possible(store, personne)
        reste = qz.reste(store, personne, jour)
        if not raison and reste <= 0:
            raison = "plafond"
        pause = float(suivi.get("pause") or 0) - qz.maintenant()
        if not raison and pause > 0:
            raison = "pause"
        return {"ok": True, "actif": True, "mode": r["mode"], "objectif": r["objectif"], "minutes": r["minutes"],
                "max": r["max"], "reste": reste, "possible": raison is None, "raison": raison or "",
                "retour": _refus(raison, langue, minutes=r["minutes"] if raison != "pause" else max(1, int((pause + 59) // 60)),
                                 max=r["max"]) if raison else textes.t(f"qz.invite_{r['mode']}", langue, bonnes=r["objectif"], minutes=r["minutes"]),
                "serie": qz.public(suivi.get("serie"), r["objectif"])}

    async def post(self, request: web.Request) -> web.Response:
        try:
            corps: dict[str, Any] = await request.json()
        except ValueError:
            return self.json({"ok": False, "error": "json"}, status_code=400)
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        store = coord.store
        pc = store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        textes.noter_langue(pc, corps)
        langue = textes.pour(self.hass, pc)
        if refus := modules.refus(self, store, "temps_gagne", langue=langue):
            return refus
        if refus := modules.refus(self, store, "temps", langue=langue):
            return refus
        personne = str(pc.get("person") or "")
        op = str(corps.get("op") or "etat")
        if not personne:
            return self.json({"ok": True, "actif": False, "retour": _refus("sans_personne", langue)})
        r = qz.reglage(store, personne)
        if op == "etat" or not r:
            return self.json(self._etat(store, personne, langue))
        jour, maintenant = _jour(), qz.maintenant()
        try:
            if op == "commencer":
                raison, _ = _possible(store, personne)
                serie = qz.commencer(store, personne, maintenant, jour, raison)
                await store.async_save()
                return self.json({"ok": True, "serie": qz.public(serie, r["objectif"])})
            if op == "repondre":
                rep = str(corps.get("reponse") or "")[:qz.TEXTE_MAX]
                res = qz.repondre(store, personne, str(corps.get("jeton") or ""), rep, maintenant, jour)
            else:
                return self.json({"ok": False, "error": "op"}, status_code=400)
        except qz.Refus as refus:
            return self.json({"ok": False, "error": refus.cle,
                              "retour": _refus(refus.cle, langue, **{"minutes": r["minutes"], "max": r["max"], **refus.champs})},
                             status_code=409 if refus.cle in ("jeton", "trop_vite") else 200)
        sortie: dict[str, Any] = {"ok": True, "juste": res["juste"], "expiree": res["expiree"],
                                  "attendu": "" if res["juste"] else res["attendu"], "fin": res["fin"] or ""}
        if res["fin"] == "gagne":
            minutes, fin, raison = await donner(self.hass, coord, personne)
            sortie["minutes"] = minutes
            sortie["retour"] = (textes.t("qz.gagne", langue, bonnes=r["objectif"], minutes=minutes, heure=textes.heure(fin, langue))
                                if minutes else _refus(f"gagne_sans_{raison}" if raison in ("plafond", "verrou", "hors_creneau")
                                                       else "gagne_sans_plafond", langue, bonnes=r["objectif"], max=r["max"]))
        elif res["fin"] == "perdu":
            sortie["retour"] = textes.t("qz.perdu", langue, erreurs=qz.ERREURS_MAX, minutes=qz.PAUSE_PERTE // 60)
            await store.async_save()
        else:
            sortie["serie"] = qz.public(res["serie"], r["objectif"])
            await store.async_save()
        return self.json(sortie)


class PcParentalQuestionsAdminView(HomeAssistantView):
    url = URL_ADMIN
    name = "api:pc_parental:questions_admin"
    requires_auth = True

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _admin(self, request: web.Request) -> web.Response | None:
        utilisateur = request.get("hass_user")
        if utilisateur is None or not utilisateur.is_admin:
            return self.json({"ok": False, "error": "admin", "retour": textes.t("commun.reserve_admins", textes.ha(self.hass))},
                             status_code=403)
        return None

    def _etat(self, store) -> dict[str, Any]:
        d = qz.donnees(store)
        personnes = sorted({str(pc.get("person") or "") for pc in store.pcs.values()} - {""})

        def nom(eid: str) -> str:
            e = self.hass.states.get(eid)
            return str(e.name) if e is not None and e.name else eid.split(".")[-1]

        return {"ok": True, "niveaux": list(qz.NIVEAUX), "modes": list(qz.MODES),
                "defauts": {"objectif": qz.OBJECTIF_DEFAUT, "minutes": qz.MINUTES_DEFAUT, "max": qz.MAX_DEFAUT},
                "personnes": [{"entite": p, "nom": nom(p), "reglage": d["reglages"].get(p), "jour": qz.journal(store, p)}
                              for p in personnes],
                "banque": d["banque"], "actif": not _coupe(store)}

    async def get(self, request: web.Request) -> web.Response:
        if refus := self._admin(request):
            return refus
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        return self.json(self._etat(coord.store))

    async def post(self, request: web.Request) -> web.Response:
        if refus := self._admin(request):
            return refus
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        store = coord.store
        op = str(corps.get("op") or "")
        langue = textes.ha(self.hass)
        if op == "exporter":
            return self.json({"ok": True, "csv": qz.exporter(store)})
        try:
            fait = gerer(store, corps)
        except ValueError as err:
            return self.json({"ok": False, "error": str(err), "retour": textes.t(f"qz.admin_{err}", langue)
                              if str(err) in ADMIN_ERREURS else textes.t("qz.admin_refus", langue)}, status_code=400)
        await store.async_save()
        return self.json({**self._etat(store), **fait})


ADMIN_ERREURS = ("personne", "niveau", "mode", "objectif", "minutes", "question", "reponses", "cible", "trop", "id", "op")


def gerer(store, corps: dict[str, Any]) -> dict[str, Any]:
    """Un geste d'administration sur la banque ou les réglages (vue et services). ValueError(champ) si refusé."""
    op = str(corps.get("op") or "")
    if op == "regler":
        qz.regler(store, str(corps.get("personne") or ""), str(corps.get("niveau") or ""),
                  str(corps.get("mode") or "immediat"), int(corps.get("objectif") or qz.OBJECTIF_DEFAUT),
                  int(corps.get("minutes") or qz.MINUTES_DEFAUT), int(corps.get("max") or qz.MAX_DEFAUT),
                  corps.get("tables", True) is not False)
        return {}
    if op == "ajouter":
        return {"id": qz.ajouter(store, corps.get("question") or "", corps.get("reponses") or [],
                                 corps.get("niveaux") or [], corps.get("personnes") or [], str(corps.get("id") or ""))}
    if op == "retirer":
        if not qz.retirer(store, str(corps.get("id") or "")):
            raise ValueError("id")
        return {}
    if op == "activer":
        if not qz.activer(store, str(corps.get("id") or ""), bool(corps.get("actif"))):
            raise ValueError("id")
        return {}
    if op == "importer":
        ajoutees, refusees = qz.importer(store, str(corps.get("csv") or ""), bool(corps.get("remplacer")))
        return {"ajoutees": ajoutees, "refusees": refusees}
    raise ValueError("op")


def enregistrer(hass: HomeAssistant) -> None:
    hass.http.register_view(PcParentalQuestionsView(hass))
    hass.http.register_view(PcParentalQuestionsAdminView(hass))

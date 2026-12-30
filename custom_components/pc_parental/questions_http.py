"""Questions bonus : les points d'accès (appareil et administrateur), voir questions.py.

Appareil (secret de l'appareil, comme les autres vues d'agent) :
    POST /api/pc_parental/questions  {"id", "secret", "op": "etat"}                       → le réglage, ce qui reste
                                     {"id", "secret", "op": "commencer"}                  → la série (question + jeton)
                                     {"id", "secret", "op": "repondre", "jeton", "reponse"} → corrigé, suite ou fin
    Chaque réponse porte "retour" : la phrase à afficher, dans la langue de l'appareil.

Administrateur (compte Home Assistant administrateur) :
    GET  /api/pc_parental/questions/admin                    → banque, réglages, compte du jour, niveaux, statistiques
    POST /api/pc_parental/questions/admin  {"op": "regler", "personne", "niveau", "mode", "objectif", "minutes", "max", "tables",
                                            "integree", "revision", "chrono", "adaptatif"}
    POST /api/pc_parental/questions/admin  {"op": "palier", "personne", "echelle": "+"|"x", "palier": 1-5}
                                           {"op": "ajouter", "question", "reponses", "niveaux", "personnes", "id"?,
                                            "faux", "image", "theme"}
                                           {"op": "image", "nom", "donnees" (base64 PNG ou JPEG)} → {"nom"}
                                           {"op": "retirer", "id"} · {"op": "activer", "id", "actif"}
                                           {"op": "importer", "csv", "remplacer"} · {"op": "exporter"}
"""
from __future__ import annotations

import asyncio
import base64
import binascii
import logging
import math
from pathlib import Path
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


def dossier_images(hass: HomeAssistant) -> Path:
    """Les images envoyées par l'administrateur (hors du dossier de l'intégration, qu'un déploiement remplace)."""
    return Path(hass.config.path("pc_parental", "questions_images"))


_CHARGE: asyncio.Task | None = None


async def assurer_banque(hass: HomeAssistant) -> None:
    """La banque intégrée et les images, lues une fois hors de la boucle."""
    global _CHARGE
    if qz._INTEGREE is not None:
        return
    if _CHARGE is None or (_CHARGE.done() and _CHARGE.exception() is not None):
        # 2.5.12.50 : une coroutine (une tâche ne prend pas de « future » : TypeError au premier appel, d'où une
        # erreur 500 tant que rien d'autre n'avait lu la banque).
        async def _lire() -> None:
            await hass.async_add_executor_job(qz.charger_integree, dossier_images(hass))

        _CHARGE = hass.async_create_task(_lire())
    await asyncio.shield(_CHARGE)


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


def _fin_par_bonne(store, cibles: list[dict[str, Any]], pc: dict[str, Any] | None = None) -> float:
    """La réouverture de cet appareil s'il est fermé (2.5.12.70), sinon la plus proche parmi ceux de la personne."""
    moment, maintenant = dt_util.now().replace(tzinfo=None), qz.maintenant()
    if pc is not None and (f := qz.fin_coupure(store, pc, moment, maintenant)):
        return f
    fins = [f for x in cibles if (f := qz.fin_coupure(store, x, moment, maintenant))]
    return min(fins) if fins else 0.0


def _vise(store, personne: str, cibles: list[dict[str, Any]], pc: dict[str, Any] | None = None) -> float:
    """La réouverture visée (fin moins l'avance, bornée par la plage en cours) ; 0 pendant une plage « fixe »."""
    fin_ref = _fin_par_bonne(store, cibles, pc)
    if not fin_ref:
        return 0.0
    avance = qz.credit(store, personne)
    cible = pc if pc is not None and qz.fin_coupure(store, pc, dt_util.now().replace(tzinfo=None), qz.maintenant()) else (cibles[0] if cibles else None)
    borne = store.avance_max(cible, dt_util.now().replace(tzinfo=None)) if cible is not None and hasattr(store, "avance_max") else 0
    return fin_ref - (min(avance, borne) if borne else avance) * 60


def _repoussee(store, personne: str, pc: dict[str, Any] | None) -> float:
    """2.5.12.104 : pendant une plage « fixe » (la pause du soir), l'heure de la fermeture suivante une fois repoussée
    par l'avance gagnée ; 0 si rien ne se repousse."""
    f = getattr(store, "fermeture_repoussee", None)
    if pc is None or f is None:
        return 0.0
    moment = dt_util.now().replace(tzinfo=None)
    fin = f(pc, moment, qz.credit(store, personne))
    return qz.maintenant() + (fin - moment).total_seconds() if fin else 0.0


def _rouvrir(store, personne: str) -> tuple[float, list[str]]:
    """2.5.12.70 : rouvre chaque appareil fermé de la personne dont la fin, moins l'avance gagnée, est passée.

    L'ouverture est marquée « questions » (heure de fin de la coupure rattrapée) : la règle qui repose le même verrou
    chaque heure ne l'efface pas (voir __init__, service lock). Rend (heure de fin la plus tardive, ids rouverts) ;
    l'avance est soldée quand plus aucun appareil de la personne n'est fermé avec une fin connue."""
    avance = qz.credit(store, personne)
    if not avance:
        return 0.0, []
    maintenant = qz.maintenant()
    moment = dt_util.now().replace(tzinfo=None)
    fin, rouverts, restants, reporte = 0.0, [], 0, False
    for pc in _appareils(store, personne):
        # 2.5.12.83 : une plage « à report » qui commence (la nuit) : l'avance repousse son début (jouer plus tard).
        rep = store.report_en_cours(pc, moment)
        o = pc.get("override") or {}
        if rep and not o.get("mode"):
            debut, permis = rep
            jusqua = maintenant + ((debut - moment).total_seconds() + min(avance, permis) * 60)
            if jusqua > maintenant + 30:
                fin = max(fin, store.ajouter_temps(pc, (jusqua - maintenant) / 60))
                pc["override"]["questions"] = jusqua
                pc["override"]["report"] = True  # passe une plage « fixe » (le début repoussé, pas la fin)
                rouverts.append(str(pc.get("id") or ""))
                reporte = True
            continue
        if store.fixe_en_cours(pc, moment):
            restants += 1  # 2.5.12.83 : plage « fixe » en cours, l'avance attend sa fin
            continue
        f = qz.fin_coupure(store, pc, moment, maintenant)
        if not f:
            continue
        # 2.5.12.83 : une plage peut borner l'avance (rouvrir à 13 h au plus tôt pour une fin à 14 h).
        borne = store.avance_max(pc, moment)
        utile = min(avance, borne) if borne else avance
        if f - utile * 60 <= maintenant:
            fin = max(fin, store.ajouter_temps(pc, max(1, math.ceil((f - maintenant) / 60))))
            pc["override"]["questions"] = f
            rouverts.append(str(pc.get("id") or ""))
        else:
            restants += 1
    # L'avance est consommée par une réouverture (ou un report) ; sinon elle attend la coupure suivante (au plus un
    # jour, voir questions.CREDIT_DUREE) : gagnée pendant la pause du soir, elle sert la nuit.
    if rouverts and not restants:
        qz.solder(store, personne)
    return fin, rouverts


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


async def avancer(hass: HomeAssistant, coord, personne: str, pc: dict[str, Any] | None = None,
                  valeur: int = 1) -> dict[str, Any]:
    """Mode « par_bonne » : une bonne réponse avance la réouverture ; rouvre les appareils rattrapés.

    Rend {"raison"} (rien avancé), ou {"avance", "reouverture", "minutes", "fin"} (minutes > 0 : appareil rouvert).
    """
    store = coord.store
    raison, cibles = _possible(store, personne)
    if raison:
        return {"raison": raison}
    if qz.reste(store, personne, _jour()) <= 0:
        return {"raison": "plafond"}
    fin_ref = _fin_par_bonne(store, cibles, pc)
    avance = qz.crediter(store, personne, _jour(), fin_ref, valeur)
    reouverture = _vise(store, personne, cibles, pc)
    sortie: dict[str, Any] = {"avance": avance, "reouverture": reouverture, "minutes": 0, "fin": 0.0}
    fin, rouverts = _rouvrir(store, personne)
    if rouverts:
        hass.bus.async_fire(EVENEMENT, {"personne": personne, "minutes": avance, "fin": fin, "mode": "par_bonne"})
        _LOGGER.info("Vision (questions) : %s rouvre en avance (%s min gagnées).", personne, avance)
        # « Rouvert » pour l'appareil qui répond seulement s'il est lui-même rouvert (sinon la série continue).
        if pc is None or str(pc.get("id") or "") in rouverts:
            sortie.update(minutes=avance, fin=fin)
        await coord.async_ecrire(structurel=False)
    else:
        await store.async_save()
    return sortie


def rattraper(hass: HomeAssistant, store) -> bool:
    """2.5.12.54 : rouvre, à l'heure dite, les appareils dont l'avance gagnée (« par_bonne ») a rattrapé la réouverture.

    2.5.12.70 : chaque appareil à sa propre fin. Appelé à chaque tour du coordinateur (15 s). Rend True s'il y a à
    sauver."""
    change = False
    for personne in qz.avec_credit(store):
        avance = qz.credit(store, personne)
        fin, rouverts = _rouvrir(store, personne)
        if rouverts or not qz.credit(store, personne):
            change = True
        if rouverts:
            hass.bus.async_fire(EVENEMENT, {"personne": personne, "minutes": avance, "fin": fin, "mode": "par_bonne"})
            _LOGGER.info("Vision (questions) : %s rouvre à l'heure gagnée (%s min).", personne, avance)
    return change


def pour_releve(store, pc: dict[str, Any], langue: str | None = None) -> dict[str, Any] | None:
    """Le bloc « questions » du relevé : None si rien à proposer à cet appareil.

    2.5.12.104 : `aide`, la phrase sous le bouton pendant une plage « fixe » (la fermeture repoussée, pas la réouverture)."""
    personne = str(pc.get("person") or "")
    r = qz.reglage(store, personne) if personne else None
    if not r or _coupe(store):
        return None
    raison, cibles = _possible(store, personne)
    reste = qz.reste(store, personne, _jour())
    bloc = {"mode": r["mode"], "objectif": r["objectif"], "minutes": r["minutes"], "reste": reste,
            "possible": raison is None and reste > 0, "raison": raison or ("plafond" if reste <= 0 else "")}
    if r["mode"] == "par_bonne" and not raison:
        if v := _vise(store, personne, cibles, pc):
            bloc["reouverture"] = v
        elif v := _repoussee(store, personne, pc):
            bloc["fermeture"] = v  # 2.5.12.104 : les minutes repoussent la fermeture suivante
            bloc["aide"] = textes.t("qz.invite_repoussee", langue, minutes=r["minutes"], heure=textes.heure(v, langue))
        else:
            bloc["aide"] = textes.t("qz.invite_plus_tard", langue, minutes=r["minutes"])
    return bloc


class PcParentalQuestionsView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:questions"
    requires_auth = False

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _etat(self, store, personne: str, langue: str, pc: dict[str, Any] | None = None) -> dict[str, Any]:
        r = qz.reglage(store, personne)
        if not r:
            return {"ok": True, "actif": False, "retour": _refus("inactif", langue)}
        jour = _jour()
        suivi = qz.donnees(store)["suivi"].get(personne) or {}
        raison, _ = _possible(store, personne)
        reste = qz.reste(store, personne, jour)
        if not raison and reste <= 0:
            raison = "plafond"
        pause = 0.0  # 2.5.12.50 : plus de pause après des erreurs
        invite = ""
        if not raison:
            heure, cle = "", f"qz.invite_{r['mode']}"
            if r["mode"] == "par_bonne":
                v = _vise(store, personne, _possible(store, personne)[1], pc)
                if not v:
                    v = _repoussee(store, personne, pc)
                    cle = "qz.invite_repoussee" if v else "qz.invite_plus_tard"
                heure = textes.heure(v, langue) if v else ""
            invite = textes.t(cle, langue, bonnes=r["objectif"], minutes=r["minutes"], heure=heure)
        return {"ok": True, "actif": True, "mode": r["mode"], "objectif": r["objectif"], "minutes": r["minutes"],
                "max": r["max"], "reste": reste, "possible": raison is None, "raison": raison or "",
                "retour": _refus(raison, langue, minutes=r["minutes"] if raison != "pause" else max(1, int((pause + 59) // 60)),
                                 max=r["max"]) if raison else invite,
                "serie": self._serie(store, personne, suivi.get("serie"), r, langue, pc)}

    def _serie(self, store, personne: str, serie, r: dict[str, Any], langue: str, pc: dict[str, Any] | None = None) -> dict[str, Any] | None:
        """La série vue par l'appareil ; en mode « par_bonne », la ligne de progression (réouverture visée)."""
        vue = qz.public(serie, r["objectif"] if r["mode"] != "par_bonne" else 0)
        if vue is not None and (q := vue.get("question")) and (defi := q.pop("defi", None)):
            # 2.5.12.112 : la ligne de la matière dit le défi ; les appareils déjà installés l'affichent telle quelle.
            cle = "qz.defi" if defi["valeur"] <= 1 else "qz.defi_minutes" if r["mode"] == "par_bonne" else "qz.defi_double"
            q["theme"] = " · ".join(x for x in (q.get("theme"), textes.t(
                cle, langue, niveau=textes.t(f"qz.niv_{defi['niveau']}", langue), minutes=r["minutes"] * defi["valeur"])) if x)
        if vue is not None and r["mode"] != "par_bonne":
            # 2.5.12.50 : plus de limite d'erreurs ; la ligne de progression vient d'ici (les appareils l'affichent).
            vue["progres"] = textes.t("qz.progres_serie", langue, bonnes=vue["bonnes"], objectif=r["objectif"])
        if vue is not None and r["mode"] == "par_bonne":
            v = _vise(store, personne, _possible(store, personne)[1], pc)
            if v:
                vue["progres"] = textes.t("qz.progres_par_bonne", langue, bonnes=vue["bonnes"], minutes=r["minutes"],
                                          heure=textes.heure(v, langue))
            elif v := _repoussee(store, personne, pc):  # 2.5.12.104 : la soirée prolongée, avec son heure
                vue["progres"] = textes.t("qz.progres_repoussee", langue, bonnes=vue["bonnes"], heure=textes.heure(v, langue))
            else:  # 2.5.12.83 : plage « fixe », le temps gagné sert plus tard
                vue["progres"] = textes.t("qz.progres_plus_tard", langue, bonnes=vue["bonnes"],
                                          total=qz.credit(store, personne))
        return vue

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
        await assurer_banque(self.hass)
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
            return self.json(self._etat(store, personne, langue, pc))
        jour, maintenant = _jour(), qz.maintenant()
        try:
            if op == "commencer":
                raison, _ = _possible(store, personne)
                serie = qz.commencer(store, personne, maintenant, jour, raison)
                await store.async_save()
                return self.json({"ok": True, "serie": self._serie(store, personne, serie, r, langue, pc)})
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
        if res.get("explication"):
            sortie["explication"] = res["explication"]  # le « pourquoi », seulement après la réponse
        if res.get("hors_temps"):
            # 2.5.12.67 : temps écoulé ; la phrase remplace « Faux » sur les appareils (le « pourquoi » suit).
            sortie["hors_temps"] = True
            sortie["retour"] = textes.t("qz.temps_ecoule", langue, reponse=res["attendu"])
        if res["fin"] == "gagne":
            minutes, fin, raison = await donner(self.hass, coord, personne)
            sortie["minutes"] = minutes
            sortie["retour"] = (textes.t("qz.gagne", langue, bonnes=r["objectif"], minutes=minutes, heure=textes.heure(fin, langue))
                                if minutes else _refus(f"gagne_sans_{raison}" if raison in ("plafond", "verrou", "hors_creneau")
                                                       else "gagne_sans_plafond", langue, bonnes=r["objectif"], max=r["max"]))
        elif r["mode"] == "par_bonne" and not res["juste"]:
            # 2.5.12.50 : une erreur reprend les minutes d'une bonne réponse (le hasard ne rapporte rien).
            raison, cibles = _possible(store, personne)
            if not raison:
                fin_ref = _fin_par_bonne(store, cibles, pc)
                qz.debiter(store, personne, jour, fin_ref)
            sortie["serie"] = self._serie(store, personne, res["serie"], r, langue, pc)
            await store.async_save()
        elif r["mode"] == "par_bonne" and res["juste"]:
            a = await avancer(self.hass, coord, personne, pc, res["valeur"])
            gagnees = r["minutes"] * res["valeur"]  # 2.5.12.112 : un défi réussi vaut plus
            if a.get("minutes"):
                # Rattrapé : l'appareil rouvre, la série s'arrête là.
                qz.donnees(store)["suivi"].get(personne, {}).pop("serie", None)
                await store.async_save()
                sortie.update(fin="gagne", minutes=a["minutes"],
                              retour=textes.t("qz.gagne_par_bonne", langue, bonnes=res["serie"]["bonnes"], minutes=a["minutes"]))
            else:
                if a.get("raison"):
                    sortie["retour"] = _refus(a["raison"], langue, minutes=r["minutes"], max=r["max"])
                elif a["reouverture"] > 0:
                    sortie["retour"] = textes.t("qz.avance", langue, minutes=gagnees, heure=textes.heure(a["reouverture"], langue))
                elif v := _repoussee(store, personne, pc):
                    sortie["retour"] = textes.t("qz.avance_repoussee", langue, heure=textes.heure(v, langue))
                else:
                    sortie["retour"] = textes.t("qz.avance_plus_tard", langue, minutes=gagnees, total=a["avance"])
                sortie["serie"] = self._serie(store, personne, res["serie"], r, langue, pc)
        else:
            sortie["serie"] = self._serie(store, personne, res["serie"], r, langue, pc)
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
                "integree": {n: len(qz.integree(n)) for n in qz.NIVEAUX if qz.integree(n)},
                "revision_defaut": list(qz.REVISION_DEFAUT),
                "defauts": {"objectif": qz.OBJECTIF_DEFAUT, "minutes": qz.MINUTES_DEFAUT, "max": qz.MAX_DEFAUT},
                "defi_parts": list(qz.DEFI_PARTS),
                "defi_regles": {"n": qz.DEFI_MONTEE[0], "j": qz.DEFI_MONTEE[1], "rn": qz.DEFI_RETOUR[0], "rj": qz.DEFI_RETOUR[1]},
                "personnes": [{"entite": p, "nom": nom(p), "reglage": d["reglages"].get(p), "jour": qz.journal(store, p),
                               "stats": qz.statistiques(store, p, _jour()), "defis": qz.etat_defis(store, p)}
                              for p in personnes],
                "banque": d["banque"], "actif": not _coupe(store)}

    async def get(self, request: web.Request) -> web.Response:
        if refus := self._admin(request):
            return refus
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        await assurer_banque(self.hass)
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
        await assurer_banque(self.hass)
        if op == "exporter":
            return self.json({"ok": True, "csv": qz.exporter(store)})
        try:
            if op == "image":
                fait = await self._image(corps)
            else:
                fait = gerer(store, corps)
        except ValueError as err:
            return self.json({"ok": False, "error": str(err), "retour": textes.t(f"qz.admin_{err}", langue)
                              if str(err) in ADMIN_ERREURS else textes.t("qz.admin_refus", langue)}, status_code=400)
        await store.async_save()
        return self.json({**self._etat(store), **fait})

    async def _image(self, corps: dict[str, Any]) -> dict[str, Any]:
        """Une image envoyée depuis le tableau : PNG ou JPEG, au plus qz.IMAGE_MAX octets, nom neutre."""
        try:
            brut = base64.b64decode(str(corps.get("donnees") or "").split(",")[-1], validate=True)
        except (binascii.Error, ValueError) as err:
            raise ValueError("image") from err
        genre = qz.image_valide(brut)
        if not genre or len(brut) > qz.IMAGE_MAX:
            raise ValueError("image")
        import hashlib

        nom = f"a-{hashlib.sha256(brut).hexdigest()[:16]}.{genre}"
        dossier = dossier_images(self.hass)

        def ecrire() -> None:
            dossier.mkdir(parents=True, exist_ok=True)
            (dossier / nom).write_bytes(brut)

        await self.hass.async_add_executor_job(ecrire)
        qz.garder_image(nom, brut)
        return {"nom": nom}


ADMIN_ERREURS = ("personne", "niveau", "mode", "objectif", "minutes", "question", "reponses", "cible", "trop", "id", "op",
                 "image", "chrono", "defi")


def gerer(store, corps: dict[str, Any]) -> dict[str, Any]:
    """Un geste d'administration sur la banque ou les réglages (vue et services). ValueError(champ) si refusé."""
    op = str(corps.get("op") or "")
    if op == "regler":
        qz.regler(store, str(corps.get("personne") or ""), str(corps.get("niveau") or ""),
                  str(corps.get("mode") or "immediat"), int(corps.get("objectif") or qz.OBJECTIF_DEFAUT),
                  int(corps.get("minutes") or qz.MINUTES_DEFAUT), int(corps.get("max") or qz.MAX_DEFAUT),
                  corps.get("tables", True) is not False, corps.get("integree", True) is not False,
                  None if corps.get("revision") is None else bool(corps.get("revision")),
                  int(corps.get("chrono") or 0), corps.get("adaptatif", True) is not False,
                  corps.get("defi"), corps.get("defi_part"), corps.get("defi_valeur"), corps.get("defi_exclus"))
        return {}
    if op == "ajouter":
        return {"id": qz.ajouter(store, corps.get("question") or "", corps.get("reponses") or [],
                                 corps.get("niveaux") or [], corps.get("personnes") or [], str(corps.get("id") or ""),
                                 corps.get("faux") or [], str(corps.get("image") or ""), str(corps.get("theme") or ""),
                                 str(corps.get("explication") or ""))}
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
    if op == "palier":
        personne = str(corps.get("personne") or "")
        if not qz.reglage(store, personne):
            raise ValueError("personne")
        return {"palier": qz.forcer_palier(store, personne, str(corps.get("echelle") or ""), int(corps.get("palier") or 0))}
    if op == "defi":  # 2.5.12.112 : un Décideur lance ou retire les défis d'une matière
        return {"defi": qz.forcer_defi(store, str(corps.get("personne") or ""), str(corps.get("theme") or ""),
                                       bool(corps.get("actif")))}
    raise ValueError("op")


def enregistrer(hass: HomeAssistant) -> None:
    hass.http.register_view(PcParentalQuestionsView(hass))
    hass.http.register_view(PcParentalQuestionsAdminView(hass))

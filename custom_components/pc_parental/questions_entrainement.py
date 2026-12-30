"""2.5.12.113 : s'entraîner aux questions depuis l'onglet « École » de la fenêtre Vision, PC ouvert, sans rien gagner.

La question vient de la même réserve que les séries bonus (niveau, points faibles) et la correction est la même. En plus :
- aucune minute gagnée ni perdue, aucune série bonus touchée ;
- la réponse compte dans les statistiques, mais ne change pas la difficulté : se tromper exprès ne rend pas les séries
  bonus plus faciles ;
- la série vit en mémoire : un redémarrage de Home Assistant la recommence.

    POST /api/pc_parental/questions/entrainement  {"id", "secret", "op": "commencer"}
                                                  {"id", "secret", "op": "repondre", "jeton", "reponse"}
"""
from __future__ import annotations

import secrets
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant

from . import espace_personne, fenetre_pc, modules, questions as qz, textes
from .const import DOMAIN

URL = "/api/pc_parental/questions/entrainement"
_SERIES = f"{DOMAIN}_entrainement"


def resultats(store, personne: str, jour: str, langue: str | None = None) -> dict[str, Any] | None:
    """Les réponses d'une personne, prêtes à afficher : aujourd'hui, 30 jours, 7 derniers jours, par matière."""
    if not personne or not qz.reglage(store, personne):
        return None
    s = qz.statistiques(store, personne, jour)
    # « calcul », « tables » et « autre » sont des clés ; les autres matières portent déjà leur nom.
    cles = {qz.THEME_CALCUL, qz.THEME_TABLES, "autre"}
    themes = [{"nom": textes.t(f"fenetre.theme_{k}", langue) if k in cles else k, "justes": v["justes"], "fausses": v["fausses"]} for k, v in s["periode"]["themes"].items()]
    themes.sort(key=lambda t: -(t["justes"] + t["fausses"]))
    garde = ("justes", "fausses", "total", "taux")
    return {"aujourdhui": {k: s["aujourdhui"][k] for k in garde}, "periode": {k: s["periode"][k] for k in garde},
            "courbe": s["courbe"][-7:], "themes": themes[:6]}


def _public(serie: dict[str, Any]) -> dict[str, Any]:
    vue = qz.public(serie, 0) or {}
    if vue.get("question"):
        # Sans compte à rebours : on s'entraîne à son rythme.
        for cle in ("limite", "lecture"):
            vue["question"].pop(cle, None)
    return {"bonnes": vue.get("bonnes", 0), "erreurs": vue.get("erreurs", 0), "question": vue.get("question")}


def commencer(series: dict[str, Any], store, personne: str, maintenant: float) -> dict[str, Any]:
    if not qz.reglage(store, personne):
        raise qz.Refus("inactif")
    serie = series.get(personne)
    if serie and serie.get("question"):
        return serie
    if not qz.reserve(store, personne):
        raise qz.Refus("vide")
    serie = series[personne] = {"bonnes": 0, "erreurs": 0, "vues": [], "debut": maintenant}
    qz._tirer(store, personne, serie, maintenant)
    return serie


def repondre(series: dict[str, Any], store, personne: str, jeton: str, reponse: str, maintenant: float, jour: str) -> dict[str, Any]:
    serie = series.get(personne) or {}
    q = serie.get("question") or {}
    if not q or not secrets.compare_digest(str(q.get("jeton") or ""), jeton):
        raise qz.Refus("jeton")
    attendu = list(q.get("attendu") or [])
    juste = qz.normaliser(reponse) in {qz.normaliser(a) for a in attendu}
    # Sans « echelle » : comptée dans les statistiques, sans effet sur la difficulté des séries bonus.
    qz.noter(store, personne, {k: v for k, v in q.items() if k != "echelle"}, juste, jour)
    serie["bonnes" if juste else "erreurs"] += 1
    qz._tirer(store, personne, serie, maintenant)
    return {"juste": juste, "attendu": "" if juste else (attendu[0] if attendu else ""),
            "explication": q.get("explication") or "", "serie": serie}


class EntrainementView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:questions_entrainement"
    requires_auth = False  # le secret de l'appareil, comme les autres vues d'agent

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
        from .questions_http import _coupe, _jour, assurer_banque

        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        coord = next(iter(self.hass.data.get(DOMAIN, {}).values()), None)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        store = coord.store
        pc = store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        textes.noter_langue(pc, corps)
        langue = textes.pour(self.hass, pc)
        if _coupe(store) and (refus := modules.refus(self, store, "temps_gagne", langue=langue)
                              or modules.refus(self, store, "temps", langue=langue)):
            return refus
        personne = str(pc.get("person") or "")
        # Un PC partagé ne répond pas au nom de quelqu'un : ses statistiques ne voudraient plus rien dire.
        if not espace_personne.seul(store, pc) or not fenetre_pc.montre(store, pc, "ecole", "questions"):
            return self.json({"ok": False, "error": "inactif", "retour": textes.t("qz.inactif", langue)}, status_code=403)
        await assurer_banque(self.hass)
        series = self.hass.data.setdefault(_SERIES, {})
        jour, maintenant = _jour(), qz.maintenant()
        try:
            if corps.get("op") == "commencer":
                return self.json({"ok": True, "serie": _public(commencer(series, store, personne, maintenant))})
            if corps.get("op") != "repondre":
                return self.json({"ok": False, "error": "op"}, status_code=400)
            res = repondre(series, store, personne, str(corps.get("jeton") or ""), str(corps.get("reponse") or "")[:qz.TEXTE_MAX],
                           maintenant, jour)
        except qz.Refus as refus:
            r = qz.reglage(store, personne) or {}
            return self.json({"ok": False, "error": refus.cle, "retour": textes.t(
                f"qz.{refus.cle}", langue, **{"minutes": r.get("minutes", 0), "max": r.get("max", 0), **refus.champs})},
                             status_code=409)
        await store.async_save()
        return self.json({"ok": True, **res, "serie": _public(res["serie"]), "resultats": resultats(store, personne, jour, langue)})

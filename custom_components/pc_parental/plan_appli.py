"""2.5.12.124 : le plan du lieu ouvert en grand sur une télé, une tablette ou un téléphone (docs/plan-du-lieu.md).

Là où l'accueil montre, cette page commande : les appareils de chaque pièce (allumés, éteints), les caméras en direct, le
chauffage, le mode du lieu, et l'état de la box internet.

    POST /api/pc_parental/plan/maison  {"id", "secret"}                                         → {"niveaux", "mode", "reseau"}
    POST /api/pc_parental/plan/geste   {"id", "secret", "appareil": clé, "geste", "valeur"?}    → la même chose, après le geste
                                       {"id", "secret", "geste": "mode", "option"}

Règles :
- le droit est celui de l'écran, pas d'un rôle : une télé partagée n'a personne derrière elle. Un administrateur coche
  « Ouvrir en grand et commander » sur une vue ; seuls les appareils de cette vue, et les pièces de son niveau, sont concernés ;
- l'appareil désigne ce qu'il commande par une clé, cherchée dans la liste qu'on lui montre ;
- ni serrure, ni alarme, ni porte de garage ou portail (maison_pc.py), et la box se lit seulement : couper le Wi-Fi depuis la
  télé couperait la télé ;
- le mode ne se change que si la vue le montre.
"""
from __future__ import annotations

from typing import Any

from aiohttp import web
from homeassistant.core import HomeAssistant

from . import espace_personne as ep, maison_pc, plan_lieu, textes

URL_MAISON = plan_lieu.URL + "/maison"
URL_GESTE = plan_lieu.URL + "/geste"


def vues(store, pc: dict[str, Any] | None) -> dict[str, dict[str, Any]]:
    """Les vues que cet appareil peut ouvrir en grand."""
    return {k: v for k, v in plan_lieu.vues_de(store, pc).items() if v["piloter"] and v["ou"]}


def _mode(hass: HomeAssistant, store, siennes: dict[str, dict[str, Any]]) -> dict[str, Any] | None:
    from . import tableau_pc

    if not any("mode" in v["infos"] for v in siennes.values()):
        return None
    # Le droit de changer vient de la vue, pas du rôle de l'appareil.
    m = tableau_pc.mode(hass, store, {})
    return {**m, "piloter": True} if m is not None else None


def page(hass: HomeAssistant, store, pc: dict[str, Any] | None) -> dict[str, Any]:
    siennes, sortie, niveaux_vus = vues(store, pc), [], set()
    for ident, v in siennes.items():
        # Deux vues du même niveau (une pour l'accueil, une pour la veille) : une seule fois ici.
        if v["niveau"] and v["niveau"] in niveaux_vus:
            continue
        niveaux_vus.add(v["niveau"])
        areas = plan_lieu._pieces_du_niveau(hass, v["niveau"])
        details = maison_pc.appareils_des_pieces(hass, store, {a.id for a in areas}, True)
        resolue, _suivies = plan_lieu.resoudre(hass, ident, {**v, "cameras_mode": "jamais", "defile": "niveau"}, {})
        infos = {p["id"]: p for p in resolue["pieces"]}
        pieces = []
        for a in areas:
            temperature = (infos.get(a.id) or {}).get("temperature")
            if details.get(a.id) or temperature is not None or a.id in v["pieces"]:
                pieces.append({"id": a.id, "nom": a.name, "temperature": temperature, "appareils": details.get(a.id, [])})
        cameras = [{"id": c, "nom": str(e.name)[:40]} for c in v["cameras"] if v["cameras_mode"] != "jamais"
                   and (e := hass.states.get(c)) is not None and e.state not in ep.ABSENTS]
        sortie.append({"id": ident, "nom": resolue["nom"], "pieces": pieces, "cameras": cameras})
    box = plan_lieu.reseau(hass, store)[0] if any("reseau" in v["infos"] for v in siennes.values()) else None
    return {"niveaux": sortie, "mode": _mode(hass, store, siennes), "reseau": box}


async def commander(hass: HomeAssistant, store, pc: dict[str, Any], corps: dict[str, Any]) -> str:
    """Fait le geste ; rend ce qui a changé, pour le journal. ep.Refus sinon."""
    siennes, geste = vues(store, pc), str(corps.get("geste") or "")
    if geste == "mode":
        from . import tableau_pc

        if _mode(hass, store, siennes) is None:
            raise ep.Refus("espace.inconnu", 404)
        return await tableau_pc.choisir_mode(hass, store, str(corps.get("option") or ""))
    pieces = {a.id for v in siennes.values() for a in plan_lieu._pieces_du_niveau(hass, v["niveau"])}
    cle = str(corps.get("appareil") or "")
    entite = next((e for liste in maison_pc._commandables(hass, pieces).values() for e in liste if ep.cle(e) == cle), "")
    if not entite:
        raise ep.Refus("espace.inconnu", 404)
    return await maison_pc.executer(hass, store, entite, geste, corps.get("valeur"))


class PlanMaisonView(plan_lieu._Porte):
    url = URL_MAISON
    name = "api:pc_parental:plan_maison"

    async def post(self, request: web.Request) -> web.Response:
        coord, pc, _corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        if not vues(coord.store, pc):
            return self.json({"ok": False, "error": "vue"}, status_code=404)
        return self.json({"ok": True, **page(self.hass, coord.store, pc)})


class PlanGesteView(plan_lieu._Porte):
    url = URL_GESTE
    name = "api:pc_parental:plan_geste"

    async def post(self, request: web.Request) -> web.Response:
        from . import journal_gestes

        coord, pc, corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        store, geste = coord.store, str(corps.get("geste") or "")
        try:
            if ep._trop(self.hass, str(pc["id"])):
                raise ep.Refus("espace.trop", 429)
            nom = await commander(self.hass, store, pc, corps)
        except ep.Refus as e:
            return self.json({"ok": False, "error": e.code.split(".", 1)[1],
                              "retour": textes.t(e.code, textes.pour(self.hass, pc), **e.champs)}, status_code=e.statut)
        if geste in ("allumer", "eteindre", "mode"):
            appareil = str(pc.get("name") or "")
            journal_gestes.noter(self.hass, appareil, geste, nom, appareil, par="appareil")
        return self.json({"ok": True, "retour": "", **page(self.hass, store, pc)})


def enregistrer_vues(hass: HomeAssistant) -> None:
    for vue in (PlanMaisonView, PlanGesteView):
        hass.http.register_view(vue(hass))

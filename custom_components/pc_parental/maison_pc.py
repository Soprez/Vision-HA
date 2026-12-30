"""2.5.12.115 : la maison dans la fenêtre Vision du PC d'un Décideur (docs/fenetre-pc.md).

Les niveaux, les pièces et les appareils viennent des étages et des pièces de Home Assistant. L'image de chaque niveau est
celle du plan du lieu (plan_lieu.py) ; si l'administrateur a posé un tour, le plan tourne. Sans image, une carte par pièce.

    POST /api/pc_parental/maison/plan    {"id", "secret"}                                → les niveaux
                                         {"id", "secret", "vue", "tour": true}           → où sont les pièces, par image
                                         {"id", "secret", "vue", "image": n}             → une image (base64, JPEG)
                                         {"id", "secret", "vue", "nette": n}             → la même, plus fine
    POST /api/pc_parental/maison/geste   {"id", "secret", "appareil", "geste", "valeur"?}
                                         {"id", "secret", "geste": "mode", "option"}     → le mode du lieu (tableau_pc.py)

Règles :
- le rôle de l'appareil doit avoir « Gérer » ; pour commander, il lui faut aussi « Piloter » (entites_piloter) ;
- le PC ne reçoit aucun nom d'entité et n'en envoie aucun : il désigne un appareil par sa clé, cherchée dans la même
  liste que celle qu'on lui montre ;
- ni serrure, ni alarme, ni porte de garage ou portail : rien de ce qui ouvre le lieu ne se commande d'ici ;
- une télé suivie par Vision et fermée ne se rouvre pas d'ici (espace_personne.py).

Un tour : <config>/pc_parental/plans/<vue>/tour/00.jpg, 01.jpg… (000.jpg… au-delà de cent, 180 au plus) et tour.json
{"pieces": {pièce: [[x, y] ou null, …]}}, une place par image, en pour cent. Facultatif, 2.5.12.120 : "nettes": {"0": 0,
"45": 1…}, une image à montrer quand le plan s'arrête (net-0.jpg, net-1.jpg…), rangée au numéro de l'image du tour qu'elle
remplace ; même cadre, plus fine.
"""
from __future__ import annotations

import base64
import io
import json
import logging
import re
from pathlib import Path
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant
from homeassistant.helpers import area_registry as ar, device_registry as dr, entity_registry as er, floor_registry as fr

from . import espace_personne as ep, fenetre_pc, plan_lieu, roles, textes
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

URL_PLAN = "/api/pc_parental/maison/plan"
URL_GESTE = "/api/pc_parental/maison/geste"
COMMANDES = ("light", "fan", "climate", "media_player", "cover")
# Un volet se commande ; ce qui n'est pas sûrement un volet (porte, portail, garage, sans précision), jamais.
VOLETS = ("shutter", "blind", "curtain", "shade", "awning")
TOUR_MAX = 180
NETTES_MAX = 16
IMAGE_OCTETS = 3_000_000
VUES_MAX = 12
APPAREILS_MAX = 30
VOLET_OUVRIR, VOLET_FERMER = 1, 2


# ------------------------------------------------------------------ Niveaux, pièces, appareils


def vues_du_pc(store, pc: dict[str, Any]) -> dict[str, dict[str, Any]]:
    """Les vues du plan cochées pour ce PC. Aucune : toutes, car qui gère le lieu voit le plan sans rien avoir à cocher
    (chaque porte d'ici exige « Gérer »)."""
    return plan_lieu.vues_de(store, pc) or dict(store.plan_vues)


def _vues(hass: HomeAssistant, store, pc: dict[str, Any]) -> list[tuple[str, dict[str, Any]]]:
    """Les vues du plan de ce PC ; aucune vue créée : un niveau par étage, sans image."""
    vues = list(vues_du_pc(store, pc).items())
    if vues:
        return vues[:VUES_MAX]
    etages = sorted(fr.async_get(hass).async_list_floors(), key=lambda f: (f.level if f.level is not None else 0, f.name))
    sortie = [(f"niveau-{i}", plan_lieu.nettoyer({"nom": f.name, "niveau": f.floor_id})) for i, f in enumerate(etages)]
    return sortie[:VUES_MAX] or [("niveau-0", plan_lieu.nettoyer({}))]


def _commandables(hass: HomeAssistant, pieces: set[str]) -> dict[str, list[str]]:
    """Les entités à commander, par pièce : la leur, sinon celle de leur appareil. Ni cachées, ni de réglage."""
    appareils, registre = dr.async_get(hass), er.async_get(hass)
    sortie: dict[str, list[str]] = {}
    for e in registre.entities.values():
        if e.disabled_by or e.hidden_by or e.entity_category or e.domain not in COMMANDES:
            continue
        area = e.area_id
        if not area and e.device_id and (d := appareils.async_get(e.device_id)) is not None:
            area = d.area_id
        if area in pieces:
            sortie.setdefault(area, []).append(e.entity_id)
    return sortie


def _suivie(store, entite: str) -> str:
    """L'appareil Vision qu'est cette télé, si un administrateur l'a dit dans l'espace d'une personne."""
    for r in store.ecran_personnes.values():
        for a in r.get("appareils") or []:
            if a.get("entite") == entite and a.get("vision"):
                return str(a["vision"])
    return ""


def _gestes(hass: HomeAssistant, store, entite: str) -> list[str]:
    etat = hass.states.get(entite)
    if etat is None or etat.state in ep.ABSENTS:
        return []
    domaine = entite.split(".", 1)[0]
    if domaine == "cover":
        if etat.attributes.get("device_class") not in VOLETS:
            return []
        f = int(etat.attributes.get("supported_features") or 0)
        return [g for g, bit in (("ouvrir", VOLET_OUVRIR), ("fermer", VOLET_FERMER)) if f & bit]
    if domaine == "climate":
        return ["consigne"] if etat.state != "off" and ep._nombre(etat.attributes.get("temperature")) is not None else []
    return [g for g in ep.gestes(hass, store, {"entite": entite, "vision": _suivie(store, entite)})
            if g in ("allumer", "eteindre", "plus", "moins", "muet", "lecture")]


def _appareil(hass: HomeAssistant, store, entite: str, piloter: bool) -> dict[str, Any] | None:
    etat = hass.states.get(entite)
    if etat is None:
        return None
    domaine = entite.split(".", 1)[0]
    if domaine == "cover" and etat.attributes.get("device_class") not in VOLETS:
        return None
    ligne: dict[str, Any] = {
        "cle": ep.cle(entite), "nom": str(etat.name)[:40], "la": etat.state not in ep.ABSENTS,
        "genre": {"light": "lampe", "fan": "prise", "climate": "chauffage", "media_player": "lecteur", "cover": "volet"}[domaine],
        "allume": etat.state not in (*ep.ABSENTS, "off", "standby", "idle", "closed"),
        "gestes": _gestes(hass, store, entite) if piloter else [],
    }
    if domaine == "climate":
        ligne.update(allume=etat.attributes.get("hvac_action") == "heating",
                     mesure=ep._nombre(etat.attributes.get("current_temperature")),
                     consigne=ep._nombre(etat.attributes.get("temperature")),
                     min=ep._nombre(etat.attributes.get("min_temp")), max=ep._nombre(etat.attributes.get("max_temp")))
    return ligne


def niveaux(hass: HomeAssistant, store, pc: dict[str, Any], fichiers: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    """Ce que la fenêtre dessine. `fichiers` : la version des images de chaque vue (`_fichiers`)."""
    piloter = roles.a(store, pc, "entites_piloter")
    sortie = []
    for ident, v in _vues(hass, store, pc):
        areas = plan_lieu._pieces_du_niveau(hass, v["niveau"])
        # Sans les caméras : la fenêtre ne les montre pas.
        images = fichiers.get(ident) or {}
        vue, _suivies = plan_lieu.resoudre(hass, ident, {**v, "cameras_mode": "jamais"}, {})
        infos = {p["id"]: p for p in vue["pieces"]}
        siens = _commandables(hass, {a.id for a in areas})
        pieces = []
        for a in areas:
            appareils = [x for e in siens.get(a.id, []) if (x := _appareil(hass, store, e, piloter)) is not None]
            appareils.sort(key=lambda x: (x["genre"], x["nom"].lower()))
            info = infos.get(a.id) or {}
            place = v["pieces"].get(a.id)
            if not appareils and not place and info.get("temperature") is None:
                continue  # une pièce dont on ne sait rien n'encombre pas l'écran
            piece = {"id": a.id, "nom": a.name, "temperature": info.get("temperature"),
                     "allumees": info.get("allumees") or 0, "ecrans": info.get("ecrans") or 0,
                     "appareils": appareils[:APPAREILS_MAX]}
            if place:
                piece["x"], piece["y"] = place["x"], place["y"]
            pieces.append(piece)
        sortie.append({"id": ident, "nom": vue["nom"], "pieces": pieces, **images})
    return sortie


# ------------------------------------------------------------------ Images


def _dossier_tour(d: Path) -> list[Path]:
    t = d / "tour"
    if not t.is_dir():
        return []
    return sorted((p for p in t.glob("*.jpg") if re.fullmatch(r"[0-9]{2,3}", p.stem) and p.is_file()
                   and p.stat().st_size <= IMAGE_OCTETS), key=lambda p: int(p.stem))[:TOUR_MAX]


def _nettes(d: Path, n: int) -> dict[int, Path]:
    """{numéro de l'image du tour: image nette} ; une ligne fausse est laissée de côté, le tour reste bon."""
    try:
        brut = json.loads((d / "tour" / "tour.json").read_text(encoding="utf-8")).get("nettes") or {}
        voulues = {int(i): d / "tour" / f"net-{int(k)}.jpg" for i, k in brut.items()}
    except (OSError, ValueError, TypeError, AttributeError):
        return {}
    bonnes = {i: p for i, p in sorted(voulues.items()) if 0 <= i < n and p.is_file() and p.stat().st_size <= IMAGE_OCTETS}
    return dict(list(bonnes.items())[:NETTES_MAX])


def _tour(d: Path, n: int) -> dict[str, list[list[float] | None]] | None:
    """tour.json vérifié : une place par image et par pièce. None : pas de tour, la vue reste fixe."""
    f = d / "tour" / "tour.json"
    if n < 2 or not f.is_file() or f.stat().st_size > 1_000_000:
        return None
    try:
        brut = json.loads(f.read_text(encoding="utf-8"))["pieces"]
        sortie = {}
        for piece, places in list(brut.items())[:plan_lieu.PIECES_MAX]:
            if len(places) != n:
                raise ValueError(piece)
            sortie[str(piece)] = [None if p is None else [plan_lieu._pourcent(p[0]), plan_lieu._pourcent(p[1])] for p in places]
        if any(p is not None and None in p for places in sortie.values() for p in places):
            raise ValueError("place")
        return sortie
    except (ValueError, TypeError, AttributeError, IndexError, KeyError) as err:
        _LOGGER.warning("Plan « %s » : tour.json illisible (%s)", d.name, err)
        return None


def _fichiers(d: Path) -> dict[str, Any]:
    """{"images", "tour", "version"} ; vide sans image."""
    tour = _dossier_tour(d)
    if tour and _tour(d, len(tour)) is not None:
        nettes = _nettes(d, len(tour))
        liste = [*tour, *nettes.values(), d / "tour" / "tour.json"]
        return {"images": len(tour), "tour": True, "nettes": list(nettes), "version": _version(d.name, liste)}
    eteint = d / "eteint.webp"
    return {"images": 1, "tour": False, "version": _version(d.name, [eteint])} if eteint.is_file() else {}


def _version(nom: str, fichiers: list[Path]) -> str:
    s = [p.stat() for p in fichiers]
    return f"{nom}-{len(s)}-{max(x.st_mtime_ns for x in s) // 1_000_000}-{sum(x.st_size for x in s)}"


def _image(d: Path, n: int, nette: bool = False) -> bytes | None:
    f = _fichiers(d)
    if nette:
        p = _nettes(d, f["images"]).get(n) if f.get("tour") else None
        return p.read_bytes() if p is not None else None
    if not f or not 0 <= n < f["images"]:
        return None
    if f["tour"]:
        return _dossier_tour(d)[n].read_bytes()
    # Windows ne lit pas toujours le WebP : le PC reçoit du JPEG, sur le fond sombre de la fenêtre.
    from PIL import Image

    with Image.open(d / "eteint.webp") as brute:
        im = brute.convert("RGBA")
        fond = Image.new("RGB", im.size, (22, 24, 30))
        fond.paste(im, mask=im.getchannel("A"))
        s = io.BytesIO()
        fond.save(s, "JPEG", quality=85)
        return s.getvalue()


# ------------------------------------------------------------------ Commander


async def commander(hass: HomeAssistant, store, pc: dict[str, Any], cle: str, geste: str, valeur: Any) -> str:
    """Fait le geste ; rend le nom de l'appareil. ep.Refus sinon."""
    pieces = {a.id for _i, v in _vues(hass, store, pc) for a in plan_lieu._pieces_du_niveau(hass, v["niveau"])} \
        if fenetre_pc.montre(store, pc, "maison", "plan") else set()
    entite = next((e for liste in _commandables(hass, pieces).values() for e in liste if ep.cle(e) == cle), "")
    if not entite and fenetre_pc.montre(store, pc, "tableau", "chauffage"):
        # Le tableau de bord montre le chauffage de toutes les pièces, et lui seul.
        toutes = {a.id for a in ar.async_get(hass).async_list_areas()}
        entite = next((e for liste in _commandables(hass, toutes).values() for e in liste
                       if e.startswith("climate.") and ep.cle(e) == cle), "")
    if not entite:
        raise ep.Refus("espace.inconnu", 404)
    permis = _gestes(hass, store, entite)
    if geste not in permis:
        raise ep.Refus("espace.inconnu" if permis else "espace.appareil_injoignable")
    etat = hass.states.get(entite)
    domaine = entite.split(".", 1)[0]
    if domaine == "climate":
        n = None if isinstance(valeur, bool) else ep._nombre(valeur)
        if n is None:
            raise ep.Refus("espace.inconnu", 400)
        n = round(n * 2) / 2
        mini, maxi = ep._nombre(etat.attributes.get("min_temp")), ep._nombre(etat.attributes.get("max_temp"))
        if (mini is not None and n < mini) or (maxi is not None and n > maxi):
            raise ep.Refus("espace.chauffage_marge", mini=ep._degres(mini or n), maxi=ep._degres(maxi or n))
        await ep._appeler(hass, "climate", "set_temperature", {"entity_id": entite, "temperature": n})
    elif domaine == "cover":
        await ep._appeler(hass, "cover", "open_cover" if geste == "ouvrir" else "close_cover", {"entity_id": entite})
    else:
        a = {"entite": entite, "vision": _suivie(store, entite)}
        await ep.commander(hass, store, {"appareils": [a]}, cle, geste)
    return str(etat.name)


# ------------------------------------------------------------------ Portes


class _Porte(HomeAssistantView):
    requires_auth = False  # l'identifiant et le secret de l'appareil, et la fonction « Gérer » de son rôle

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _montre(self, store, pc: dict[str, Any]) -> bool:
        """L'onglet du PC montre-t-il ce que cette porte sert ?"""
        return fenetre_pc.montre(store, pc, "maison", "plan")

    async def _ouvrir(self, request: web.Request):
        """(store, appareil, corps, None) ou (None, None, None, réponse d'erreur)."""
        try:
            corps = await request.json()
        except ValueError:
            corps = None
        if not isinstance(corps, dict):
            return None, None, None, self.json({"ok": False, "error": "json"}, status_code=400)
        coord = next(iter(self.hass.data.get(DOMAIN, {}).values()), None)
        if coord is None:
            return None, None, None, self.json({"ok": False, "error": "loading"}, status_code=503)
        store = coord.store
        pc = store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return None, None, None, self.json({"ok": False, "error": "auth"}, status_code=401)
        textes.noter_langue(pc, corps)
        if not roles.a(store, pc, "gerer") or not self._montre(store, pc):
            return None, None, None, self.json(
                {"ok": False, "error": "gerer", "retour": textes.t("commun.reserve_decideurs", textes.pour(self.hass, pc))},
                status_code=403)
        return store, pc, corps, None

    async def _niveaux(self, store, pc: dict[str, Any]) -> list[dict[str, Any]]:
        fichiers = {i: await self.hass.async_add_executor_job(_fichiers, plan_lieu.dossier(self.hass, i))
                    for i in vues_du_pc(store, pc)}
        return niveaux(self.hass, store, pc, fichiers)


class MaisonPlanView(_Porte):
    url = URL_PLAN
    name = "api:pc_parental:maison_plan"

    async def post(self, request: web.Request) -> web.Response:
        store, pc, corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        if "vue" not in corps:
            return self.json({"ok": True, "niveaux": await self._niveaux(store, pc)})
        ident = str(corps["vue"])
        if ident not in vues_du_pc(store, pc):
            return self.json({"ok": False, "error": "vue"}, status_code=404)
        d = plan_lieu.dossier(self.hass, ident)
        if corps.get("tour"):
            tour = await self.hass.async_add_executor_job(lambda: _tour(d, len(_dossier_tour(d))))
            # En texte : le PC l'écrit tel quel.
            return self.json({"ok": tour is not None, "tour": json.dumps(tour) if tour is not None else ""},
                             status_code=200 if tour is not None else 404)
        try:
            n = int(corps.get("nette", corps.get("image", 0)))
        except (TypeError, ValueError):
            n = -1
        octets = await self.hass.async_add_executor_job(_image, d, n, "nette" in corps)
        if octets is None:
            return self.json({"ok": False, "error": "image"}, status_code=404)
        return self.json({"ok": True, "image": base64.b64encode(octets).decode("ascii")})


class MaisonGesteView(_Porte):
    url = URL_GESTE
    name = "api:pc_parental:maison_geste"

    def _montre(self, store, pc: dict[str, Any]) -> bool:
        return any(fenetre_pc.montre(store, pc, *x) for x in (("maison", "plan"), ("tableau", "chauffage"), ("tableau", "mode")))

    async def post(self, request: web.Request) -> web.Response:
        from . import journal_gestes

        store, pc, corps, err = await self._ouvrir(request)
        if err is not None:
            return err
        langue = textes.pour(self.hass, pc)
        geste = str(corps.get("geste") or "")
        try:
            if not roles.a(store, pc, "entites_piloter"):
                raise ep.Refus("fenetre.sans_piloter", 403)
            if ep._trop(self.hass, str(pc["id"])):
                raise ep.Refus("espace.trop", 429)
            if geste == "mode":
                from . import tableau_pc

                if not fenetre_pc.montre(store, pc, "tableau", "mode"):
                    raise ep.Refus("espace.inconnu", 404)
                nom = await tableau_pc.choisir_mode(self.hass, store, str(corps.get("option") or ""))
            else:
                nom = await commander(self.hass, store, pc, str(corps.get("appareil") or ""), geste, corps.get("valeur"))
        except ep.Refus as e:
            return self.json({"ok": False, "error": e.code.split(".", 1)[1], "retour": textes.t(e.code, langue, **e.champs)},
                             status_code=e.statut)
        if geste in ("allumer", "eteindre"):
            fiche = self.hass.states.get(str(pc.get("person") or ""))
            journal_gestes.noter(self.hass, str(fiche.name) if fiche is not None else str(pc.get("name") or ""), geste, nom,
                                 str(pc.get("name") or ""), par="appareil")
        return self.json({"ok": True, "retour": "", "niveaux": await self._niveaux(store, pc)})


def enregistrer_vues(hass: HomeAssistant) -> None:
    for vue in (MaisonPlanView, MaisonGesteView):
        hass.http.register_view(vue(hass))

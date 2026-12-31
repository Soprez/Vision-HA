"""2.5.12.94 : l'écran de blocage d'un PC, à la mesure de la personne à qui il appartient (agent 1.118.0).

Chaque personne voit sa propre pièce (une vue en volume préparée à l'avance, que l'on tourne à la souris), sa
température, ses tâches, ses questions, ses devoirs et ses notes, dans des onglets. Rien n'est écrit en dur : tout se
règle par personne avec le service `pc_parental.ecran_personne_regler`, et ce qui n'est pas réglé ne s'affiche pas.

Un appareil n'obtient que les données de SA personne : elle vient de sa fiche, jamais de la requête. Un appareil
partagé ne reçoit ni devoirs ni notes (un autre pourrait les lire).

    POST /api/pc_parental/ecran/personne  {"id", "secret"}             → les données
                                          {"id", "secret", "image": n} → l'image n de la vue (JPEG en base64)

Les images vivent dans <config>/pc_parental/ecran_vues/<vue>/ (00.jpg, 01.jpg…), hors de l'intégration : ce sont des
données de l'installation, jamais du dépôt.

2.5.12.108 : une vue peut faire le tour complet de la pièce, avec ses appareils allumés (agent 1.127.0). Le dossier
contient alors aussi `vue.json` et, par appareil et par image, un calque transparent `<calque>-NN.png` posé sur l'image :

    {"taille": [960, 557],                           taille des images, en pixels
     "calques": {"tele": [[204, 114], null, …]},     coin du calque en pixels de l'image ; null : rien à poser
     "places": {"tele": [[35.4, 41.0], …]}}          centre de l'appareil sur chaque image, en pour cent

                                          {"id", "secret", "tour": true}              → vue.json
                                          {"id", "secret", "image": n, "calque": nom} → le calque (PNG en base64)

Chrome : `chrome` permet d'ouvrir Chrome par-dessus l'écran de blocage, même quand une heure de réouverture est
connue. Le verrou ne ferme aucun site de lui-même ; les catégories de `chrome_ferme` (Jeux et Vidéos par défaut) se
ferment donc dans le même relevé que celui qui propose le bouton (`fermer_sites`). Sans Chrome, l'agent 1.119.0 propose
un autre navigateur installé (Edge, Firefox…).

2.5.12.96 : `fermer_applis` ferme les applis ouvertes pendant le blocage, sauf les navigateurs (agent 1.119.0).
2.5.12.124 : `fermer_fond` nomme les programmes à arrêter aussi quand ils restent en arrière-plan, sans fenêtre (agent 1.133.0).
"""
from __future__ import annotations

import base64
import json
import logging
import re
from datetime import date, datetime
from pathlib import Path
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant
from homeassistant.util import dt as dt_util

from . import espace_personne, textes
from .const import DOMAIN, SOURCE_TACHE

_LOGGER = logging.getLogger(__name__)

URL = "/api/pc_parental/ecran/personne"
ENTITES = ("temperature", "devoirs", "notes", "moyenne")
CHAMPS = ("piece", "vue", "chrome", "chrome_ferme", "fermer_applis", "fermer_fond", *ENTITES, *espace_personne.ENTITES,
          "chauffage_ecart", "appareils")
CHROME_FERME = ("Jeux", "Vidéos")
IMAGES_MAX = 40
IMAGE_OCTETS = 400_000
CALQUES_MAX = 8
DEVOIRS_MAX = 12
NOTES_MAX = 12
FOND_MAX = 20
_VUE = re.compile(r"^[a-z0-9_-]{1,40}$")
_PROGRAMME = re.compile(r"^[\w .+-]{1,60}$")


def reglage(store, personne: str) -> dict[str, Any]:
    return dict((getattr(store, "ecran_personnes", None) or {}).get(personne) or {})


def a_un_espace(store, pc: dict[str, Any]) -> bool:
    """L'appareil d'une seule personne, pour qui quelque chose est réglé. Une télé est l'écran de tout le monde."""
    from . import matrice

    return bool(matrice.type_appareil(pc) != "tv" and espace_personne.seul(store, pc)
                and reglage(store, str(pc.get("person") or "")))


def regler(store, personne: str, champs: dict[str, Any]) -> dict[str, Any]:
    """Pose les champs donnés ; un champ vide se retire. ValueError(champ) si un réglage est illisible."""
    r = reglage(store, personne)
    for cle, valeur in champs.items():
        if cle not in CHAMPS:
            raise ValueError(cle)
        if cle in ("chrome", "fermer_applis"):
            r[cle] = bool(valeur)
        elif cle == "chrome_ferme":
            # Une liste vide est un choix (« ne ferme rien de plus ») ; None revient au réglage d'origine.
            if valeur is None:
                r.pop(cle, None)
            else:
                r[cle] = [str(v).strip() for v in valeur if str(v).strip()][:20]
        elif cle == "fermer_fond":
            noms = programmes(valeur or [])
            if noms:
                r[cle] = noms
            else:
                r.pop(cle, None)
        elif cle in ("appareils", "chauffage_ecart"):
            # 2.5.12.102 : l'espace de la personne (espace_personne.py).
            if valeur in (None, "", []):
                r.pop(cle, None)
            else:
                r[cle] = (espace_personne.valider_appareils if cle == "appareils" else espace_personne.valider_ecart)(valeur)
        else:
            valeur = str(valeur or "").strip()
            if valeur and cle == "vue" and not _VUE.match(valeur):
                raise ValueError(cle)
            if valeur:
                r[cle] = valeur[:120]
            else:
                r.pop(cle, None)
    if r:
        store.ecran_personnes[personne] = r
    else:
        store.ecran_personnes.pop(personne, None)
    return r


def programmes(valeurs: list[str]) -> list[str]:
    """Des noms de programmes sans « .exe » ni doublon. ValueError(nom) si un nom est illisible ou s'il y en a trop."""
    noms: dict[str, str] = {}
    for v in valeurs:
        nom = re.sub(r"\.exe$", "", str(v).strip(), flags=re.IGNORECASE)
        if not nom:
            continue
        if not _PROGRAMME.match(nom) or len(noms) >= FOND_MAX:
            raise ValueError(nom[:60])
        noms.setdefault(nom.lower(), nom)
    return list(noms.values())


def chrome_permis(store, pc: dict[str, Any], etat: dict[str, Any]) -> bool:
    """Chrome se propose par-dessus l'écran : la personne l'a, le PC montre l'écran de Vision, et ce n'est pas une
    tâche qui le garde fermé (il s'ouvre quand elle est faite)."""
    from . import ecran_verrou, son

    return bool(etat.get("locked") and etat.get("source") != SOURCE_TACHE and son.est_pc(pc)
                and ecran_verrou.mode(pc) == "vision" and reglage(store, str(pc.get("person") or "")).get("chrome"))


def fermer_applis(store, pc: dict[str, Any], etat: dict[str, Any]) -> bool:
    """Les applis ouvertes se ferment pendant ce blocage : réglé pour la personne, sur un PC à l'écran de Vision."""
    from . import ecran_verrou, son

    return bool(etat.get("locked") and son.est_pc(pc) and ecran_verrou.mode(pc) == "vision"
                and reglage(store, str(pc.get("person") or "")).get("fermer_applis"))


def fermer_sites(store, pc: dict[str, Any], etat: dict[str, Any], effectif: dict[str, Any]) -> bool:
    """Chrome permis : ajoute aux sites fermés du relevé ceux des catégories choisies. Rend False si le filtrage est
    coupé (rien ne serait fermé) : Chrome n'est alors pas proposé. Pendant le blocage, une adresse de ces catégories
    n'est plus épargnée, même accordée à la personne : elle le redevient à la réouverture."""
    from . import filtrage_vpn, modules
    from .store import membres_site

    if modules.coupe(store, "filtrage") or filtrage_vpn.coupe(store, pc):
        return False
    r = reglage(store, str(pc.get("person") or ""))
    sites = effectif.setdefault("sites", [])
    deja = set(sites)
    fermes: set[str] = set()
    for etiquette in r.get("chrome_ferme", CHROME_FERME):
        for nom in store.noms_par_etiquette("sites", etiquette):
            for membre in membres_site(nom):
                if membre:
                    fermes.add(membre)
                if membre and membre not in deja:
                    deja.add(membre)
                    sites.append(membre)
    effectif["exceptions"] = [
        e for e in effectif.get("exceptions") or [] if not any(e == f or e.endswith("." + f) for f in fermes)
    ]
    return True


# ------------------------------------------------------------------ Les données de la personne


def _nombre(brut: Any) -> float | None:
    try:
        return round(float(str(brut).replace(",", ".")), 1)
    except (TypeError, ValueError):
        return None


def _jour(brut: Any) -> date | None:
    if isinstance(brut, datetime):
        return brut.date()
    if isinstance(brut, date):
        return brut
    try:
        return date.fromisoformat(str(brut)[:10])
    except ValueError:
        return None


def _liste(etat, *noms: str) -> list[dict[str, Any]]:
    for nom in noms:
        brut = etat.attributes.get(nom)
        if isinstance(brut, list):
            return [b for b in brut if isinstance(b, dict)]
    return []


def _net(brut: Any, maxi: int) -> str:
    texte = " ".join(re.sub(r"<[^>]+>", " ", str(brut or "")).split())
    return texte if len(texte) <= maxi else texte[: maxi - 1].rstrip() + "…"


def temperature(hass: HomeAssistant, entite: str) -> dict[str, Any] | None:
    """La température de la pièce : un capteur, ou un thermostat (sa température mesurée)."""
    etat = hass.states.get(entite) if entite else None
    if etat is None:
        return None
    thermostat = entite.startswith("climate.")
    valeur = _nombre(etat.attributes.get("current_temperature") if thermostat else etat.state)
    if valeur is None:
        return None
    unite = str(etat.attributes.get("unit_of_measurement") or hass.config.units.temperature_unit)
    return {"valeur": valeur, "unite": unite, "consigne": _nombre(etat.attributes.get("temperature")) if thermostat else None}


def devoirs(hass: HomeAssistant, entite: str) -> list[dict[str, Any]] | None:
    """Les devoirs d'aujourd'hui et des jours suivants, du plus proche au plus lointain. None : pas de source."""
    from .veille_plus import _joli_matiere

    etat = hass.states.get(entite) if entite else None
    if etat is None or etat.state == "unavailable":
        return None
    aujourdhui = dt_util.now().date()
    sortie = []
    for d in _liste(etat, "homework", "devoirs"):
        jour = _jour(d.get("date"))
        if jour is None or jour < aujourdhui:
            continue
        sortie.append({"date": jour.isoformat(), "matiere": _joli_matiere(_net(d.get("subject"), 40)),
                       "texte": _net(d.get("description") or d.get("short_description"), 220), "fait": bool(d.get("done"))})
    sortie.sort(key=lambda d: (d["date"], d["fait"], d["matiere"]))
    return sortie[:DEVOIRS_MAX]


def notes(hass: HomeAssistant, entite: str, moyenne: str = "") -> dict[str, Any] | None:
    """Les dernières notes, la plus récente d'abord, et la moyenne générale. None : pas de source."""
    from .veille_plus import _joli_matiere

    etat = hass.states.get(entite) if entite else None
    if etat is None or etat.state == "unavailable":
        return None
    sortie = []
    for n in _liste(etat, "grades", "notes"):
        jour = _jour(n.get("date"))
        note = str(n.get("grade_out_of") or n.get("grade") or "").strip()
        if jour is None or not note:
            continue
        sortie.append({"date": jour.isoformat(), "matiere": _joli_matiere(_net(n.get("subject"), 40)), "note": note[:12],
                       "classe": str(n.get("class_average") or "")[:8], "sujet": _net(n.get("comment"), 80)})
    sortie.sort(key=lambda n: n["date"], reverse=True)
    m = hass.states.get(moyenne) if moyenne else None
    return {"liste": sortie[:NOTES_MAX], "moyenne": _nombre(m.state) if m is not None else None}


def donnees(hass: HomeAssistant, store, pc: dict[str, Any]) -> dict[str, Any]:
    """Ce que l'écran de cet appareil peut montrer. La personne vient de l'appareil, jamais de la requête."""
    personne = str(pc.get("person") or "")
    r = reglage(store, personne)
    if not personne or not r:
        return {"ok": True, "personne": None}
    fiche = hass.states.get(personne)
    seul = store.proprietaires(pc) == [personne]
    from . import fenetre_pc, questions_entrainement

    resultats = None
    if seul and fenetre_pc.montre(store, pc, "ecole", "resultats"):
        resultats = questions_entrainement.resultats(store, personne, dt_util.now().strftime("%Y-%m-%d"), textes.pour(hass, pc))
    return {"ok": True, "personne": {
        "prenom": str(fiche.name) if fiche is not None else "",
        "piece": str(r.get("piece") or ""),
        "temperature": temperature(hass, str(r.get("temperature") or "")),
        "devoirs": devoirs(hass, str(r.get("devoirs") or "")) if seul else None,
        "notes": notes(hass, str(r.get("notes") or ""), str(r.get("moyenne") or "")) if seul else None,
        "resultats": resultats,
        **espace_personne.donnees(hass, store, pc, r),
        "a_faire": espace_personne.a_faire(hass, store, pc),
    }}


# ------------------------------------------------------------------ La vue de la pièce


def dossier_vues(hass: HomeAssistant) -> Path:
    return Path(hass.config.path("pc_parental", "ecran_vues"))


def _images(dossier: Path) -> list[Path]:
    if not dossier.is_dir():
        return []
    return sorted(p for p in dossier.glob("*.jpg") if p.is_file() and p.stat().st_size <= IMAGE_OCTETS)[:IMAGES_MAX]


def _vue(dossier: Path) -> dict[str, Any] | None:
    images = _images(dossier)
    if not images:
        return None
    tour = _tour(dossier, len(images))
    fichiers = list(images)
    if tour is not None:
        fichiers += [dossier / "vue.json", *(p for nom in tour["calques"] for p in dossier.glob(f"{nom}-[0-9][0-9].png"))]
    jeton = "-".join([dossier.name, str(len(images)), str(max(int(p.stat().st_mtime) for p in fichiers)),
                      str(sum(p.stat().st_size for p in fichiers))])
    return {"version": jeton, "images": len(images), "tour": tour is not None}


def _tour(dossier: Path, n: int) -> dict[str, Any] | None:
    """vue.json, vérifié : une ligne par image dans chaque liste. Absent ou illisible : une vue simple, sans tour."""
    fichier = dossier / "vue.json"
    if not fichier.is_file() or fichier.stat().st_size > IMAGE_OCTETS:
        return None
    try:
        brut = json.loads(fichier.read_text(encoding="utf-8"))
        sortie: dict[str, Any] = {"taille": [int(brut["taille"][0]), int(brut["taille"][1])]}
        if min(sortie["taille"]) < 1 or not n:
            raise ValueError("taille")
        for liste, maxi in (("calques", 4000), ("places", 100)):
            sortie[liste] = {}
            for nom, points in list((brut.get(liste) or {}).items())[:CALQUES_MAX]:
                if not espace_personne.CALQUE.match(nom) or len(points) != n:
                    raise ValueError(nom)
                sortie[liste][nom] = [None if p is None else [min(maxi, max(0, float(p[0]))), min(maxi, max(0, float(p[1])))]
                                      for p in points]
        return sortie
    except (ValueError, TypeError, AttributeError, IndexError, KeyError) as err:
        _LOGGER.warning("Vue « %s » : vue.json illisible (%s)", dossier.name, err)
        return None


def _image(dossier: Path, n: int) -> bytes | None:
    images = _images(dossier)
    return images[n].read_bytes() if 0 <= n < len(images) else None


def _calque(dossier: Path, nom: str, n: int) -> bytes | None:
    if not espace_personne.CALQUE.match(nom) or not 0 <= n < IMAGES_MAX:
        return None
    fichier = dossier / f"{nom}-{n:02d}.png"
    return fichier.read_bytes() if fichier.is_file() and fichier.stat().st_size <= IMAGE_OCTETS else None


class EcranPersonneView(HomeAssistantView):
    url = URL
    name = "api:pc_parental:ecran_personne"
    requires_auth = False  # le secret de l'appareil, comme les autres vues d'agent

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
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
        slug = str(reglage(store, str(pc.get("person") or "")).get("vue") or "")
        dossier = dossier_vues(self.hass) / slug if _VUE.match(slug) else None
        if "image" in corps:
            try:
                n = int(corps["image"])
            except (TypeError, ValueError):
                n = -1
            lire = (_calque, dossier, str(corps["calque"]), n) if "calque" in corps else (_image, dossier, n)
            octets = await self.hass.async_add_executor_job(*lire) if dossier is not None else None
            if octets is None:
                return self.json({"ok": False, "error": "image"}, status_code=404)
            return self.json({"ok": True, "image": base64.b64encode(octets).decode("ascii")})
        if "tour" in corps:
            tour = await self.hass.async_add_executor_job(lambda: _tour(dossier, len(_images(dossier)))) if dossier is not None else None
            # En texte : le PC l'écrit tel quel, sans le relire ni le refaire.
            return self.json({"ok": tour is not None, "tour": json.dumps(tour) if tour is not None else ""},
                             status_code=200 if tour is not None else 404)
        rep = donnees(self.hass, store, pc)
        if rep["personne"] is not None:
            rep["personne"]["vue"] = await self.hass.async_add_executor_job(_vue, dossier) if dossier is not None else None
        return self.json(rep)

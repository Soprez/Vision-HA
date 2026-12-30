"""2.5.12.115 : les onglets de la fenêtre Vision d'un PC, choisis dans Home Assistant (docs/fenetre-pc.md).

Un administrateur choisit, par rôle, les onglets de la fenêtre, leur ordre, leur nom et ce qu'ils montrent. Une personne
peut avoir ses propres onglets ; sinon elle suit son rôle. Sans réglage, chaque rôle a des onglets d'office.

- `store.fenetre_pc` : {"roles": {rôle: [onglet]}, "personnes": {person.x: [onglet]}, "hello": bool, "minutes": int,
  "tableau": "/chemin", "mode": "input_select.x" ou "", "pages": [chemin d'un tableau de bord]} ; un onglet = {"id", "nom", "actif", "blocs"}.
- Un onglet affiche, il ne donne aucun droit : la supervision et la maison entière exigent la fonction « Gérer » du rôle,
  vérifiée par chaque porte (parent.py, maison_pc.py). Elles ne sont pas proposées aux autres rôles.
- « Réglages » n'est pas ici : il est toujours là, en dernier.
"""
from __future__ import annotations

import re
from typing import Any

from homeassistant.core import HomeAssistant

from . import modules, roles, textes

# Chaque onglet et ce qu'il peut montrer, dans l'ordre d'affichage.
ONGLETS: dict[str, tuple[str, ...]] = {
    "maison": ("plan", "piece", "commande"),
    "supervision": ("demandes", "taches", "personnes", "resultats"),
    "pc": (),
    "ecole": ("questions", "resultats", "notes", "devoirs", "a_faire"),
    # 2.5.12.120 : Home Assistant dessiné par la fenêtre (tableau_pc.py), et de quoi ouvrir le vrai à côté.
    # 2.5.12.122 : « pages », des tableaux de bord choisis, dessinés par la fenêtre (pages_pc.py).
    "tableau": ("mode", "chauffage", "enregistrements", "pages", "lien"),
}
# Ce qui n'a de sens que pour qui a la fonction « Gérer ».
GERER_ONGLETS = ("supervision", "tableau")
GERER_BLOCS = {("maison", "plan")}
DEFAUT_GERER = ("maison", "supervision", "pc", "tableau")
DEFAUT_AUTRE = ("maison", "pc", "ecole")
MINUTES_MIN, MINUTES_MAX, MINUTES_DEFAUT = 2, 60, 15
TABLEAU_DEFAUT = "/lovelace"
NOM_MAX = 24
_MODE = re.compile(r"^(input_select|select)\.[a-z0-9_]+$")
_PAGE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")
PAGES_MAX = 6
_CHEMIN = re.compile(r"^/[A-Za-z0-9_\-./]{0,120}$")


class Refus(ValueError):
    """Un réglage impossible ; le code est une clé du catalogue serveur (« fenetre.<code> »)."""


# ------------------------------------------------------------------ Réglages


def blocs_permis(onglet: str, gerer: bool) -> list[str]:
    return [b for b in ONGLETS[onglet] if gerer or (onglet, b) not in GERER_BLOCS]


def onglets_permis(gerer: bool) -> list[str]:
    return [o for o in ONGLETS if gerer or o not in GERER_ONGLETS]


def defaut(gerer: bool) -> list[dict[str, Any]]:
    """Les onglets d'office d'un rôle, puis les autres, éteints."""
    d = DEFAUT_GERER if gerer else DEFAUT_AUTRE
    ordre = [*d, *(o for o in onglets_permis(gerer) if o not in d)]
    return [{"id": o, "nom": "", "actif": o in d, "blocs": blocs_permis(o, gerer)} for o in ordre]


def _ligne(brut: Any, gerer: bool) -> dict[str, Any] | None:
    if not isinstance(brut, dict) or brut.get("id") not in onglets_permis(gerer):
        return None
    o, permis = str(brut["id"]), blocs_permis(str(brut["id"]), gerer)
    voulus = brut.get("blocs")
    if o == "tableau" and not voulus:
        voulus = None  # réglé avant 2.5.12.120, quand cet onglet n'avait rien à choisir : tout
    return {"id": o, "nom": " ".join(str(brut.get("nom") or "").split())[:NOM_MAX], "actif": bool(brut.get("actif")),
            "blocs": [b for b in permis if b in voulus] if isinstance(voulus, (list, tuple)) else permis}


def nettoyer_liste(brut: Any, gerer: bool) -> list[dict[str, Any]]:
    """Chaque onglet une fois, dans l'ordre voulu ; ceux qui manquent (version plus récente) suivent, éteints."""
    sortie: list[dict[str, Any]] = []
    for b in brut if isinstance(brut, list) else []:
        ligne = _ligne(b, gerer)
        if ligne is not None and ligne["id"] not in {x["id"] for x in sortie}:
            sortie.append(ligne)
    sortie += [{**d, "actif": False} for d in defaut(gerer) if d["id"] not in {x["id"] for x in sortie}]
    return sortie


def charger(brut: Any) -> dict[str, Any]:
    """Le réglage tel qu'il est enregistré. Les droits sont revus à la lecture (`pour_pc`), pas ici."""
    brut = brut if isinstance(brut, dict) else {}
    sortie: dict[str, Any] = {"hello": brut.get("hello") is not False, "minutes": _minutes(brut.get("minutes")),
                              "tableau": chemin(brut.get("tableau")), "mode": _mode(brut.get("mode")),
                              "pages": pages(brut.get("pages"))}
    for genre in ("roles", "personnes"):
        d = brut.get(genre)
        sortie[genre] = {str(k): [dict(x) for x in v if isinstance(x, dict)] for k, v in d.items()
                         if isinstance(v, list)} if isinstance(d, dict) else {}
    return sortie


def _minutes(v: Any) -> int:
    try:
        return max(MINUTES_MIN, min(MINUTES_MAX, int(v)))
    except (TypeError, ValueError, OverflowError):
        return MINUTES_DEFAUT


def _mode(v: Any) -> str:
    """La liste déroulante de Home Assistant qui porte le mode du lieu ; vide : pas de mode montré."""
    v = str(v or "").strip()
    return v if _MODE.match(v) else ""


def pages(v: Any) -> list[str]:
    """Les tableaux de bord montrés dans la fenêtre, dans l'ordre choisi."""
    return list(dict.fromkeys(str(p) for p in v if _PAGE.match(str(p))))[:PAGES_MAX] if isinstance(v, (list, tuple)) else []


def chemin(v: Any) -> str:
    """Le chemin d'un tableau de bord de CE Home Assistant ; jamais une autre adresse."""
    v = str(v or "").strip()
    return v if _CHEMIN.match(v) and "//" not in v and ".." not in v else TABLEAU_DEFAUT


def _gerer_role(store, role: str) -> bool:
    return "gerer" in ((store.roles.get(role) or {}).get("fonctions") or [])


def _role_personne(store, personne: str) -> str:
    return roles.role_id(store, {"person": personne})


def regler(store, corps: dict[str, Any]) -> None:
    """Un geste de la carte : {"role" ou "personne", "onglets": [...] ou null (revenir au réglage d'office)},
    ou {"hello", "minutes", "tableau", "mode", "pages"}."""
    f = store.fenetre_pc
    if "role" in corps or "personne" in corps:
        genre, cle = ("roles", str(corps.get("role") or "")) if "role" in corps else ("personnes", str(corps.get("personne") or ""))
        if (genre == "roles" and cle not in store.roles) or (genre == "personnes" and not cle.startswith("person.")):
            raise Refus("cible")
        if corps.get("onglets") is None:
            f[genre].pop(cle, None)
            return
        gerer = _gerer_role(store, cle if genre == "roles" else _role_personne(store, cle))
        liste = nettoyer_liste(corps["onglets"], gerer)
        if not any(o["actif"] for o in liste):
            raise Refus("aucun")
        f[genre][cle] = liste
        return
    if "tableau" in corps:
        voulu = str(corps.get("tableau") or "").strip()
        if voulu and chemin(voulu) != voulu:
            raise Refus("chemin")
        f["tableau"] = voulu or TABLEAU_DEFAUT
    if "mode" in corps:
        voulu = str(corps.get("mode") or "").strip()
        if _mode(voulu) != voulu:
            raise Refus("mode")
        f["mode"] = voulu
    if "pages" in corps:
        voulues = corps.get("pages") or []
        if pages(voulues) != voulues:
            raise Refus("pages")
        f["pages"] = list(voulues)
    if "hello" in corps:
        f["hello"] = bool(corps["hello"])
    if "minutes" in corps:
        f["minutes"] = _minutes(corps["minutes"])


# ------------------------------------------------------------------ Pour un PC


def _liste(store, role: str, personne: str, gerer: bool) -> list[dict[str, Any]]:
    f = store.fenetre_pc
    brut = f["personnes"].get(personne) or f["roles"].get(role)
    # Les droits d'aujourd'hui, pas ceux du jour du réglage : un rôle qui perd « Gérer » perd ses onglets réservés.
    liste = nettoyer_liste(brut, gerer) if brut else defaut(gerer)
    return liste if any(o["actif"] for o in liste) else defaut(gerer)


def _coupe(store, onglet: str, bloc: str) -> bool:
    """Le module dont ce bloc dépend est coupé dans Vision."""
    if bloc in ("questions", "resultats"):
        return modules.coupe(store, "temps_gagne")
    return bloc == "demandes" and modules.coupe(store, "demandes")


def pour_pc(hass: HomeAssistant, store, pc: dict[str, Any]) -> dict[str, Any]:
    """Ce que la fenêtre de ce PC doit montrer (dans le relevé de l'agent)."""
    gerer = roles.a(store, pc, "gerer")
    langue = textes.pour(hass, pc)
    f = store.fenetre_pc
    onglets = []
    for o in _liste(store, roles.role_id(store, pc), str(pc.get("person") or ""), gerer):
        if not o["actif"]:
            continue
        blocs = [b for b in o["blocs"] if not _coupe(store, o["id"], b)]
        if ONGLETS[o["id"]] and not blocs:
            continue
        onglets.append({"id": o["id"], "nom": o["nom"] or textes.t(f"fenetre.{o['id']}", langue), "blocs": blocs})
    return {"onglets": onglets, "hello": bool(f["hello"]) and gerer, "minutes": f["minutes"],
            "tableau": f["tableau"] if gerer else ""}


def montre(store, pc: dict[str, Any], onglet: str, bloc: str) -> bool:
    """Ce bloc est-il montré sur ce PC ? (pour ne pas calculer ni envoyer ce qui ne s'affiche pas)"""
    gerer = roles.a(store, pc, "gerer")
    return any(o["id"] == onglet and o["actif"] and bloc in o["blocs"] and not _coupe(store, onglet, bloc)
               for o in _liste(store, roles.role_id(store, pc), str(pc.get("person") or ""), gerer))


# ------------------------------------------------------------------ Pour la carte des réglages


def _modes(hass: HomeAssistant, choisi: str) -> list[dict[str, str]]:
    """Les listes déroulantes créées dans Home Assistant (et celle déjà choisie) : ce qui peut porter le mode du lieu."""
    ids = {*hass.states.async_entity_ids("input_select"), *([choisi] if choisi else [])}
    return sorted(({"id": i, "nom": str(e.name) if (e := hass.states.get(i)) is not None else i} for i in ids),
                  key=lambda x: x["nom"].lower())


def etat(hass: HomeAssistant, store, langue: str) -> dict[str, Any]:
    from . import pages_pc, son

    f = store.fenetre_pc
    cibles = []
    for i, r in store.roles.items():
        gerer = _gerer_role(store, i)
        cibles.append({"genre": "role", "id": i, "nom": str(r.get("nom") or i), "propre": i in f["roles"],
                       "onglets": _liste(store, i, "", gerer),
                       "blocs": {o: blocs_permis(o, gerer) for o in onglets_permis(gerer)}})
    personnes = sorted({str(p.get("person") or "") for p in store.pcs.values() if son.est_pc(p)} - {""})
    for p in personnes:
        role = _role_personne(store, p)
        gerer = _gerer_role(store, role)
        fiche = hass.states.get(p)
        cibles.append({"genre": "personne", "id": p, "nom": str(fiche.name) if fiche is not None else p,
                       "propre": p in f["personnes"], "onglets": _liste(store, role, p, gerer),
                       "blocs": {o: blocs_permis(o, gerer) for o in onglets_permis(gerer)}})
    return {
        "cibles": cibles, "hello": f["hello"], "minutes": f["minutes"], "tableau": f["tableau"], "mode": f["mode"],
        "modes": _modes(hass, f["mode"]), "pages": f["pages"], "tableaux": pages_pc.proposes(hass, f["pages"]),
        "pages_max": PAGES_MAX,
        "bornes": [MINUTES_MIN, MINUTES_MAX], "nom_max": NOM_MAX,
        "noms": {o: textes.t(f"fenetre.{o}", langue) for o in ONGLETS},
        "blocs": {b: textes.t(f"fenetre.b_{b}", langue) for blocs in ONGLETS.values() for b in blocs},
    }

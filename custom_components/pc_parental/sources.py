"""2.5.12.72 : d'où viennent l'agenda et les tâches — solution intégrée ou service externe, au choix de l'administrateur.

Principe (l'auteur, 21/12/2026) : pour chaque service qui peut vivre dans Home Assistant ou chez un fournisseur
externe, l'administrateur choisit ; Vision ne fait jamais le choix à sa place. Le même réglage servira à d'autres
fonctions : ajouter un service, c'est ajouter une ligne à SERVICES.

- `SERVICES` : pour chaque service, le domaine des entités lues (calendar, todo), l'intégration « intégrée » de
  Home Assistant (local_calendar, local_todo) et les fournisseurs externes (google → google / google_tasks).
- `store.sources` : {service: {"mode": "integre"|"externe", "fournisseur": "google", "maison": entité}} ; pour les
  tâches, la liste de la maison reste `store.taches_liste` (taches.py, 2.5.12.42), lue et écrite d'ici.
- `store.sources_personnes` : {personne: {service: [entrée de configuration]}} : ce que chaque personne a relié.
  Une personne relie elle-même son compte (Réglages › Mes agendas et tâches) ; un administrateur le fait pour tous.
  En mode intégré, « relier » crée une liste ou un agenda local au prénom de la personne ; en mode externe, Vision
  ouvre la connexion de l'intégration officielle (OAuth de Home Assistant, identifiants d'application posés une fois
  par l'administrateur) et rattache l'entrée créée à la personne.
- Changer de mode ne supprime rien : seules les entrées du mode choisi comptent, les autres attendent.
- Ce que lit un appareil : la source de la maison, puis celles des personnes de l'appareil (store.proprietaires).
- Les services externes sont relevés toutes les RELEVE (au lieu de 15 min pour Google Agenda, 30 min pour Google
  Tasks).
"""
from __future__ import annotations

import logging
import time
from datetime import timedelta
from typing import Any

from aiohttp import web
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import entity_registry as er

_LOGGER = logging.getLogger(__name__)

SERVICES: dict[str, dict[str, Any]] = {
    "agenda": {"domaine": "calendar", "integre": "local_calendar", "externes": {"google": "google"}},
    "taches": {"domaine": "todo", "integre": "local_todo", "externes": {"google": "google_tasks"}},
}
MODES = ("integre", "externe")
MODE_DEFAUT = "integre"
FOURNISSEUR_DEFAUT = "google"
RELEVE = timedelta(minutes=5)
ATTENTE_MAX = 30 * 60  # une connexion commencée et jamais finie est oubliée au bout d'une demi-heure

# Le champ du nom dans le formulaire des intégrations locales.
_CHAMP_NOM = {"local_todo": "todo_list_name", "local_calendar": "calendar_name"}

_EN_COURS = "pc_parental_sources_en_cours"


class Refus(ValueError):
    """Un réglage ou une demande impossible ; le code part tel quel dans la réponse de l'API."""


# --- Réglage de l'administrateur ------------------------------------------------

def _brut(store) -> dict[str, dict[str, Any]]:
    brut = getattr(store, "sources", None)
    if not isinstance(brut, dict):
        brut = {}
        store.sources = brut
    return brut


def configure(store, service: str) -> bool:
    """Vrai quand l'administrateur a réglé ce service au moins une fois (avant : le comportement d'avant)."""
    return service in _brut(store)


def reglage(store, service: str) -> dict[str, str]:
    """Le réglage d'un service, complété des valeurs par défaut."""
    if service not in SERVICES:
        raise Refus("service")
    r = dict(_brut(store).get(service) or {})
    mode = r.get("mode") if r.get("mode") in MODES else MODE_DEFAUT
    fournisseur = r.get("fournisseur") if r.get("fournisseur") in SERVICES[service]["externes"] else FOURNISSEUR_DEFAUT
    if service == "taches":
        maison = str(getattr(store, "taches_liste", "") or "")
    else:
        maison = str(r.get("maison") or "")
    return {"mode": mode, "fournisseur": fournisseur, "maison": maison}


def regler(store, service: str, mode: str | None = None, fournisseur: str | None = None,
           maison: str | None = None) -> dict[str, str]:
    """Pose le mode, le fournisseur et la source de la maison d'un service ; rend le réglage complet."""
    actuel = reglage(store, service)
    if mode is not None:
        if mode not in MODES:
            raise Refus("mode")
        actuel["mode"] = mode
    if fournisseur is not None:
        if fournisseur not in SERVICES[service]["externes"]:
            raise Refus("fournisseur")
        actuel["fournisseur"] = fournisseur
    if maison is not None:
        maison = str(maison or "").strip()
        if maison and not maison.startswith(SERVICES[service]["domaine"] + "."):
            raise Refus("maison")
        actuel["maison"] = maison
    if service == "taches":
        store.taches_liste = actuel["maison"]
        _brut(store)[service] = {"mode": actuel["mode"], "fournisseur": actuel["fournisseur"]}
    else:
        _brut(store)[service] = dict(actuel)
    return actuel


def domaine_actif(store, service: str) -> str:
    """L'intégration de Home Assistant que le mode choisi utilise (local_todo, google_tasks…)."""
    r = reglage(store, service)
    if r["mode"] == "integre":
        return SERVICES[service]["integre"]
    return SERVICES[service]["externes"][r["fournisseur"]]


# --- Ce que chaque personne a relié ------------------------------------------------

def _personnes(store) -> dict[str, dict[str, list[str]]]:
    brut = getattr(store, "sources_personnes", None)
    if not isinstance(brut, dict):
        brut = {}
        store.sources_personnes = brut
    return brut


def _crees(store) -> list[str]:
    brut = getattr(store, "sources_crees", None)
    if not isinstance(brut, list):
        brut = []
        store.sources_crees = brut
    return brut


def rattacher(store, personne: str, service: str, entree: str) -> bool:
    """Rattache une entrée de configuration à une personne ; faux si elle l'était déjà."""
    if service not in SERVICES:
        raise Refus("service")
    liste = _personnes(store).setdefault(personne, {}).setdefault(service, [])
    if entree in liste:
        return False
    liste.append(entree)
    return True


def detacher(store, personne: str, service: str, entree: str) -> bool:
    liste = (_personnes(store).get(personne) or {}).get(service) or []
    if entree not in liste:
        return False
    liste.remove(entree)
    return True


def rattachee_a(store, service: str, entree: str) -> list[str]:
    return [p for p, s in _personnes(store).items() if entree in (s.get(service) or [])]


def _entree(hass: HomeAssistant, entree_id: str):
    return hass.config_entries.async_get_entry(entree_id)


def entrees_personne(hass: HomeAssistant, store, personne: str, service: str) -> list[Any]:
    """Les entrées de configuration de cette personne pour ce service, du mode choisi, qui existent encore."""
    domaine = domaine_actif(store, service)
    sortie = []
    for eid in (_personnes(store).get(personne) or {}).get(service) or []:
        entree = _entree(hass, eid)
        if entree is not None and entree.domain == domaine:
            sortie.append(entree)
    return sortie


def entites_entree(hass: HomeAssistant, entree_id: str, domaine: str) -> list[str]:
    """Les entités (calendar.*, todo.*) d'une entrée de configuration, sans celles désactivées."""
    registre = er.async_get(hass)
    return sorted(e.entity_id for e in er.async_entries_for_config_entry(registre, entree_id)
                  if e.domain == domaine and not e.disabled_by)


def entites_personne(hass: HomeAssistant, store, personne: str, service: str) -> list[str]:
    domaine = SERVICES[service]["domaine"]
    sortie: list[str] = []
    for entree in entrees_personne(hass, store, personne, service):
        for e in entites_entree(hass, entree.entry_id, domaine):
            if e not in sortie:
                sortie.append(e)
    return sortie


def entites_appareil(hass: HomeAssistant, store, pc: dict[str, Any] | None, service: str) -> list[str]:
    """Ce qu'un appareil lit : la source de la maison, puis celles de ses personnes. Sans appareil (page web),
    la maison et tout le monde."""
    sortie: list[str] = []
    maison = reglage(store, service)["maison"]
    if maison:
        sortie.append(maison)
    if pc is not None:
        personnes = store.proprietaires(pc)
    else:
        personnes = list(_personnes(store))
    for p in personnes:
        for e in entites_personne(hass, store, p, service):
            if e not in sortie:
                sortie.append(e)
    return sortie


# --- Relier : créer une source intégrée, ou ouvrir la connexion d'un fournisseur ---------------

def _prenom(hass: HomeAssistant, personne: str) -> str:
    etat = hass.states.get(personne)
    return str(etat.name) if etat is not None and etat.name else personne.split(".")[-1].replace("_", " ").title()


def _en_cours(hass: HomeAssistant) -> dict[str, dict[str, Any]]:
    en_cours = hass.data.setdefault(_EN_COURS, {})
    limite = time.time() - ATTENTE_MAX
    for fid in [f for f, v in en_cours.items() if v["ts"] < limite]:
        en_cours.pop(fid, None)
    return en_cours


def _ids_domaine(hass: HomeAssistant, domaine: str) -> list[str]:
    return [e.entry_id for e in hass.config_entries.async_entries(domaine)]


async def lier(hass: HomeAssistant, store, personne: str, service: str) -> dict[str, Any]:
    """Relie une source à une personne selon le mode choisi.

    Rend {"etat": "fait"} (source créée et rattachée), {"etat": "lien", "url", "flux"} (ouvrir l'adresse et se
    connecter), {"etat": "code", "url", "code", "flux"} (ouvrir l'adresse et taper le code), {"etat":
    "identifiants"} (l'administrateur n'a pas encore posé les identifiants d'application du fournisseur) ou
    {"etat": "echec", "raison"}."""
    if service not in SERVICES:
        raise Refus("service")
    domaine = domaine_actif(store, service)
    if reglage(store, service)["mode"] == "integre":
        return await _creer_locale(hass, store, personne, service, domaine)
    from homeassistant.helpers import config_entry_oauth2_flow

    try:
        implementations = await config_entry_oauth2_flow.async_get_implementations(hass, domaine)
    except Exception:  # noqa: BLE001 - intégration absente ou cassée : même réponse
        implementations = {}
    if not implementations:
        return {"etat": "identifiants", "domaine": domaine}
    avant = _ids_domaine(hass, domaine)
    try:
        resultat = await hass.config_entries.flow.async_init(domaine, context={"source": "user"})
        for _ in range(3):  # choix de l'implémentation quand il y en a plusieurs : la première
            if resultat.get("type") == "form" and resultat.get("step_id") == "pick_implementation":
                resultat = await hass.config_entries.flow.async_configure(
                    resultat["flow_id"], {"implementation": next(iter(implementations))})
    except Exception as err:  # noqa: BLE001
        _LOGGER.warning("Vision : connexion %s impossible à ouvrir (%s)", domaine, err)
        return {"etat": "echec", "raison": "ouverture"}
    reponse = _lire_resultat(resultat)
    if reponse["etat"] in ("lien", "code"):
        _en_cours(hass)[resultat["flow_id"]] = {"personne": personne, "service": service, "domaine": domaine,
                                                 "avant": avant, "ts": time.time()}
    elif reponse["etat"] == "fait":
        _rattacher_nouvelle(store, personne, service, resultat.get("result"), creee=True)
    return reponse


def _lire_resultat(resultat: dict[str, Any]) -> dict[str, Any]:
    genre = str(resultat.get("type") or "")
    if genre == "external":
        return {"etat": "lien", "url": str(resultat.get("url") or ""), "flux": resultat["flow_id"]}
    if genre == "progress":
        champs = resultat.get("description_placeholders") or {}
        if champs.get("url"):
            return {"etat": "code", "url": str(champs.get("url") or ""), "code": str(champs.get("user_code") or ""),
                    "flux": resultat["flow_id"]}
        return {"etat": "en_cours", "flux": resultat["flow_id"]}
    if genre == "create_entry":
        return {"etat": "fait"}
    if genre == "abort":
        return {"etat": "echec", "raison": str(resultat.get("reason") or "")}
    return {"etat": "echec", "raison": genre or "inconnu"}


def _rattacher_nouvelle(store, personne: str, service: str, entree, creee: bool) -> None:
    eid = getattr(entree, "entry_id", None) or (entree if isinstance(entree, str) else None)
    if not eid:
        return
    rattacher(store, personne, service, eid)
    if creee and eid not in _crees(store):
        _crees(store).append(eid)


async def _creer_locale(hass: HomeAssistant, store, personne: str, service: str, domaine: str) -> dict[str, Any]:
    """Mode intégré : une liste ou un agenda local au prénom de la personne (réutilisé s'il existe déjà)."""
    nom = _prenom(hass, personne)
    for entree in hass.config_entries.async_entries(domaine):
        if (entree.title or "").strip().lower() == nom.lower():
            rattacher(store, personne, service, entree.entry_id)
            return {"etat": "fait"}
    try:
        resultat = await hass.config_entries.flow.async_init(domaine, context={"source": "user"})
        if resultat.get("type") == "form":
            resultat = await hass.config_entries.flow.async_configure(resultat["flow_id"], {_CHAMP_NOM[domaine]: nom})
    except Exception as err:  # noqa: BLE001
        _LOGGER.warning("Vision : %s « %s » impossible à créer (%s)", domaine, nom, err)
        return {"etat": "echec", "raison": "creation"}
    if resultat.get("type") != "create_entry":
        return {"etat": "echec", "raison": str(resultat.get("reason") or resultat.get("type") or "")}
    _rattacher_nouvelle(store, personne, service, resultat.get("result"), creee=True)
    return {"etat": "fait"}


def suivre(hass: HomeAssistant, store, flux: str) -> dict[str, Any]:
    """Où en est une connexion ouverte par `lier` : en_cours, fait, ou echec (abandonnée, refusée, ou compte déjà
    relié dans Home Assistant : un administrateur peut alors le rattacher)."""
    en_cours = _en_cours(hass)
    attente = en_cours.get(flux)
    try:
        resultat = hass.config_entries.flow.async_get(flux)
    except Exception:  # noqa: BLE001 - UnknownFlow : la connexion est finie
        resultat = None
    if attente is not None and attente.get("fait"):
        en_cours.pop(flux, None)
        return {"etat": "fait"}
    if resultat is not None:
        return {"etat": "en_cours", "flux": flux}
    if attente is None:
        return {"etat": "inconnu"}
    en_cours.pop(flux, None)
    if _ramasser(hass, store, attente):
        return {"etat": "fait"}
    return {"etat": "echec", "raison": "abandon"}


def _ramasser(hass: HomeAssistant, store, attente: dict[str, Any]) -> bool:
    """Rattache à la personne les entrées apparues depuis l'ouverture de sa connexion et que personne n'a."""
    trouve = False
    for eid in _ids_domaine(hass, attente["domaine"]):
        if eid in attente["avant"] or rattachee_a(store, attente["service"], eid):
            if eid in ((_personnes(store).get(attente["personne"]) or {}).get(attente["service"]) or []):
                trouve = True
            continue
        _rattacher_nouvelle(store, attente["personne"], attente["service"], eid, creee=True)
        trouve = True
    return trouve


def ecouter(hass: HomeAssistant, coord) -> Any:
    """Une entrée créée au bout d'une connexion ouverte par Vision est rattachée tout de suite, même si la page qui
    l'a demandée est fermée. Rend la fonction qui arrête l'écoute."""
    from homeassistant.config_entries import SIGNAL_CONFIG_ENTRY_CHANGED, ConfigEntryChange
    from homeassistant.helpers.dispatcher import async_dispatcher_connect

    @callback
    def _change(changement, entree) -> None:
        if changement != ConfigEntryChange.ADDED:
            return
        en_cours = _en_cours(hass)
        candidats = sorted((v["ts"], fid) for fid, v in en_cours.items()
                           if v["domaine"] == entree.domain and not v.get("fait"))
        if not candidats:
            return
        attente = en_cours[candidats[0][1]]
        attente["fait"] = entree.entry_id  # `suivre` le dira à la page qui attend
        _rattacher_nouvelle(coord.store, attente["personne"], attente["service"], entree, creee=True)
        hass.async_create_task(coord.store.async_save())
        _LOGGER.warning("Vision : %s relié à %s (%s).", entree.title, attente["personne"], attente["service"])

    return async_dispatcher_connect(hass, SIGNAL_CONFIG_ENTRY_CHANGED, _change)


async def delier(hass: HomeAssistant, store, personne: str, service: str, entree_id: str) -> bool:
    """Détache une source d'une personne. Un compte externe que Vision avait relié pour elle, et que plus rien
    n'utilise, est retiré de Home Assistant ; une liste ou un agenda local est gardé (ses données restent)."""
    if not detacher(store, personne, service, entree_id):
        return False
    entree = _entree(hass, entree_id)
    if entree is None or entree_id not in _crees(store):
        return True
    locales = {s["integre"] for s in SERVICES.values()}
    encore = any(entree_id in (s.get(x) or []) for s in _personnes(store).values() for x in SERVICES)
    maison = any(e in entites_entree(hass, entree_id, SERVICES[x]["domaine"])
                 for x in SERVICES for e in [reglage(store, x)["maison"]] if e)
    if entree.domain in locales or encore or maison:
        return True
    _crees(store).remove(entree_id)
    await hass.config_entries.async_remove(entree_id)
    return True


def disponibles(hass: HomeAssistant, store, service: str) -> list[dict[str, str]]:
    """Les entrées du mode choisi qu'aucune personne n'a encore (un administrateur peut les rattacher)."""
    domaine = domaine_actif(store, service)
    return [{"entree": e.entry_id, "nom": e.title or e.entry_id}
            for e in hass.config_entries.async_entries(domaine)
            if not rattachee_a(store, service, e.entry_id)]


def choix_maison(hass: HomeAssistant, service: str) -> list[dict[str, str]]:
    domaine = SERVICES[service]["domaine"]
    return sorted(({"entite": s.entity_id, "nom": str(s.name or s.entity_id)} for s in hass.states.async_all(domaine)),
                  key=lambda x: x["nom"].lower())


async def identifiants_presents(hass: HomeAssistant, domaine: str) -> bool:
    from homeassistant.helpers import config_entry_oauth2_flow

    try:
        return bool(await config_entry_oauth2_flow.async_get_implementations(hass, domaine))
    except Exception:  # noqa: BLE001
        return False


# --- Relevé plus fréquent des services externes ----------------------------------

def entites_externes(hass: HomeAssistant, store) -> list[str]:
    """Les entités lues par Vision qui viennent d'un fournisseur externe (maison comprise)."""
    externes = {d for s in SERVICES.values() for d in s["externes"].values()}
    registre = er.async_get(hass)
    sortie: list[str] = []
    for service in SERVICES:
        for e in entites_appareil(hass, store, None, service):
            fiche = registre.async_get(e)
            if fiche is None or fiche.config_entry_id is None:
                continue
            entree = _entree(hass, fiche.config_entry_id)
            if entree is not None and entree.domain in externes and e not in sortie:
                sortie.append(e)
    return sortie


async def rafraichir(hass: HomeAssistant, store) -> list[str]:
    entites = entites_externes(hass, store)
    if entites:
        try:
            await hass.services.async_call("homeassistant", "update_entity", {"entity_id": entites}, blocking=False)
        except Exception:  # noqa: BLE001 - un fournisseur muet ne fait jamais tomber Vision
            _LOGGER.debug("Vision : relevé des sources externes impossible", exc_info=True)
    return entites


# --- Pour l'API (Réglages › Mes agendas et tâches) --------------------------------

async def etat(hass: HomeAssistant, store, personnes: list[str], admin: bool) -> dict[str, Any]:
    services: dict[str, Any] = {}
    for service, spec in SERVICES.items():
        r = reglage(store, service)
        domaine = domaine_actif(store, service)
        bloc: dict[str, Any] = {
            **r,
            "fournisseurs": list(spec["externes"]),
            "domaine": domaine,
            "identifiants": True if r["mode"] == "integre" else await identifiants_presents(hass, domaine),
            "personnes": {
                p: [{"entree": e.entry_id, "nom": e.title or e.entry_id,
                     "entites": entites_entree(hass, e.entry_id, spec["domaine"])}
                    for e in entrees_personne(hass, store, p, service)]
                for p in personnes
            },
        }
        if admin:
            bloc["choix_maison"] = choix_maison(hass, service)
            bloc["disponibles"] = disponibles(hass, store, service)
        services[service] = bloc
    return {"services": services, "modes": list(MODES)}


# --- API : Réglages › Mes agendas et tâches -----------------------------------------

URL = "/api/pc_parental/sources"


def _coord(hass: HomeAssistant):
    from .const import DOMAIN

    entrees = list(hass.data.get(DOMAIN, {}).values())
    return entrees[0] if entrees else None


class PcParentalSourcesView(HomeAssistantView):
    """Chaque personne relie ses agendas et ses listes de tâches ; un administrateur règle la source de chaque
    service (intégrée ou externe, fournisseur, source de la maison) et relie pour tout le monde.

    GET → {moi, admin, personnes: [{personne, nom}], modes, services: {service: …}}
    POST {action: "regler", service, mode?, fournisseur?, maison?}              (administrateur)
    POST {action: "lier", service, personne?}       → {etat, url?, code?, flux?}
    POST {action: "suivre", flux}                    → {etat}
    POST {action: "delier", service, entree, personne?}
    POST {action: "rattacher", service, entree, personne}                       (administrateur)
    Sans personne, celle du compte connecté. Une personne qui n'est pas administrateur n'agit que pour elle."""

    url = URL
    name = "api:pc_parental:sources"
    requires_auth = True

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    def _qui(self, request: web.Request, coord) -> tuple[str, bool, list[str]]:
        from .canaux import personne_du_compte

        utilisateur = request.get("hass_user")
        admin = bool(utilisateur is not None and utilisateur.is_admin)
        moi = personne_du_compte(self.hass, utilisateur.id if utilisateur is not None else None)
        tous = coord.store.personnes_maison()
        visibles = tous if admin else [p for p in tous if p == moi]
        return moi, admin, visibles

    async def _etat(self, coord, moi: str, admin: bool, visibles: list[str]) -> dict[str, Any]:
        from .canaux import nom_personne

        return {"ok": True, "moi": moi, "admin": admin,
                "personnes": [{"personne": p, "nom": nom_personne(self.hass, p)} for p in visibles],
                **await etat(self.hass, coord.store, visibles, admin)}

    async def get(self, request: web.Request) -> web.Response:
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        moi, admin, visibles = self._qui(request, coord)
        return self.json(await self._etat(coord, moi, admin, visibles))

    async def post(self, request: web.Request) -> web.Response:
        coord = _coord(self.hass)
        if coord is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        try:
            corps = await request.json()
        except ValueError:
            return self.json({"ok": False, "error": "json"}, status_code=400)
        if not isinstance(corps, dict):
            return self.json({"ok": False, "error": "json"}, status_code=400)
        moi, admin, visibles = self._qui(request, coord)
        action = str(corps.get("action") or "")
        service = str(corps.get("service") or "")
        personne = str(corps.get("personne") or moi)
        utilisateur = request.get("hass_user")
        par = str(getattr(utilisateur, "name", "") or "?")
        store = coord.store
        try:
            if action in ("regler", "rattacher") and not admin:
                return self.json({"ok": False, "error": "admin"}, status_code=403)
            if action in ("lier", "delier", "rattacher") and personne not in visibles:
                return self.json({"ok": False, "error": "personne"}, status_code=403)
            if action == "regler":
                regler(store, service, corps.get("mode"), corps.get("fournisseur"), corps.get("maison"))
                _LOGGER.warning("Vision : source « %s » → %s (par %s).", service, reglage(store, service), par)
                await store.async_save()
                coord.async_update_listeners()
                return self.json(await self._etat(coord, moi, admin, visibles))
            if action == "lier":
                reponse = await lier(self.hass, store, personne, service)
                if reponse["etat"] == "fait":
                    _LOGGER.warning("Vision : %s relié pour %s (par %s).", service, personne, par)
                    await store.async_save()
                return self.json({"ok": True, **reponse})
            if action == "suivre":
                reponse = suivre(self.hass, store, str(corps.get("flux") or ""))
                if reponse["etat"] == "fait":
                    await store.async_save()
                return self.json({"ok": True, **reponse})
            if action == "delier":
                if await delier(self.hass, store, personne, service, str(corps.get("entree") or "")):
                    _LOGGER.warning("Vision : %s délié pour %s (par %s).", service, personne, par)
                    await store.async_save()
                return self.json(await self._etat(coord, moi, admin, visibles))
            if action == "rattacher":
                entree = str(corps.get("entree") or "")
                if _entree(self.hass, entree) is None:
                    raise Refus("entree")
                if rattacher(store, personne, service, entree):
                    await store.async_save()
                return self.json(await self._etat(coord, moi, admin, visibles))
        except Refus as err:
            return self.json({"ok": False, "error": str(err)}, status_code=400)
        return self.json({"ok": False, "error": "action"}, status_code=400)

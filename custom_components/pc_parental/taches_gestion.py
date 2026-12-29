"""2.5.12.91 : gérer les tâches depuis Vision (écran « Tâches » des Décideurs, bouton « Tâche faite » des Demandeurs).

Les tâches restent celles de Home Assistant : la liste de la maison (`store.taches_liste`) et, quand la source des tâches
est réglée (sources.py), la liste de chaque personne. Vision n'en garde aucune copie ; il range à côté, par tâche, ce que
la liste ne sait pas dire (`store.taches_options`) :
- `personne` : à qui est donnée une tâche de la liste de la maison (vide : toute la maison) ;
- `libre` : la tâche se coche sans l'accord d'un Décideur (par défaut, un Décideur valide) ;
- `bloque` : les appareils personnels de cette personne restent fermés jusqu'à ce qu'elle soit faite, ou validée.

« Tâche faite » (écran de blocage) coche une tâche libre ; pour les autres, une demande part chez les Décideurs
(`store.taches_attente`), qui répondent comme à une demande de temps (parent.demandes_attente, action « acces »).

Règles du blocage : jamais pour une tâche de toute la maison, ni sur un appareil commun, ni sur l'appareil d'un Décideur ;
l'ouverture par un Décideur passe devant ; une liste illisible ne ferme rien.

Pour les automatisations : l'évènement `pc_parental_tache` (`etat` : ajoutee, a_valider, faite, refusee, supprimee), et les
services `pc_parental.tache_ajouter` et `pc_parental.tache_valider`. Une tâche cochée ailleurs (Google, un script, un
interrupteur) est vue aussi : sa demande en attente tombe, l'appareil se rouvre.
"""
from __future__ import annotations

import hashlib
import logging
import time
import unicodedata
from typing import Any

from homeassistant.components import persistent_notification
from homeassistant.core import Event, HomeAssistant, callback

from . import roles, sources, taches, textes
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

EVENEMENT = f"{DOMAIN}_tache"
# Les quatre tâches courantes, proposées en raccourcis (textes du catalogue serveur).
RACCOURCIS = ("taches.lave_vaisselle", "taches.poubelles", "taches.escalier", "taches.chambre")
# Après un refus, la même tâche ne peut pas être redéclarée faite tout de suite.
REPOS_REFUS_S = 5 * 60


def cle_de(liste: str, ident: str) -> str:
    """Un identifiant court et stable, que l'appareil renvoie sans connaître la liste."""
    return hashlib.sha256(f"{liste}\n{ident}".encode()).hexdigest()[:12]


def _normal(texte: Any) -> str:
    brut = unicodedata.normalize("NFKD", str(texte or "").lower())
    return " ".join("".join(c if c.isalnum() else " " for c in brut if not unicodedata.combining(c)).split())


# ----------------------------------------------------------------------------- Lire


def _listes(hass: HomeAssistant, store) -> dict[str, str]:
    """Toutes les listes gérées : {entité: personne à qui est la liste (vide : la maison)}."""
    sortie: dict[str, str] = {}
    if maison := str(getattr(store, "taches_liste", "") or ""):
        sortie[maison] = ""
    if sources.configure(store, "taches"):
        for personne in list(getattr(store, "sources_personnes", {}) or {}):
            for eid in sources.entites_personne(hass, store, personne, "taches"):
                sortie.setdefault(eid, personne)
    return sortie


def _fiches(hass: HomeAssistant, store, liste: str, titulaire: str) -> dict[str, dict[str, Any]] | None:
    """Les tâches d'une liste par identifiant, faites comprises ; None si la liste est illisible en ce moment."""
    from homeassistant.components.todo import TodoItemStatus

    elements = taches.elements(hass, liste)
    if elements is None:
        return None
    options = (store.taches_options or {}).get(liste) or {}
    sortie = {}
    for e in elements:
        texte = " ".join(str(getattr(e, "summary", "") or "").split())
        if not texte:
            continue
        ident = str(getattr(e, "uid", "") or texte)
        o = options.get(ident) or {}
        personne = titulaire or str(o.get("personne") or "")
        sortie[ident] = {
            "id": cle_de(liste, ident), "liste": liste, "ident": ident, "texte": texte, "personne": personne,
            "valider": not o.get("libre"), "bloquer": bool(o.get("bloque") and personne),
            "ouverte": getattr(e, "status", None) != TodoItemStatus.COMPLETED,
        }
    return sortie


def ouvertes(hass: HomeAssistant, store) -> list[dict[str, Any]]:
    """Toutes les tâches encore à faire, la maison d'abord."""
    return [f for liste, titulaire in _listes(hass, store).items()
            for f in (_fiches(hass, store, liste, titulaire) or {}).values() if f["ouverte"]]


def trouver(hass: HomeAssistant, store, ident: str) -> dict[str, Any] | None:
    return next((f for f in ouvertes(hass, store) if f["id"] == ident), None)


def pour_appareil(hass: HomeAssistant, store, pc: dict[str, Any]) -> list[dict[str, Any]]:
    """Ce que l'écran de blocage de cet appareil propose de déclarer fait : celles qui le ferment d'abord."""
    siens = store.proprietaires(pc)
    vues = [f for f in ouvertes(hass, store) if not f["personne"] or f["personne"] in siens]
    vues.sort(key=lambda f: not f["bloquer"])
    attente = store.taches_attente or {}
    return [{"id": f["id"], "texte": taches.couper(f["texte"]), "attente": f["id"] in attente,
             "valider": f["valider"], "bloque": f["bloquer"]} for f in vues[: taches.MAX_TACHES]]


def _demandeurs(hass: HomeAssistant, store) -> list[dict[str, str]]:
    """Les personnes à qui une tâche peut être donnée : celles qui ont un appareil et ne gèrent pas la maison."""
    vues: dict[str, str] = {}
    for pc in store.pcs.values():
        personne = str(pc.get("person") or "")
        if personne and personne not in vues and not roles.a(store, pc, "gerer") and not store._est_pseudo(personne):
            vues[personne] = _prenom(hass, personne)
    return [{"entite": p, "prenom": n} for p, n in sorted(vues.items(), key=lambda x: x[1].lower())]


def _prenom(hass: HomeAssistant, personne: str) -> str:
    if not personne:
        return ""
    etat = hass.states.get(personne)
    return str(etat.name) if etat is not None and etat.name else personne.split(".")[-1]


def etat(hass: HomeAssistant, store, langue: str | None = None) -> dict[str, Any]:
    """Ce que montre l'écran « Tâches » d'un Décideur (clé `taches` de parent.etat_maison)."""
    liste = ouvertes(hass, store)
    maison = {_normal(f["texte"]) for f in liste if not f["personne"]}
    attente = store.taches_attente or {}
    raccourcis = [textes.t(cle, langue) for cle in RACCOURCIS]
    return {
        "pret": bool(getattr(store, "taches_liste", "") or ""),
        "raccourcis": [{"texte": r, "ouverte": _normal(r) in maison} for r in raccourcis],
        "personnes": _demandeurs(hass, store),
        "liste": [{
            "id": f["id"], "texte": f["texte"], "personne": f["personne"], "prenom": _prenom(hass, f["personne"]),
            "valider": f["valider"], "bloquer": f["bloquer"], "attente": f["id"] in attente,
        } for f in liste],
    }


# ----------------------------------------------------------------------------- Le blocage (store.evaluate)


def bloquante(store, pc: dict[str, Any]) -> str:
    """La tâche qui garde cet appareil fermé, ou "". Lit ce que `synchroniser` a vu : aucun accès aux listes ici."""
    personne = str(pc.get("person") or "")
    texte = (getattr(store, "taches_bloquantes", None) or {}).get(personne, "") if personne else ""
    if not texte or store.partage_tous(pc) or roles.a(store, pc, "gerer"):
        return ""
    return texte


# ----------------------------------------------------------------------------- Suivre les listes


def _evenement(hass: HomeAssistant, etat_: str, f: dict[str, Any], par: str = "", pc: str = "") -> None:
    hass.bus.async_fire(EVENEMENT, {
        "etat": etat_, "id": f["id"], "tache": f["texte"], "personne": f["personne"], "prenom": _prenom(hass, f["personne"]),
        "liste": f["liste"], "valider": f["valider"], "bloquer": f["bloquer"], "par": par, "pc": pc,
    })


def _oublier_attente(hass: HomeAssistant, coord, ident: str) -> dict[str, Any] | None:
    """La demande de validation n'a plus lieu d'être : retirée, avec ses notifications."""
    attente = coord.store.taches_attente.pop(ident, None)
    if attente is not None:
        from . import a_decider

        persistent_notification.async_dismiss(hass, f"{DOMAIN}_tache_{ident}")
        hass.async_create_task(a_decider.effacer(hass, coord, "tache", ident))
    return attente


def synchroniser(hass: HomeAssistant, coord, par: str = "") -> bool:
    """Compare les listes à ce qu'on en savait : évènements, demandes et réglages des tâches finies, blocage.

    Vrai si quelque chose est à enregistrer. Une liste illisible garde ses réglages, et ne ferme aucun appareil."""
    store = coord.store
    change = False
    vues: dict[str, dict[str, dict[str, Any]]] = {}
    bloquantes: dict[str, str] = {}
    for liste, titulaire in _listes(hass, store).items():
        fiches = _fiches(hass, store, liste, titulaire)
        avant = store.taches_vues.get(liste)
        if fiches is None:
            if avant is not None:
                vues[liste] = avant
            continue
        vues[liste] = {i: f for i, f in fiches.items() if f["ouverte"]}
        for i, f in vues[liste].items():
            if f["bloquer"]:
                bloquantes.setdefault(f["personne"], f["texte"])
            if avant is not None and i not in avant:
                _evenement(hass, "ajoutee", f, par)
        for i, f in (avant or {}).items():
            if i not in vues[liste]:
                _evenement(hass, "faite" if i in fiches else "supprimee", f, par)
        options = store.taches_options.get(liste) or {}
        for i in [i for i in options if i not in vues[liste]]:
            options.pop(i)
            change = True
        ids = {f["id"] for f in vues[liste].values()}
        for k in [k for k, a in store.taches_attente.items() if a.get("liste") == liste and k not in ids]:
            _oublier_attente(hass, coord, k)
            change = True
    store.taches_vues = vues
    if bloquantes != store.taches_bloquantes:
        from . import attente

        touchees = set(bloquantes) ^ set(store.taches_bloquantes)
        store.taches_bloquantes = bloquantes
        for pc in store.pcs.values():
            if str(pc.get("person") or "") in touchees:
                attente.reveiller(hass, pc["id"])
    return change


async def appliquer(hass: HomeAssistant, coord, par: str = "") -> None:
    """Après un geste ou un changement de liste : tout est revu, enregistré et montré tout de suite."""
    synchroniser(hass, coord, par)
    await coord.store.async_save()
    coord.async_set_updated_data({p: coord.store.evaluate(x) for p, x in coord.store.pcs.items()})


def ecouter(hass: HomeAssistant, coord):
    """Une liste suivie qui change (tâche dite à la voix, cochée ailleurs…) est relue sans attendre le tour suivant."""

    @callback
    def _concerne(donnees: dict[str, Any]) -> bool:
        return str(donnees.get("entity_id") or "").startswith("todo.")

    async def _change(event: Event) -> None:
        if event.data["entity_id"] in _listes(hass, coord.store):
            await appliquer(hass, coord)

    return hass.bus.async_listen("state_changed", _change, event_filter=_concerne)


# ----------------------------------------------------------------------------- Agir sur les listes


async def _todo(hass: HomeAssistant, service: str, liste: str, **donnees: Any) -> None:
    try:
        await hass.services.async_call("todo", service, {"entity_id": liste, **donnees}, blocking=True)
    except Exception as err:  # noqa: BLE001 - liste absente, fournisseur muet… : dit à qui agit
        _LOGGER.warning("Vision (tâches) : %s sur %s impossible : %s", service, liste, err)
        raise textes.Erreur("taches.liste_muette") from err


def _texte(brut: Any) -> str:
    texte = " ".join(str(brut or "").split())[: taches.MAX_CARACTERES]
    if not texte:
        raise textes.Erreur("taches.texte_manquant")
    return texte


def _destination(hass: HomeAssistant, store, personne: str) -> str:
    """La liste où ranger une tâche : celle de la personne si elle en a une, sinon celle de la maison."""
    if personne and sources.configure(store, "taches"):
        if siennes := sources.entites_personne(hass, store, personne, "taches"):
            return siennes[0]
    maison = str(getattr(store, "taches_liste", "") or "")
    if not maison:
        raise textes.Erreur("taches.pas_de_liste")
    return maison


def _personne(hass: HomeAssistant, store, brut: Any) -> str:
    personne = str(brut or "").strip()
    if personne and personne not in {p["entite"] for p in _demandeurs(hass, store)}:
        raise textes.Erreur("taches.personne_inconnue")
    return personne


def _poser_options(store, liste: str, ident: str, personne: str, valider: bool, bloquer: bool) -> None:
    options: dict[str, Any] = {}
    if personne:
        options["personne"] = personne
        if bloquer:
            options["bloque"] = True
    if not valider:
        options["libre"] = True
    rangees = store.taches_options.setdefault(liste, {})
    if options:
        rangees[ident] = options
    else:
        rangees.pop(ident, None)


async def ajouter(hass: HomeAssistant, coord, texte: Any, personne: Any = "", valider: bool = True, bloquer: bool = False,
                  par: str = "") -> tuple[str, bool]:
    """Ajoute une tâche ; rend son texte, et faux si la même attendait déjà (jamais de doublon)."""
    store = coord.store
    texte, personne = _texte(texte), _personne(hass, store, personne)
    if any(_normal(f["texte"]) == _normal(texte) and f["personne"] == personne for f in ouvertes(hass, store)):
        return texte, False
    liste = _destination(hass, store, personne)
    avant = _fiches(hass, store, liste, "")
    if avant is None:
        raise textes.Erreur("taches.liste_muette")
    await _todo(hass, "add_item", liste, item=texte)
    nouvelle = next((i for i, f in (_fiches(hass, store, liste, "") or {}).items()
                     if i not in avant and _normal(f["texte"]) == _normal(texte)), None)
    if nouvelle is None:
        raise textes.Erreur("taches.liste_muette")
    _poser_options(store, liste, nouvelle, personne, valider, bloquer)
    await appliquer(hass, coord, par)
    return texte, True


def _exiger(hass: HomeAssistant, store, ident: Any) -> dict[str, Any]:
    f = trouver(hass, store, str(ident or ""))
    if f is None:
        raise textes.Erreur("taches.disparue")
    return f


async def modifier(hass: HomeAssistant, coord, ident: Any, corps: dict[str, Any], par: str = "") -> str:
    """Change le texte, la personne ou les deux cases d'une tâche ; ce que `corps` ne dit pas ne bouge pas."""
    store = coord.store
    f = _exiger(hass, store, ident)
    texte = _texte(corps["texte"]) if "texte" in corps else f["texte"]
    personne = _personne(hass, store, corps["personne"]) if "personne" in corps else f["personne"]
    valider = bool(corps.get("valider", f["valider"]))
    bloquer = bool(corps.get("bloquer", f["bloquer"]))
    if personne != f["personne"] and (liste := _destination(hass, store, personne)) != f["liste"]:
        # Une autre liste : la tâche y est ajoutée d'abord ; un échec ne la perd pas.
        await ajouter(hass, coord, texte, personne, valider, bloquer, par)
        await _todo(hass, "remove_item", f["liste"], item=[f["ident"]])
    else:
        if texte != f["texte"]:
            await _todo(hass, "update_item", f["liste"], item=f["ident"], rename=texte)
            if f["ident"] == f["texte"]:  # une liste sans identifiants : le texte en tient lieu
                store.taches_options.get(f["liste"], {}).pop(f["ident"], None)
                f["ident"] = texte
        _poser_options(store, f["liste"], f["ident"], personne, valider, bloquer)
    await appliquer(hass, coord, par)
    return texte


async def cocher(hass: HomeAssistant, coord, ident: Any, par: str = "") -> dict[str, Any]:
    """La tâche est faite : cochée dans sa liste ; ce qui l'attendait tombe avec elle."""
    f = _exiger(hass, coord.store, ident)
    await _todo(hass, "update_item", f["liste"], item=f["ident"], status="completed")
    coord.store.taches_refus.pop(f["id"], None)
    await appliquer(hass, coord, par)
    return f


async def supprimer(hass: HomeAssistant, coord, ident: Any, par: str = "") -> dict[str, Any]:
    f = _exiger(hass, coord.store, ident)
    await _todo(hass, "remove_item", f["liste"], item=[f["ident"]])
    await appliquer(hass, coord, par)
    return f


# ----------------------------------------------------------------------------- « Tâche faite » et sa validation


async def declarer(hass: HomeAssistant, coord, pc: dict[str, Any], ident: Any, langue: str | None = None) -> dict[str, Any]:
    """Le Demandeur dit qu'une tâche est faite : cochée si elle est libre, sinon proposée aux Décideurs."""
    from . import demandes, modules

    store = coord.store
    f = next((x for x in ouvertes(hass, store)
              if x["id"] == str(ident or "") and (not x["personne"] or x["personne"] in store.proprietaires(pc))), None)
    if f is None:
        raise textes.Erreur("taches.disparue")
    qui = demandes.prenom(hass, pc) or str(pc.get("name") or pc["id"])
    if not f["valider"]:
        await cocher(hass, coord, f["id"], qui)
        return {"etat": "faite", "retour": textes.t("taches.cochee", langue, tache=f["texte"])}
    if modules.coupe(store, "demandes"):
        raise textes.Erreur("taches.sans_demandes")
    if f["id"] in store.taches_attente:
        return {"etat": "a_valider", "retour": textes.t("taches.deja_envoyee", langue, tache=f["texte"])}
    reste = store.taches_refus.get(f["id"], 0) + REPOS_REFUS_S - time.time()
    if reste > 0:
        raise textes.Erreur("taches.refusee_repos", minutes=max(1, int((reste + 59) // 60)))
    store.taches_attente[f["id"]] = {"pc": pc["id"], "liste": f["liste"], "texte": f["texte"], "personne": f["personne"],
                                     "ts": time.time()}
    _evenement(hass, "a_valider", f, qui, pc["id"])
    _prevenir(hass, coord, pc, f, qui)
    await appliquer(hass, coord, qui)
    return {"etat": "a_valider", "retour": textes.t("taches.envoyee", langue, tache=f["texte"])}


def _prevenir(hass: HomeAssistant, coord, pc: dict[str, Any], f: dict[str, Any], qui: str) -> None:
    """La demande part chez les Décideurs par les canaux qu'ils ont choisis (canaux.py), comme une demande de temps."""
    from . import a_decider, canaux

    def texte(langue: str) -> str:
        return textes.t("taches.demande", langue, qui=qui, tache=f["texte"])

    ha = textes.ha(hass)
    persistent_notification.async_create(hass, texte(ha) + "\n\n" + textes.ou_decider(ha), title=textes.t("taches.titre", ha),
                                         notification_id=f"{DOMAIN}_tache_{f['id']}")
    hass.async_create_task(a_decider.notifier(hass, coord, "tache", pc["id"], f["id"], texte(ha)))
    for pid in roles.avertis(coord.store, "gerer"):
        if pid == pc["id"] or not canaux.vision_pour(hass, coord.store, pid, "demandes"):
            continue
        langue = textes.pour(hass, coord.store.pcs.get(pid))
        try:
            coord.store.add_message(pid, texte(langue), titre=textes.t("taches.titre", langue))
        except ValueError:
            continue


def en_attente(hass: HomeAssistant, store, langue: str | None = None) -> list[dict[str, Any]]:
    """Les tâches déclarées faites, dites comme les autres demandes (parent.demandes_attente)."""
    from . import demandes

    sortie = []
    for ident, a in (store.taches_attente or {}).items():
        pc = store.pcs.get(a.get("pc"))
        if pc is None:
            continue
        sortie.append({"id": ident, "genre": "tache", "tache": a["texte"], "ts": float(a.get("ts") or 0),
                       "libelle": textes.t("taches.libelle", langue, tache=a["texte"]),
                       "prenom": demandes.prenom(hass, pc) or str(pc.get("name") or ""), "pc": pc["id"]})
    return sortie


async def repondre(hass: HomeAssistant, coord, ident: str, accepter: bool, par: str) -> dict[str, Any] | None:
    """La réponse d'un Décideur, ou d'une automatisation ; None si la demande est déjà réglée."""
    store = coord.store
    a = store.taches_attente.get(ident)
    if a is None:
        return None
    if accepter:
        f = await cocher(hass, coord, ident, par)
    else:
        f = _exiger(hass, store, ident)
        _oublier_attente(hass, coord, ident)
        store.taches_refus = {k: t for k, t in store.taches_refus.items() if t > time.time() - REPOS_REFUS_S}
        store.taches_refus[ident] = time.time()
        _evenement(hass, "refusee", f, par, a["pc"])
        await appliquer(hass, coord, par)
    _dire(hass, coord, a["pc"], textes.Phrase("taches.validee_toi" if accepter else "taches.refusee_toi", qui=par, tache=f["texte"]))
    return f


def _dire(hass: HomeAssistant, coord, pc_id: str, phrase: textes.Phrase) -> None:
    from . import modules

    if modules.coupe(coord.store, "messages") or pc_id not in coord.store.pcs:
        return
    langue = textes.pour(hass, coord.store.pcs[pc_id])
    try:
        coord.store.add_message(pc_id, phrase.en(langue), titre=textes.t("commun.reponse", langue))
    except ValueError:
        pass


async def valider(hass: HomeAssistant, coord, tache: Any, personne: str = "", accepter: bool = True,
                  en_attente_seulement: bool = False, par: str = "") -> list[str]:
    """Le service `tache_valider` : les tâches ouvertes qui portent cet identifiant, ou dont le texte contient ces mots.

    Accepter coche la tâche, déclarée faite ou non (une étiquette NFC, un capteur) ; refuser ne répond qu'à une demande."""
    store = coord.store
    voulu = str(tache or "").strip()
    mots = f" {_normal(voulu)} "
    if not mots.strip():
        raise textes.Erreur("taches.texte_manquant")
    faites = []
    for f in ouvertes(hass, store):
        if f["id"] != voulu and mots not in f" {_normal(f['texte'])} ":
            continue
        if personne and f["personne"] != personne:
            continue
        if f["id"] in store.taches_attente:
            await repondre(hass, coord, f["id"], accepter, par)
        elif accepter and not en_attente_seulement:
            await cocher(hass, coord, f["id"], par)
        else:
            continue
        faites.append(f["texte"])
    return faites


async def geste(hass: HomeAssistant, coord, corps: dict[str, Any], qui: str, langue: str | None = None) -> str:
    """L'action « tache » de l'espace gestion (téléphone, PC) : `op` ajouter, modifier, faite, supprimer."""
    op = str(corps.get("op") or "")
    if op == "ajouter":
        texte, neuve = await ajouter(hass, coord, corps.get("texte"), corps.get("personne"), bool(corps.get("valider", True)),
                                     bool(corps.get("bloquer", False)), qui)
        return textes.t("taches.ajoutee" if neuve else "taches.deja", langue, tache=texte)
    if op == "modifier":
        return textes.t("taches.modifiee", langue, tache=await modifier(hass, coord, corps.get("tache"), corps, qui))
    if op == "faite":
        ident = str(corps.get("tache") or "")
        f = await repondre(hass, coord, ident, True, qui) or await cocher(hass, coord, ident, qui)
        return textes.t("taches.cochee", langue, tache=f["texte"])
    if op == "supprimer":
        f = await supprimer(hass, coord, corps.get("tache"), qui)
        return textes.t("taches.supprimee", langue, tache=f["texte"])
    raise textes.Erreur("commun.geste_inconnu")

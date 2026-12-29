"""2.5.12.91 : gérer les tâches depuis Vision, « Tâche faite », validation par un Décideur ou une automatisation.

Ce qu'on vérifie :
- l'écran « Tâches » (action « tache » de /api/pc_parental/parent) : ajouter sans doublon, modifier, cocher, supprimer ;
  réservé aux appareils qui gèrent ;
- une tâche de la maison donnée à quelqu'un ne se montre que sur ses appareils ;
- « Tâche faite » : une tâche libre est cochée ; les autres partent chez les Décideurs, « oui » coche, « non » remet à
  faire et impose une pause ; une demande n'est jamais envoyée deux fois ;
- une tâche qui bloque ferme les appareils de la personne, jamais ceux d'un Décideur ni un appareil commun ; l'ouverture
  par un Décideur passe devant ; une liste illisible ne ferme rien ; faite, l'appareil se rouvre ;
- les automatisations : évènements et services `tache_ajouter` / `tache_valider` ;
- une tâche cochée ailleurs fait tomber sa demande et ses réglages.

    python -m pytest essai/taches_gestion_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import re
from pathlib import Path
from types import SimpleNamespace

import pytest

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, DOMAIN, PC, _coord, _monter, _relever, _rodage, banc,
)

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

LISTE = "todo.taches_maison"
LOU = "person.demandeur_1"
SAM = "person.demandeur_2"
GERANT = ("pc_gerant", "TEL-GERANT", "e" * 32)


class Liste:
    """Une liste `todo` factice qui répond aux services de Home Assistant (le banc n'a pas local_todo)."""

    def __init__(self, hass, textes_=()):
        from homeassistant.components.todo import TodoItem, TodoItemStatus
        from homeassistant.components.todo.const import DATA_COMPONENT

        self.hass, self.n, self.Item, self.Statut = hass, 0, TodoItem, TodoItemStatus
        self.todo_items = []
        hass.data[DATA_COMPONENT] = SimpleNamespace(get_entity=lambda e: self if e == LISTE else None)
        for t in textes_:
            self._ajouter(t)
        for nom in ("add_item", "update_item", "remove_item"):
            hass.services.async_register("todo", nom, getattr(self, nom))
        self.publier()

    def _ajouter(self, texte):
        self.n += 1
        self.todo_items.append(self.Item(summary=texte, uid=f"u{self.n}", status=self.Statut.NEEDS_ACTION))

    def publier(self):
        ouvertes = [i for i in self.todo_items or [] if i.status == self.Statut.NEEDS_ACTION]
        self.hass.states.async_set(LISTE, str(len(ouvertes)), {"n": self.n})

    async def add_item(self, call):
        self._ajouter(call.data["item"])
        self.publier()

    async def update_item(self, call):
        i = next(x for x in self.todo_items if x.uid == call.data["item"])
        i.summary = call.data.get("rename", i.summary)
        if call.data.get("status") == "completed":
            i.status = self.Statut.COMPLETED
        self.publier()

    async def remove_item(self, call):
        self.todo_items = [x for x in self.todo_items if x.uid not in call.data["item"]]
        self.publier()

    def faites(self):
        return [i.summary for i in self.todo_items if i.status == self.Statut.COMPLETED]


async def _maison(hass, hass_storage, hass_client_no_auth, *textes_):
    """Un PC à Lou (Demandeur), un appareil qui gère, et la liste de la maison."""
    from custom_components.pc_parental import roles

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    hass.states.async_set(LOU, "home", {"friendly_name": "Lou"})
    hass.states.async_set(SAM, "home", {"friendly_name": "Sam"})
    coord = _coord(hass)
    store = coord.store
    liste = Liste(hass, textes_)
    store.taches_liste = LISTE
    store.pcs[PC[0]]["person"] = LOU
    store.pcs[GERANT[0]] = {**store.pcs[PC[0]], "id": GERANT[0], "secret": GERANT[2], "name": GERANT[1], "person": "",
                            "rules": [], "messages": [], "override": None}
    vrai = roles.a
    roles.a = lambda s, pc, f: f in ("gerer", "regles", "approuver") if (pc or {}).get("id") == GERANT[0] else (
        False if f == "gerer" else vrai(s, pc, f))
    await coord.async_refresh()
    evenements = []
    hass.bus.async_listen(f"{DOMAIN}_tache", lambda e: evenements.append((e.data["etat"], e.data["tache"])))
    return client, coord, liste, evenements


@pytest.fixture(autouse=True)
def _roles_rendus():
    if not BANC:
        yield
        return
    from custom_components.pc_parental import roles

    vrai = roles.a
    yield
    roles.a = vrai


async def _gerer(client, _statut=200, _qui=GERANT, **corps):
    rep = await client.post("/api/pc_parental/parent", json={"id": _qui[0], "secret": _qui[2], **corps})
    assert rep.status == _statut, await rep.text()
    return await rep.json()


async def _finir(client, tache, statut=200):
    rep = await client.post("/api/pc_parental/demande", json={"id": PC[0], "secret": PC[2], "tache": tache})
    assert rep.status == statut, await rep.text()
    return await rep.json()


def _une(etat, texte):
    return next(t for t in etat["taches"]["liste"] if t["texte"] == texte)


@banc
async def test_gerer_les_taches(hass, hass_storage, hass_client_no_auth):
    client, coord, liste, evenements = await _maison(hass, hass_storage, hass_client_no_auth, "Sortir le chien")
    etat = await _gerer(client)
    assert etat["taches"]["pret"] and len(etat["taches"]["raccourcis"]) == 4
    assert [p["entite"] for p in etat["taches"]["personnes"]] == [LOU]
    assert _une(etat, "Sortir le chien")["valider"] and not _une(etat, "Sortir le chien")["bloquer"]

    raccourci = etat["taches"]["raccourcis"][1]["texte"]
    etat = await _gerer(client, action="tache", op="ajouter", texte=raccourci)
    assert etat["taches"]["raccourcis"][1]["ouverte"] and raccourci in etat["retour"]
    await _gerer(client, action="tache", op="ajouter", texte=f"  {raccourci.upper()} ")
    assert len(liste.todo_items) == 2  # jamais de doublon

    ident = _une(etat, raccourci)["id"]
    etat = await _gerer(client, action="tache", op="modifier", tache=ident, texte="Sortir le verre", valider=False)
    assert _une(etat, "Sortir le verre")["valider"] is False
    etat = await _gerer(client, action="tache", op="faite", tache=_une(etat, "Sortir le verre")["id"])
    assert liste.faites() == ["Sortir le verre"]
    assert coord.store.taches_options[LISTE] == {}  # les réglages partent avec la tâche
    etat = await _gerer(client, action="tache", op="supprimer", tache=_une(etat, "Sortir le chien")["id"])
    assert etat["taches"]["liste"] == []
    await _gerer(client, 409, action="tache", op="faite", tache=ident)
    await _gerer(client, 409, action="tache", op="ajouter", texte="  ")
    await _gerer(client, 403, PC, action="tache", op="ajouter", texte="Rien")
    assert evenements == [("ajoutee", raccourci), ("faite", "Sortir le verre"), ("supprimee", "Sortir le chien")]


@banc
async def test_tache_donnee_a_une_personne(hass, hass_storage, hass_client_no_auth):
    from custom_components.pc_parental import taches

    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth, "Vider la machine")
    await _gerer(client, action="tache", op="ajouter", texte="Ranger", personne=LOU)
    assert taches.ouvertes(hass, coord.store, coord.store.pcs[PC[0]]) == ["Vider la machine", "Ranger"]
    assert taches.ouvertes(hass, coord.store, coord.store.pcs[GERANT[0]]) == ["Vider la machine"]
    await _gerer(client, 409, action="tache", op="ajouter", texte="Ranger", personne=SAM)  # pas d'appareil à elle


@banc
async def test_tache_faite_libre_ou_validee(hass, hass_storage, hass_client_no_auth):
    client, coord, liste, evenements = await _maison(hass, hass_storage, hass_client_no_auth, "Vider la machine", "Ranger")
    etat = await _gerer(client)
    libre, soumise = _une(etat, "Vider la machine")["id"], _une(etat, "Ranger")["id"]
    await _gerer(client, action="tache", op="modifier", tache=libre, valider=False)

    assert (await _finir(client, libre))["etat"] == "faite"
    assert liste.faites() == ["Vider la machine"]

    assert (await _finir(client, soumise))["etat"] == "a_valider"
    assert (await _finir(client, soumise))["etat"] == "a_valider"
    assert liste.faites() == ["Vider la machine"]
    assert [m["title"] for m in coord.store.pcs[GERANT[0]]["messages"]] == ["Tâche à valider"]  # une seule fois
    etat = await _gerer(client)
    demande = next(d for d in etat["demandes"] if d["genre"] == "tache")
    assert demande["id"] == soumise and demande["prenom"] == "Lou" and _une(etat, "Ranger")["attente"]

    await _gerer(client, action="acces", pc=PC[0], demande=soumise, decision="non")
    assert "Ranger" in coord.store.pcs[PC[0]]["messages"][-1]["text"]
    assert (await _finir(client, soumise, 409))["error"] == "tache"  # refusée à l'instant
    coord.store.taches_refus.clear()
    await _finir(client, soumise)
    await _gerer(client, action="acces", pc=PC[0], demande=soumise, decision="oui")
    assert liste.faites() == ["Vider la machine", "Ranger"] and not coord.store.taches_attente
    assert [e for e, t in evenements if t == "Ranger"] == ["a_valider", "refusee", "a_valider", "faite"]
    await _finir(client, soumise, 409)


@banc
async def test_tache_qui_bloque(hass, hass_storage, hass_client_no_auth):
    from custom_components.pc_parental.const import MODE_OPEN, SOURCE_TACHE

    client, coord, liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    store, pc = coord.store, coord.store.pcs[PC[0]]
    pc["rules"], pc["override"] = [], None
    assert (await _relever(client, PC))["action"] == "none"
    etat = await _gerer(client, action="tache", op="ajouter", texte="Ranger", personne=LOU, bloquer=True)
    ident = _une(etat, "Ranger")["id"]
    releve = await _relever(client, PC)
    assert releve["action"] == "lock" and store.evaluate(pc)["source"] == SOURCE_TACHE
    verrou = releve["ecran_verrou"]
    assert "Ranger" in verrou["motif"] and verrou["reouverture"] == 0
    assert verrou["taches_detail"] == [{"id": ident, "texte": "Ranger", "attente": False, "valider": True, "bloque": True,
                                        "gain": 0, "perte": 0}]
    assert not store.evaluate(store.pcs[GERANT[0]])["locked"]

    pc["partage"] = [store.TOUS]
    assert not store.evaluate(pc)["locked"]
    pc["partage"] = []
    store.set_override(pc, MODE_OPEN, 30)
    assert not store.evaluate(pc)["locked"]
    pc["override"]["questions"] = True
    assert store.evaluate(pc)["locked"]  # pas celle gagnée aux questions
    pc["override"] = None

    gardees, liste.todo_items = liste.todo_items, None
    await coord.async_refresh()
    assert not store.evaluate(pc)["locked"] and store.taches_options[LISTE]  # illisible : ouvert, réglages gardés
    liste.todo_items = gardees
    await coord.async_refresh()
    assert store.evaluate(pc)["locked"]

    await _finir(client, ident)
    assert store.evaluate(pc)["locked"]  # tant qu'un Décideur n'a pas validé
    await _gerer(client, action="acces", pc=PC[0], demande=ident, decision="oui")
    assert (await _relever(client, PC))["action"] == "none"


@banc
async def test_tache_de_la_maison_ne_bloque_jamais(hass, hass_storage, hass_client_no_auth):
    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    etat = await _gerer(client, action="tache", op="ajouter", texte="Ranger", bloquer=True)
    assert _une(etat, "Ranger")["bloquer"] is False and coord.store.taches_bloquantes == {}


@banc
async def test_services_pour_les_automatisations(hass, hass_storage, hass_client_no_auth):
    client, coord, liste, evenements = await _maison(hass, hass_storage, hass_client_no_auth, "Sortir le chien")

    async def appeler(service, **donnees):
        return await hass.services.async_call(DOMAIN, service, donnees, blocking=True, return_response=True)

    assert await appeler("tache_ajouter", tache="Sortir les poubelles", personne=LOU, bloquer=True) == {
        "tache": "Sortir les poubelles", "ajoutee": True}
    assert not (await appeler("tache_ajouter", tache="sortir les poubelles", personne=LOU))["ajoutee"]
    assert await appeler("tache_valider", tache="poubelles", en_attente_seulement=True) == {"taches": []}
    await _finir(client, _une(await _gerer(client), "Sortir les poubelles")["id"])
    assert await appeler("tache_valider", tache="Poubelles", en_attente_seulement=True) == {"taches": ["Sortir les poubelles"]}
    assert liste.faites() == ["Sortir les poubelles"]
    assert await appeler("tache_valider", tache="chien", accepter=False) == {"taches": []}
    assert await appeler("tache_valider", tache="chien") == {"taches": ["Sortir le chien"]}
    assert evenements == [("ajoutee", "Sortir les poubelles"), ("a_valider", "Sortir les poubelles"),
                          ("faite", "Sortir les poubelles"), ("faite", "Sortir le chien")]


@banc
async def test_tache_cochee_ailleurs(hass, hass_storage, hass_client_no_auth):
    client, coord, liste, evenements = await _maison(hass, hass_storage, hass_client_no_auth, "Ranger")
    await _finir(client, _une(await _gerer(client), "Ranger")["id"])
    assert coord.store.taches_attente
    await hass.services.async_call("todo", "update_item", {"entity_id": LISTE, "item": "u1", "status": "completed"},
                                   blocking=True)
    await hass.async_block_till_done()
    assert not coord.store.taches_attente and evenements[-1] == ("faite", "Ranger")
    assert not [d for d in (await _gerer(client))["demandes"] if d["genre"] == "tache"]


@banc
async def test_reglages_gardes_au_redemarrage(hass, hass_storage, hass_client_no_auth):
    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    await _gerer(client, action="tache", op="ajouter", texte="Ranger", personne=LOU, bloquer=True, valider=False)
    from custom_components.pc_parental.store import PcStore

    neuf = PcStore(hass)
    await neuf.async_load()
    assert neuf.taches_options == {LISTE: {"u1": {"personne": LOU, "bloque": True, "libre": True}}}


# ----------------------------------------------------------------------------- minutes (2.5.12.103)


@banc
async def test_minutes_gagnees_et_perdues(hass, hass_storage, hass_client_no_auth):
    """Valider ajoute à l'avance, refuser en retire une seule fois, jamais sous zéro ; historique et message."""
    from custom_components.pc_parental import questions

    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    store = coord.store
    temps = []
    hass.bus.async_listen(f"{DOMAIN}_tache", lambda e: temps.append(e.data["minutes"]) if e.data["etat"] == "temps" else None)
    await _gerer(client, action="tache", op="ajouter", texte="Ranger", personne=LOU, gain=15, perte=5)
    etat = await _gerer(client, action="tache", op="ajouter", texte="Balayer", perte=20)
    ranger, balayer = _une(etat, "Ranger")["id"], _une(etat, "Balayer")["id"]
    assert (_une(etat, "Ranger")["gain"], _une(etat, "Ranger")["effet_perte"]) == (15, 0)  # réserve vide : rien à perdre

    async def repondre(ident, decision):
        store.taches_refus.clear()
        await _finir(client, ident)
        demande = next(d for d in (await _gerer(client))["demandes"] if d["genre"] == "tache")
        await _gerer(client, action="acces", pc=PC[0], demande=ident, decision=decision)
        return demande["gain"], demande["perte"]

    assert await repondre(ranger, "non") == (15, 0)
    assert questions.credit(store, LOU) == 0 and temps == []
    assert await repondre(ranger, "oui") == (15, 0)
    assert questions.credit(store, LOU) == 15
    assert "15 min" in store.pcs[PC[0]]["messages"][-1]["text"]
    # Une tâche de tout le monde compte pour la personne de l'appareil ; jamais plus que la réserve, et une seule fois.
    assert await repondre(balayer, "non") == (0, 15)
    assert questions.credit(store, LOU) == 0
    questions.deposer(store, LOU, "2099-01-01", 10)
    assert await repondre(balayer, "non") == (0, 0)
    assert questions.credit(store, LOU) == 10 and temps == [15, -15]
    etat = await _gerer(client)
    assert [(h["tache"], h["etat"], h["minutes"]) for h in etat["taches"]["historique"]] == [
        ("Balayer", "refusee", 0), ("Balayer", "refusee", -15), ("Ranger", "validee", 15), ("Ranger", "refusee", 0)]
    assert etat["taches"]["personnes"][0]["avance"] == 10


@banc
async def test_minutes_bornees(hass, hass_storage, hass_client_no_auth):
    """Plafond du jour, tâche libre sans minutes, valeurs refusées, modification gardée, module coupé, double réponse."""
    import asyncio

    from custom_components.pc_parental import questions

    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    store = coord.store
    await _gerer(client, 409, action="tache", op="ajouter", texte="Trop", personne=LOU, gain=500)
    await _gerer(client, 409, action="tache", op="ajouter", texte="Moins", personne=LOU, gain=-5)
    etat = await _gerer(client, action="tache", op="ajouter", texte="Libre", personne=LOU, valider=False, gain=15)
    assert _une(etat, "Libre")["gain"] == 0
    await _finir(client, _une(etat, "Libre")["id"])
    assert questions.credit(store, LOU) == 0

    etat = await _gerer(client, action="tache", op="ajouter", texte="Ranger", personne=LOU, gain=100, perte=5)
    ident = _une(etat, "Ranger")["id"]
    etat = await _gerer(client, action="tache", op="modifier", tache=ident, texte="Ranger tout")
    assert (_une(etat, "Ranger tout")["gain"], _une(etat, "Ranger tout")["perte"]) == (100, 5)
    store.modules = {**dict(store.modules or {}), "temps_gagne": False}
    etat = await _gerer(client)
    assert etat["taches"]["temps"] is False and _une(etat, "Ranger tout")["effet_gain"] == 0
    store.modules = {**store.modules, "temps_gagne": True}
    await _finir(client, ident)
    from custom_components.pc_parental import taches_gestion

    faites = await asyncio.gather(*(taches_gestion.repondre(hass, coord, ident, True, "Alix") for _ in range(2)))
    assert len([f for f in faites if f]) == 1
    assert questions.credit(store, LOU) == questions.MAX_DEFAUT  # plafond du jour
    assert store.taches_journal[-1]["minutes"] == questions.MAX_DEFAUT


@banc
async def test_minutes_rouvrent_et_restent_au_redemarrage(hass, hass_storage, hass_client_no_auth):
    """Une avance qui rattrape la fin de la fermeture rouvre tout de suite ; l'historique est enregistré."""
    import time

    from custom_components.pc_parental.const import MODE_LOCKED
    from custom_components.pc_parental.store import PcStore

    client, coord, _liste, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    store, pc = coord.store, coord.store.pcs[PC[0]]
    pc["override"] = {"mode": MODE_LOCKED, "until": time.time() + 10 * 60}
    assert store.evaluate(pc)["locked"]
    appeler = await hass.services.async_call(DOMAIN, "tache_ajouter", {"tache": "Ranger", "personne": LOU, "gain": 15},
                                             blocking=True, return_response=True)
    assert appeler["ajoutee"]
    await hass.services.async_call(DOMAIN, "tache_valider", {"tache": "ranger"}, blocking=True, return_response=True)
    assert not store.evaluate(pc)["locked"]
    assert "Ranger" in pc["messages"][-1]["text"]
    neuf = PcStore(hass)
    await neuf.async_load()
    assert [x["minutes"] for x in neuf.taches_journal] == [15]


# ----------------------------------------------------------------------------- agent et appli


def test_agent_et_appli_gerent_les_taches():
    """Le bouton « Tâche faite » et l'écran « Tâches » sont des deux côtés, avec leurs textes en six langues."""
    racine = Path(__file__).resolve().parent.parent
    agent = (racine / "custom_components/pc_parental/client/ha-parental-agent.ps1").read_text(encoding="utf-8-sig")
    for morceau in ("function Send-Taches", "function TacheFaite", "function VueTaches", "taches_detail"):
        assert morceau in agent, morceau
    appli = racine / "android/src/app/src/main"
    assert ".TachesActivity" in (appli / "AndroidManifest.xml").read_text(encoding="utf-8")
    assert "taches_detail" in (appli / "java/org/soprez/vision/Etat.kt").read_text(encoding="utf-8")
    cles = None
    for dossier in ("values", "values-fr", "values-de", "values-es", "values-it", "values-nl"):
        noms = set(re.findall(r'name="(\w+)"', (appli / f"res/{dossier}/strings_taches.xml").read_text(encoding="utf-8")))
        cles = cles or noms
        assert noms == cles, dossier

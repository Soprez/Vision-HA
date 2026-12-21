"""2.5.12.72 : agenda et tâches, source intégrée ou externe au choix de l'administrateur (sources.py).

Ce qu'on vérifie :
- tant que l'administrateur n'a rien réglé, l'écran de blocage garde la seule liste de la maison (comportement
  2.5.12.42) ; une fois la source réglée, il ajoute les listes des personnes de l'appareil, et seulement les leurs ;
- changer de mode ne perd rien : une liste Google rattachée ne compte qu'en mode externe ;
- l'API : un administrateur règle et rattache ; une personne qui ne l'est pas ne relie que pour elle et ne règle rien ;
- relier en mode externe : sans identifiants d'application, la réponse le dit ; avec, l'adresse de connexion part
  à la page, et l'entrée créée au bout est rattachée à la personne (même page fermée) ;
- relier en mode intégré crée une liste locale au prénom de la personne ;
- délier un compte externe que Vision avait relié le retire de Home Assistant ; une liste locale est gardée ;
- l'agenda de la veille : la maison puis les agendas des personnes de l'appareil ;
- le réglage survit au redémarrage (stockage).

Banc : le même que essai/code_gestion_test.py.
    python -m pytest essai/sources_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import pathlib
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, DOMAIN, PC, _coord, _monter, _relever, _rodage, banc,
)

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401
    from pytest_homeassistant_custom_component.common import MockConfigEntry

racine = pathlib.Path(__file__).resolve().parent.parent
MOI = "person.demandeur_1"
AUTRE_PERSONNE = "person.demandeur_2"


def _todo(hass, listes: dict[str, list[str]]):
    """Des listes de tâches factices (le banc n'a pas les dépendances de local_todo ni de google_tasks)."""
    from homeassistant.components.todo import TodoItem, TodoItemStatus
    from homeassistant.components.todo.const import DATA_COMPONENT

    entites = {eid: SimpleNamespace(todo_items=[TodoItem(summary=t, uid=str(i), status=TodoItemStatus.NEEDS_ACTION)
                                                for i, t in enumerate(textes)])
               for eid, textes in listes.items()}
    hass.data[DATA_COMPONENT] = SimpleNamespace(get_entity=lambda e: entites.get(e))
    for eid, textes in listes.items():
        hass.states.async_set(eid, str(len(textes)))


def _entree(hass, domaine: str, titre: str, entites: list[str]):
    from homeassistant.helpers import entity_registry as er

    entree = MockConfigEntry(domain=domaine, title=titre)
    entree.add_to_hass(hass)
    registre = er.async_get(hass)
    for eid in entites:
        plateforme, objet = eid.split(".")
        registre.async_get_or_create(plateforme, domaine, f"{titre}-{objet}", config_entry=entree,
                                     suggested_object_id=objet)
    return entree


async def _maison(hass, user_id: str | None = None):
    """Deux personnes ; le PC d'essai est à la première."""
    hass.states.async_set(MOI, "home", {"friendly_name": "Alex", **({"user_id": user_id} if user_id else {})})
    hass.states.async_set(AUTRE_PERSONNE, "home", {"friendly_name": "Sam"})
    coord = _coord(hass)
    coord.store.pcs[PC[0]]["person"] = MOI
    return coord


async def _fermer(hass):
    from custom_components.pc_parental.const import MODE_LOCKED

    coord = _coord(hass)
    coord.store.set_override(coord.store.pcs[PC[0]], MODE_LOCKED, 60)
    await coord.async_ecrire()


@banc
async def test_taches_de_la_maison_et_des_personnes_de_l_appareil(hass, hass_storage, hass_client_no_auth, hass_client):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    coord = await _maison(hass)
    alex = _entree(hass, "google_tasks", "alex@example.org", ["todo.alex"])
    sam = _entree(hass, "google_tasks", "sam@example.org", ["todo.sam"])
    _todo(hass, {"todo.taches_maison": ["Vider le lave-vaisselle"], "todo.alex": ["Réviser", "Vider le lave-vaisselle"],
                 "todo.sam": ["Piano"]})
    coord.store.taches_liste = "todo.taches_maison"
    from custom_components.pc_parental import sources

    sources.rattacher(coord.store, MOI, "taches", alex.entry_id)
    sources.rattacher(coord.store, AUTRE_PERSONNE, "taches", sam.entry_id)
    await _fermer(hass)

    # Rien de réglé : la maison seule, comme avant.
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == ["Vider le lave-vaisselle"]

    admin = await hass_client()
    r = await admin.post("/api/pc_parental/sources", json={"action": "regler", "service": "taches", "mode": "externe"})
    assert r.status == 200, await r.text()
    corps = await r.json()
    assert corps["services"]["taches"]["mode"] == "externe"
    assert corps["services"]["taches"]["maison"] == "todo.taches_maison"
    assert corps["services"]["taches"]["personnes"][MOI][0]["entites"] == ["todo.alex"]
    # La maison d'abord, puis la liste d'Alex, sans doublon ni la liste de Sam.
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == ["Vider le lave-vaisselle", "Réviser"]

    # Mode intégré : la liste Google attend, elle ne compte plus.
    await admin.post("/api/pc_parental/sources", json={"action": "regler", "service": "taches", "mode": "integre"})
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == ["Vider le lave-vaisselle"]
    assert coord.store.sources_personnes[MOI]["taches"] == [alex.entry_id]

    # Une maison qui n'est pas une liste de tâches est refusée.
    r = await admin.post("/api/pc_parental/sources", json={"action": "regler", "service": "taches", "maison": "light.x"})
    assert r.status == 400


@banc
async def test_api_une_personne_ne_relie_que_pour_elle(hass, hass_storage, hass_client, hass_read_only_user,
                                                       hass_read_only_access_token):
    await _monter(hass, hass_storage)
    await _maison(hass, user_id=hass_read_only_user.id)
    client = await hass_client(hass_read_only_access_token)

    r = await client.get("/api/pc_parental/sources")
    corps = await r.json()
    assert corps["admin"] is False and corps["moi"] == MOI
    assert [p["personne"] for p in corps["personnes"]] == [MOI]
    assert "choix_maison" not in corps["services"]["agenda"]

    r = await client.post("/api/pc_parental/sources", json={"action": "regler", "service": "agenda", "mode": "externe"})
    assert r.status == 403
    r = await client.post("/api/pc_parental/sources",
                          json={"action": "lier", "service": "taches", "personne": AUTRE_PERSONNE})
    assert r.status == 403


@banc
async def test_relier_un_compte_externe(hass, hass_storage, hass_client):
    await _monter(hass, hass_storage)
    coord = await _maison(hass)
    admin = await hass_client()
    await admin.post("/api/pc_parental/sources", json={"action": "regler", "service": "taches", "mode": "externe"})
    from custom_components.pc_parental import sources

    # Sans identifiants d'application : la réponse le dit, rien n'est ouvert.
    with patch("homeassistant.helpers.config_entry_oauth2_flow.async_get_implementations", AsyncMock(return_value={})):
        r = await admin.post("/api/pc_parental/sources", json={"action": "lier", "service": "taches", "personne": MOI})
    assert (await r.json())["etat"] == "identifiants"

    ouvert = {"type": "external", "flow_id": "flux-1", "url": "https://accounts.example.org/o/oauth2/auth?x=1"}
    with patch("homeassistant.helpers.config_entry_oauth2_flow.async_get_implementations",
               AsyncMock(return_value={"google_tasks": object()})), \
            patch.object(hass.config_entries.flow, "async_init", AsyncMock(return_value=ouvert)) as init:
        r = await admin.post("/api/pc_parental/sources", json={"action": "lier", "service": "taches", "personne": MOI})
    corps = await r.json()
    assert corps["etat"] == "lien" and corps["url"].startswith("https://accounts.example.org/") and corps["flux"] == "flux-1"
    assert init.await_args.args[0] == "google_tasks"

    # La connexion finit (page fermée ou non) : l'entrée créée est rattachée à la personne.
    from homeassistant.config_entries import SIGNAL_CONFIG_ENTRY_CHANGED, ConfigEntryChange
    from homeassistant.helpers.dispatcher import async_dispatcher_send

    nouvelle = _entree(hass, "google_tasks", "alex@example.org", ["todo.alex"])
    async_dispatcher_send(hass, SIGNAL_CONFIG_ENTRY_CHANGED, ConfigEntryChange.ADDED, nouvelle)
    await hass.async_block_till_done()
    assert coord.store.sources_personnes[MOI]["taches"] == [nouvelle.entry_id]
    r = await admin.post("/api/pc_parental/sources", json={"action": "suivre", "flux": "flux-1"})
    assert (await r.json())["etat"] == "fait"
    assert sources.entites_appareil(hass, coord.store, coord.store.pcs[PC[0]], "taches") == ["todo.alex"]

    # Délier : Vision l'avait relié et plus rien ne s'en sert, l'entrée part de Home Assistant.
    with patch.object(hass.config_entries, "async_remove", AsyncMock()) as retirer:
        r = await admin.post("/api/pc_parental/sources",
                             json={"action": "delier", "service": "taches", "personne": MOI, "entree": nouvelle.entry_id})
    assert r.status == 200
    retirer.assert_awaited_once_with(nouvelle.entry_id)
    assert coord.store.sources_personnes[MOI]["taches"] == []


@banc
async def test_relier_en_mode_integre_cree_une_liste_locale(hass, hass_storage, hass_client):
    await _monter(hass, hass_storage)
    coord = await _maison(hass)
    admin = await hass_client()
    locale = MockConfigEntry(domain="local_todo", title="Alex")
    formulaire = {"type": "form", "flow_id": "flux-2", "step_id": "user"}

    async def configurer(flux, saisie):
        assert flux == "flux-2" and saisie == {"todo_list_name": "Alex"}
        locale.add_to_hass(hass)
        return {"type": "create_entry", "flow_id": flux, "result": locale}

    with patch.object(hass.config_entries.flow, "async_init", AsyncMock(return_value=formulaire)), \
            patch.object(hass.config_entries.flow, "async_configure", side_effect=configurer):
        r = await admin.post("/api/pc_parental/sources", json={"action": "lier", "service": "taches", "personne": MOI})
    assert (await r.json())["etat"] == "fait"
    assert coord.store.sources_personnes[MOI]["taches"] == [locale.entry_id]

    # Délier une liste locale la garde (ses tâches restent).
    with patch.object(hass.config_entries, "async_remove", AsyncMock()) as retirer:
        await admin.post("/api/pc_parental/sources",
                         json={"action": "delier", "service": "taches", "personne": MOI, "entree": locale.entry_id})
    retirer.assert_not_awaited()


@banc
async def test_agenda_de_l_appareil_et_stockage(hass, hass_storage, hass_client):
    entree_vision = await _monter(hass, hass_storage)
    coord = await _maison(hass)
    from custom_components.pc_parental import sources

    alex = _entree(hass, "google", "alex@example.org", ["calendar.alex"])
    sam = _entree(hass, "google", "sam@example.org", ["calendar.sam"])
    hass.states.async_set("calendar.maison", "off")
    sources.regler(coord.store, "agenda", "externe", "google", "calendar.maison")
    sources.rattacher(coord.store, MOI, "agenda", alex.entry_id)
    sources.rattacher(coord.store, AUTRE_PERSONNE, "agenda", sam.entry_id)
    pc = coord.store.pcs[PC[0]]
    assert sources.entites_appareil(hass, coord.store, pc, "agenda") == ["calendar.maison", "calendar.alex"]
    assert sources.entites_externes(hass, coord.store) == ["calendar.alex", "calendar.sam"]

    await coord.store.async_save()
    await hass.config_entries.async_reload(entree_vision.entry_id)
    await hass.async_block_till_done()
    store = _coord(hass).store
    assert sources.reglage(store, "agenda") == {"mode": "externe", "fournisseur": "google", "maison": "calendar.maison"}
    assert store.sources_personnes[AUTRE_PERSONNE]["agenda"] == [sam.entry_id]

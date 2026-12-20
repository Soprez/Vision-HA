"""2.5.12.42 / agent 1.101.0 / appli 1.98.0 : les tâches de la maison sur l'écran de blocage (« À faire »).

Ce qu'on vérifie :
- sans liste réglée, le bloc `ecran_verrou` porte `taches: []` ;
- `pc_parental.taches_regler` choisit une liste `todo` ; le relevé d'un PC fermé porte alors ses tâches encore à
  faire, dans l'ordre, sans les tâches faites ; une liste vide retire l'affichage ; une entité qui n'est pas une liste
  de tâches est refusée ;
- le réglage survit au redémarrage (stockage) ;
- l'agent : le bloc « À faire » existe sur les deux écrans et le texte est dans les 6 langues.

Banc : le même que essai/code_gestion_test.py.
    python -m pytest essai/taches_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import json
import pathlib

import pytest

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, DOMAIN, PC, _coord, _monter, _relever, _rodage, banc,
)

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

racine = pathlib.Path(__file__).resolve().parent.parent
CLIENT = racine / "custom_components" / "pc_parental" / "client"
AGENT = (CLIENT / "ha-parental-agent.ps1").read_text(encoding="utf-8-sig")
ANDROID = racine / "android" / "src" / "app" / "src" / "main"


async def _fermer(hass):
    from custom_components.pc_parental.const import MODE_LOCKED

    coord = _coord(hass)
    coord.store.set_override(coord.store.pcs[PC[0]], MODE_LOCKED, 60)
    await coord.async_ecrire()


async def _liste_locale(hass):
    """Une liste de tâches « Tâches maison » avec trois tâches, dont une faite (entité factice : le banc n'a pas
    les dépendances de local_todo)."""
    from types import SimpleNamespace

    from homeassistant.components.todo import TodoItem, TodoItemStatus
    from homeassistant.components.todo.const import DATA_COMPONENT

    eid = "todo.taches_maison"
    elements = [TodoItem(summary="Vider le lave-vaisselle", uid="1", status=TodoItemStatus.NEEDS_ACTION),
                TodoItem(summary="Sortir la poubelle", uid="2", status=TodoItemStatus.COMPLETED),
                TodoItem(summary="  Ranger   sa chambre ", uid="3", status=TodoItemStatus.NEEDS_ACTION)]
    entite = SimpleNamespace(todo_items=elements)
    hass.data[DATA_COMPONENT] = SimpleNamespace(get_entity=lambda e: entite if e == eid else None)
    hass.states.async_set(eid, "2")
    return eid


@banc
async def test_taches_sur_l_ecran_de_blocage(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    eid = await _liste_locale(hass)
    await _fermer(hass)
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == []

    rep = await hass.services.async_call(DOMAIN, "taches_regler", {"liste": eid}, blocking=True, return_response=True)
    assert rep == {"liste": eid, "taches": ["Vider le lave-vaisselle", "Ranger sa chambre"]}
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == ["Vider le lave-vaisselle", "Ranger sa chambre"]
    assert hass_storage  # le réglage part au stockage
    assert _coord(hass).store.taches_liste == eid

    await hass.services.async_call(DOMAIN, "taches_regler", {"liste": ""}, blocking=True)
    assert (await _relever(client, PC))["ecran_verrou"]["taches"] == []


@banc
async def test_liste_refusee(hass, hass_storage, hass_client_no_auth):
    from homeassistant.exceptions import HomeAssistantError

    await _monter(hass, hass_storage)
    hass.states.async_set("sensor.pas_une_liste", "1")
    with pytest.raises(HomeAssistantError):
        await hass.services.async_call(DOMAIN, "taches_regler", {"liste": "sensor.pas_une_liste"}, blocking=True)
    with pytest.raises(HomeAssistantError):
        await hass.services.async_call(DOMAIN, "taches_regler", {"liste": "todo.inconnue"}, blocking=True)


def test_ouvertes_coupe_et_limite():
    from types import SimpleNamespace

    from custom_components.pc_parental import taches

    assert taches.ouvertes(None, SimpleNamespace(taches_liste="")) == []
    with pytest.raises(ValueError):
        taches.regler(SimpleNamespace(), "sensor.x")


# ----------------------------------------------------------------------------- agent et appli


def test_agent_affiche_a_faire():
    assert "taches = @(@(Get-PropOrDefault $e 'taches' @())" in AGENT
    assert AGENT.count('x:Name="CarteTaches"') == 2 and AGENT.count('x:Name="TachesListe"') == 2
    assert "'protege', 'taches')" in AGENT
    for lg in ("fr", "en", "de", "es", "it", "nl"):
        assert json.loads((CLIENT / "langues" / f"{lg}.json").read_text(encoding="utf-8"))["verrou_ecran.taches"]


def test_appli_affiche_a_faire():
    etat = (ANDROID / "java" / "org" / "soprez" / "vision" / "Etat.kt").read_text(encoding="utf-8")
    assert 'optJSONArray("taches")' in etat
    for dossier in ("values", "values-fr", "values-de", "values-es", "values-it", "values-nl"):
        assert 'name="verrou_taches"' in (ANDROID / "res" / dossier / "strings_lot6.xml").read_text(encoding="utf-8")


def test_ecran_de_blocage_sans_code():
    """1.101.0 (demande du 20/12/2026) : plus de code de gestion sur l'écran de blocage du PC ; la demande de temps reste."""
    assert 'x:Name="CarteOuvrir" Visibility="Collapsed"' in AGENT
    debut = AGENT.index("function OuvrirCode {")
    assert AGENT[debut:debut + 200].splitlines()[2].strip() == "return"
    # 1.102.0 : la demande s'ouvre par-dessus l'écran, depuis le bouton « Demander du temps ».
    assert 'x:Name="CarteDemande"' in AGENT and "$f.FindName('Envoyer')" in AGENT
    assert "$f.FindName('BoutonDemander').Add_Click(" in AGENT

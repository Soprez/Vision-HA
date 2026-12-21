"""Plages et vacances (2.5.12.61) : une plage vaut toujours, hors vacances, ou pendant les vacances seulement.

    python -m pytest essai/vacances_plages_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from datetime import datetime

from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)
from pytest_homeassistant_custom_component.common import MockConfigEntry

from custom_components.pc_parental import planner

# Un lundi, 10 h : en plein dans une plage de semaine 07h-18h.
LUNDI_10H = datetime(2026, 12, 21, 10, 0)


def _plage(rid: int, nom: str, periode: str | None, portee: str = "etiquettes") -> dict:
    regle = {"id": rid, "name": nom, "start": 7 * 3600, "end": 18 * 3600, "weekdays": [True] * 5 + [False] * 2,
             "portee": portee, "etiquettes": ["Jeux"] if portee == "etiquettes" else []}
    if periode is not None:
        regle["periode"] = periode
    return regle


def test_periode_par_defaut_toujours():
    assert planner.normalise_rule(_plage(1, "A", None))["periode"] == planner.PERIODE_TOUJOURS
    assert planner.normalise_rule(_plage(1, "A", "n'importe quoi"))["periode"] == planner.PERIODE_TOUJOURS


def test_selon_periode():
    regles = [_plage(1, "Toujours", "toujours"), _plage(2, "Ecole", "hors_vacances"), _plage(3, "Matin", "vacances")]
    assert [r["id"] for r in planner.selon_periode(regles, False)] == [1, 2]
    assert [r["id"] for r in planner.selon_periode(regles, True)] == [1, 3]


def test_verrou_session_suit_la_periode():
    nuit = [_plage(1, "Semaine", "hors_vacances", portee="session")]
    assert planner.is_locked(planner.selon_periode(nuit, False), LUNDI_10H)
    assert not planner.is_locked(planner.selon_periode(nuit, True), LUNDI_10H)


async def _installer(hass, hass_storage):
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "TEL-LOU", ENFANT["secret"], person="person.lou", platform="android", type="telephone",
                         apps_vues={"com.roblox.client": {"libelle": "Roblox"}},
                         rules=[_plage(1, "Ecole", "hors_vacances")]),
        }}}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    hass.states.async_set("calendar.vacances_lou", "off", {"friendly_name": "Vacances Lou"})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    coord = hass.data[DOMAIN][entree.entry_id]
    coord.store.definir_etiquettes("apps", "com.roblox.client", ["Jeux"])
    await hass.async_block_till_done()
    return hass.data[DOMAIN][entree.entry_id]


async def test_vacances_taisent_la_plage(hass, hass_storage):
    coord = await _installer(hass, hass_storage)
    pc = coord.store.pcs["e1"]
    # Sans calendrier, personne n'est en vacances : la plage « hors vacances » vaut.
    assert [r["id"] for r in coord.store.regles_pour(pc)] == [1]
    rep = await hass.services.async_call(DOMAIN, "vacances_regler",
                                         {"personne": "person.lou", "calendrier": "calendar.vacances_lou"},
                                         blocking=True, return_response=True)
    assert rep["calendrier"] == "calendar.vacances_lou" and rep["en_vacances"] is False
    assert [r["id"] for r in coord.store.regles_pour(pc)] == [1]
    # Le calendrier passe en vacances : la plage se tait.
    hass.states.async_set("calendar.vacances_lou", "on", {"friendly_name": "Vacances Lou"})
    coord.store.maj_vacances(lambda e: (st.state if (st := hass.states.get(e)) else None))
    assert coord.store.en_vacances(pc) is True
    assert coord.store.regles_pour(pc) == []
    # Le réglage est gardé.
    assert coord.store.calendrier_vacances("person.lou") == "calendar.vacances_lou"
    # Calendrier retiré : la plage revient.
    await hass.services.async_call(DOMAIN, "vacances_regler", {"personne": "person.lou", "calendrier": ""}, blocking=True)
    assert [r["id"] for r in coord.store.regles_pour(pc)] == [1]


async def test_periode_par_le_service_et_le_select(hass, hass_storage):
    coord = await _installer(hass, hass_storage)
    await hass.services.async_call(DOMAIN, "update_schedule", {"pc": "TEL-LOU", "id": 1, "periode": "vacances"}, blocking=True)
    await hass.async_block_till_done()
    # update_schedule est structurel : Vision se recharge, on relit le coordinateur.
    coord = next(iter(hass.data[DOMAIN].values()))
    assert coord.store.rule("e1", 1)["periode"] == "vacances"
    etats = [s for s in hass.states.async_all("select") if s.attributes.get("options") == planner.PERIODES]
    assert len(etats) == 1 and etats[0].state == "vacances"
    await hass.services.async_call("select", "select_option", {"entity_id": etats[0].entity_id, "option": "toujours"}, blocking=True)
    await hass.async_block_till_done()
    coord = next(iter(hass.data[DOMAIN].values()))
    assert coord.store.rule("e1", 1)["periode"] == "toujours"

"""Tour régulier et relevés (2.5.12.92) : les relevés des appareils ne doivent ni retarder les vacances et l'avance
gagnée aux questions, ni empêcher le tour régulier.

    python -m pytest essai/tour_garanti_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from datetime import timedelta

from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)
from homeassistant.util import dt as dt_util
from pytest_homeassistant_custom_component.common import MockConfigEntry, async_fire_time_changed

URL = "/api/pc_parental/poll"
AUTH = {"id": "e1", "secret": ENFANT["secret"]}


async def _installer(hass, hass_storage, regles: list[dict]):
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True,
        "vacances_calendriers": {"person.lou": "calendar.vacances_lou"}, "pcs": {
            "e1": _fiche("e1", "PC-LOU", ENFANT["secret"], person="person.lou", platform="windows", type="pc",
                         rules=regles),
        }}}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    return hass.data[DOMAIN][entree.entry_id]


def _nuit(commencee_depuis_s: int) -> dict:
    m = dt_util.now()
    debut = (m.hour * 3600 + m.minute * 60 + m.second - commencee_depuis_s) % 86400
    return {"id": 1, "name": "Nuit", "start": debut, "end": (debut + 8 * 3600) % 86400, "weekdays": [True] * 7,
            "portee": "session", "periode": "vacances", "fixe": True, "report_max": 90}


async def test_le_releve_applique_le_temps_gagne_au_debut_de_la_nuit(hass, hass_storage, hass_client):
    """5 minutes gagnées : le premier relevé après le début de la nuit reste ouvert, sans attendre le tour."""
    from custom_components.pc_parental import questions as qz

    coord = await _installer(hass, hass_storage, [_nuit(20)])
    qz.regler(coord.store, "person.lou", "3e", "par_bonne", minutes=1, plafond=240)
    # Le calendrier se charge après Vision (redémarrage) : le relevé doit quand même connaître les vacances.
    hass.states.async_set("calendar.vacances_lou", "on", {})
    client = await hass_client()
    d = await (await client.post(URL, json=AUTH)).json()
    assert d["action"] == "lock"  # rien de gagné : la nuit ferme
    qz.poser_avance(coord.store, "person.lou", 5)
    d = await (await client.post(URL, json=AUTH)).json()
    assert d["action"] == "none"
    reste = coord.store.pcs["e1"]["override"]["until"] - dt_util.utcnow().timestamp()
    assert 4 * 60 < reste <= 5 * 60  # minuit + 5, pas l'heure du relevé + 5
    assert qz.credit(coord.store, "person.lou") == 0


async def test_le_tour_a_lieu_malgre_les_releves(hass, hass_storage):
    """Des relevés plus rapprochés que le tour le repoussaient sans fin."""
    coord = await _installer(hass, hass_storage, [_nuit(3600)])
    assert not coord.data["e1"]["locked"]
    hass.states.async_set("calendar.vacances_lou", "on", {})
    depart = dt_util.utcnow()
    for i in range(1, 6):
        coord.async_set_updated_data(dict(coord.data))
        coord._async_unsub_refresh()  # le tour de Home Assistant, sans cesse repoussé par les relevés, ne vient jamais
        async_fire_time_changed(hass, depart + timedelta(seconds=10 * i))
        await hass.async_block_till_done()
    assert coord.data["e1"]["locked"]

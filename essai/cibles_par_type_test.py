"""2.5.12.35 : verrouiller, ouvrir ou rendre au planning les appareils d'une personne, par type.

Une automatisation dit « les PC de Lou » sans écrire la liste de ses appareils : `lock`, `unlock` et
`reset` prennent `personne` et `types` à la place de `pc`. Les appareils qu'on lui partage ne sont
pas visés. Le capteur d'état de chaque appareil donne son type (`type_appareil`).

    python -m pytest essai/cibles_par_type_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import pytest
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import label_registry as lr
from pytest_homeassistant_custom_component.common import MockConfigEntry

from deverrouillage_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)


async def _monter(hass, hass_storage):
    pcs = {
        "a1": _fiche("a1", "PC-LOU", "a" * 32, person="person.lou", type="pc"),
        "a2": _fiche("a2", "TEL-LOU", "b" * 32, person="person.lou", type="telephone", platform="android"),
        "a3": _fiche("a3", "TELE-LOU", "c" * 32, person="person.lou", type="tv", platform="android"),
        "a4": _fiche("a4", "PC-NOA", "d" * 32, person="person.noa", type="pc"),
        "a5": _fiche("a5", "TELE-SALON", "e" * 32, type="tv", platform="android", partage=["*"]),
    }
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN,
                            "data": {"enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": pcs}}
    for p in ("lou", "noa"):
        hass.states.async_set(f"person.{p}", "home", {"friendly_name": p.capitalize()})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    return next(iter(hass.data[DOMAIN].values()))


def _modes(coord) -> dict[str, str | None]:
    return {pc["name"]: (pc.get("override") or {}).get("mode") for pc in coord.store.pcs.values()}


async def test_verrouiller_les_pc_d_une_personne(hass, hass_storage):
    coord = await _monter(hass, hass_storage)
    await hass.services.async_call(DOMAIN, "lock", {"personne": "person.lou", "types": ["pc"], "minutes": 60},
                                   blocking=True)
    modes = _modes(coord)
    verrou = modes["PC-LOU"]
    assert verrou is not None
    assert modes["TEL-LOU"] is None and modes["TELE-LOU"] is None
    assert modes["PC-NOA"] is None and modes["TELE-SALON"] is None

    # Ouvrir sans type : tous les siens, mais jamais l'appareil partagé.
    await hass.services.async_call(DOMAIN, "unlock", {"personne": "Lou", "minutes": 30}, blocking=True)
    modes = _modes(coord)
    assert modes["PC-LOU"] == modes["TEL-LOU"] == modes["TELE-LOU"] not in (None, verrou)
    assert modes["TELE-SALON"] is None

    await hass.services.async_call(DOMAIN, "reset", {"personne": "person.lou", "types": ["pc", "tv"]}, blocking=True)
    modes = _modes(coord)
    assert modes["PC-LOU"] is None and modes["TELE-LOU"] is None and modes["TEL-LOU"] is not None


async def test_appareil_nomme_toujours_possible(hass, hass_storage):
    coord = await _monter(hass, hass_storage)
    await hass.services.async_call(DOMAIN, "lock", {"pc": "PC-NOA"}, blocking=True)
    assert _modes(coord)["PC-NOA"] is not None
    # Un appareil nommé qui n'est pas du type demandé : rien ne change.
    await hass.services.async_call(DOMAIN, "lock", {"pc": "TEL-LOU", "types": ["pc"]}, blocking=True)
    assert _modes(coord)["TEL-LOU"] is None


async def test_ni_appareil_ni_personne_refuse(hass, hass_storage):
    await _monter(hass, hass_storage)
    with pytest.raises(Exception):
        await hass.services.async_call(DOMAIN, "lock", {"minutes": 10}, blocking=True)
    with pytest.raises(Exception):
        await hass.services.async_call(DOMAIN, "lock", {"personne": "person.lou", "types": ["frigo"]}, blocking=True)
    with pytest.raises(HomeAssistantError):
        await hass.services.async_call(DOMAIN, "reset", {"personne": "person.inconnue"}, blocking=True)


async def test_fermer_une_categorie_sur_un_type(hass, hass_storage):
    coord = await _monter(hass, hass_storage)
    lr.async_get(hass).async_create("Jeux")  # une étiquette créée recharge l'intégration
    await hass.async_block_till_done()
    coord = next(iter(hass.data[DOMAIN].values()))
    await hass.services.async_call(DOMAIN, "fermer_categorie", {"personne": "person.lou", "categorie": ["Jeux"],
                                                                "types": ["pc"], "source": "vacances"}, blocking=True)
    pcs = {pc["name"]: pc for pc in coord.store.pcs.values()}
    assert coord.store.fermeture_de(pcs["PC-LOU"], ["Jeux"]) is not None
    assert coord.store.fermeture_de(pcs["TEL-LOU"], ["Jeux"]) is None
    assert coord.store.fermetures_de("person.lou")[0]["types"] == ["pc"]


async def test_le_capteur_d_etat_donne_le_type(hass, hass_storage):
    await _monter(hass, hass_storage)
    types = {s.attributes.get("friendly_name"): s.attributes.get("type_appareil")
             for s in hass.states.async_all("sensor") if "type_appareil" in s.attributes}
    assert sorted(types.values()) == ["pc", "pc", "telephone", "tv", "tv"]

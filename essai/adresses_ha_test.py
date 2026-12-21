"""Adresses de Home Assistant envoyées à l'agent (2.5.12.62).

L'agent PC ne connaissait que l'adresse de son installation : un portable installé à la maison ne joignait plus
rien en voyage. Le relevé lui donne maintenant les adresses que connaît Home Assistant (externe, interne, IP
locale), sans doublon ni « / » final ; l'agent bascule sur l'une d'elles quand la sienne ne répond plus.
"""

from __future__ import annotations

from modules_test import PC, _monter, _releve  # noqa: F401
from deverrouillage_test import (  # noqa: F401  (fixtures du banc)
    _integrations, expected_lingering_tasks, expected_lingering_timers,
)


async def test_adresses_dans_le_releve(hass, hass_storage, hass_client):
    await hass.config.async_update(external_url="https://maison.example.org:8443/",
                                   internal_url="http://10.1.1.20:8123")
    await _monter(hass, hass_storage)
    r = await _releve(await hass_client(), PC)
    assert r["adresses"][:2] == ["https://maison.example.org:8443", "http://10.1.1.20:8123"]
    assert len(r["adresses"]) == len(set(r["adresses"]))
    assert all(not a.endswith("/") for a in r["adresses"])


async def test_adresses_sans_configuration(hass, hass_storage, hass_client):
    from custom_components.pc_parental.http import adresses_ha

    await hass.config.async_update(external_url=None, internal_url=None)
    adresses = adresses_ha(hass)
    assert isinstance(adresses, list)
    assert all(a.startswith("http") and not a.endswith("/") for a in adresses)

"""1.93.05 (l'auteur, retours 36 et 39) : les options de la veille d'un appareil (le coin du logo), réglées depuis Home Assistant.

    python -m pytest essai/veille_options_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import pathlib

import pytest
import voluptuous as vol
from homeassistant.core import Context
from homeassistant.exceptions import Unauthorized

from son_test import ENFANT, ENFANT2, DOMAIN, _monter, _releve  # noqa: F401  (banc)
from deverrouillage_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

JS = pathlib.Path(__file__).parent.parent / "custom_components" / "pc_parental" / "frontend" / "vision-veille-coeur.js"


async def _regler(hass, contexte=None, **donnees):
    return await hass.services.async_call(DOMAIN, "veille_regler", {"pc": "TEL-A", **donnees}, blocking=True,
                                          return_response=True, context=contexte)


async def test_logo_par_appareil(hass, hass_storage, hass_client):
    await _monter(hass, hass_storage)
    client = await hass_client()
    # Tant que Home Assistant n'a rien réglé : pas de bloc, l'appareil garde ses choix.
    for qui in (ENFANT, ENFANT2):
        assert (await _releve(client, qui))["veille_options"] is None
    assert (await _regler(hass, logo="haut_droite"))["reglages"] == {"logo": "haut_droite"}
    bloc = (await _releve(client, ENFANT))["veille_options"]
    assert bloc["logo"] == "haut_droite" and bloc["depuis"] > 0
    assert (await _releve(client, ENFANT2))["veille_options"] is None
    # Un nouveau réglage est plus récent (l'appareil l'applique).
    await _regler(hass, logo="cache")
    bloc2 = (await _releve(client, ENFANT))["veille_options"]
    assert bloc2["logo"] == "cache" and bloc2["depuis"] > bloc["depuis"]
    # Une place inconnue est refusée par le service, rien ne change.
    with pytest.raises(vol.Invalid):
        await _regler(hass, logo="milieu")
    assert (await _releve(client, ENFANT))["veille_options"] == bloc2


def test_anciens_reglages_de_musique_ignores():
    """Un appareil réglé avant la 2.5.12.86 garde « lecteur », « qr » et « qr_taille » enregistrés : ils ne partent plus."""
    from custom_components.pc_parental import veille_options

    pc = {"veille_options": {"lecteur": True, "qr": "haut_gauche", "qr_taille": "grand", "logo": "bas_droite", "depuis": 12}}
    assert veille_options.pour_releve(pc) == {"logo": "bas_droite", "depuis": 12}


async def test_reserve_aux_administrateurs(hass, hass_storage, hass_read_only_user):
    await _monter(hass, hass_storage)
    with pytest.raises(Unauthorized):
        await _regler(hass, Context(user_id=hass_read_only_user.id), logo="cache")


def test_page_web_suit_le_coin_du_logo():
    js = JS.read_text(encoding="utf-8")
    assert 'this.setAttribute("data-logo"' in js
    assert ':host([data-logo="cache"]) .marque { display: none; }' in js
    assert "right: var(--v-adroite, 3.5vw)" in js and "var(--v-pdroite, 3.5vw)" in js

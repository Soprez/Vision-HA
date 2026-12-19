"""2.3.8 (l'auteur, 0 h 15 : « pas de son ») — un lecteur « · Vision » de Music Assistant recréé arrivait à 10 % de volume
logiciel ; HA le tenait à 100 %. 2.5.12.30 : ce volume peut être celui de la télé (Music Assistant) et le remonter la
mettait à fond ; l'appli ignore ce volume, HA n'y touche donc plus.

    python -m pytest essai/musique_volume_vision_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from homeassistant.core import ServiceCall

from party_musique_test import (  # noqa: F401  (fixtures du banc)
    MA_CHAMBRE, MA_SALON, _integrations, _monter, expected_lingering_tasks, expected_lingering_timers,
)


async def test_volume_des_lecteurs_vision_jamais_remonte(hass, hass_storage, monkeypatch):
    """2.5.12.30 (télé du salon à fond la nuit et à l'allumage) : le volume d'un lecteur « · Vision » peut être celui
    de la télé elle-même (Music Assistant). HA ne le remonte plus jamais, ni au tour de la minute ni quand il change ;
    il repère toujours le lecteur. Échoue si un volume_set part vers un lecteur."""
    await _monter(hass, hass_storage, monkeypatch)
    from custom_components.pc_parental import musique

    appels = []

    async def volume_set(call: ServiceCall):
        appels.append((call.data["entity_id"], call.data["volume_level"]))
    hass.services.async_register("media_player", "volume_set", volume_set)
    hass.states.async_set(MA_SALON, "playing", {"friendly_name": "Télé du bureau · Vision", "volume_level": 1.0})
    hass.states.async_set(MA_CHAMBRE, "playing", {"friendly_name": "Chambre", "volume_level": 0.1})
    await musique.regler_lecteurs_vision(hass)
    # La télé baisse (télécommande), puis annonce 0 à l'allumage : rien ne la remonte.
    for v in (0.3, 0.0):
        hass.states.async_set(MA_SALON, "playing", {"friendly_name": "Télé du bureau · Vision", "volume_level": v})
        await hass.async_block_till_done()
    await musique.regler_lecteurs_vision(hass)
    assert await musique.tenir_volume(hass, MA_SALON) is False
    await hass.async_block_till_done()
    assert appels == []
    assert musique.est_lecteur_vision(hass, MA_SALON) and not musique.est_lecteur_vision(hass, MA_CHAMBRE)

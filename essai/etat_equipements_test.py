"""2.5.12.107 : l'état des équipements (carte « À regarder » et écran « État » de l'appli).

Ce qu'on vérifie :
- rien de réglé : l'appli ne reçoit rien ; le service enregistre la liste et refuse une entité inconnue ;
- en marche, en attente (coupure récente), injoignable, figé, en défaut ; une seule entité qui répond suffit ;
- « 0.0 » vaut « 0 » ; une entité de panne muette n'est pas une panne ;
- seul un appareil qui gère les reçoit ; aucune notification ne part.

    python -m pytest essai/etat_equipements_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from datetime import timedelta

import pytest

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, DOMAIN, PC, banc,
)
from taches_gestion_test import _gerer, _maison, _roles_rendus  # noqa: F401

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

EAU, FUMEE, PANNE, CAMERA = "sensor.eau", "sensor.fumee", "sensor.panne", "camera.entree"
LISTE = [
    {"nom": "Passerelle", "entites": [EAU, FUMEE], "fige": 45},
    {"nom": "Chaudière", "entites": [EAU, FUMEE], "defaut": PANNE, "normal": ["0"]},
    {"nom": "Caméra", "entites": [CAMERA]},
]


async def _regler(hass, equipements=LISTE):
    return await hass.services.async_call(DOMAIN, "etat_regler", {"equipements": equipements}, blocking=True, return_response=True)


def _etats(etat):
    return [f["etat"] for f in etat["liste"]]


@banc
async def test_etat_des_equipements(hass, hass_storage, hass_client_no_auth, freezer):
    from custom_components.pc_parental import etat_equipements as eq
    from homeassistant.exceptions import HomeAssistantError

    client, coord, _, _ = await _maison(hass, hass_storage, hass_client_no_auth)
    assert (await _gerer(client))["equipements"] is None
    with pytest.raises(HomeAssistantError):
        await _regler(hass)

    appels = []
    hass.bus.async_listen("call_service", lambda e: appels.append(e.data["domain"]))
    for entite, valeur in ((EAU, "50"), (FUMEE, "90"), (PANNE, "0.0"), (CAMERA, "recording")):
        hass.states.async_set(entite, valeur)
    assert _etats(await _regler(hass)) == ["ok", "ok", "ok"]
    recu = (await _gerer(client))["equipements"]
    assert recu["soucis"] == 0 and recu["liste"][0]["releve"] > 0
    assert recu["liste"][2]["releve"] == 0  # une caméra ne donne pas de relevé
    await _gerer(client, _statut=403, _qui=PC)

    # Une seule entité muette ne compte pas ; une coupure récente attend, puis devient un souci.
    hass.states.async_set(EAU, "unavailable")
    hass.states.async_set(CAMERA, "unavailable")
    assert _etats(eq.etat(hass, coord.store)) == ["ok", "ok", "attente"]
    freezer.tick(timedelta(minutes=5))
    etat = eq.etat(hass, coord.store)
    assert _etats(etat) == ["ok", "ok", "coupe"] and etat["soucis"] == 1 and etat["liste"][2]["depuis"] > 0

    # Plus rien ne bouge depuis 45 minutes ; un relevé, même identique, suffit à repartir.
    freezer.tick(timedelta(minutes=40))
    assert _etats(eq.etat(hass, coord.store))[0] == "fige"
    hass.states.async_set(FUMEE, "90")
    assert _etats(eq.etat(hass, coord.store))[0] == "ok"

    hass.states.async_set(PANNE, "5")
    chaudiere = eq.etat(hass, coord.store)["liste"][1]
    assert (chaudiere["etat"], chaudiere["valeur"]) == ("defaut", "5")
    hass.states.async_set(PANNE, "unknown")
    assert _etats(eq.etat(hass, coord.store))[1] == "ok"

    await hass.async_block_till_done()
    assert not {"notify", "persistent_notification"} & set(appels)
    # Enregistré, puis vidé.
    assert any(e["nom"] == "Passerelle" and e["fige"] == 45
               for v in hass_storage.values() for e in (v.get("data") or {}).get("equipements") or [])
    assert (await _regler(hass, []))["liste"] == []
    assert (await _gerer(client))["equipements"] is None

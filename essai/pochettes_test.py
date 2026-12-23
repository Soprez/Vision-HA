"""La pochette d'un lecteur montré en widget (`/api/pc_parental/party/pochette`) et le widget Lecteur.

L'image ne sort que pour une entité que l'appareil peut voir, sans jamais son adresse (elle porte un jeton).

    python -m pytest essai/pochettes_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from types import SimpleNamespace

from homeassistant.core import ServiceCall
from pytest_homeassistant_custom_component.common import MockConfigEntry

from deverrouillage_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, ENFANT2, PARENT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)

TELE = {"id": "t1", "secret": "c" * 32}
SALON = "media_player.salon"


async def _monter(hass, hass_storage, fete="off"):
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "TEL-LOU", ENFANT["secret"], person="person.lou", platform="android", role="enfant", type="telephone"),
            "t1": _fiche("t1", "Téléviseur du salon", TELE["secret"], platform="android", role="enfant", type="tv"),
            "p1": _fiche("p1", "PIXEL-NOLAN", PARENT["secret"], person="person.nolan", platform="android", role="parent"),
        },
        "entites_personnes": {"person.lou": [SALON]},
        "entites_actions": {SALON: ["media_play_pause", "volume_set"]},
    }}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    hass.states.async_set(SALON, "playing", {"friendly_name": "Salon", "media_title": "Titre", "media_artist": "Artiste",
                                             "volume_level": 0.3, "entity_picture": "/api/media_player_proxy/media_player.salon?token=SECRET"})
    hass.states.async_set("input_boolean.mode_fete", fete, {"friendly_name": "Mode fête"})
    appels = []

    async def noter(call: ServiceCall):
        appels.append((call.domain, call.service, dict(call.data)))
        if call.domain == "input_boolean":
            hass.states.async_set("input_boolean.mode_fete", "on" if call.service == "turn_on" else "off")
    for s in ("media_play_pause", "media_next_track", "media_previous_track", "volume_set"):
        hass.services.async_register("media_player", s, noter)
    for s in ("turn_on", "turn_off"):
        hass.services.async_register("input_boolean", s, noter)
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    return hass.data[DOMAIN][entree.entry_id], appels


async def _post(client, chemin, qui, **corps):
    r = await client.post("/api/pc_parental/party/" + chemin, json={**qui, **corps})
    try:
        return r.status, await r.json()
    except Exception:  # noqa: BLE001 - une image ou une réponse vide
        return r.status, None


async def test_pochette_seulement_si_permise(hass, hass_storage, hass_client):
    await _monter(hass, hass_storage)
    client = await hass_client()
    # Une entité que l'appareil ne voit pas, un autre domaine, un mauvais secret : refusés.
    assert (await _post(client, "pochette", TELE, entite=SALON))[0] == 403
    assert (await _post(client, "pochette", ENFANT, entite="light.salon"))[0] == 403
    assert (await _post(client, "pochette", {**ENFANT, "secret": "z" * 32}, entite=SALON))[0] == 401
    # L'entité d'un widget permis : lue (sans lecteur réel, aucune image : 204).
    assert (await _post(client, "pochette", ENFANT, entite=SALON))[0] == 204


async def test_pochette_lue_par_home_assistant(hass, hass_storage, hass_client):
    await _monter(hass, hass_storage)
    client = await hass_client()

    async def image():
        return b"JPEG", "image/jpeg; charset=binary"

    lecteur = SimpleNamespace(async_get_media_image=image)
    hass.data["media_player"] = SimpleNamespace(get_entity=lambda eid: lecteur if eid == SALON else None)
    r = await client.post("/api/pc_parental/party/pochette", json={**ENFANT, "entite": SALON})
    assert r.status == 200 and await r.read() == b"JPEG" and r.headers["Content-Type"].startswith("image/jpeg")
    assert r.headers["Cache-Control"] == "private, max-age=300"

    async def panne():
        raise OSError("hors ligne")

    lecteur.async_get_media_image = panne
    assert (await _post(client, "pochette", ENFANT, entite=SALON))[0] == 204
    hass.data.pop("media_player")


async def test_widget_lecteur(hass, hass_storage, hass_client):
    from custom_components.pc_parental import widgets

    await _monter(hass, hass_storage)
    etat = hass.states.get(SALON)
    assert widgets.styles(etat, SALON)[0] == "lecteur"
    a = widgets.attributs_utiles(etat)
    assert a["media_title"] == "Titre" and a["pochette"] and "entity_picture" not in a and "SECRET" not in str(a)
    client = await hass_client()
    r = await client.post("/api/pc_parental/widgets/action", json={**ENFANT, "entite": SALON, "service": "volume_set", "data": {"volume_level": 2}})
    assert r.status in (400, 403)
    # Pas de suivant dans la liste blanche : refusé.
    r = await client.post("/api/pc_parental/widgets/action", json={**ENFANT, "entite": SALON, "service": "media_next_track"})
    assert r.status == 403

"""Réveil du relevé (2.5.12.41, docs/messages.md § 3 bis) : `POST /api/pc_parental/attendre`.

Ce qu'on vérifie :
- le relevé annonce `attente: true` ;
- sans `v`, la réponse arrive aussitôt avec le numéro courant, sans réveil ;
- une attente ouverte répond dès qu'un message part vers cet appareil (envoyer, notify, levée), et pas pour un autre ;
- sans message, elle rend la main au bout de `delai` sans réveil ;
- un `v` périmé (message parti entre deux attentes, redémarrage) réveille tout de suite ;
- secret faux : 401.

Banc : le même que essai/messages_test.py.
    python -m pytest essai/attente_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import asyncio

from messages_test import (  # noqa: F401  (le banc et ses fixtures)
    DOMAIN, PC, TELE, _envoyer, _integrations, _monter, _relever, _rodage,
    expected_lingering_tasks, expected_lingering_timers,
)


async def _attendre(client, appareil, **plus):
    return await client.post("/api/pc_parental/attendre", json={"id": appareil[0], "secret": appareil[2], **plus})


async def _numero(client, appareil) -> int:
    r = await _attendre(client, appareil)
    assert r.status == 200
    corps = await r.json()
    assert corps["nouveau"] is False
    return corps["v"]


async def test_releve_annonce_l_attente(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    assert (await _relever(client, TELE))["attente"] is True


async def test_message_reveille_seulement_son_appareil(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    v_tele = await _numero(client, TELE)
    v_pc = await _numero(client, PC)

    tele = asyncio.ensure_future(_attendre(client, TELE, v=v_tele, delai=20))
    pc = asyncio.ensure_future(_attendre(client, PC, v=v_pc, delai=1))
    await asyncio.sleep(0.2)
    assert not tele.done()
    debut = asyncio.get_running_loop().time()
    await _envoyer(hass, pc=TELE[1], message="À table")
    r = await asyncio.wait_for(tele, 5)
    corps = await r.json()
    assert corps == {"ok": True, "v": v_tele + 1, "nouveau": True}
    assert asyncio.get_running_loop().time() - debut < 3
    # Le PC n'a rien reçu : son attente finit au bout du délai, sans réveil.
    corps_pc = await (await asyncio.wait_for(pc, 5)).json()
    assert corps_pc == {"ok": True, "v": v_pc, "nouveau": False}
    # Le relevé qui suit porte bien le message.
    assert [m["text"] for m in (await _relever(client, TELE))["notify"]] == ["À table"]


async def test_notify_et_levee_reveillent(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    v = await _numero(client, PC)
    attente = asyncio.ensure_future(_attendre(client, PC, v=v, delai=20))
    await asyncio.sleep(0.2)
    await hass.services.async_call(DOMAIN, "notify", {"pc": PC[1], "message": "Coucou"}, blocking=True)
    assert (await (await asyncio.wait_for(attente, 5)).json())["nouveau"] is True

    rep = await _envoyer(hass, pc=PC[1], message="Lis-moi", bloquant="parent")
    await _relever(client, PC)
    v = await _numero(client, PC)
    attente = asyncio.ensure_future(_attendre(client, PC, v=v, delai=20))
    await asyncio.sleep(0.2)
    await hass.services.async_call(DOMAIN, "liberer_message", {"pc": PC[1], "id": rep["messages"][0]["id"]},
                                   blocking=True)
    assert (await (await asyncio.wait_for(attente, 5)).json())["nouveau"] is True


async def test_numero_perime_et_secret_faux(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    v = await _numero(client, TELE)
    await _envoyer(hass, pc=TELE[1], message="Parti entre deux attentes")
    r = await asyncio.wait_for(_attendre(client, TELE, v=v, delai=20), 3)
    assert (await r.json()) == {"ok": True, "v": v + 1, "nouveau": True}
    r = await _attendre(client, (TELE[0], TELE[1], "f" * 32))
    assert r.status == 401

"""2.5.12.88 : un Décideur coupe le filtrage DNS (VPN) de ses appareils Android ; un Demandeur, jamais.

    python -m pytest essai/filtrage_vpn_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import time

from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, PARENT, _actuel, _fiche, _integrations, _monter, expected_lingering_tasks, expected_lingering_timers,
)

MIA = {"id": "p2", "secret": "c" * 32}


async def _regler(client, qui, decision):
    r = await client.post("/api/pc_parental/parent", json={**qui, "action": "filtrage_vpn", "decision": decision})
    return r.status, await r.json()


async def _releve(client, qui):
    r = await client.post("/api/pc_parental/poll", json={**qui, "platform": "android"})
    assert r.status == 200, await r.text()
    return await r.json()


async def test_le_decideur_coupe_et_remet(hass, hass_storage, hass_client):
    client = await hass_client()
    coord = await _monter(hass, hass_storage)
    coord.store.dns_filtrant = next(k for k, v in __import__(
        "custom_components.pc_parental.http", fromlist=["x"]).DNS_FILTRANTS.items() if v)
    avant = await _releve(client, PARENT)
    assert "filtrage" in avant["modules"] and avant["dns"]
    assert avant["filtrage_vpn"] == {"coupe": False, "jusqua": 0}

    statut, r = await _regler(client, PARENT, "coupe")
    assert statut == 200 and "filtrage" not in r["modules"]
    assert r["filtrage_vpn"] == {"coupe": True, "jusqua": 0}
    coupe = await _releve(client, PARENT)
    assert "filtrage" not in coupe["modules"] and coupe["dns"] == [] and coupe["liste_noire"] == ""
    # L'espace gestion rend la même liste : sinon l'appli rallumerait le VPN en l'ouvrant.
    gestion = await (await client.post("/api/pc_parental/parent", json=PARENT)).json()
    assert "filtrage" not in gestion["modules"]
    # Les autres restent filtrés : l'autre Décideur, et le Demandeur.
    assert "filtrage" in (await _releve(client, MIA))["modules"]
    assert "filtrage" in (await _releve(client, ENFANT))["modules"]

    assert (await _regler(client, PARENT, "actif"))[0] == 200
    assert "filtrage" in (await _releve(client, PARENT))["modules"]


async def test_une_heure_puis_le_filtrage_revient(hass, hass_storage, hass_client):
    client = await hass_client()
    coord = await _monter(hass, hass_storage)
    _, r = await _regler(client, PARENT, "heure")
    assert abs(r["filtrage_vpn"]["jusqua"] - time.time() - 3600) < 60
    coord.store.filtrage_coupe["person.nolan"] = int(time.time()) - 1
    apres = await _releve(client, PARENT)
    assert "filtrage" in apres["modules"] and apres["filtrage_vpn"] == {"coupe": False, "jusqua": 0}


async def test_un_demandeur_ne_coupe_rien(hass, hass_storage, hass_client):
    client = await hass_client()
    coord = await _monter(hass, hass_storage)
    statut, r = await _regler(client, ENFANT, "coupe")
    assert statut == 403 and r["error"] == "parent"
    assert coord.store.filtrage_coupe == {}
    assert (await _releve(client, ENFANT))["filtrage_vpn"] is None


async def test_un_appareil_qui_change_de_role_est_filtre_de_nouveau(hass, hass_storage, hass_client):
    client = await hass_client()
    await _monter(hass, hass_storage)
    await _regler(client, PARENT, "coupe")
    _actuel(hass).store.pcs["p1"]["role"] = "enfant"
    r = await _releve(client, PARENT)
    assert "filtrage" in r["modules"] and r["filtrage_vpn"] is None


async def test_par_personne_ou_par_appareil(hass, hass_storage, hass_client):
    from custom_components.pc_parental import filtrage_vpn

    client = await hass_client()
    coord = await _monter(hass, hass_storage)
    store = coord.store
    store.pcs["p3"] = _fiche("p3", "TABLETTE-NOLAN", "d" * 32, person="person.nolan", platform="android", role="parent")
    store.pcs["p4"] = _fiche("p4", "PC-NOLAN", "e" * 32, person="person.nolan", role="parent")
    await _regler(client, PARENT, "coupe")
    assert filtrage_vpn.coupe(store, store.pcs["p3"])
    assert not filtrage_vpn.coupe(store, store.pcs["p4"]), "le PC n'a pas de VPN : il reste filtré"
    await _regler(client, PARENT, "actif")
    store.regles_par_appareil = ["person.nolan"]
    await _regler(client, PARENT, "coupe")
    assert filtrage_vpn.coupe(store, store.pcs["p1"]) and not filtrage_vpn.coupe(store, store.pcs["p3"])


async def test_choix_inconnu_et_module_coupe(hass, hass_storage, hass_client):
    client = await hass_client()
    coord = await _monter(hass, hass_storage)
    assert (await _regler(client, PARENT, "toujours"))[0] == 400
    coord.store.modules = {"filtrage": False}
    statut, r = await _regler(client, PARENT, "coupe")
    assert statut == 403 and r["error"] == "filtrage_vpn" and "{" not in r["retour"]


async def test_la_coupure_survit_au_redemarrage(hass, hass_storage, hass_client):
    client = await hass_client()
    await _monter(hass, hass_storage)
    await _regler(client, PARENT, "coupe")
    await hass.async_block_till_done()
    assert hass_storage[DOMAIN]["data"]["filtrage_coupe"] == {"person.nolan": 0}

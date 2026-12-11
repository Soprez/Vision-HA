"""1.94.0 / 2.5.12.27 : dépannage à distance d'un appareil Windows (depannage.py et agent PC).

- fermé par défaut : le relevé dit « actif: false », la commande est refusée, l'échange de l'agent ne donne rien ;
- ouvert : la commande part à l'agent qui présente le secret de cet appareil, le résultat revient au service ;
- un autre appareil ne reçoit pas l'ordre et ne peut pas rendre son résultat ; un secret faux est refusé ;
- fermer annule les commandes en attente ; une session échue se referme seule ; un rechargement la garde ;
- un utilisateur qui n'est pas administrateur ne peut pas ouvrir de session.

    python -m pytest essai/depannage_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import asyncio
import time

import pytest
from homeassistant.exceptions import HomeAssistantError, Unauthorized
from homeassistant.core import Context
from pytest_homeassistant_custom_component.common import MockConfigEntry

from deverrouillage_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, PARENT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)

PC = {"id": "c1", "secret": "c" * 32}
AUTRE = {"id": "c2", "secret": "d" * 32}


async def _installer(hass, hass_storage):
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "c1": _fiche("c1", "PC-LOU", PC["secret"], person="person.lou"),
            "c2": _fiche("c2", "PC-NOA", AUTRE["secret"], person="person.noa"),
            "e1": _fiche("e1", "TEL-LOU", ENFANT["secret"], person="person.lou", platform="android"),
        }}}
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    return entree


async def _service(hass, nom, donnees, **options):
    return await hass.services.async_call(DOMAIN, nom, donnees, blocking=True, return_response=True, **options)


async def _echange(client, qui, resultats=None):
    r = await client.post("/api/pc_parental/depannage", json={**qui, "resultats": resultats or []})
    return r.status, (await r.json())


async def _releve(client, qui):
    r = await client.post("/api/pc_parental/poll", json={**qui, "version": "1.94.0"})
    assert r.status == 200
    return await r.json()


async def test_ferme_par_defaut(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    assert (await _releve(client, PC))["depannage"] == {"actif": False}
    with pytest.raises(HomeAssistantError, match="PC-LOU"):
        await _service(hass, "depannage_executer", {"pc": "PC-LOU", "diagnostic": "systeme", "attendre": 0})
    statut, corps = await _echange(client, PC)
    assert statut == 200 and corps["actif"] is False and corps["ordres"] == []
    # Un téléphone n'a pas de dépannage par l'agent PC : rien dans son relevé, et le service le refuse.
    assert "depannage" not in await _releve(client, ENFANT)
    with pytest.raises(HomeAssistantError, match="TEL-LOU"):
        await _service(hass, "depannage_autoriser", {"pc": "TEL-LOU"})


async def test_commande_aller_retour(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    ouvert = await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "minutes": 30})
    assert ouvert["actif"] is True and "systeme" in ouvert["diagnostics"]
    releve = await _releve(client, PC)
    assert releve["depannage"]["actif"] is True and releve["depannage"]["jusqua"] > time.time() + 25 * 60
    # L'autre PC n'est pas ouvert.
    assert (await _releve(client, AUTRE))["depannage"] == {"actif": False}

    appel = hass.async_create_task(
        _service(hass, "depannage_executer", {"pc": "PC-LOU", "commande": "Get-Date", "attendre": 30}))
    await asyncio.sleep(0.05)
    # L'autre appareil ne voit pas l'ordre.
    statut, corps = await _echange(client, AUTRE)
    assert statut == 200 and corps["ordres"] == []
    statut, corps = await _echange(client, PC)
    assert statut == 200 and corps["actif"] is True
    assert [o["script"] for o in corps["ordres"]] == ["Get-Date"]
    ident = corps["ordres"][0]["id"]
    # Redonné tant que le résultat n'est pas arrivé (l'agent ne le relance pas : il garde les identifiants faits).
    assert [o["id"] for o in (await _echange(client, PC))[1]["ordres"]] == [ident]
    # Un autre appareil ne peut pas rendre ce résultat à sa place.
    _, corps = await _echange(client, AUTRE, [{"id": ident, "etat": "termine", "code": 0, "sortie": "faux"}])
    assert ident not in corps["acquittes"]
    assert not appel.done()
    _, corps = await _echange(client, PC, [{"id": ident, "etat": "termine", "code": 0, "sortie": "jeudi 11 décembre",
                                            "erreur": "", "duree_s": 0.8}])
    assert corps["acquittes"] == [ident] and corps["ordres"] == []
    rendu = await appel
    assert rendu["etat"] == "termine" and rendu["code"] == 0 and rendu["sortie"] == "jeudi 11 décembre"
    assert rendu["appareil"] == "PC-LOU" and rendu["libelle"] == "Get-Date"
    # Le résultat se relit, et figure dans la liste des dernières commandes.
    assert (await _service(hass, "depannage_resultat", {"id": ident}))["sortie"] == "jeudi 11 décembre"
    liste = await _service(hass, "depannage_resultat", {})
    assert "PC-LOU" in liste["sessions"] and liste["commandes"][0]["id"] == ident
    assert "sortie" not in liste["commandes"][0]
    # Un résultat inconnu (HA redémarré entre-temps) est acquitté, pour que l'agent cesse de le renvoyer.
    _, corps = await _echange(client, PC, [{"id": "abcdef123456", "etat": "termine"}])
    assert corps["acquittes"] == ["abcdef123456"]


async def test_diagnostic_et_erreurs_de_saisie(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"})
    with pytest.raises(HomeAssistantError):
        await _service(hass, "depannage_executer", {"pc": "PC-LOU", "attendre": 0})
    with pytest.raises(HomeAssistantError):
        await _service(hass, "depannage_executer", {"pc": "PC-LOU", "commande": "x", "diagnostic": "systeme"})
    with pytest.raises(HomeAssistantError, match="inconnu|disques"):
        await _service(hass, "depannage_executer", {"pc": "PC-LOU", "diagnostic": "nimporte", "attendre": 0})
    rendu = await _service(hass, "depannage_executer", {"pc": "PC-LOU", "diagnostic": "mises_a_jour", "attendre": 0})
    assert rendu["etat"] == "en_attente" and rendu["libelle"] == "[mises_a_jour]" and rendu["delai"] == 240
    _, corps = await _echange(client, PC)
    assert "Microsoft.Update.Session" in corps["ordres"][0]["script"]


async def test_fermer_annule_et_echeance(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"})
    rendu = await _service(hass, "depannage_executer", {"pc": "PC-LOU", "commande": "Start-Sleep 60", "attendre": 0})
    assert (await _service(hass, "depannage_arreter", {"pc": "PC-LOU"}))["ferme"] is True
    assert (await _service(hass, "depannage_resultat", {"id": rendu["id"]}))["etat"] == "annule"
    statut, corps = await _echange(client, PC)
    assert corps["actif"] is False and corps["ordres"] == []
    assert (await _releve(client, PC))["depannage"] == {"actif": False}
    # Une session échue se referme d'elle-même.
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "minutes": 5})
    hass.data["pc_parental_depannage"].sessions["c1"]["jusqua"] = time.time() - 1
    assert (await _releve(client, PC))["depannage"] == {"actif": False}


async def test_secret_faux_refuse(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"})
    await _service(hass, "depannage_executer", {"pc": "PC-LOU", "commande": "whoami", "attendre": 0})
    statut, corps = await _echange(client, {"id": "c1", "secret": "z" * 32})
    assert statut == 401 and "ordres" not in corps


async def test_rechargement_garde_la_session(hass, hass_storage, hass_client):
    entree = await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"})
    assert await hass.config_entries.async_reload(entree.entry_id)
    await hass.async_block_till_done()
    assert (await _releve(client, PC))["depannage"]["actif"] is True


async def test_reserve_aux_administrateurs(hass, hass_storage, hass_read_only_user):
    await _installer(hass, hass_storage)
    with pytest.raises(Unauthorized):
        await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"}, context=Context(user_id=hass_read_only_user.id))
    assert not hass.data["pc_parental_depannage"].sessions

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


# --------------------------------------------------------------------- Captures d'écran (2.5.12.37, agent 1.99.0)

JPEG = b"\xff\xd8\xff\xe0" + b"\x00" * 64 + b"\xff\xd9"


def _image_b64(octets=JPEG):
    import base64

    return base64.b64encode(octets).decode()


async def test_capture_refusee_sans_option(hass, hass_storage, hass_client):
    """Une session ouverte sans « captures » refuse les captures, et le relevé ne demande pas de témoin."""
    await _installer(hass, hass_storage)
    client = await hass_client()
    with pytest.raises(HomeAssistantError, match="PC-LOU"):
        await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})
    ouvert = await _service(hass, "depannage_autoriser", {"pc": "PC-LOU"})
    assert ouvert["captures"] is False
    assert (await _releve(client, PC))["depannage"]["captures"] is False
    with pytest.raises(HomeAssistantError, match="captures: true"):
        await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})
    with pytest.raises(Exception):
        await _service(hass, "depannage_capture", {"pc": "PC-LOU", "ecran": "nimporte", "attendre": 0})


async def test_capture_aller_retour(hass, hass_storage, hass_client):
    """La capture part à l'agent, revient en JPEG, se lit dans l'entité image et s'efface à la fermeture."""
    from homeassistant.components.image import async_get_image
    from homeassistant.helpers import entity_registry as er

    await _installer(hass, hass_storage)
    client = await hass_client()
    ouvert = await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "minutes": 30, "captures": True})
    assert ouvert["captures"] is True
    assert (await _releve(client, PC))["depannage"]["captures"] is True
    entite = er.async_get(hass).async_get_entity_id("image", DOMAIN, "pc_parental_capture_depannage")
    assert entite is not None
    assert er.async_get(hass).async_get(entite).hidden_by is not None
    assert hass.states.get(entite).state == "unknown"

    appel = hass.async_create_task(_service(hass, "depannage_capture", {"pc": "PC-LOU", "ecran": "2", "attendre": 30}))
    await asyncio.sleep(0.05)
    assert (await _echange(client, AUTRE))[1]["ordres"] == []
    _, corps = await _echange(client, PC)
    assert corps["captures"] is True
    ordre = corps["ordres"][0]
    assert ordre["type"] == "capture" and ordre["ecran"] == "2" and ordre["script"] == ""
    # Le témoin part avec l'échange, puis plus tant que l'agent rend la même empreinte.
    assert "CopyFromScreen" in corps["temoin_script"] and corps["temoin_empreinte"]
    _, encore = await _echange(client, {**PC, "temoin": corps["temoin_empreinte"]})
    assert "temoin_script" not in encore and encore["temoin_empreinte"] == corps["temoin_empreinte"]
    _, corps = await _echange(client, PC, [{"id": ordre["id"], "etat": "termine", "code": 0, "image": _image_b64(),
                                            "largeur": 1920, "hauteur": 1080, "duree_s": 3.4}])
    assert corps["acquittes"] == [ordre["id"]]
    rendu = await appel
    assert rendu["etat"] == "termine" and rendu["entite"] == entite and rendu["restantes"] == 19
    assert rendu["largeur"] == 1920 and rendu["octets"] == len(JPEG)
    # L'image ne passe jamais par le journal des commandes.
    assert "image" not in hass.data["pc_parental_depannage"].ordres[ordre["id"]]
    await hass.async_block_till_done()
    etat = hass.states.get(entite)
    assert etat.state != "unknown" and etat.attributes["appareil"] == "PC-LOU"
    assert (await async_get_image(hass, entite)).content == JPEG

    # Fermer la session efface l'image.
    await _service(hass, "depannage_arreter", {"pc": "PC-LOU"})
    await hass.async_block_till_done()
    assert hass.states.get(entite).state == "unknown"
    with pytest.raises(HomeAssistantError):
        await async_get_image(hass, entite)


async def test_capture_refuse_ce_qui_nest_pas_un_jpeg_et_borne(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "captures": True})
    rendu = await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})
    _, corps = await _echange(client, PC)
    await _echange(client, PC, [{"id": rendu["id"], "etat": "termine", "image": _image_b64(b"<html>")}])
    lu = await _service(hass, "depannage_resultat", {"id": rendu["id"]})
    assert lu["etat"] == "erreur" and lu["erreur"] == "image_refusee"
    assert not hass.data["pc_parental_depannage"].captures
    # Un agent ancien lance un script vide et ne rend pas d'image : erreur lisible.
    rendu = await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})
    await _echange(client, PC)
    await _echange(client, PC, [{"id": rendu["id"], "etat": "termine", "code": 0, "sortie": ""}])
    assert (await _service(hass, "depannage_resultat", {"id": rendu["id"]}))["erreur"] == "agent_sans_capture"
    # 20 captures au plus par session.
    hass.data["pc_parental_depannage"].sessions["c1"]["nb_captures"] = 20
    with pytest.raises(HomeAssistantError, match="20"):
        await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})


async def test_capture_oubliee_apres_15_minutes(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    client = await hass_client()
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "captures": True})
    rendu = await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0})
    await _echange(client, PC)
    await _echange(client, PC, [{"id": rendu["id"], "etat": "termine", "image": _image_b64()}])
    g = hass.data["pc_parental_depannage"]
    assert g.derniere_capture() is not None
    g.captures["c1"]["quand"] = time.time() - 901
    assert g.derniere_capture() is None and not g.captures


async def test_capture_reservee_aux_administrateurs(hass, hass_storage, hass_read_only_user):
    await _installer(hass, hass_storage)
    await _service(hass, "depannage_autoriser", {"pc": "PC-LOU", "captures": True})
    with pytest.raises(Unauthorized):
        await _service(hass, "depannage_capture", {"pc": "PC-LOU", "attendre": 0},
                       context=Context(user_id=hass_read_only_user.id))


def test_agent_captures_visibles_et_bornees():
    """L'agent : captures seulement si permises, faites dans la session de l'utilisateur par le témoin (annonce 3 s
    avant, témoin effacé le temps de la prise), image vérifiée (JPEG, pas de lien) et jamais écrite au journal."""
    import pathlib
    import re

    client = pathlib.Path(__file__).resolve().parent.parent / "custom_components" / "pc_parental" / "client"
    agent = (client / "ha-parental-agent.ps1").read_text(encoding="utf-8-sig")
    temoin = (client.parent / "depannage_temoin" / "temoin.ps1").read_text(encoding="utf-8")
    # Le témoin : annonce, effacement, prise, « envoyée » ; pas de clavier ni de souris, hors Alt+Tab.
    assert "'annonce'" in temoin and "$f.Opacity = 0" in temoin and "CopyFromScreen" in temoin
    assert "0x08000000" in temoin and "SetProcessDPIAware" in temoin and "1920.0" in temoin
    assert "Local\\VisionDepannageEcran" in temoin
    # Rien de tout cela dans l'agent : la capture ne part que du témoin, reçu de Home Assistant et lancé dans la
    # session. Un antivirus qui se méfierait du témoin ne bloque donc pas l'agent.
    assert "CopyFromScreen" not in agent and re.search(r"\$script:DepEcranSource\s+= ''", agent)
    assert "temoin_script" in agent and "temoin = $script:DepEcranEmpreinte" in agent
    assert "[Wts]::RunAsUser($session.Id, $ligne)" in agent[agent.index("function Sync-TemoinDepannage"):]
    # Captures refusées sans la permission de Home Assistant ; une capture jamais faite deux fois.
    start = agent[agent.index("function Start-CaptureDepannage"):agent.index("function Stop-CaptureDepannage")]
    assert "DepFaits.ContainsKey($id)" in start and "if (-not $script:DepCapturesPermises)" in start
    assert re.search(r"\^\(actif\|tous\|\[1-9\]\)\$", start)
    # L'image : pas de lien, 4 Mo au plus, JPEG, et le journal n'en garde que la taille.
    maj = agent[agent.index("function Update-CapturesDepannage"):]
    assert "ReparsePoint" in maj and "4MB" in maj and "0xD8" in maj
    stop = agent[agent.index("function Stop-CaptureDepannage"):agent.index("function Update-CapturesDepannage")]
    assert "Write-JournalDepannage ('SCREENSHOT {0} : {1}, {2} chars of image {3}'" in stop
    # Les textes existent dans les six langues.
    for langue in ("fr", "en", "de", "es", "it", "nl"):
        textes = __import__("json").loads((client / "langues" / f"{langue}.json").read_text(encoding="utf-8-sig"))
        for cle in ("depannage.ouvert_captures", "depannage.temoin", "depannage.capture_avant", "depannage.capture_apres"):
            assert textes.get(cle), (langue, cle)
        assert "{heure}" in textes["depannage.temoin"] and "{n}" in textes["depannage.capture_avant"]

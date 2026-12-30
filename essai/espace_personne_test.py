"""2.5.12.102 / agent 1.121.0 : l'espace d'une personne (chauffage dans la marge, appareils de sa pièce, annonce).

Ce qu'on vérifie :
- la consigne reste dans la marge autour de la température prévue, et seulement quand le réglage est permis ;
- un appareil ne commande que la pièce de SA personne, sans jamais nommer d'entité ; un PC partagé ne commande rien ;
- une télé fermée par Vision ne se rouvre pas d'ici ;
- « Il y a du nouveau » part une seule fois par personne, jamais pendant un blocage ni vers un agent trop ancien.

    python -m pytest essai/espace_personne_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import json
import re
import time

import pytest

from ecran_personne_test import _page, _preparer
from ecran_verrou_test import (  # noqa: F401
    AGENT, BANC, CLIENT, DOMAIN, PC, _coord, _source, banc,
)
from code_gestion_test import AUTRE

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

ACTION = "/api/pc_parental/ecran/action"


async def _geste(client, pc, **corps):
    r = await client.post(ACTION, json={"id": pc[0], "secret": pc[2], **corps})
    return r.status, await r.json()


async def _pieces(hass, hass_storage, hass_client_no_auth):
    """Deux personnes, une pièce chacune : un radiateur, une prise ; Lou a aussi une télé avec sa télécommande."""
    from pytest_homeassistant_custom_component.common import async_mock_service

    client, store = await _preparer(hass, hass_storage, hass_client_no_auth)
    appels = {(d, s): async_mock_service(hass, d, s) for d, s in (
        ("climate", "set_temperature"), ("switch", "turn_on"), ("switch", "turn_off"),
        ("remote", "send_command"), ("remote", "turn_on"), ("remote", "turn_off"))}
    hass.states.async_set("binary_sensor.reglage_permis", "on")
    hass.states.async_set("media_player.tele", "playing", {"volume_level": 0.3, "media_title": "Film"})
    hass.states.async_set("remote.tele", "on")
    for nom in ("lou", "sam"):
        hass.states.async_set(f"input_number.prevu_{nom}", "20")
        hass.states.async_set(f"switch.prise_{nom}", "off", {"friendly_name": f"Prise de {nom}"})
        appareils = [{"entite": f"climate.piece_{nom}", "nom": "Radiateur", "x": 28, "y": 57},
                     {"entite": f"switch.prise_{nom}", "x": 50, "y": 20}]
        if nom == "lou":
            appareils.append({"entite": "media_player.tele", "nom": "Télé", "telecommande": "remote.tele", "calque": "tele"})
        await hass.services.async_call(DOMAIN, "ecran_personne_regler", {
            "personne": f"person.{nom}", "chauffage": f"climate.piece_{nom}", "chauffage_base": f"input_number.prevu_{nom}",
            "chauffage_permis": "binary_sensor.reglage_permis", "appareils": appareils}, blocking=True)
    return client, store, appels


def _cle(entite):
    from custom_components.pc_parental.espace_personne import cle

    return cle(entite)


@banc
async def test_chauffage_dans_la_marge(hass, hass_storage, hass_client_no_auth):
    client, _store, appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    poses = appels[("climate", "set_temperature")]
    c = (await _page(client, PC))[1]["personne"]["chauffage"]
    assert (c["min"], c["max"], c["consigne"], c["prevu"], c["reglable"]) == (18, 22, 20, 20, True)
    statut, rep = await _geste(client, PC, geste="consigne", valeur=22)
    assert statut == 200 and rep["chauffage"]["consigne"] == 22
    assert poses[-1].data == {"entity_id": "climate.piece_lou", "temperature": 22}
    assert (await _geste(client, PC, geste="consigne", valeur=18.2))[0] == 200 and poses[-1].data["temperature"] == 18
    n = len(poses)
    for valeur, attendu in ((22.5, 409), (17.5, 409), (99, 409), ("x", 400), (None, 400), (True, 400), ("nan", 400)):
        assert (await _geste(client, PC, geste="consigne", valeur=valeur))[0] == attendu, valeur
    assert "18" in (await _geste(client, PC, geste="consigne", valeur=30))[1]["retour"]
    # Suspendu, prévu inconnu, hors du mode manuel, injoignable : lecture seule, avec la raison.
    for entite, etat, retour in (
        ("binary_sensor.reglage_permis", "off", "on"), ("binary_sensor.reglage_permis", "unavailable", "on"),
        ("input_number.prevu_lou", "unavailable", "20"), ("climate.piece_lou", "heat_cool", "heat"),
        ("climate.piece_lou", "unavailable", "heat"),
    ):
        attributs = {"current_temperature": 19.4, "temperature": 20} if entite.startswith("climate") else {}
        hass.states.async_set(entite, etat, attributs)
        assert (await _geste(client, PC, geste="consigne", valeur=21))[0] == 409, (entite, etat)
        c = (await _page(client, PC))[1]["personne"]["chauffage"]
        assert not c["reglable"] and c["raison"], (entite, etat)
        hass.states.async_set(entite, retour, attributs)
    assert len(poses) == n


@banc
async def test_chacun_sa_piece(hass, hass_storage, hass_client_no_auth):
    client, store, appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    p = (await _page(client, PC))[1]["personne"]
    assert [a["genre"] for a in p["appareils"]] == ["chauffage", "prise", "tele"]
    # Aucun nom d'entité ne part vers le PC.
    brut = json.dumps(p, ensure_ascii=False)
    assert not any(x in brut for x in ("switch.", "climate.", "remote.", "media_player.", "input_number."))
    assert (await _geste(client, PC, appareil=_cle("switch.prise_lou"), geste="allumer"))[0] == 200
    assert appels[("switch", "turn_on")][-1].data["entity_id"] == "switch.prise_lou"
    # L'appareil d'un autre, une entité nommée, une clé vide, un geste inconnu, le radiateur : refusés.
    for corps in ({"appareil": _cle("switch.prise_sam")}, {"appareil": "switch.prise_sam"}, {"appareil": ""},
                  {"appareil": _cle("climate.piece_lou")}, {"appareil": _cle("switch.prise_sam"), "personne": "person.sam"}):
        assert (await _geste(client, PC, geste="allumer", **corps))[0] == 404, corps
    assert (await _geste(client, PC, appareil=_cle("switch.prise_lou"), geste="toggle"))[0] == 409
    await _geste(client, AUTRE, geste="consigne", valeur=21, personne="person.lou")
    assert appels[("climate", "set_temperature")][-1].data["entity_id"] == "climate.piece_sam"
    assert (await _geste(client, (PC[0], PC[1], "faux"), geste="consigne", valeur=21))[0] == 401
    # PC partagé : ni données, ni commandes.
    store.pcs[PC[0]]["partage"] = ["person.sam"]
    p = (await _page(client, PC))[1]["personne"]
    assert p["chauffage"] is None and p["appareils"] == []
    assert (await _geste(client, PC, geste="consigne", valeur=21))[0] == 403
    assert len(appels[("switch", "turn_on")]) == 1 and len(appels[("climate", "set_temperature")]) == 1


@banc
async def test_telecommande(hass, hass_storage, hass_client_no_auth):
    client, store, appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    tele = _cle("media_player.tele")
    assert (await _geste(client, PC, appareil=tele, geste="haut"))[0] == 200
    assert appels[("remote", "send_command")][-1].data == {"entity_id": "remote.tele", "command": ["DPAD_UP"]}
    assert (await _geste(client, PC, appareil=tele, geste="eteindre"))[0] == 200 and appels[("remote", "turn_off")]
    # La télé suivie par Vision et fermée : éteindre et baisser le son, rien d'autre.
    a = store.ecran_personnes["person.lou"]["appareils"][2]
    a["vision"] = AUTRE[0]
    await hass.services.async_call(DOMAIN, "lock", {"pc": store.pcs[AUTRE[0]]["name"], "minutes": 30}, blocking=True)
    n = len(appels[("remote", "send_command")])
    for geste in ("allumer", "ok", "plus", "accueil", "lecture"):
        assert (await _geste(client, PC, appareil=tele, geste=geste))[1]["error"] == "tele_fermee", geste
    assert len(appels[("remote", "send_command")]) == n and not appels[("remote", "turn_on")]
    assert (await _geste(client, PC, appareil=tele, geste="moins"))[0] == 200
    # Fiche de la télé supprimée : dans le doute, fermée.
    a["vision"] = "disparue"
    assert (await _geste(client, PC, appareil=tele, geste="allumer"))[0] == 409
    # Tout injoignable : le dire, sans bouton.
    a.pop("vision")
    hass.states.async_set("remote.tele", "unavailable")
    hass.states.async_set("media_player.tele", "unavailable")
    t = (await _page(client, PC))[1]["personne"]["appareils"][2]
    assert not t["la"] and t["gestes"] == [] and t["raison"]


@banc
async def test_pas_de_rafale(hass, hass_storage, hass_client_no_auth):
    from custom_components.pc_parental import espace_personne as es

    client, _store, _appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    prise = _cle("switch.prise_lou")
    codes = [(await _geste(client, PC, appareil=prise, geste="allumer"))[0] for _ in range(es.GESTES_MINUTE + 2)]
    assert codes[-2:] == [429, 429] and set(codes[:-2]) == {200}
    assert (await _geste(client, AUTRE, geste="consigne", valeur=21))[0] == 200  # l'autre PC n'attend pas


@banc
async def test_ce_qui_est_allume(hass, hass_storage, hass_client_no_auth):
    """2.5.12.108 : le PC qui demande, le radiateur qui chauffe et la télé en marche sont allumés sur le plan."""
    client, store, _appels = await _pieces(hass, hass_storage, hass_client_no_auth)

    async def allumes(pc):
        return (await _page(client, pc))[1]["personne"]["allumes"]

    assert await allumes(PC) == ["pc", "tele"] and await allumes(AUTRE) == ["pc"]
    hass.states.async_set("climate.piece_lou", "heat", {"current_temperature": 19, "temperature": 21, "hvac_action": "heating"})
    hass.states.async_set("media_player.tele", "off")
    assert await allumes(PC) == ["pc", "radiateur"] and await allumes(AUTRE) == ["pc"]
    store.pcs[PC[0]]["partage"] = ["person.sam"]
    assert await allumes(PC) == []


def test_reglage_illisible():
    if not BANC:
        pytest.skip("Home Assistant absent")
    from custom_components.pc_parental import espace_personne as es

    for mauvais in ({}, [{"entite": "lock.porte"}], [{"entite": "light"}], [{"entite": "light.a"}, {"entite": "light.a"}],
                    [{"entite": "light.a", "telecommande": "remote.b"}], [{"entite": "light.a", "x": 120, "y": 3}],
                    [{"entite": "light.a", "service": "x"}]):
        with pytest.raises(ValueError):
            es.valider_appareils(mauvais)
    for mauvais in (0, 6, "x", float("nan")):
        with pytest.raises(ValueError):
            es.valider_ecart(mauvais)


@banc
async def test_annonce_une_seule_fois(hass, hass_storage, hass_client_no_auth, monkeypatch):
    from custom_components.pc_parental import annonces_personne as annonces, nouveautes

    client, store, _appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    notes = {v: {"version": v, "points": [], "annonce": {"lien": "espace", "agent": "1.121.0", "texte": {"fr": f"Neuf {v}"}}}
             for v in ("2.5.12.102", "2.5.13")}
    hass.data[nouveautes._CACHE] = notes
    monkeypatch.setattr(nouveautes, "COURANTE", "2.5.12.102")
    coord = _coord(hass)
    lou, sam = store.pcs[PC[0]], store.pcs[AUTRE[0]]
    for pc in (lou, sam):
        pc["messages"] = []
        pc["agent"] = {**(pc.get("agent") or {}), "version": "1.121.0"}
    store.annonces_vues.clear()
    lien = lambda pc: [m["text"] for m in pc["messages"] if m.get("lien") == "espace"]
    # Agent trop ancien, PC fermé : on attend.
    lou["agent"]["version"] = "1.120.0"
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": False})
    lou["agent"]["version"] = "1.121.0"
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": True})
    # Le vrai relevé l'envoie.
    r = await client.post("/api/pc_parental/poll", json={"id": PC[0], "secret": PC[2], "version": "1.121.0"})
    assert r.status == 200 and store.annonces_vues == {"person.lou": "2.5.12.102"}
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": False})
    assert lien(lou) == ["Neuf 2.5.12.102"] and lien(sam) == []
    # Un second PC de la même personne n'en a pas un autre.
    sam["person"] = "person.lou"
    assert not await annonces.pour_releve(hass, coord, sam, {"locked": False})
    # Deux versions plus tard : une seule annonce, la plus récente.
    notes["2.5.14"] = {**notes["2.5.13"], "version": "2.5.14"}
    monkeypatch.setattr(nouveautes, "COURANTE", "2.5.14")
    assert await annonces.pour_releve(hass, coord, lou, {"locked": False}) and len(lien(lou)) == 2
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": False})
    # Sans espace réglé, ou PC partagé : rien.
    store.annonces_vues.clear()
    lou["partage"] = ["person.sam"]
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": False})
    lou["partage"] = []
    store.ecran_personnes.pop("person.lou")
    assert not await annonces.pour_releve(hass, coord, lou, {"locked": False})


@banc
async def test_annonce_sur_telephone(hass, hass_storage, hass_client_no_auth, monkeypatch):
    """2.5.12.116 : `appli` parle aux téléphones, `agent` aux PC ; les deux ensemble ne font qu'un message."""
    from custom_components.pc_parental import annonces_personne as annonces, nouveautes

    _client, store, _appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    neuf = lambda v, **cles: {"version": v, "points": [], "annonce": {"lien": "espace", "texte": {"fr": f"Neuf {v}"}, **cles}}
    notes = {"2.5.12.108": neuf("2.5.12.108", agent="1.127.0"), "2.5.12.116": neuf("2.5.12.116", appli="1.124.0")}
    hass.data[nouveautes._CACHE] = notes
    monkeypatch.setattr(nouveautes, "COURANTE", "2.5.12.116")
    coord, pc, tel = _coord(hass), store.pcs[PC[0]], store.pcs[AUTRE[0]]
    tel.update(person="person.lou", platform="android", type="telephone")
    store.annonces_vues.clear()
    for x, version in ((pc, "1.127.0"), (tel, "1.123.0")):
        x["messages"], x["agent"] = [], {**(x.get("agent") or {}), "version": version}
    recus = lambda x: [m["text"] for m in x["messages"] if m.get("lien") == "espace"]
    ouvert = {"locked": False}
    assert not await annonces.pour_releve(hass, coord, tel, ouvert)  # appli trop ancienne
    tel["agent"]["version"] = "1.124.0"
    assert await annonces.pour_releve(hass, coord, tel, ouvert) and recus(tel) == ["Neuf 2.5.12.116"]
    assert not await annonces.pour_releve(hass, coord, tel, ouvert)
    # Le PC, éteint jusque-là, garde sa propre annonce, plus ancienne.
    assert await annonces.pour_releve(hass, coord, pc, ouvert) and recus(pc) == ["Neuf 2.5.12.108"]
    # Une annonce pour les deux : un seul message, sur le premier appareil venu.
    notes["2.5.14"] = neuf("2.5.14", agent="1.127.0", appli="1.124.0")
    monkeypatch.setattr(nouveautes, "COURANTE", "2.5.14")
    assert await annonces.pour_releve(hass, coord, tel, ouvert) and not await annonces.pour_releve(hass, coord, pc, ouvert)
    # Une télé est l'écran de tout le monde.
    store.annonces_vues.clear()
    tel["type"] = "tv"
    assert not await annonces.pour_releve(hass, coord, tel, ouvert)


@banc
async def test_espace_sur_telephone(hass, hass_storage, hass_client_no_auth):
    """2.5.12.116 : le relevé du téléphone dit s'il a un espace ; le PC allumé de la personne se voit sur le plan."""
    client, store, _appels = await _pieces(hass, hass_storage, hass_client_no_auth)
    pc, tel = store.pcs[PC[0]], store.pcs[AUTRE[0]]
    tel.update(person="person.lou", platform="android", type="telephone")

    async def espace():
        r = await client.post("/api/pc_parental/poll", json={"id": AUTRE[0], "secret": AUTRE[2], "platform": "android", "type": tel["type"], "version": "1.124.0"})
        assert r.status == 200
        return (await r.json())["espace"]

    assert await espace() is True
    pc["last_seen"] = time.time()
    assert "pc" in (await _page(client, AUTRE))[1]["personne"]["allumes"]
    pc["last_seen"] = time.time() - 3600
    assert "pc" not in (await _page(client, AUTRE))[1]["personne"]["allumes"]
    assert (await _geste(client, AUTRE, geste="consigne", valeur=21))[0] == 200
    tel["type"] = "tv"
    assert await espace() is False
    tel["type"], tel["partage"] = "telephone", ["person.sam"]
    assert await espace() is False
    tel["partage"] = []
    store.ecran_personnes.pop("person.lou")
    assert await espace() is False


# ----------------------------------------------------------------------------- Le PC


def test_agent_espace():
    """Le fichier des devoirs et des notes n'est lisible que par le compte de la session ; un geste ancien ne part pas."""
    ecrire = AGENT[AGENT.index("\nfunction Write-Espace {"):AGENT.index("\nfunction Send-Espace {")]
    assert "Write-FichierLecteur" in ecrire and "Write-FichierSysteme" not in ecrire
    envoi = AGENT[AGENT.index("\nfunction Send-Espace {"):AGENT.index("\nfunction Sync-Espace {")]
    assert "TotalSeconds -gt 30" in envoi and "^[0-9a-f]{10}$" in envoi and "entity" not in envoi
    # Les deux écrans posent les mêmes gestes que Home Assistant connaît.
    from custom_components.pc_parental import espace_personne as es

    connus = {"allumer", "eteindre", *es.TOUCHES, *es.LECTEUR}
    for source in (_source("VerrouSource"), _source("TraySource")):
        rangees = source[source.index("@(@('allumer', 'eteindre')"):]
        assert set(re.findall(r"'([a-z]+)'", rangees[:rangees.index("\n")])) == connus


def test_annonce_livree():
    note = json.loads((CLIENT.parent / "notes_version" / "2.5.12.102.json").read_text(encoding="utf-8"))
    assert note["annonce"]["lien"] == "espace" and set(note["annonce"]["texte"]) == {"fr", "en", "de", "es", "it", "nl"}
    assert "'lien' '') -eq 'espace'" in _source("TraySource")
    # 2.5.12.103 : l'annonce vaut dès cet agent, donc aussi pour les suivants.
    version = re.search(r"^\$script:Version\s*= '([\d.]+)'", AGENT, re.M).group(1)
    assert [int(n) for n in version.split(".")] >= [int(n) for n in note["annonce"]["agent"].split(".")]

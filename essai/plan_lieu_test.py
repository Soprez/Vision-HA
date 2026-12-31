"""2.5.12.110 : le plan du lieu sur l'accueil et la veille (plan_lieu.py), et les caméras communes par profil.

Ce qu'on vérifie :
- une vue ne part qu'aux appareils cochés, avec les pièces, températures et lumières lues dans Home Assistant ;
- une caméra « à la détection » n'est servie que pendant la détection et les secondes réglées ; « jamais » : jamais ;
- un redémarrage ou un capteur qui revient n'est pas une détection ;
- la détection arrive par le flux sans attendre un relevé ; un appareil retiré est débranché ;
- les images : réduites, sans métadonnées, servies aux seuls appareils de la vue ; un autre fichier est refusé ;
- les réglages : administrateurs seulement ; ils survivent à un redémarrage ;
- une vue pièce par pièce nomme ce qui est allumé et éteint ; la box internet et le mode du lieu suivent, sans nom d'entité ;
- en grand (« piloter ») : seuls les appareils de la vue se commandent, et le mode si la vue le montre ;
- les caméras communes de la veille peuvent être réservées à certains profils ; sans réglage, rien ne change.

    python -m pytest essai/plan_lieu_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import asyncio
import base64
import io
import json
import shutil
import time

from code_gestion_test import BANC, DOMAIN, PC, TEL, _coord, _monter, _rodage, banc

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401
    from pytest_homeassistant_custom_component.common import MockConfigEntry

URL = "/api/pc_parental/plan"
CAM, DETECTEUR = "camera.entree", "binary_sensor.entree_person_occupancy"


def _image(taille=(400, 200), forme="PNG", **plus) -> bytes:
    from PIL import Image

    s = io.BytesIO()
    Image.new("RGB", taille, (200, 180, 150)).save(s, forme, **plus)
    return s.getvalue()


async def _preparer(hass, hass_storage, hass_client):
    from homeassistant.helpers import area_registry as ar, device_registry as dr, entity_registry as er, floor_registry as fr

    await _monter(hass, hass_storage)
    # Le dossier de configuration des essais est partagé : les images d'un passage précédent n'y restent pas.
    shutil.rmtree(hass.config.path("pc_parental", "plans"), ignore_errors=True)
    client = await hass_client()
    await _rodage(hass, client)
    etage = fr.async_get(hass).async_create("Niveau 1")
    areas, registre = ar.async_get(hass), er.async_get(hass)
    a = areas.async_create("Pièce A", floor_id=etage.floor_id)
    b = areas.async_create("Pièce B", floor_id=etage.floor_id)
    ailleurs = areas.async_create("Pièce C")
    entree = MockConfigEntry(domain="essai", title="essai")
    entree.add_to_hass(hass)
    appareil = dr.async_get(hass).async_get_or_create(config_entry_id=entree.entry_id, identifiers={("essai", "cam")})

    def poser(eid, etat, area=None, device=None, **attributs):
        domaine, objet = eid.split(".")
        registre.async_get_or_create(domaine, "essai", objet, suggested_object_id=objet, config_entry=entree,
                                     device_id=device, original_device_class=attributs.get("device_class"))
        if area:
            registre.async_update_entity(eid, area_id=area)
        hass.states.async_set(eid, etat, attributs)

    poser("sensor.temp_a", "20.46", a.id, device_class="temperature")
    poser("light.a1", "on", a.id)
    poser("light.a2", "off", a.id)
    poser("climate.b", "heat", b.id, current_temperature=18)
    poser("light.c", "on", ailleurs.id)
    poser("media_player.tele_b", "off", b.id, device_class="tv")
    poser(CAM, "recording", device=appareil.id, friendly_name="Entrée")
    poser("binary_sensor.entree_motion", "off", device=appareil.id, device_class="motion")
    poser(DETECTEUR, "off", device=appareil.id, device_class="occupancy")
    return client, etage.floor_id, (a.id, b.id)


async def _admin(client, action, statut=200, **plus):
    r = await client.post(URL + "/admin", json={"action": action, **plus})
    assert r.status == statut, await r.text()
    return await r.json()


async def _post(client, chemin, pc=TEL, **plus):
    return await client.post(chemin, json={"id": pc[0], "secret": pc[2], **plus})


async def _vue(client, niveau, **plus):
    rep = await _admin(client, "vue", vue={"niveau": niveau, "appareils": [TEL[0]], "cameras": {CAM: DETECTEUR}, **plus})
    return rep["vues"][-1]


@banc
async def test_vue_reservee_aux_appareils_coches(hass, hass_storage, hass_client):
    client, niveau, (a, b) = await _preparer(hass, hass_storage, hass_client)
    v = await _vue(client, niveau)
    assert v["cameras_mode"] == "detection" and v["ou"] == ["accueil", "veille"] and v["apres"] == 20
    rep = await (await _post(client, URL)).json()
    vue = rep["vues"][0]
    assert vue["nom"] == "Niveau 1"
    assert [(p["nom"], p["temperature"], p.get("allumees")) for p in vue["pieces"]] == [("Pièce A", 20.5, 1), ("Pièce B", 18, None)]
    assert vue["cameras"] == [] and vue["detections"] == []
    # Les écrans allumés : la télé de Home Assistant, puis l'appareil Vision rangé dans une pièce.
    assert [p.get("ecrans") for p in vue["pieces"]] == [None, 0]
    from homeassistant.helpers import entity_registry as er

    registre = er.async_get(hass)
    ecran = registre.async_get_entity_id("binary_sensor", "pc_parental", f"pc_parental_ecran_{TEL[0]}")
    agent = registre.async_get_entity_id("binary_sensor", "pc_parental", f"pc_parental_agent_{TEL[0]}")
    for eid in (ecran, agent):
        registre.async_update_entity(eid, area_id=a)
        hass.states.async_set(eid, "on")
    hass.states.async_set("media_player.tele_b", "idle", {"device_class": "tv"})
    vue = (await (await _post(client, URL)).json())["vues"][0]
    assert [p.get("ecrans") for p in vue["pieces"]] == [1, 0]
    hass.states.async_set("media_player.tele_b", "playing", {"device_class": "tv"})
    vue = (await (await _post(client, URL)).json())["vues"][0]
    assert [p.get("ecrans") for p in vue["pieces"]] == [1, 1]
    assert (await (await _post(client, URL, PC)).json())["vues"] == []
    assert (await client.post(URL, json={"id": TEL[0], "secret": "faux"})).status == 401
    # L'écran de veille l'annonce, et l'accueil propose le widget : à cet appareil seulement.
    for pc, attendu in ((TEL, True), (PC, False)):
        veille = await (await _post(client, "/api/pc_parental/veille", pc)).json()
        assert ("plan" in [t["code"] for t in veille["tableaux"]["liste"]]) is attendu
        assert ("plan" in [t["code"] for t in veille["reglages"]["tableaux"]]) is attendu  # la liste des réglages de l'appareil
        assert ("plan" in veille["widgets_disponibles"]) is attendu
    # « À la place des tableaux de bord » : l'appareil ne montre plus que ce plan en veille.
    await _admin(client, "vue", id=v["id"], vue={"seul": True})
    veille = await (await _post(client, "/api/pc_parental/veille")).json()
    assert [t["seul"] for t in veille["tableaux"]["liste"] if t["code"] == "plan"] == [True]


@banc
async def test_camera_seulement_pendant_la_detection(hass, hass_storage, hass_client):
    from unittest.mock import patch

    from custom_components.pc_parental import plan_lieu

    client, niveau, _p = await _preparer(hass, hass_storage, hass_client)
    v = await _vue(client, niveau)
    store = _coord(hass).store

    def permise(pc=TEL):
        return plan_lieu.camera_permise(hass, store, store.pcs[pc[0]], CAM)

    async def poser(etat):
        hass.states.async_set(DETECTEUR, etat, {"device_class": "occupancy"})
        await hass.async_block_till_done()

    assert not permise()
    assert (await _post(client, "/api/pc_parental/veille/image", entite=CAM)).status == 404
    # Un capteur qui revient (redémarrage) n'est pas la fin d'une détection.
    await poser("unavailable")
    await poser("off")
    assert not permise()
    await poser("on")
    assert permise() and not permise(PC)
    assert (await (await _post(client, URL)).json())["vues"][0]["detections"][0]["actif"] is True
    await poser("off")
    d = (await (await _post(client, URL)).json())["vues"][0]["detections"][0]
    assert permise() and d["actif"] is False and 0 < d["reste"] <= 20 and d["nom"] == "Entrée"
    plus_tard = time.monotonic() + 31
    with patch.object(plan_lieu.time, "monotonic", return_value=plus_tard):
        assert not permise()
    await _admin(client, "vue", id=v["id"], vue={"cameras_mode": "jamais"})
    await poser("on")
    assert not permise()
    await _admin(client, "vue", id=v["id"], vue={"cameras_mode": "toujours"})
    await poser("off")
    assert permise() and not permise(PC)


async def _evenement(flux):
    async with asyncio.timeout(5):
        while True:
            ligne = (await flux.content.readline()).decode()
            if ligne.startswith("event: fin"):
                return "fin"
            if ligne.startswith("data: "):
                return json.loads(ligne[6:])["vues"]


@banc
async def test_flux_immediat(hass, hass_storage, hass_client):
    client, niveau, _p = await _preparer(hass, hass_storage, hass_client)
    await _vue(client, niveau)
    flux = await _post(client, URL + "/flux")
    assert flux.status == 200
    assert (await _evenement(flux))[0]["detections"] == []
    hass.states.async_set("light.c", "off")  # une autre pièce : rien à envoyer
    depart = time.monotonic()
    hass.states.async_set(DETECTEUR, "on", {"device_class": "occupancy"})
    assert (await _evenement(flux))[0]["detections"][0]["id"] == CAM
    assert time.monotonic() - depart < 3
    del _coord(hass).store.pcs[TEL[0]]
    hass.states.async_set(DETECTEUR, "off", {"device_class": "occupancy"})
    assert await _evenement(flux) == "fin"


@banc
async def test_flux_battement_malgre_les_reveils(hass, hass_storage, hass_client, monkeypatch):
    """Un relevé plus fréquent que le battement, sans rien de nouveau, ne doit pas faire taire la connexion."""
    from custom_components.pc_parental import plan_lieu
    monkeypatch.setattr(plan_lieu.PlanFluxView, "battement", 0.6)
    monkeypatch.setattr(plan_lieu, "REGROUPER_S", 0.05)
    client, niveau, _p = await _preparer(hass, hass_storage, hass_client)
    await _vue(client, niveau)
    flux = await _post(client, URL + "/flux")
    await _evenement(flux)

    async def releves():
        while True:
            await asyncio.sleep(0.2)
            _coord(hass).async_update_listeners()

    tache = asyncio.ensure_future(releves())
    try:
        async with asyncio.timeout(3):
            for _ in range(2):
                while not (await flux.content.readline()).startswith(b": battement"):
                    pass
    finally:
        tache.cancel()
        flux.close()


@banc
async def test_images(hass, hass_storage, hass_client, tmp_path):
    from PIL import Image

    hass.config.config_dir = str(tmp_path)
    client, niveau, (a, _b) = await _preparer(hass, hass_storage, hass_client)
    v = await _vue(client, niveau, pieces={a: {"x": 30, "y": 40.5, "forme": [[0, 0], [50, 0], [50, 101], [50, 90]]},
                                           "faux": {"x": 200, "y": 1}})
    assert v["pieces"] == {a: {"x": 30, "y": 40.5, "forme": [[0, 0], [50, 0], [50, 90]]}}
    exif = Image.Exif()
    exif[0x010E] = "secret"
    photo = base64.b64encode(_image((3200, 1600), "JPEG", exif=exif)).decode()
    rep = await _admin(client, "image", id=v["id"], genre="eteint", image="data:image/jpeg;base64," + photo)
    assert rep["vues"][0]["images"]["ratio"] == 2
    vue = (await (await _post(client, URL)).json())["vues"][0]
    assert [p["id"] for p in vue["pieces"]] == [a]  # sur une image, les pièces placées seulement
    r = await _post(client, URL + "/image", vue=v["id"], genre="eteint")
    octets = await r.read()
    assert r.status == 200 and b"secret" not in octets
    with Image.open(io.BytesIO(octets)) as im:
        assert im.format == "WEBP" and im.size == (1600, 800)
    for pc, plus in ((PC, {"vue": v["id"]}), (TEL, {"vue": "../x"}), (TEL, {"vue": v["id"], "genre": "allume"}),
                     (TEL, {"vue": v["id"], "genre": "../eteint"})):
        assert (await _post(client, URL + "/image", pc, **plus)).status == 404
    for mauvais in (base64.b64encode(b"<svg/>").decode(), "pas du base64 !"):
        assert (await _admin(client, "image", 400, id=v["id"], genre="eteint", image=mauvais))["error"] == "image"
    await _admin(client, "supprimer", id=v["id"])
    assert not (tmp_path / "pc_parental" / "plans" / v["id"]).exists()


@banc
async def test_reglages(hass, hass_storage, hass_client, hass_client_no_auth, hass_admin_user):
    client, niveau, _p = await _preparer(hass, hass_storage, hass_client)
    etat = await (await client.get(URL + "/admin")).json()
    assert [n["nom"] for n in etat["niveaux"]] == ["Niveau 1"]
    # Le capteur « personne » passe devant le mouvement ; les PC ne sont pas proposés.
    assert [d["id"] for d in etat["cameras"][0]["detecteurs"]] == [DETECTEUR, "binary_sensor.entree_motion"]
    assert [x["id"] for x in etat["appareils"]] == [TEL[0]]
    v = await _vue(client, niveau, apres=999, cameras_mode="n'importe quoi", appareils=[TEL[0], "inconnu"], inconnu=1)
    assert v["apres"] == 60 and v["cameras_mode"] == "detection" and v["appareils"] == [TEL[0]] and "inconnu" not in v
    assert (await _admin(client, "vue", id=v["id"], vue={"nom": "Bas"}))["vues"][0]["niveau"] == niveau
    assert (await _admin(client, "vue", 400, id="absente", vue={}))["error"] == "vue"
    assert (await (await hass_client_no_auth()).get(URL + "/admin")).status == 401
    # Une seconde vue, puis l'ordre du défilement : il est gardé, et l'appareil le reçoit avec la durée de chacune.
    w = await _vue(client, niveau, nom="Dehors", appareils=[TEL[0]], duree=12)
    ordre = [x["id"] for x in (await _admin(client, "ordre", id=w["id"], sens="avant"))["vues"]]
    assert ordre == [w["id"], v["id"]]
    assert [x["id"] for x in (await _admin(client, "ordre", id=w["id"], sens="avant"))["vues"]] == ordre
    assert (await _admin(client, "ordre", 400, id="absente", sens="avant"))["error"] == "vue"
    from custom_components.pc_parental.store import PcStore

    await _coord(hass).store.async_save()
    neuf = PcStore(hass)
    await neuf.async_load()
    assert neuf.plan_vues == _coord(hass).store.plan_vues and neuf.plan_vues[v["id"]]["nom"] == "Bas"
    assert list(neuf.plan_vues) == ordre
    hass_admin_user.groups = []
    assert (await client.get(URL + "/admin")).status == 403


@banc
async def test_cameras_communes_par_profil(hass, hass_storage, hass_client):
    from custom_components.pc_parental import veille

    client, _n, _p = await _preparer(hass, hass_storage, hass_client)
    coord = _coord(hass)
    coord.store.veille_cameras = [CAM]
    hass.states.async_set("person.demandeur_1", "home", {"friendly_name": "Demandeur 1"})
    coord.store.pcs[PC[0]]["person"] = "person.demandeur_1"  # un Demandeur ; TEL n'a personne : écran commun

    async def recues(pc):
        return [c["id"] for c in (await (await _post(client, "/api/pc_parental/veille", pc)).json())["cameras"]]

    assert await recues(PC) == await recues(TEL) == [CAM]  # sans réglage, comme avant
    await _admin(client, "cameras_publics", publics=["affichage", "parent"])
    assert await recues(PC) == [] and await recues(TEL) == [CAM]
    assert not veille.camera_permise_pour(coord, coord.store.pcs[PC[0]], CAM)
    assert (await _post(client, "/api/pc_parental/veille/flux", PC, entite=CAM)).status == 404
    rep = await _admin(client, "cameras_publics", publics=["affichage", "parent", "enfant"])
    assert coord.store.veille_cameras_publics is None and len(rep["cameras_publics"]) == 3


@banc
async def test_piece_par_piece(hass, hass_storage, hass_client):
    client, niveau, (a, b) = await _preparer(hass, hass_storage, hass_client)
    v = await _vue(client, niveau, duree=30)
    assert (v["defile"], v["duree_piece"], v["piloter"]) == ("niveau", 10, False)
    vue = (await (await _post(client, URL)).json())["vues"][0]
    assert vue["duree"] == 30 and all("appareils" not in p for p in vue["pieces"])
    v = (await _admin(client, "vue", id=v["id"], vue={"defile": "pieces", "duree_piece": 2}))["vues"][0]
    assert v["duree_piece"] == 5
    await _admin(client, "vue", id=v["id"], vue={"duree_piece": 12})
    vue = (await (await _post(client, URL)).json())["vues"][0]
    assert vue["duree"] == 24  # deux pièces de douze secondes
    pieces = {p["id"]: p["appareils"] for p in vue["pieces"]}
    assert [(x["nom"], x["allume"]) for x in pieces[a]] == [("a1", True), ("a2", False)]
    assert [x["genre"] for x in pieces[b]] == ["chauffage", "lecteur"]
    assert "light." not in json.dumps(vue) and "gestes" not in json.dumps(vue)
    veille = await (await _post(client, "/api/pc_parental/veille")).json()
    assert [t["duree"] for t in veille["tableaux"]["liste"] if t["code"] == "plan"] == [24]
    # Une lampe qui s'éteint arrive par le flux.
    flux = await _post(client, URL + "/flux")
    await _evenement(flux)
    hass.states.async_set("light.a1", "off")
    apres = {p["id"]: p["appareils"] for p in (await _evenement(flux))[0]["pieces"]}
    assert [x["allume"] for x in apres[a]] == [False, False]
    flux.close()


@banc
async def test_box_internet(hass, hass_storage, hass_client):
    from homeassistant.helpers import device_registry as dr, entity_registry as er

    client, niveau, _p = await _preparer(hass, hass_storage, hass_client)
    entree = hass.config_entries.async_entries("essai")[0]
    box = dr.async_get(hass).async_get_or_create(config_entry_id=entree.entry_id, identifiers={("essai", "box")})
    for eid, etat, attributs in (
            ("binary_sensor.box_wan", "on", {"device_class": "connectivity"}),
            ("sensor.box_download_speed", "12.5", {"device_class": "data_rate", "unit_of_measurement": "Mbit/s"}),
            ("sensor.box_upload_speed", "2", {"device_class": "data_rate", "unit_of_measurement": "MB/s"}),
            ("sensor.box_download_bandwidth", "8000", {"device_class": "data_rate", "unit_of_measurement": "Mbit/s"}),
            ("switch.box_wi_fi", "on", {})):
        domaine, objet = eid.split(".")
        er.async_get(hass).async_get_or_create(domaine, "essai", objet, suggested_object_id=objet, config_entry=entree, device_id=box.id)
        hass.states.async_set(eid, etat, attributs)
    v = await _vue(client, niveau, infos=["reseau"], pieces={"@reseau": {"x": 40, "y": 60}})
    assert "reseau" not in (await (await _post(client, URL)).json())["vues"][0]  # rien de choisi, rien de montré
    etat = await (await client.get(URL + "/admin")).json()
    assert etat["reseau"]["devine"] == {"etat": "binary_sensor.box_wan", "descendant": "sensor.box_download_speed",
                                        "montant": "sensor.box_upload_speed", "wifi": "switch.box_wi_fi"}
    rep = await _admin(client, "reseau", reseau={**etat["reseau"]["devine"], "autre": "lock.porte"})
    assert rep["reseau"]["choix"] == etat["reseau"]["devine"]

    async def lue():
        return (await (await _post(client, URL)).json())["vues"][0]["reseau"]

    assert await lue() == {"suivi": ["etat", "descendant", "montant", "wifi"], "connecte": True, "wifi": True,
                           "descendant": 12.5, "montant": 16, "x": 40, "y": 60}  # des mégaoctets deviennent des mégabits
    hass.states.async_set("binary_sensor.box_wan", "off", {"device_class": "connectivity"})
    hass.states.async_set("switch.box_wi_fi", "unavailable")
    hass.states.async_set("sensor.box_download_speed", "unknown")
    r = await lue()
    assert (r["connecte"], r["wifi"], r["descendant"]) == (False, None, None)
    await _admin(client, "vue", id=v["id"], vue={"infos": []})
    assert "reseau" not in (await (await _post(client, URL)).json())["vues"][0]
    from custom_components.pc_parental.store import PcStore

    await _coord(hass).store.async_save()
    neuf = PcStore(hass)
    await neuf.async_load()
    assert neuf.plan_reseau == _coord(hass).store.plan_reseau and len(neuf.plan_reseau) == 4


@banc
async def test_ouvrir_en_grand(hass, hass_storage, hass_client):
    from pytest_homeassistant_custom_component.common import async_mock_service

    from custom_components.pc_parental import espace_personne as ep, plan_lieu

    client, niveau, (a, _b) = await _preparer(hass, hass_storage, hass_client)
    allumer = async_mock_service(hass, "light", "turn_on")
    choisir = async_mock_service(hass, "input_select", "select_option")
    hass.states.async_set("input_select.mode", "Jour", {"options": ["Jour", "Nuit"], "friendly_name": "Mode"})
    store = _coord(hass).store
    store.fenetre_pc["mode"] = "input_select.mode"
    v = await _vue(client, niveau, infos=["temperature"])
    # Sans la case, rien ne s'ouvre et rien ne se commande.
    for chemin in ("/maison", "/geste"):
        assert (await _post(client, URL + chemin, appareil=ep.cle("light.a2"), geste="allumer")).status == 404
    assert not plan_lieu.camera_permise(hass, store, store.pcs[TEL[0]], CAM)
    await _admin(client, "vue", id=v["id"], vue={"piloter": True})
    d = await (await _post(client, URL + "/maison")).json()
    assert d["mode"] is None and d["reseau"] is None
    n = d["niveaux"][0]
    assert n["nom"] == "Niveau 1" and n["cameras"] == [{"id": CAM, "nom": "Entrée"}]
    lampe = next(x for x in n["pieces"][0]["appareils"] if x["nom"] == "a2")
    assert n["pieces"][0]["id"] == a and lampe["gestes"] == ["allumer", "eteindre"] and "light." not in json.dumps(d)
    assert plan_lieu.camera_permise(hass, store, store.pcs[TEL[0]], CAM)
    assert not plan_lieu.camera_permise(hass, store, store.pcs[PC[0]], CAM)
    r = await _post(client, URL + "/geste", appareil=lampe["cle"], geste="allumer")
    assert r.status == 200 and (await r.json())["niveaux"] and allumer[0].data["entity_id"] in ("light.a2", ["light.a2"])
    # Une lampe d'ailleurs, un geste inconnu, un autre appareil, un mode que la vue ne montre pas : refusés.
    assert (await _post(client, URL + "/geste", appareil=ep.cle("light.c"), geste="allumer")).status == 404
    assert (await _post(client, URL + "/geste", appareil=lampe["cle"], geste="ouvrir")).status >= 400
    assert (await _post(client, URL + "/geste", PC, appareil=lampe["cle"], geste="allumer")).status == 404
    assert (await _post(client, URL + "/geste", geste="mode", option="Nuit")).status == 404
    assert len(allumer) == 1 and not choisir
    await _admin(client, "vue", id=v["id"], vue={"infos": ["mode"]})
    assert (await (await _post(client, URL)).json())["vues"][0]["mode"] == {"nom": "Mode", "choisi": "Jour"}
    assert (await (await _post(client, URL + "/maison")).json())["mode"]["options"] == ["Jour", "Nuit"]
    assert (await _post(client, URL + "/geste", geste="mode", option="Fête")).status == 404
    assert (await _post(client, URL + "/geste", geste="mode", option="Nuit")).status == 200
    assert choisir[0].data["option"] == "Nuit"
    from custom_components.pc_parental import journal_gestes

    assert [x["action"] for x in journal_gestes.recents(hass, 2)] == ["mode", "allumer"]
    await _admin(client, "vue", id=v["id"], vue={"cameras_mode": "jamais"})
    assert not plan_lieu.camera_permise(hass, store, store.pcs[TEL[0]], CAM)
    assert (await (await _post(client, URL + "/maison")).json())["niveaux"][0]["cameras"] == []

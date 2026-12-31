"""2.5.12.94 / agent 1.118.0 : l'écran de blocage à la mesure de la personne, et Chrome par-dessus.

Ce qu'on vérifie :
- un appareil ne reçoit que les données de SA personne (jamais celles d'un autre, même en le demandant) ;
- un appareil partagé ne reçoit ni devoirs ni notes ; sans réglage, rien ne part ;
- les devoirs passés s'en vont, les notes vont de la plus récente à la plus ancienne ;
- Chrome : rien sans réglage ; permis, les catégories choisies se ferment dans le même relevé, seulement pendant le
  blocage ; filtrage coupé, pas de Chrome ;
- les images de la vue sortent de leur dossier et de lui seul ;
- l'agent et l'écran : textes dans les 6 langues, décor plafonné, écran gardé dessous quand Chrome s'ouvre.

    python -m pytest essai/ecran_personne_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import base64
import json
from datetime import timedelta

import pytest

from ecran_verrou_test import (  # noqa: F401
    AGENT, BANC, CLIENT, DOMAIN, PC, _coord, _fermer, _monter, _rodage, _source, _relever, banc,
)
from code_gestion_test import AUTRE

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

URL = "/api/pc_parental/ecran/personne"


async def _page(client, appareil, **plus):
    r = await client.post(URL, json={"id": appareil[0], "secret": appareil[2], **plus})
    return r.status, await r.json()


async def _preparer(hass, hass_storage, hass_client_no_auth):
    from homeassistant.util import dt as dt_util

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    store = _coord(hass).store
    jour = dt_util.now().date()
    for nom, pc in (("lou", PC), ("sam", AUTRE)):
        hass.states.async_set(f"person.{nom}", "home", {"friendly_name": nom.capitalize()})
        store.pcs[pc[0]]["person"] = f"person.{nom}"
        store.pcs[pc[0]]["partage"] = []
        hass.states.async_set(f"climate.piece_{nom}", "heat", {"current_temperature": 19.4, "temperature": 20})
        hass.states.async_set(f"sensor.devoirs_{nom}", "3", {"homework": [
            {"date": (jour + timedelta(days=2)).isoformat(), "subject": "MATHEMATIQUES", "short_description": f"exercice de {nom}", "done": False},
            {"date": (jour - timedelta(days=1)).isoformat(), "subject": "LATIN", "short_description": "passé", "done": False},
            {"date": jour.isoformat(), "subject": "HISTOIRE-GEOGRAPHIE", "short_description": "carte", "done": True}]})
        hass.states.async_set(f"sensor.notes_{nom}", "2", {"grades": [
            {"date": "2026-11-02", "subject": "LATIN", "grade_out_of": "12/20", "class_average": "11,5"},
            {"date": "2026-12-01", "subject": "MATHEMATIQUES", "grade_out_of": "15/20", "class_average": "10"}]})
        hass.states.async_set(f"sensor.moyenne_{nom}", "13,2")
        await hass.services.async_call(DOMAIN, "ecran_personne_regler", {
            "personne": f"person.{nom}", "piece": f"Pièce de {nom}", "vue": nom, "temperature": f"climate.piece_{nom}",
            "devoirs": f"sensor.devoirs_{nom}", "notes": f"sensor.notes_{nom}", "moyenne": f"sensor.moyenne_{nom}"}, blocking=True)
    return client, store


@banc
async def test_chacun_ne_voit_que_le_sien(hass, hass_storage, hass_client_no_auth):
    client, store = await _preparer(hass, hass_storage, hass_client_no_auth)
    for moi, autre, pc in (("lou", "sam", PC), ("sam", "lou", AUTRE)):
        # La personne envoyée dans la requête ne compte pas : seule celle de l'appareil vaut.
        statut, rep = await _page(client, pc, personne=f"person.{autre}")
        assert statut == 200
        texte = json.dumps(rep, ensure_ascii=False).lower()
        assert f"exercice de {moi}" in texte and f"pièce de {moi}" in texte
        assert f"de {autre}" not in texte
    p = (await _page(client, PC))[1]["personne"]
    assert p["temperature"] == {"valeur": 19.4, "unite": "°C", "consigne": 20.0}
    assert [(d["matiere"], d["fait"]) for d in p["devoirs"]] == [("Histoire-géo", True), ("Maths", False)]
    assert [n["note"] for n in p["notes"]["liste"]] == ["15/20", "12/20"] and p["notes"]["moyenne"] == 13.2
    assert (await _page(client, (PC[0], PC[1], "faux")))[0] == 401


@banc
async def test_partage_ou_sans_reglage(hass, hass_storage, hass_client_no_auth):
    client, store = await _preparer(hass, hass_storage, hass_client_no_auth)
    store.pcs[PC[0]]["partage"] = ["person.sam"]
    p = (await _page(client, PC))[1]["personne"]
    assert p["devoirs"] is None and p["notes"] is None and p["temperature"]
    store.pcs[PC[0]]["person"] = ""
    assert (await _page(client, PC))[1]["personne"] is None
    # Source disparue : l'onglet s'en va, l'écran reste.
    hass.states.async_remove("sensor.devoirs_sam")
    assert (await _page(client, AUTRE))[1]["personne"]["devoirs"] is None


@banc
async def test_images_de_la_vue(hass, hass_storage, hass_client_no_auth, tmp_path, monkeypatch):
    from custom_components.pc_parental import ecran_personne as ep

    client, store = await _preparer(hass, hass_storage, hass_client_no_auth)
    monkeypatch.setattr(ep, "dossier_vues", lambda _h: tmp_path)
    assert (await _page(client, PC))[1]["personne"]["vue"] is None
    (tmp_path / "lou").mkdir()
    (tmp_path / "lou" / "00.jpg").write_bytes(b"zero")
    (tmp_path / "lou" / "01.jpg").write_bytes(b"un")
    vue = (await _page(client, PC))[1]["personne"]["vue"]
    assert vue["images"] == 2 and vue["version"]
    assert base64.b64decode((await _page(client, PC, image=1))[1]["image"]) == b"un"
    for n in (2, -1, "x", "../sam/00"):
        assert (await _page(client, PC, image=n))[0] == 404
    assert (await _page(client, AUTRE, image=0))[0] == 404
    for mauvais in ("../lou", "a/b", "Lou"):
        with pytest.raises(ValueError):
            ep.regler(store, "person.lou", {"vue": mauvais})


@banc
async def test_tour_de_la_piece(hass, hass_storage, hass_client_no_auth, tmp_path, monkeypatch):
    """2.5.12.108 : vue.json et ses calques ne sortent que pour la personne ; illisible, la vue redevient simple."""
    from custom_components.pc_parental import ecran_personne as ep

    client, _store = await _preparer(hass, hass_storage, hass_client_no_auth)
    monkeypatch.setattr(ep, "dossier_vues", lambda _h: tmp_path)
    d = tmp_path / "lou"
    d.mkdir()
    for n in (0, 1):
        (d / f"0{n}.jpg").write_bytes(b"fond")
    assert (await _page(client, PC))[1]["personne"]["vue"]["tour"] is False
    assert (await _page(client, PC, tour=True))[0] == 404
    (d / "tele-00.png").write_bytes(b"allumee")
    bon = {"taille": [960, 557], "calques": {"tele": [[204, 114], None]}, "places": {"tele": [[35.4, 41], [120, 40]]}}
    (d / "vue.json").write_text(json.dumps(bon), encoding="utf-8")
    avant = (await _page(client, PC))[1]["personne"]["vue"]
    assert avant["tour"] is True and avant["images"] == 2
    tour = json.loads((await _page(client, PC, tour=True))[1]["tour"])
    assert tour["calques"] == {"tele": [[204, 114], None]} and tour["places"]["tele"][1] == [100, 40]
    assert base64.b64decode((await _page(client, PC, image=0, calque="tele"))[1]["image"]) == b"allumee"
    for n, calque in ((1, "tele"), (0, "../lou/tele"), (0, "radio"), (-1, "tele"), (0, "")):
        assert (await _page(client, PC, image=n, calque=calque))[0] == 404
    assert (await _page(client, AUTRE, image=0, calque="tele"))[0] == 404
    # Un calque refait change la version : le PC le relit.
    (d / "tele-00.png").write_bytes(b"allumee autrement")
    assert (await _page(client, PC))[1]["personne"]["vue"]["version"] != avant["version"]
    for mauvais in ("{", "[]", "{}", json.dumps({**bon, "calques": {"../x": [None, None]}}),
                    json.dumps({**bon, "places": {"tele": [[1, 2]]}})):
        (d / "vue.json").write_text(mauvais, encoding="utf-8")
        assert (await _page(client, PC))[1]["personne"]["vue"]["tour"] is False


@banc
async def test_chrome_ferme_les_categories(hass, hass_storage, hass_client_no_auth):
    client, store = await _preparer(hass, hass_storage, hass_client_no_auth)
    store.definir_etiquettes("sites", "exemple-video.fr", ["Vidéos"])
    store.definir_etiquettes("sites", "exemple-ecole.fr", ["École"])
    await hass.async_block_till_done()  # une étiquette neuve recharge Vision
    store = _coord(hass).store
    store.pcs[PC[0]]["exceptions"] = ["www.exemple-video.fr", "exemple-ecole.fr"]
    await _fermer(hass)
    rep = await _relever(client, PC)
    assert "www.exemple-video.fr" in rep["exceptions"]
    assert "chrome" not in rep["ecran_verrou"] and "exemple-video.fr" not in rep["sites"]
    await hass.services.async_call(DOMAIN, "ecran_personne_regler", {"personne": "person.lou", "chrome": True}, blocking=True)
    avant = rep["hosts_version"]
    rep = await _relever(client, PC)
    assert rep["ecran_verrou"]["chrome"] is True and rep["ecran_verrou"]["reouverture"] > 0
    assert "exemple-video.fr" in rep["sites"] and "exemple-ecole.fr" not in rep["sites"]
    # Une adresse accordée d'une catégorie fermée ne reste pas ouverte derrière l'écran ; les autres, si.
    assert rep["exceptions"] == ["exemple-ecole.fr"]
    assert rep["hosts_version"] != avant  # l'agent refait donc son fichier hosts avant de montrer le bouton
    # Filtrage coupé : rien ne serait fermé, donc pas de Chrome.
    from custom_components.pc_parental import modules

    vrai = modules.coupe
    modules.coupe = lambda s, *m: "filtrage" in m or vrai(s, *m)
    try:
        assert (await _relever(client, PC))["ecran_verrou"]["chrome"] is False
    finally:
        modules.coupe = vrai
    # L'autre personne n'a rien demandé, et le PC rouvert retrouve ses sites.
    assert "exemple-video.fr" not in (await _relever(client, AUTRE))["sites"]
    coord = _coord(hass)
    coord.store.pcs[PC[0]].pop("override", None)
    await coord.async_ecrire()
    rep = await _relever(client, PC)
    assert rep["action"] == "none" and "exemple-video.fr" not in rep["sites"]
    assert "www.exemple-video.fr" in rep["exceptions"]  # l'accord revient à la réouverture


async def test_fermer_les_applis(hass, hass_storage, hass_client_no_auth):
    """2.5.12.96 : seulement si c'est réglé pour la personne, et seulement pendant le blocage."""
    client, _ = await _preparer(hass, hass_storage, hass_client_no_auth)
    await _fermer(hass)
    assert "fermer_applis" not in (await _relever(client, PC))["ecran_verrou"]
    await hass.services.async_call(DOMAIN, "ecran_personne_regler", {"personne": "person.lou", "fermer_applis": True}, blocking=True)
    assert (await _relever(client, PC))["ecran_verrou"]["fermer_applis"] is True
    assert "fermer_applis" not in ((await _relever(client, AUTRE)).get("ecran_verrou") or {})
    coord = _coord(hass)
    coord.store.pcs[PC[0]].pop("override", None)
    await coord.async_ecrire()
    rep = await _relever(client, PC)
    assert rep["action"] == "none" and "fermer_applis" not in (rep.get("ecran_verrou") or {})


async def test_arreter_les_programmes_en_arriere_plan(hass, hass_storage, hass_client_no_auth):
    """2.5.12.124 : la liste de la personne, seulement avec « fermer_applis » et seulement pendant le blocage."""
    from homeassistant.exceptions import HomeAssistantError

    client, _ = await _preparer(hass, hass_storage, hass_client_no_auth)
    await _fermer(hass)

    async def regler(**champs):
        await hass.services.async_call(DOMAIN, "ecran_personne_regler", {"personne": "person.lou", **champs}, blocking=True)

    await regler(fermer_fond=["Causette.exe", "causette", " Lanceur Jeux "])
    assert "fermer_fond" not in (await _relever(client, PC))["ecran_verrou"]
    await regler(fermer_applis=True)
    assert (await _relever(client, PC))["ecran_verrou"]["fermer_fond"] == ["Causette", "Lanceur Jeux"]
    assert "fermer_fond" not in ((await _relever(client, AUTRE)).get("ecran_verrou") or {})
    for mauvais in (["C:\\jeu.exe"], ["*"], [f"p{i}" for i in range(21)]):
        with pytest.raises(HomeAssistantError):
            await regler(fermer_fond=mauvais)
    await regler(fermer_fond=[])
    assert "fermer_fond" not in (await _relever(client, PC))["ecran_verrou"]


def test_textes_de_l_ecran():
    ecran = _source("VerrouSource")
    import re

    cles = set(re.findall(r"Txt '(verrou_ecran\.[a-z_]+)'", ecran))
    envoyees = AGENT[AGENT.index("function Get-TextesVerrou"):AGENT.index("function Get-NomsThemes")]
    for cle in cles:
        assert "'" + cle.split(".")[1] + "'" in envoyees, cle
    for langue in ("fr", "en", "de", "es", "it", "nl"):
        textes = json.loads((CLIENT / "langues" / f"{langue}.json").read_text(encoding="utf-8"))
        assert not [c for c in cles if not textes.get(c)], langue


def test_ecran_leger_et_garde_dessous():
    ecran = _source("VerrouSource")
    assert "SetDesiredFrameRate($sb, $script:ImagesParSeconde)" in ecran and "BitmapCache" in ecran
    ouvrir = ecran[ecran.index("function OuvrirChrome"):ecran.index("function RevenirDeChrome")]
    assert "Topmost = $false" in ouvrir and ".Hide()" not in ouvrir

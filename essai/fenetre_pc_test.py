"""2.5.12.115 : la fenêtre Vision des PC, réglée dans Home Assistant (fenetre_pc.py), la maison d'un PC de Décideur
(maison_pc.py) et l'entraînement aux questions (questions_entrainement.py).

Ce qu'on vérifie :
- sans réglage, chaque rôle a ses onglets d'office ; ordre, noms et contenus réglés partent dans le relevé du PC ;
- un onglet ne donne aucun droit : un rôle sans « Gérer » n'a jamais la supervision ni le plan entier, même réglé ;
- une personne peut avoir ses onglets, puis revenir à ceux de son rôle ; le réglage survit à un redémarrage ;
- la maison : réservée à « Gérer », commandée seulement avec « Piloter », sans nom d'entité, jamais une ouverture ;
- le tour d'un plan : une place par image, sinon la vue reste fixe ; les images ne vont qu'aux PC de la vue ;
- s'entraîner ne donne ni minutes ni difficulté, et compte dans les statistiques.

    python -m pytest essai/fenetre_pc_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import base64
import io
import json
import shutil

from code_gestion_test import AUTRE, BANC, DOMAIN, PC, TEL, _coord, _monter, _rodage, banc

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401
    from pytest_homeassistant_custom_component.common import MockConfigEntry, async_mock_service

ADMIN = "/api/pc_parental/reglages/admin"
PLAN = "/api/pc_parental/maison/plan"
GESTE = "/api/pc_parental/maison/geste"
ENTRAINEMENT = "/api/pc_parental/questions/entrainement"


async def _preparer(hass, hass_storage, hass_client):
    """PC-ALEX est à un Décideur, PC-SAM à un Demandeur."""
    await _monter(hass, hass_storage)
    client = await hass_client()
    hass.states.async_set("person.alex", "home", {"friendly_name": "Alex"})
    hass.states.async_set("person.sam", "home", {"friendly_name": "Sam"})
    await _rodage(hass, client)
    store = _coord(hass).store
    store.pcs[PC[0]].update(person="person.alex", role="parent")
    store.pcs[AUTRE[0]].update(person="person.sam", role="enfant")
    return client, store


async def _releve(client, pc):
    r = await client.post("/api/pc_parental/poll", json={"id": pc[0], "secret": pc[2], "version": "1.128.0"})
    return (await r.json()).get("fenetre")


async def _regler(client, **corps):
    r = await client.post(ADMIN, json={"op": "fenetre", **corps})
    return r.status, await r.json()


async def _post(client, url, pc, **corps):
    r = await client.post(url, json={"id": pc[0], "secret": pc[2], **corps})
    return r.status, await r.json()


def _ids(f):
    return [o["id"] for o in f["onglets"]]


# ----------------------------------------------------------------------------- Onglets


@banc
async def test_onglets_d_office(hass, hass_storage, hass_client):
    client, _store = await _preparer(hass, hass_storage, hass_client)
    decideur, demandeur = await _releve(client, PC), await _releve(client, AUTRE)
    assert _ids(decideur) == ["maison", "supervision", "pc", "tableau"]
    assert _ids(demandeur) == ["maison", "pc", "ecole"]
    assert decideur["hello"] is True and decideur["minutes"] == 15 and decideur["tableau"] == "/lovelace"
    # Windows Hello garde la supervision : rien à demander à qui n'en a pas.
    assert demandeur["hello"] is False and demandeur["tableau"] == ""
    assert "plan" not in demandeur["onglets"][0]["blocs"] and "piece" in demandeur["onglets"][0]["blocs"]
    assert await _releve(client, TEL) is None  # l'appli Android a ses propres écrans


@banc
async def test_regler_par_role_et_par_personne(hass, hass_storage, hass_client):
    from custom_components.pc_parental.store import PcStore

    client, store = await _preparer(hass, hass_storage, hass_client)
    voulus = [{"id": "ecole", "nom": "  Mes   cours ", "actif": True, "blocs": ["devoirs", "notes", "inconnu"]},
              {"id": "pc", "actif": True}, {"id": "maison", "actif": False}]
    statut, etat = await _regler(client, role="enfant", onglets=voulus)
    assert statut == 200 and etat["fait"]
    f = await _releve(client, AUTRE)
    assert _ids(f) == ["ecole", "pc"]
    assert f["onglets"][0] == {"id": "ecole", "nom": "Mes cours", "blocs": ["notes", "devoirs"]}
    assert _ids(await _releve(client, PC)) == ["maison", "supervision", "pc", "tableau"]
    # Une personne à part, puis comme son rôle.
    assert (await _regler(client, personne="person.sam", onglets=[{"id": "pc", "actif": True}]))[0] == 200
    assert _ids(await _releve(client, AUTRE)) == ["pc"]
    neuf = PcStore(hass)
    await neuf.async_load()
    assert neuf.fenetre_pc == store.fenetre_pc
    assert (await _regler(client, personne="person.sam", onglets=None))[0] == 200
    assert _ids(await _releve(client, AUTRE)) == ["ecole", "pc"]
    assert (await _regler(client, role="enfant", onglets=None))[0] == 200
    assert _ids(await _releve(client, AUTRE)) == ["maison", "pc", "ecole"]


@banc
async def test_un_onglet_ne_donne_aucun_droit(hass, hass_storage, hass_client):
    client, store = await _preparer(hass, hass_storage, hass_client)
    tout = [{"id": o, "actif": True} for o in ("supervision", "tableau", "maison", "pc")]
    assert (await _regler(client, role="enfant", onglets=tout))[0] == 200
    f = await _releve(client, AUTRE)
    assert _ids(f) == ["maison", "pc"] and "plan" not in f["onglets"][0]["blocs"]
    # Même écrit à la main dans le stockage.
    store.fenetre_pc["personnes"]["person.sam"] = [{"id": "supervision", "actif": True, "blocs": ["demandes"]},
                                                  {"id": "maison", "actif": True, "blocs": ["plan", "piece"]}]
    assert (await _releve(client, AUTRE))["onglets"] == [{"id": "maison", "nom": f["onglets"][0]["nom"], "blocs": ["piece"]}]
    assert (await _post(client, PLAN, AUTRE))[0] == 403


@banc
async def test_reglages_refuses(hass, hass_storage, hass_client, hass_read_only_access_token):
    client, store = await _preparer(hass, hass_storage, hass_client)
    avant = json.dumps(store.fenetre_pc)
    for corps in ({"role": "nimporte", "onglets": []}, {"role": "enfant", "onglets": [{"id": "pc", "actif": False}]},
                  {"tableau": "https://ailleurs.exemple.org"}, {"tableau": "//ailleurs.exemple.org"}, {"tableau": "/a/../b"}):
        statut, rep = await _regler(client, **corps)
        assert statut == 400 and rep["retour"], corps
    assert json.dumps(store.fenetre_pc) == avant
    assert (await _regler(client, minutes=500, hello=False, tableau="/tableau-essai/0"))[0] == 200
    f = await _releve(client, PC)
    assert (f["minutes"], f["hello"], f["tableau"]) == (60, False, "/tableau-essai/0")
    lecteur = await hass_client(hass_read_only_access_token)
    assert (await _regler(lecteur, hello=True))[0] == 403


# ----------------------------------------------------------------------------- La maison


def _jpg(c=(90, 90, 90)) -> bytes:
    from PIL import Image

    s = io.BytesIO()
    Image.new("RGB", (60, 40), c).save(s, "JPEG")
    return s.getvalue()


async def _maison(hass, hass_storage, hass_client):
    from homeassistant.helpers import area_registry as ar, entity_registry as er, floor_registry as fr

    client, store = await _preparer(hass, hass_storage, hass_client)
    shutil.rmtree(hass.config.path("pc_parental", "plans"), ignore_errors=True)
    etage = fr.async_get(hass).async_create("Niveau 1", level=1)
    piece = ar.async_get(hass).async_create("Pièce A", floor_id=etage.floor_id)
    entree = MockConfigEntry(domain="essai", title="essai")
    entree.add_to_hass(hass)
    registre = er.async_get(hass)
    for eid, etat, attributs in (
            ("light.a", "off", {"friendly_name": "Lampe"}),
            ("climate.a", "heat", {"temperature": 19, "current_temperature": 18.5, "min_temp": 7, "max_temp": 25}),
            ("cover.volet", "open", {"device_class": "shutter", "supported_features": 3}),
            ("cover.portail", "closed", {"supported_features": 3}),
            ("cover.garage", "closed", {"device_class": "garage", "supported_features": 3}),
            ("lock.porte", "locked", {}), ("switch.pompe", "on", {})):
        domaine, objet = eid.split(".")
        registre.async_get_or_create(domaine, "essai", objet, suggested_object_id=objet, config_entry=entree)
        registre.async_update_entity(eid, area_id=piece.id)
        hass.states.async_set(eid, etat, attributs)
    appels = {(d, s): async_mock_service(hass, d, s) for d, s in (
        ("light", "turn_on"), ("climate", "set_temperature"), ("cover", "open_cover"), ("cover", "close_cover"))}
    return client, store, etage.floor_id, piece.id, appels


def _cle(entite):
    from custom_components.pc_parental.espace_personne import cle

    return cle(entite)


@banc
async def test_maison_sans_plan_et_gestes(hass, hass_storage, hass_client):
    client, store, _niveau, _piece, appels = await _maison(hass, hass_storage, hass_client)
    statut, rep = await _post(client, PLAN, PC)
    assert statut == 200
    niveau = next(n for n in rep["niveaux"] if n["nom"] == "Niveau 1")
    (piece,) = niveau["pieces"]
    # Rien de ce qui ouvre le lieu, aucun nom d'entité.
    assert sorted(a["genre"] for a in piece["appareils"]) == ["chauffage", "lampe", "volet"]
    texte = json.dumps(rep)
    assert not any(e in texte for e in ("light.a", "climate.a", "cover.", "lock.", "switch."))
    assert (await _post(client, GESTE, PC, appareil=_cle("light.a"), geste="allumer"))[0] == 200
    assert appels[("light", "turn_on")][-1].data["entity_id"] == "light.a"
    assert (await _post(client, GESTE, PC, appareil=_cle("climate.a"), geste="consigne", valeur=20.5))[0] == 200
    assert appels[("climate", "set_temperature")][-1].data == {"entity_id": "climate.a", "temperature": 20.5}
    assert (await _post(client, GESTE, PC, appareil=_cle("climate.a"), geste="consigne", valeur=40))[0] == 409
    assert (await _post(client, GESTE, PC, appareil=_cle("cover.volet"), geste="fermer"))[0] == 200
    for interdit in ("cover.portail", "cover.garage", "lock.porte", "switch.pompe", "light.inconnue"):
        assert (await _post(client, GESTE, PC, appareil=_cle(interdit), geste="ouvrir"))[0] in (404, 409), interdit
    assert not appels[("cover", "open_cover")] and len(appels[("cover", "close_cover")]) == 1
    # Voir sans commander.
    store.roles["parent"]["fonctions"].remove("entites_piloter")
    rep = (await _post(client, PLAN, PC))[1]
    assert not any(a["gestes"] for n in rep["niveaux"] for p in n["pieces"] for a in p["appareils"])
    assert (await _post(client, GESTE, PC, appareil=_cle("light.a"), geste="allumer"))[0] == 403
    for porte in (PLAN, GESTE):
        assert (await _post(client, porte, AUTRE))[0] == 403
        assert (await _post(client, porte, (PC[0], "", "faux")))[0] == 401


@banc
async def test_plan_qui_tourne(hass, hass_storage, hass_client):
    from custom_components.pc_parental import plan_lieu

    client, store, niveau, piece, _appels = await _maison(hass, hass_storage, hass_client)
    vue = plan_lieu.enregistrer(store, "", {"nom": "Haut", "niveau": niveau, "appareils": [PC[0]],
                                            "pieces": {piece: {"x": 50, "y": 50}}})
    n = (await _post(client, PLAN, PC))[1]["niveaux"]
    assert [x["nom"] for x in n] == ["Haut"] and "images" not in n[0] and n[0]["pieces"][0]["x"] == 50
    # Une image fixe : le WebP de l'accueil arrive en JPEG.
    d = plan_lieu.dossier(hass, vue)
    s = io.BytesIO(_jpg())
    await hass.async_add_executor_job(plan_lieu._poser_image, d, "eteint", s.getvalue())
    n = (await _post(client, PLAN, PC))[1]["niveaux"][0]
    assert (n["images"], n["tour"]) == (1, False)
    rep = (await _post(client, PLAN, PC, vue=vue, image=0))[1]
    assert base64.b64decode(rep["image"]).startswith(b"\xff\xd8")
    # Un tour : une place par image ; un fichier faux laisse la vue fixe.
    tour = d / "tour"
    tour.mkdir()
    for i in range(3):
        (tour / f"{i:02d}.jpg").write_bytes(_jpg((i * 40, 0, 0)))
    (tour / "tour.json").write_text(json.dumps({"pieces": {piece: [[10, 10], None]}}), encoding="utf-8")
    assert (await _post(client, PLAN, PC))[1]["niveaux"][0]["tour"] is False
    (tour / "tour.json").write_text(json.dumps({"pieces": {piece: [[10, 10], None, [30, 40]]}}), encoding="utf-8")
    n = (await _post(client, PLAN, PC))[1]["niveaux"][0]
    assert (n["images"], n["tour"]) == (3, True)
    assert json.loads((await _post(client, PLAN, PC, vue=vue, tour=True))[1]["tour"]) == {piece: [[10, 10], None, [30, 40]]}
    assert (await _post(client, PLAN, PC, vue=vue, image=2))[0] == 200
    for faux in ({"image": 3}, {"image": -1}, {"image": "x"}):
        assert (await _post(client, PLAN, PC, vue=vue, **faux))[0] == 404
    assert (await _post(client, PLAN, PC, vue="../..", image=0))[0] == 404
    # Aucune vue cochée pour ce PC : qui gère le lieu voit quand même le plan.
    store.plan_vues[vue]["appareils"] = []
    n = (await _post(client, PLAN, PC))[1]["niveaux"]
    assert [(x["id"], x["images"]) for x in n] == [(vue, 3)]
    assert (await _post(client, PLAN, PC, vue=vue, image=0))[0] == 200
    assert (await _post(client, PLAN, AUTRE, vue=vue, image=0))[0] == 403
    # Une autre vue cochée pour lui : il ne voit plus que celle-là.
    seule = plan_lieu.enregistrer(store, "", {"nom": "Bas", "niveau": niveau, "appareils": [PC[0]]})
    assert [x["id"] for x in (await _post(client, PLAN, PC))[1]["niveaux"]] == [seule]
    assert (await _post(client, PLAN, PC, vue=vue, image=0))[0] == 404
    shutil.rmtree(d, ignore_errors=True)


# ----------------------------------------------------------------------------- S'entraîner


@banc
async def test_entrainement_sans_minutes(hass, hass_storage, hass_client):
    from custom_components.pc_parental import questions as qz
    from custom_components.pc_parental.questions_http import _jour

    client, store = await _preparer(hass, hass_storage, hass_client)
    qz.regler(store, "person.sam", "cm1")
    suivi, paliers = json.dumps(qz.donnees(store)["suivi"]), qz.paliers(store, "person.sam")
    statut, rep = await _post(client, ENTRAINEMENT, AUTRE, op="commencer")
    assert statut == 200 and "limite" not in rep["serie"]["question"] and "attendu" not in json.dumps(rep)
    for _ in range(6):
        statut, rep = await _post(client, ENTRAINEMENT, AUTRE, op="repondre",
                                  jeton=rep["serie"]["question"]["jeton"], reponse="certainement pas")
        assert statut == 200 and rep["juste"] is False and rep["attendu"]
    assert rep["serie"]["erreurs"] == 6 and rep["resultats"]["aujourdhui"]["fausses"] == 6
    assert (await _post(client, ENTRAINEMENT, AUTRE, op="repondre", jeton="faux", reponse="1"))[0] == 409
    assert qz.statistiques(store, "person.sam", _jour())["aujourdhui"]["fausses"] == 6
    # Ni série bonus, ni minutes, ni questions rendues plus faciles en se trompant exprès.
    assert json.dumps(qz.donnees(store)["suivi"]) == suivi and qz.paliers(store, "person.sam") == paliers
    # Un PC partagé ne répond pas au nom de quelqu'un ; un rôle sans l'onglet non plus.
    store.pcs[AUTRE[0]]["partage"] = ["person.alex"]
    assert (await _post(client, ENTRAINEMENT, AUTRE, op="commencer"))[0] == 403
    assert (await _post(client, ENTRAINEMENT, PC, op="commencer"))[0] == 403


@banc
async def test_resultats_dans_la_supervision(hass, hass_storage, hass_client):
    from custom_components.pc_parental import questions as qz
    from custom_components.pc_parental.questions_http import _jour

    client, store = await _preparer(hass, hass_storage, hass_client)
    qz.regler(store, "person.sam", "cm1")
    qz.noter(store, "person.sam", {"theme": "Histoire", "niveau": "cm1"}, True, _jour())
    qz.noter(store, "person.sam", {"groupe": "tables", "niveau": "cm1"}, False, _jour())
    r = (await _post(client, "/api/pc_parental/parent", PC))[1]["resultats"]
    assert list(r) == ["person.sam"] and r["person.sam"]["aujourdhui"]["taux"] == 50
    assert {t["nom"] for t in r["person.sam"]["themes"]} == {"Histoire", "Tables"} and len(r["person.sam"]["courbe"]) == 7
    await _regler(client, role="parent", onglets=[{"id": "supervision", "actif": True, "blocs": ["demandes"]}])
    assert "resultats" not in (await _post(client, "/api/pc_parental/parent", PC))[1]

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
import re
import shutil

from code_gestion_test import AUTRE, BANC, DOMAIN, PC, TEL, _coord, _monter, _rodage, banc

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401
    from pytest_homeassistant_custom_component.common import MockConfigEntry, async_mock_service

ADMIN = "/api/pc_parental/reglages/admin"
PLAN = "/api/pc_parental/maison/plan"
GESTE = "/api/pc_parental/maison/geste"
TABLEAU = "/api/pc_parental/maison/tableau"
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
    # Des images nettes pour l'arrêt : celles qui existent, rangées au numéro qu'elles remplacent.
    (tour / "net-0.jpg").write_bytes(_jpg((1, 2, 3)))
    (tour / "tour.json").write_text(json.dumps({"pieces": {piece: [[10, 10], None, [30, 40]]},
                                                "nettes": {"2": 0, "1": 7, "9": 0}}), encoding="utf-8")
    net = (await _post(client, PLAN, PC))[1]["niveaux"][0]
    assert net["nettes"] == [2] and net["version"] != n["version"]
    rep = (await _post(client, PLAN, PC, vue=vue, nette=2))[1]
    assert base64.b64decode(rep["image"]) == _jpg((1, 2, 3))
    assert (await _post(client, PLAN, PC, vue=vue, nette=1))[0] == 404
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


# ----------------------------------------------------------------------------- Le tableau de bord


class _Reponse:
    def __init__(self, statut=200, octets=b"", lignes=None):
        self.status, self._octets, self._lignes, self.content_length = statut, octets, lignes, len(octets) or None
        self.content = self

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_a):
        return False

    def raise_for_status(self):
        import aiohttp

        if self.status >= 400:
            raise aiohttp.ClientError(str(self.status))

    async def json(self):
        return self._lignes

    async def read(self, _n=-1):
        return self._octets

    async def iter_chunked(self, n):
        for i in range(0, len(self._octets), n):
            yield self._octets[i:i + n]


@banc
async def test_tableau_mode_et_chauffage(hass, hass_storage, hass_client):
    client, store, _niveau, _piece, appels = await _maison(hass, hass_storage, hass_client)
    choisir = async_mock_service(hass, "input_select", "select_option")
    hass.states.async_set("input_select.mode", "Normal", {"options": ["Normal", "Absent"], "friendly_name": "Mode"})
    statut, rep = await _post(client, TABLEAU, PC)
    # Sans mode choisi par un administrateur, ni Frigate : rien d'inventé.
    assert statut == 200 and rep["mode"] is None and rep["enregistrements"] is None
    assert [(x["piece"], x["consigne"], x["gestes"]) for x in rep["chauffage"]] == [("Pièce A", 19.0, ["consigne"])]
    assert "climate." not in json.dumps(rep)
    assert (await _post(client, GESTE, PC, geste="mode", option="Absent"))[0] == 404
    for faux in ("light.a", "input_select.", "input_select.a b"):
        assert (await _regler(client, mode=faux))[0] == 400
    assert (await _regler(client, mode="input_select.mode"))[0] == 200
    rep = (await _post(client, TABLEAU, PC))[1]["mode"]
    assert (rep["options"], rep["choisi"], rep["piloter"]) == (["Normal", "Absent"], "Normal", True)
    assert (await _post(client, GESTE, PC, geste="mode", option="Absent"))[0] == 200
    assert choisir[-1].data == {"entity_id": "input_select.mode", "option": "Absent"}
    assert (await _post(client, GESTE, PC, geste="mode", option="Autre"))[0] == 404 and len(choisir) == 1
    # Sans le plan, le tableau ne commande que le chauffage.
    onglets = [{"id": "pc", "actif": True}, {"id": "tableau", "actif": True, "blocs": ["chauffage"]}, {"id": "maison", "actif": False}]
    assert (await _regler(client, role="parent", onglets=onglets))[0] == 200
    assert (await _post(client, GESTE, PC, appareil=_cle("climate.a"), geste="consigne", valeur=20))[0] == 200
    assert (await _post(client, GESTE, PC, appareil=_cle("light.a"), geste="allumer"))[0] == 404
    assert (await _post(client, GESTE, PC, geste="mode", option="Absent"))[0] == 404
    rep = (await _post(client, TABLEAU, PC))[1]
    assert rep["mode"] is None and rep["chauffage"]
    # Sans « Piloter » : on voit, on ne change rien. Sans « Gérer » : rien.
    assert (await _regler(client, role="parent", onglets=None))[0] == 200
    store.roles["parent"]["fonctions"] = [f for f in store.roles["parent"]["fonctions"] if f != "entites_piloter"]
    rep = (await _post(client, TABLEAU, PC))[1]
    assert rep["mode"]["piloter"] is False and rep["chauffage"][0]["gestes"] == []
    assert (await _post(client, GESTE, PC, geste="mode", option="Absent"))[0] == 403 and len(choisir) == 1
    assert (await _post(client, TABLEAU, AUTRE))[0] == 403
    assert (await _post(client, TABLEAU, (PC[0], "", "faux")))[0] == 401
    # Un onglet réglé avant la 2.5.12.120 n'avait rien à cocher : il montre tout.
    store.fenetre_pc["roles"]["parent"] = [{"id": "tableau", "nom": "", "actif": True, "blocs": []}]
    f = await _releve(client, PC)
    assert f["onglets"][0]["blocs"] == ["mode", "chauffage", "enregistrements", "pages", "lien"]


@banc
async def test_enregistrements(hass, hass_storage, hass_client, monkeypatch):
    from homeassistant.config_entries import ConfigEntryState

    from custom_components.pc_parental import tableau_pc

    client, _store = await _preparer(hass, hass_storage, hass_client)
    MockConfigEntry(domain="frigate", title="F", data={"url": "http://frigate.exemple:5000"},
                    state=ConfigEntryState.LOADED).add_to_hass(hass)
    demandes, video = [], b"\x00" * 600_000
    lignes = [
        {"id": "r1", "camera": "jardin", "severity": "alert", "start_time": 1000.4, "end_time": 1008.0,
         "data": {"objects": ["person", "person-verified", "chose"], "detections": ["1000.4-abc"]}},
        {"id": "r2", "camera": "allee_nord", "severity": "detection", "start_time": 2000.0, "end_time": None,
         "data": {"objects": ["car"], "detections": ["../../config"]}},
        {"id": "r3", "camera": "../x", "start_time": 1.0, "data": {}}, {"camera": "jardin"}, None]

    async def demander(_hass, _entree, chemin, params=None, delai=15):
        demandes.append(chemin)
        if chemin == "/api/review":
            return _Reponse(lignes=lignes)
        if chemin.endswith("thumbnail.jpg"):
            return _Reponse(octets=_jpg())
        return _Reponse(octets=video) if chemin.endswith(("clip.mp4", "preview.mp4")) else _Reponse(404)

    monkeypatch.setattr(tableau_pc, "_demander", demander)
    rep = (await _post(client, TABLEAU, PC))[1]
    liste = rep["enregistrements"]["liste"]
    # Le plus récent d'abord ; ni l'adresse de Frigate, ni ses identifiants ne partent.
    assert [(x["camera"], x["duree"], x["alerte"], x["image"]) for x in liste] == [("Allee nord", 0, False, False), ("Jardin", 8, True, True)]
    assert liste[1]["objets"].count(",") == 1 and "Chose" in liste[1]["objets"]
    assert not any(m in json.dumps(rep) for m in ("frigate", "1000.4", "allee_nord", "r1"))
    await _post(client, TABLEAU, PC)
    assert demandes.count("/api/review") == 1
    cle = liste[1]["cle"]
    assert base64.b64decode((await _post(client, TABLEAU, PC, vignette=cle))[1]["image"]).startswith(b"\xff\xd8")
    assert (await _post(client, TABLEAU, PC, vignette=liste[0]["cle"]))[0] == 404
    r = await client.post(TABLEAU, json={"id": PC[0], "secret": PC[2], "video": cle})
    assert r.status == 200 and r.content_type == "video/mp4" and await r.read() == video
    assert demandes[-1] == "/api/jardin/start/997/end/1011/clip.mp4"
    r = await client.post(TABLEAU, json={"id": PC[0], "secret": PC[2], "video": cle, "leger": True})
    assert r.status == 200 and demandes[-1].endswith("/preview.mp4")
    for faux in ({"video": "0123456789"}, {"video": "../x"}, {"vignette": ""}):
        assert (await _post(client, TABLEAU, PC, **faux))[0] == 404
    assert (await _post(client, TABLEAU, AUTRE, video=cle))[0] == 403
    # Frigate se tait un instant : la page garde ce qu'elle montrait.
    async def muet(*_a, **_k):
        raise TimeoutError

    monkeypatch.setattr(tableau_pc, "_demander", muet)
    hass.data[tableau_pc._CACHE]["a"] = 1e-9
    monkeypatch.setattr(tableau_pc, "GARDE_S", 0)
    assert len((await _post(client, TABLEAU, PC))[1]["enregistrements"]["liste"]) == 2
    r = await client.post(TABLEAU, json={"id": PC[0], "secret": PC[2], "video": cle})
    assert r.status == 404
    # Bloc décoché : ni liste, ni vidéo.
    onglets = [{"id": "tableau", "actif": True, "blocs": ["chauffage"]}]
    assert (await _regler(client, role="parent", onglets=onglets))[0] == 200
    assert (await _post(client, TABLEAU, PC))[1]["enregistrements"] is None
    assert (await _post(client, TABLEAU, PC, vignette=cle))[0] == 404


# ----------------------------------------------------------------------------- Les pages de Home Assistant


class _Tableau:
    def __init__(self, titre, vues, admin=False):
        self.config, self.vues = {"title": titre, "require_admin": admin}, vues

    async def async_load(self, _force):
        return {"views": self.vues}


async def _pages(hass, client):
    from types import SimpleNamespace

    from homeassistant.auth.const import GROUP_ID_USER

    alex = await hass.auth.async_create_user("Alex", group_ids=[GROUP_ID_USER])
    autre = await hass.auth.async_create_user("Autre", group_ids=[GROUP_ID_USER])
    hass.states.async_set("person.alex", "home", {"friendly_name": "Alex", "user_id": alex.id})
    for eid, etat, attributs in (
            ("sensor.eau", "51.26", {"friendly_name": "Eau", "unit_of_measurement": "°C"}),
            ("sensor.niveau", "30", {"unit_of_measurement": "%"}),
            ("number.pente", "1.2", {"friendly_name": "Pente", "min": 0.2, "max": 3.5, "step": 0.1}),
            ("select.regime", "Confort", {"friendly_name": "Régime", "options": ["Confort", "Réduit"]}),
            ("switch.pompe2", "on", {"friendly_name": "Pompe"}), ("switch.portail", "off", {"friendly_name": "Portail"}),
            ("button.purge", "unknown", {"friendly_name": "Purge"}), ("lock.entree", "locked", {}),
            ("climate.b", "heat", {"temperature": 19, "current_temperature": 18.5, "min_temp": 7, "max_temp": 25})):
        hass.states.async_set(eid, etat, attributs)
    cartes = [
        {"type": "markdown", "content": "## Bonjour **{{ states('sensor.niveau') }}**\n<details><summary>x</summary>caché</details>"},
        {"type": "tile", "entity": "sensor.eau"}, {"type": "gauge", "entity": "sensor.niveau", "max": 60},
        {"type": "tile", "entity": "number.pente", "features": [{"type": "numeric-input"}]},
        {"type": "entities", "entities": ["select.regime", {"entity": "switch.portail"}, "lock.entree"]},
        {"type": "tile", "entity": "switch.pompe2", "tap_action": {"action": "toggle", "confirmation": True}},
        {"type": "tile", "entity": "button.purge"}, {"type": "thermostat", "entity": "climate.b"},
        {"type": "custom:chose-inconnue"}, {"type": "markdown", "content": "{{ 1/0 }}"},
        {"type": "conditional", "conditions": [{"entity": "select.regime", "state": "Réduit"}], "card": {"type": "markdown", "content": "non"}},
        {"type": "tile", "entity": "sensor.niveau", "name": "Pas pour Alex", "visibility": [{"condition": "user", "users": [autre.id]}]},
        {"type": "history-graph", "hours_to_show": 24, "entities": ["sensor.eau"]}]
    vues = [{"title": "Aperçu", "path": "apercu", "type": "sections", "sections": [
                {"cards": [{"type": "heading", "heading": "Chaudière"}, *cartes]}]},
            {"title": "Privé", "path": "prive", "visible": [{"user": autre.id}], "cards": [{"type": "tile", "entity": "number.pente"}]},
            {"title": "Lecture", "path": "lecture", "cards": [{"type": "tile", "entity": "number.pente"}]}]
    hass.data["lovelace"] = SimpleNamespace(dashboards={
        None: _Tableau("x", []), "tableau-a": _Tableau("Tableau A", vues), "tableau-admin": _Tableau("Admin", vues, True),
        "tableau-autre": _Tableau("Autre", vues)})
    assert (await _regler(client, pages=["tableau-a", "tableau-admin", "tableau-parti"]))[0] == 200


@banc
async def test_pages_de_home_assistant(hass, hass_storage, hass_client):
    client, store, _niveau, _piece, appels = await _maison(hass, hass_storage, hass_client)
    await _pages(hass, client)
    poser = async_mock_service(hass, "number", "set_value")
    choisir, presser = async_mock_service(hass, "select", "select_option"), async_mock_service(hass, "button", "press")
    couper = async_mock_service(hass, "switch", "turn_off")
    for faux in ("tableau-a", ["A b"], ["../x"], [f"p{i}" for i in range(7)]):
        assert (await _regler(client, pages=faux))[0] == 400
    # Un tableau réservé aux administrateurs, ou disparu, n'est pas proposé.
    assert (await _post(client, TABLEAU, PC))[1]["pages"] == [{"id": "tableau-a", "nom": "Tableau A"}]
    assert (await _post(client, PLAN, PC))[1]["pages"] == [{"id": "tableau-a", "nom": "Tableau A"}]
    statut, rep = await _post(client, TABLEAU, PC, page="tableau-a")
    page = json.loads(rep["page"])
    assert statut == 200 and [v["id"] for v in page["vues"]] == ["apercu", "lecture"] and page["autres"] == 1
    (section,) = page["sections"]
    assert section["titre"] == "Chaudière"
    lignes = section["lignes"]
    assert lignes[0] == {"genre": "note", "texte": "Bonjour 30"}
    par_nom = {x["nom"]: x for x in lignes if x.get("nom")}
    assert "Pas pour Alex" not in par_nom and "non" not in [x.get("texte") for x in lignes]
    assert par_nom["Eau"]["valeur"].startswith("51") and par_nom["Eau"]["genre"] == "valeur"
    assert next(x for x in lignes if x.get("part"))["part"] == 0.5
    assert {n: par_nom[n]["genre"] for n in ("Pente", "Régime", "Portail", "Pompe", "Purge")} == {
        "Pente": "nombre", "Régime": "choix", "Portail": "valeur", "Pompe": "bascule", "Purge": "bouton"}
    assert par_nom["Pompe"]["confirmer"] is True and par_nom["Pente"]["pas"] == 0.1
    assert next(x for x in lignes if x["genre"] == "courbe")["vide"] is True
    # Ni entité, ni page d'un autre.
    assert not re.search(r"\b(sensor|number|select|switch|lock|button|climate)\.", json.dumps(rep))
    for faux in ("tableau-admin", "tableau-autre", "tableau-parti", ""):
        assert (await _post(client, TABLEAU, PC, page=faux))[0] == 404
    assert (await _post(client, TABLEAU, PC, page="tableau-a", vue="prive"))[1]["page"].count('"vue": "apercu"') == 1
    assert json.loads((await _post(client, TABLEAU, PC, page="tableau-a", vue="lecture"))[1]["page"])["sections"][0]["lignes"][0]["genre"] == "valeur"

    async def geste(eid, quoi, vue="apercu", **corps):
        return (await _post(client, GESTE, PC, page="tableau-a", vue=vue, appareil=_cle(eid), geste=quoi, **corps))[0]

    assert await geste("number.pente", "nombre", valeur=1.3) == 200 and poser[-1].data == {"entity_id": "number.pente", "value": 1.3}
    assert poser[-1].context.user_id == hass.states.get("person.alex").attributes["user_id"]
    assert await geste("number.pente", "nombre", valeur=9) == 409 and await geste("number.pente", "nombre", valeur="x") == 400
    assert await geste("number.pente", "nombre", vue="lecture", valeur=1.3) == 404 and len(poser) == 1
    assert await geste("select.regime", "choisir", option="Réduit") == 200 and choisir[-1].data["option"] == "Réduit"
    assert await geste("select.regime", "choisir", option="Autre") == 404
    assert await geste("switch.pompe2", "basculer", valeur=False) == 200 and couper
    assert await geste("button.purge", "appuyer") == 200 and presser
    assert await geste("climate.b", "consigne", valeur=20) == 200 and appels[("climate", "set_temperature")]
    for eid, quoi in (("switch.portail", "basculer"), ("lock.entree", "basculer"), ("light.a", "basculer"), ("number.pente", "appuyer")):
        assert await geste(eid, quoi, valeur=True) == 404, eid
    # Voir sans régler ; bloc décoché ; rôle sans « Gérer ».
    store.roles["parent"]["fonctions"].remove("entites_piloter")
    rep = json.loads((await _post(client, TABLEAU, PC, page="tableau-a"))[1]["page"])
    assert {x["genre"] for x in rep["sections"][0]["lignes"]} <= {"note", "valeur", "courbe"}
    assert await geste("number.pente", "nombre", valeur=1.3) == 403
    assert (await _regler(client, role="parent", onglets=[{"id": "tableau", "actif": True, "blocs": ["mode"]}]))[0] == 200
    assert (await _post(client, TABLEAU, PC, page="tableau-a"))[0] == 404 and (await _post(client, TABLEAU, PC))[1]["pages"] == []
    assert (await _post(client, TABLEAU, AUTRE, page="tableau-a"))[0] == 403


@banc
async def test_allume_eteint_et_doublons(hass, hass_storage, hass_client):
    from homeassistant.helpers import device_registry as dr, entity_registry as er

    client, _store, _niveau, piece, _appels = await _maison(hass, hass_storage, hass_client)
    registre = er.async_get(hass)
    entree = hass.config_entries.async_entries("essai")[0]
    d = dr.async_get(hass).async_get_or_create(config_entry_id=entree.entry_id, identifiers={("essai", "p")}, name="Cafetière")
    dr.async_get(hass).async_update_device(d.id, area_id=piece)
    prise = registre.async_get_or_create("switch", "essai", "p", device_id=d.id, has_entity_name=True, config_entry=entree).entity_id
    voyant = registre.async_get_or_create("switch", "essai", "p2", device_id=d.id, has_entity_name=True,
                                 original_name="Voyant", config_entry=entree).entity_id
    registre.async_get_or_create("binary_sensor", "essai", "f", suggested_object_id="fenetre", config_entry=entree)
    for eid, etat, attributs in ((prise, "on", {"friendly_name": "Cafetière"}), (voyant, "on", {}),
                                 ("binary_sensor.fenetre", "on", {"friendly_name": "Fenêtre", "device_class": "window"})):
        if eid == "binary_sensor.fenetre":
            registre.async_update_entity(eid, area_id=piece)
        hass.states.async_set(eid, etat, attributs)
    (p,) = next(n for n in (await _post(client, PLAN, PC))[1]["niveaux"] if n["nom"] == "Niveau 1")["pieces"]
    lus = {x["nom"]: (x["genre"], x["allume"], x["gestes"]) for x in p["appareils"]}
    assert lus["Cafetière"] == ("prise", True, []) and lus["Fenêtre"] == ("contact", True, []) and len(lus) == 5
    assert (await _post(client, GESTE, PC, appareil=_cle(prise), geste="eteindre"))[0] == 404
    from custom_components.pc_parental.maison_pc import _sans_doublon

    tele, ecran = ({"cle": c, "nom": n, "genre": g, "allume": a, "la": True} for c, n, g, a in
                   (("a", "Télé", "lecteur", False), ("b", "télé", "ecran", True)))
    assert [(x["cle"], x["allume"]) for x in _sans_doublon([tele, ecran])] == [("a", True)]


@banc
async def test_cameras_en_direct(hass, hass_storage, hass_client, monkeypatch):
    from custom_components.pc_parental import direct_pc, plan_lieu

    client, store, niveau, _piece, _appels = await _maison(hass, hass_storage, hass_client)
    n = 0

    async def image(_hass, camera, _largeur):
        nonlocal n
        n += 1
        if camera == "camera.muette":
            raise direct_pc.HomeAssistantError
        return b"\xff\xd8" + str(n).encode()

    monkeypatch.setattr(direct_pc, "_capturer", image)
    monkeypatch.setattr(direct_pc, "CADENCE_MOSAIQUE", 0.01)
    monkeypatch.setattr(direct_pc, "DROIT_S", 0)
    for c in ("jardin", "muette", "ailleurs"):
        hass.states.async_set(f"camera.{c}", "idle", {"friendly_name": c.capitalize()})
    hass.states.async_set("binary_sensor.jardin_personne", "on")
    # Le mode « jamais » ou « à la détection » d'une vue est pour les télés : la fenêtre a quand même la caméra.
    vue = plan_lieu.enregistrer(store, "", {"nom": "Dehors", "niveau": niveau, "cameras_mode": "jamais",
                                            "cameras": {"camera.jardin": "binary_sensor.jardin_personne", "camera.muette": ""}})
    cams = (await _post(client, PLAN, PC))[1]["niveaux"][0]["cameras"]
    assert [(c["nom"], c["la"], c["vu"]) for c in cams] == [("Jardin", True, True), ("Muette", True, False)]
    for faux in ([], "x", [_cle("camera.ailleurs")], ["../x"]):
        assert (await _post(client, PLAN, PC, direct=faux))[0] == 404
    assert (await _post(client, PLAN, AUTRE, direct=[_cle("camera.jardin")]))[0] == 403
    statut, rep = await _post(client, PLAN, PC, direct=[c["cle"] for c in cams])
    assert statut == 200 and "camera." not in json.dumps(rep)
    r = await client.get(rep["chemin"], headers={direct_pc.ENTETE: rep["jeton"]})
    assert r.status == 200
    vues = set()
    for _ in range(4):
        cle, longueur = (await r.content.readline()).split()
        octets = await r.content.readexactly(int(longueur))
        vues.add((cle.decode(), bool(octets)))
    assert vues == {(_cle("camera.jardin"), True), (_cle("camera.muette"), False)}
    # Un jeton ne sert qu'une fois ; la caméra retirée du plan arrête le direct en route.
    assert (await client.get(rep["chemin"], headers={direct_pc.ENTETE: rep["jeton"]})).status == 403
    assert (await client.get(rep["chemin"])).status == 403
    store.plan_vues[vue]["cameras"] = {"camera.ailleurs": ""}
    await r.content.read()
    assert r.content.at_eof() and not hass.data[direct_pc._DIRECTS]["ouverts"]
    # Aucune caméra mise dans une vue : celles sans pièce se voient partout.
    store.plan_vues[vue]["cameras"] = {}
    er_cams = (await _post(client, PLAN, PC))[1]["niveaux"][0]["cameras"]
    assert er_cams == []  # hors du registre de Home Assistant : pas devinées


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

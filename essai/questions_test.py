"""Questions bonus (2.5.12.43) : une série de bonnes réponses donne du temps, tout se décide dans Home Assistant.

    python -m pytest essai/questions_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import json
import time
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace

import pytest

from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, ENFANT2, PARENT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)
from pytest_homeassistant_custom_component.common import MockConfigEntry

JOUR = "2026-12-20"


def _store():
    from custom_components.pc_parental import questions as qz

    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "ce1")
    return qz, store


def _attendu(qz, store, personne="person.demandeur_1"):
    return qz.donnees(store)["suivi"][personne]["serie"]["question"]["attendu"][0]


def test_reglages_refuses():
    qz, store = _store()
    for mauvais in (("demandeur_1", "ce1"), ("person.x", "licence"), ("person.x", "ce1", "plus_tard"),
                    ("person.x", "ce1", "immediat", 0), ("person.x", "ce1", "immediat", 10, 30, 20)):
        with pytest.raises(ValueError):
            qz.regler(store, *mauvais)
    qz.regler(store, "person.demandeur_1", "")
    assert qz.reglage(store, "person.demandeur_1") is None


def test_paliers_de_calcul():
    """2.5.12.79 : les calculs montent doucement ; jamais deux nombres à deux chiffres (décision de l'auteur)."""
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "cm1")
    qz.regler(store, "person.demandeur_2", "3e")
    # Additions acquises dès la 6e ; tables : tout le monde commence au palier 1.
    assert qz.paliers(store, "person.demandeur_1") == {"+": 1, "x": 1}
    assert qz.paliers(store, "person.demandeur_2") == {"+": 5, "x": 1}
    un = qz.calculs("cm1", "x", 1)
    assert {q["texte"] for q in un} >= {"2 × 3", "3 × 2", "5 × 10", "7 × 5"} and "7 × 8" not in {q["texte"] for q in un}
    assert all(int(q["texte"].split(" + ")[0]) + int(q["texte"].split(" + ")[1]) <= 10 for q in qz.calculs("cm1", "+", 1))
    for p in range(1, qz.PALIER_MAX + 1):
        for q in qz.calculs("3e", "x", p):
            a, b = (int(x) for x in q["texte"].split(" × "))
            assert min(a, b) < 10 or {a, b} & {10, 100}, q["texte"]
        # Une seule aide par palier : une méthode, pas un résultat.
        assert len({q.get("aide", "") for q in qz.calculs("cm1", "x", p)}) == 1
    # Les opérations de la banque n'arrivent qu'au palier 5 de leur échelle.
    pool = qz.reserve(store, "person.demandeur_1")
    assert not any(q.get("echelle") and q["groupe"] == "banque" for q in pool)
    assert any(q.get("echelle") == "+" and q["groupe"] == "banque" for q in qz.reserve(store, "person.demandeur_2"))
    # Montée à 17 justes sur 20, descente sous 5 justes sur 10.
    for _ in range(19):
        qz.avancer(store, "person.demandeur_1", "x", True)
    assert qz.palier(store, "person.demandeur_1", "x") == 1
    assert qz.avancer(store, "person.demandeur_1", "x", True) == 2
    for _ in range(10):
        qz.avancer(store, "person.demandeur_1", "x", False)
    assert qz.palier(store, "person.demandeur_1", "x") == 1
    # Une réponse notée fait avancer l'échelle de sa question ; le Décideur peut forcer un palier.
    qz.noter(store, "person.demandeur_1", {"niveau": "cm1", "groupe": "tables", "theme": "calcul", "echelle": "+"}, True, JOUR)
    assert qz.donnees(store)["paliers"]["person.demandeur_1"]["+"]["h"] == [1]
    assert qz.donnees(store)["stats"]["person.demandeur_1"][JOUR] == {"cm1|calcul": [1, 0]}
    assert qz.forcer_palier(store, "person.demandeur_1", "x", 4) == 4
    assert qz.statistiques(store, "person.demandeur_1", JOUR)["paliers"] == {"+": 1, "x": 4}
    with pytest.raises(ValueError):
        qz.forcer_palier(store, "person.demandeur_1", "x", 6)
    assert qz.charger({"paliers": qz.donnees(store)["paliers"]})["paliers"]["person.demandeur_1"]["x"]["p"] == 4


def test_banque_calcul_de_tete():
    """Décision de l'auteur (22/12) : ni 61 × 48 ni 8 864 + 799 dans la banque, à aucun niveau."""
    import re

    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    n = lambda x: float(re.sub(r"\s", "", x).replace(",", "."))  # noqa: E731
    for niveau in qz.NIVEAUX:
        for q in qz.integree(niveau):
            if not (m := qz._OPERATION.match(q["texte"])):
                continue
            op = m.group(1)
            gauche, droite = q["texte"].removesuffix(" = ?").split(f" {op} ")
            a, b = n(gauche), n(droite)
            if op == "×":
                assert min(a, b) < 10 or {a, b} & {10, 100, 1000}, q["texte"]
            elif op in "+\u2212" and a == int(a) and b == int(b):
                assert a < 1000 and b < 100, q["texte"]


def test_aide_notion_jusqu_a_ce_qu_elle_soit_acquise():
    """2.5.12.79 : la règle s'affiche à côté de la question, puis disparaît quand le thème est acquis."""
    from datetime import datetime

    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    # Aucune aide de la banque ne contient la réponse écrite de sa question.
    for niveau in qz.NIVEAUX:
        for q in qz.integree(niveau):
            if q.get("aide") and q["theme"] != "Grammaire" and any(c.isalpha() for c in q["reponses"][0]):
                assert q["reponses"][0].lower() not in q["aide"].lower(), q["texte"]
    # Le mémo d'analyse est le même pour toutes les questions d'un niveau : il ne désigne aucun groupe.
    gram = {q["aide"] for q in qz.integree("6e") if q["theme"] == "Grammaire"}
    assert len(gram) == 1 and "COI" in next(iter(gram))
    assert any(q["theme"] == "Grammaire" and "sujet du verbe" in q["texte"] for q in qz.integree("cm1"))
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "cm1", integree=False)
    instant = datetime(2026, 12, 22, 10, 0).timestamp()
    serie = {"vues": []}
    q = qz._tirer(store, "person.demandeur_1", serie, instant)
    assert q["aide"] and qz.public({"question": q}, 10)["question"]["aide"] == q["aide"]
    theme = q["theme"]
    for _ in range(qz.AIDE_REPONSES):
        qz.noter(store, "person.demandeur_1", {"niveau": "cm1", "groupe": "tables", "theme": theme}, True, "2026-12-22")
    assert not qz.aide_utile(store, "person.demandeur_1", theme, "2026-12-22")
    assert qz.aide_utile(store, "person.demandeur_1", theme, "2027-01-20")  # oubliée après 14 jours sans pratique
    # 2.5.12.81 : la leçon illustrée (aire, phrase…) part avec l'aide, en image, jamais avec des nombres de question.
    illustrees = [q for q in qz.integree("6e") if q.get("aide_image")]
    assert {q["aide_image"] for q in illustrees} >= {"l-rectangle.png", "l-phrase.png"}
    assert all(qz.image(q["aide_image"]) for q in illustrees)
    q = dict(illustrees[0], jeton="j", attendu=["x"])
    vue = qz.public({"question": q}, 10)["question"]
    assert vue["aide_image"] == qz.image(q["aide_image"]) and vue["aide_image_type"] == "png"
    del q["aide"]
    assert "aide_image" not in qz.public({"question": q}, 10)["question"]  # sans aide (notion acquise), pas d'image


def test_serie_gagnee_sans_reponse_envoyee():
    qz, store = _store()
    t = 1000.0
    serie = qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    vue = qz.public(serie, 10)
    # jamais la réponse (2.5.12.67 : + le temps ; 2.5.12.79 : + le thème et l'aide, une règle générale)
    assert set(vue["question"]) <= {"jeton", "texte", "limite", "lecture", "theme", "aide"}
    assert {"jeton", "texte", "limite", "lecture"} <= set(vue["question"])
    for i in range(10):
        jeton = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]["jeton"]
        t += 3
        res = qz.repondre(store, "person.demandeur_1", jeton, f" {_attendu(qz, store)} ", t, JOUR)
        assert res["juste"]
    assert res["fin"] == "gagne"
    assert qz.accorder(store, "person.demandeur_1", JOUR) == 10
    assert qz.reste(store, "person.demandeur_1", JOUR) == 20


def test_anti_triche():
    qz, store = _store()
    t = 1000.0
    qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    jeton = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]["jeton"]
    with pytest.raises(qz.Refus) as e:
        qz.repondre(store, "person.demandeur_1", jeton, _attendu(qz, store), t + 0.5, JOUR)
    assert e.value.cle == "trop_vite"
    with pytest.raises(qz.Refus):
        qz.repondre(store, "person.demandeur_1", "faux-jeton", "4", t + 5, JOUR)
    # Trop tard : comptée fausse, même juste.
    res = qz.repondre(store, "person.demandeur_1", jeton, _attendu(qz, store), t + qz.DELAI_MAX + 1, JOUR)
    assert not res["juste"] and res["expiree"]
    # Un jeton ne sert qu'une fois.
    with pytest.raises(qz.Refus):
        qz.repondre(store, "person.demandeur_1", jeton, "4", t + qz.DELAI_MAX + 5, JOUR)
    # 2.5.12.50 : plus de série perdue ni de pause ; une erreur reprend une bonne réponse (jamais sous zéro).
    t += qz.DELAI_MAX + 10
    for _ in range(2):
        q = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]
        t += 2
        res = qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0], t, JOUR)
    assert res["serie"]["bonnes"] == 2
    for _ in range(5):
        jeton = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]["jeton"]
        t += 2
        res = qz.repondre(store, "person.demandeur_1", jeton, "pas un nombre", t, JOUR)
        assert res["fin"] is None
    assert res["serie"]["bonnes"] == 0 and res["serie"]["erreurs"] >= 5
    qz.commencer(store, "person.demandeur_1", t + 1, JOUR, None)


def test_plafond_et_lendemain():
    qz, store = _store()
    qz.regler(store, "person.demandeur_1", "ce1", objectif=1, minutes=20, plafond=30)
    assert qz.accorder(store, "person.demandeur_1", JOUR) == 20
    assert qz.accorder(store, "person.demandeur_1", JOUR) == 10
    with pytest.raises(qz.Refus) as e:
        qz.commencer(store, "person.demandeur_1", 1.0, JOUR, None)
    assert e.value.cle == "plafond"
    assert qz.reste(store, "person.demandeur_1", "2026-12-21") == 30


def test_banque_saisie_csv():
    qz, store = _store()
    qz.regler(store, "person.demandeur_1", "cm2", tables=False, integree=False)
    qid = qz.ajouter(store, "Capitale de l'Italie ?", ["Rome"], ["cm2"])
    qz.ajouter(store, "Pluriel de cheval ?", "chevaux", personnes=["person.demandeur_2"])
    assert [q["id"] for q in qz.reserve(store, "person.demandeur_1")] == [qid]  # sans la banque intégrée
    assert qz.normaliser(" RÔME ") == qz.normaliser("rome") and qz.normaliser("2,5") == "2.5"
    texte = qz.exporter(store)
    assert texte.splitlines()[0] == "niveaux;personnes;question;reponses;faux;image;theme;explication"
    autre = SimpleNamespace()
    assert qz.importer(autre, texte + "licence;;Faux niveau;x\n;;Sans cible;y\n") == (2, [4, 5])
    assert len(qz.donnees(autre)["banque"]) == 2
    qz.activer(store, qid, False)
    assert qz.reserve(store, "person.demandeur_1") == []
    with pytest.raises(qz.Refus) as e:
        qz.commencer(store, "person.demandeur_1", 1.0, JOUR, None)
    assert e.value.cle == "vide"


def test_mode_avance():
    from custom_components.pc_parental import questions as qz

    moment = datetime(2026, 12, 20, 17, 55)

    class Magasin:
        def planning_locked(self, pc, m):
            return pc["ferme"]

        def next_change(self, pc, m):
            return m + timedelta(minutes=pc["fin_dans"])

    pcs = [{"id": "a", "ferme": True, "fin_dans": 5}, {"id": "b", "ferme": True, "fin_dans": 60}, {"id": "c", "ferme": False, "fin_dans": 3}]
    raison, cibles = qz.possible(Magasin(), pcs, "avance", 10, moment, time.time())
    assert raison is None and [p["id"] for p in cibles] == ["a"]
    assert qz.possible(Magasin(), pcs[1:], "avance", 10, moment, time.time())[0] == "hors_creneau"
    assert qz.possible(Magasin(), pcs, "immediat", 10, moment, time.time()) == (None, pcs)
    verrou = [{**pcs[0], "override": {"mode": "locked", "until": time.time() + 600}}]
    assert qz.possible(Magasin(), verrou, "immediat", 10, moment, time.time())[0] == "verrou"
    # Mode avance : une fermeture posée par une automatisation, qui finit dans 8 min, compte comme une coupure.
    bientot = [{"id": "d", "ferme": False, "fin_dans": 0, "override": {"mode": "locked", "until": time.time() + 480}}]
    assert qz.possible(Magasin(), bientot, "avance", 10, moment, time.time())[1] == bientot
    loin = [{"id": "e", "ferme": False, "fin_dans": 0, "override": {"mode": "locked", "until": time.time() + 3600}}]
    assert qz.possible(Magasin(), loin, "avance", 10, moment, time.time())[0] == "hors_creneau"
    sans_fin = [{"id": "f", "ferme": False, "fin_dans": 0, "override": {"mode": "locked", "until": 0}}]
    assert qz.possible(Magasin(), sans_fin, "avance", 10, moment, time.time())[0] == "hors_creneau"
    ouvert = [{"id": "g", "ferme": True, "fin_dans": 5, "override": {"mode": "unlocked", "until": time.time() + 600}}]
    assert qz.possible(Magasin(), ouvert, "avance", 10, moment, time.time())[0] == "hors_creneau"


async def test_parcours_appareil(hass, hass_storage, hass_client, monkeypatch):
    from custom_components.pc_parental import questions as qz

    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "TEL-LOU", ENFANT["secret"], person="person.lou", platform="android", type="telephone"),
        }}}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    coord = hass.data[DOMAIN][entree.entry_id]
    client = await hass_client()
    url = "/api/pc_parental/questions"
    auth = {"id": "e1", "secret": ENFANT["secret"]}

    r = await client.post(url, json={**auth, "op": "etat"})
    assert (await r.json())["actif"] is False
    assert (await client.post(url, json={"id": "e1", "secret": "faux", "op": "etat"})).status == 401

    # Réglage par l'administrateur (vue du tableau).
    admin = "/api/pc_parental/questions/admin"
    r = await client.post(admin, json={"op": "regler", "personne": "person.lou", "niveau": "ce2", "objectif": 2, "minutes": 10, "max": 30})
    assert r.status == 200, await r.text()
    d = await r.json()
    assert d["personnes"][0]["reglage"]["niveau"] == "ce2"

    d = await (await client.post(url, json={**auth, "op": "etat"})).json()
    assert d["actif"] and d["possible"] and "2" in d["retour"]
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    assert "attendu" not in str(d)
    horloge = [time.time()]
    monkeypatch.setattr(qz, "maintenant", lambda: horloge[0])
    for _ in range(2):
        horloge[0] += 3
        jeton = d["serie"]["question"]["jeton"]
        d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": jeton, "reponse": _attendu(qz, coord.store, "person.lou")})).json()
        assert d["juste"]
    assert d["fin"] == "gagne" and d["minutes"] == 10
    pc = coord.store.pcs["e1"]
    assert pc["override"]["mode"] == "unlocked" and pc["override"]["until"] > time.time() + 500

    # Fermé par une règle : plus rien à gagner.
    pc["override"] = {"mode": "locked", "until": time.time() + 3600}
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    assert d["error"] == "verrou" and d["retour"]

    # Export.
    d = await (await client.post(admin, json={"op": "exporter"})).json()
    assert d["csv"].startswith("niveaux;")

    # Le service (automatisations, administrateurs).
    r = await hass.services.async_call(DOMAIN, "questions_regler", {"personne": "person.lou", "niveau": "cm2", "mode": "avance"},
                                       blocking=True, return_response=True)
    assert r["reglage"]["mode"] == "avance" and r["reglage"]["niveau"] == "cm2"
    await hass.services.async_call(DOMAIN, "questions_regler", {"personne": "person.lou", "niveau": ""}, blocking=True)
    assert qz.reglage(coord.store, "person.lou") is None


def test_bloc_du_releve():
    from custom_components.pc_parental import questions_http as qh

    qz, store = _store()
    store.pcs = {}
    pc = {"id": "e1", "person": "person.demandeur_1"}
    store.modules = {}
    assert qh.pour_releve(store, {"id": "e2"}) is None
    b = qh.pour_releve(store, pc)
    assert b["mode"] == "immediat" and b["reste"] == 30
    # La personne n'a aucun appareil (store.pcs vide) : rien à gagner.
    assert b["possible"] is False and b["raison"] == "aucun_appareil"


# ------------------------------------------------------------------ 2.5.12.46 : QCM, images, banque intégrée, « par_bonne »


def test_banque_integree_et_revision():
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    for niveau in ("cm1", "cm2", "6e", "5e", "4e", "3e", "2nde"):
        banque = qz.integree(niveau)
        assert len(banque) >= 500, niveau  # 2.5.12.48 : au moins 500 QCM par classe
        assert len({q["id"] for q in banque}) == len(banque), niveau  # identifiants uniques, tous fichiers confondus
        for q in banque:
            # La bonne réponse n'est jamais parmi les mauvais choix, et chaque image citée existe.
            assert q["reponses"][0] not in q["faux"] and len(q["faux"]) >= 2, q
            assert len(set(q["faux"])) == len(q["faux"]), q
            assert not q["image"] or qz.image(q["image"]), q["image"]
            assert q["theme"], q
            assert 0 < len(q["explication"]) <= qz.EXPLICATION_MAX, q  # le « pourquoi » de chaque réponse
    # L'espagnol (LV2) commence en 5e ; l'anglais dès le CM1.
    assert not any(q["theme"] == "Espagnol" for n in ("cm1", "cm2", "6e") for q in qz.integree(n))
    assert any(q["theme"] == "Anglais" for q in qz.integree("cm1"))
    assert qz.niveaux_vus("3e", True) == ["cm1", "cm2", "6e", "5e", "4e", "3e"]
    assert qz.niveaux_vus("ce2", True) == ["cp", "ce1", "ce2"]
    assert qz.niveaux_vus("5e", False) == ["5e"]
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "3e")
    assert qz.reglage(store, "person.demandeur_1")["revision"] is True  # révision par défaut en 3e
    ids = {q["id"] for q in qz.reserve(store, "person.demandeur_1")}
    assert any(i.startswith("i-6e-") for i in ids) and any(i.startswith("i-3e-") for i in ids)
    qz.regler(store, "person.demandeur_1", "6e", integree=False, tables=False)
    assert qz.reglage(store, "person.demandeur_1")["revision"] is False
    assert qz.reserve(store, "person.demandeur_1") == []
    # Les noms d'images sont neutres : jamais la réponse dans le nom.
    assert all(qz.NOM_IMAGE.match(n) for n in qz._IMAGES)


def test_qcm_et_image_sans_reponse_envoyee():
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "6e", tables=False, integree=False)
    qid = qz.ajouter(store, "Capitale de l'Italie ?", "Rome", ["6e"], faux="Milan|Naples|rome", image="6e-a.png",
                     theme="Géographie")
    fiche = next(q for q in qz.donnees(store)["banque"] if q["id"] == qid)
    assert fiche["faux"] == ["Milan", "Naples"]  # « rome » = la bonne réponse, écartée
    with pytest.raises(ValueError):
        qz.ajouter(store, "Q ?", "a", ["6e"], image="../secret.png")
    vu_image = vu_choix = False
    t = 1000.0
    for _ in range(40):
        serie = qz.commencer(store, "person.demandeur_1", t, JOUR, None)
        vue = qz.public(serie, 10)["question"]
        assert "attendu" not in vue and "reponses" not in vue
        q = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]
        assert vue.get("choix") and q["attendu"][0] in vue["choix"]
        vu_choix = True
        if vue.get("image"):
            vu_image = True
            assert vue["image_type"] == "png" and len(vue["image"]) > 100
        t += 3
        qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0], t, JOUR)
        qz.donnees(store)["suivi"]["person.demandeur_1"].pop("serie", None)
    assert vu_choix and vu_image
    # CSV : colonnes faux, image, thème ; l'ancien format (4 colonnes) passe encore.
    texte = qz.exporter(store)
    assert texte.splitlines()[0] == "niveaux;personnes;question;reponses;faux;image;theme;explication"
    assert "Milan|Naples;6e-a.png;Géographie" in texte
    assert qz.importer(store, "cm2;;Combien de pattes a une araignée ?;8")[0] == 1
    assert qz.importer(store, "cm2;;Combien de pattes a un insecte ?;6;4|8;;Sciences")[0] == 1


def test_tables_ne_noient_pas_la_banque():
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "6e")
    serie = {"vues": []}
    tables = sum(qz._tirer(store, "person.demandeur_1", serie, 0.0)["id"].startswith("x") for _ in range(400))
    assert 40 < tables < 170  # environ un quart


def test_tirage_par_theme():
    """2.5.12.48 : le vocabulaire (des milliers de mots) ne noie pas les autres matières."""
    from collections import Counter

    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "3e", tables=False)
    serie = {"vues": []}
    themes = Counter(qz._tirer(store, "person.demandeur_1", serie, 0.0)["theme"] for _ in range(1200))
    assert {"Maths", "Français", "Anglais", "Espagnol", "Histoire", "Géographie", "Sciences", "EMC"} <= set(themes)
    # Sans pondération, l'anglais et l'espagnol feraient plus des deux tiers des tirages.
    assert themes["Anglais"] + themes["Espagnol"] < 0.45 * 1200
    assert themes["Histoire"] > 0.06 * 1200  # 2.5.12.79 : un thème de plus (Grammaire)


def test_revision_garde_la_moitie_au_niveau():
    """2.5.12.73 : en 3e avec la révision, la moitié des questions (hors tables) reste de 3e."""
    from collections import Counter

    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "3e", tables=False, revision=True)
    serie = {"vues": []}
    niveaux = Counter(qz._tirer(store, "person.demandeur_1", serie, 0.0)["niveau"] for _ in range(800))
    assert 0.4 * 800 < niveaux["3e"] < 0.6 * 800, niveaux
    assert {"cm1", "cm2", "6e", "5e", "4e"} <= set(niveaux)


def test_toutes_les_matieres_au_programme():
    """Chaque niveau du CM1 à la 2nde a au moins 300 questions intégrées, dans toutes les matières attendues."""
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    for niveau in ("cm1", "cm2", "6e", "5e", "4e", "3e", "2nde"):
        fiches = qz.integree(niveau)
        themes = {q["theme"] for q in fiches}
        attendus = {"Maths", "Français", "Anglais", "Histoire", "Géographie", "Sciences", "EMC"}
        if niveau in ("5e", "4e", "3e", "2nde"):
            attendus.add("Espagnol")
        if niveau in ("cm1", "6e", "3e", "2nde"):
            attendus |= {"SVT", "Technologie", "Culture générale", "Conjugaison"}
        assert attendus <= themes, (niveau, attendus - themes)
        assert len(fiches) >= 300, (niveau, len(fiches))


def test_tables_un_a_dix_des_le_cm1():
    from custom_components.pc_parental import questions as qz

    # 2.5.12.79 : les tables de 1 à 10 au palier 3 (et au palier 5, mélangées).
    for p in (3, qz.PALIER_MAX):
        ids = {q["id"] for q in qz.calculs("cm1", "x", p)}
        assert {f"x{a}x{b}" for a in range(1, 11) for b in range(1, 11)} <= ids


def test_mode_par_bonne():
    from custom_components.pc_parental import questions as qz

    moment = datetime(2026, 12, 21, 13, 5)
    maintenant = 10_000.0

    class Magasin:
        def planning_locked(self, pc, m):
            return pc["ferme"]

        def next_change(self, pc, m):
            return m + timedelta(minutes=pc["fin_dans"])

    loin = [{"id": "a", "ferme": False, "fin_dans": 0, "override": {"mode": "locked", "until": maintenant + 55 * 60}}]
    assert qz.possible(Magasin(), loin, "par_bonne", 1, moment, maintenant) == (None, loin)
    assert qz.fin_coupure(Magasin(), loin[0], moment, maintenant) == maintenant + 55 * 60
    plage = [{"id": "b", "ferme": True, "fin_dans": 120}]
    assert qz.fin_coupure(Magasin(), plage[0], moment, maintenant) == maintenant + 7200
    sans_fin = [{"id": "c", "ferme": False, "fin_dans": 0, "override": {"mode": "locked", "until": 0}}]
    assert qz.possible(Magasin(), sans_fin, "par_bonne", 1, moment, maintenant)[0] == "hors_creneau_par_bonne"
    ouvert = [{"id": "d", "ferme": False, "fin_dans": 0}]
    assert qz.possible(Magasin(), ouvert, "par_bonne", 1, moment, maintenant)[0] == "hors_creneau_par_bonne"

    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "cm2", "par_bonne", minutes=2, plafond=60, integree=False)
    fin = maintenant + 55 * 60
    assert qz.crediter(store, "person.demandeur_1", JOUR, fin) == 2
    assert qz.crediter(store, "person.demandeur_1", JOUR, fin + 30) == 4  # même coupure (à la minute près)
    assert qz.credit(store, "person.demandeur_1", fin) == 4
    assert qz.crediter(store, "person.demandeur_1", JOUR, fin + 3600) == 6  # 2.5.12.70 : l'avance vaut pour la personne (chaque appareil), quelle que soit la fin
    assert qz.reste(store, "person.demandeur_1", JOUR) == 54
    # Pas d'objectif en mode « par_bonne » : la série continue tant qu'on répond juste.
    t = 1000.0
    qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    for _ in range(15):
        t += 3
        q = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]
        res = qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0], t, JOUR)
        assert res["juste"] and res["fin"] is None


async def test_parcours_par_bonne_et_image(hass, hass_storage, hass_client, monkeypatch):
    import base64

    from custom_components.pc_parental import questions as qz

    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "PC-LOU", ENFANT["secret"], person="person.lou", platform="windows", type="pc"),
        }}}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    coord = hass.data[DOMAIN][entree.entry_id]
    client = await hass_client()
    url, admin = "/api/pc_parental/questions", "/api/pc_parental/questions/admin"
    auth = {"id": "e1", "secret": ENFANT["secret"]}
    horloge = [time.time()]
    monkeypatch.setattr(qz, "maintenant", lambda: horloge[0])

    r = await client.post(admin, json={"op": "regler", "personne": "person.lou", "niveau": "6e", "mode": "par_bonne",
                                       "minutes": 5, "max": 60})
    d = await r.json()
    assert r.status == 200, d
    assert d["integree"]["6e"] >= 30 and d["personnes"][0]["reglage"]["mode"] == "par_bonne"
    # Ouvert : rien à avancer.
    d = await (await client.post(url, json={**auth, "op": "etat"})).json()
    assert d["possible"] is False and d["raison"] == "hors_creneau_par_bonne"
    # Fermé par une règle jusqu'à dans 12 min : 3 bonnes réponses de 5 min le rattrapent.
    pc = coord.store.pcs["e1"]
    pc["override"] = {"mode": "locked", "until": horloge[0] + 12 * 60}
    d = await (await client.post(url, json={**auth, "op": "etat"})).json()
    assert d["possible"] and d["retour"]
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    assert d["serie"]["progres"] and d["serie"]["objectif"] == 0
    for i in range(3):
        horloge[0] += 3
        q = qz.donnees(coord.store)["suivi"]["person.lou"]["serie"]["question"]
        d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": q["jeton"], "reponse": q["attendu"][0]})).json()
        assert d["juste"], d
        if i < 2:
            assert d["fin"] == "" and d["retour"] and d["serie"]["question"]
    assert d["fin"] == "gagne" and d["minutes"] == 15
    assert pc["override"]["mode"] == "unlocked"
    assert qz.credit(coord.store, "person.lou", horloge[0] + 12 * 60) == 0
    # Une image envoyée depuis le tableau : PNG accepté, nom neutre ; autre chose refusé.
    png = (qz.DOSSIER_INTEGREE / "images" / "6e-a.png").read_bytes()
    r = await client.post(admin, json={"op": "image", "donnees": "data:image/png;base64," + base64.b64encode(png).decode()})
    d = await r.json()
    assert r.status == 200 and d["nom"].startswith("a-") and d["nom"].endswith(".png") and qz.image(d["nom"])
    r = await client.post(admin, json={"op": "image", "donnees": base64.b64encode(b"<svg/>").decode()})
    assert r.status == 400 and (await r.json())["error"] == "image"
    # 2.5.12.54 : l'avance gagnée rouvre à l'heure dite, sans attendre une autre bonne réponse.
    from custom_components.pc_parental import ecran_verrou, questions_http as qzh

    pc["override"] = {"mode": "locked", "until": horloge[0] + 12 * 60}
    fin_verrou = pc["override"]["until"]
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    for _ in range(2):
        horloge[0] += 3
        q = qz.donnees(coord.store)["suivi"]["person.lou"]["serie"]["question"]
        d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": q["jeton"], "reponse": q["attendu"][0]})).json()
        assert d["juste"] and d["fin"] == "", d
    assert pc["override"]["mode"] == "locked"
    # L'écran annonce l'heure gagnée (10 min d'avance), pas celle du verrou.
    etat = coord.store.evaluate(pc)
    assert ecran_verrou.pour_releve(coord.store, pc, etat)["reouverture"] == int(fin_verrou) - 10 * 60
    assert not qzh.rattraper(hass, coord.store)  # pas encore l'heure
    assert pc["override"]["mode"] == "locked"
    horloge[0] = fin_verrou - 10 * 60 + 5
    assert qzh.rattraper(hass, coord.store)
    assert pc["override"]["mode"] == "unlocked"
    assert qz.credit(coord.store, "person.lou", fin_verrou) == 0


def test_statistiques_par_personne():
    """2.5.12.48 : chaque réponse corrigée est comptée par jour, niveau et thème (jamais le texte ni la réponse)."""
    from custom_components.pc_parental import questions as qz

    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "6e", "par_bonne", minutes=1, plafond=240, revision=False)
    t = 1000.0
    qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    justes = fausses = 0
    for i in range(10):
        t += 3
        q = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]
        bonne = i % 5 != 0  # 2 fausses sur 10 : la série continue (3 erreurs la perdraient)
        res = qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0] if bonne else "zzz", t, JOUR)
        justes, fausses = justes + bonne, fausses + (not bonne)
        assert res["juste"] is bonne
    s = qz.statistiques(store, "person.demandeur_1", JOUR)
    assert s["aujourdhui"]["justes"] == justes == 8 and s["aujourdhui"]["fausses"] == fausses == 2
    assert s["periode"]["taux"] == 80 and s["tout"]["total"] == 10 and s["depuis"] == JOUR
    assert set(s["periode"]["niveaux"]) == {"6e"}
    assert sum(v["justes"] + v["fausses"] for v in s["periode"]["themes"].values()) == 10
    assert len(s["courbe"]) == 30 and s["courbe"][-1] == {"jour": JOUR, "justes": 8, "fausses": 2}
    brut = json.dumps(qz.donnees(store)["stats"])
    assert "×" not in brut and "zzz" not in brut  # ni énoncé ni réponse dans les statistiques
    # Relu depuis le magasin ; les jours trop vieux tombent.
    relu = qz.charger({"stats": qz.donnees(store)["stats"]})
    assert relu["stats"]["person.demandeur_1"][JOUR]
    p = qz.donnees(store)["stats"]["person.demandeur_1"]
    for i in range(qz.STATS_JOURS + 5):
        p[f"2020-01-{i:04d}"] = {"6e|Maths": [1, 0]}
    qz.noter(store, "person.demandeur_1", {"niveau": "6e", "theme": "Maths"}, True, JOUR)
    assert len(p) == qz.STATS_JOURS and JOUR in p
    # Une personne sans réponse : tout à zéro, taux inconnu.
    vide = qz.statistiques(store, "person.inconnue", JOUR)
    assert vide["tout"]["total"] == 0 and vide["tout"]["taux"] is None and vide["depuis"] == ""


def test_par_bonne_une_erreur_reprend_une_minute():
    """2.5.12.50 : en « par_bonne », une erreur reprend les minutes d'une bonne réponse, jamais sous zéro."""
    from custom_components.pc_parental import questions as qz

    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "cm1", "par_bonne", minutes=1, plafond=60)
    fin = 50_000.0
    qz.crediter(store, "person.demandeur_1", JOUR, fin)
    qz.crediter(store, "person.demandeur_1", JOUR, fin)
    assert qz.debiter(store, "person.demandeur_1", JOUR, fin) == 1
    assert qz.reste(store, "person.demandeur_1", JOUR) == 59
    assert qz.debiter(store, "person.demandeur_1", JOUR, fin) == 0
    assert qz.debiter(store, "person.demandeur_1", JOUR, fin) == 0
    assert qz.reste(store, "person.demandeur_1", JOUR) == 60
    assert qz.debiter(store, "person.demandeur_1", JOUR, fin + 3600) == 0  # rien à reprendre


def test_explication_seulement_apres_la_reponse():
    """2.5.12.56 : chaque question porte un « pourquoi », jamais envoyé avant la réponse, rendu avec la correction."""
    qz, store = _store()
    qz.regler(store, "person.demandeur_1", "cm2", tables=False, integree=False)
    qz.ajouter(store, "Rayon 5 cm : diamètre ?", ["10 cm"], ["cm2"], faux=["2,5 cm", "25 cm"],
               explication="Le diamètre vaut 2 fois le rayon : 5 × 2 = 10 cm.")
    t = 1000.0
    serie = qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    assert "explication" not in str(qz.public(serie, 10))
    jeton = qz.donnees(store)["suivi"]["person.demandeur_1"]["serie"]["question"]["jeton"]
    res = qz.repondre(store, "person.demandeur_1", jeton, "25 cm", t + 3, JOUR)
    assert not res["juste"] and res["attendu"] == "10 cm"
    assert res["explication"] == "Le diamètre vaut 2 fois le rayon : 5 × 2 = 10 cm."
    # Tables : une façon de retrouver le produit.
    assert qz._x_table(9, 7) == "9 fois, c'est 10 fois moins 1 fois : 7 × 10 − 7 = 70 − 7 = 63."
    assert "56" in qz._x_table(7, 8)
    # Export / import CSV : la colonne explication fait l'aller-retour.
    autre = SimpleNamespace()
    assert qz.importer(autre, qz.exporter(store)) == (1, [])
    assert qz.donnees(autre)["banque"][0]["explication"].startswith("Le diamètre")


def test_widget_questions_de_l_accueil():
    """2.5.12.60 : /veille envoie, par personne qui a répondu, les compteurs du jour et des 7 jours (widget de la télé)."""
    from custom_components.pc_parental import questions as qz
    from custom_components.pc_parental import veille

    store = SimpleNamespace(pcs={"a": {"person": "person.demandeur_1"}, "b": {"person": "person.demandeur_2"},
                                 "c": {"person": "person.commun"}},
                            est_ecran_commun=lambda p: p == "person.commun")
    jour = veille.dt_util.now().strftime("%Y-%m-%d")
    for juste in (True, True, True, False):
        qz.noter(store, "person.demandeur_1", {"niveau": "6e", "theme": "Maths"}, juste, jour)
    qz.noter(store, "person.commun", {"niveau": "6e", "theme": "Maths"}, True, jour)
    hass = SimpleNamespace(states=SimpleNamespace(get=lambda eid: SimpleNamespace(name="Lou") if eid == "person.demandeur_1" else None))
    sortie = veille._questions(hass, SimpleNamespace(store=store))
    # Personne sans réponse et écran commun : absents ; jamais de texte de question.
    assert sortie == [{"prenom": "Lou", "jour": {"justes": 3, "total": 4, "taux": 75},
                       "semaine": {"justes": 3, "total": 4, "taux": 75}}]


def test_temps_limite_selon_niveau_et_question():
    """2.5.12.67 : de 30 s à 10 s selon le niveau et la question ; réglable par personne ; hors temps = fausse."""
    from custom_components.pc_parental import questions as qz

    table = {"groupe": "tables", "texte": "7 × 8"}
    courte = {"groupe": "integree", "texte": "Capitale de l'Italie ?", "choix": ["Rome", "Milan", "Naples", "Turin"],
              "niveau": "cm1"}
    longue = {"groupe": "integree", "texte": "x" * 200, "choix": ["a" * 40] * 4, "image": "g.png", "niveau": "3e"}
    assert qz.limite({"niveau": "cm1"}, table) == 19 and qz.limite({"niveau": "3e"}, table) == 14
    # 2.5.12.76-77 : le temps suit la difficulté du calcul (11 × 12 en 3e n'est pas un réflexe de 10 s).
    assert qz.effort_calcul("7 × 8") == 0 and qz.effort_calcul("4,6 × 10") == 0
    assert qz.effort_calcul("12 × 3") == 5 == qz.effort_calcul("150 × 30 = ?")
    assert qz.effort_calcul("11 × 12") == 10 == qz.effort_calcul("61 × 48 = ?")
    assert qz.effort_calcul("123 × 456 et 789 ÷ 12") == qz.CHRONO_CALCUL_MAX
    grande = {"groupe": "tables", "texte": "11 × 12"}
    assert qz.limite({"niveau": "3e"}, grande) == 24 > qz.limite({"niveau": "3e"}, table)
    calcul = {"groupe": "integree", "texte": "22 × 13 = ?", "choix": ["286", "276", "296", "266"], "niveau": "3e"}
    assert qz.limite({"niveau": "3e"}, calcul) == qz.limite({"niveau": "3e"}, {**calcul, "texte": "2 × 3 = ?"}) + 10
    assert qz.limite({"niveau": "cm1"}, courte) > qz.limite({"niveau": "3e"}, courte) >= 10
    assert qz.limite({"niveau": "3e"}, longue) == 30  # long à lire, avec une figure : plafonné à 30 s
    for niveau in qz.NIVEAUX:
        for q in (table, courte, longue, {"groupe": "perso", "texte": "?"}):
            assert 10 <= qz.limite({"niveau": niveau}, q) <= 30
    assert qz.limite({"niveau": "cm1", "chrono": -1}, courte) == 0
    assert qz.limite({"niveau": "cm1", "chrono": 12}, longue) == 12
    assert qz.limite({"niveau": "3e", "chrono": 60}, courte) == 60
    store = SimpleNamespace()
    with pytest.raises(ValueError):
        qz.regler(store, "person.demandeur_1", "cm1", "immediat", chrono=61)
    qz.regler(store, "person.demandeur_1", "cm1", "immediat", objectif=5, chrono=10)
    t = 1000.0
    serie = qz.commencer(store, "person.demandeur_1", t, JOUR, None)
    q = serie["question"]
    vue = qz.public(serie, 5)["question"]
    assert vue["limite"] == 10 and vue["lecture"] == 0 and "attendu" not in vue
    # Juste mais trop tard (10 s + 3 s de marge dépassées) : fausse, et la suivante laisse le temps de lire.
    res = qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0], t + 14, JOUR)
    assert res["juste"] is False and res["hors_temps"] is True
    q2 = res["serie"]["question"]
    assert q2["lecture"] == qz.LECTURE_APRES_ERREUR
    # Dans le temps de lecture + limite : comptée.
    res = qz.repondre(store, "person.demandeur_1", q2["jeton"], q2["attendu"][0], t + 14 + 6 + 10, JOUR)
    assert res["juste"] is True and res["hors_temps"] is False
    # Réponse vide envoyée à la fin du compte à rebours : hors temps.
    q3 = res["serie"]["question"]
    assert q3["lecture"] == 0
    res = qz.repondre(store, "person.demandeur_1", q3["jeton"], "", t + 40, JOUR)
    assert res["hors_temps"] is True and res["juste"] is False
    # Sans limite : jamais hors temps.
    qz.regler(store, "person.demandeur_1", "cm1", "immediat", objectif=5, chrono=-1)
    serie = qz.commencer(store, "person.demandeur_1", 5000.0, JOUR, None)
    q = serie["question"]
    assert "limite" not in qz.public(serie, 5)["question"]
    res = qz.repondre(store, "person.demandeur_1", q["jeton"], q["attendu"][0], 5000.0 + 200, JOUR)
    assert res["juste"] is True and res["hors_temps"] is False


async def test_avance_par_appareil_et_verrou_repose_chaque_heure(hass, hass_storage, hass_client, monkeypatch):
    """2.5.12.70 : l'avance vaut pour chaque appareil fermé (sa propre fin) ; la règle qui repose le même verrou
    chaque heure (fin décalée d'une minute) ne l'efface pas et ne referme pas un appareil rouvert par les questions."""
    from custom_components.pc_parental import questions as qz
    from custom_components.pc_parental import questions_http as qzh

    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "PC-LOU", ENFANT["secret"], person="person.lou", platform="windows", type="pc"),
            "e2": _fiche("e2", "TEL-LOU", "s" * 32, person="person.lou", platform="android", type="telephone"),
        }}}
    hass.states.async_set("person.lou", "home", {"friendly_name": "Lou"})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    coord = hass.data[DOMAIN][entree.entry_id]
    client = await hass_client()
    url = "/api/pc_parental/questions"
    auth = {"id": "e1", "secret": ENFANT["secret"]}
    debut = time.time()
    horloge = [debut]
    monkeypatch.setattr(qz, "maintenant", lambda: horloge[0])
    qz.regler(coord.store, "person.lou", "6e", "par_bonne", minutes=5, plafond=240)
    pc, tel = coord.store.pcs["e1"], coord.store.pcs["e2"]
    pc["override"] = {"mode": "locked", "until": debut + 120 * 60}
    tel["override"] = {"mode": "locked", "until": debut + 10 * 60}
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    for _ in range(3):
        horloge[0] += 3
        q = qz.donnees(coord.store)["suivi"]["person.lou"]["serie"]["question"]
        d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": q["jeton"], "reponse": q["attendu"][0]})).json()
        assert d["juste"], d
    # 15 min d'avance : le téléphone (fin dans 10 min) rouvre, le PC (fin dans 2 h) non ; la série du PC continue.
    assert tel["override"]["mode"] == "unlocked" and pc["override"]["mode"] == "locked"
    assert d["fin"] == "" and d["serie"]["question"]
    assert qz.credit(coord.store, "person.lou") == 15
    # La règle repose le verrou du PC à l'heure suivante avec une fin décalée de 50 s : l'avance reste.
    await hass.services.async_call(DOMAIN, "lock", {"pc": "PC-LOU", "minutes": 119}, blocking=True)
    assert qz.credit(coord.store, "person.lou") == 15
    # L'heure gagnée du PC arrive : il rouvre au tour du coordinateur, l'avance est soldée.
    horloge[0] = pc["override"]["until"] - 15 * 60 + 5
    assert qzh.rattraper(hass, coord.store)
    assert pc["override"]["mode"] == "unlocked" and pc["override"]["questions"]
    assert qz.credit(coord.store, "person.lou") == 0
    # La règle de l'heure ne le referme pas (même coupure) ; un verrou plus long, si.
    await hass.services.async_call(DOMAIN, "lock", {"pc": "PC-LOU", "minutes": 110}, blocking=True)
    assert pc["override"]["mode"] == "unlocked"
    await hass.services.async_call(DOMAIN, "lock", {"pc": "PC-LOU", "minutes": 600}, blocking=True)
    assert pc["override"]["mode"] == "locked"


def test_tirage_adaptatif_suit_les_points_faibles(monkeypatch):
    """2.5.12.74 : une matière souvent ratée ces 14 derniers jours sort plus souvent ; uniforme si coupé."""
    import random
    from collections import Counter
    from datetime import datetime

    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "6e", tables=False)
    assert qz.reglage(store, "person.demandeur_1")["adaptatif"] is True
    instant = datetime(2026, 12, 22, 10, 0).timestamp()
    jour = "2026-12-22"
    for _ in range(20):
        qz.noter(store, "person.demandeur_1", {"niveau": "6e", "theme": "Maths"}, False, jour)
        qz.noter(store, "person.demandeur_1", {"niveau": "6e", "theme": "Histoire"}, True, jour)
    f = qz.facteurs_adaptatifs(store, "person.demandeur_1", jour)
    assert f["Maths"] == qz.ADAPT_MAX and qz.ADAPT_MIN <= f["Histoire"] < 0.7
    faibles = qz.points_faibles(store, "person.demandeur_1", jour)
    assert faibles[0]["theme"] == "Maths" and faibles[0]["taux"] == 0
    assert all(x["theme"] != "Histoire" for x in faibles)  # aucune erreur : pas un point faible
    assert qz.statistiques(store, "person.demandeur_1", jour)["faibles"] == faibles

    # Tirage à graine fixe : le vrai rapport est voisin de 2, un tirage libre passait parfois sous 1,8 sans défaut du code.
    monkeypatch.setattr(qz, "_ALEA", random.Random(20261222))

    def maths(adaptatif: bool) -> int:
        qz.regler(store, "person.demandeur_1", "6e", tables=False, adaptatif=adaptatif)
        serie = {"vues": []}
        return Counter(qz._tirer(store, "person.demandeur_1", serie, instant)["theme"] for _ in range(1500))["Maths"]

    assert maths(True) > 1.8 * maths(False)
    # Hors de la fenêtre de 14 jours, les vieilles erreurs ne comptent plus.
    assert qz.facteurs_adaptatifs(store, "person.demandeur_1", "2027-01-10") == {}


def test_pause_fixe_midi_borne_et_soiree_prolongee(monkeypatch):
    """2.5.12.83 (l'auteur) : pause fixe de 18 h à 21 h (on y répond, le temps sert plus tard), réouverture de midi
    au plus 1 h avant 14 h, et la nuit (minuit) repoussée d'au plus 1 h 30 par les bonnes réponses."""
    from custom_components.pc_parental import planner, questions as qz, questions_http as qh

    tous = [True] * 7
    regles = [
        {"id": 1, "name": "Nuit", "start": 0, "end": 10 * 3600, "weekdays": tous, "portee": "session",
         "fixe": True, "report_max": 90},
        {"id": 3, "name": "Midi", "start": 12 * 3600, "end": 14 * 3600, "weekdays": tous, "portee": "session",
         "avance_max": 60},
        {"id": 2, "name": "Pause", "start": 18 * 3600, "end": 21 * 3600, "weekdays": tous, "portee": "session",
         "fixe": True},
    ]
    horloge = {"t": datetime(2026, 12, 23, 19, 0)}
    base = 1_800_000_000.0

    def ts(m):
        return base + (m - datetime(2026, 12, 23)).total_seconds()

    class Magasin:
        def __init__(self):
            self.pcs = {"a": {"id": "a", "person": "person.demandeur_1", "override": None}}

        def planning_locked(self, pc, m):
            return planner.is_locked(regles, m)

        def next_change(self, pc, m):
            return planner.next_change(regles, m)

        def fixe_en_cours(self, pc, m):
            return planner.fixe_en_cours(regles, m)

        def avance_max(self, pc, m):
            return planner.avance_max(regles, m)

        def report_en_cours(self, pc, m):
            return planner.report_en_cours(regles, m)

        def ajouter_temps(self, pc, minutes):
            fin = ts(horloge["t"]) + float(minutes) * 60
            pc["override"] = {"mode": "unlocked", "until": fin}
            return fin

    monkeypatch.setattr(qz, "maintenant", lambda: ts(horloge["t"]))
    monkeypatch.setattr(qh.dt_util, "now", lambda: horloge["t"])
    store = Magasin()
    qz.regler(store, "person.demandeur_1", "3e", "par_bonne", minutes=1, plafond=240)
    pc = store.pcs["a"]
    moment = horloge["t"]
    # Pendant la pause fixe : on peut répondre, mais rien ne raccourcit la pause.
    assert qz.fin_coupure(store, pc, moment, ts(moment)) is None
    assert qz.possible(store, [pc], "par_bonne", 1, moment, ts(moment)) == (None, [pc])
    for _ in range(100):
        qz.crediter(store, "person.demandeur_1", JOUR, 0)
    assert qh._rouvrir(store, "person.demandeur_1") == (0.0, [])
    assert qz.credit(store, "person.demandeur_1") == 100  # gardée pour la nuit
    # 21 h : la pause finit, l'avance attend minuit.
    horloge["t"] = datetime(2026, 12, 23, 22, 0)
    assert qh._rouvrir(store, "person.demandeur_1") == (0.0, [])
    assert qz.credit(store, "person.demandeur_1") == 100
    # Minuit : la nuit commence 1 h 30 plus tard au plus (100 min gagnées, 90 permises).
    horloge["t"] = datetime(2026, 12, 24, 0, 0, 20)
    fin, rouverts = qh._rouvrir(store, "person.demandeur_1")
    assert rouverts == ["a"] and fin == ts(datetime(2026, 12, 24, 1, 30))
    assert qz.credit(store, "person.demandeur_1") == 0  # consommée
    # Midi : 75 bonnes réponses, la réouverture ne passe pas avant 13 h.
    pc["override"] = None
    horloge["t"] = datetime(2026, 12, 24, 12, 50)
    for _ in range(75):
        qz.crediter(store, "person.demandeur_1", "2026-12-24", 0)
    assert qh._rouvrir(store, "person.demandeur_1") == (0.0, [])
    horloge["t"] = datetime(2026, 12, 24, 13, 0, 5)
    fin, rouverts = qh._rouvrir(store, "person.demandeur_1")
    assert rouverts == ["a"] and abs(fin - ts(datetime(2026, 12, 24, 14, 0))) < 60
    # Une réouverture gagnée par les questions ne passe pas la pause fixe.
    assert planner.fixe_en_cours(regles, datetime(2026, 12, 24, 18, 30))
    assert not planner.fixe_en_cours(regles, datetime(2026, 12, 24, 21, 0))


def test_heure_affichee_suit_le_sens_de_la_plage():
    """2.5.12.104 (l'auteur) : le soir, les bonnes réponses repoussent la fermeture ; le matin et à midi, elles avancent
    la réouverture. L'heure annoncée est celle qui sera appliquée."""
    from custom_components.pc_parental import planner

    tous = [True] * 7
    regles = [
        {"id": 1, "name": "Nuit", "start": 0, "end": 10 * 3600, "weekdays": tous, "fixe": True, "report_max": 90},
        {"id": 2, "name": "Matin", "start": 10 * 3600, "end": 12 * 3600, "weekdays": tous, "fixe": True},
        {"id": 3, "name": "Midi", "start": 12 * 3600, "end": 14 * 3600, "weekdays": tous, "avance_max": 60},
        {"id": 4, "name": "Pause", "start": 18 * 3600, "end": 21 * 3600, "weekdays": tous, "fixe": True},
    ]
    soir, fin_soir = datetime(2026, 12, 29, 19, 0), datetime(2026, 12, 29, 21, 0)
    assert planner.reouverture_avancee(regles, soir, fin_soir, 115) == fin_soir
    assert planner.fermeture_repoussee(regles, soir, 0) == datetime(2026, 12, 30, 0, 0)
    assert planner.fermeture_repoussee(regles, soir, 20) == datetime(2026, 12, 30, 0, 20)
    assert planner.fermeture_repoussee(regles, soir, 115) == datetime(2026, 12, 30, 1, 30)
    # Sans report, rien n'est promis.
    assert planner.fermeture_repoussee([{**r, "report_max": 0} for r in regles], soir, 20) is None
    # Matin et midi : la réouverture avance, au plus tôt à 13 h, et la fermeture ne bouge pas.
    fin_midi = datetime(2026, 12, 29, 14, 0)
    for moment in (datetime(2026, 12, 29, 10, 30), datetime(2026, 12, 29, 12, 30)):
        assert planner.reouverture_avancee(regles, moment, fin_midi, 33) == datetime(2026, 12, 29, 13, 27)
        assert planner.reouverture_avancee(regles, moment, fin_midi, 115) == datetime(2026, 12, 29, 13, 0)
        assert planner.fermeture_repoussee(regles, moment, 33) is None
    # Sans borne, l'avance ne mord pas sur la plage fixe du matin.
    libres = [{**r, "avance_max": 0} for r in regles]
    assert planner.reouverture_avancee(libres, datetime(2026, 12, 29, 10, 30), fin_midi, 200) == datetime(2026, 12, 29, 12, 0)


async def test_ecran_et_questions_pendant_la_pause_du_soir(hass, hass_storage, hass_client, freezer):
    """2.5.12.104 : 115 min gagnées pendant la pause fixe. L'écran annonçait 19 h 05, il doit dire 21 h, et les
    questions annoncer la fermeture repoussée à 1 h 30."""
    from custom_components.pc_parental import ecran_verrou, textes
    from custom_components.pc_parental import questions as qz
    from custom_components.pc_parental import questions_http as qzh

    await hass.config.async_set_time_zone("Europe/Paris")
    freezer.move_to("2026-12-29T18:00:00+00:00")  # 19 h à Paris
    tous = [True] * 7
    regles = [
        {"id": 1, "name": "Nuit", "start": 0, "end": 36000, "weekdays": tous, "enabled": True, "fixe": True, "report_max": 90},
        {"id": 2, "name": "Pause", "start": 64800, "end": 75600, "weekdays": tous, "enabled": True, "fixe": True},
    ]
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "pcs": {
            "e1": _fiche("e1", "PC-LOU", ENFANT["secret"], person="person.lou", platform="windows", type="pc", rules=regles)}}}
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    store = hass.data[DOMAIN][entree.entry_id].store
    pc = store.pcs["e1"]
    qz.regler(store, "person.lou", "3e", "par_bonne", minutes=1, plafond=240)
    qz.poser_avance(store, "person.lou", 115)
    ecran = ecran_verrou.pour_releve(store, pc, store.evaluate(pc), "fr", hass=hass)
    assert ecran["reouverture"] == datetime(2026, 12, 29, 20, 0, tzinfo=UTC).timestamp()
    fermeture = datetime(2026, 12, 30, 0, 30, tzinfo=UTC).timestamp()
    bloc = qzh.pour_releve(store, pc, "fr")
    assert bloc["fermeture"] == fermeture and "reouverture" not in bloc
    assert textes.heure(fermeture, "fr") in bloc["aide"] and "fermeture" in bloc["aide"]
    d = await (await (await hass_client()).post("/api/pc_parental/questions",
                                               json={"id": "e1", "secret": ENFANT["secret"], "op": "commencer", "langue": "fr"})).json()
    assert "fermeture repoussée" in d["serie"]["progres"], d


async def test_annonce_de_fermeture_compte_l_avance_gagnee(hass, hass_storage, hass_client, freezer):
    """2.5.12.106 : à 23 h 52, 115 min gagnées et une nuit qui se repousse de 90 min au plus. Le compte à rebours
    annonçait minuit ; la fermeture est à 1 h 30, partout où elle s'affiche, et l'appareil reste ouvert à minuit."""
    from custom_components.pc_parental import ecran_verrou, parent, preavis
    from custom_components.pc_parental import questions as qz

    await hass.config.async_set_time_zone("Europe/Paris")
    freezer.move_to("2026-12-29T22:52:00+00:00")  # 23 h 52 à Paris
    tous = [True] * 7
    regles = [{"id": 1, "name": "Nuit", "start": 0, "end": 36000, "weekdays": tous, "enabled": True, "fixe": True, "report_max": 90}]
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True, "warn_minutes": 10, "pcs": {
            "e1": _fiche("e1", "PC-LOU", ENFANT["secret"], person="person.lou", platform="windows", type="pc", rules=regles)}}}
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    client = await hass_client()
    await client.post("/api/pc_parental/poll", json=ENFANT)  # le premier relevé peut recharger Vision
    await hass.async_block_till_done()
    coord = hass.data[DOMAIN][entree.entry_id]
    store = coord.store
    pc = store.pcs["e1"]
    minuit = datetime(2026, 12, 29, 23, 0, tzinfo=UTC).timestamp()
    maintenant = coord.local_now().replace(tzinfo=None)
    # Sans minutes gagnées, l'annonce de minuit reste.
    assert preavis.fermeture(store, pc, maintenant)[0] == minuit
    assert ecran_verrou.agenda(store, pc, store.evaluate(pc), "fr")["fermetures"][0]["debut"] == minuit

    qz.regler(store, "person.lou", "3e", "par_bonne", minutes=1, plafond=240)
    qz.poser_avance(store, "person.lou", 115)
    assert preavis.fermeture(store, pc, maintenant)[0] == minuit + 90 * 60
    r = await (await client.post("/api/pc_parental/poll", json=ENFANT)).json()
    assert not {k: r[k] for k in ("warn", "preavis", "fermeture_prevue") if r.get(k)}
    fermetures = ecran_verrou.agenda(store, pc, store.evaluate(pc), "fr")["fermetures"]
    # Une seule nuit est repoussée : l'avance ne sert qu'une fois.
    assert [f["debut"] for f in fermetures[:2]] == [minuit + 90 * 60, minuit + 86400]
    assert parent._fiche(hass, coord, pc, [])["prochain_verrou"].startswith("2026-12-30T01:30")

    freezer.move_to("2026-12-29T23:00:05+00:00")  # minuit passé
    r = await (await client.post("/api/pc_parental/poll", json=ENFANT)).json()
    assert r["action"] == "none", r
    freezer.move_to("2026-12-30T00:30:05+00:00")  # 1 h 30 passée
    r = await (await client.post("/api/pc_parental/poll", json=ENFANT)).json()
    assert r["action"] == "lock", r


def test_reglage_garde_l_avance_si_mode_et_minutes_inchanges():
    """2.5.12.83 : changer le temps par question garde l'avance ; un Décideur peut reporter une avance."""
    from custom_components.pc_parental import questions as qz

    store = SimpleNamespace()
    qz.regler(store, "person.demandeur_1", "3e", "par_bonne", minutes=1, plafond=240)
    for _ in range(5):
        qz.crediter(store, "person.demandeur_1", JOUR, 0)
    qz.regler(store, "person.demandeur_1", "3e", "par_bonne", minutes=1, plafond=240, chrono=60)
    assert qz.credit(store, "person.demandeur_1") == 5
    qz.regler(store, "person.demandeur_1", "3e", "par_bonne", minutes=2, plafond=240, chrono=60)
    assert qz.credit(store, "person.demandeur_1") == 0
    assert qz.poser_avance(store, "person.demandeur_1", 66) == 66
    assert qz.credit(store, "person.demandeur_1") == 66
    assert qz.poser_avance(store, "person.demandeur_1", 0) == 0 and qz.credit(store, "person.demandeur_1") == 0

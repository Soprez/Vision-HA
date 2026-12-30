"""Défis par matière (2.5.12.112) : le niveau au-dessus dans les matières réussies, une valeur double, un retour net.

    python -m pytest essai/questions_defis_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import random
import time
from collections import Counter
from types import SimpleNamespace

import pytest

from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)
from pytest_homeassistant_custom_component.common import MockConfigEntry

P = "person.demandeur_1"
JOUR = "2026-12-20"


def _store(niveau="6e", **plus):
    from custom_components.pc_parental import questions as qz

    qz.charger_integree()
    store = SimpleNamespace()
    qz.regler(store, P, niveau, **{"tables": False, "defi": True, **plus})
    return qz, store


def _repondre(qz, store, justes, fausses=0, theme="Maths", niveau="6e", **plus):
    for juste in [False] * fausses + [True] * justes:
        qz.noter_defi(store, P, {"theme": theme, "niveau": niveau, **plus}, juste)


def _tirages(qz, store, n=1500):
    serie = {"vues": []}
    return [dict(qz._tirer(store, P, serie, time.time())) for _ in range(n)]


def test_coupe_par_defaut_et_reglage_garde():
    from custom_components.pc_parental import questions as qz

    store = SimpleNamespace()
    qz.regler(store, P, "6e")
    r = qz.reglage(store, P)
    assert (r["defi"], r["defi_part"], r["defi_valeur"], r["defi_exclus"]) == (False, 2, 2, [])
    qz.regler(store, P, "6e", defi=True, defi_part=3, defi_valeur=1, defi_exclus=["Maths", " Maths ", ""])
    qz.regler(store, P, "6e", minutes=5)  # une automatisation d'avant : les défis restent réglés
    r = qz.reglage(store, P)
    assert (r["defi"], r["defi_part"], r["defi_valeur"], r["defi_exclus"]) == (True, 3, 1, ["Maths"])
    for mauvais in ({"defi_part": 1}, {"defi_part": 9}, {"defi_valeur": 3}, {"defi_valeur": 0}):
        with pytest.raises(ValueError, match="defi"):
            qz.regler(store, P, "6e", **mauvais)


def test_montee_et_retour():
    qz, store = _store()
    _repondre(qz, store, 11)
    assert not qz.defi_actif(store, P, "Maths")  # 11 réponses : pas assez
    _repondre(qz, store, 1)
    assert qz.defi_actif(store, P, "Maths") and not qz.defi_actif(store, P, "Histoire")
    _repondre(qz, store, 5, 5, niveau="5e", defi=True)
    assert qz.defi_actif(store, P, "Maths")  # 5 sur 10 : on reste
    _repondre(qz, store, 0, 6, niveau="5e", defi=True)  # les six dernières ratées : 4 sur 10
    assert not qz.defi_actif(store, P, "Maths")
    _repondre(qz, store, 11)
    assert not qz.defi_actif(store, P, "Maths")  # tout est à refaire
    _repondre(qz, store, 1)
    assert qz.defi_actif(store, P, "Maths")


def test_neuf_sur_douze_ne_suffit_pas():
    qz, store = _store()
    _repondre(qz, store, 9, 3)
    assert not qz.defi_actif(store, P, "Maths")


def test_coupe_exclu_et_changement_de_classe():
    qz, store = _store(defi=False)
    _repondre(qz, store, 12)
    assert not qz.defi_actif(store, P, "Maths")
    qz.regler(store, P, "6e", tables=False, defi=True, defi_exclus=["Maths"])
    _repondre(qz, store, 12)
    assert not qz.defi_actif(store, P, "Maths")
    assert next(x for x in qz.etat_defis(store, P) if x["theme"] == "Maths")["exclu"]
    qz.regler(store, P, "6e", tables=False, defi_exclus=[])
    _repondre(qz, store, 1)
    assert qz.defi_actif(store, P, "Maths")
    qz.regler(store, P, "5e", tables=False)
    assert not qz.defi_actif(store, P, "Maths")
    assert next(x for x in qz.etat_defis(store, P) if x["theme"] == "Maths")["reponses"] == 0


def test_tirage_une_question_sur_deux(monkeypatch):
    qz, store = _store()
    monkeypatch.setattr(qz, "_ALEA", random.Random(20261230))
    assert not any(q.get("defi") for q in _tirages(qz, store, 200))
    qz.forcer_defi(store, P, "Maths", True)
    tirages = _tirages(qz, store)
    maths = [q for q in tirages if q["theme"] == "Maths"]
    defis = [q for q in tirages if q.get("defi")]
    assert defis and all(q["theme"] == "Maths" and q["niveau"] == "5e" and q["valeur"] == 2 for q in defis)
    assert 0.35 < len(defis) / len(maths) < 0.65
    assert all(q["niveau"] == "6e" for q in tirages if not q.get("defi"))
    # Les calculs réservés au palier 5 ne reviennent pas par le niveau au-dessus.
    qz.regler(store, P, "6e", tables=True)
    assert not any(q.get("echelle") == "x" for qs in qz.questions_dessus(store, P).values() for q in qs)


def test_matiere_reussie_quitte_la_revision(monkeypatch):
    from custom_components.pc_parental import questions as qz

    monkeypatch.setattr(qz, "_ALEA", random.Random(20261230))
    # Le niveau au-dessus n'a aucune question : seule la révision s'arrête, à valeur normale.
    vrai = qz.integree
    monkeypatch.setattr(qz, "integree", lambda n: [] if n == "2nde" else vrai(n))
    qz, store = _store("3e")
    _repondre(qz, store, 12, niveau="3e")
    assert qz.defi_actif(store, P, "Maths")
    tirages = _tirages(qz, store)
    assert {q["niveau"] for q in tirages if q["theme"] == "Maths"} == {"3e"}
    assert len({q["niveau"] for q in tirages if q["theme"] == "Histoire"}) > 1
    assert not any(q.get("defi") for q in tirages)
    _repondre(qz, store, 0, 8, niveau="3e")
    assert not qz.defi_actif(store, P, "Maths")


def test_defis_de_seconde_pour_la_3e(monkeypatch):
    """2.5.12.114 : la banque de 2nde ouvre les défis à la 3e, dans chaque matière du collège."""
    from custom_components.pc_parental import questions as qz

    monkeypatch.setattr(qz, "_ALEA", random.Random(20261230))
    dessus = {q["theme"] for q in qz.integree("2nde")}
    assert {q["theme"] for q in qz.integree("3e")} <= dessus
    qz, store = _store("3e")
    _repondre(qz, store, 12, niveau="3e")
    maths = [q for q in _tirages(qz, store) if q["theme"] == "Maths"]
    assert {q["niveau"] for q in maths} == {"3e", "2nde"}
    assert all(bool(q.get("defi")) == (q["niveau"] == "2nde") for q in maths)


def test_defis_rates_ne_font_pas_un_point_faible():
    qz, store = _store()
    for _ in range(20):
        qz.noter(store, P, {"niveau": "6e", "theme": "Maths"}, True, JOUR)
        qz.noter(store, P, {"niveau": "5e", "theme": "Maths", "defi": True}, False, JOUR)
    assert qz.points_faibles(store, P, JOUR) == []
    assert qz.facteurs_adaptatifs(store, P, JOUR)["Maths"] < 1
    assert not qz.aide_utile(store, P, "Maths", JOUR)
    assert qz.statistiques(store, P, JOUR)["tout"]["fausses"] == 20  # les résultats, eux, montrent tout


def test_question_saisie_pour_deux_niveaux_reste_normale():
    qz, store = _store()
    for i in range(8):
        qz.ajouter(store, f"Question {i} ?", ["oui"], ["6e", "5e"], theme="Jardin")
        qz.ajouter(store, f"Question du dessus {i} ?", ["oui"], ["5e"], theme="Cuisine")
    dessus = qz.questions_dessus(store, P)
    assert "Jardin" not in dessus and len(dessus["Cuisine"]) == 8


def test_hasard_ne_rapporte_rien_et_valeur_des_series():
    qz, _ = _store()
    assert max(qz.DEFI_VALEURS) * 0.25 - 0.75 < 0  # quatre choix au hasard
    qz, store = _store(objectif=3, mode="immediat")
    s = qz.commencer(store, P, 1000.0, JOUR, None)
    s["question"].update(defi=True, valeur=2)
    q = s["question"]
    r = qz.repondre(store, P, q["jeton"], q["attendu"][0], 1005.0, JOUR)
    assert r["juste"] and r["valeur"] == 2 and r["serie"]["bonnes"] == 2
    q = r["serie"]["question"]
    q.pop("valeur", None)
    r = qz.repondre(store, P, q["jeton"], q["attendu"][0], 1010.0, JOUR)
    assert r["fin"] == "gagne"


def test_stockage_relu_et_abime():
    qz, store = _store()
    _repondre(qz, store, 12)
    relu = SimpleNamespace(questions=qz.charger(store.questions))
    assert qz.defi_actif(relu, P, "Maths")
    assert qz.charger({"defis": {P: {"Maths": "x"}, "person.y": 3}})["defis"] == {P: {}}
    assert qz.charger({})["defis"] == {}


def test_temps_de_reponse_note_pour_information():
    qz, store = _store()
    for t in (4.0, 6.0, 20.0):
        qz.noter_defi(store, P, {"theme": "Maths", "niveau": "6e"}, True, t)
    assert next(x for x in qz.etat_defis(store, P) if x["theme"] == "Maths")["temps"] == 6.0


async def test_parcours_defi_et_carte(hass, hass_storage, hass_client, monkeypatch):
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
    auth = {"id": "e1", "secret": ENFANT["secret"], "langue": "fr"}
    horloge = [time.time()]
    monkeypatch.setattr(qz, "maintenant", lambda: horloge[0])
    r = await client.post(admin, json={"op": "regler", "personne": "person.lou", "niveau": "6e", "mode": "par_bonne",
                                       "minutes": 1, "max": 60, "tables": False, "defi": True})
    d = await r.json()
    assert r.status == 200 and d["personnes"][0]["reglage"]["defi"], d
    assert any(x["theme"] == "Maths" and x["dessus"] and not x["actif"] for x in d["personnes"][0]["defis"])
    r = await client.post(admin, json={"op": "defi", "personne": "person.lou", "theme": "Inconnue", "actif": True})
    assert r.status == 400 and (await r.json())["error"] == "defi"
    for x in d["personnes"][0]["defis"]:
        if x["dessus"]:
            r = await client.post(admin, json={"op": "defi", "personne": "person.lou", "theme": x["theme"], "actif": True})
            assert r.status == 200
    pc = coord.store.pcs["e1"]
    pc["override"] = {"mode": "locked", "until": horloge[0] + 3 * 3600}
    d = await (await client.post(url, json={**auth, "op": "commencer"})).json()
    vus = Counter()
    for _ in range(40):
        q = qz.donnees(coord.store)["suivi"]["person.lou"]["serie"]["question"]
        vue = d["serie"]["question"]
        assert "defi" not in vue
        avant = qz.credit(coord.store, "person.lou")
        horloge[0] += 9
        d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": q["jeton"], "reponse": q["attendu"][0]})).json()
        gagne = qz.credit(coord.store, "person.lou") - avant
        if q.get("defi"):
            assert vue["theme"] == f"{q['theme']} · Défi 5e · +2 min" and gagne == 2, vue
            assert "2 min" in d["retour"]
        else:
            assert vue["theme"] == q["theme"] and gagne == 1
        vus[bool(q.get("defi"))] += 1
        if vus[True] and vus[False]:
            break
    assert vus[True] and vus[False]
    # Un défi raté ne reprend que les minutes d'une bonne réponse.
    serie = qz.donnees(coord.store)["suivi"]["person.lou"]["serie"]
    serie["question"].update(defi=True, valeur=2)
    avant = qz.credit(coord.store, "person.lou")
    horloge[0] += 9
    d = await (await client.post(url, json={**auth, "op": "repondre", "jeton": serie["question"]["jeton"], "reponse": "?!"})).json()
    assert d["juste"] is False and avant - qz.credit(coord.store, "person.lou") == 1

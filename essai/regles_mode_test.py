"""2.5.12.78 : les règles d'une personne sont communes à tous ses appareils (défaut) ou propres à chacun.

Séparer garde les règles en cours sur chaque appareil ; réunir recopie celles de l'appareil choisi, et demande le
code (c'est un octroi). Un appareil qui arrive chez une personne « par appareil » ne part jamais sans règle.

    python -m pytest essai/regles_mode_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

from octroi_banc import CODE_OCTROI, poser_code_octroi
from gestion_attaques_test import (  # noqa: F401  (fixtures du banc)
    DOMAIN, ENFANT, ENFANT2, PARENT, _fiche, _integrations, expected_lingering_tasks, expected_lingering_timers,
)
from pytest_homeassistant_custom_component.common import MockConfigEntry

URL = "/api/pc_parental/personne/admin"
LOU = "person.lou"


async def _installer(hass, hass_storage):
    regle = {"id": 1, "name": "Soirée", "start": 72000, "end": 79200, "weekdays": [True] * 7, "enabled": True,
             "portee": "session", "etiquettes": []}
    hass_storage[DOMAIN] = {"version": 1, "minor_version": 1, "key": DOMAIN, "data": {
        "enroll_key": "x" * 16, "enroll_key_v": 2, "roles_migres": True,
        "etiquettes": {"apps": {"roblox": ["Jeux"]}, "sites": {}},
        "pcs": {
            "e1": _fiche("e1", "TEL-LOU", ENFANT["secret"], person=LOU, platform="android", type="telephone",
                         rules=[dict(regle)], toujours=["reveil"]),
            "e2": _fiche("e2", "PC-LOU", ENFANT2["secret"], person=LOU, type="pc", rules=[dict(regle)]),
            "p1": _fiche("p1", "PIXEL-NOLAN", PARENT["secret"], person="person.nolan", platform="android", role="parent"),
        }}}
    for p, nom in ((LOU, "Lou"), ("person.nolan", "Nolan")):
        hass.states.async_set(p, "home", {"friendly_name": nom})
    entree = MockConfigEntry(domain=DOMAIN, data={"tableau_voulu": True}, unique_id=DOMAIN, title="Vision")
    entree.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entree.entry_id)
    await hass.async_block_till_done()
    poser_code_octroi(hass)


def _store(hass):
    return next(iter(hass.data[DOMAIN].values())).store


async def test_par_personne_reste_le_defaut(hass, hass_storage):
    await _installer(hass, hass_storage)
    st = _store(hass)
    st.basculer_etiquette(st.pcs["e1"], "Jeux", True)
    await st.async_save()
    assert st.regles_par_appareil == [] and st.pcs["e2"]["bloques"] == ["Jeux"]
    assert st.statut(st.pcs["e2"], "apps", "roblox") != "autorise"


async def test_separer_puis_reunir(hass, hass_storage, hass_client):
    await _installer(hass, hass_storage)
    st = _store(hass)
    st.basculer_etiquette(st.pcs["e1"], "Jeux", True)
    await st.async_save()
    client = await hass_client()
    r = await client.post(URL, json={"op": "regles_mode", "personne": LOU, "valeur": "appareil"})
    d = await r.json()
    assert r.status == 200 and d["regles_mode"]["mode"] == "appareil", d
    assert {a["nom"] for a in d["regles_mode"]["appareils"]} == {"TEL-LOU", "PC-LOU"}
    assert all(a["planning"].startswith("sensor.") for a in d["regles_mode"]["appareils"])
    await hass.async_block_till_done()
    # Relu du disque (rechargement) : le choix tient, et chaque appareil est parti des règles communes.
    st = _store(hass)
    e1, e2 = st.pcs["e1"], st.pcs["e2"]
    assert st.regles_par_appareil == [LOU]
    assert e2["bloques"] == ["Jeux"] and len(e2["rules"]) == 1 and e2["toujours"] == ["reveil"]
    # Catégorie, plage, limite, « toujours disponible » : chacun les siens, y compris après l'enregistrement.
    st.basculer_etiquette(e2, "Jeux", False)
    st.update_rule("e2", 1, start=36000)
    st.poser_limite(e2, "roblox", 30)
    st.accorder(e2, "apps", "spotify", "toujours")
    await st.async_save()
    assert e1["bloques"] == ["Jeux"] and e2["bloques"] == []
    assert st.rule("e1", 1)["start"] == 72000 and st.rule("e2", 1)["start"] == 36000
    assert st.limites(e1) == {} and st.limites(e2) == {"roblox": 30}
    assert "spotify" in st._toujours_de(e2, "apps") and "spotify" not in st._toujours_de(e1, "apps")
    assert st.statut(e1, "apps", "roblox") != "autorise" and st.statut(e2, "apps", "roblox") == "autorise"
    # Ce qui vise la personne ferme toujours tous ses appareils.
    st.fermer_categorie(LOU, "Jeux", "moyenne")
    st._memos = {}
    assert st.statut(e2, "apps", "roblox") != "autorise"
    st.ouvrir_categorie(LOU, "Jeux")
    # Réunir : il faut un modèle nommé.
    corps = {"op": "regles_mode", "personne": LOU, "valeur": "personne", "modele": "e1"}
    assert (await client.post(URL, json={**corps, "modele": "", "code_octroi": CODE_OCTROI})).status == 400
    assert _store(hass).regles_par_appareil == [LOU]
    r = await client.post(URL, json={**corps, "code_octroi": CODE_OCTROI})
    assert r.status == 200 and (await r.json())["regles_mode"]["mode"] == "personne"
    await hass.async_block_till_done()
    st = _store(hass)
    e2 = st.pcs["e2"]
    assert st.regles_par_appareil == [] and e2["bloques"] == ["Jeux"] and st.limites(e2) == {}
    assert st.rule("e2", 1)["start"] == 72000 and "spotify" not in st._toujours_de(e2, "apps")


def test_reunir_est_un_octroi():
    """Réunir recopie des autorisations sur d'autres appareils : même preuve que pour donner un rôle."""
    from custom_components.pc_parental import octroi
    assert octroi.est_octroi_fiche({"op": "regles_mode", "valeur": "personne"})
    assert not octroi.est_octroi_fiche({"op": "regles_mode", "valeur": "appareil"})
    assert octroi.est_octroi_fiche({"op": "role"}) and not octroi.est_octroi_fiche({"op": "regle_lieu"})


async def test_separer_garde_l_appareil_epargne_ouvert(hass, hass_storage):
    await _installer(hass, hass_storage)
    st = _store(hass)
    st.update_rule("e1", 1, sauf=["e2"])
    await st.async_save()
    assert st.regles_pour(st.pcs["e2"]) == []
    st.regler_regles(LOU, True)
    assert st.rule("e1", 1)["enabled"] is True and st.rule("e1", 1)["sauf"] == []
    assert st.rule("e2", 1)["enabled"] is False and st.rule("e2", 1)["sauf"] == []


async def test_nouvel_appareil_herite_des_regles(hass, hass_storage):
    await _installer(hass, hass_storage)
    st = _store(hass)
    st.basculer_etiquette(st.pcs["e1"], "Jeux", True)
    st.regler_regles(LOU, True)
    neuf = st.create_pc("TAB-LOU")
    neuf = st.pcs[neuf] if isinstance(neuf, str) else neuf
    neuf["person"] = LOU
    await st.async_save()
    assert neuf["bloques"] == ["Jeux"] and len(neuf["rules"]) == 1
    # Une fois arrivé, il vit sa vie.
    st.basculer_etiquette(neuf, "Jeux", False)
    await st.async_save()
    assert neuf["bloques"] == [] and st.pcs["e1"]["bloques"] == ["Jeux"]


async def test_autorisations_dites_par_appareil(hass, hass_storage):
    from custom_components.pc_parental import parent
    await _installer(hass, hass_storage)
    coord = next(iter(hass.data[DOMAIN].values()))
    st = coord.store
    st.regler_regles(LOU, True)
    st.accorder(st.pcs["e2"], "apps", "spotify", "exception")
    await st.async_save()
    lou = next(p for p in parent.etat_maison(hass, coord, "p1")["personnes"] if p["entite"] == LOU)
    assert lou["regles_mode"] == "appareil"
    assert [f["pc"] for f in lou["autorisations"] if f["nom"] == "spotify"] == ["e2"]

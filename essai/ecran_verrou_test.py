"""2.5.12.31 / agent 1.96.0 : l'écran de blocage de Vision remplace la déconnexion d'un PC fermé.

Ce qu'on vérifie :
- le relevé d'un PC fermé porte `ecran_verrou` (mode, source, réouverture, demande en attente) ; rien quand il est
  ouvert, rien sur un téléphone ;
- l'interrupteur « Écran de blocage Vision » (par PC) repasse en mode « windows » (la déconnexion d'avant) ;
- `POST /api/pc_parental/code` avec `ouvrir` : code juste, le PC s'ouvre (durée ramenée à 15/30/60/120 min) et la
  demande en attente est réglée ; code faux, rien ne s'ouvre ; mêmes limites d'essais qu'un message bloquant ;
- la demande de temps peut porter un mot (140 caractères au plus) ;
- l'écran dit toujours pourquoi (plage horaire, Décideur, motif du service « Verrouiller », Home Assistant) ;
- la prochaine fermeture dans l'heure part au PC (`fermeture_prevue`), le délai du compte à rebours se choisit
  sur le PC ;
- l'agent : écran protégé, repli sur la déconnexion, thèmes, compteur de fermeture, textes dans les 6 langues.

Banc : le même que essai/code_gestion_test.py.
    python -m pytest essai/ecran_verrou_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import json
import pathlib
import re

import pytest

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, CODE, DOMAIN, PC, TEL, _coord, _monter, _relever, _rodage, banc,
)

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

racine = pathlib.Path(__file__).resolve().parent.parent
CLIENT = racine / "custom_components" / "pc_parental" / "client"
AGENT = (CLIENT / "ha-parental-agent.ps1").read_text(encoding="utf-8-sig")


def _source(nom: str) -> str:
    debut = AGENT.index(f"$script:{nom} = @'")
    return AGENT[debut:AGENT.index("\n'@", debut)]


async def _fermer(hass, minutes=60, raison=None):
    from custom_components.pc_parental.const import MODE_LOCKED

    coord = _coord(hass)
    coord.store.set_override(coord.store.pcs[PC[0]], MODE_LOCKED, minutes, raison=raison)
    await coord.async_ecrire()


async def _ouvrir(client, code, minutes=30, appareil=PC):
    r = await client.post("/api/pc_parental/code",
                          json={"id": appareil[0], "secret": appareil[2], "code": code, "ouvrir": minutes})
    return r.status, await r.json()


# ----------------------------------------------------------------------------- Home Assistant


@banc
def test_minutes_ramenees_aux_durees_proposees():
    from custom_components.pc_parental import ecran_verrou as ev

    assert [ev.minutes_ouvrir(m) for m in (1, 15, 20, 45, 61, 500)] == [15, 15, 15, 30, 60, 120]
    assert ev.minutes_ouvrir("x") == 30 and ev.minutes_ouvrir(None) == 30


@banc
async def test_releve_d_un_pc_ferme(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    assert "ecran_verrou" not in await _relever(client, PC)
    await _fermer(hass)
    rep = await _relever(client, PC)
    assert rep["action"] == "lock"
    ecran = rep["ecran_verrou"]
    assert ecran["mode"] == "vision" and ecran["source"] == "override" and ecran["couper_son"] is True
    assert ecran["reouverture"] > 0 and ecran["demande"] is None
    # Le téléphone, lui, reste ouvert : rien.
    assert "ecran_verrou" not in await _relever(client, TEL)


@banc
async def test_demande_avec_un_mot(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    await _fermer(hass)
    r = await client.post("/api/pc_parental/poll", json={"id": PC[0], "secret": PC[2], "version": "1.96.0",
                                                         "demande_temps": 30, "demande_temps_motif": "Exposé à finir " + "x" * 300})
    assert r.status == 200
    await hass.async_block_till_done()
    ecran = (await r.json())["ecran_verrou"]
    assert ecran["demande"]["minutes"] == 30 and ecran["redemander"] > 0
    from homeassistant.components import persistent_notification as pn

    notif = pn._async_get_or_create_notifications(hass)[f"{DOMAIN}_temps_{PC[0]}"]
    assert "« Exposé à finir " in notif["message"] and "x" * 141 not in notif["message"]


@banc
async def test_code_juste_ouvre_le_pc(hass, hass_storage, hass_client_no_auth, caplog):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    await _fermer(hass)
    _coord(hass).store.pcs[PC[0]]["demande"] = {"id": "abcd", "minutes": 30, "ts": 1}
    statut, corps = await _ouvrir(client, CODE, 45)
    assert statut == 200 and corps == {"ok": True, "ouvert": 30}
    assert CODE not in caplog.text
    pc = _coord(hass).store.pcs[PC[0]]
    assert "demande" not in pc
    rep = await _relever(client, PC)
    assert rep["action"] == "none" and "ecran_verrou" not in rep


@banc
async def test_code_faux_n_ouvre_rien(hass, hass_storage, hass_client_no_auth):
    from custom_components.pc_parental import code_gestion as cg

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    await _fermer(hass)
    for i in range(cg.ESSAIS_FAUX_MAX):
        statut, corps = await _ouvrir(client, f"faux-{i}")
        assert statut == 403
    assert (await _ouvrir(client, CODE))[0] == 429
    assert (await _relever(client, PC))["action"] == "lock"
    # Sans code posé dans Home Assistant : rien ne s'ouvre non plus (ni authentification d'un autre appareil).
    r = await client.post("/api/pc_parental/code", json={"id": PC[0], "secret": "faux", "code": CODE, "ouvrir": 30})
    assert r.status == 401


@banc
async def test_interrupteur_remet_la_deconnexion(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    await hass.async_block_till_done()
    from homeassistant.helpers import entity_registry as er

    reg = er.async_get(hass)
    entite = reg.async_get_entity_id("switch", DOMAIN, f"{DOMAIN}_ecran_verrou_{PC[0]}")
    assert entite and hass.states.get(entite).state == "on"
    assert reg.async_get_entity_id("switch", DOMAIN, f"{DOMAIN}_ecran_verrou_{TEL[0]}") is None
    await hass.services.async_call("switch", "turn_off", {"entity_id": entite}, blocking=True)
    await _fermer(hass)
    assert (await _relever(client, PC))["ecran_verrou"]["mode"] == "windows"


@banc
async def test_raison_toujours_dite(hass, hass_storage, hass_client_no_auth):
    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    # Le service « Verrouiller » : le motif de l'automatisation, ou « une règle de la maison ».
    await hass.services.async_call(DOMAIN, "lock", {"pc": PC[1], "minutes": 30, "motif": "Moyenne sous 12"}, blocking=True)
    assert (await _relever(client, PC))["ecran_verrou"]["motif"] == "Moyenne sous 12"
    await hass.services.async_call(DOMAIN, "lock", {"pc": PC[1], "minutes": 30}, blocking=True)
    assert (await _relever(client, PC))["ecran_verrou"]["motif"] == "Fermé par une règle automatique."
    await _fermer(hass, raison={"cle": "ecran_verrou.raison_decideur", "qui": "Sam"})
    assert (await _relever(client, PC))["ecran_verrou"]["motif"] == "Sam a fermé l'ordinateur."
    # Une dérogation d'avant la 2.5.12.31, sans raison : la phrase générale, jamais rien.
    await _fermer(hass)
    assert (await _relever(client, PC))["ecran_verrou"]["motif"].startswith("Fermé par un ")
    # La plage horaire, avec son nom et ses heures.
    from custom_components.pc_parental.const import MODE_OPEN  # noqa: F401
    coord = _coord(hass)
    pc = coord.store.pcs[PC[0]]
    coord.store.clear_override(pc)
    pc["rules"] = [{"id": 1, "name": "Nuit", "start": 0, "end": 86399, "weekdays": [True] * 7, "enabled": True}]
    await coord.async_ecrire()
    rep = await _relever(client, PC)
    assert rep["action"] == "lock" and rep["ecran_verrou"]["source"] == "planning"
    assert rep["ecran_verrou"]["motif"] == "Plage horaire « Nuit » (00:00 – 23:59)."


@banc
async def test_fermeture_prevue_dans_l_heure(hass, hass_storage, hass_client_no_auth):
    from datetime import timedelta

    from homeassistant.util import dt as dt_util

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    coord = _coord(hass)
    pc = coord.store.pcs[PC[0]]
    debut = dt_util.now() + timedelta(minutes=40)
    s = debut.hour * 3600 + debut.minute * 60
    pc["rules"] = [{"id": 1, "name": "Soir", "start": s, "end": (s + 3600) % 86400, "weekdays": [True] * 7, "enabled": True}]
    await coord.async_ecrire()
    rep = await _relever(client, PC)
    assert rep["action"] == "none"
    prevue = rep["fermeture_prevue"]
    assert 30 * 60 < prevue["fin"] - dt_util.now().timestamp() <= 41 * 60 and prevue["motif"]
    # Le préavis de l'administrateur (5 min par défaut) ne parle pas encore ; un téléphone sans plage ne reçoit rien.
    assert "preavis" not in rep and "fermeture_prevue" not in await _relever(client, TEL)


# ----------------------------------------------------------------------------- L'agent


def test_agent_ecran_protege_avec_repli():
    assert "public static int RunAsUserProtege(" in AGENT
    # Le processus de l'écran : lancé suspendu, ACL posée (l'utilisateur ne peut pas le terminer), puis repris.
    assert "(A;;0x101000;;;IU)" in AGENT and "ResumeThread" in AGENT
    ecran = AGENT[AGENT.index("function Set-EcranVerrou"):AGENT.index("function Stop-EcranVerrou")]
    # Sans bloc de Home Assistant, mode « windows », écran figé ou relancé trop souvent : la déconnexion d'avant.
    assert ecran.count("Lock-Poste") >= 2 and "VerrouRepli" in ecran
    assert "function Get-ModeVerrou" in AGENT and "'windows'" in AGENT[AGENT.index("function Get-ModeVerrou"):]
    # Le gestionnaire des tâches et les écrans du système passent devant.
    verrou = _source("VerrouSource")
    for nom in ("taskmgr", "logonui", "consent"):
        assert nom in verrou
    assert "# @@THEMES@@" in verrou and "# @@THEMES@@" in _source("CompteurSource")


def test_agent_theme_choisi_sur_l_appareil():
    verrou = _source("VerrouSource")
    # Le thème vit dans le profil de l'utilisateur, avec celui de la fenêtre Vision ; jamais imposé par Home Assistant.
    assert "veille.json" in verrou and "theme" in verrou
    themes = re.findall(r"Horloge = '([a-z0-9_]+)'", _source("TraySource"))
    assert len(themes) >= 30
    for fx in ("braises", "pixels", "bulles", "etoiles", "lucioles", "confettis", "pluie", "vitesse"):
        assert f"Fx = '{fx}'" in AGENT


def test_agent_delai_du_compte_a_rebours_choisi_sur_le_pc():
    tray = _source("TraySource")
    assert "preavis = 10" in tray and "preavis = [int]$r.preavis" in tray
    assert "(Section (T 'reglages.preavis'))" in tray
    compteur = _source("CompteurSource")
    assert ").preavis" in compteur and "$script:Fenetre" in compteur
    sync = AGENT[AGENT.index("function Sync-Compteur"):]
    assert "'fermeture_prevue'" in sync[:2000] and "3630" in sync[:2000]


def test_textes_dans_les_six_langues():
    cles = None
    for langue in ("fr", "en", "de", "es", "it", "nl"):
        textes = json.loads((CLIENT / "langues" / f"{langue}.json").read_text(encoding="utf-8"))
        a = {k for k in textes if k.startswith(("verrou_ecran.", "compteur.", "reglages.preavis"))}
        assert a and (cles is None or a == cles), langue
        cles = a
    for cle in re.findall(r"T '((?:verrou_ecran|compteur|reglages\.preavis)[.a-z_]*)'", AGENT):
        assert cle in cles, cle


@banc
async def test_telephone_ferme_recoit_la_raison(hass, hass_storage, hass_client_no_auth):
    """2.5.12.33 : l'écran de blocage d'Android dit la même raison que le PC, avec « l'appareil »."""
    from datetime import timedelta

    from homeassistant.util import dt as dt_util

    from custom_components.pc_parental.const import MODE_LOCKED

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    coord = _coord(hass)
    tel = coord.store.pcs[TEL[0]]
    coord.store.set_override(tel, MODE_LOCKED, 30, raison={"cle": "ecran_verrou.raison_decideur", "qui": "Sam"})
    await coord.async_ecrire()
    ecran = (await _relever(client, TEL))["ecran_verrou"]
    assert ecran["motif"] == "Sam a fermé l'appareil." and ecran["source"] == "override" and ecran["reouverture"] > 0
    await hass.services.async_call(DOMAIN, "lock", {"pc": TEL[1], "minutes": 30, "motif": "Moyenne sous 12"}, blocking=True)
    assert (await _relever(client, TEL))["ecran_verrou"]["motif"] == "Moyenne sous 12"
    # La prochaine fermeture dans l'heure part aussi au téléphone : son compteur suit le délai choisi sur lui.
    coord.store.clear_override(tel)
    debut = dt_util.now() + timedelta(minutes=40)
    s = debut.hour * 3600 + debut.minute * 60
    tel["rules"] = [{"id": 1, "name": "Soir", "start": s, "end": (s + 3600) % 86400, "weekdays": [True] * 7, "enabled": True}]
    await coord.async_ecrire()
    rep = await _relever(client, TEL)
    assert rep["action"] == "none" and "ecran_verrou" not in rep
    assert 30 * 60 < rep["fermeture_prevue"]["fin"] - dt_util.now().timestamp() <= 41 * 60


# ----------------------------------------------------------------------------- 1.100.0 : tous les écrans, fond du thème


def _xaml(source: str, nom: str) -> str:
    debut = source.index(f'${nom} = @"')
    debut = source.index("\n", debut) + 1
    return source[debut:source.index('\n"@', debut)]


def test_agent_ecran_de_blocage_sur_chaque_ecran():
    import xml.etree.ElementTree as ET

    verrou = _source("VerrouSource")
    # Les écrans sont relus à chaque tour (EnumDisplayMonitors, sans cache), après avoir fixé la conscience DPI.
    assert "EnumDisplayMonitors" in verrou and "GetMonitorInfo" in verrou
    assert verrou.index("SetProcessDPIAware()") < verrou.index("XamlReader]::Parse($xamlPrincipale)")
    # Une fenêtre par écran, ajoutée ou retirée quand un écran est branché ou débranché pendant le blocage.
    synchro = verrou[verrou.index("function Synchroniser"):verrou.index("# ------------------------------------------------------------------ Démarrage")]
    assert "NouvelleAutre" in synchro and "$w.Tag = $null" in synchro and "$w.Show()" in synchro
    au_dessus = verrou[verrou.index("function AuDessus"):verrou.index("function Tour")]
    assert au_dessus.index("Synchroniser") < au_dessus.index("SetWindowPos")
    assert "::Couvre(" in au_dessus and "Placer $f" in au_dessus
    # Une fenêtre retirée (Tag vide) peut se fermer ; les autres refusent tant que l'écran n'est pas levé.
    assert "if (-not $script:Sortie -and $null -ne $s.Tag) { $e.Cancel = $true }" in verrou
    # Les autres écrans disent la même chose que le principal (titre, raison, réouverture).
    remplir = verrou[verrou.index("function RemplirAutre"):]
    for nom in ("Titre", "Motif", "ReouvertureTexte", "ReouvertureHeure", "ReouvertureDans", "Horloge"):
        assert nom in remplir[:1500]
    # Les deux fenêtres sont du XAML valide, avec le fond du thème (avant 1.100.0 : fond blanc par défaut).
    for nom in ("xamlPrincipale", "xamlAutre"):
        racine_xaml = ET.fromstring(_xaml(verrou, nom))
        assert racine_xaml.get("Background") == "{DynamicResource Fond}", nom
    autre = ET.fromstring(_xaml(verrou, "xamlAutre"))
    noms = {e.get("{http://schemas.microsoft.com/winfx/2006/xaml}Name") for e in autre.iter()}
    assert {"Decor", "Titre", "Motif", "ReouvertureTexte", "ReouvertureHeure", "ReouvertureDans",
            "Horloge", "Anneau"} <= noms
    # Le thème est posé (fond compris) avant d'afficher quoi que ce soit.
    colorer = verrou[verrou.index("function Colorer"):verrou.index("function Placer")]
    assert "$w.Background = $w.Resources['Fond']" in colorer
    # Pinceaux rangés sans l'enveloppe PSObject (sinon WPF les refuse et tout reste blanc).
    # 1.103.0 : un troisième, « Verre », pour le fond des cartes.
    assert colorer.count(").psobject.BaseObject") == 3 and "$w.Resources[$k] = Pinceau" not in verrou
    demarrage = verrou[verrou.index("# ------------------------------------------------------------------ Démarrage"):]
    assert demarrage.index("Colorer $script:Principale") < demarrage.index("Synchroniser")


def test_agent_themes_a_scene_et_widgets():
    """1.103.0 : douze thèmes à scène animée (plus Code, en pluie de chiffres) et des widgets sur l'écran de blocage."""
    import xml.etree.ElementTree as ET

    verrou = _source("VerrouSource")
    tray = _source("TraySource")
    scenes = re.findall(r"Scene = '(\w+)'", tray)
    assert len(scenes) == 13 and len(set(scenes)) == 13 and "code" in scenes
    corps = verrou[verrou.index("function Scene("):verrou.index("function Voile(")]
    for nom in scenes:
        assert f"'{nom}' {{" in corps, nom
    # Le pinceau des cartes n'a pas la même clé que le style « Verre » (sinon WPF refuse le XAML).
    assert "{DynamicResource Verre}" not in verrou and "{DynamicResource VerreFond}" in verrou
    # La barre d'avancement calcule en double : [math]::Min(1, 0.33) rend 0 en PowerShell.
    assert "[math]::Min(1, [math]::Max(0.02" not in verrou
    noms = {e.get("{http://schemas.microsoft.com/winfx/2006/xaml}Name") for e in ET.fromstring(_xaml(verrou, "xamlPrincipale")).iter()}
    assert {"Widgets", "BoutonDemander", "Progres", "Demande", "CarteDemande", "CarteTaches"} <= noms
    # Widgets : l'heure d'abord, puis 4 entités au plus, lues par l'agent auprès de Home Assistant.
    assert "widgets/entites" in AGENT and "Select-Object -First 5" in verrou  # 1.107.0 : 5 tuiles au plus, heure comprise


def test_agent_widgets_choisis_sur_le_pc():
    """1.107.0 : chaque utilisateur choisit ses widgets de l'écran de blocage, comme son thème (veille.json)."""
    agent = AGENT
    # L'écran de blocage lit le choix (masqués, ordre), cache « À faire » si demandé et note les widgets vus.
    for morceau in ("function ChoixWidgets", "function TrierWidgets", "'wCaches'", "'wOrdre'", "widgets_vus.json",
                    "$script:ChoixW.caches -notcontains 'taches'"):
        assert morceau in agent, morceau
    # Les réglages de la fenêtre Vision gardent le choix et l'affichent.
    assert "wCaches = @($r.wCaches); wOrdre = @($r.wOrdre)" in agent
    assert "function RemplirWidgetsReglages" in agent and "(T 'reglages.widgets')" in agent
    # Chaque widget de Home Assistant porte son id ; l'agent en prend jusqu'à 8, l'écran en garde 5 tuiles.
    assert "id = [string](Get-PropOrDefault $Entite 'entity_id' '')" in agent
    assert "if ($liste.Count -ge 8) { break }" in agent
    for langue in ("fr", "en", "de", "es", "it", "nl"):
        textes = json.loads((CLIENT / "langues" / f"{langue}.json").read_text(encoding="utf-8-sig"))
        for cle in ("reglages.widgets", "reglages.widgets_aide", "reglages.widget_taches", "reglages.widget_heure",
                    "reglages.widget_monter"):
            assert textes.get(cle), (langue, cle)


def test_agent_retire_l_ecran_laisse_par_l_agent_precedent():
    """1.110.0 : un agent mis à jour pendant un blocage retire l'écran resté ouvert quand le PC rouvre."""
    corps = AGENT.split("function Stop-EcranVerrou {", 1)[1].split("\nfunction ", 1)[0]
    assert "VerrouOrphelinsVus" in corps and "Get-VerrouProcessus" in corps
    assert "if (-not $script:VerrouActif) { return }" not in corps

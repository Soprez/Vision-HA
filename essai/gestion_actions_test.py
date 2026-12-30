"""Les actions d'un Décideur depuis la fenêtre du PC, et les scripts lancés dans les sessions (agent Windows)."""
from __future__ import annotations

import pathlib
import re
import shutil
import subprocess

import pytest

AGENT = pathlib.Path(__file__).parents[1] / "custom_components/pc_parental/client/ha-parental-agent.ps1"


def _agent() -> str:
    return AGENT.read_text(encoding="utf-8-sig")


def _fonction(nom: str) -> str:
    texte = _agent()
    debut = texte.index(f"function {nom} {{")
    return texte[debut:texte.index("\n}\n", debut)]


def _fonction_fenetre(nom: str) -> str:
    texte = _agent()
    debut = texte.index(f"function {nom}(")
    return texte[debut:texte.index("\n}\n", debut)]


def test_action_seulement_depuis_le_dossier_de_gestion():
    assert "GetOwner(" in _fonction("Test-AuteurGestion")
    for nom, motif in (("Send-Actions", "action"), ("Send-Gestes", "geste")):
        envoi = _fonction(nom)
        assert f"-LiteralPath $script:GestionDir -Filter '{motif}-*.json'" in envoi
        # L'auteur est vérifié avant tout envoi.
        assert envoi.index("Test-AuteurGestion") < envoi.index("Invoke-Ha")
    # Le fichier ne remplace pas l'identité du PC ; le plan n'envoie que des champs choisis un à un.
    assert "@('id', 'secret') -notcontains $p.Name" in _fonction("Send-Actions")
    assert "PSObject.Properties" not in _fonction("Send-Gestes")


def test_accorder_redemande_windows_hello():
    """Un oui (accès, tâche) et du temps donné repassent par Windows Hello ; un refus, jamais."""
    page, temps = _fonction_fenetre("PageMaison"), _fonction_fenetre("DonnerTemps")
    assert page.index("-ne 'non' -and -not (GestionConfirmer)") < page.index("Agir @{ action = 'acces'")
    assert temps.index("-not (GestionConfirmer)") < temps.index("Agir @{ action = 'temps'")
    # Tant que Windows n'a pas dit si Hello est là, rien ne s'ouvre.
    assert "if ($script:HelloVerif) { return $true }" in _fonction_fenetre("HelloDisponible")


def test_adresse_du_tableau_lue_dans_le_dossier_ferme():
    """Le dossier de la sonde est ouvert à tous les comptes : une adresse y serait remplaçable (hameçonnage)."""
    assert "PlanLu" in _fonction_fenetre("PageTableau")
    assert "adresse" not in _fonction("Write-EtatSonde")


def test_aucun_script_de_session_modifiable_par_tous():
    agent = _agent()
    for nom in ("Toast", "Demande", "Tray", "Sonde", "Son", "Anim", "AnimMsg", "DepEcran"):
        assert not re.search(rf"Set-Content [^\n]*\$script:{nom}Path\b", agent), nom
        assert re.search(rf"Write-ScriptProtege -Chemin \$script:{nom}Path\b", agent), nom


def test_la_fenetre_nomme_la_plage_sans_ecraser_l_identite_du_pc():
    """Home Assistant lit « regle » (parent._num_regle) ; « id » est l'identifiant de l'appareil appelant."""
    gestes = [l for l in _agent().splitlines() if "action = 'plage'" in l]
    assert len(gestes) == 3
    assert all(" regle = " in l and not re.search(r"[;{] id = ", l) for l in gestes)


def test_desinstallation_retire_le_dossier_de_gestion():
    assert "$script:GestionDir)' -Recurse" in _agent()
    assert "HAParental-gestion" in (AGENT.parent / "uninstall.ps1").read_text(encoding="utf-8-sig")


@pytest.mark.skipif(shutil.which("powershell.exe") is None, reason="Windows PowerShell absent")
@pytest.mark.parametrize("essai", ["gestion_actions_essai.ps1", "maison_acl_essai.ps1", "plan_agent_essai.ps1"])
def test_sous_windows(essai):
    r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                        str(pathlib.Path(__file__).with_name(essai)), "-Agent", str(AGENT)],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=180)
    assert r.returncode == 0, r.stdout[-3000:] + r.stderr[-2000:]

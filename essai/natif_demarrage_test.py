"""2.5.12.121 / agent 1.130.0 : le code natif gardé compilé, pour que l'écran de blocage arrive plus vite au démarrage.

Les vraies fonctions sont essayées par essai/natif_demarrage_essai.ps1 (sauté sans PowerShell ; la compilation
elle-même demande Windows PowerShell 5.1).

    python -m pytest essai/natif_demarrage_test.py -q
"""
from __future__ import annotations

import pathlib
import re
import shutil
import subprocess

import pytest

racine = pathlib.Path(__file__).resolve().parent.parent
AGENT = (racine / "custom_components" / "pc_parental" / "client" / "ha-parental-agent.ps1").read_text(encoding="utf-8-sig")


def test_toujours_un_repli():
    # Bibliothèque absente ou refusée : l'agent et l'écran compilent comme avant, type par type.
    assert "if (-not $script:NatifGarde) { Add-Type -TypeDefinition $signature -Language CSharp }" in AGENT
    ecran = re.search(r"(?s)\$script:VerrouSource = @'\n(.*?)\n'@", AGENT).group(1)
    assert ecran.count("# @@NATIF@@") == 1
    charge = ecran.index("Add-Type -Path $natif")
    types = re.findall(r"if \(-not \('(VisionVerrou[\w.]+)' -as \[type\]\)\) \{\s*Add-Type -(?:TypeDefinition|Namespace)", ecran)
    assert types == ["VisionVerrou.Natif", "VisionVerrouEcrans.Ecrans", "VisionVerrouSon.Volume", "VisionVerrouApplis.Fenetres"]
    assert charge < ecran.index("'VisionVerrou.Natif' -as [type]")


def test_compile_apres_le_demarrage():
    boucle = AGENT[AGENT.index("function Start-Agent {"):]
    assert boucle.index("Set-VerrouAvance -Decision $garde") < boucle.index("Update-Natif")
    assert "TotalSeconds -ge 60) { Update-Natif }" in boucle


def test_fonctions_de_l_agent():
    ps = shutil.which("powershell") or shutil.which("pwsh")
    if not ps:
        pytest.skip("pas de PowerShell ici")
    r = subprocess.run([ps, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(racine / "essai" / "natif_demarrage_essai.ps1")],
                       capture_output=True, text=True, timeout=120)
    assert r.returncode == 0, r.stdout + r.stderr

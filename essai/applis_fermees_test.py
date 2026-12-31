"""1.132.0, côté agent : lance essai/applis_fermees_essai.ps1 (les vraies fonctions, sur de fausses fenêtres)
et, 1.133.0, essai/applis_fond_essai.ps1 (programmes en arrière-plan) sous Windows PowerShell. Sauté hors de Windows.

    python -m pytest essai/applis_fermees_test.py -q
"""
from __future__ import annotations

import pathlib
import shutil
import subprocess

import pytest

ESSAIS = ("applis_fermees_essai.ps1", "applis_fond_essai.ps1")


@pytest.mark.skipif(shutil.which("powershell.exe") is None, reason="Windows PowerShell absent")
@pytest.mark.parametrize("essai", ESSAIS)
def test_applis_fermees_au_journal(essai):
    r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(pathlib.Path(__file__).with_name(essai))],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120)
    assert r.returncode == 0, r.stdout[-3000:] + r.stderr[-2000:]

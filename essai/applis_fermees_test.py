"""1.132.0, côté agent : lance essai/applis_fermees_essai.ps1 (les vraies fonctions, sur de fausses fenêtres)
sous Windows PowerShell. Sauté hors de Windows.

    python -m pytest essai/applis_fermees_test.py -q
"""
from __future__ import annotations

import pathlib
import shutil
import subprocess

import pytest

ESSAI = pathlib.Path(__file__).with_name("applis_fermees_essai.ps1")


@pytest.mark.skipif(shutil.which("powershell.exe") is None, reason="Windows PowerShell absent")
def test_applis_fermees_au_journal():
    r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(ESSAI)],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120)
    assert r.returncode == 0, r.stdout[-3000:] + r.stderr[-2000:]

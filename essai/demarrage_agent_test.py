"""2.5.12.101 / agent 1.120.0 : un PC fermé l'est dès le démarrage de Windows.

- HA : `agenda` du relevé d'un PC (les prochaines fermetures), dérogations comprises ; rien pour un téléphone.
- Agent : l'écran de blocage part de l'état gardé, avant le réseau, la sonde et l'inventaire ; les vraies fonctions
  sont essayées par essai/demarrage_agent_essai.ps1 (sauté sans PowerShell).

    python -m pytest essai/demarrage_agent_test.py -q -o asyncio_mode=auto
"""
from __future__ import annotations

import pathlib
import shutil
import subprocess
from datetime import date, datetime, timedelta

import pytest

from code_gestion_test import (  # noqa: F401  (les fixtures du banc viennent avec)
    BANC, PC, TEL, _coord, _monter, _relever, _rodage, banc,
)

if BANC:
    from code_gestion_test import _integrations, expected_lingering_tasks, expected_lingering_timers  # noqa: F401

racine = pathlib.Path(__file__).resolve().parent.parent
CLIENT = racine / "custom_components" / "pc_parental" / "client"
AGENT = (CLIENT / "ha-parental-agent.ps1").read_text(encoding="utf-8-sig")


def _plage(debut, fin, jours=None, **plus):
    return {"id": 1, "name": "Soir", "start": debut, "end": fin, "weekdays": jours or [True] * 7, "enabled": True, **plus}


@banc
def test_fermetures_du_planning():
    from custom_components.pc_parental.planner import fermetures, is_locked

    lundi = date(2026, 12, 28)
    nuit, matin = _plage(23 * 3600, 7 * 3600), _plage(7 * 3600, 8 * 3600)
    jeux = _plage(10 * 3600, 11 * 3600, portee="etiquettes", etiquettes=["Jeux"])
    f = fermetures([nuit, matin, jeux], lundi, 3)
    # La nuit et le matin se touchent : une seule fermeture. La plage d'étiquettes ne ferme pas la session.
    assert [(d, e) for d, e, _ in f] == [
        (datetime(2026, 12, 28), datetime(2026, 12, 28, 8)),
        (datetime(2026, 12, 28, 23), datetime(2026, 12, 29, 8)),
        (datetime(2026, 12, 29, 23), datetime(2026, 12, 30, 8)),
        (datetime(2026, 12, 30, 23), None),
    ]
    # Et toujours d'accord avec le planning, minute par minute.
    for m in range(0, 3 * 1440, 7):
        t = datetime(2026, 12, 28) + timedelta(minutes=m)
        assert is_locked([nuit, matin, jeux], t) == any(d <= t and (e is None or t < e) for d, e, _ in f), t
    assert fermetures([], lundi) == []


@banc
async def test_agenda_dans_le_releve(hass, hass_storage, hass_client_no_auth):
    from homeassistant.util import dt as dt_util

    from custom_components.pc_parental.const import MODE_LOCKED, MODE_OPEN

    await _monter(hass, hass_storage)
    client = await hass_client_no_auth()
    await _rodage(hass, client)
    coord = _coord(hass)
    pc = coord.store.pcs[PC[0]]
    la = dt_util.now()
    s = la.hour * 3600 + la.minute * 60
    pc["rules"] = [_plage((s + 7200) % 86400, (s + 10800) % 86400)]
    await coord.async_ecrire()
    rep = await _relever(client, PC)
    agenda = rep["agenda"]
    maintenant = la.timestamp()
    assert rep["action"] == "none" and agenda["mode"] == "vision" and agenda["jusqua"] > maintenant + 6 * 86400
    premiere = agenda["fermetures"][0]
    assert maintenant + 7000 < premiere["debut"] <= maintenant + 7200 and premiere["fin"] == premiere["debut"] + 3600
    assert "Soir" in premiere["motif"]
    assert "agenda" not in await _relever(client, TEL)

    # Fermé par un Décideur pour 3 h : la dérogation, puis plus rien de la plage qu'elle recouvre.
    coord.store.set_override(pc, MODE_LOCKED, 180, raison={"texte": "Pause"})
    await coord.async_ecrire()
    f = (await _relever(client, PC))["agenda"]["fermetures"]
    assert f[0]["debut"] <= maintenant + 60 and f[0]["motif"] == "Pause"
    assert f[1]["debut"] >= f[0]["fin"]
    # Ouvert pour 2 h 30 : la plage ne ferme qu'à la fin du temps accordé.
    coord.store.set_override(pc, MODE_OPEN, 150)
    await coord.async_ecrire()
    f = (await _relever(client, PC))["agenda"]["fermetures"]
    assert abs(f[0]["debut"] - (maintenant + 9000)) < 120 and f[0]["fin"] == premiere["fin"]


def test_agent_ecran_avant_le_reste():
    debut = AGENT.index("function Start-Agent")
    corps = AGENT[debut:]
    avance = corps.index("Set-VerrouAvance -Decision $garde -Attendre 10")
    for apres in ("\n    Set-PrioriteAgent\n", "Start-Sonde }", "Start-Tray }", "Get-Decision -Config", "Read-ListeNoire"):
        assert avance < corps.index(apres), apres
    # En ligne aussi : l'écran part avant la liste noire et le fichier hosts.
    assert corps.index("Set-VerrouAvance -Decision $decision") < corps.index("Sync-ListeNoire -Config")
    # PC supprimé de Home Assistant : l'écran posé d'avance ne reste pas.
    refus = corps[corps.index("-eq 401"):corps.index("Home Assistant injoignable :")]
    assert "Stop-EcranVerrou" in refus and "EtatPath" in refus
    assert "-Priority 4" in (CLIENT / "install.ps1").read_text(encoding="utf-8-sig")


@pytest.mark.skipif(not (shutil.which("powershell") or shutil.which("pwsh")), reason="PowerShell absent")
def test_agent_fonctions_du_demarrage():
    exe = shutil.which("powershell") or shutil.which("pwsh")
    r = subprocess.run([exe, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                        str(pathlib.Path(__file__).with_name("demarrage_agent_essai.ps1"))],
                       capture_output=True, timeout=120)
    assert r.returncode == 0, r.stdout.decode("utf-8", "replace") + r.stderr.decode("utf-8", "replace")

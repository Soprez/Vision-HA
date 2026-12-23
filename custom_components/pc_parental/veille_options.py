"""1.93.05 (l'auteur, retour 39) : le coin du logo (l'œil de Vision) sur l'écran de veille d'un appareil Android.

``logo`` : ``bas_gauche`` par défaut, un autre coin, ou ``cache``.

Réglé par le service ``pc_parental.veille_regler`` (administrateurs et automatisations), ou sur la télé elle-même ;
envoyé dans le bloc ``veille_options`` du relevé avec ``depuis`` (l'heure du réglage) : l'appareil applique un réglage
de Home Assistant plus récent que le dernier reçu, et garde sinon son propre choix.

2.5.12.86 : le bandeau du lecteur et le QR des invités sont partis avec la musique de Vision (Music Assistant la remplace) ;
leurs réglages encore enregistrés sont ignorés.
"""
from __future__ import annotations

import time
from typing import Any

COINS = ("haut_gauche", "haut_droite", "bas_gauche", "bas_droite")
PLACES = (*COINS, "cache")
REGLAGES_DEFAUT: dict[str, Any] = {"logo": "bas_gauche"}


def reglages(pc: dict[str, Any]) -> dict[str, Any]:
    brut = pc.get("veille_options") if isinstance(pc.get("veille_options"), dict) else {}
    return {"logo": brut.get("logo") if brut.get("logo") in PLACES else REGLAGES_DEFAUT["logo"]}


def regler(pc: dict[str, Any], changements: dict[str, Any]) -> dict[str, Any]:
    """Pose des réglages (clés inconnues ignorées) ; rend les réglages effectifs."""
    nouveaux = {**reglages(pc), **{k: v for k, v in changements.items() if k in REGLAGES_DEFAUT}}
    # Toujours plus récent que le réglage d'avant (l'appareil n'applique que du plus récent).
    avant = int((pc.get("veille_options") or {}).get("depuis") or 0) if isinstance(pc.get("veille_options"), dict) else 0
    pc["veille_options"] = {**nouveaux, "depuis": max(int(time.time() * 1000), avant + 1)}
    return reglages(pc)


def pour_releve(pc: dict[str, Any]) -> dict[str, Any] | None:
    """Rien tant que Home Assistant n'a rien réglé : l'appareil garde ses choix."""
    brut = pc.get("veille_options")
    if not isinstance(brut, dict) or not brut.get("depuis"):
        return None
    return {**reglages(pc), "depuis": int(brut["depuis"])}

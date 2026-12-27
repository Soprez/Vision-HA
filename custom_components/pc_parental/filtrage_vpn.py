"""Le filtrage DNS par VPN d'un appareil Android de Décideur, coupé ou remis depuis l'appli (Réglages › Filtrage DNS).

Certaines applis refusent de marcher dès qu'un VPN est actif, même celui de Vision qui ne capte que le DNS. Le module
« Filtrage web » le coupe pour toute la maison ; ici, un Décideur le coupe pour lui seul.

- Réservé aux appareils Android dont le rôle effectif a « gérer ». Le rôle est relu à chaque relevé : un appareil qui
  redevient celui d'un Demandeur est filtré de nouveau aussitôt, même si la coupure est encore enregistrée.
- Comme les règles, la coupure vaut pour la personne (tous ses appareils Android), ou pour l'appareil seul quand la
  personne est réglée « par appareil » ou que l'appareil n'a personne.
- L'appareil concerné ne reçoit plus le module « filtrage » : les applis déjà installées arrêtent leur VPN sans mise à jour.
- Les PC ne changent pas : leur agent n'utilise pas de VPN.
"""
from __future__ import annotations

import time
from typing import Any

from . import modules, roles

MODULE = "filtrage"
DUREE_HEURE_S = 3600
CHOIX = ("actif", "heure", "coupe")


def _cle(store, pc: dict[str, Any]) -> str:
    personne = str(pc.get("person") or "")
    return personne if personne and not store.regles_separees(pc) else "pc:" + str(pc.get("id") or "")


def possible(store, pc: dict[str, Any]) -> bool:
    """Cet appareil peut-il couper son filtrage ? (Android, rôle qui gère, module « Filtrage web » actif)"""
    plateforme = str(pc.get("platform") or (pc.get("agent") or {}).get("platform") or "")
    return plateforme == "android" and roles.a(store, pc, "gerer") and not modules.coupe(store, MODULE)


def _fin(store, pc: dict[str, Any], maintenant: float | None = None) -> int | None:
    """None : filtrage actif ; 0 : coupé jusqu'à nouvel ordre ; sinon l'heure de reprise (secondes)."""
    fin = store.filtrage_coupe.get(_cle(store, pc))
    if fin is None or (fin and fin <= (time.time() if maintenant is None else maintenant)):
        return None
    return int(fin)


def coupe(store, pc: dict[str, Any], maintenant: float | None = None) -> bool:
    return possible(store, pc) and _fin(store, pc, maintenant) is not None


def modules_pour(store, pc: dict[str, Any], liste: list[str]) -> list[str]:
    """Les modules à envoyer à cet appareil : sans le filtrage s'il y est coupé."""
    return [m for m in liste if m != MODULE] if coupe(store, pc) else liste


def pour_releve(store, pc: dict[str, Any]) -> dict[str, Any] | None:
    """Ce que l'appli affiche ; None : la ligne n'existe pas sur cet appareil."""
    if not possible(store, pc):
        return None
    fin = _fin(store, pc)
    return {"coupe": fin is not None, "jusqua": fin or 0}


def regler(store, pc: dict[str, Any], decision: str) -> None:
    """ValueError si le choix est inconnu, PermissionError si cet appareil n'y a pas droit."""
    if decision not in CHOIX:
        raise ValueError(decision)
    if not possible(store, pc):
        raise PermissionError(pc.get("id"))
    cle = _cle(store, pc)
    if decision == "actif":
        store.filtrage_coupe.pop(cle, None)
    else:
        store.filtrage_coupe[cle] = int(time.time()) + DUREE_HEURE_S if decision == "heure" else 0

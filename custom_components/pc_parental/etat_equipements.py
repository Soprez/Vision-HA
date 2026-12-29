"""2.5.12.107 : l'état des équipements du lieu (une passerelle, une chaudière, des caméras…), pour les Décideurs.

L'administrateur donne la liste avec le service `pc_parental.etat_regler`. Rien n'est jamais notifié ni piloté : l'appli
montre une carte « À regarder » quand quelque chose ne va pas, et l'écran « État » quand on l'ouvre.

Un équipement :
- `nom` ;
- `entites` : les entités qui prouvent qu'il répond ; il est injoignable quand AUCUNE ne répond depuis `delai` minutes ;
- `fige` (minutes, 0 = jamais) : il répond encore, mais aucune de ces entités n'a bougé depuis ce temps ;
- `defaut` et `normal` : une entité de panne, et les valeurs qui veulent dire « tout va bien » (off et 0 sans réglage).

Rien n'est enregistré d'autre que ces réglages : l'état est relu de Home Assistant à chaque demande.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any

from homeassistant.core import HomeAssistant, State
from homeassistant.util import dt as dt_util

OK = "ok"
ATTENTE = "attente"  # ne répond plus, mais depuis moins de `delai` : souvent un redémarrage
COUPE = "coupe"
FIGE = "fige"
DEFAUT = "defaut"
SOUCIS = (COUPE, DEFAUT, FIGE)

MUETTES = ("unavailable", "unknown")
NORMAL = ("off", "0")
DELAI = 5
MAX = 30
MAX_NOM = 60


def _valeur(v: Any) -> str:
    """« 0.0 » et « 0 » sont la même valeur ; la casse ne compte pas."""
    texte = str(v).strip()
    try:
        return f"{float(texte):g}"
    except ValueError:
        return texte.lower()


def regler(store, elements: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Remplace la liste. ValueError (avec ce qui ne va pas) si un équipement est mal décrit."""
    propres: list[dict[str, Any]] = []
    for e in elements[:MAX]:
        nom = str(e.get("nom") or "").strip()[:MAX_NOM]
        defaut = str(e.get("defaut") or "")
        entites = list(dict.fromkeys(str(x) for x in e.get("entites") or [])) or ([defaut] if defaut else [])
        if not nom or not entites:
            raise ValueError(nom or "nom")
        propres.append({
            "nom": nom, "entites": entites, "defaut": defaut,
            "normal": [str(x) for x in e.get("normal") or NORMAL],
            "delai": int(e.get("delai", DELAI)), "fige": int(e.get("fige") or 0),
        })
    store.equipements = propres
    return propres


def _ts(quand: datetime | None) -> int:
    return int(quand.timestamp()) if quand is not None else 0


def _un(hass: HomeAssistant, e: dict[str, Any], maintenant: float) -> dict[str, Any]:
    etats: list[State] = [s for x in e["entites"] if (s := hass.states.get(x)) is not None]
    vivants = [s for s in etats if s.state not in MUETTES]
    # Seul un capteur donne un relevé : une caméra ou un interrupteur peut rester des heures dans le même état.
    releve = max((_ts(s.last_reported) for s in vivants if s.entity_id.startswith("sensor.")), default=0)
    fiche = {"nom": e["nom"], "etat": OK, "depuis": 0, "releve": releve, "valeur": ""}
    if not vivants:
        depuis = max((_ts(s.last_changed) for s in etats), default=0)
        # Une entité que Home Assistant n'a pas encore chargée n'est pas une panne.
        recent = maintenant - depuis < e["delai"] * 60 if etats else not hass.is_running
        return fiche | {"etat": ATTENTE if recent else COUPE, "depuis": depuis}
    panne = hass.states.get(e["defaut"]) if e["defaut"] else None
    if panne is not None and panne.state not in MUETTES and _valeur(panne.state) not in {_valeur(n) for n in e["normal"]}:
        return fiche | {"etat": DEFAUT, "depuis": _ts(panne.last_changed), "valeur": panne.state[:40]}
    dernier = max(_ts(s.last_reported) for s in vivants)
    if e["fige"] and maintenant - dernier >= e["fige"] * 60:
        return fiche | {"etat": FIGE, "depuis": dernier}
    return fiche


def etat(hass: HomeAssistant, store) -> dict[str, Any] | None:
    """Ce que l'appli montre à un Décideur ; None tant que rien n'est réglé (aucune tuile)."""
    if not store.equipements:
        return None
    maintenant = dt_util.utcnow().timestamp()
    liste = [_un(hass, e, maintenant) for e in store.equipements]
    return {"liste": liste, "soucis": sum(1 for f in liste if f["etat"] in SOUCIS)}

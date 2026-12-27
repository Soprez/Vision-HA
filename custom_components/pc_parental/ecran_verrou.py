"""2.5.12.31 : l'écran de blocage de Vision sur les PC Windows (agent 1.96.0).

Jusqu'ici, un PC fermé voyait sa session déconnectée : l'utilisateur tombait sur l'écran de connexion de Windows
et ne pouvait plus rien demander. L'agent 1.96.0 affiche à la place un écran plein écran, au-dessus des fenêtres,
d'où l'on peut demander du temps (avec un motif) ou faire ouvrir le PC sur place par le code de gestion.

Ce module dit à l'agent, au relevé d'un PC fermé (`ecran_verrou`) :
- `mode` : « vision » (l'écran de Vision) ou « windows » (la déconnexion d'avant), réglé par PC
  (interrupteur « Écran de blocage Vision », allumé par défaut) ;
- `source`, `motif` et `reouverture` : pourquoi c'est fermé (la plage, le Décideur, la règle…) et jusqu'à quand ;
- `demande` / `redemander` : la demande de temps en attente, ou l'heure à partir de laquelle on peut redemander ;
- `couper_son` : l'écran coupe le son tant qu'il est là.

2.5.12.33 : le même bloc part aussi aux téléphones et aux télés (appli Android 1.95.0), pour que leur écran de
blocage dise la vraie raison ; `mode` et `couper_son` n'y servent pas.

Un agent plus ancien ignore ce bloc ; un agent 1.96.0 face à un Home Assistant plus ancien (pas de bloc) garde la
déconnexion. 2.5.12.42 : `taches`, la liste « À faire » de la maison (taches.py). Le code tapé sur l'écran passe par `POST /api/pc_parental/code` avec `ouvrir` (code_gestion.py).
"""

from __future__ import annotations

from typing import Any

from .const import SOURCE_OVERRIDE, SOURCE_TACHE

MODES = ("vision", "windows")
OUVRIR_MINUTES = (15, 30, 60, 120)


def mode(pc: dict[str, Any]) -> str:
    """« vision » sauf si l'écran de Vision a été éteint pour ce PC."""
    return "windows" if (pc or {}).get("ecran_verrou") == "windows" else "vision"


def regler(pc: dict[str, Any], vision: bool) -> None:
    pc["ecran_verrou"] = "vision" if vision else "windows"


def minutes_ouvrir(brut: Any) -> int:
    """La durée demandée par l'écran, ramenée à l'une des durées proposées (30 min si elle est illisible)."""
    try:
        m = int(brut)
    except (TypeError, ValueError):
        return 30
    return min(OUVRIR_MINUTES, key=lambda v: abs(v - m))


def _hhmm(secondes: int) -> str:
    secondes = int(secondes) % 86400
    return "{:02d}:{:02d}".format(secondes // 3600, secondes // 60 % 60)


def raison(store, pc: dict[str, Any], etat: dict[str, Any], langue: str | None = None) -> str:
    """La raison de la fermeture ; 2.5.12.91 : et la tâche qui gardera l'appareil fermé ensuite, s'il y en a une."""
    from . import textes

    tache = str(etat.get("tache") or "")
    if etat.get("source") == SOURCE_TACHE:
        return textes.t("ecran_verrou.raison_tache", langue, tache=tache)
    texte = _raison(store, pc, etat, langue)
    return "{} {}".format(texte, textes.t("ecran_verrou.raison_tache_aussi", langue, tache=tache)) if tache else texte


def _raison(store, pc: dict[str, Any], etat: dict[str, Any], langue: str | None = None) -> str:
    """Pourquoi ce PC est fermé, en une phrase, toujours (JA, 19/12) : la plage horaire, le Décideur, la règle
    (motif d'une automatisation), le bruit ou la pause générale."""
    from . import son as _son, textes

    override = etat.get("override") or None
    if etat.get("source") == SOURCE_OVERRIDE and override:
        r = override.get("raison") or {}
        if r.get("texte"):
            return str(r["texte"])[:200]
        if r.get("cle"):
            champs = {k: v for k, v in r.items() if k != "cle"}
            cle = str(r["cle"])
            # 2.5.12.33 : un téléphone ou une télé n'est pas « l'ordinateur ».
            if cle == "ecran_verrou.raison_decideur" and not _son.est_pc(pc):
                cle = "ecran_verrou.raison_decideur_appareil"
            try:
                return textes.t(cle, langue, **champs)
            except Exception:  # noqa: BLE001  (une clé d'une version future : la phrase générale)
                pass
        if override.get("pause_generale"):  # pause_generale.MARQUE, posée avant la 2.5.12.31
            return textes.t("ecran_verrou.raison_pause", langue)
        return textes.t("ecran_verrou.raison_inconnue", langue)
    from homeassistant.util import dt as dt_util

    from .planner import plage_en_cours

    plage = plage_en_cours(store.regles_pour(pc), dt_util.now().replace(tzinfo=None))
    if plage is None:
        return textes.t("ecran_verrou.raison_inconnue", langue)
    debut, fin = _hhmm(plage["start"]), _hhmm(plage["end"])
    nom = str(plage.get("name") or "").strip()
    if nom:
        return textes.t("ecran_verrou.raison_plage", langue, nom=nom, debut=debut, fin=fin)
    return textes.t("ecran_verrou.raison_plage_sans_nom", langue, debut=debut, fin=fin)


def pour_releve(store, pc: dict[str, Any], etat: dict[str, Any], langue: str | None = None,
                hass=None) -> dict[str, Any] | None:
    """Le bloc `ecran_verrou` du relevé d'un PC fermé ; None quand il est ouvert.

    2.5.12.42 : `taches`, les tâches encore à faire de la liste choisie (taches.py), affichées en lecture seule."""
    if not etat.get("locked"):
        return None
    from .store import _ts

    reouverture = 0
    override = etat.get("override") or None
    if etat.get("source") == SOURCE_OVERRIDE and override:
        reouverture = int(float(override.get("until") or 0))
    elif etat.get("source") != SOURCE_TACHE and etat.get("next_change"):
        reouverture = int(_ts(etat["next_change"]))
    if reouverture and pc.get("person"):
        # 2.5.12.54 : les minutes gagnées aux questions (« par_bonne ») avancent l'heure affichée.
        try:
            from . import questions as _qz

            reouverture -= _qz.credit(store, str(pc["person"]), float(reouverture)) * 60
        except Exception:  # noqa: BLE001 - l'heure d'avant vaut mieux que pas d'écran
            pass
    demande = None
    d = pc.get("demande")
    if isinstance(d, dict) and d.get("minutes"):
        demande = {"minutes": int(d["minutes"]), "ts": int(float(d.get("ts") or 0))}
    try:
        redemander = int(store.redemande_jusqua(pc, *store.TEMPS))
    except Exception:  # noqa: BLE001  (un réglage illisible ne bloque jamais le relevé)
        redemander = 0
    return {
        "mode": mode(pc),
        "source": "override" if etat.get("source") == SOURCE_OVERRIDE else "planning",
        "motif": raison(store, pc, etat, langue),
        "reouverture": reouverture,
        "demande": demande,
        "redemander": redemander,
        "couper_son": True,
        "taches": _taches(hass, store, pc),
        "taches_detail": _taches_detail(hass, store, pc),
        "tache": etat.get("source") == SOURCE_TACHE,
    }


def _taches(hass, store, pc=None) -> list[str]:
    if hass is None:
        return []
    from . import taches

    return taches.ouvertes(hass, store, pc)


def _taches_detail(hass, store, pc) -> list[dict[str, Any]]:
    """2.5.12.91 : les mêmes tâches avec de quoi les déclarer faites (agent et appli 1.117.0)."""
    if hass is None:
        return []
    from . import taches_gestion

    try:
        return taches_gestion.pour_appareil(hass, store, pc)
    except Exception:  # noqa: BLE001  (l'écran de blocage s'affiche même sans ses tâches)
        return []

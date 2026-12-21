"""Questions bonus (2.5.12.43, module « Temps gagné ») : gagner du temps en répondant juste.

Une personne répond, sur son appareil, à une série de questions adaptées à son niveau d'études ; une série réussie
(par défaut 10 bonnes réponses) donne des minutes (par défaut 10), au plus tant par jour (par défaut 30).

Deux modes, réglés par personne :
- « immediat » : la série réussie ajoute ses minutes tout de suite sur tous les appareils de la personne ;
- « avance » : possible seulement pendant une coupure qui finit dans les N minutes (N = minutes gagnées) : une plage
  du planning, ou une fermeture posée avec une heure de fin (Décideur, automatisation) ; la série réussie rouvre
  l'appareil en avance.

Banque : questions générées (tables de multiplication, par niveau) et questions saisies par l'administrateur
(une ou plusieurs réponses acceptées, par niveau et/ou par personne). Import et export en CSV.

Anti-triche : tout se décide ici. L'appareil ne reçoit que le texte et un jeton à usage unique ; la réponse attendue
reste dans Home Assistant. Réponse trop rapide refusée, question expirée, trois erreurs = série perdue et pause.
Un appareil fermé à la main (Décideur, automatisation : dérogation « fermé ») ne gagne rien en mode « immediat » ;
en mode « avance », seulement dans les N minutes avant l'heure de fin de cette fermeture (sans heure de fin : rien).

Stockage : `store.questions = {"banque": [...], "reglages": {personne: {...}}, "suivi": {personne: {...}}}`.
"""
from __future__ import annotations

import csv
import io
import random
import secrets
import time
import unicodedata
from datetime import datetime
from typing import Any

NIVEAUX = ("cp", "ce1", "ce2", "cm1", "cm2", "6e", "5e", "4e", "3e", "2nde", "1re", "term", "superieur")
MODES = ("immediat", "avance")

OBJECTIF_DEFAUT = 10
MINUTES_DEFAUT = 10
MAX_DEFAUT = 30
ERREURS_MAX = 3
PAUSE_PERTE = 5 * 60
DELAI_MIN = 1.5
DELAI_MAX = 60
BANQUE_MAX = 2000
TEXTE_MAX = 300

# Tables de multiplication par niveau : (tables, plus grand facteur).
_TABLES: dict[str, tuple[tuple[int, ...], int]] = {
    "cp": ((1, 2), 5),
    "ce1": ((2, 3, 4, 5), 10),
    "ce2": ((2, 3, 4, 5, 6, 10), 10),
    "cm1": (tuple(range(2, 10)), 10),
    "cm2": (tuple(range(1, 11)), 10),
}
_TABLES_GRANDS = (tuple(range(2, 13)), 12)

_ALEA = random.SystemRandom()


class Refus(Exception):
    """Un geste refusé : `cle` est la raison (catalogue « qz.<cle> »), `champs` ses valeurs."""

    def __init__(self, cle: str, **champs: Any) -> None:
        super().__init__(cle)
        self.cle = cle
        self.champs = champs


# ------------------------------------------------------------------ magasin


def donnees(store) -> dict[str, Any]:
    d = getattr(store, "questions", None)
    if not isinstance(d, dict):
        store.questions = d = {}
    d.setdefault("banque", [])
    d.setdefault("reglages", {})
    d.setdefault("suivi", {})
    return d


def charger(brut: Any) -> dict[str, Any]:
    """Relit ce que le magasin a écrit (tolère l'absence et les entrées abîmées)."""
    brut = brut if isinstance(brut, dict) else {}
    return {
        "banque": [dict(q) for q in (brut.get("banque") or []) if isinstance(q, dict) and q.get("id")],
        "reglages": {str(k): dict(v) for k, v in dict(brut.get("reglages") or {}).items() if isinstance(v, dict)},
        "suivi": {str(k): dict(v) for k, v in dict(brut.get("suivi") or {}).items() if isinstance(v, dict)},
    }


# ------------------------------------------------------------------ réglages


def reglage(store, personne: str) -> dict[str, Any] | None:
    return donnees(store)["reglages"].get(str(personne or ""))


def regler(store, personne: str, niveau: str, mode: str = "immediat", objectif: int = OBJECTIF_DEFAUT,
           minutes: int = MINUTES_DEFAUT, plafond: int = MAX_DEFAUT, tables: bool = True) -> None:
    """Pose (ou retire, niveau vide) le réglage d'une personne. ValueError(champ) si refusé."""
    personne = str(personne or "").strip()
    if not personne.startswith("person."):
        raise ValueError("personne")
    d = donnees(store)
    niveau = str(niveau or "").strip().lower()
    if not niveau:
        d["reglages"].pop(personne, None)
        d["suivi"].pop(personne, None)
        return
    if niveau not in NIVEAUX:
        raise ValueError("niveau")
    if mode not in MODES:
        raise ValueError("mode")
    objectif, minutes, plafond = int(objectif), int(minutes), int(plafond)
    if not 1 <= objectif <= 50:
        raise ValueError("objectif")
    if not 1 <= minutes <= 240 or not 1 <= plafond <= 720 or plafond < minutes:
        raise ValueError("minutes")
    d["reglages"][personne] = {"niveau": niveau, "mode": mode, "objectif": objectif, "minutes": minutes,
                               "max": plafond, "tables": bool(tables)}
    # Un réglage changé annule la série en cours (pas le compte du jour).
    (d["suivi"].get(personne) or {}).pop("serie", None)


# ------------------------------------------------------------------ banque


def normaliser(texte: Any) -> str:
    """Réponse comparable : minuscules, sans accents ni espaces superflus, virgule décimale = point."""
    t = unicodedata.normalize("NFKD", str(texte or "")).encode("ascii", "ignore").decode().lower().strip()
    t = " ".join(t.replace(",", ".").split())
    return t.rstrip(".") if t.rstrip(".") else t


def _liste(brut: Any, permis: tuple[str, ...] | None = None) -> list[str]:
    if isinstance(brut, str):
        brut = brut.replace("|", ",").split(",")
    sortie = []
    for x in brut or []:
        x = str(x).strip()
        if not x:
            continue
        if permis is not None:
            x = x.lower()
            if x not in permis:
                raise ValueError("niveau")
        if x not in sortie:
            sortie.append(x)
    return sortie


def ajouter(store, question: str, reponses: Any, niveaux: Any = (), personnes: Any = (), qid: str = "") -> str:
    """Ajoute (ou remplace, `qid` donné) une question saisie. Rend son identifiant. ValueError(champ) si refusé."""
    question = " ".join(str(question or "").split())[:TEXTE_MAX]
    if not question:
        raise ValueError("question")
    reps = [r[:TEXTE_MAX] for r in _liste(reponses) if normaliser(r)]
    if not reps:
        raise ValueError("reponses")
    niv = _liste(niveaux, NIVEAUX)
    pers = [p for p in _liste(personnes) if p.startswith("person.")]
    if not niv and not pers:
        raise ValueError("cible")
    banque = donnees(store)["banque"]
    fiche = {"id": qid or secrets.token_hex(4), "question": question, "reponses": reps, "niveaux": niv,
             "personnes": pers, "actif": True}
    for i, q in enumerate(banque):
        if q["id"] == fiche["id"]:
            fiche["actif"] = q.get("actif", True)
            banque[i] = fiche
            return fiche["id"]
    if qid:
        raise ValueError("id")
    if len(banque) >= BANQUE_MAX:
        raise ValueError("trop")
    banque.append(fiche)
    return fiche["id"]


def retirer(store, qid: str) -> bool:
    banque = donnees(store)["banque"]
    avant = len(banque)
    banque[:] = [q for q in banque if q["id"] != qid]
    return len(banque) != avant


def activer(store, qid: str, actif: bool) -> bool:
    for q in donnees(store)["banque"]:
        if q["id"] == qid:
            q["actif"] = bool(actif)
            return True
    return False


CSV_COLONNES = ("niveaux", "personnes", "question", "reponses")


def exporter(store) -> str:
    """La banque saisie en CSV (séparateur « ; », listes séparées par « | »)."""
    sortie = io.StringIO()
    w = csv.writer(sortie, delimiter=";", lineterminator="\n")
    w.writerow(CSV_COLONNES)
    for q in donnees(store)["banque"]:
        w.writerow(["|".join(q.get("niveaux") or []), "|".join(q.get("personnes") or []), q["question"],
                    "|".join(q.get("reponses") or [])])
    return sortie.getvalue()


def importer(store, texte: str, remplacer: bool = False) -> tuple[int, list[int]]:
    """Ajoute les lignes d'un CSV (même format que l'export). Rend (ajoutées, numéros de lignes refusées)."""
    lignes = list(csv.reader(io.StringIO(str(texte or "")), delimiter=";"))
    if lignes and [c.strip().lower() for c in lignes[0][:4]] == list(CSV_COLONNES):
        lignes = lignes[1:]
        decalage = 2
    else:
        decalage = 1
    if remplacer:
        donnees(store)["banque"].clear()
    ajoutees, refusees = 0, []
    for n, ligne in enumerate(lignes, start=decalage):
        if not any(c.strip() for c in ligne):
            continue
        ligne = (ligne + ["", "", "", ""])[:4]
        try:
            ajouter(store, ligne[2], ligne[3], ligne[0], ligne[1])
            ajoutees += 1
        except ValueError:
            refusees.append(n)
    return ajoutees, refusees


def _generees(niveau: str) -> list[tuple[str, str, list[str]]]:
    """Les tables de multiplication du niveau : [(id, texte, réponses)]."""
    tables, plus_grand = _TABLES.get(niveau, _TABLES_GRANDS)
    return [(f"x{a}x{b}", f"{a} × {b}", [str(a * b)]) for a in tables for b in range(1, plus_grand + 1)]


def reserve(store, personne: str) -> list[tuple[str, str, list[str]]]:
    """Toutes les questions qu'on peut poser à cette personne : [(id, texte, réponses)]."""
    r = reglage(store, personne)
    if not r:
        return []
    niveau = r["niveau"]
    sortie = [(q["id"], q["question"], list(q["reponses"])) for q in donnees(store)["banque"]
              if q.get("actif", True) and (niveau in (q.get("niveaux") or []) or personne in (q.get("personnes") or []))]
    if r.get("tables", True):
        sortie += _generees(niveau)
    return sortie


# ------------------------------------------------------------------ séries


def _suivi(store, personne: str, jour: str) -> dict[str, Any]:
    s = donnees(store)["suivi"].setdefault(personne, {})
    if s.get("date") != jour:
        s["date"], s["accorde"] = jour, 0
    return s


def reste(store, personne: str, jour: str) -> int:
    r = reglage(store, personne)
    if not r:
        return 0
    return max(0, int(r["max"]) - int(_suivi(store, personne, jour).get("accorde") or 0))


def _tirer(store, personne: str, serie: dict[str, Any], maintenant: float) -> dict[str, Any]:
    pool = reserve(store, personne)
    vues = set(serie.get("vues") or [])
    libres = [q for q in pool if q[0] not in vues] or pool
    qid, texte, reps = _ALEA.choice(libres)
    serie.setdefault("vues", []).append(qid)
    serie["question"] = {"jeton": secrets.token_urlsafe(12), "id": qid, "texte": texte, "attendu": reps,
                         "pose": maintenant}
    return serie["question"]


def public(serie: dict[str, Any] | None, objectif: int) -> dict[str, Any] | None:
    """Ce que l'appareil voit d'une série : jamais la réponse attendue."""
    if not serie:
        return None
    q = serie.get("question") or {}
    return {"bonnes": int(serie.get("bonnes") or 0), "erreurs": int(serie.get("erreurs") or 0),
            "objectif": objectif, "erreurs_max": ERREURS_MAX,
            "question": {"jeton": q["jeton"], "texte": q["texte"]} if q else None}


def commencer(store, personne: str, maintenant: float, jour: str, possible: str | None) -> dict[str, Any]:
    """Commence (ou reprend) une série. `possible` : None si l'appareil peut gagner du temps, sinon la raison."""
    r = reglage(store, personne)
    if not r:
        raise Refus("inactif")
    s = _suivi(store, personne, jour)
    serie = s.get("serie")
    if serie and serie.get("question"):
        return serie
    if float(s.get("pause") or 0) > maintenant:
        raise Refus("pause", minutes=max(1, int((float(s["pause"]) - maintenant + 59) // 60)))
    if reste(store, personne, jour) <= 0:
        raise Refus("plafond", max=r["max"])
    if possible:
        raise Refus(possible, minutes=r["minutes"])
    if not reserve(store, personne):
        raise Refus("vide")
    s["serie"] = serie = {"bonnes": 0, "erreurs": 0, "vues": [], "debut": maintenant}
    _tirer(store, personne, serie, maintenant)
    return serie


def repondre(store, personne: str, jeton: str, reponse: Any, maintenant: float, jour: str) -> dict[str, Any]:
    """Corrige une réponse. Rend {"juste", "attendu", "fin": None|"gagne"|"perdu", "serie"}.

    "gagne" : l'appelant donne le temps (`accorder`). Refus("jeton"/"trop_vite"/"expiree") si la réponse n'est pas lue.
    """
    s = _suivi(store, personne, jour)
    serie = s.get("serie") or {}
    q = serie.get("question") or {}
    if not q or not secrets.compare_digest(str(q.get("jeton") or ""), str(jeton or "")):
        raise Refus("jeton")
    ecoule = maintenant - float(q.get("pose") or 0)
    if ecoule < DELAI_MIN:
        raise Refus("trop_vite")
    attendu = list(q.get("attendu") or [])
    if ecoule > DELAI_MAX:
        juste = False
    else:
        juste = normaliser(reponse) in {normaliser(a) for a in attendu}
    serie["question"] = None
    if juste:
        serie["bonnes"] = int(serie.get("bonnes") or 0) + 1
    else:
        serie["erreurs"] = int(serie.get("erreurs") or 0) + 1
    r = reglage(store, personne) or {"objectif": OBJECTIF_DEFAUT}
    fin = None
    if serie["bonnes"] >= int(r["objectif"]):
        fin = "gagne"
    elif serie["erreurs"] >= ERREURS_MAX:
        fin = "perdu"
        s["pause"] = maintenant + PAUSE_PERTE
    if fin:
        s.pop("serie", None)
        s["series"] = int(s.get("series") or 0) + 1
        if fin == "gagne":
            s["gagnees"] = int(s.get("gagnees") or 0) + 1
    else:
        _tirer(store, personne, serie, maintenant)
    return {"juste": juste, "attendu": attendu[0] if attendu else "", "expiree": ecoule > DELAI_MAX,
            "fin": fin, "serie": serie if not fin else {"bonnes": serie["bonnes"], "erreurs": serie["erreurs"]}}


def accorder(store, personne: str, jour: str) -> int:
    """Les minutes d'une série gagnée, rognées au plafond du jour ; les compte."""
    r = reglage(store, personne)
    if not r:
        return 0
    s = _suivi(store, personne, jour)
    donne = min(int(r["minutes"]), reste(store, personne, jour))
    s["accorde"] = int(s.get("accorde") or 0) + donne
    return donne


# ------------------------------------------------------------------ appareils


def possible(store, appareils: list[dict[str, Any]], mode: str, minutes: int,
             moment: datetime, maintenant: float) -> tuple[str | None, list[dict[str, Any]]]:
    """Peut-on gagner du temps maintenant ? Rend (raison du refus ou None, appareils qui recevront le temps)."""
    from .const import MODE_LOCKED

    if not appareils:
        return "aucun_appareil", []

    def ferme_a_la_main(pc: dict[str, Any]) -> float | None:
        """Fermé par une dérogation en cours : son heure de fin (0 : sans fin) ; None sinon."""
        o = pc.get("override") or {}
        fin = float(o.get("until") or 0)
        if o.get("mode") == MODE_LOCKED and (not fin or fin > maintenant):
            return fin
        return None

    if mode != "avance":
        if any(ferme_a_la_main(pc) is not None for pc in appareils):
            return "verrou", []
        return None, appareils
    cibles = []
    for pc in appareils:
        fin = ferme_a_la_main(pc)
        if fin is not None:
            # Fermé par un Décideur ou une automatisation : seulement si la fin est connue et proche.
            if fin and fin - maintenant <= minutes * 60:
                cibles.append(pc)
            continue
        o = pc.get("override") or {}
        if o.get("mode") and (not o.get("until") or float(o["until"]) > maintenant):
            continue  # déjà ouvert par une dérogation
        if not store.planning_locked(pc, moment):
            continue
        suivant = store.next_change(pc, moment)
        if suivant is not None and (suivant - moment).total_seconds() <= minutes * 60:
            cibles.append(pc)
    return (None, cibles) if cibles else ("hors_creneau", [])


def journal(store, personne: str) -> dict[str, Any]:
    s = donnees(store)["suivi"].get(personne) or {}
    return {"date": s.get("date") or "", "accorde": int(s.get("accorde") or 0), "series": int(s.get("series") or 0),
            "gagnees": int(s.get("gagnees") or 0), "en_cours": bool(s.get("serie"))}


def maintenant() -> float:
    return time.time()

"""Questions bonus (2.5.12.43, module « Temps gagné ») : gagner du temps en répondant juste.

Une personne répond, sur son appareil, à une série de questions adaptées à son niveau d'études ; une série réussie
(par défaut 10 bonnes réponses) donne des minutes (par défaut 10), au plus tant par jour (par défaut 30).

Trois modes, réglés par personne :
- « immediat » : la série réussie ajoute ses minutes tout de suite sur tous les appareils de la personne ;
- « avance » : possible seulement pendant une coupure qui finit dans les N minutes (N = minutes gagnées) : une plage
  du planning, ou une fermeture posée avec une heure de fin (Décideur, automatisation) ; la série réussie rouvre
  l'appareil en avance ;
- « par_bonne » (2.5.12.47) : pendant toute coupure dont l'heure de fin est connue, chaque bonne réponse avance la
  réouverture de N minutes ; quand l'avance rejoint l'heure actuelle, l'appareil rouvre.

Banque : questions générées (tables de multiplication, par niveau), banque intégrée par niveau (questions_banque/,
QCM avec images, 2.5.12.47 ; CM1 à 2nde (2nde en 2.5.12.114), plusieurs fichiers par niveau, outils/questions_banque.py, 2.5.12.55 ;
« révision » ajoute les niveaux d'avant du même cycle, la 3e revoit tout depuis le CM1) et questions saisies par
l'administrateur (réponses acceptées, mauvais choix pour un QCM, image, par niveau et/ou par personne). CSV.

Anti-triche : tout se décide ici. L'appareil ne reçoit que le texte et un jeton à usage unique ; la réponse attendue
reste dans Home Assistant. Réponse trop rapide refusée, question expirée, trois erreurs = série perdue et pause.
Un appareil fermé à la main (Décideur, automatisation : dérogation « fermé ») ne gagne rien en mode « immediat » ;
en mode « avance », seulement dans les N minutes avant l'heure de fin de cette fermeture (sans heure de fin : rien).

Stockage : `store.questions = {"banque": [...], "reglages": {personne: {...}}, "suivi": {personne: {...}}}`.
`defis` (2.5.12.112) : par personne et matière, les dernières réponses qui font monter ou redescendre (voir DEFI_MONTEE).
"""
from __future__ import annotations

import base64
import csv
import io
import json
import random
import re
import secrets
import time
import unicodedata
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Any

NIVEAUX = ("cp", "ce1", "ce2", "cm1", "cm2", "6e", "5e", "4e", "3e", "2nde", "1re", "term", "superieur")
MODES = ("immediat", "avance", "par_bonne")
# Cycles : la « révision » ajoute les niveaux d'avant du même cycle (la 3e revoit tout depuis le CM1).
CYCLES = (("cp", "ce1", "ce2"), ("cm1", "cm2", "6e", "5e", "4e", "3e"), ("2nde", "1re", "term"), ("superieur",))
REVISION_DEFAUT = ("3e", "term")

OBJECTIF_DEFAUT = 10
MINUTES_DEFAUT = 10
MAX_DEFAUT = 30
# 2.5.12.50 (retour de l'auteur) : plus de série perdue ni de pause après 3 erreurs (« pas motivant »). Une erreur
# reprend une bonne réponse (série) ou les minutes d'une bonne réponse (« par_bonne ») : cliquer au hasard sur un QCM
# (une chance sur quatre) ne rapporte donc rien, et on peut toujours continuer à répondre.
ERREURS_MAX = 0  # gardé dans le contrat des appareils (0 : pas de limite)
DELAI_MIN = 1.0
DELAI_MAX = 300
# 2.5.12.67 (demande de l'auteur) : un temps limité par question, de 30 s à 10 s, selon le niveau de la personne et
# la question. Réglage par personne « chrono » : 0 = selon le niveau et la question, -1 = sans limite, 10 à 60 = fixe.
CHRONO_MIN, CHRONO_MAX = 10, 30
# Un temps fixe peut aller jusqu'à 60 s (l'auteur, 22/12 : « règle le temps des questions à 1 min ») ; le calcul auto reste à 30 s au plus.
CHRONO_FIXE_MAX = 60
CHRONO_AUTO, CHRONO_AUCUN = 0, -1
CHRONO_BASE = {"cp": 30, "ce1": 30, "ce2": 30, "cm1": 30, "cm2": 28, "6e": 26, "5e": 24, "4e": 22, "3e": 20,
               "2nde": 18, "1re": 17, "term": 16, "superieur": 15}
LECTURE_APRES_ERREUR = 6  # s pour lire la correction et son « pourquoi » avant que le temps de la suivante parte
CHRONO_SAISIE = 4         # s pour taper une réponse (table, question sans choix)
CHRONO_CHIFFRE = 5        # s par chiffre au-delà de deux dans un calcul de tête (voir effort_calcul)
CHRONO_CALCUL_MAX = 15    # s de calcul en plus, au plus
CHRONO_MARGE = 3          # s de tolérance (réseau, affichage) avant qu'une réponse soit « hors temps »
BANQUE_MAX = 2000
TEXTE_MAX = 300
CHOIX_MAX = 5           # mauvais choix d'un QCM (plus la bonne réponse)
IMAGE_MAX = 150_000     # octets d'une image (PNG ou JPEG)
PART_TABLES = 0.25      # part des tables quand il y a aussi d'autres questions
POIDS_THEME_MAX = 150
# Avec la révision, la moitié des tirages (hors tables) vient du niveau de la personne : la 3e reste la 3e.
PART_NIVEAU = 0.5
# Tirage adaptatif : une matière souvent ratée ces ADAPT_JOURS derniers jours sort plus souvent (jusqu'à ×3), une
# matière réussie moins souvent (jamais moins de ×0,5). Facteur = 0,5 + 3 × taux d'erreur lissé, borné.
ADAPT_JOURS = 14
ADAPT_MIN, ADAPT_MAX = 0.5, 3.0
ADAPT_REPONSES_MIN = 5   # en dessous, la matière garde son poids normal
FAIBLES_REPONSES_MIN = 10  # pour figurer parmi les points faibles
EXPLICATION_MAX = 300  # le « pourquoi » d'une réponse, montré après la correction   # poids d'un thème au tirage : son nombre de questions, plafonné
NOM_IMAGE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,47}\.(png|jpg)$")
DOSSIER_INTEGREE = Path(__file__).parent / "questions_banque"


_ALEA = random.SystemRandom()

# 2.5.12.76 (demande de l'auteur) : les calculs montent doucement en difficulté. Deux échelles par personne,
# « + » (additions) et « x » (multiplications), de 1 à 5 ; le palier 5 ouvre les calculs longs de la banque.
#   + : 1) somme jusqu'à 10  2) jusqu'à 20  3) deux chiffres + un chiffre  4) deux chiffres + deux  5) banque
#   x : 1) tables de 1, 2, 5, 10  2) + 3 et 4  3) tables de 1 à 10  4) × 10, × 100, deux chiffres × un
#       5) tout mélangé, plus les calculs de la banque (jamais deux nombres à deux chiffres : décision de l'auteur)
# Montée : PALIER_MONTEE[1] justes sur les PALIER_MONTEE[0] dernières réponses du palier ; descente : moins de
# PALIER_DESCENTE[1] justes sur les PALIER_DESCENTE[0] dernières.
ECHELLES = ("+", "x")
PALIER_MAX = 5
PALIER_MONTEE = (20, 17)
PALIER_DESCENTE = (10, 5)
THEME_CALCUL = "calcul"
# 2.5.12.76 : l'aide (une règle, une formule) s'affiche à côté de la question tant que le thème n'est pas acquis :
# moins de AIDE_REPONSES réponses ou moins de AIDE_ACQUIS de réussite sur les ADAPT_JOURS derniers jours.
AIDE_MAX = 240
AIDE_REPONSES = 20
AIDE_ACQUIS = 0.8  # clé de thème des additions (le libellé est traduit par la carte)
_TABLES_PALIER = {1: (1, 2, 5, 10), 2: (1, 2, 3, 4, 5, 10), 3: tuple(range(1, 11))}
# Une opération seule de la banque (« 35 × 30 = ? ») : réservée au palier 5 de son échelle.
_OPERATION = re.compile(r"^[\d\u00a0\u202f ,]+ ([+\u2212×÷]) [\d\u00a0\u202f ,]+ = \?$")

# 2.5.12.112 (demande de l'auteur) : les « défis ». Dans une matière nettement réussie au niveau de la personne, une
# partie des questions vient du niveau au-dessus ; un défi réussi vaut plus, une erreur ne coûte pas plus.
#   montée : DEFI_MONTEE[1] justes sur les DEFI_MONTEE[0] dernières réponses du niveau ;
#   retour : DEFI_RETOUR[1] justes ou moins sur les DEFI_RETOUR[0] derniers défis.
# Une matière sans question au-dessus (fin de la banque) quitte seulement la révision des niveaux d'avant.
# La valeur ne dépasse pas 2 : au-delà, répondre au hasard à un QCM de quatre choix rapporterait du temps.
DEFI_MONTEE = (12, 10)
DEFI_RETOUR = (10, 4)
DEFI_QUESTIONS_MIN = 5       # il en faut au moins autant au-dessus, sinon les mêmes reviennent sans cesse
DEFI_PARTS = (2, 3, 4)       # une question sur 2, 3 ou 4 de la matière
DEFI_VALEURS = (1, 2)
DEFI_EXCLUS_MAX = 40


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
    d.setdefault("stats", {})
    d.setdefault("paliers", {})
    d.setdefault("defis", {})
    return d


def charger(brut: Any) -> dict[str, Any]:
    """Relit ce que le magasin a écrit (tolère l'absence et les entrées abîmées)."""
    brut = brut if isinstance(brut, dict) else {}
    return {
        "banque": [dict(q) for q in (brut.get("banque") or []) if isinstance(q, dict) and q.get("id")],
        "reglages": {str(k): dict(v) for k, v in dict(brut.get("reglages") or {}).items() if isinstance(v, dict)},
        "suivi": {str(k): dict(v) for k, v in dict(brut.get("suivi") or {}).items() if isinstance(v, dict)},
        "stats": {str(k): dict(v) for k, v in dict(brut.get("stats") or {}).items() if isinstance(v, dict)},
        "paliers": {str(k): dict(v) for k, v in dict(brut.get("paliers") or {}).items() if isinstance(v, dict)},
        "defis": {str(k): {str(t): dict(e) for t, e in v.items() if isinstance(e, dict)}
                  for k, v in dict(brut.get("defis") or {}).items() if isinstance(v, dict)},
    }


# ------------------------------------------------------------------ réglages


def reglage(store, personne: str) -> dict[str, Any] | None:
    return donnees(store)["reglages"].get(str(personne or ""))


def regler(store, personne: str, niveau: str, mode: str = "immediat", objectif: int = OBJECTIF_DEFAUT,
           minutes: int = MINUTES_DEFAUT, plafond: int = MAX_DEFAUT, tables: bool = True,
           integree: bool = True, revision: bool | None = None, chrono: int = CHRONO_AUTO,
           adaptatif: bool = True, defi: bool | None = None, defi_part: int | None = None,
           defi_valeur: int | None = None, defi_exclus: Any = None) -> None:
    """Pose (ou retire, niveau vide) le réglage d'une personne. ValueError(champ) si refusé.

    Les champs « defi… » (2.5.12.112) absents gardent leur valeur : une automatisation d'avant ne coupe pas les défis."""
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
    chrono = int(chrono)
    if chrono not in (CHRONO_AUTO, CHRONO_AUCUN) and not CHRONO_MIN <= chrono <= CHRONO_FIXE_MAX:
        raise ValueError("chrono")
    if revision is None:
        revision = niveau in REVISION_DEFAUT
    avant = d["reglages"].get(personne)
    a = avant or {}
    defi = bool(a.get("defi", False) if defi is None else defi)
    defi_part = int(a.get("defi_part", DEFI_PARTS[0]) if defi_part is None else defi_part)
    defi_valeur = int(a.get("defi_valeur", DEFI_VALEURS[-1]) if defi_valeur is None else defi_valeur)
    if defi_part not in DEFI_PARTS or defi_valeur not in DEFI_VALEURS:
        raise ValueError("defi")
    if defi_exclus is None:
        defi_exclus = a.get("defi_exclus") or []
    elif isinstance(defi_exclus, str):
        defi_exclus = [defi_exclus]
    defi_exclus = sorted({str(t).strip()[:40] for t in defi_exclus if str(t).strip()})[:DEFI_EXCLUS_MAX]
    d["reglages"][personne] = {"niveau": niveau, "mode": mode, "objectif": objectif, "minutes": minutes,
                               "max": plafond, "tables": bool(tables), "integree": bool(integree),
                               "revision": bool(revision), "chrono": chrono,
                               "adaptatif": bool(adaptatif), "defi": defi, "defi_part": defi_part,
                               "defi_valeur": defi_valeur, "defi_exclus": defi_exclus}
    # Un réglage changé annule la série en cours et l'avance acquise (pas le compte du jour). 2.5.12.83 : l'avance
    # reste si le mode et les minutes par réponse ne changent pas (changer le temps par question ne la coûte pas).
    (d["suivi"].get(personne) or {}).pop("serie", None)
    if (avant or {}).get("mode") != mode or (avant or {}).get("minutes") != minutes:
        (d["suivi"].get(personne) or {}).pop("credit", None)


def poser_avance(store, personne: str, minutes: int) -> int:
    """2.5.12.83 : un Décideur pose l'avance d'une personne (minutes déjà gagnées, reportées ; 0 l'efface)."""
    if not reglage(store, personne):
        raise ValueError("personne")
    s = donnees(store)["suivi"].setdefault(personne, {})
    minutes = max(0, min(720, int(minutes)))
    if minutes:
        s["credit"] = {"min": minutes, "depuis": maintenant()}
    else:
        s.pop("credit", None)
    return minutes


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


def ajouter(store, question: str, reponses: Any, niveaux: Any = (), personnes: Any = (), qid: str = "",
            faux: Any = (), image: str = "", theme: str = "", explication: str = "") -> str:
    """Ajoute (ou remplace, `qid` donné) une question saisie. Rend son identifiant. ValueError(champ) si refusé.

    `faux` : les mauvais choix d'un QCM (la question se pose alors avec des boutons) ; `image` : le nom d'une image
    de la banque intégrée ou envoyée par l'administrateur ; `theme` : une étiquette (« Maths ») ; `explication` : le
    « pourquoi » montré après la réponse.
    """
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
    bons = {normaliser(r) for r in reps}
    mauvais = [f[:TEXTE_MAX] for f in _liste(faux) if normaliser(f) and normaliser(f) not in bons][:CHOIX_MAX]
    image = str(image or "").strip().lower()
    if image and not NOM_IMAGE.match(image):
        raise ValueError("image")
    banque = donnees(store)["banque"]
    fiche = {"id": qid or secrets.token_hex(4), "question": question, "reponses": reps, "niveaux": niv,
             "personnes": pers, "actif": True}
    if mauvais:
        fiche["faux"] = mauvais
    if image:
        fiche["image"] = image
    theme = " ".join(str(theme or "").split())[:40]
    if theme:
        fiche["theme"] = theme
    explication = " ".join(str(explication or "").split())[:EXPLICATION_MAX]
    if explication:
        fiche["explication"] = explication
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


CSV_COLONNES = ("niveaux", "personnes", "question", "reponses", "faux", "image", "theme", "explication")


def exporter(store) -> str:
    """La banque saisie en CSV (séparateur « ; », listes séparées par « | »)."""
    sortie = io.StringIO()
    w = csv.writer(sortie, delimiter=";", lineterminator="\n")
    w.writerow(CSV_COLONNES)
    for q in donnees(store)["banque"]:
        w.writerow(["|".join(q.get("niveaux") or []), "|".join(q.get("personnes") or []), q["question"],
                    "|".join(q.get("reponses") or []), "|".join(q.get("faux") or []), q.get("image") or "",
                    q.get("theme") or "", q.get("explication") or ""])
    return sortie.getvalue()


def importer(store, texte: str, remplacer: bool = False) -> tuple[int, list[int]]:
    """Ajoute les lignes d'un CSV (même format que l'export). Rend (ajoutées, numéros de lignes refusées)."""
    lignes = list(csv.reader(io.StringIO(str(texte or "")), delimiter=";"))
    if lignes and [c.strip().lower() for c in lignes[0][:4]] == list(CSV_COLONNES[:4]):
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
        ligne = (ligne + [""] * 8)[:8]
        try:
            ajouter(store, ligne[2], ligne[3], ligne[0], ligne[1], faux=ligne[4], image=ligne[5], theme=ligne[6],
                    explication=ligne[7])
            ajoutees += 1
        except ValueError:
            refusees.append(n)
    return ajoutees, refusees


def _x_table(a: int, b: int) -> str:
    """Le « pourquoi » d'un produit des tables : une façon de le retrouver (catalogue serveur, langue de la requête)."""
    from . import textes  # import tardif : questions.py reste chargeable seul (outils, essais)

    p = a * b
    if 1 in (a, b):
        return textes.t("questions.x_table_1", a=a, b=b, p=p)
    if 10 in (a, b):
        return textes.t("questions.x_table_10", a=a, b=b, p=p)
    for facteur in (9, 5, 2):
        if facteur in (a, b):
            n = b if a == facteur else a
            return textes.t(f"questions.x_table_{facteur}", n=n, dix=n * 10, p=p)
    g, k = max(a, b), min(a, b)
    return textes.t("questions.x_table_autre", a=a, b=b, g=g, k=k, k1=k - 1, g_k1=g * (k - 1), p=p)


_INTEGREE: dict[str, list[dict[str, Any]]] | None = None
_IMAGES: dict[str, bytes] = {}


def charger_integree(dossier_admin: str | Path | None = None) -> None:
    """Lit la banque intégrée (un JSON par niveau) et les images (intégrées, puis celles de l'administrateur).

    Lecture de fichiers : à appeler hors de la boucle (executor) ; les essais l'appellent directement.
    """
    global _INTEGREE
    banque: dict[str, list[dict[str, Any]]] = {}
    # Un niveau peut avoir plusieurs fichiers : « 6e.json », « 6e-anglais.json »… (identifiants uniques par niveau).
    for f in sorted(DOSSIER_INTEGREE.glob("*.json")):
        niveau = f.stem.partition("-")[0]
        if niveau not in NIVEAUX:
            continue
        try:
            brut = json.loads(f.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        sortie = banque.setdefault(niveau, [])
        for q in brut.get("questions") or []:
            if not isinstance(q, dict) or not q.get("id") or not q.get("q") or not q.get("r"):
                continue
            reps = q["r"] if isinstance(q["r"], list) else [q["r"]]
            sortie.append({"id": f"i-{niveau}-{q['id']}", "texte": str(q["q"]), "reponses": [str(r) for r in reps],
                           "faux": [str(x) for x in q.get("faux") or []][:CHOIX_MAX], "image": str(q.get("img") or ""),
                           "theme": str(q.get("theme") or brut.get("theme") or ""), "groupe": "banque",
                           "niveau": niveau, "explication": str(q.get("x") or "")[:EXPLICATION_MAX]})
            if q.get("a"):
                sortie[-1]["aide"] = str(q["a"])[:AIDE_MAX]
                if q.get("ai"):
                    sortie[-1]["aide_image"] = str(q["ai"])  # 2.5.12.81 : l'illustration de la leçon
            if m := _OPERATION.match(str(q["q"])):
                sortie[-1]["echelle"] = "+" if m.group(1) in "+\u2212" else "x"
    for dossier in (DOSSIER_INTEGREE / "images", Path(dossier_admin) if dossier_admin else None):
        if dossier is None or not dossier.is_dir():
            continue
        for f in dossier.iterdir():
            if NOM_IMAGE.match(f.name) and f.stat().st_size <= IMAGE_MAX:
                _IMAGES[f.name] = f.read_bytes()
    _INTEGREE = banque


def integree(niveau: str) -> list[dict[str, Any]]:
    if _INTEGREE is None:
        charger_integree()
    return list((_INTEGREE or {}).get(niveau) or [])


def image_valide(donnees_image: bytes) -> str | None:
    """« png » ou « jpg » si les octets en sont, sinon None."""
    if donnees_image.startswith(b"\x89PNG\r\n\x1a\n"):
        return "png"
    if donnees_image.startswith(b"\xff\xd8\xff"):
        return "jpg"
    return None


def garder_image(nom: str, donnees_image: bytes) -> None:
    """Une image envoyée par l'administrateur, gardée en mémoire (l'appelant l'écrit sur disque)."""
    _IMAGES[nom] = donnees_image


def image(nom: str) -> str:
    """L'image en base64 (vide si inconnue)."""
    brut = _IMAGES.get(str(nom or ""))
    return base64.b64encode(brut).decode("ascii") if brut else ""


def niveaux_vus(niveau: str, revision: bool) -> list[str]:
    """Le niveau, et avec la révision les niveaux d'avant du même cycle."""
    if not revision:
        return [niveau]
    for cycle in CYCLES:
        if niveau in cycle:
            return list(cycle[: cycle.index(niveau) + 1])
    return [niveau]


def _fiche(qid: str, texte: str, reps: list[str], faux=(), image_nom: str = "", theme: str = "",
           groupe: str = "banque", niveau: str = "", explication: str = "") -> dict[str, Any]:
    return {"id": qid, "texte": texte, "reponses": list(reps), "faux": list(faux or []), "image": image_nom or "",
            "theme": theme or "", "groupe": groupe, "niveau": niveau, "explication": explication or ""}


def reserve(store, personne: str) -> list[dict[str, Any]]:
    """Toutes les questions qu'on peut poser à cette personne (fiches « id, texte, reponses, faux, image… »)."""
    r = reglage(store, personne)
    if not r:
        return []
    return _reserve(store, personne, r, niveaux_vus(r["niveau"], bool(r.get("revision"))))


def _reserve(store, personne: str, r: dict[str, Any], niveaux: list[str], calculs_aussi: bool = True) -> list[dict[str, Any]]:
    sortie = [_fiche(q["id"], q["question"], q["reponses"], q.get("faux"), q.get("image", ""), q.get("theme", ""),
                     niveau=next((n for n in niveaux if n in (q.get("niveaux") or [])), r["niveau"]),
                     explication=q.get("explication", ""))
              for q in donnees(store)["banque"]
              if q.get("actif", True) and (set(niveaux) & set(q.get("niveaux") or [])
                                           or calculs_aussi and personne in (q.get("personnes") or []))]
    avec_echelles = bool(r.get("tables", True))
    ouvertes = {e for e in ECHELLES if not avec_echelles or palier(store, personne, e) >= PALIER_MAX}
    if r.get("integree", True):
        for n in niveaux:
            # fiches déjà prêtes (niveau compris, lecture seule) : pas de copie par question
            sortie += [q for q in integree(n) if not q.get("echelle") or q["echelle"] in ouvertes]
    if avec_echelles and calculs_aussi:
        for e in ECHELLES:
            sortie += calculs(r["niveau"], e, palier(store, personne, e))
    return sortie


# ------------------------------------------------------------------ défis (2.5.12.112)


def niveau_dessus(niveau: str) -> str:
    """Le niveau juste au-dessus ("" s'il n'y en a pas)."""
    i = NIVEAUX.index(niveau) + 1 if niveau in NIVEAUX else len(NIVEAUX)
    return NIVEAUX[i] if i < len(NIVEAUX) else ""


def _theme(q: dict[str, Any]) -> str:
    return str(q.get("theme") or "").strip()[:40] or "autre"


def questions_dessus(store, personne: str) -> dict[str, list[dict[str, Any]]]:
    """Par matière, les questions du niveau au-dessus ; une matière trop pauvre n'y est pas."""
    r = reglage(store, personne)
    dessus = niveau_dessus(r["niveau"]) if r else ""
    par_theme: dict[str, list[dict[str, Any]]] = {}
    # Une question saisie pour les deux niveaux reste une question normale.
    communes = {q["id"] for q in donnees(store)["banque"] if r and r["niveau"] in (q.get("niveaux") or [])}
    if dessus:
        for q in _reserve(store, personne, r, [dessus], calculs_aussi=False):
            if q["id"] not in communes:
                par_theme.setdefault(_theme(q), []).append(q)
    return {t: qs for t, qs in par_theme.items() if len(qs) >= DEFI_QUESTIONS_MIN}


def _defi(store, personne: str, theme: str) -> dict[str, Any]:
    """L'état d'une matière : `actif`, `h` (réponses au niveau), `hd` (défis), `t` (temps des bonnes réponses, s).

    Il ne vaut que pour le niveau où il a été mesuré : après un changement de classe, tout repart de zéro."""
    niveau = str((reglage(store, personne) or {}).get("niveau") or "")
    e = (donnees(store)["defis"].get(personne) or {}).get(theme)
    if isinstance(e, dict) and e.get("niveau") == niveau:
        return e
    return {"niveau": niveau, "actif": False, "h": [], "hd": [], "t": []}


def defi_actif(store, personne: str, theme: str) -> bool:
    r = reglage(store, personne) or {}
    return bool(r.get("defi")) and theme not in (r.get("defi_exclus") or []) and bool(_defi(store, personne, theme).get("actif"))


def noter_defi(store, personne: str, q: dict[str, Any], juste: bool, temps: float | None = None) -> None:
    """Compte une réponse pour les défis : la matière monte ou revient quand c'est net."""
    r = reglage(store, personne)
    if not r or q.get("groupe") == "tables" or not (q.get("defi") or q.get("niveau") == r["niveau"]):
        return
    theme = _theme(q)
    e = _defi(store, personne, theme)
    n_m, j_m = DEFI_MONTEE
    n_r, j_r = DEFI_RETOUR
    cle, taille = ("hd", n_r) if q.get("defi") else ("h", n_m)
    e[cle] = [*(e.get(cle) or []), 1 if juste else 0][-taille:]
    if juste and temps is not None and not q.get("defi"):
        e["t"] = [*(e.get("t") or []), round(max(0.0, temps), 1)][-n_m:]
    donnees(store)["defis"].setdefault(personne, {})[theme] = e
    if not r.get("defi") or theme in (r.get("defi_exclus") or []):
        return
    if not e.get("actif"):
        if len(e["h"]) >= n_m and sum(e["h"]) >= j_m and (r.get("revision") or theme in questions_dessus(store, personne)):
            e["actif"], e["hd"] = True, []
        return
    # Sans question au-dessus (seule la révision est quittée), le retour se juge sur les réponses du niveau.
    derniers = e["hd"] if q.get("defi") else ([] if theme in questions_dessus(store, personne) else e["h"][-n_r:])
    if len(derniers) >= n_r and sum(derniers) <= j_r:
        e["actif"], e["h"], e["hd"] = False, [], []


def forcer_defi(store, personne: str, theme: str, actif: bool) -> bool:
    """Un Décideur lance ou retire les défis d'une matière. ValueError(champ) si refusé."""
    r = reglage(store, personne)
    if not r:
        raise ValueError("personne")
    theme = str(theme or "").strip()[:40]
    if not theme or theme not in defis_ouverts(store, personne):
        raise ValueError("defi")
    donnees(store)["defis"].setdefault(personne, {})[theme] = {
        **_defi(store, personne, theme), "actif": bool(actif), "h": [], "hd": []}
    return bool(actif)


def defis_ouverts(store, personne: str) -> dict[str, bool]:
    """Les matières où un défi a un sens : True avec des questions au-dessus, False si seule la révision peut s'arrêter."""
    r = reglage(store, personne)
    if not r:
        return {}
    sortie = dict.fromkeys(questions_dessus(store, personne), True)
    if len(niveaux_vus(r["niveau"], bool(r.get("revision")))) > 1:
        for q in _reserve(store, personne, r, [r["niveau"]], calculs_aussi=False):
            sortie.setdefault(_theme(q), False)
    return dict(sorted(sortie.items()))


def etat_defis(store, personne: str) -> list[dict[str, Any]]:
    """Pour la carte : chaque matière, ses défis en cours et le compte des dernières réponses."""
    r = reglage(store, personne) or {}
    lignes = []
    for theme, dessus in defis_ouverts(store, personne).items():
        e = _defi(store, personne, theme)
        t = sorted(e.get("t") or [])
        h, hd = list(e.get("h") or []), list(e.get("hd") or [])
        lignes.append({"theme": theme, "actif": defi_actif(store, personne, theme), "dessus": dessus,
                       "exclu": theme in (r.get("defi_exclus") or []), "justes": sum(h), "reponses": len(h),
                       "defis_justes": sum(hd), "defis": len(hd), "temps": t[len(t) // 2] if t else None})
    return lignes


# ------------------------------------------------------------------ calculs progressifs


def palier_depart(niveau: str, echelle: str) -> int:
    """Le palier d'une personne qui commence : les additions sont acquises à partir de la 6e, pas les tables."""
    if echelle == "+" and niveau in NIVEAUX and NIVEAUX.index(niveau) >= NIVEAUX.index("6e"):
        return PALIER_MAX
    return 1


def palier(store, personne: str, echelle: str) -> int:
    e = (donnees(store)["paliers"].get(personne) or {}).get(echelle)
    if isinstance(e, dict) and isinstance(e.get("p"), int):
        return max(1, min(PALIER_MAX, e["p"]))
    return palier_depart(str((reglage(store, personne) or {}).get("niveau") or ""), echelle)


def paliers(store, personne: str) -> dict[str, int]:
    return {e: palier(store, personne, e) for e in ECHELLES}


def forcer_palier(store, personne: str, echelle: str, valeur: int) -> int:
    """Pose le palier d'une échelle (Décideur). ValueError(champ) si refusé."""
    if echelle not in ECHELLES:
        raise ValueError("echelle")
    valeur = int(valeur)
    if not 1 <= valeur <= PALIER_MAX:
        raise ValueError("palier")
    donnees(store)["paliers"].setdefault(str(personne), {})[echelle] = {"p": valeur, "h": []}
    return valeur


def avancer(store, personne: str, echelle: str, juste: bool) -> int:
    """Compte une réponse de l'échelle ; monte ou descend d'un palier quand c'est net. Rend le palier."""
    p = palier(store, personne, echelle)
    e = donnees(store)["paliers"].setdefault(personne, {}).setdefault(echelle, {"p": p, "h": []})
    h = [1 if x else 0 for x in (e.get("h") or [])][-(PALIER_MONTEE[0] - 1):] + [1 if juste else 0]
    n_m, j_m = PALIER_MONTEE
    n_d, j_d = PALIER_DESCENTE
    if p < PALIER_MAX and len(h) >= n_m and sum(h[-n_m:]) >= j_m:
        p, h = p + 1, []
    elif p > 1 and len(h) >= n_d and sum(h[-n_d:]) < j_d:
        p, h = p - 1, []
    e["p"], e["h"] = p, h
    return p


def _calcul(qid: str, texte: str, rep: int, echelle: str, niveau: str, explication: str, aide: str = "") -> dict[str, Any]:
    q = _fiche(qid, texte, [str(rep)], theme=THEME_TABLES if echelle == "x" else THEME_CALCUL, groupe="tables",
               niveau=niveau, explication=explication)
    q["echelle"] = echelle
    if aide:
        q["aide"] = aide
    return q


def aide_utile(store, personne: str, theme: str, aujourdhui: str) -> bool:
    """Vrai tant que la notion n'est pas acquise : peu de réponses récentes, ou trop d'erreurs."""
    j, f = _recentes(store, personne, aujourdhui, ADAPT_JOURS).get(theme or "autre", (0, 0))
    return j + f < AIDE_REPONSES or j < AIDE_ACQUIS * (j + f)


def calculs(niveau: str, echelle: str, p: int) -> list[dict[str, Any]]:
    """Les calculs d'un palier (au palier 5, tout mélangé : la banque ajoute ses calculs de tête)."""
    from . import textes  # import tardif : questions.py reste chargeable seul (outils, essais)

    t = textes.t
    sortie: list[dict[str, Any]] = []
    # Une aide par palier, la même pour tous ses calculs : une méthode, jamais un résultat.
    aide = t(f"questions.aide_{'x' if echelle == 'x' else 'p'}_{p}") if p < PALIER_MAX else ""
    if echelle == "x":
        if p in _TABLES_PALIER:
            # Dans les deux sens : 2 × 7 et 7 × 2 (demande de l'auteur : toutes les tables de 1 à 10).
            faits = sorted({x for a in _TABLES_PALIER[p] for b in range(1, 11) for x in ((a, b), (b, a))})
        else:
            faits = [(a, b) for a in _TABLES_PALIER[3] for b in range(1, 11)] if p == PALIER_MAX else []
            for _ in range(40 if p == 4 else 15):
                a, m = _ALEA.randint(2, 99), _ALEA.choice((10, 100))
                sortie.append(_calcul(f"x{a}x{m}", f"{a} × {m}", a * m, "x", niveau,
                                      t("questions.x_fois_10", a=a, m=m, p=a * m), aide))
                a, b = _ALEA.randint(11, 99), _ALEA.randint(2, 9)
                d, u = a - a % 10, a % 10
                sortie.append(_calcul(f"x{a}x{b}", f"{a} × {b}", a * b, "x", niveau,
                                      t("questions.x_decompose", a=a, b=b, d=d, u=u, pd=d * b, pu=u * b, p=a * b), aide))
        sortie += [_calcul(f"x{a}x{b}", f"{a} × {b}", a * b, "x", niveau, _x_table(a, b), aide) for a, b in faits]
        return list({q["id"]: q for q in sortie}.values())
    if p == 1:
        faits = [(a, b) for a in range(1, 10) for b in range(1, 10) if a + b <= 10]
    elif p == 2:
        faits = [(a, b) for a in range(2, 11) for b in range(2, 11) if 10 < a + b <= 20]
    elif p == 3:
        faits = [(_ALEA.randint(11, 89), _ALEA.randint(2, 9)) for _ in range(60)]
    elif p == 4:
        faits = [(_ALEA.randint(11, 89), _ALEA.randint(11, 89)) for _ in range(60)]
    else:
        return []
    for a, b in faits:
        s = a + b
        if p == 1:
            g, k = max(a, b), min(a, b)
            x = t("questions.x_plus_compter", a=a, b=b, g=g, k=k, s=s)
        elif p == 2:
            g, k = max(a, b), min(a, b)
            c = 10 - g
            x = t("questions.x_plus_dix", a=a, b=b, g=g, c=c, r=k - c, s=s) if g < 10 else \
                t("questions.x_plus_compter", a=a, b=b, g=g, k=k, s=s)
        else:
            x = t("questions.x_plus_dizaines", a=a, b=b, da=a - a % 10, db=b - b % 10, ua=a % 10, ub=b % 10,
                  dd=a - a % 10 + b - b % 10, uu=a % 10 + b % 10, s=s)
        sortie.append(_calcul(f"p{a}p{b}", f"{a} + {b}", s, "+", niveau, x, aide))
    return list({q["id"]: q for q in sortie}.values())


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


_CALCUL = re.compile(r"(\d[\d\u202f\u00a0 ]*(?:,\d+)?)\s*[×÷*]\s*(\d[\d\u202f\u00a0 ]*(?:,\d+)?)")


def effort_calcul(texte: str) -> float:
    """Le temps (s) en plus pour faire de tête les multiplications et divisions d'un énoncé.

    Compte les chiffres utiles des deux nombres (sans la virgule ni les zéros de fin : 35 × 30 se fait comme
    35 × 3) : jusqu'à 2 chiffres (7 × 8), c'est un réflexe ; chaque chiffre de plus coûte CHRONO_CHIFFRE s
    (12 × 3 ou 150 × 30 : +5 s, 11 × 12 ou 61 × 48 : +10 s). Plafonné à CHRONO_CALCUL_MAX."""
    total = 0.0
    for a, b in _CALCUL.findall(texte or ""):
        utiles = [re.sub(r"\D", "", n).rstrip("0") or "0" for n in (a, b)]
        chiffres = sum(0 if u == "1" else len(u) for u in utiles)  # × 10, × 100 : un décalage, pas un calcul
        total += max(0, chiffres - 2) * CHRONO_CHIFFRE
    return min(float(CHRONO_CALCUL_MAX), total)


def limite(r: dict[str, Any] | None, q: dict[str, Any], choix: list[str] | None = None) -> int:
    """Le temps (s) pour répondre à une question : 0 = sans limite.

    Auto : la base du niveau de la personne (30 s en CM1, 20 s en 3e), divisée par deux pour une table (un réflexe),
    plus le temps de poser un calcul (effort_calcul : 7 × 8 rien, 11 × 12 ou 22 × 13 bien plus), le temps de lire un long énoncé ou de longs choix, d'écrire une réponse ou de regarder une figure, moins un
    peu pour une question d'un niveau plus jeune (révision). Toujours entre 10 et 30 s."""
    r = r or {}
    fixe = int(r.get("chrono", CHRONO_AUTO) or 0)
    if fixe == CHRONO_AUCUN:
        return 0
    if fixe:
        return max(CHRONO_MIN, min(CHRONO_FIXE_MAX, fixe))
    niveau = str(r.get("niveau") or "cm1")
    t = float(CHRONO_BASE.get(niveau, CHRONO_MAX))
    choix = list(choix if choix is not None else q.get("choix") or [])
    calcul = effort_calcul(str(q.get("texte") or ""))
    if q.get("groupe") == "tables":
        t = t * 0.5 + CHRONO_SAISIE + calcul
    else:
        t += calcul
        lu = len(str(q.get("texte") or "")) + sum(len(str(c)) for c in choix)
        t += min(10.0, max(0, lu - 40) / 15)
        if not choix:
            t += CHRONO_SAISIE
        if q.get("image"):
            t += 5
        nq = str(q.get("niveau") or "")
        if nq in NIVEAUX and niveau in NIVEAUX:
            t -= min(4, 2 * max(0, NIVEAUX.index(niveau) - NIVEAUX.index(nq)))
            if NIVEAUX.index(nq) > NIVEAUX.index(niveau):
                t += 3  # 2.5.12.112 : un défi demande plus de réflexion
    return int(round(max(CHRONO_MIN, min(CHRONO_MAX, t))))


def _tirer(store, personne: str, serie: dict[str, Any], maintenant: float, lecture: int = 0) -> dict[str, Any]:
    pool = reserve(store, personne)
    tables = [q for q in pool if q["groupe"] == "tables"]
    autres = [q for q in pool if q["groupe"] != "tables"]
    # Les tables (une centaine de calculs) ne noient pas les autres questions : un quart des tirages.
    r = reglage(store, personne) or {}
    facteurs = facteurs_adaptatifs(store, personne, _jour_de(maintenant)) if r.get("adaptatif", True) else {}
    if tables and autres:
        part = min(0.5, max(0.1, PART_TABLES * facteurs.get(THEME_TABLES, 1.0)))
        pool = tables if _ALEA.random() < part else autres
    niveau = r.get("niveau")
    if autres and pool is not tables and niveau and len({q["niveau"] for q in autres}) > 1:
        du_niveau = [q for q in autres if q["niveau"] == niveau]
        d_avant = [q for q in autres if q["niveau"] != niveau]
        if du_niveau and d_avant:
            pool = du_niveau if _ALEA.random() < PART_NIVEAU else d_avant
    vues = set(serie.get("vues") or [])
    libres = [q for q in pool if q["id"] not in vues] or pool
    # Tirage par thème, chacun pesant son nombre de questions plafonné : le vocabulaire (des milliers de mots) ne
    # noie pas l'histoire ou les maths, et un thème de quelques questions ne revient pas sans cesse.
    par_theme: dict[str, list[dict[str, Any]]] = {}
    for q in libres:
        par_theme.setdefault(q["theme"], []).append(q)
    if len(par_theme) > 1:
        themes = sorted(par_theme)
        poids = [min(len(par_theme[t]), POIDS_THEME_MAX) * facteurs.get(t or "autre", 1.0) for t in themes]
        theme = _ALEA.choices(themes, weights=poids)[0]
        libres = par_theme[theme]
    # 2.5.12.112 : une matière réussie quitte la révision et reçoit des défis du niveau au-dessus.
    defi = False
    if pool is not tables and libres[0]["groupe"] != "tables" and defi_actif(store, personne, theme := _theme(libres[0])):
        dessus = questions_dessus(store, personne).get(theme) or []
        defi = bool(dessus) and _ALEA.random() < 1 / int(r.get("defi_part") or DEFI_PARTS[0])
        choisies = dessus if defi else [q for q in autres if q["niveau"] == niveau and _theme(q) == theme]
        libres = [q for q in choisies if q["id"] not in vues] or choisies or libres
    q = _ALEA.choice(libres)
    serie.setdefault("vues", []).append(q["id"])
    serie["vues"] = serie["vues"][-200:]
    choix: list[str] = []
    if q["faux"]:
        choix = [q["reponses"][0], *q["faux"]]
        _ALEA.shuffle(choix)
    serie["question"] = {"jeton": secrets.token_urlsafe(12), "id": q["id"], "texte": q["texte"], "attendu": q["reponses"],
                         "pose": maintenant, "choix": choix, "image": q["image"], "theme": q["theme"],
                          "niveau": q.get("niveau") or "", "groupe": q["groupe"], "explication": q.get("explication") or ""}
    if defi:
        serie["question"]["defi"] = True
        serie["question"]["valeur"] = int(r.get("defi_valeur") or 1)
    if q.get("echelle"):
        serie["question"]["echelle"] = q["echelle"]
    if q.get("aide"):
        cle = q["theme"] if q["groupe"] != "tables" else (THEME_CALCUL if q["theme"] == THEME_CALCUL else THEME_TABLES)
        # La notion d'un défi n'a peut-être pas été vue en classe : sa leçon s'affiche toujours.
        if defi or aide_utile(store, personne, cle, _jour_de(maintenant)):
            serie["question"]["aide"] = q["aide"]
            if q.get("aide_image"):
                serie["question"]["aide_image"] = q["aide_image"]
    serie["question"]["limite"] = limite(reglage(store, personne), serie["question"], choix)
    serie["question"]["lecture"] = int(lecture) if serie["question"]["limite"] else 0
    return serie["question"]


def public(serie: dict[str, Any] | None, objectif: int) -> dict[str, Any] | None:
    """Ce que l'appareil voit d'une série : jamais la réponse attendue."""
    if not serie:
        return None
    q = serie.get("question") or {}
    vue = None
    if q:
        vue = {"jeton": q["jeton"], "texte": q["texte"]}
        if q.get("choix"):
            vue["choix"] = list(q["choix"])
        if q.get("theme") and q.get("groupe") != "tables":  # « tables », « calcul » : des clés, pas des libellés
            vue["theme"] = q["theme"]
        if q.get("defi"):  # 2.5.12.112 : questions_http en fait la ligne « Maths · Défi … » dans la langue de l'appareil
            vue["defi"] = {"niveau": q.get("niveau") or "", "valeur": int(q.get("valeur") or 1)}
        if q.get("aide"):
            vue["aide"] = q["aide"]  # 2.5.12.76 : la notion à côté de la question (une règle, pas la réponse)
            # 2.5.12.81 (demande de l'auteur) : la leçon à droite de la question, avec son illustration.
            if q.get("aide_image") and (donnees_aide := image(q["aide_image"])):
                vue["aide_image"] = donnees_aide
                vue["aide_image_type"] = "jpg" if q["aide_image"].endswith(".jpg") else "png"
        if q.get("limite"):
            # 2.5.12.67 : le compte à rebours de l'appareil part après « lecture » s (la correction d'avant à lire).
            vue["limite"] = int(q["limite"])
            vue["lecture"] = int(q.get("lecture") or 0)
        if q.get("image") and (donnees_image := image(q["image"])):
            vue["image"] = donnees_image
            vue["image_type"] = "jpg" if q["image"].endswith(".jpg") else "png"
    return {"bonnes": int(serie.get("bonnes") or 0), "erreurs": int(serie.get("erreurs") or 0),
            "objectif": objectif, "erreurs_max": ERREURS_MAX, "question": vue}


def commencer(store, personne: str, maintenant: float, jour: str, possible: str | None) -> dict[str, Any]:
    """Commence (ou reprend) une série. `possible` : None si l'appareil peut gagner du temps, sinon la raison."""
    r = reglage(store, personne)
    if not r:
        raise Refus("inactif")
    s = _suivi(store, personne, jour)
    serie = s.get("serie")
    if serie and serie.get("question"):
        # 2.5.12.67 : une série reprise (écran rouvert) redonne tout son temps à la question en cours.
        serie["question"]["pose"], serie["question"]["lecture"] = maintenant, 0
        return serie
    s.pop("pause", None)  # 2.5.12.50 : plus de pause après des erreurs (une pause d'avant est levée)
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
    """Corrige une réponse. Rend {"juste", "attendu", "explication", "fin": None|"gagne", "serie", "valeur"}.

    `valeur` (2.5.12.112) : combien de bonnes réponses vaut celle-ci (un défi réussi en vaut deux, sauf réglage).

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
    lim = int(q.get("limite") or 0)
    # 2.5.12.67 : hors temps (ou réponse vide envoyée par l'appareil à la fin du compte à rebours) = fausse.
    hors_temps = bool(lim) and (ecoule > lim + int(q.get("lecture") or 0) + CHRONO_MARGE or not str(reponse or "").strip())
    if ecoule > DELAI_MAX or hors_temps:
        juste = False
    else:
        juste = normaliser(reponse) in {normaliser(a) for a in attendu}
    serie["question"] = None
    noter(store, personne, q, juste, jour)
    noter_defi(store, personne, q, juste, ecoule - int(q.get("lecture") or 0))
    valeur = max(1, int(q.get("valeur") or 1))
    r = reglage(store, personne) or {"objectif": OBJECTIF_DEFAUT}
    if juste:
        serie["bonnes"] = int(serie.get("bonnes") or 0) + (1 if r.get("mode") == "par_bonne" else valeur)
    else:
        serie["erreurs"] = int(serie.get("erreurs") or 0) + 1
        if r.get("mode") != "par_bonne":
            serie["bonnes"] = max(0, int(serie.get("bonnes") or 0) - 1)
    s.pop("pause", None)
    fin = None
    if r.get("mode") != "par_bonne" and serie["bonnes"] >= int(r["objectif"]):
        fin = "gagne"
    if fin:
        s.pop("serie", None)
        s["series"] = int(s.get("series") or 0) + 1
        if fin == "gagne":
            s["gagnees"] = int(s.get("gagnees") or 0) + 1
    else:
        _tirer(store, personne, serie, maintenant, 0 if juste else LECTURE_APRES_ERREUR)
    return {"juste": juste, "attendu": attendu[0] if attendu else "", "explication": q.get("explication") or "",
            "expiree": ecoule > DELAI_MAX, "hors_temps": hors_temps, "valeur": valeur,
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


# 2.5.12.70 : l'avance gagnée (« par_bonne ») vaut pour la personne, pas pour une heure de fin : chaque appareil
# fermé rouvre N minutes avant SA fin. Avant, elle était liée à la fin la plus proche de ses appareils (la télé de la
# chambre à 8 h, pas le PC à 14 h) et repartait de zéro dès que la règle de l'heure reposait le verrou avec une fin
# décalée d'une minute : des minutes comptées au plafond sans rien rouvrir.
CREDIT_DUREE = 24 * 3600  # une avance non utilisée tombe au bout d'un jour


def _credit_vivant(s: dict[str, Any]) -> dict[str, Any] | None:
    c = s.get("credit") or None
    if not c:
        return None
    t = maintenant()
    if float(c.get("depuis") or t) + CREDIT_DUREE < t:
        s.pop("credit", None)
        return None
    return c


def crediter(store, personne: str, jour: str, fin_coupure: float = 0.0, valeur: int = 1) -> int:
    """Mode « par_bonne » : une bonne réponse avance de N minutes la réouverture de chaque appareil fermé.

    `valeur` : un défi réussi compte pour plusieurs bonnes réponses (2.5.12.112).

    Rend les minutes d'avance acquises (rognées au maximum du jour). `fin_coupure` n'est plus qu'indicatif.
    """
    r = reglage(store, personne)
    if not r:
        return 0
    s = _suivi(store, personne, jour)
    c = _credit_vivant(s) or {"min": 0, "depuis": maintenant()}
    donne = min(int(r["minutes"]) * max(1, int(valeur)), reste(store, personne, jour))
    s["accorde"] = int(s.get("accorde") or 0) + donne
    c["min"] = int(c.get("min") or 0) + donne
    c.setdefault("depuis", maintenant())
    c.pop("fin", None)
    s["credit"] = c
    return int(c["min"])


def debiter(store, personne: str, jour: str, fin_coupure: float = 0.0) -> int:
    """Mode « par_bonne » : une erreur reprend les minutes d'une bonne réponse (jamais sous zéro). Rend l'avance."""
    r = reglage(store, personne)
    s = _suivi(store, personne, jour)
    c = _credit_vivant(s)
    if not r or not c:
        return 0
    repris = min(int(r["minutes"]), int(c.get("min") or 0))
    c["min"] = int(c.get("min") or 0) - repris
    s["accorde"] = max(0, int(s.get("accorde") or 0) - repris)
    return int(c["min"])


def deposer(store, personne: str, jour: str, minutes: int) -> int:
    """2.5.12.103 : des minutes gagnées autrement que par une question (une tâche validée) rejoignent la même avance.

    Même plafond du jour que les questions (MAX_DEFAUT sans réglage). Rend les minutes vraiment ajoutées ; l'avance
    repart pour CREDIT_DUREE."""
    r = reglage(store, personne)
    s = _suivi(store, personne, jour)
    donne = min(int(minutes), max(0, int(r["max"] if r else MAX_DEFAUT) - int(s.get("accorde") or 0)))
    if donne <= 0:
        return 0
    c = _credit_vivant(s) or {}
    s["accorde"] = int(s.get("accorde") or 0) + donne
    s["credit"] = {"min": int(c.get("min") or 0) + donne, "depuis": maintenant()}
    return donne


def reprendre(store, personne: str, jour: str, minutes: int) -> int:
    """2.5.12.103 : retire des minutes de l'avance (une tâche refusée), jamais sous zéro. Rend les minutes retirées.

    Le compte du jour ne baisse pas : refuser puis valider ne permet pas de dépasser le plafond."""
    c = _credit_vivant(_suivi(store, personne, jour))
    repris = min(max(0, int(minutes)), int((c or {}).get("min") or 0))
    if repris:
        c["min"] = int(c["min"]) - repris
    return repris


def credit(store, personne: str, fin_coupure: float = 0.0) -> int:
    """Les minutes d'avance acquises par la personne (pour chacun de ses appareils fermés)."""
    s = donnees(store)["suivi"].get(personne) or {}
    c = _credit_vivant(s)
    return int(c.get("min") or 0) if c else 0


def avec_credit(store) -> list[str]:
    """Les personnes qui ont une avance en cours."""
    return [p for p, s in (donnees(store)["suivi"] or {}).items() if credit(store, p)]


def solder(store, personne: str) -> None:
    """La coupure est rattrapée (appareil rouvert) : l'avance est consommée."""
    (donnees(store)["suivi"].get(personne) or {}).pop("credit", None)


# ------------------------------------------------------------------ appareils


def _fixe(store, pc: dict[str, Any], moment: datetime) -> bool:
    f = getattr(store, "fixe_en_cours", None)
    return bool(f and f(pc, moment))


def fin_coupure(store, pc: dict[str, Any], moment: datetime, maintenant: float) -> float | None:
    """L'heure (horodatage) à laquelle cet appareil fermé rouvrira : None s'il est ouvert ou si on ne la connaît pas."""
    from .const import MODE_LOCKED

    if _fixe(store, pc, moment):
        return None  # 2.5.12.83 : plage « fixe », les questions ne la raccourcissent pas
    o = pc.get("override") or {}
    fin = float(o.get("until") or 0)
    if o.get("mode") == MODE_LOCKED and (not fin or fin > maintenant):
        return fin or None
    if o.get("mode") and (not o.get("until") or fin > maintenant):
        return None  # déjà ouvert par une dérogation
    if not store.planning_locked(pc, moment):
        return None
    suivant = store.next_change(pc, moment)
    if suivant is None:
        return None
    return maintenant + max(0.0, (suivant - moment).total_seconds())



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

    if mode == "par_bonne":
        # Toute coupure dont on connaît la fin, aussi loin soit-elle.
        # 2.5.12.83 : pendant une plage « fixe », on répond aussi ; l'avance attend la suite (soirée prolongée).
        cibles = [pc for pc in appareils if fin_coupure(store, pc, moment, maintenant) or _fixe(store, pc, moment)]
        return (None, cibles) if cibles else ("hors_creneau_par_bonne", [])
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


# ------------------------------------------------------------------ statistiques

STATS_JOURS = 400  # jours gardés par personne (un peu plus d'une année scolaire)
THEME_TABLES = "tables"  # clé de thème des tables de multiplication (le libellé est traduit par la carte)


def noter(store, personne: str, q: dict[str, Any], juste: bool, jour: str) -> None:
    """Compte une réponse corrigée : par jour, niveau et thème, [justes, fausses]. Jamais le texte ni la réponse."""
    if q.get("groupe") == "tables":
        theme = THEME_CALCUL if q.get("theme") == THEME_CALCUL else THEME_TABLES
    else:
        theme = str(q.get("theme") or "").strip()[:40] or "autre"
    if q.get("echelle") in ECHELLES:
        avancer(store, personne, q["echelle"], juste)
    cle = f"{q.get('niveau') or '?'}|{theme}"
    p = donnees(store)["stats"].setdefault(personne, {})
    case = p.setdefault(jour, {}).setdefault(cle, [0, 0])
    case[0 if juste else 1] += 1
    if len(p) > STATS_JOURS:
        for vieux in sorted(p)[: len(p) - STATS_JOURS]:
            p.pop(vieux, None)


def statistiques(store, personne: str, aujourdhui: str, jours: int = 30) -> dict[str, Any]:
    """Résumé d'une personne : total, aujourd'hui, `jours` derniers jours, par thème et par niveau, courbe par jour."""
    p = donnees(store)["stats"].get(personne) or {}
    debut = (date.fromisoformat(aujourdhui) - timedelta(days=jours - 1)).isoformat() if aujourdhui else ""

    def somme(filtre) -> dict[str, Any]:
        j = f = 0
        par_theme: dict[str, list[int]] = {}
        par_niveau: dict[str, list[int]] = {}
        for d, cases in p.items():
            if not filtre(d):
                continue
            for cle, (bj, bf) in cases.items():
                niveau, _, theme = cle.partition("|")
                j, f = j + bj, f + bf
                for tab, k in ((par_theme, theme), (par_niveau, niveau)):
                    t = tab.setdefault(k, [0, 0])
                    t[0] += bj
                    t[1] += bf
        total = j + f
        return {"justes": j, "fausses": f, "total": total, "taux": round(100 * j / total) if total else None,
                "themes": {k: {"justes": a, "fausses": b} for k, (a, b) in sorted(par_theme.items())},
                "niveaux": {k: {"justes": a, "fausses": b} for k, (a, b) in sorted(par_niveau.items())}}

    courbe = []
    if aujourdhui:
        for i in range(jours):
            d = (date.fromisoformat(debut) + timedelta(days=i)).isoformat()
            cases = p.get(d) or {}
            courbe.append({"jour": d, "justes": sum(c[0] for c in cases.values()),
                           "fausses": sum(c[1] for c in cases.values())})
    return {"tout": somme(lambda d: True), "periode": somme(lambda d: d >= debut), "jours": jours,
            "faibles": points_faibles(store, personne, aujourdhui), "paliers": paliers(store, personne),
            "aujourdhui": somme(lambda d: d == aujourdhui), "courbe": courbe, "depuis": min(p) if p else ""}


def _jour_de(instant: float) -> str:
    """Le jour local (AAAA-MM-JJ) d'un instant : sert à lire les statistiques récentes."""
    try:
        return datetime.fromtimestamp(float(instant)).strftime("%Y-%m-%d")
    except (OverflowError, OSError, ValueError):
        return ""


def _recentes(store, personne: str, aujourdhui: str, jours: int) -> dict[str, list[int]]:
    """[justes, fausses] par thème sur les `jours` derniers jours, sans les niveaux au-dessus de la personne.

    2.5.12.112 : des défis ratés ne font pas d'une matière réussie un point faible."""
    niveau = str((reglage(store, personne) or {}).get("niveau") or "")
    dessus = set(NIVEAUX[NIVEAUX.index(niveau) + 1:]) if niveau in NIVEAUX else set()
    p = donnees(store)["stats"].get(personne) or {}
    if not aujourdhui:
        return {}
    try:
        debut = (date.fromisoformat(aujourdhui) - timedelta(days=jours - 1)).isoformat()
    except ValueError:
        return {}
    par_theme: dict[str, list[int]] = {}
    for d, cases in p.items():
        if not debut <= d <= aujourdhui:
            continue
        for cle, (bj, bf) in cases.items():
            if cle.partition("|")[0] in dessus:
                continue
            t = par_theme.setdefault(cle.partition("|")[2], [0, 0])
            t[0] += bj
            t[1] += bf
    return par_theme


def facteurs_adaptatifs(store, personne: str, aujourdhui: str) -> dict[str, float]:
    """Le poids de chaque thème selon les erreurs récentes : 0,5 + 3 × taux d'erreur lissé, entre 0,5 et 3."""
    sortie = {}
    for theme, (j, f) in _recentes(store, personne, aujourdhui, ADAPT_JOURS).items():
        if j + f < ADAPT_REPONSES_MIN:
            continue
        erreur = (f + 1) / (j + f + 2)  # lissé : quelques réponses ne font pas tout basculer
        sortie[theme] = round(min(ADAPT_MAX, max(ADAPT_MIN, 0.5 + 3 * erreur)), 2)
    return sortie


def points_faibles(store, personne: str, aujourdhui: str, combien: int = 3) -> list[dict[str, Any]]:
    """Les thèmes les plus ratés ces ADAPT_JOURS derniers jours (au moins FAIBLES_REPONSES_MIN réponses)."""
    lignes = [(f / (j + f), theme, j, f) for theme, (j, f) in _recentes(store, personne, aujourdhui, ADAPT_JOURS).items()
              if j + f >= FAIBLES_REPONSES_MIN and f]
    lignes.sort(key=lambda x: (-x[0], x[1]))
    return [{"theme": t, "justes": j, "fausses": f, "taux": round(100 * j / (j + f))} for _, t, j, f in lignes[:combien]]


def journal(store, personne: str) -> dict[str, Any]:
    s = donnees(store)["suivi"].get(personne) or {}
    return {"date": s.get("date") or "", "accorde": int(s.get("accorde") or 0), "series": int(s.get("series") or 0),
            "gagnees": int(s.get("gagnees") or 0), "en_cours": bool(s.get("serie"))}


def maintenant() -> float:
    return time.time()

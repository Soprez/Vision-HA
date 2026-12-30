"""Génère la banque intégrée des questions bonus (QCM), du CM1 à la 2nde.

    python outils/questions_banque.py

Écrit custom_components/pc_parental/questions_banque/<niveau>-<matière>.json (format léger, une ligne par
question) à partir des sources de outils/banque/ : gabarits calculés (maths, tables, conjugaisons) et listes
vérifiées (vocabulaire, cours). Les fichiers « <niveau>.json » (banque de départ, saisie à la main) ne sont pas
touchés. Refuse d'écrire si une question est mal formée (bonne réponse parmi les mauvais choix, doublon…).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from banque import cours, figures, francais, langues, maths  # noqa: E402

DOSSIER = Path(__file__).resolve().parent.parent / "custom_components" / "pc_parental" / "questions_banque"
NIVEAUX = ("cm1", "cm2", "6e", "5e", "4e", "3e", "2nde")
TEXTE_MAX = 300
EXPLICATION_MAX = 300
AIDE_MAX = 240

# (préfixe des identifiants, nom du fichier, thème par défaut, générateur(niveau) -> [Q])
SOURCES = [
    ("ma", "maths", "Maths", maths.generer),
    ("fi", "figures", "Maths", figures.generer),
    ("fr", "francais", "Français", francais.generer),
    ("co", "cours", "", cours.generer),
    ("en", "anglais", "Anglais", lambda n: langues.vocabulaire("anglais.txt", "anglais", n, "anglais")
     + langues.irreguliers(n) + langues.temps_anglais(n)),
    ("es", "espagnol", "Espagnol", lambda n: langues.vocabulaire("espagnol.txt", "espagnol", n, "espagnol")
     + (langues.temps_espagnol(n) if n in ("5e", "4e", "3e", "2nde") else [])),
]


def verifier(niveau: str, nom: str, questions) -> list[str]:
    erreurs, vus = [], set()
    for q in questions:
        cle = (q.q, q.r) if q.img else q.q
        if cle in vus:
            erreurs.append(f"{niveau}/{nom} : doublon « {q.q} »")
        vus.add(cle)
        faux = [f for f in q.faux if f]
        if q.r in faux or len(set(faux)) != len(faux) or len(faux) < 2:
            erreurs.append(f"{niveau}/{nom} : choix incorrects pour « {q.q} » : {q.r!r} / {faux!r}")
        if not q.x or len(q.x) > EXPLICATION_MAX:
            erreurs.append(f"{niveau}/{nom} : explication absente ou trop longue pour « {q.q[:60]} »")
        # L'aide est une règle générale : elle ne contient jamais la réponse écrite (une forme conjuguée, un mot).
        # Un nombre seul (« 100 ») peut y figurer par hasard dans une formule ; le mémo d'analyse nomme toutes les
        # fonctions à égalité, il ne désigne pas la bonne.
        donne = any(c.isalpha() for c in q.r) and q.r.lower() in q.aide.lower()
        if len(q.aide) > AIDE_MAX or (q.aide and q.theme != "Grammaire" and donne):
            erreurs.append(f"{niveau}/{nom} : aide trop longue ou qui donne la réponse pour « {q.q[:60]} »")
        if not q.q or not q.r or len(q.q) > TEXTE_MAX:
            erreurs.append(f"{niveau}/{nom} : texte vide ou trop long « {q.q[:60]} »")
    return erreurs


def main() -> int:
    erreurs, total = [], 0
    sorties = {}
    for prefixe, nom, theme, generer in SOURCES:
        for niveau in NIVEAUX:
            questions = generer(niveau)
            if not questions:
                continue
            erreurs += verifier(niveau, nom, questions)
            lignes = []
            for i, q in enumerate(questions, 1):
                fiche = {"id": f"{prefixe}{i:04d}", "q": q.q, "r": q.r, "faux": q.faux[:5]}
                if q.img:
                    fiche["img"] = q.img
                if q.theme and q.theme != theme:
                    fiche["theme"] = q.theme
                fiche["x"] = q.x
                if q.aide:
                    fiche["a"] = q.aide
                if q.aide_img:
                    fiche["ai"] = q.aide_img
                lignes.append(json.dumps(fiche, ensure_ascii=False, separators=(",", ":")))
            sorties[f"{niveau}-{nom}.json"] = (
                '{"niveau":"%s","theme":"%s","source":"Banque intégrée de Vision (outils/questions_banque.py)",'
                '"questions":[\n%s\n]}\n' % (niveau, theme, ",\n".join(lignes)))
            total += len(questions)
    if erreurs:
        print("\n".join(erreurs[:80]))
        print(f"{len(erreurs)} erreur(s) : rien n'est écrit.")
        return 1
    for nom, texte in sorties.items():
        (DOSSIER / nom).write_text(texte, encoding="utf-8")
    print(f"{total} questions dans {len(sorties)} fichiers.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

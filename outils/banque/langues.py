"""Questions de langues (anglais, espagnol) : vocabulaire dans les deux sens, verbes irréguliers, temps de base.

Les mauvais choix sont tirés dans la même rubrique (niveau et nature du mot) : un nom contre des noms, un verbe
contre des verbes. Un mot étranger qui a deux sens dans les listes n'est demandé que dans le sens français vers
la langue (sinon deux réponses seraient justes).
"""
from __future__ import annotations

import random
from collections import Counter
from pathlib import Path

from .commun import Q

ICI = Path(__file__).resolve().parent


def lire_vocabulaire(nom: str) -> dict[str, dict[str, list[tuple[str, str]]]]:
    """{niveau: {nature: [(français, étranger)]}} ; refuse les doublons de glose française."""
    sortie: dict[str, dict[str, list[tuple[str, str]]]] = {}
    niveau = nature = None
    vus_fr: set[str] = set()
    for ligne in (ICI / nom).read_text(encoding="utf-8").splitlines():
        ligne = ligne.strip()
        if ligne.startswith("## "):
            niveau, nature = ligne[3:].split()
            continue
        if not ligne or ligne.startswith("#"):
            continue
        fr, _, et = (x.strip() for x in ligne.partition(" = "))
        if not fr or not et:
            raise ValueError(f"{nom} : ligne mal formée « {ligne} »")
        if fr in vus_fr:
            raise ValueError(f"{nom} : glose française en double « {fr} »")
        vus_fr.add(fr)
        sortie.setdefault(niveau, {}).setdefault(nature, []).append((fr, et))
    return sortie


def vocabulaire(nom: str, langue: str, niveau: str, graine: str) -> list[Q]:
    """« Comment dit-on … en <langue> ? » et « Que veut dire … ? » pour chaque mot du niveau."""
    tout = lire_vocabulaire(nom)
    compte = Counter(et.lower() for n in tout.values() for liste in n.values() for _, et in liste)
    r = random.Random(f"{graine}-{niveau}")
    sortie: list[Q] = []
    for nature, liste in (tout.get(niveau) or {}).items():
        for fr, et in liste:
            autres_et = [e for f, e in liste if e.lower() != et.lower()]
            autres_fr = [f for f, e in liste if f != fr and e.lower() != et.lower()]
            if len(autres_et) < 3:
                raise ValueError(f"{nom} {niveau} {nature} : rubrique trop petite")
            sortie.append(Q(f"Comment dit-on « {fr} » en {langue} ?", et, r.sample(autres_et, 3),
                            x=f"« {fr} » se dit « {et} » en {langue}" + (f" ({X_NATURE[nature]})." if nature in X_NATURE else ".")))
            if compte[et.lower()] == 1:
                sortie.append(Q(f"Que veut dire « {et} » ?", fr, r.sample(autres_fr, 3),
                                x=f"En {langue}, « {et} » veut dire « {fr} »" + (f" ({X_NATURE[nature]})." if nature in X_NATURE else ".")))
    return sortie


X_NATURE = {"n": "nom", "v": "verbe", "a": "adjectif", "x": "mot outil ou expression"}

# ------------------------------------------------------------------ anglais : verbes irréguliers et temps

# Verbes dont la forme régulière en -ed existe aussi (ou désigne un autre verbe) : pas de « -ed » en mauvais choix.
_ED_ADMIS = {"burn", "learn", "hang", "light", "quit", "lie", "shine", "dream", "spell", "smell", "spill", "spoil"}


def lire_irreguliers() -> dict[str, list[tuple[str, str, str, str]]]:
    sortie: dict[str, list[tuple[str, str, str, str]]] = {}
    niveau = None
    for ligne in (ICI / "anglais_verbes.txt").read_text(encoding="utf-8").splitlines():
        ligne = ligne.strip()
        if ligne.startswith("## "):
            niveau = ligne[3:].strip()
        elif ligne and not ligne.startswith("#"):
            b, p, pp, fr = (x.strip() for x in ligne.split(";"))
            sortie.setdefault(niveau, []).append((b, p, pp, fr))
    return sortie


def irreguliers(niveau: str) -> list[Q]:
    verbes = lire_irreguliers().get(niveau) or []
    r = random.Random(f"irreguliers-{niveau}")
    sortie = []
    for b, p, pp, fr in verbes:
        reg = b + ("d" if b.endswith("e") else "ed")
        autres_p = [x[1] for x in verbes if x[1] != p and x[0] != b]
        faux_p = ([] if b in _ED_ADMIS else [reg]) + ([pp] if pp != p else [])
        faux_p += r.sample([x for x in autres_p if x not in faux_p], 3 - len(faux_p)) if len(faux_p) < 3 else []
        x = f"« {b} » ({fr}) est irrégulier : {b}, {p}, {pp} (base, prétérit, participe passé)." + (
            "" if b in _ED_ADMIS else f" On ne dit pas « {reg} ».")
        sortie.append(Q(f"Quel est le prétérit de « {b} » ({fr}) ?", p, faux_p[:3], x=x))
        autres_pp = [x[2] for x in verbes if x[2] != pp and x[0] != b]
        faux_pp = ([] if b in _ED_ADMIS else [reg]) + ([p] if p != pp else [])
        faux_pp += r.sample([x for x in autres_pp if x not in faux_pp], 3 - len(faux_pp)) if len(faux_pp) < 3 else []
        sortie.append(Q(f"Quel est le participe passé de « {b} » ({fr}) ?", pp, faux_pp[:3], x=x))
        sortie.append(Q(f"Que veut dire le verbe « {b} » ?", fr, r.sample([v[3] for v in verbes if v[0] != b], 3),
                        x=f"« {b} » veut dire « {fr} » ; ses formes : {b}, {p}, {pp}."))
    return sortie


# base, 3e personne, -ing, prétérit (verbes réguliers et quelques irréguliers courants), français
VERBES = [
    ("play", "plays", "playing", "played", "jouer"), ("watch", "watches", "watching", "watched", "regarder"),
    ("study", "studies", "studying", "studied", "étudier"), ("work", "works", "working", "worked", "travailler"),
    ("cook", "cooks", "cooking", "cooked", "cuisiner"), ("dance", "dances", "dancing", "danced", "danser"),
    ("visit", "visits", "visiting", "visited", "rendre visite"), ("walk", "walks", "walking", "walked", "marcher"),
    ("listen", "listens", "listening", "listened", "écouter"), ("wash", "washes", "washing", "washed", "laver"),
    ("go", "goes", "going", "went", "aller"), ("do", "does", "doing", "did", "faire"),
    ("have", "has", "having", "had", "avoir"), ("swim", "swims", "swimming", "swam", "nager"),
    ("run", "runs", "running", "ran", "courir"), ("eat", "eats", "eating", "ate", "manger"),
    ("read", "reads", "reading", "read", "lire"), ("write", "writes", "writing", "wrote", "écrire"),
]
COMPLEMENTS = {
    "play": "football", "watch": "TV", "like": "chocolate", "live": "in London", "study": "English",
    "work": "in a shop", "cook": "pasta", "dance": "at parties", "visit": "the museum", "walk": "to school",
    "listen": "to music", "wash": "the car", "go": "to the park", "do": "the shopping", "have": "lunch at noon",
    "swim": "in the pool", "run": "in the park", "eat": "an apple", "read": "a book", "write": "a letter",
}
SUJETS_3 = ["He", "She", "My brother", "Tom", "My mum", "The teacher"]
SUJETS_PL = ["I", "You", "We", "They", "My friends"]


def _milieu(s: str) -> str:
    """Le sujet au milieu d'une phrase : « They » devient « they » (mais « I », « Tom » restent)."""
    return s if s in ("I", "Tom") else s[0].lower() + s[1:]


def temps_anglais(niveau: str) -> list[Q]:
    r = random.Random(f"temps-anglais-{niveau}")
    sortie: list[Q] = []
    etre = [("I", "am"), ("You", "are"), ("He", "is"), ("She", "is"), ("We", "are"), ("They", "are"), ("It", "is"),
            ("My sister", "is"), ("My parents", "are")]
    if niveau in ("cm1", "cm2", "6e"):
        for s, v in etre:
            sortie.append(Q(f"Complète : « {s} ___ happy. »", v, [x for x in ("am", "is", "are", "be") if x != v][:3],
                            x=f"Be au présent : I am, you are, he/she/it is, we/they are. « {s} » → « {v} »."))
        for s, v in [("I", "have got"), ("She", "has got"), ("We", "have got"), ("He", "has got"), ("They", "have got")]:
            sortie.append(Q(f"Complète : « {s} ___ a dog. »", v, [x for x in ("have got", "has got", "is got", "am got") if x != v],
                            x=f"Have got : « has got » avec he, she, it (3e personne du singulier), « have got » avec les autres. « {s} » → « {v} »."))
    if niveau in ("6e", "5e"):
        for b, s3, ing, p, fr in VERBES:
            s = r.choice(SUJETS_3)
            sortie.append(Q(f"Présent simple : « {s} ___ ({b}) {COMPLEMENTS[b]} every day. »", s3, [b, ing, p if p not in (s3, b) else b + "ed"],
                            x=f"Au présent simple, on ajoute -s (ou -es, -ies) à la 3e personne du singulier (he, she, {_milieu(s)}) : {b} → {s3}. « Every day » = habitude."))
            s = r.choice(["He", "She", "My cousin"])
            sortie.append(Q(f"Présent en be + -ing : « Look! {s} ___ ({b}) {COMPLEMENTS[b]}. »", f"is {ing}",
                            [f"are {ing}", s3, f"is {b}"],
                            x=f"« Look! » : l'action se passe maintenant, donc be + verbe en -ing. Avec he/she : is {ing}."))
    if niveau in ("5e", "4e"):
        for b, s3, ing, p, fr in VERBES:
            s = r.choice(SUJETS_PL + SUJETS_3)
            faux = [x for x in (s3, ing, f"was {ing}", b) if x != p][:3]
            sortie.append(Q(f"Prétérit : « Yesterday, {_milieu(s)} ___ ({b}) {COMPLEMENTS[b]}. »", p, faux,
                            x=f"« Yesterday » : action passée et terminée, donc prétérit, le même à toutes les personnes : {b} → {p}"
                            + (" (verbe régulier en -ed)." if p.endswith("ed") else " (verbe irrégulier).")))
            sortie.append(Q(f"Mets à la forme négative : « {s} {p} {COMPLEMENTS[b]} yesterday. »",
                            f"{s} didn't {b} {COMPLEMENTS[b]} yesterday.",
                            [f"{s} didn't {p if p != b else s3} {COMPLEMENTS[b]} yesterday.", f"{s} don't {b} {COMPLEMENTS[b]} yesterday.",
                             f"{s} not {p} {COMPLEMENTS[b]} yesterday."],
                            x=f"Au prétérit, la négation est « didn't » + verbe à la base (sans -ed) : didn't {b}, pas didn't {p}."))
    if niveau == "2nde":  # voix passive et present perfect : dans cours_2nde.txt, avec des phrases variées
        return []
    if niveau in ("4e", "3e"):
        for b, s3, ing, p, fr in VERBES:
            s = r.choice(SUJETS_PL)
            sortie.append(Q(f"Futur : « Tomorrow, {_milieu(s)} ___ ({b}) {COMPLEMENTS[b]}. »", f"will {b}",
                            [f"will {p if p != b else s3}", f"wills {b}", f"will to {b}"],
                            x=f"Futur : will + verbe à la base, sans « to » ni -s, à toutes les personnes : will {b}."))
    if niveau == "3e":
        for b, s3, ing, p, fr in VERBES:
            sortie.append(Q(f"Conditionnel : « If I had time, I ___ ({b}) {COMPLEMENTS[b]}. »", f"would {b}",
                            [f"will {b}", f"would {p if p != b else s3}", f"would to {b}"],
                            x=f"« If I had… » (hypothèse) appelle le conditionnel : would + verbe à la base, sans « to » : would {b}."))
    return sortie


# ------------------------------------------------------------------ espagnol : conjugaisons de base

# Verbe : présent (yo, tú, él/ella, nosotros, vosotros, ellos), passé composé (participe), futur (radical), français.
ES_VERBES = {
    "hablar": (("hablo", "hablas", "habla", "hablamos", "habláis", "hablan"), "hablado", "hablar", "parler"),
    "trabajar": (("trabajo", "trabajas", "trabaja", "trabajamos", "trabajáis", "trabajan"), "trabajado", "trabajar", "travailler"),
    "cantar": (("canto", "cantas", "canta", "cantamos", "cantáis", "cantan"), "cantado", "cantar", "chanter"),
    "bailar": (("bailo", "bailas", "baila", "bailamos", "bailáis", "bailan"), "bailado", "bailar", "danser"),
    "estudiar": (("estudio", "estudias", "estudia", "estudiamos", "estudiáis", "estudian"), "estudiado", "estudiar", "étudier"),
    "comer": (("como", "comes", "come", "comemos", "coméis", "comen"), "comido", "comer", "manger"),
    "beber": (("bebo", "bebes", "bebe", "bebemos", "bebéis", "beben"), "bebido", "beber", "boire"),
    "leer": (("leo", "lees", "lee", "leemos", "leéis", "leen"), "leído", "leer", "lire"),
    "vivir": (("vivo", "vives", "vive", "vivimos", "vivís", "viven"), "vivido", "vivir", "habiter"),
    "escribir": (("escribo", "escribes", "escribe", "escribimos", "escribís", "escriben"), "escrito", "escribir", "écrire"),
    "ser": (("soy", "eres", "es", "somos", "sois", "son"), "sido", "ser", "être (identité)"),
    "estar": (("estoy", "estás", "está", "estamos", "estáis", "están"), "estado", "estar", "être (état, lieu)"),
    "tener": (("tengo", "tienes", "tiene", "tenemos", "tenéis", "tienen"), "tenido", "tendr", "avoir"),
    "ir": (("voy", "vas", "va", "vamos", "vais", "van"), "ido", "ir", "aller"),
    "hacer": (("hago", "haces", "hace", "hacemos", "hacéis", "hacen"), "hecho", "har", "faire"),
    "querer": (("quiero", "quieres", "quiere", "queremos", "queréis", "quieren"), "querido", "querr", "vouloir"),
    "poder": (("puedo", "puedes", "puede", "podemos", "podéis", "pueden"), "podido", "podr", "pouvoir"),
    "jugar": (("juego", "juegas", "juega", "jugamos", "jugáis", "juegan"), "jugado", "jugar", "jouer"),
    "dormir": (("duermo", "duermes", "duerme", "dormimos", "dormís", "duermen"), "dormido", "dormir", "dormir"),
    "venir": (("vengo", "vienes", "viene", "venimos", "venís", "vienen"), "venido", "vendr", "venir"),
    "decir": (("digo", "dices", "dice", "decimos", "decís", "dicen"), "dicho", "dir", "dire"),
    "salir": (("salgo", "sales", "sale", "salimos", "salís", "salen"), "salido", "saldr", "sortir"),
    "ver": (("veo", "ves", "ve", "vemos", "veis", "ven"), "visto", "ver", "voir"),
    "poner": (("pongo", "pones", "pone", "ponemos", "ponéis", "ponen"), "puesto", "pondr", "mettre"),
}
PERSONNES = ("yo", "tú", "él", "nosotros", "vosotros", "ellos")
FIN_FUTUR = ("é", "ás", "á", "emos", "éis", "án")
HABER = ("he", "has", "ha", "hemos", "habéis", "han")
# Prétérit (passé simple) de quelques verbes, pour la 3e.
ES_PRETERIT = {
    "hablar": ("hablé", "hablaste", "habló", "hablamos", "hablasteis", "hablaron"),
    "comer": ("comí", "comiste", "comió", "comimos", "comisteis", "comieron"),
    "vivir": ("viví", "viviste", "vivió", "vivimos", "vivisteis", "vivieron"),
    "ser": ("fui", "fuiste", "fue", "fuimos", "fuisteis", "fueron"),
    "tener": ("tuve", "tuviste", "tuvo", "tuvimos", "tuvisteis", "tuvieron"),
    "hacer": ("hice", "hiciste", "hizo", "hicimos", "hicisteis", "hicieron"),
    "estar": ("estuve", "estuviste", "estuvo", "estuvimos", "estuvisteis", "estuvieron"),
    "venir": ("vine", "viniste", "vino", "vinimos", "vinisteis", "vinieron"),
    "decir": ("dije", "dijiste", "dijo", "dijimos", "dijisteis", "dijeron"),
    "poder": ("pude", "pudiste", "pudo", "pudimos", "pudisteis", "pudieron"),
}


# Subjonctif présent et imparfait, pour la 2nde.
ES_SUBJONCTIF = {
    "hablar": ("hable", "hables", "hable", "hablemos", "habléis", "hablen"),
    "comer": ("coma", "comas", "coma", "comamos", "comáis", "coman"),
    "vivir": ("viva", "vivas", "viva", "vivamos", "viváis", "vivan"),
    "ser": ("sea", "seas", "sea", "seamos", "seáis", "sean"),
    "tener": ("tenga", "tengas", "tenga", "tengamos", "tengáis", "tengan"),
    "hacer": ("haga", "hagas", "haga", "hagamos", "hagáis", "hagan"),
    "ir": ("vaya", "vayas", "vaya", "vayamos", "vayáis", "vayan"),
    "poder": ("pueda", "puedas", "pueda", "podamos", "podáis", "puedan"),
    "decir": ("diga", "digas", "diga", "digamos", "digáis", "digan"),
    "venir": ("venga", "vengas", "venga", "vengamos", "vengáis", "vengan"),
}
ES_IMPARFAIT = {
    "hablar": ("hablaba", "hablabas", "hablaba", "hablábamos", "hablabais", "hablaban"),
    "comer": ("comía", "comías", "comía", "comíamos", "comíais", "comían"),
    "vivir": ("vivía", "vivías", "vivía", "vivíamos", "vivíais", "vivían"),
    "ser": ("era", "eras", "era", "éramos", "erais", "eran"),
    "ir": ("iba", "ibas", "iba", "íbamos", "ibais", "iban"),
    "ver": ("veía", "veías", "veía", "veíamos", "veíais", "veían"),
}


def _espagnol_2nde(r) -> list[Q]:
    sortie = []
    for table, au, temps, regle in ((ES_SUBJONCTIF, "au ", "subjonctif présent", "après querer que, ojalá, para que…"),
                                    (ES_IMPARFAIT, "à l'", "imparfait", "habitude ou description au passé")):
        for v, formes in table.items():
            pres, _part, rad, fr = ES_VERBES[v]
            for i, pers in enumerate(PERSONNES):
                autres = sorted({x for x in formes if x != formes[i]})
                faux = [pres[i], rad + FIN_FUTUR[i], r.choice(autres)]
                sortie.append(Q(f"Conjugue « {v} » ({fr}) {au}{temps} avec « {pers} ».",
                                formes[i], faux, x=f"« {v} » : {', '.join(formes)} ({temps} : {regle})."))
    return sortie


def temps_espagnol(niveau: str) -> list[Q]:
    r = random.Random(f"temps-espagnol-{niveau}")
    if niveau == "2nde":
        return _espagnol_2nde(r)
    sortie: list[Q] = []
    for v, (pres, part, rad, fr) in ES_VERBES.items():
        futur = tuple(rad + f for f in FIN_FUTUR)
        compose = tuple(f"{h} {part}" for h in HABER)
        for i, pers in enumerate(PERSONNES):
            if niveau == "5e":
                autres = [x for x in pres if x != pres[i]]
                sortie.append(Q(f"Conjugue « {v} » ({fr}) au présent avec « {pers} ».", pres[i], r.sample(autres, 3),
                                x=f"« {v} » au présent : {', '.join(f'{p} {f}' for p, f in zip(PERSONNES, pres))}."))
            elif niveau == "4e" and i in (0, 2, 3, 5):
                faux = [futur[i], pres[(i + 1) % 6], compose[(i + 2) % 6]]
                sortie.append(Q(f"Conjugue « {v} » ({fr}) au passé composé avec « {pers} ».", compose[i],
                                [f for f in faux if f != compose[i]][:3],
                                x=f"Passé composé = haber au présent (he, has, ha, hemos, habéis, han) + participe « {part} » : {pers} {compose[i]}."))
                autres = [x for x in futur if x != futur[i]]
                sortie.append(Q(f"Conjugue « {v} » ({fr}) au futur avec « {pers} ».", futur[i],
                                [pres[i] if pres[i] != futur[i] else autres[0]] + r.sample(autres, 2),
                                x=f"Futur = « {rad}- » + é, ás, á, emos, éis, án : {pers} {futur[i]}." + (
                                    "" if rad == v else f" Radical irrégulier : {rad}- (et non {v}-).")))
            elif niveau == "3e" and v in ES_PRETERIT:
                pret = ES_PRETERIT[v]
                autres = [x for x in pret if x != pret[i]]
                faux = [compose[i], *r.sample(autres, 2)]
                sortie.append(Q(f"Conjugue « {v} » ({fr}) au passé simple (pretérito indefinido) avec « {pers} ».", pret[i], faux,
                                x=f"« {v} » au pretérito indefinido : {', '.join(pret)}."))
    return sortie

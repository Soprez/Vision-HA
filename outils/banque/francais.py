"""Français généré : conjugaisons (tables écrites à la main, vérifiées), homophones, pluriels, classes de mots.

Les temps suivent les programmes : CM1 présent, imparfait, futur, passé composé ; CM2 et 6e passé simple
(3e personne puis toutes) ; 5e conditionnel ; 4e subjonctif ; 3e révision de tout.
"""
from __future__ import annotations

import random

from . import lecons
from .commun import Q

PERS = ("je", "tu", "il", "nous", "vous", "ils")

# Formes complètes (avec le pronom), dans l'ordre je, tu, il, nous, vous, ils.
CONJ: dict[str, dict[str, tuple[str, ...]]] = {
    "être": {
        "présent": ("je suis", "tu es", "il est", "nous sommes", "vous êtes", "ils sont"),
        "imparfait": ("j'étais", "tu étais", "il était", "nous étions", "vous étiez", "ils étaient"),
        "futur": ("je serai", "tu seras", "il sera", "nous serons", "vous serez", "ils seront"),
        "passé composé": ("j'ai été", "tu as été", "il a été", "nous avons été", "vous avez été", "ils ont été"),
        "passé simple": ("je fus", "tu fus", "il fut", "nous fûmes", "vous fûtes", "ils furent"),
        "conditionnel présent": ("je serais", "tu serais", "il serait", "nous serions", "vous seriez", "ils seraient"),
        "subjonctif présent": ("que je sois", "que tu sois", "qu'il soit", "que nous soyons", "que vous soyez", "qu'ils soient"),
    },
    "avoir": {
        "présent": ("j'ai", "tu as", "il a", "nous avons", "vous avez", "ils ont"),
        "imparfait": ("j'avais", "tu avais", "il avait", "nous avions", "vous aviez", "ils avaient"),
        "futur": ("j'aurai", "tu auras", "il aura", "nous aurons", "vous aurez", "ils auront"),
        "passé composé": ("j'ai eu", "tu as eu", "il a eu", "nous avons eu", "vous avez eu", "ils ont eu"),
        "passé simple": ("j'eus", "tu eus", "il eut", "nous eûmes", "vous eûtes", "ils eurent"),
        "conditionnel présent": ("j'aurais", "tu aurais", "il aurait", "nous aurions", "vous auriez", "ils auraient"),
        "subjonctif présent": ("que j'aie", "que tu aies", "qu'il ait", "que nous ayons", "que vous ayez", "qu'ils aient"),
    },
    "aller": {
        "présent": ("je vais", "tu vas", "il va", "nous allons", "vous allez", "ils vont"),
        "imparfait": ("j'allais", "tu allais", "il allait", "nous allions", "vous alliez", "ils allaient"),
        "futur": ("j'irai", "tu iras", "il ira", "nous irons", "vous irez", "ils iront"),
        "passé composé": ("je suis allé", "tu es allé", "il est allé", "nous sommes allés", "vous êtes allés", "ils sont allés"),
        "passé simple": ("j'allai", "tu allas", "il alla", "nous allâmes", "vous allâtes", "ils allèrent"),
        "conditionnel présent": ("j'irais", "tu irais", "il irait", "nous irions", "vous iriez", "ils iraient"),
        "subjonctif présent": ("que j'aille", "que tu ailles", "qu'il aille", "que nous allions", "que vous alliez", "qu'ils aillent"),
    },
    "faire": {
        "présent": ("je fais", "tu fais", "il fait", "nous faisons", "vous faites", "ils font"),
        "imparfait": ("je faisais", "tu faisais", "il faisait", "nous faisions", "vous faisiez", "ils faisaient"),
        "futur": ("je ferai", "tu feras", "il fera", "nous ferons", "vous ferez", "ils feront"),
        "passé composé": ("j'ai fait", "tu as fait", "il a fait", "nous avons fait", "vous avez fait", "ils ont fait"),
        "passé simple": ("je fis", "tu fis", "il fit", "nous fîmes", "vous fîtes", "ils firent"),
        "conditionnel présent": ("je ferais", "tu ferais", "il ferait", "nous ferions", "vous feriez", "ils feraient"),
        "subjonctif présent": ("que je fasse", "que tu fasses", "qu'il fasse", "que nous fassions", "que vous fassiez", "qu'ils fassent"),
    },
    "dire": {
        "présent": ("je dis", "tu dis", "il dit", "nous disons", "vous dites", "ils disent"),
        "imparfait": ("je disais", "tu disais", "il disait", "nous disions", "vous disiez", "ils disaient"),
        "futur": ("je dirai", "tu diras", "il dira", "nous dirons", "vous direz", "ils diront"),
        "passé composé": ("j'ai dit", "tu as dit", "il a dit", "nous avons dit", "vous avez dit", "ils ont dit"),
        "passé simple": ("je dis", "tu dis", "il dit", "nous dîmes", "vous dîtes", "ils dirent"),
        "conditionnel présent": ("je dirais", "tu dirais", "il dirait", "nous dirions", "vous diriez", "ils diraient"),
        "subjonctif présent": ("que je dise", "que tu dises", "qu'il dise", "que nous disions", "que vous disiez", "qu'ils disent"),
    },
    "venir": {
        "présent": ("je viens", "tu viens", "il vient", "nous venons", "vous venez", "ils viennent"),
        "imparfait": ("je venais", "tu venais", "il venait", "nous venions", "vous veniez", "ils venaient"),
        "futur": ("je viendrai", "tu viendras", "il viendra", "nous viendrons", "vous viendrez", "ils viendront"),
        "passé composé": ("je suis venu", "tu es venu", "il est venu", "nous sommes venus", "vous êtes venus", "ils sont venus"),
        "passé simple": ("je vins", "tu vins", "il vint", "nous vînmes", "vous vîntes", "ils vinrent"),
        "conditionnel présent": ("je viendrais", "tu viendrais", "il viendrait", "nous viendrions", "vous viendriez", "ils viendraient"),
        "subjonctif présent": ("que je vienne", "que tu viennes", "qu'il vienne", "que nous venions", "que vous veniez", "qu'ils viennent"),
    },
    "pouvoir": {
        "présent": ("je peux", "tu peux", "il peut", "nous pouvons", "vous pouvez", "ils peuvent"),
        "imparfait": ("je pouvais", "tu pouvais", "il pouvait", "nous pouvions", "vous pouviez", "ils pouvaient"),
        "futur": ("je pourrai", "tu pourras", "il pourra", "nous pourrons", "vous pourrez", "ils pourront"),
        "passé composé": ("j'ai pu", "tu as pu", "il a pu", "nous avons pu", "vous avez pu", "ils ont pu"),
        "passé simple": ("je pus", "tu pus", "il put", "nous pûmes", "vous pûtes", "ils purent"),
        "conditionnel présent": ("je pourrais", "tu pourrais", "il pourrait", "nous pourrions", "vous pourriez", "ils pourraient"),
        "subjonctif présent": ("que je puisse", "que tu puisses", "qu'il puisse", "que nous puissions", "que vous puissiez", "qu'ils puissent"),
    },
    "vouloir": {
        "présent": ("je veux", "tu veux", "il veut", "nous voulons", "vous voulez", "ils veulent"),
        "imparfait": ("je voulais", "tu voulais", "il voulait", "nous voulions", "vous vouliez", "ils voulaient"),
        "futur": ("je voudrai", "tu voudras", "il voudra", "nous voudrons", "vous voudrez", "ils voudront"),
        "passé composé": ("j'ai voulu", "tu as voulu", "il a voulu", "nous avons voulu", "vous avez voulu", "ils ont voulu"),
        "passé simple": ("je voulus", "tu voulus", "il voulut", "nous voulûmes", "vous voulûtes", "ils voulurent"),
        "conditionnel présent": ("je voudrais", "tu voudrais", "il voudrait", "nous voudrions", "vous voudriez", "ils voudraient"),
        "subjonctif présent": ("que je veuille", "que tu veuilles", "qu'il veuille", "que nous voulions", "que vous vouliez", "qu'ils veuillent"),
    },
    "prendre": {
        "présent": ("je prends", "tu prends", "il prend", "nous prenons", "vous prenez", "ils prennent"),
        "imparfait": ("je prenais", "tu prenais", "il prenait", "nous prenions", "vous preniez", "ils prenaient"),
        "futur": ("je prendrai", "tu prendras", "il prendra", "nous prendrons", "vous prendrez", "ils prendront"),
        "passé composé": ("j'ai pris", "tu as pris", "il a pris", "nous avons pris", "vous avez pris", "ils ont pris"),
        "passé simple": ("je pris", "tu pris", "il prit", "nous prîmes", "vous prîtes", "ils prirent"),
        "conditionnel présent": ("je prendrais", "tu prendrais", "il prendrait", "nous prendrions", "vous prendriez", "ils prendraient"),
        "subjonctif présent": ("que je prenne", "que tu prennes", "qu'il prenne", "que nous prenions", "que vous preniez", "qu'ils prennent"),
    },
    "voir": {
        "présent": ("je vois", "tu vois", "il voit", "nous voyons", "vous voyez", "ils voient"),
        "imparfait": ("je voyais", "tu voyais", "il voyait", "nous voyions", "vous voyiez", "ils voyaient"),
        "futur": ("je verrai", "tu verras", "il verra", "nous verrons", "vous verrez", "ils verront"),
        "passé composé": ("j'ai vu", "tu as vu", "il a vu", "nous avons vu", "vous avez vu", "ils ont vu"),
        "passé simple": ("je vis", "tu vis", "il vit", "nous vîmes", "vous vîtes", "ils virent"),
        "conditionnel présent": ("je verrais", "tu verrais", "il verrait", "nous verrions", "vous verriez", "ils verraient"),
        "subjonctif présent": ("que je voie", "que tu voies", "qu'il voie", "que nous voyions", "que vous voyiez", "qu'ils voient"),
    },
    "partir": {
        "présent": ("je pars", "tu pars", "il part", "nous partons", "vous partez", "ils partent"),
        "imparfait": ("je partais", "tu partais", "il partait", "nous partions", "vous partiez", "ils partaient"),
        "futur": ("je partirai", "tu partiras", "il partira", "nous partirons", "vous partirez", "ils partiront"),
        "passé composé": ("je suis parti", "tu es parti", "il est parti", "nous sommes partis", "vous êtes partis", "ils sont partis"),
        "passé simple": ("je partis", "tu partis", "il partit", "nous partîmes", "vous partîtes", "ils partirent"),
        "conditionnel présent": ("je partirais", "tu partirais", "il partirait", "nous partirions", "vous partiriez", "ils partiraient"),
        "subjonctif présent": ("que je parte", "que tu partes", "qu'il parte", "que nous partions", "que vous partiez", "qu'ils partent"),
    },
    "mettre": {
        "présent": ("je mets", "tu mets", "il met", "nous mettons", "vous mettez", "ils mettent"),
        "imparfait": ("je mettais", "tu mettais", "il mettait", "nous mettions", "vous mettiez", "ils mettaient"),
        "futur": ("je mettrai", "tu mettras", "il mettra", "nous mettrons", "vous mettrez", "ils mettront"),
        "passé composé": ("j'ai mis", "tu as mis", "il a mis", "nous avons mis", "vous avez mis", "ils ont mis"),
        "passé simple": ("je mis", "tu mis", "il mit", "nous mîmes", "vous mîtes", "ils mirent"),
        "conditionnel présent": ("je mettrais", "tu mettrais", "il mettrait", "nous mettrions", "vous mettriez", "ils mettraient"),
        "subjonctif présent": ("que je mette", "que tu mettes", "qu'il mette", "que nous mettions", "que vous mettiez", "qu'ils mettent"),
    },
    "savoir": {
        "présent": ("je sais", "tu sais", "il sait", "nous savons", "vous savez", "ils savent"),
        "imparfait": ("je savais", "tu savais", "il savait", "nous savions", "vous saviez", "ils savaient"),
        "futur": ("je saurai", "tu sauras", "il saura", "nous saurons", "vous saurez", "ils sauront"),
        "passé composé": ("j'ai su", "tu as su", "il a su", "nous avons su", "vous avez su", "ils ont su"),
        "passé simple": ("je sus", "tu sus", "il sut", "nous sûmes", "vous sûtes", "ils surent"),
        "conditionnel présent": ("je saurais", "tu saurais", "il saurait", "nous saurions", "vous sauriez", "ils sauraient"),
        "subjonctif présent": ("que je sache", "que tu saches", "qu'il sache", "que nous sachions", "que vous sachiez", "qu'ils sachent"),
    },
    "devoir": {
        "présent": ("je dois", "tu dois", "il doit", "nous devons", "vous devez", "ils doivent"),
        "imparfait": ("je devais", "tu devais", "il devait", "nous devions", "vous deviez", "ils devaient"),
        "futur": ("je devrai", "tu devras", "il devra", "nous devrons", "vous devrez", "ils devront"),
        "passé composé": ("j'ai dû", "tu as dû", "il a dû", "nous avons dû", "vous avez dû", "ils ont dû"),
        "passé simple": ("je dus", "tu dus", "il dut", "nous dûmes", "vous dûtes", "ils durent"),
        "conditionnel présent": ("je devrais", "tu devrais", "il devrait", "nous devrions", "vous devriez", "ils devraient"),
        "subjonctif présent": ("que je doive", "que tu doives", "qu'il doive", "que nous devions", "que vous deviez", "qu'ils doivent"),
    },
    "lire": {
        "présent": ("je lis", "tu lis", "il lit", "nous lisons", "vous lisez", "ils lisent"),
        "imparfait": ("je lisais", "tu lisais", "il lisait", "nous lisions", "vous lisiez", "ils lisaient"),
        "futur": ("je lirai", "tu liras", "il lira", "nous lirons", "vous lirez", "ils liront"),
        "passé composé": ("j'ai lu", "tu as lu", "il a lu", "nous avons lu", "vous avez lu", "ils ont lu"),
        "passé simple": ("je lus", "tu lus", "il lut", "nous lûmes", "vous lûtes", "ils lurent"),
        "conditionnel présent": ("je lirais", "tu lirais", "il lirait", "nous lirions", "vous liriez", "ils liraient"),
        "subjonctif présent": ("que je lise", "que tu lises", "qu'il lise", "que nous lisions", "que vous lisiez", "qu'ils lisent"),
    },
    "courir": {
        "présent": ("je cours", "tu cours", "il court", "nous courons", "vous courez", "ils courent"),
        "imparfait": ("je courais", "tu courais", "il courait", "nous courions", "vous couriez", "ils couraient"),
        "futur": ("je courrai", "tu courras", "il courra", "nous courrons", "vous courrez", "ils courront"),
        "passé composé": ("j'ai couru", "tu as couru", "il a couru", "nous avons couru", "vous avez couru", "ils ont couru"),
        "passé simple": ("je courus", "tu courus", "il courut", "nous courûmes", "vous courûtes", "ils coururent"),
        "conditionnel présent": ("je courrais", "tu courrais", "il courrait", "nous courrions", "vous courriez", "ils courraient"),
        "subjonctif présent": ("que je coure", "que tu coures", "qu'il coure", "que nous courions", "que vous couriez", "qu'ils courent"),
    },
}


def _premier(rad: str, inf: str) -> dict[str, tuple[str, ...]]:
    """Verbe du 1er groupe sans particularité (radical commençant par une consonne)."""
    r = rad
    return {
        "présent": (f"je {r}e", f"tu {r}es", f"il {r}e", f"nous {r}ons", f"vous {r}ez", f"ils {r}ent"),
        "imparfait": (f"je {r}ais", f"tu {r}ais", f"il {r}ait", f"nous {r}ions", f"vous {r}iez", f"ils {r}aient"),
        "futur": (f"je {r}erai", f"tu {r}eras", f"il {r}era", f"nous {r}erons", f"vous {r}erez", f"ils {r}eront"),
        "passé composé": (f"j'ai {r}é", f"tu as {r}é", f"il a {r}é", f"nous avons {r}é", f"vous avez {r}é", f"ils ont {r}é"),
        "passé simple": (f"je {r}ai", f"tu {r}as", f"il {r}a", f"nous {r}âmes", f"vous {r}âtes", f"ils {r}èrent"),
        "conditionnel présent": (f"je {r}erais", f"tu {r}erais", f"il {r}erait", f"nous {r}erions", f"vous {r}eriez", f"ils {r}eraient"),
        "subjonctif présent": (f"que je {r}e", f"que tu {r}es", f"qu'il {r}e", f"que nous {r}ions", f"que vous {r}iez", f"qu'ils {r}ent"),
    }


def _deuxieme(rad: str) -> dict[str, tuple[str, ...]]:
    """Verbe du 2e groupe (finir) ; radical commençant par une consonne."""
    r = rad
    return {
        "présent": (f"je {r}is", f"tu {r}is", f"il {r}it", f"nous {r}issons", f"vous {r}issez", f"ils {r}issent"),
        "imparfait": (f"je {r}issais", f"tu {r}issais", f"il {r}issait", f"nous {r}issions", f"vous {r}issiez", f"ils {r}issaient"),
        "futur": (f"je {r}irai", f"tu {r}iras", f"il {r}ira", f"nous {r}irons", f"vous {r}irez", f"ils {r}iront"),
        "passé composé": (f"j'ai {r}i", f"tu as {r}i", f"il a {r}i", f"nous avons {r}i", f"vous avez {r}i", f"ils ont {r}i"),
        "passé simple": (f"je {r}is", f"tu {r}is", f"il {r}it", f"nous {r}îmes", f"vous {r}îtes", f"ils {r}irent"),
        "conditionnel présent": (f"je {r}irais", f"tu {r}irais", f"il {r}irait", f"nous {r}irions", f"vous {r}iriez", f"ils {r}iraient"),
        "subjonctif présent": (f"que je {r}isse", f"que tu {r}isses", f"qu'il {r}isse", f"que nous {r}issions", f"que vous {r}issiez", f"qu'ils {r}issent"),
    }


_PREMIER = ("chanter", "jouer", "parler", "regarder", "danser", "porter", "tomber", "dessiner", "marcher", "chercher",
            "trouver", "donner", "penser", "raconter", "sauter", "garder", "travailler", "demander")
_DEUXIEME = ("finir", "choisir", "grandir", "réussir", "remplir", "bondir", "bâtir", "punir", "rougir", "nourrir")
for _v in _PREMIER:
    CONJ[_v] = _premier(_v[:-2], _v)
for _v in _DEUXIEME:
    CONJ[_v] = _deuxieme(_v[:-2])
# « tomber » se conjugue avec être aux temps composés.
CONJ["tomber"]["passé composé"] = ("je suis tombé", "tu es tombé", "il est tombé", "nous sommes tombés", "vous êtes tombés", "ils sont tombés")

# Temps composés de la 2nde : l'auxiliaire change de temps, le participe reste celui du passé composé.
AUX_COMPOSES = {
    "plus-que-parfait": ("imparfait", {"avoir": ("avais", "avais", "avait", "avions", "aviez", "avaient"),
                                       "être": ("étais", "étais", "était", "étions", "étiez", "étaient")}),
    "futur antérieur": ("futur", {"avoir": ("aurai", "auras", "aura", "aurons", "aurez", "auront"),
                                  "être": ("serai", "seras", "sera", "serons", "serez", "seront")}),
    "conditionnel passé": ("conditionnel présent", {
        "avoir": ("aurais", "aurais", "aurait", "aurions", "auriez", "auraient"),
        "être": ("serais", "serais", "serait", "serions", "seriez", "seraient")}),
}
_AUX_PRESENT = ({"ai": "avoir", "as": "avoir", "a": "avoir", "avons": "avoir", "avez": "avoir", "ont": "avoir"}
                | {"suis": "être", "es": "être", "est": "être", "sommes": "être", "êtes": "être", "sont": "être"})


def compose(verbe: str, temps: str, i: int) -> str:
    """« j'ai pris » → « j'avais pris » : la forme composée d'un verbe à un autre temps de l'auxiliaire."""
    sujet, reste = (("je", CONJ[verbe]["passé composé"][i][2:]) if CONJ[verbe]["passé composé"][i].startswith("j'")
                    else CONJ[verbe]["passé composé"][i].split(" ", 1))
    aux, participe = reste.split(" ", 1)
    forme = AUX_COMPOSES[temps][1][_AUX_PRESENT[aux]][i]
    return ("j'" if sujet == "je" and forme[0] in "aeéiou" else sujet + " ") + f"{forme} {participe}"


TEMPS_PAR_NIVEAU = {
    "cm1": ("présent", "imparfait", "futur", "passé composé"),
    "cm2": ("présent", "imparfait", "futur", "passé composé", "passé simple"),
    "6e": ("présent", "imparfait", "futur", "passé composé", "passé simple"),
    "5e": ("passé simple", "conditionnel présent", "imparfait", "futur"),
    "4e": ("subjonctif présent", "conditionnel présent", "passé simple"),
    "3e": ("subjonctif présent", "conditionnel présent", "passé simple", "futur", "imparfait"),
    "2nde": ("subjonctif présent", "passé simple", "conditionnel présent"),
}
PERSONNES_PAR_NIVEAU = {"cm2": (2, 5)}  # passé simple : 3e personne seulement en CM2
COMBIEN = {"cm1": 140, "cm2": 140, "6e": 140, "5e": 120, "4e": 110, "3e": 120, "2nde": 60}


def conjugaisons(niveau: str) -> list[Q]:
    r = random.Random(f"conj-{niveau}")
    temps = TEMPS_PAR_NIVEAU[niveau]
    sortie, vus = [], set()
    essais = 0
    while len(sortie) < COMBIEN[niveau] and essais < 5000:
        essais += 1
        verbe = r.choice(sorted(CONJ))
        t = r.choice(temps)
        i = r.randrange(6)
        if niveau == "cm2" and t == "passé simple" and i not in (2, 5):
            continue
        if (verbe, t, i) in vus:
            continue
        vus.add((verbe, t, i))
        bon = CONJ[verbe][t][i]
        autres = list(dict.fromkeys(CONJ[verbe][x][i] for x in CONJ[verbe] if x != t and CONJ[verbe][x][i] != bon))
        r.shuffle(autres)
        if len(autres) < 3:
            continue
        pers = PERS[i]
        au = "à l'" if t == "imparfait" else "au "
        sortie.append(Q(f"Conjugue « {verbe} » {au}{t} avec « {pers} ».", bon, autres[:3], x=_x_conj(verbe, t), theme="Conjugaison",
                        aide=AIDE_TEMPS[t]))
    # Reconnaître le temps d'une forme.
    for _ in range(COMBIEN[niveau] // 3):
        verbe = r.choice(sorted(CONJ))
        t = r.choice(temps)
        i = r.randrange(6)
        forme = CONJ[verbe][t][i]
        if any(CONJ[verbe][x][i] == forme for x in CONJ[verbe] if x != t):
            continue
        q = f"À quel temps est « {forme} » ?"
        if q in {s.q for s in sortie}:
            continue
        faux = [x for x in ("présent", "imparfait", "futur", "passé composé", "passé simple", "conditionnel présent",
                            "subjonctif présent") if x != t]
        r.shuffle(faux)
        sortie.append(Q(q, t, faux[:3], x=f"{INDICE_TEMPS[t]} « {forme} » est donc {AU[t]}{t}.", theme="Conjugaison"))
    return sortie


# ------------------------------------------------------------------ homophones grammaticaux

HOMOPHONES = {
    ("a", "à"): [
        ("Il ___ un vélo rouge.", "a"), ("Je vais ___ la piscine.", "à"), ("Elle ___ perdu sa clé.", "a"),
        ("Nous partons ___ midi.", "à"), ("Mon frère ___ dix ans.", "a"), ("C'est une machine ___ laver.", "à"),
        ("Le chat ___ faim.", "a"), ("Il habite ___ Lyon.", "à"), ("Paul ___ mangé une pomme.", "a"),
        ("J'ai offert un livre ___ ma sœur.", "à"), ("On ___ gagné le match !", "a"), ("Il pense ___ ses vacances.", "à"),
    ],
    ("et", "est"): [
        ("Le ciel ___ bleu.", "est"), ("J'aime les pommes ___ les poires.", "et"), ("Elle ___ partie tôt.", "est"),
        ("Il fait chaud ___ beau.", "et"), ("Ce gâteau ___ délicieux.", "est"), ("Lucie ___ Tom jouent dehors.", "et"),
        ("Mon chien ___ très gentil.", "est"), ("Il chante ___ il danse.", "et"), ("La porte ___ fermée.", "est"),
        ("Prends ton sac ___ ton manteau.", "et"),
    ],
    ("son", "sont"): [
        ("Il a perdu ___ cahier.", "son"), ("Les enfants ___ dans la cour.", "sont"), ("Elle range ___ bureau.", "son"),
        ("Mes amis ___ en retard.", "sont"), ("Le chat dort dans ___ panier.", "son"), ("Les fleurs ___ jolies.", "sont"),
        ("Il appelle ___ frère.", "son"), ("Ils ___ partis en vacances.", "sont"),
    ],
    ("on", "ont"): [
        ("___ va au cinéma ce soir.", "On"), ("Ils ___ un grand jardin.", "ont"), ("Mes parents ___ acheté une voiture.", "ont"),
        ("___ entend la pluie.", "On"), ("Les élèves ___ fini leurs devoirs.", "ont"), ("Demain, ___ partira tôt.", "on"),
        ("Elles ___ beaucoup ri.", "ont"),
    ],
    ("ces", "ses"): [
        ("Il a oublié ___ clés chez lui.", "ses"), ("Regarde ___ nuages là-bas !", "ces"), ("Elle aime ___ parents.", "ses"),
        ("___ chaussures-ci sont trop petites.", "Ces"), ("Le chat lèche ___ pattes.", "ses"), ("Qui a laissé ___ papiers ici ?", "ces"),
    ],
    ("ou", "où"): [
        ("Veux-tu du lait ___ du jus ?", "ou"), ("___ habites-tu ?", "Où"), ("La ville ___ je suis né est petite.", "où"),
        ("Tu viens lundi ___ mardi ?", "ou"), ("Je ne sais pas ___ est mon stylo.", "où"), ("Rouge ___ bleu, choisis !", "ou"),
    ],
    ("ce", "se"): [
        ("___ matin, il pleut.", "Ce"), ("Il ___ lave les mains.", "se"), ("Ils ___ promènent au parc.", "se"),
        ("J'aime ___ livre.", "ce"), ("Elle ___ réveille tôt.", "se"), ("___ chien est perdu.", "Ce"),
    ],
    ("leur", "leurs"): [
        ("Ils ont rangé ___ jouets.", "leurs"), ("Les enfants aiment ___ maîtresse.", "leur"),
        ("Elles promènent ___ chiens.", "leurs"), ("Ils ont vendu ___ maison.", "leur"),
    ],
    ("c'est", "s'est"): [
        ("___ mon meilleur ami.", "C'est"), ("Il ___ trompé de chemin.", "s'est"), ("Elle ___ cachée derrière l'arbre.", "s'est"),
        ("___ l'heure de partir.", "C'est"),
    ],
    ("quand", "quant", "qu'en"): [
        ("___ partez-vous ?", "Quand"), ("___ à moi, je reste ici.", "Quant"), ("Il ne sort ___ été.", "qu'en"),
        ("Je lis ___ il pleut.", "quand"),
    ],
    ("peu", "peut", "peux"): [
        ("Il ___ venir demain.", "peut"), ("Tu ___ m'aider ?", "peux"), ("J'ai un ___ froid.", "peu"),
        ("Elle mange très ___.", "peu"), ("Je ___ courir vite.", "peux"),
    ],
    ("é", "er"): [
        ("Il va (mang…) une pomme.", "manger"), ("Il a (mang…) une pomme.", "mangé"), ("Je dois (rang…) ma chambre.", "ranger"),
        ("Nous avons (jou…) dehors.", "joué"), ("Il faut (travaill…).", "travailler"), ("Elle est (tomb…) dans la boue.", "tombée"),
    ],
}
HOMOPHONES_NIVEAU = {
    "cm1": [("a", "à"), ("et", "est"), ("son", "sont"), ("on", "ont"), ("ou", "où")],
    "cm2": [("ces", "ses"), ("ce", "se"), ("leur", "leurs"), ("é", "er"), ("a", "à"), ("et", "est")],
    "6e": [("c'est", "s'est"), ("peu", "peut", "peux"), ("é", "er"), ("ces", "ses"), ("son", "sont")],
    "5e": [("quand", "quant", "qu'en"), ("c'est", "s'est"), ("leur", "leurs"), ("é", "er")],
    "4e": [("quand", "quant", "qu'en"), ("peu", "peut", "peux"), ("ce", "se")],
    "3e": [("quand", "quant", "qu'en"), ("c'est", "s'est"), ("leur", "leurs")],
    "2nde": [],
}


def homophones(niveau: str) -> list[Q]:
    sortie = []
    for groupe in HOMOPHONES_NIVEAU[niveau]:
        for phrase, bon in HOMOPHONES[groupe]:
            if "…" in phrase and "___" not in phrase:  # é / er : la forme entière
                base = phrase[phrase.index("(") + 1:phrase.index("…")]
                choix = [base + x for x in ("er", "é", "ée", "ez", "ais") if base + x != bon][:3]
                sortie.append(Q(f"Complète : « {phrase} »", bon, choix, x=_x_er(phrase, bon)))
                continue
            choix = [g for g in groupe if g.lower() != bon.lower()]
            if bon[0].isupper():
                choix = [c[0].upper() + c[1:] for c in choix]
            if len(choix) < 2:
                choix += [{"a": "as", "à": "as", "et": "es", "est": "es", "son": "sons", "sont": "sons", "on": "ons",
                           "ont": "ons", "ou": "oû", "où": "oû", "ces": "c'est", "ses": "c'est", "ce": "ceux",
                           "se": "ceux", "leur": "leure", "leurs": "leures", "c'est": "sait", "s'est": "sait"}.get(bon.lower(), "…")]
                choix = list(dict.fromkeys(c for c in choix if c.lower() != bon.lower()))
            sortie.append(Q(f"Complète : « {phrase} »", bon, choix[:3], x=_x_homophone(bon, phrase)))
    return sortie


# ------------------------------------------------------------------ pluriels, féminins, classes de mots

PLURIELS = [
    ("un cheval", "des chevaux", ["des chevals", "des chevauxs", "des chevaus"]),
    ("un journal", "des journaux", ["des journals", "des journeaux", "des journales"]),
    ("un bijou", "des bijoux", ["des bijous", "des bijoue", "des bijouxs"]),
    ("un chou", "des choux", ["des chous", "des chouxs", "des choues"]),
    ("un caillou", "des cailloux", ["des caillous", "des caillou", "des caillouxs"]),
    ("un genou", "des genoux", ["des genous", "des genou", "des genouxs"]),
    ("un hibou", "des hiboux", ["des hibous", "des hibou", "des hibouxs"]),
    ("un clou", "des clous", ["des cloux", "des clou", "des clouxs"]),
    ("un trou", "des trous", ["des troux", "des trou", "des trouxs"]),
    ("un bateau", "des bateaux", ["des bateaus", "des bateau", "des bateauxs"]),
    ("un jeu", "des jeux", ["des jeus", "des jeu", "des jeuxs"]),
    ("un pneu", "des pneus", ["des pneux", "des pneu", "des pneuxs"]),
    ("un bal", "des bals", ["des baux", "des bal", "des bales"]),
    ("un festival", "des festivals", ["des festivaux", "des festival", "des festivales"]),
    ("un travail", "des travaux", ["des travails", "des travail", "des travaus"]),
    ("un œil", "des yeux", ["des œils", "des œuils", "des yeus"]),
    ("un ciel", "des cieux", ["des ciels bleus", "des cieus", "des ciel"]),
    ("un nez", "des nez", ["des nezs", "des nés", "des nezes"]),
    ("une souris", "des souris", ["des sourix", "des sourises", "des souriss"]),
    ("un gâteau", "des gâteaux", ["des gâteaus", "des gâteau", "des gâteauxs"]),
    ("un feu", "des feux", ["des feus", "des feu", "des feuxs"]),
    ("un landau", "des landaus", ["des landaux", "des landau", "des landauxs"]),
    ("un vitrail", "des vitraux", ["des vitrails", "des vitrail", "des vitraus"]),
    ("un détail", "des détails", ["des détaux", "des détail", "des détaus"]),
    ("un prix", "des prix", ["des prixs", "des pris", "des prixes"]),
]
FEMININS = [
    ("un acteur", "une actrice", ["une acteuse", "une acteure", "une actrisse"]),
    ("un chanteur", "une chanteuse", ["une chantrice", "une chanteure", "une chanteresse"]),
    ("un lion", "une lionne", ["une lione", "une lionesse", "une lionnette"]),
    ("un boulanger", "une boulangère", ["une boulangeuse", "une boulangerie", "une boulangeresse"]),
    ("un roi", "une reine", ["une roie", "une royale", "une princesse"]),
    ("un coq", "une poule", ["une coque", "une cane", "une coquette"]),
    ("un cheval", "une jument", ["une chevale", "une ânesse", "une chevrette"]),
    ("un directeur", "une directrice", ["une directeuse", "une directeure", "une directresse"]),
    ("un sportif", "une sportive", ["une sportife", "une sportiffe", "une sportisse"]),
    ("un loup", "une louve", ["une loupe", "une loupette", "une loutre"]),
    ("un héros", "une héroïne", ["une héroïse", "une hérosse", "une héroesse"]),
    ("un prince", "une princesse", ["une princière", "une princette", "une prinçonne"]),
]
CLASSES = [
    ("rapidement", "adverbe"), ("maison", "nom"), ("courir", "verbe"), ("joli", "adjectif"), ("sous", "préposition"),
    ("mais", "conjonction de coordination"), ("le", "déterminant"), ("il", "pronom"), ("souvent", "adverbe"),
    ("table", "nom"), ("chanter", "verbe"), ("grand", "adjectif"), ("avec", "préposition"), ("donc", "conjonction de coordination"),
    ("ces", "déterminant"), ("nous", "pronom"), ("bonheur", "nom"), ("finir", "verbe"), ("rouge", "adjectif"),
    ("dans", "préposition"), ("toujours", "adverbe"), ("mon", "déterminant"), ("leur (dans « je leur parle »)", "pronom"),
    ("très", "adverbe"), ("courageux", "adjectif"), ("pendant", "préposition"), ("or", "conjonction de coordination"),
]
NATURES = ("nom", "verbe", "adjectif", "adverbe", "préposition", "déterminant", "pronom", "conjonction de coordination")


def mots(niveau: str) -> list[Q]:
    r = random.Random(f"mots-{niveau}")
    sortie = []
    tranche = {"cm1": slice(0, 12), "cm2": slice(8, 22), "6e": slice(12, 25), "5e": slice(0, 25), "4e": slice(5, 25), "3e": slice(0, 25)}[niveau]
    for sing, plur, faux in PLURIELS[tranche]:
        sortie.append(Q(f"Quel est le pluriel de « {sing} » ?", plur, faux, x=X_PLURIEL[sing]))
    if niveau in ("cm1", "cm2", "6e"):
        for m, f, faux in FEMININS:
            sortie.append(Q(f"Quel est le féminin de « {m} » ?", f, faux, x=X_FEMININ[m]))
    debut = {"cm1": 15, "cm2": 21}.get(niveau, len(CLASSES))
    for mot, nature in CLASSES[:debut]:
        if niveau == "cm1" and nature in ("conjonction de coordination", "préposition", "pronom"):
            continue
        faux = [n for n in NATURES if n != nature]
        r.shuffle(faux)
        sortie.append(Q(f"Quelle est la classe (nature) du mot « {mot} » ?", nature, faux[:3], x=f"« {mot.split(' (')[0]} » : {X_NATURE[nature]}"))
    return sortie


# ------------------------------------------------------------------ explications (« pourquoi »)

AU = {t: ("à l'" if t == "imparfait" else "au ") for t in ("présent", "imparfait", "futur", "passé composé", "passé simple",
                                                        "conditionnel présent", "subjonctif présent")}
INDICE_TEMPS = {
    "présent": "Au présent, la terminaison ne porte ni -ait (imparfait) ni -r- devant la terminaison (futur).",
    "imparfait": "Les terminaisons -ais, -ais, -ait, -ions, -iez, -aient sont celles de l'imparfait.",
    "futur": "Au futur, on entend le -r- de l'infinitif avant la terminaison (-ai, -as, -a, -ons, -ez, -ont).",
    "passé composé": "Le passé composé a deux mots : l'auxiliaire avoir ou être au présent et le participe passé.",
    "passé simple": "Le passé simple, temps du récit, a des terminaisons en -a, -âmes, -èrent ou -it, -îmes, -irent, -ut…",
    "conditionnel présent": "Le conditionnel présent = le -r- du futur + les terminaisons de l'imparfait (-ais, -ait, -aient…).",
    "subjonctif présent": "Le subjonctif présent se reconnaît à « que » devant et aux terminaisons -e, -es, -e, -ions, -iez, -ent.",
}


def _x_conj(verbe: str, t: str) -> str:
    formes = CONJ[verbe][t]
    groupe = ("1er groupe" if verbe in _PREMIER else "2e groupe" if verbe in _DEUXIEME
              else "verbe irrégulier, à apprendre")
    au = "à l'" if t == "imparfait" else "au "
    return f"« {verbe} » ({groupe}) {au}{t} : {', '.join(formes)}."


def _x_er(phrase: str, bon: str) -> str:
    if bon.endswith("er"):
        return "Après une préposition (à, de…) ou un autre verbe conjugué (va, dois, faut), on met l'infinitif : on peut le remplacer par « mordre »."
    if phrase.startswith("Elle est"):
        return "Participe passé avec être : il s'accorde avec le sujet (« elle » est féminin), d'où « -ée ». On peut dire « elle est mordue »."
    return "Après l'auxiliaire avoir (a, avons…), on met le participe passé en -é : on peut le remplacer par « mordu »."


_X_HOMO = {
    "a": "« a » est le verbe avoir : on peut dire « avait » à la place.",
    "à": "« à » est une préposition : on ne peut pas dire « avait » à la place.",
    "est": "« est » est le verbe être : on peut dire « était » à la place.",
    "et": "« et » relie deux mots ou deux phrases : on peut dire « et puis » à la place.",
    "sont": "« sont » est le verbe être au pluriel : on peut dire « étaient ».",
    "son": "« son » est un déterminant possessif (le sien) : on peut dire « mon » à la place.",
    "ont": "« ont » est le verbe avoir au pluriel : on peut dire « avaient ».",
    "on": "« on » est un pronom sujet : on peut le remplacer par « il ».",
    "ses": "« ses » veut dire « les siens » (possessif) : on peut dire « mes » ou « ses propres ».",
    "ces": "« ces » montre quelque chose (démonstratif) : on peut dire « ces … -là ».",
    "ou": "« ou » marque un choix : on peut dire « ou bien ».",
    "où": "« où » (avec un accent) indique le lieu : on ne peut pas dire « ou bien ».",
    "ce": "« ce » est un déterminant devant un nom (ce chien-là) : on peut dire « ce … -là ».",
    "se": "« se » est un pronom devant un verbe (se laver) : on peut le remplacer par « me » (je me lave).",
    "leur": "Devant un nom singulier, « leur » reste au singulier ; devant un verbe, « leur » (= à eux) ne prend jamais de s.",
    "leurs": "Devant un nom pluriel (plusieurs objets), le possessif « leurs » prend un s.",
    "c'est": "« c'est » = « cela est » : on peut dire « cela est ».",
    "s'est": "« s'est » vient d'un verbe pronominal (se tromper, se cacher) : on peut dire « je me suis… ».",
    "quand": "« quand » marque le temps : on peut dire « lorsque » ou « à quel moment ».",
    "quant": "« quant à » veut dire « en ce qui concerne ».",
    "qu'en": "« qu'en » = « que » + « en » : « il ne sort qu'en été » = seulement en été.",
    "peut": "« peut » est le verbe pouvoir avec il/elle : on peut dire « pouvait ».",
    "peux": "« peux » est le verbe pouvoir avec je ou tu : on peut dire « pouvais ».",
    "peu": "« peu » veut dire « pas beaucoup » : on ne peut pas dire « pouvait ».",
}


def _x_homophone(bon: str, phrase: str) -> str:
    return _X_HOMO[bon.lower()] + " « " + phrase.replace("___", bon) + " »"


X_PLURIEL = {
    "un cheval": "Les noms en -al font leur pluriel en -aux : un cheval, des chevaux.",
    "un journal": "Les noms en -al font leur pluriel en -aux : un journal, des journaux.",
    "un bijou": "Sept noms en -ou prennent un x : bijou, caillou, chou, genou, hibou, joujou, pou.",
    "un chou": "Sept noms en -ou prennent un x : bijou, caillou, chou, genou, hibou, joujou, pou.",
    "un caillou": "Sept noms en -ou prennent un x : bijou, caillou, chou, genou, hibou, joujou, pou.",
    "un genou": "Sept noms en -ou prennent un x : bijou, caillou, chou, genou, hibou, joujou, pou.",
    "un hibou": "Sept noms en -ou prennent un x : bijou, caillou, chou, genou, hibou, joujou, pou.",
    "un clou": "Les noms en -ou prennent un s, sauf les sept en x (bijou, caillou, chou, genou, hibou, joujou, pou).",
    "un trou": "Les noms en -ou prennent un s, sauf les sept en x (bijou, caillou, chou, genou, hibou, joujou, pou).",
    "un bateau": "Les noms en -eau prennent un x au pluriel : des bateaux.",
    "un jeu": "Les noms en -eu prennent un x au pluriel (sauf pneu, bleu, émeu) : des jeux.",
    "un pneu": "« pneu » fait partie des exceptions en -eu qui prennent un s (pneu, bleu, émeu).",
    "un bal": "Quelques noms en -al prennent un s : bal, carnaval, chacal, festival, récital, régal.",
    "un festival": "Quelques noms en -al prennent un s : bal, carnaval, chacal, festival, récital, régal.",
    "un travail": "Quelques noms en -ail font -aux : bail, corail, émail, soupirail, travail, vitrail, vantail.",
    "un œil": "Pluriel irrégulier à retenir : un œil, des yeux.",
    "un ciel": "Pluriel irrégulier : un ciel, des cieux (on dit « des ciels » seulement en peinture).",
    "un nez": "Les noms terminés par s, x ou z ne changent pas au pluriel : des nez.",
    "une souris": "Les noms terminés par s, x ou z ne changent pas au pluriel : des souris.",
    "un gâteau": "Les noms en -eau prennent un x au pluriel : des gâteaux.",
    "un feu": "Les noms en -eu prennent un x au pluriel (sauf pneu, bleu, émeu) : des feux.",
    "un landau": "Exception : les noms en -au prennent un x, sauf landau et sarrau qui prennent un s.",
    "un vitrail": "Quelques noms en -ail font -aux : bail, corail, émail, soupirail, travail, vitrail, vantail.",
    "un détail": "La plupart des noms en -ail prennent simplement un s : des détails.",
    "un prix": "Les noms terminés par s, x ou z ne changent pas au pluriel : des prix.",
}
X_FEMININ = {
    "un acteur": "Beaucoup de noms en -teur font -trice au féminin : acteur, actrice.",
    "un chanteur": "Les noms en -eur tirés d'un verbe (chanter) font souvent -euse : chanteuse.",
    "un lion": "Les noms en -on doublent le n et prennent un e : lionne.",
    "un boulanger": "Les noms en -er font -ère au féminin : boulangère.",
    "un roi": "Féminin d'un autre mot, à apprendre : un roi, une reine.",
    "un coq": "Pour certains animaux, le féminin est un autre mot : le coq et la poule.",
    "un cheval": "Pour certains animaux, le féminin est un autre mot : le cheval et la jument.",
    "un directeur": "Beaucoup de noms en -teur font -trice au féminin : directeur, directrice.",
    "un sportif": "Les mots en -f font -ve au féminin : sportive (comme neuf, neuve).",
    "un loup": "Féminin particulier, à apprendre : un loup, une louve.",
    "un héros": "Féminin particulier, à apprendre : un héros, une héroïne.",
    "un prince": "Certains noms prennent -esse au féminin : princesse (comme maître, maîtresse).",
}
# L'aide (notion) d'une question « Conjugue… » : la règle du temps, jamais la forme demandée.
AIDE_TEMPS = {
    "présent": "Présent : 1er groupe -e, -es, -e, -ons, -ez, -ent ; 2e groupe -is, -is, -it, -issons, -issez, -issent.",
    "imparfait": "Imparfait : radical de « nous » au présent + -ais, -ais, -ait, -ions, -iez, -aient.",
    "futur": "Futur : l'infinitif (ou un radical en -r-) + -ai, -as, -a, -ons, -ez, -ont.",
    "passé composé": "Passé composé : avoir ou être au présent + le participe passé (-é, -i, -u…).",
    "passé simple": "Passé simple : 1er groupe -ai, -as, -a, -âmes, -âtes, -èrent ; sinon -is, -it, -irent ou -us, -ut, -urent.",
    "conditionnel présent": "Conditionnel présent : le radical du futur + -ais, -ais, -ait, -ions, -iez, -aient.",
    "subjonctif présent": "Subjonctif présent : que + radical de « ils » au présent + -e, -es, -e, -ions, -iez, -ent.",
}
# L'aide des questions d'analyse : le même mémo pour toutes les questions d'un niveau (il ne désigne aucun groupe).
AIDE_ANALYSE = {
    "S": "Sujet : qui est-ce qui … ?",
    "V": "Verbe : il change avec hier / demain.",
    "COD": "COD : … quoi ? (sans préposition)",
    "COI": "COI : … à qui ? de quoi ?",
    "CC": "CC : où, quand, comment (déplaçable)",
    "ATT": "Attribut : après être, sembler, devenir…",
}


def _aide_analyse(niveau: str) -> str:
    permis = FONCTIONS_NIVEAU[niveau]
    cles = [k for k in AIDE_ANALYSE if k in permis or (k == "CC" and "CCL" in permis)]
    return " · ".join(AIDE_ANALYSE[k] for k in cles)


X_NATURE = {
    "nom": "c'est un nom, on peut mettre un déterminant devant (le, une, mon…).",
    "verbe": "c'est un verbe : il se conjugue (je…, tu…, il…).",
    "adjectif": "c'est un adjectif : il précise un nom et s'accorde avec lui (un … chat, une … fleur).",
    "adverbe": "c'est un adverbe : invariable, il précise un verbe, un adjectif ou un autre adverbe.",
    "préposition": "c'est une préposition : invariable, elle introduit un complément (à, dans, par, pour, en, vers, avec, de, sans, sous…).",
    "conjonction de coordination": "c'est une conjonction de coordination : mais, ou, et, donc, or, ni, car.",
    "déterminant": "c'est un déterminant : il se place devant le nom et indique son genre et son nombre.",
    "pronom": "c'est un pronom : il remplace un nom (il, nous, leur, celui-ci…).",
}


# ------------------------------------------------------------------ analyse de phrase (2.5.12.76)
# Groupes séparés par « / », fonction après « = ». S sujet, V verbe, COD, COI, CCL lieu, CCT temps, CCM manière,
# ATT attribut du sujet. Phrases neutres : aucun prénom.
PHRASES = [
    "Le chat=S / boit=V / du lait=COD",
    "Les oiseaux=S / chantent=V / dans le jardin=CCL",
    "Ma sœur=S / lit=V / un roman=COD / le soir=CCT",
    "Le boulanger=S / prépare=V / le pain=COD / chaque matin=CCT",
    "Les enfants=S / jouent=V / dans la cour=CCL",
    "Le vent=S / souffle=V / fort=CCM",
    "Mon frère=S / mange=V / une pomme=COD",
    "La maîtresse=S / corrige=V / les cahiers=COD / dans la classe=CCL",
    "Demain=CCT / nous=S / partirons=V / à la mer=CCL",
    "Le chien=S / ronge=V / un os=COD / sous la table=CCL",
    "Les élèves=S / écoutent=V / la consigne=COD / attentivement=CCM",
    "Le train=S / arrive=V / à la gare=CCL / à midi=CCT",
    "Mes parents=S / achètent=V / des légumes=COD / au marché=CCL",
    "La neige=S / tombe=V / doucement=CCM / sur la ville=CCL",
    "Le jardinier=S / arrose=V / les fleurs=COD",
    "Les pompiers=S / éteignent=V / l'incendie=COD / rapidement=CCM",
    "En hiver=CCT / les ours=S / dorment=V / dans leur tanière=CCL",
    "Le facteur=S / apporte=V / le courrier=COD / le matin=CCT",
    "Ma grand-mère=S / tricote=V / une écharpe=COD",
    "Les touristes=S / visitent=V / le château=COD / en été=CCT",
    "Le pilote=S / parle=V / aux passagers=COI",
    "Cet élève=S / pense=V / à ses vacances=COI",
    "Mon voisin=S / téléphone=V / à son médecin=COI",
    "Le public=S / se souvient=V / de ce concert=COI",
    "Les joueurs=S / obéissent=V / à l'arbitre=COI",
    "Mon cousin=S / s'occupe=V / de son chien=COI / chaque jour=CCT",
    "La directrice=S / parle=V / aux parents=COI / dans son bureau=CCL",
    "Le peintre=S / travaille=V / avec soin=CCM",
    "Les marins=S / rentrent=V / au port=CCL / avant la tempête=CCT",
    "Le ciel=S / est=V / bleu=ATT",
    "Ces montagnes=S / semblent=V / immenses=ATT",
    "Mon oncle=S / est devenu=V / pilote=ATT",
    "La soupe=S / paraît=V / froide=ATT",
    "Les élèves=S / restent=V / calmes=ATT / pendant l'exercice=CCT",
    "Ce gâteau=S / a l'air=V / délicieux=ATT",
    "Le musicien=S / accorde=V / sa guitare=COD / avant le concert=CCT",
    "Un renard=S / traverse=V / la route=COD / la nuit=CCT",
    "La classe=S / prépare=V / une exposition=COD / pour la fin de l'année=CCT",
    "Les abeilles=S / butinent=V / les fleurs=COD / au printemps=CCT",
    "Le cuisinier=S / coupe=V / les oignons=COD / finement=CCM",
    "Mon amie=S / écrit=V / à sa correspondante=COI",
    "Mon équipe=S / rêve=V / de la victoire=COI",
    "Le randonneur=S / marche=V / lentement=CCM / sur le sentier=CCL",
    "Ce problème=S / reste=V / difficile=ATT",
    "Les spectateurs=S / applaudissent=V / les acteurs=COD / à la fin du spectacle=CCT",
]
FONCTIONS = {
    "S": "sujet", "V": "verbe", "COD": "complément d'objet direct (COD)", "COI": "complément d'objet indirect (COI)",
    "CCL": "complément circonstanciel de lieu", "CCT": "complément circonstanciel de temps",
    "CCM": "complément circonstanciel de manière", "ATT": "attribut du sujet",
}
# Ce qu'on interroge selon le niveau (programmes : CM1 sujet et verbe, CM2 compléments, 6e COI, 5e attribut).
FONCTIONS_NIVEAU = {
    "cm1": ("S", "V"), "cm2": ("S", "V", "COD", "CCL", "CCT"), "6e": ("S", "V", "COD", "COI", "CCL", "CCT", "CCM"),
    "5e": tuple(FONCTIONS), "4e": tuple(FONCTIONS), "3e": tuple(FONCTIONS),
}
X_FONCTION = {
    "S": "On pose « qui est-ce qui » (ou « qu'est-ce qui ») devant le verbe « {v} » : la réponse est « {g} », le sujet.",
    "V": "Le verbe se conjugue : en disant la phrase hier ou demain, c'est « {g} » qui change.",
    "COD": "« {g} » répond à « {v} quoi ? » ou « qui ? », sans préposition, et ne se déplace pas : c'est un COD.",
    "COI": "« {g} » répond à « {v} à qui ? / à quoi ? / de quoi ? », avec une préposition (à, de) : c'est un COI.",
    "CCL": "« {g} » dit où, et on peut le déplacer ou le supprimer : complément circonstanciel de lieu.",
    "CCT": "« {g} » dit quand, et on peut le déplacer ou le supprimer : complément circonstanciel de temps.",
    "CCM": "« {g} » dit comment, et on peut le déplacer ou le supprimer : complément circonstanciel de manière.",
    "ATT": "« {v} » est un verbe d'état (être, sembler, paraître, devenir, rester…) : « {g} » dit comment est le sujet, c'est un attribut.",
}


def _phrase(ligne: str) -> tuple[str, list[tuple[str, str]]]:
    groupes = [tuple(g.strip().rsplit("=", 1)) for g in ligne.split("/")]
    texte = " ".join(g for g, _f in groupes)
    return texte[0].upper() + texte[1:] + ".", groupes


def analyse(niveau: str) -> list[Q]:
    """Trouver le sujet, le verbe, les compléments : QCM sur des phrases annotées, selon le niveau."""
    r = random.Random(f"analyse-{niveau}")
    permis = FONCTIONS_NIVEAU[niveau]
    sortie: list[Q] = []
    for i, ligne in enumerate(PHRASES):
        texte, groupes = _phrase(ligne)
        if any(f not in permis and f in ("ATT", "COI") for _g, f in groupes):
            continue  # une phrase dont la notion n'est pas encore au programme
        verbe = next(g for g, f in groupes if f == "V")
        autres_groupes = [g for g, _f in groupes]
        for g, f in groupes:
            if f not in permis:
                continue
            if f in ("S", "V") and niveau in ("cm1", "cm2"):
                faux = [x for x in autres_groupes if x != g]
                quoi = "le sujet du verbe « %s »" % verbe if f == "S" else "le verbe conjugué"
                sortie.append(Q(f"Dans « {texte} », quel est {quoi} ?", g, faux[:3],
                                x=X_FONCTION[f].format(g=g, v=verbe), theme="Grammaire", aide=_aide_analyse(niveau),
                                aide_img=lecons.image("analyse")))
            elif f != "V" and (f != "S" or i % 3 == 0):  # le sujet, facile, une phrase sur trois
                faux = [FONCTIONS[x] for x in permis if x not in (f, "V")]
                r.shuffle(faux)
                sortie.append(Q(f"Dans « {texte} », quelle est la fonction de « {g} » ?", FONCTIONS[f], faux[:3],
                                x=X_FONCTION[f].format(g=g, v=verbe), theme="Grammaire", aide=_aide_analyse(niveau),
                                aide_img=lecons.image("analyse")))
    return sortie


def temps_composes(niveau: str) -> list[Q]:
    """2nde : plus-que-parfait, futur antérieur et conditionnel passé (les autres temps composés en mauvais choix)."""
    r = random.Random(f"composes-{niveau}")
    sortie = []
    for verbe in sorted(CONJ):
        for temps, (aux, _formes) in AUX_COMPOSES.items():
            i = r.randrange(6)
            bon = compose(verbe, temps, i)
            faux = [compose(verbe, t, i) for t in AUX_COMPOSES if t != temps] + [CONJ[verbe]["passé composé"][i]]
            au = "à l'" if aux[0] == "i" else "au "
            sortie.append(Q(f"Conjugue « {verbe} » au {temps} : quelle est la bonne forme ?", bon, faux, theme="Conjugaison",
                            x=f"{temps[0].upper() + temps[1:]} = auxiliaire {au}{aux} + participe passé : {bon}."))
    return sortie


def generer(niveau: str) -> list[Q]:
    if niveau == "2nde":  # orthographe et classes de mots sont acquises : grammaire et textes sont dans cours_2nde.txt
        return conjugaisons(niveau) + temps_composes(niveau)
    return conjugaisons(niveau) + homophones(niveau) + mots(niveau) + analyse(niveau)

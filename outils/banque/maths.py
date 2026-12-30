"""Questions de maths générées (calculées, donc justes par construction), par niveau, CM1 à 2nde.

Chaque gabarit tire des nombres avec un hasard fixé (graine par niveau) : la banque est la même à chaque génération.
Les mauvais choix sont des erreurs typiques (retenue oubliée, opération confondue, virgule mal placée), jamais
égaux à la bonne réponse.
"""
from __future__ import annotations

import math
import random
from fractions import Fraction

from . import lecons
from .commun import Q, nb, choix_num, pgcd

# ------------------------------------------------------------------ gabarits communs


def addition(r, a_max, b_max):
    a, b = r.randint(a_max // 10, a_max), r.randint(b_max // 10, b_max)
    s = a + b
    return Q(f"{nb(a)} + {nb(b)} = ?", nb(s), [nb(x) for x in choix_num(r, s, [s - 10, s + 10, s - 1, s + 100, s - 100])],
             x=f"On additionne colonne par colonne en commençant par les unités, sans oublier les retenues : {nb(a)} + {nb(b)} = {nb(s)}.")


def soustraction(r, a_max, b_max=None):
    a = r.randint(a_max // 5, a_max)
    b = r.randint(min(a // 10, (b_max or a) // 10), min(a - 1, b_max or a))
    d = a - b
    return Q(f"{nb(a)} − {nb(b)} = ?", nb(d), [nb(x) for x in choix_num(r, d, [d + 10, d - 10, d + 1, d + 100, a + b])],
             x=f"Pour vérifier une soustraction, on fait l'addition inverse : {nb(d)} + {nb(b)} = {nb(a)}.")


def multiplication(r, a_rng, b_rng):
    a, b = r.randint(*a_rng), r.randint(*b_rng)
    p = a * b
    return Q(f"{nb(a)} × {nb(b)} = ?", nb(p), [nb(x) for x in choix_num(r, p, [p + a, p - a, p + b, p + 10, a + b])],
             x=_x_produit(a, b))


def division_exacte(r, d_rng, q_rng):
    d, q = r.randint(*d_rng), r.randint(*q_rng)
    return Q(f"{nb(d * q)} ÷ {d} = ?", nb(q), [nb(x) for x in choix_num(r, q, [q + 1, q - 1, q + 10, q * 10, d])],
             x=f"Diviser, c'est chercher combien de fois {d} va dans {nb(d * q)} : {d} × {q} = {nb(d * q)}, donc {nb(d * q)} ÷ {d} = {q}.")


def division_euclide(r):
    d = r.randint(3, 9)
    q = r.randint(5, 30)
    reste = r.randint(1, d - 1)
    n = d * q + reste
    t = f"Dans la division de {n} par {d}, quel est le reste ?"
    return Q(t, str(reste), [str(x) for x in choix_num(r, reste, [reste + 1, reste - 1, q, d - reste, 0])],
             x=f"{d} × {q} = {d * q}, et {n} − {d * q} = {reste} : le reste est {reste}, plus petit que {d}.")


def quotient_euclide(r):
    d = r.randint(3, 9)
    q = r.randint(5, 30)
    reste = r.randint(1, d - 1)
    n = d * q + reste
    t = f"Dans la division de {n} par {d}, quel est le quotient ?"
    return Q(t, str(q), [str(x) for x in choix_num(r, q, [q + 1, q - 1, reste, n - d])],
             x=f"{n} = {d} × {q} + {reste} : on peut mettre {q} fois {d} dans {n} et il reste {reste}, plus petit que {d}.")


def chiffre_rang(r, max_chiffres):
    rangs = ["unités", "dizaines", "centaines", "unités de mille", "dizaines de mille", "centaines de mille"]
    rangs = rangs[:max_chiffres]
    while True:
        n = r.randint(10 ** (max_chiffres - 1), 10 ** max_chiffres - 1)
        chiffres = str(n)
        if len(set(chiffres)) == len(chiffres):
            break
    i = r.randrange(len(rangs))
    bon = chiffres[-1 - i]
    faux = [c for c in chiffres if c != bon]
    r.shuffle(faux)
    return Q(f"Dans {nb(n)}, quel est le chiffre des {rangs[i]} ?", bon, faux[:3],
             x=f"On lit de droite à gauche : unités, dizaines, centaines, unités de mille… Le chiffre des {rangs[i]} de {nb(n)} est {bon}.")


def double_moitie(r):
    n = r.randrange(12, 400, 2)
    if r.random() < 0.5:
        return Q(f"Quel est le double de {n} ?", str(2 * n), [str(x) for x in choix_num(r, 2 * n, [n + 2, n // 2, 2 * n + 2, 2 * n - 10])],
                 x=f"Le double, c'est 2 fois le nombre : {n} × 2 = {2 * n}.")
    return Q(f"Quelle est la moitié de {n} ?", str(n // 2), [str(x) for x in choix_num(r, n // 2, [2 * n, n - 2, n // 2 + 1, n // 2 - 10])],
             x=f"La moitié, c'est le nombre partagé en 2 : {n} ÷ 2 = {n // 2} (et {n // 2} + {n // 2} = {n}).")


def comparer_decimaux(r, chiffres=2):
    e = r.randint(0, 20)
    vals = set()
    while len(vals) < 4:
        d = r.randint(1, 10 ** chiffres - 1)
        vals.add(round(e + d / 10 ** chiffres, chiffres))
        vals.add(round(e + r.randint(1, 9) / 10, 1))
    vals = list(vals)[:4]
    m = max(vals)
    return Q("Quel est le plus grand de ces nombres ?", nb(m), [nb(v) for v in vals if v != m][:3],
             x=f"On compare d'abord la partie entière, puis les dixièmes, puis les centièmes, chiffre par chiffre (et non la longueur) : {nb(m)} est le plus grand.")


def conversion(r, niveau):
    tables = [
        ("m", "cm", 100), ("m", "mm", 1000), ("km", "m", 1000), ("cm", "mm", 10), ("kg", "g", 1000),
        ("L", "cL", 100), ("L", "mL", 1000), ("h", "min", 60), ("min", "s", 60), ("t", "kg", 1000),
        ("dm", "cm", 10), ("m", "dm", 10), ("g", "mg", 1000), ("jour", "h", 24),
    ]
    if niveau in ("6e", "5e", "4e", "3e"):
        tables += [("m²", "dm²", 100), ("m²", "cm²", 10000), ("dm³", "cm³", 1000), ("m³", "dm³", 1000),
                   ("L", "dm³", 1), ("ha", "m²", 10000), ("km²", "ha", 100)]
    g, p, f = r.choice(tables)
    k = r.randint(2, 12)
    pluriel = {"jour": "jours"}.get(g, g)
    bon = k * f
    autres = [x for x in (k * f * 10, k * f // 10 if f >= 10 else k * 10, k * 100 if f != 100 else k * 1000, k + f) if x != bon]
    return Q(f"{k} {pluriel} = combien de {p} ?", f"{nb(bon)} {p}", [f"{nb(x)} {p}" for x in choix_num(r, bon, autres)],
             x=f"1 {g} = {nb(f)} {p}, donc {k} {pluriel} = {k} × {nb(f)} = {nb(bon)} {p}.")


def fraction_de(r, grand=False):
    den = r.choice([2, 3, 4, 5, 10] + ([6, 8, 100] if grand else []))
    num = r.randint(1, den - 1) if grand else 1
    base = den * r.randint(2, 12)
    rep = base * num // den
    t = f"Combien font les {num}/{den} de {base} ?" if num > 1 else f"Combien vaut 1/{den} de {base} ?"
    x = (f"On partage {base} en {den} : {base} ÷ {den} = {base // den}, puis on prend {num} parts : {base // den} × {num} = {nb(rep)}."
         if num > 1 else f"Prendre 1/{den}, c'est partager en {den} parts égales : {base} ÷ {den} = {nb(rep)}.")
    return Q(t, nb(rep), [nb(x) for x in choix_num(r, rep, [base // num if num else base, base - rep, rep + den, base * num, base // den + num])], x=x)


def perimetre_rectangle(r):
    lo, la = r.randint(4, 20), r.randint(2, 15)
    if lo == la:
        lo += 1
    p = 2 * (lo + la)
    return Q(f"Quel est le périmètre d'un rectangle de {lo} cm sur {la} cm ?", f"{p} cm",
             [f"{x} cm" for x in choix_num(r, p, [lo + la, lo * la, 2 * lo + la, p + 2])],
             x=f"Le périmètre est le tour de la figure : 2 × (longueur + largeur) = 2 × ({lo} + {la}) = {p} cm.")


def aire_rectangle(r):
    lo, la = r.randint(3, 15), r.randint(2, 12)
    if lo == la:
        lo += 1
    a = lo * la
    return Q(f"Quelle est l'aire d'un rectangle de {lo} cm sur {la} cm ?", f"{a} cm²",
             [f"{x} cm²" for x in choix_num(r, a, [2 * (lo + la), lo + la, a + lo, a * 2])],
             x=f"L'aire d'un rectangle = longueur × largeur = {lo} × {la} = {a} cm² (le périmètre, lui, est le tour).")


def aire_carre(r):
    c = r.randint(2, 15)
    return Q(f"Quelle est l'aire d'un carré de {c} cm de côté ?", f"{c * c} cm²",
             [f"{x} cm²" for x in choix_num(r, c * c, [4 * c, 2 * c, c * c + c, (c + 1) ** 2])],
             x=f"L'aire d'un carré = côté × côté = {c} × {c} = {c * c} cm².")


def perimetre_carre(r):
    c = r.randint(2, 25)
    return Q(f"Quel est le périmètre d'un carré de {c} cm de côté ?", f"{4 * c} cm",
             [f"{x} cm" for x in choix_num(r, 4 * c, [c * c, 2 * c, 3 * c, 4 * c + 4])],
             x=f"Un carré a 4 côtés égaux : 4 × {c} = {4 * c} cm.")


def dixieme(r):
    n = r.randint(1, 999)
    k = r.choice([10, 100, 1000])
    op = r.choice(["×", "÷"])
    v = n / 10 ** 1  # placeholder
    base = Fraction(n, 10)
    res = base * k if op == "×" else base / k
    autres = [base * k * 10, base * k / 10, base / k * 10, base / k / 10, base + k]
    zeros = len(str(k)) - 1
    sens = "vers la droite (le nombre devient plus grand)" if op == "×" else "vers la gauche (le nombre devient plus petit)"
    return Q(f"{nb(base)} {op} {nb(k)} = ?", nb(res), [nb(x) for x in choix_num(r, res, autres)],
             x=f"{'Multiplier' if op == '×' else 'Diviser'} par {nb(k)} décale la virgule de {zeros} rang{'s' if zeros > 1 else ''} {sens} : {nb(res)}.")


def addition_decimaux(r):
    a = Fraction(r.randint(11, 999), 10)
    b = Fraction(r.randint(11, 999), 100)
    s = a + b
    return Q(f"{nb(a)} + {nb(b)} = ?", nb(s), [nb(x) for x in choix_num(r, s, [s + 1, s - Fraction(1, 10), a + b * 10, s + Fraction(1, 10)])],
             x=f"On aligne les virgules (unités sous unités, dixièmes sous dixièmes), puis on additionne : {nb(a)} + {nb(b)} = {nb(s)}.")


def pourcentage(r):
    p = r.choice([10, 20, 25, 50, 75, 5, 30, 40])
    base = r.choice([20, 40, 60, 80, 100, 120, 200, 300, 400, 500, 160, 240])
    rep = Fraction(p * base, 100)
    return Q(f"Combien font {p} % de {base} ?", nb(rep), [nb(x) for x in choix_num(r, rep, [Fraction(base, p) if p else 1, base - rep, rep * 2, rep + 10, p])],
             x=f"{p} % de {base}, c'est {base} × {p} ÷ 100 = {nb(rep)}.")


def proportion(r):
    n, prix = r.randint(2, 6), r.randint(2, 9)
    m = n * r.randint(2, 4)
    objets = r.choice([("cahiers", "€"), ("croissants", "€"), ("stylos", "€"), ("billets", "€")])
    tot = n * prix
    rep = m * prix
    return Q(f"{n} {objets[0]} coûtent {tot} {objets[1]}. Combien coûtent {m} {objets[0]} ?", f"{rep} €",
             [f"{x} €" for x in choix_num(r, rep, [tot + m - n, rep + prix, tot * m, m + prix])],
             x=f"1 {objets[0][:-1]} coûte {tot} ÷ {n} = {prix} €, donc {m} {objets[0]} coûtent {m} × {prix} = {rep} € (ou {m // n} fois plus : {tot} × {m // n}).")


def heures(r):
    h, m = r.randint(6, 20), r.choice([5, 10, 15, 20, 25, 30, 35, 40, 45, 50])
    d = r.choice([15, 20, 25, 30, 35, 40, 45, 50, 55, 70, 85, 95])
    tot = h * 60 + m + d
    def f(t):
        t = int(t)
        return f"{(t // 60) % 24} h {t % 60:02d}"
    return Q(f"Un film commence à {h} h {m:02d} et dure {d} min. À quelle heure finit-il ?", f(tot),
             [f(x) for x in choix_num(r, tot, [tot + 40, tot - 60, h * 60 + m + d + 100 - 60, tot - 10, tot + 60])],
             x=f"Une heure fait 60 minutes (pas 100) : {h} h {m:02d} + {d} min = {h} h {m + d} min = {f(tot)}." if m + d >= 60
             else f"{h} h {m:02d} + {d} min = {f(tot)}.")


def relatifs_add(r):
    a, b = r.randint(-15, 15), r.randint(-15, 15)
    if a == 0 or b == 0:
        a, b = a or -7, b or 4
    s = a + b
    return Q(f"({rel(a)}) + ({rel(b)}) = ?", rel(s), [rel(x) for x in choix_num(r, s, [-s, a - b, -(a - b), abs(a) + abs(b)])],
             x=("Même signe : on additionne les distances à zéro et on garde le signe" if (a > 0) == (b > 0)
                else "Signes contraires : on soustrait les distances à zéro et on prend le signe du plus éloigné de zéro")
             + f" : ({rel(a)}) + ({rel(b)}) = {rel(s)}.")


def relatifs_sous(r):
    a, b = r.randint(-12, 12), r.randint(-12, 12)
    if a == 0 or b == 0:
        a, b = a or 5, b or -3
    s = a - b
    return Q(f"({rel(a)}) − ({rel(b)}) = ?", rel(s), [rel(x) for x in choix_num(r, s, [-s, a + b, -(a + b), abs(a) - abs(b)])],
             x=f"Soustraire un nombre, c'est ajouter son opposé : ({rel(a)}) − ({rel(b)}) = ({rel(a)}) + ({rel(-b)}) = {rel(s)}.")


def relatifs_mul(r):
    a, b = r.randint(-9, 9), r.randint(-9, 9)
    a, b = a or -4, b or 6
    if a > 0 and b > 0:
        a = -a
    p = a * b
    return Q(f"({rel(a)}) × ({rel(b)}) = ?", rel(p), [rel(x) for x in choix_num(r, p, [-p, a + b, p + 1, -(a + b)])],
             x=f"{abs(a)} × {abs(b)} = {abs(p)} ; " + ("deux signes −, le produit est positif" if a < 0 and b < 0 else "un seul signe −, le produit est négatif")
             + f" : {rel(p)}.")


def rel(x):
    x = int(x)
    return f"+{x}" if x > 0 else ("−" + str(-x) if x < 0 else "0")


def priorites(r):
    a, b, c = r.randint(2, 20), r.randint(2, 9), r.randint(2, 9)
    forme = r.randrange(3)
    if forme == 0:
        t, v, faux = f"{a} + {b} × {c}", a + b * c, [(a + b) * c]
    elif forme == 1:
        a = max(a, b * c + 1)
        t, v, faux = f"{a} − {b} × {c}", a - b * c, [(a - b) * c]
    else:
        t, v, faux = f"({a} + {b}) × {c}", (a + b) * c, [a + b * c]
    x = (f"Les parenthèses d'abord : {a} + {b} = {a + b}, puis {a + b} × {c} = {v}." if forme == 2
         else f"La multiplication passe avant {'l’addition' if forme == 0 else 'la soustraction'} : {b} × {c} = {b * c}, puis {a} {'+' if forme == 0 else '−'} {b * c} = {v}.")
    return Q(f"Combien vaut {t} ?", str(v), [str(x) for x in choix_num(r, v, faux + [v + c, v - b, a * b + c])], x=x.replace("’", "'"))


def simplifier(r):
    while True:
        n, d = r.randint(1, 9), r.randint(2, 10)
        if n < d and pgcd(n, d) == 1:
            break
    k = r.randint(2, 9)
    bon = f"{n}/{d}"
    faux = {f"{n * k}/{d}", f"{n}/{d * k}", f"{d}/{n}", f"{n + 1}/{d}", f"{n}/{d + 1}"} - {bon}
    faux = sorted(f for f in faux if Fraction(f) != Fraction(n, d))
    r.shuffle(faux)
    return Q(f"Quelle est la forme simplifiée de {n * k}/{d * k} ?", bon, faux[:3],
             x=f"On divise le numérateur et le dénominateur par le même nombre, {k} : {n * k} ÷ {k} = {n} et {d * k} ÷ {k} = {d}.")


def fraction_op(r, op):
    a = Fraction(r.randint(1, 7), r.choice([2, 3, 4, 5, 6]))
    b = Fraction(r.randint(1, 7), r.choice([2, 3, 4, 5, 6]))
    if op == "+":
        v, fa = a + b, [Fraction(a.numerator + b.numerator, a.denominator + b.denominator)]
    elif op == "×":
        v, fa = a * b, [a + b, Fraction(a.numerator * b.denominator, a.denominator * b.numerator)]
    else:
        v, fa = a - b, [Fraction(a.numerator - b.numerator, a.denominator + b.denominator) if a.denominator + b.denominator else a]
    return Q(f"{fr(a)} {op} {fr(b)} = ? (forme simplifiée)", fr(v), [fr(x) for x in choix_num(r, v, fa + [v + 1, v * 2, -v, v + Fraction(1, 2)])],
             x=_x_fraction(a, b, op, v))


def fr(x):
    x = Fraction(x)
    if x.denominator == 1:
        return rel(x.numerator) if x.numerator < 0 else str(x.numerator)
    s = "−" if x < 0 else ""
    return f"{s}{abs(x.numerator)}/{x.denominator}"


def puissance(r):
    a, n = r.choice([(2, r.randint(2, 6)), (3, r.randint(2, 4)), (5, 2), (5, 3), (10, r.randint(2, 6)), (4, 3), (6, 2), (7, 2)])
    v = a ** n
    return Q(f"Combien vaut {a}^{n} ?", nb(v), [nb(x) for x in choix_num(r, v, [a * n, a ** (n - 1), a ** (n + 1), v + a, n ** a])],
             x=f"{a}^{n}, c'est {a} multiplié {n} fois par lui-même (pas {a} × {n}) : {' × '.join([str(a)] * n)} = {nb(v)}.")


def puissance_dix(r):
    n = r.randint(-4, 6)
    v = Fraction(10) ** n
    return Q(f"Quelle est l'écriture décimale de 10^{n} ?" if n >= 0 else f"Quelle est l'écriture décimale de 10^({n}) ?",
             nb(v), [nb(x) for x in choix_num(r, v, [v * 10, v / 10, Fraction(10 * n) if n else Fraction(10), -v if n else Fraction(0)])],
             x=("10^0 = 1 : tout nombre non nul à la puissance 0 vaut 1." if n == 0
                else f"10^{n} s'écrit 1 suivi de {n} zéro{'s' if n > 1 else ''} : {nb(v)}." if n > 0
                else f"10^({n}) = 1 ÷ 10^{-n} : le 1 est au rang {-n} après la virgule : {nb(v)}."))


def scientifique(r):
    m = Fraction(r.randint(11, 99), 10)
    e = r.randint(-5, 7)
    v = m * Fraction(10) ** e
    faux = [f"{nb(m)} × 10^{x}" for x in (e + 1, e - 1, -e if e else 2)] + [f"{nb(m * 10)} × 10^{e - 1}"]
    bon = f"{nb(m)} × 10^{e}"
    faux = [f for f in faux if f != bon]
    return Q(f"Quelle est la notation scientifique de {nb(v)} ?", bon, faux[:3],
             x=f"On écrit un nombre entre 1 et 10 ({nb(m)}) multiplié par une puissance de 10 : la virgule s'est déplacée de {abs(e)} rang{'s' if abs(e) > 1 else ''}, d'où 10^{e}.")


def equation(r, niveau):
    x = r.randint(-6, 12) if niveau in ("4e", "3e") else r.randint(1, 12)
    a, b = r.randint(2, 9), r.randint(1, 20)
    c = a * x + b
    return Q(f"Quelle est la solution de {a}x + {b} = {c} ?", f"x = {rel(x) if x < 0 else x}",
             [f"x = {rel(v) if v < 0 else v}" for v in choix_num(r, x, [x + 1, -x, c - b, (c + b) // a, x - 2]) if v is not None],
             x=f"On enlève {b} des deux côtés : {a}x = {c - b}, puis on divise par {a} : x = {rel(x) if x < 0 else x}. Vérification : {a} × {rel(x) if x < 0 else x} + {b} = {c}.")


def developper(r):
    k, a = r.randint(2, 9), r.randint(1, 9)
    signe = r.choice(["+", "−"])
    bon = f"{k}x {signe} {k * a}"
    faux = [f"{k}x {signe} {a}", f"{k}x {('−' if signe == '+' else '+')} {k * a}", f"{k + a}x", f"x {signe} {k * a}"]
    return Q(f"Développe {k}(x {signe} {a}).", bon, faux[:3] if r.random() < 0.5 else faux[1:],
             x=f"On multiplie {k} par chaque terme de la parenthèse : {k} × x = {k}x et {k} × {a} = {k * a}, d'où {bon}.")


def identite(r):
    a = r.choice([1, 3, 4, 5, 6, 7, 8, 9])  # pas 2 : 2a = a², des choix se confondraient
    forme = r.randrange(3)
    if forme == 0:
        return Q(f"Développe (x + {a})².", f"x² + {2 * a}x + {a * a}", [f"x² + {a * a}", f"x² + {a}x + {a * a}", f"x² + {2 * a}x + {2 * a}"],
                 x=f"(a + b)² = a² + 2ab + b² : x² + 2 × x × {a} + {a}² = x² + {2 * a}x + {a * a}. Ne pas oublier le double produit.")
    if forme == 1:
        return Q(f"Développe (x − {a})².", f"x² − {2 * a}x + {a * a}", [f"x² − {a * a}", f"x² + {2 * a}x + {a * a}", f"x² − {2 * a}x − {a * a}"],
                 x=f"(a − b)² = a² − 2ab + b² : x² − 2 × x × {a} + {a}² = x² − {2 * a}x + {a * a} (le carré est toujours positif).")
    return Q(f"Développe (x + {a})(x − {a}).", f"x² − {a * a}", [f"x² + {a * a}", f"x² − {2 * a}x + {a * a}", f"x² − {2 * a}"],
             x=f"(a + b)(a − b) = a² − b² : x² − {a}² = x² − {a * a} (les termes en x s'annulent).")


def racine(r):
    n = r.randint(2, 15)
    return Q(f"Combien vaut √{n * n} ?", str(n), [str(x) for x in choix_num(r, n, [n * n // 2, n + 1, n - 1, 2 * n])],
             x=f"La racine carrée de {n * n} est le nombre positif qui, multiplié par lui-même, donne {n * n} : {n} × {n} = {n * n}.")


def pythagore(r):
    a, b, c = r.choice([(3, 4, 5), (6, 8, 10), (5, 12, 13), (9, 12, 15), (8, 15, 17), (12, 16, 20), (7, 24, 25), (15, 20, 25)])
    if r.random() < 0.6:
        return Q(f"Un triangle est rectangle ; ses côtés de l'angle droit mesurent {a} cm et {b} cm. Combien mesure l'hypoténuse ?",
                 f"{c} cm", [f"{x} cm" for x in choix_num(r, c, [a + b, c + 1, c - 1, a * b // 2])],
                 x=f"Pythagore : hypoténuse² = {a}² + {b}² = {a * a} + {b * b} = {c * c}, donc hypoténuse = √{c * c} = {c} cm.")
    return Q(f"Un triangle rectangle a une hypoténuse de {c} cm et un côté de l'angle droit de {a} cm. Combien mesure l'autre côté ?",
             f"{b} cm", [f"{x} cm" for x in choix_num(r, b, [c - a, c + a, b + 1, b - 1])],
             x=f"Pythagore : côté² = hypoténuse² − {a}² = {c * c} − {a * a} = {b * b}, donc côté = √{b * b} = {b} cm.")


def affine(r):
    a, b, x = r.randint(-5, 6) or 2, r.randint(-9, 9), r.randint(-4, 6)
    v = a * x + b
    sb = f"+ {b}" if b >= 0 else f"− {-b}"
    return Q(f"f(x) = {a}x {sb}. Combien vaut f({x}) ?", rel(v) if v < 0 else str(v),
             [rel(y) if y < 0 else str(y) for y in choix_num(r, v, [a + x + b, a * x - b, -v, v + a])],
             x=f"On remplace x par {x} : {a} × ({x}) {sb} = {a * x} {sb} = {v}.")


def premier(r):
    premiers = [p for p in range(11, 100) if all(p % d for d in range(2, int(p ** 0.5) + 1))]
    composes = [n for n in range(21, 100, 2) if n not in premiers and n % 5]
    p = r.choice(premiers)
    autres = r.sample(composes, 3)
    return Q("Lequel de ces nombres est premier ?", str(p), [str(x) for x in autres],
             x=f"Un nombre premier n'a que deux diviseurs, 1 et lui-même : {p} est premier. Les autres se divisent : "
             + ", ".join(f"{c} = {_petit_div(c)} × {c // _petit_div(c)}" for c in autres) + ".")


def pgcd_q(r):
    g = r.randint(2, 12)
    a, b = g * r.randint(2, 9), g * r.randint(2, 9)
    while pgcd(a, b) != g or a == b:
        a, b = g * r.randint(2, 9), g * r.randint(2, 9)
    return Q(f"Quel est le plus grand diviseur commun de {a} et {b} ?", str(g),
             [str(x) for x in choix_num(r, g, [g * 2, a * b // g, 1, a - b if a > b else b - a, g // 2 if g > 3 else g + 3])],
             x=f"{a} = {g} × {a // g} et {b} = {g} × {b // g} ; {a // g} et {b // g} n'ont plus de diviseur commun à part 1, donc le plus grand diviseur commun est {g}.")


def moyenne(r):
    vals = [r.randint(5, 18) for _ in range(r.choice([3, 4, 5]))]
    while sum(vals) % len(vals):
        vals[-1] += 1
    m = sum(vals) // len(vals)
    return Q(f"Quelle est la moyenne de ces notes : {', '.join(map(str, vals))} ?", str(m),
             [str(x) for x in choix_num(r, m, [m + 1, m - 1, sum(vals), sorted(vals)[len(vals) // 2] if sorted(vals)[len(vals) // 2] != m else m + 2])],
             x=f"Moyenne = somme ÷ nombre de notes : ({' + '.join(map(str, vals))}) ÷ {len(vals)} = {sum(vals)} ÷ {len(vals)} = {m}.")


def evolution(r):
    p = r.choice([10, 20, 25, 50, 5, 30])
    base = r.choice([40, 60, 80, 100, 120, 200, 300, 500])
    hausse = r.random() < 0.5
    v = base + base * p // 100 if hausse else base - base * p // 100
    mot = "augmente" if hausse else "baisse"
    return Q(f"Un prix de {base} € {mot} de {p} %. Quel est le nouveau prix ?", f"{nb(v)} €",
             [f"{nb(x)} €" for x in choix_num(r, v, [base + p if hausse else base - p, base * p // 100, 2 * base - v, v + 10])],
             x=f"{p} % de {base} € = {base} × {p} ÷ 100 = {nb(base * p // 100)} € ; {base} {'+' if hausse else '−'} {nb(base * p // 100)} = {nb(v)} €.")


def proba(r):
    n = r.choice([6, 10, 12, 20, 8])
    k = r.randint(1, n - 1)
    couleur = r.choice(["rouges", "bleues", "vertes"])
    return Q(f"Un sac contient {n} boules dont {k} {couleur}. Quelle est la probabilité de tirer une boule {couleur[:-1]} ?",
             fr(Fraction(k, n)), [fr(x) for x in choix_num(r, Fraction(k, n), [Fraction(n - k, n), Fraction(1, k) if k > 1 else Fraction(1, n + 1), Fraction(k, n - k) if n - k != k else Fraction(k + 1, n), Fraction(k, n + 1)])],
             x=f"Probabilité = cas favorables ÷ cas possibles = {k}/{n}" + (f", qui se simplifie en {fr(Fraction(k, n))}." if Fraction(k, n).denominator != n else "."))


def litterale(r):
    a, b, x = r.randint(2, 9), r.randint(1, 15), r.randint(2, 9)
    v = a * x + b
    return Q(f"Combien vaut {a}x + {b} pour x = {x} ?", str(v), [str(y) for y in choix_num(r, v, [a + x + b, a * (x + b), v + a, 10 * a + x + b])],
             x=f"{a}x veut dire {a} × x : {a} × {x} + {b} = {a * x} + {b} = {v}.")


def volume_pave(r):
    a, b, c = r.randint(2, 10), r.randint(2, 8), r.randint(2, 6)
    v = a * b * c
    return Q(f"Quel est le volume d'un pavé droit de {a} cm × {b} cm × {c} cm ?", f"{v} cm³",
             [f"{x} cm³" for x in choix_num(r, v, [a + b + c, 2 * (a * b + b * c + a * c), a * b, v + a])],
             x=f"Volume d'un pavé = longueur × largeur × hauteur = {a} × {b} × {c} = {v} cm³.")


def aire_triangle(r):
    b, h = r.randrange(4, 20, 2), r.randint(3, 12)
    a = b * h // 2
    return Q(f"Quelle est l'aire d'un triangle de base {b} cm et de hauteur {h} cm ?", f"{a} cm²",
             [f"{x} cm²" for x in choix_num(r, a, [b * h, b + h, a + h, 2 * (b + h)])],
             x=f"Aire d'un triangle = base × hauteur ÷ 2 = {b} × {h} ÷ 2 = {a} cm² (sans le ÷ 2, on a l'aire du rectangle).")


def angles_triangle(r):
    a, b = r.randint(20, 90), r.randint(20, 70)
    c = 180 - a - b
    return Q(f"Dans un triangle, deux angles mesurent {a}° et {b}°. Combien mesure le troisième ?", f"{c}°",
             [f"{x}°" for x in choix_num(r, c, [360 - a - b, 90 - b if 90 - b > 0 else c + 20, c + 10, a + b])],
             x=f"La somme des angles d'un triangle vaut 180° : 180 − {a} − {b} = {c}°.")


def multiple(r):
    d = r.choice([2, 3, 5, 9, 10])
    bon = d * r.randint(12, 111)
    autres = set()
    while len(autres) < 3:
        x = r.randint(25, 999)
        if x % d:
            autres.add(x)
    regle = {2: "il est pair (chiffre des unités 0, 2, 4, 6 ou 8)", 5: "il se termine par 0 ou 5", 10: "il se termine par 0",
             3: f"la somme de ses chiffres ({'+'.join(str(bon))} = {sum(map(int, str(bon)))}) est divisible par 3",
             9: f"la somme de ses chiffres ({'+'.join(str(bon))} = {sum(map(int, str(bon)))}) est divisible par 9"}[d]
    return Q(f"Lequel de ces nombres est divisible par {d} ?", str(bon), [str(x) for x in autres],
             x=f"{bon} est divisible par {d} car {regle} : {bon} = {d} × {bon // d}.")


def arrondi(r):
    v = Fraction(r.randint(1001, 99999), 1000)
    rang = r.choice([("à l'unité", 0), ("au dixième", 1), ("au centième", 2)])
    k = 10 ** rang[1]
    bon = Fraction(math.floor(v * k + Fraction(1, 2)), k)
    tronc = Fraction(math.floor(v * k), k)
    autres = [tronc if tronc != bon else tronc + Fraction(1, k), bon + Fraction(1, k), bon - Fraction(1, k), Fraction(math.floor(v * k * 10 + Fraction(1, 2)), k * 10)]
    suivant = ["dixièmes", "centièmes", "millièmes"][rang[1]]
    return Q(f"Arrondis {nb(v)} {rang[0]}.", nb(bon), [nb(x) for x in choix_num(r, bon, autres)],
             x=f"On regarde le chiffre des {suivant} : 5 ou plus, on arrondit au-dessus, moins de 5, on garde. {nb(v)} s'arrondit à {nb(bon)}.")


def _x_produit(a, b):
    """Explication d'un produit : décomposition du plus grand facteur (dizaines + unités)."""
    if b > a:
        a, b = b, a
    if a < 10:
        return f"Table de {b} : {a} × {b} = {a * b}."
    d, u = a - a % 10, a % 10
    if u == 0:
        return f"{a} × {b} = {d // 10} × {b} dizaines = {nb(a * b)}."
    return f"On décompose {a} = {d} + {u} : {d} × {b} = {nb(d * b)} et {u} × {b} = {u * b}, puis {nb(d * b)} + {u * b} = {nb(a * b)}."


def _x_fraction(a, b, op, v):
    if op == "×":
        brut = f"{a.numerator * b.numerator}/{a.denominator * b.denominator}"
        return (f"On multiplie les numérateurs entre eux et les dénominateurs entre eux : {fr(a)} × {fr(b)} = {brut}"
                + (f" = {fr(v)}." if brut != fr(v) else "."))
    m = a.denominator * b.denominator // math.gcd(a.denominator, b.denominator)
    na, nb_ = a.numerator * (m // a.denominator), b.numerator * (m // b.denominator)
    s = "+" if op == "+" else "−"
    brut = na + nb_ if op == "+" else na - nb_
    return (f"On met au même dénominateur ({m}) : {na}/{m} {s} {nb_}/{m} = {rel(brut) if brut < 0 else brut}/{m}"
            + (f" = {fr(v)}." if Fraction(brut, m).denominator != m or Fraction(brut, m).numerator != brut else ".")
            + " On n'ajoute jamais les dénominateurs.")


def _petit_div(n):
    return next(d for d in range(2, n) if n % d == 0)


# ------------------------------------------------------------------ questions de cours (fixes)

# ------------------------------------------------------------------ 2nde (programme de la rentrée 2026)


def moins(x) -> str:
    """Un nombre avec le vrai signe moins : −3, 1/2, 2,5."""
    return fr(x) if Fraction(x).denominator != 1 else nb(x)


def _par(x) -> str:
    """Le même, entre parenthèses s'il est négatif (dans un calcul)."""
    return f"({moins(x)})" if x < 0 else moins(x)


def _terme(b) -> str:
    return f"+ {moins(b)}" if b >= 0 else f"− {moins(-b)}"


def _choix(r, bon, candidats, ecrire=moins, n=3):
    return [ecrire(x) for x in choix_num(r, bon, candidats, n)]


def intervalle(r):
    a = r.randint(-8, 5)
    b = a + r.randint(2, 9)
    g, d = r.random() < 0.5, r.random() < 0.5
    ecrit = {(x, y): f"{'[' if x else ']'}{moins(a)} ; {moins(b)}{']' if y else '['}" for x in (True, False) for y in (True, False)}
    bon = ecrit.pop((g, d))
    return Q(f"Quel intervalle correspond à {moins(a)} {'≤' if g else '<'} x {'≤' if d else '<'} {moins(b)} ?", bon, list(ecrit.values()),
             x=f"Le crochet est tourné vers l'intérieur quand la borne est comprise (≤), vers l'extérieur quand elle est exclue (<) : {bon}.")


def valeur_absolue(r):
    a, b = r.randint(-9, 9), r.randint(1, 15)
    if a == b:
        return None
    v = abs(a - b)
    return Q(f"Combien vaut |{moins(a)} − {b}| ?", moins(v), _choix(r, v, [-v, abs(a + b), v + 1, v + 2]),
             x=f"{moins(a)} − {b} = {moins(a - b)}. La valeur absolue est la distance à zéro, jamais négative : {v}.")


def racine_simplifier(r):
    k, m = r.randint(2, 7), r.choice([2, 3, 5, 6, 7])
    n = k * k * m
    return Q(f"Écris √{n} sous la forme a√b, avec b le plus petit possible.", f"{k}√{m}", [f"{m}√{k}" if k != m else f"{k + 1}√{m}", f"{k * k}√{m}", f"{k * k * m}√{m}"],
             x=f"{n} = {k * k} × {m}, et √({k * k} × {m}) = √{k * k} × √{m} = {k}√{m}.")


def puissances_regles(r):
    a, m, n = r.choice([2, 3, 5, 7, 10]), r.randint(3, 9), r.randint(2, 6)
    forme = r.randrange(3)
    if m == n or m + n == m * n:
        return None
    ecrire = lambda e: f"{a}^{e}" if e >= 0 else f"{a}^({moins(e)})"  # noqa: E731
    if forme == 0:
        bon, faux, t, x = m + n, [m * n, m - n, m + n + 1], f"{a}^{m} × {a}^{n}", f"on additionne les exposants : {m} + {n} = {m + n}"
    elif forme == 1:
        bon, faux, t, x = m - n, [m + n, m * n, n - m], f"{a}^{m} ÷ {a}^{n}", f"on soustrait les exposants : {m} − {n} = {moins(m - n)}"
    else:
        bon, faux, t, x = m * n, [m + n, m - n, m * n + 1], f"({a}^{m})^{n}", f"on multiplie les exposants : {m} × {n} = {m * n}"
    return Q(f"Écris {t} sous la forme d'une seule puissance de {a}.", ecrire(bon), [ecrire(e) for e in faux],
             x=f"Même nombre {a} : {x}. Donc {t} = {ecrire(bon)}.")


def factoriser(r):
    a = r.choice([3, 4, 5, 6, 7, 8, 9, 10])
    forme = r.randrange(3)
    if forme == 0:
        return Q(f"Factorise x² − {a * a}.", f"(x − {a})(x + {a})", [f"(x − {a})²", f"(x + {a})²", f"x(x − {a * a})"],
                 x=f"a² − b² = (a − b)(a + b), avec {a * a} = {a}² : x² − {a * a} = (x − {a})(x + {a}).")
    s, autre = ("+", "−") if forme == 1 else ("−", "+")
    return Q(f"Factorise x² {s} {2 * a}x + {a * a}.", f"(x {s} {a})²", [f"(x {autre} {a})²", f"(x − {a})(x + {a})", f"(x {s} {2 * a})²"],
             x=f"{a * a} = {a}² et {2 * a}x = 2 × x × {a} : c'est l'identité (a {s} b)² = a² {s} 2ab + b², donc (x {s} {a})².")


def produit_nul(r):
    a, b = r.sample([x for x in range(-9, 10) if x], 2)
    if a == -b:
        return None
    paire = lambda u, v: f"{moins(min(u, v))} et {moins(max(u, v))}"  # noqa: E731
    return Q(f"Quelles sont les solutions de (x {_terme(-a)})(x {_terme(-b)}) = 0 ?", paire(a, b), [paire(-a, -b), paire(a, -b), paire(-a, b)],
             x=f"Un produit est nul quand l'un des facteurs est nul : x {_terme(-a)} = 0 donne x = {moins(a)}, et x {_terme(-b)} = 0 donne x = {moins(b)}.")


def carre_egal(r):
    a = r.randint(2, 15)
    forme = r.random()
    if forme < 0.75:
        return Q(f"Quelles sont les solutions de x² = {a * a} ?", f"−{a} et {a}", [f"{a} seulement", f"−{a * a} et {a * a}", "aucune solution"],
                 x=f"{a}² = {a * a} et (−{a})² = {a * a} aussi : deux solutions, −{a} et {a}.")
    return Q(f"Combien de solutions réelles a l'équation x² = −{a * a} ?", "0", ["1", "2", str(a)],
             x=f"Un carré n'est jamais négatif : x² = −{a * a} n'a pas de solution réelle.")


def inequation(r):
    a = r.choice([-6, -5, -4, -3, -2, 2, 3, 4, 5, 6])
    x, b = r.randint(-6, 8), r.randint(1, 12)
    c = a * x + b
    if x == 0:
        return None
    sens = r.choice(["<", ">"])
    inverse = {"<": ">", ">": "<"}
    fin = sens if a > 0 else inverse[sens]
    regle = "le sens ne change pas" if a > 0 else "on divise par un négatif, donc le sens change"
    return Q(f"Résous {moins(a)}x + {b} {sens} {moins(c)}.", f"x {fin} {moins(x)}",
             [f"x {inverse[fin]} {moins(x)}", f"x {fin} {moins(-x)}", f"x {inverse[fin]} {moins(-x)}"],
             x=f"On enlève {b} : {moins(a)}x {sens} {moins(c - b)}, puis on divise par {moins(a)} ({regle}) : x {fin} {moins(x)}.")


def _point(r, k=7):
    return r.randint(-k, k), r.randint(-k, k)


def _couple(p) -> str:
    return f"({moins(p[0])} ; {moins(p[1])})"


def _couples(bon, candidats):
    vus = []
    for c in candidats:
        if c != bon and c not in vus:
            vus.append(c)
    return [_couple(c) for c in vus[:3]]


def vecteur(r):
    a, b = _point(r), _point(r)
    v = (b[0] - a[0], b[1] - a[1])
    faux = _couples(v, [(-v[0], -v[1]), (a[0] + b[0], a[1] + b[1]), (v[1], v[0]), (v[0], -v[1])])
    if a == b or len(faux) < 3:
        return None
    return Q(f"A{_couple(a)} et B{_couple(b)}. Quelles sont les coordonnées du vecteur AB ?", _couple(v), faux,
             x=f"Arrivée moins départ : {moins(b[0])} − {_par(a[0])} = {moins(v[0])} et {moins(b[1])} − {_par(a[1])} = {moins(v[1])}.")


def milieu(r):
    a, m = _point(r, 6), _point(r, 6)
    b = (2 * m[0] - a[0], 2 * m[1] - a[1])
    faux = _couples(m, [(a[0] + b[0], a[1] + b[1]), (b[0] - a[0], b[1] - a[1]), (m[0], -m[1]), (m[1], m[0]), (m[0] + 1, m[1])])
    if a == b or len(faux) < 3:
        return None
    return Q(f"A{_couple(a)} et B{_couple(b)}. Quelles sont les coordonnées du milieu de [AB] ?", _couple(m), faux,
             x=f"On fait la moyenne des coordonnées : ({moins(a[0])} + {_par(b[0])}) ÷ 2 = {moins(m[0])} et ({moins(a[1])} + {_par(b[1])}) ÷ 2 = {moins(m[1])}.")


def distance(r):
    p, q, d = r.choice([(3, 4, 5), (4, 3, 5), (6, 8, 10), (8, 6, 10), (5, 12, 13), (12, 5, 13)])
    a = _point(r, 5)
    sx, sy = r.choice([1, -1]), r.choice([1, -1])
    b = (a[0] + sx * p, a[1] + sy * q)
    return Q(f"Dans un repère orthonormé, A{_couple(a)} et B{_couple(b)}. Combien vaut AB ?", str(d), _choix(r, d, [p + q, d * d, d + 1, abs(p - q)]),
             x=f"AB = √((xB − xA)² + (yB − yA)²) = √({p * p} + {q * q}) = √{d * d} = {d} (c'est Pythagore).")


def pente(r):
    a, dx, m = _point(r, 5), r.randint(1, 5), r.choice([-4, -3, -2, -1, 1, 2, 3, 4])
    b = (a[0] + dx, a[1] + m * dx)
    return Q(f"Quel est le coefficient directeur de la droite passant par A{_couple(a)} et B{_couple(b)} ?", moins(m),
             _choix(r, m, [-m, Fraction(1, m), m * dx, m + 1] if m > 0 else [-m, Fraction(1, m), m - 1, m + 5]),
             x=f"m = (yB − yA) ÷ (xB − xA) = {moins(m * dx)} ÷ {dx} = {moins(m)}.")


def determinant(r):
    u, v = _point(r, 6), _point(r, 6)
    d = u[0] * v[1] - u[1] * v[0]
    if 0 in u + v:
        return None
    return Q(f"Quel est le déterminant des vecteurs u{_couple(u)} et v{_couple(v)} ?", moins(d),
             _choix(r, d, [u[0] * v[1] + u[1] * v[0], -d, u[0] * v[0] + u[1] * v[1], u[0] * v[0] - u[1] * v[1]]),
             x=f"xy′ − yx′ = {moins(u[0])} × {_par(v[1])} − {_par(u[1])} × {_par(v[0])} = {moins(u[0] * v[1])} − {_par(u[1] * v[0])} = {moins(d)}"
             + (" : les vecteurs sont colinéaires." if d == 0 else " : non nul, donc ils ne sont pas colinéaires."))


def systeme(r):
    x, y = r.randint(-5, 9), r.randint(-5, 9)
    if x == y or x == -y or not x * y:
        return None
    s, d = x + y, x - y
    faux = _couples((x, y), [(y, x), (s, d), (-x, y), (x, -y)])
    return Q(f"Quel couple (x ; y) vérifie x + y = {moins(s)} et x − y = {moins(d)} ?", _couple((x, y)), faux,
             x=f"On additionne les deux équations : 2x = {moins(s + d)}, donc x = {moins(x)} ; puis y = {moins(s)} − {_par(x)} = {moins(y)}.")


def coefficient(r):
    p, hausse = r.choice([2, 5, 8, 10, 12, 15, 20, 25, 30, 40, 60]), r.random() < 0.5
    s = 1 if hausse else -1
    c = 1 + s * Fraction(p, 100)
    return Q(f"Par combien multiplie-t-on un prix qui {'augmente' if hausse else 'baisse'} de {p} % ?", nb(c),
             _choix(r, c, [1 - s * Fraction(p, 100), Fraction(p, 100), 1 + Fraction(p, 10), 1 + s * Fraction(p, 1000)], nb),
             x=f"{'Augmenter' if hausse else 'Baisser'} de {p} %, c'est multiplier par 1 {'+' if hausse else '−'} {p} ÷ 100 = {nb(c)}.")


def evolutions(r):
    p, q = r.choice([10, 20, 30, 40, 50]), r.choice([10, 20, 30, 40, 50])
    c = (1 + Fraction(p, 100)) * (1 - Fraction(q, 100))
    t = (c - 1) * 100
    ecrire = lambda v: "retour au prix de départ" if v == 0 else f"{'hausse' if v > 0 else 'baisse'} de {nb(abs(v))} %"  # noqa: E731
    faux = list(dict.fromkeys(ecrire(v) for v in (Fraction(p - q), -t, Fraction(p + q), t - 5, t - 10) if v != t))[:3]
    return Q(f"Un prix augmente de {p} %, puis baisse de {q} %. Quelle est l'évolution totale ?", ecrire(t), faux,
             x=f"On multiplie les coefficients : {nb(1 + Fraction(p, 100))} × {nb(1 - Fraction(q, 100))} = {nb(c)}, soit une {ecrire(t)}. Les pourcentages ne s'ajoutent pas."
             if t else "Les coefficients se compensent.")


def fonctions_reference(r):
    forme, x = r.randrange(3), r.choice([-5, -4, -3, -2, 2, 3, 4, 5])
    if forme == 0:
        v = Fraction(x * x)
        return Q(f"f est la fonction carré. Combien vaut f({moins(x)}) ?", moins(v), _choix(r, v, [2 * abs(x), -v, v + abs(x), abs(x) ** 3]) if v != 4 else ["−4", "2", "8"],
                 x=f"f(x) = x² : {_par(x)} × {_par(x)} = {moins(v)}. Un carré est toujours positif ou nul.")
    if forme == 1:
        v = Fraction(x ** 3)
        return Q(f"f est la fonction cube. Combien vaut f({moins(x)}) ?", moins(v), [moins(y) for y in dict.fromkeys((-v, Fraction(3 * x), Fraction(x * x)))],
                 x=f"f(x) = x³ : {_par(x)} × {_par(x)} × {_par(x)} = {moins(v)}. Le cube garde le signe du nombre.")
    v = Fraction(1, x)
    return Q(f"f est la fonction inverse. Combien vaut f({moins(x)}) ?", moins(v), [moins(-v), moins(-x), moins(x)],
             x=f"f(x) = 1/x, donc f({moins(x)}) = {moins(v)} : l'inverse garde le signe, ce n'est pas l'opposé.")


def union(r):
    a, b = r.randint(2, 6), r.randint(2, 6)
    i = r.randint(1, min(a, b) - 1)
    u = a + b - i
    if u >= 10:
        return None
    return Q(f"P(A) = {nb(Fraction(a, 10))}, P(B) = {nb(Fraction(b, 10))} et P(A∩B) = {nb(Fraction(i, 10))}. Combien vaut P(A∪B) ?", nb(Fraction(u, 10)),
             _choix(r, Fraction(u, 10), [Fraction(a + b, 10), Fraction(a * b, 100), Fraction(a + b + i, 10), Fraction(10 - u, 10)], nb),
             x=f"P(A∪B) = P(A) + P(B) − P(A∩B) = {nb(Fraction(a, 10))} + {nb(Fraction(b, 10))} − {nb(Fraction(i, 10))} = {nb(Fraction(u, 10))} : on retire la partie comptée deux fois.")


def proportion_de_proportion(r):
    p, q = r.choice([20, 30, 40, 50, 60, 80]), r.choice([10, 20, 25, 30, 50])
    v = Fraction(p * q, 100)
    return Q(f"{p} % des élèves font du sport, et {q} % d'entre eux font du judo. Quel pourcentage des élèves font du judo ?", f"{nb(v)} %",
             _choix(r, v, [p + q, abs(p - q) or 5, v * 10 if v < 10 else v / 10, Fraction(p + q, 2)], lambda y: f"{nb(y)} %"),
             x=f"On multiplie les proportions : {nb(Fraction(p, 100))} × {nb(Fraction(q, 100))} = {nb(v / 100)}, soit {nb(v)} %.")


# ------------------------------------------------------------------ cours (une ligne par question)
COURS = {
    "cm1": [
        ("Combien y a-t-il de minutes dans une heure ?", "60", ["100", "30", "24"]),
        ("Combien de côtés a un pentagone ?", "5", ["6", "4", "8"]),
        ("Combien de côtés a un hexagone ?", "6", ["5", "8", "7"]),
        ("Un angle droit mesure…", "90°", ["180°", "45°", "100°"]),
        ("Combien de sommets a un triangle ?", "3", ["4", "2", "6"]),
        ("Un quadrilatère qui a 4 angles droits et 4 côtés égaux est…", "un carré", ["un losange quelconque", "un trapèze", "un triangle"]),
        ("Comment s'écrit « deux mille quarante-cinq » en chiffres ?", "2 045", ["2 450", "245", "20 045"]),
        ("Combien de jours a une année non bissextile ?", "365", ["366", "360", "352"]),
        ("Combien de mois ont 31 jours ?", "7", ["6", "5", "8"]),
        ("Combien de centimes y a-t-il dans 1 € ?", "100", ["10", "1 000", "50"]),
        ("Quelle fraction est égale à un demi ?", "2/4", ["1/4", "2/3", "1/3"]),
        ("Le cercle est l'ensemble des points situés à la même distance…", "du centre", ["du diamètre", "d'une droite", "du rayon"]),
        ("Le diamètre d'un cercle mesure 10 cm. Combien mesure son rayon ?", "5 cm", ["20 cm", "10 cm", "2,5 cm"]),
        ("Deux droites qui se coupent en formant un angle droit sont…", "perpendiculaires", ["parallèles", "sécantes sans angle droit", "confondues"]),
        ("Deux droites qui ne se coupent jamais sont…", "parallèles", ["perpendiculaires", "sécantes", "obliques"]),
        ("Combien font 0,5 + 0,5 ?", "1", ["0,10", "1,10", "0,55"]),
        ("Combien y a-t-il de dixièmes dans une unité ?", "10", ["100", "1", "1 000"]),
        ("Que vaut le nombre romain X ?", "10", ["5", "50", "100"]),
        ("Combien y a-t-il de secondes dans une minute ?", "60", ["100", "30", "3 600"]),
        ("Combien de faces a un cube ?", "6", ["8", "4", "12"]),
    ],
    "cm2": [
        ("Combien d'arêtes a un cube ?", "12", ["6", "8", "10"]),
        ("Combien de sommets a un cube ?", "8", ["6", "12", "4"]),
        ("Un angle aigu mesure…", "moins de 90°", ["exactement 90°", "plus de 90°", "180°"]),
        ("Un angle obtus mesure…", "entre 90° et 180°", ["moins de 90°", "exactement 90°", "plus de 180°"]),
        ("Que vaut le nombre romain L ?", "50", ["100", "500", "1 000"]),
        ("Que vaut le nombre romain C ?", "100", ["50", "500", "1 000"]),
        ("Quel nombre s'écrit 7/10 en écriture décimale ?", "0,7", ["7,10", "0,07", "7,0"]),
        ("Quel nombre s'écrit 23/100 en écriture décimale ?", "0,23", ["2,3", "23,100", "0,023"]),
        ("Combien y a-t-il de millimètres dans un mètre ?", "1 000", ["100", "10", "10 000"]),
        ("Quel solide a 6 faces rectangulaires ?", "Le pavé droit", ["La pyramide", "Le cylindre", "La sphère"]),
        ("Quel instrument sert à mesurer un angle ?", "Le rapporteur", ["Le compas", "L'équerre", "La règle graduée"]),
        ("Quel instrument sert à tracer un cercle ?", "Le compas", ["Le rapporteur", "L'équerre", "La règle"]),
        ("Un triangle qui a deux côtés égaux est…", "isocèle", ["équilatéral obligatoirement", "rectangle", "scalène"]),
        ("Un triangle qui a ses trois côtés égaux est…", "équilatéral", ["isocèle seulement", "rectangle", "quelconque"]),
        ("Combien y a-t-il de millièmes dans un centième ?", "10", ["100", "1", "1 000"]),
        ("Que vaut 1/4 en écriture décimale ?", "0,25", ["0,4", "1,4", "0,14"]),
        ("Que vaut 3/4 en écriture décimale ?", "0,75", ["0,34", "3,4", "0,7"]),
        ("Combien de minutes dans un quart d'heure ?", "15", ["25", "4", "45"]),
        ("Combien de minutes dans trois quarts d'heure ?", "45", ["30", "34", "75"]),
        ("Combien de grammes dans un demi-kilogramme ?", "500 g", ["50 g", "200 g", "5 000 g"]),
    ],
    "6e": [
        ("Comment s'appelle un nombre qui s'écrit sous la forme a/b ?", "Une fraction", ["Un décimal relatif", "Une puissance", "Une racine"]),
        ("Le périmètre d'un cercle de rayon r est…", "2 × π × r", ["π × r × r", "π × r", "2 × r"]),
        ("L'aire d'un disque de rayon r est…", "π × r²", ["2 × π × r", "π × 2r", "r²"]),
        ("Combien de degrés mesure un angle plat ?", "180°", ["90°", "360°", "100°"]),
        ("Une figure symétrique par rapport à une droite a…", "un axe de symétrie", ["un centre de gravité", "un sommet", "une diagonale"]),
        ("Combien d'axes de symétrie a un carré ?", "4", ["2", "1", "8"]),
        ("Combien d'axes de symétrie a un rectangle (non carré) ?", "2", ["4", "1", "0"]),
        ("Combien d'axes de symétrie a un triangle équilatéral ?", "3", ["1", "2", "6"]),
        ("La médiatrice d'un segment le coupe…", "en son milieu et perpendiculairement", ["en deux angles de 45°", "à une extrémité", "en trois parties égales"]),
        ("Combien vaut π arrondi au centième ?", "3,14", ["3,41", "3,12", "3,16"]),
        ("Un nombre divisible par 2 est…", "pair", ["impair", "premier", "décimal non entier"]),
        ("Un nombre est divisible par 3 si…", "la somme de ses chiffres est divisible par 3", ["il finit par 3", "il finit par 0 ou 3", "il est impair"]),
        ("Un nombre est divisible par 9 si…", "la somme de ses chiffres est divisible par 9", ["il finit par 9", "il est impair", "il finit par 0"]),
        ("Un nombre est divisible par 5 s'il se termine par…", "0 ou 5", ["5 seulement", "un chiffre pair", "1 ou 5"]),
        ("Combien de m² dans un hectare ?", "10 000 m²", ["100 m²", "1 000 m²", "100 000 m²"]),
        ("1 L est égal à…", "1 dm³", ["1 cm³", "1 m³", "10 dm³"]),
        ("Quelle est l'unité d'aire du système international ?", "Le mètre carré", ["Le mètre", "Le litre", "Le mètre cube"]),
        ("Comment s'appelle le point de rencontre des diagonales d'un rectangle ?", "Son centre", ["Son sommet", "Sa médiane", "Son axe"]),
        ("Quel quadrilatère a 4 côtés de même longueur ?", "Le losange", ["Le rectangle", "Le trapèze", "Le parallélogramme quelconque"]),
        ("La bissectrice d'un angle le partage en…", "deux angles égaux", ["trois angles égaux", "deux angles droits", "un angle plat"]),
    ],
    "5e": [
        ("La somme des angles d'un triangle vaut…", "180°", ["360°", "90°", "270°"]),
        ("Les diagonales d'un parallélogramme…", "se coupent en leur milieu", ["sont toujours égales", "sont toujours perpendiculaires", "ne se coupent pas"]),
        ("Deux nombres relatifs opposés ont une somme égale à…", "0", ["1", "le double", "−1"]),
        ("L'opposé de −7 est…", "+7", ["−7", "1/7", "0"]),
        ("Quel est le signe de (−3) + (−5) ?", "négatif", ["positif", "nul", "ça dépend"]),
        ("Un nombre premier a exactement…", "deux diviseurs", ["un diviseur", "trois diviseurs", "aucun diviseur"]),
        ("Le nombre 1 est-il premier ?", "Non", ["Oui", "Seulement en 6e", "Ça dépend"]),
        ("Le volume d'un prisme droit est…", "aire de la base × hauteur", ["périmètre × hauteur", "aire de la base + hauteur", "côté × côté"]),
        ("Le volume d'un cylindre de rayon r et hauteur h est…", "π × r² × h", ["2 × π × r × h", "π × r × h", "r² × h"]),
        ("Dans un triangle, la plus grande longueur est…", "inférieure à la somme des deux autres", ["égale à la somme des deux autres", "toujours le double d'un côté", "supérieure à la somme des deux autres"]),
        ("Deux angles alternes-internes formés par deux parallèles et une sécante sont…", "égaux", ["supplémentaires", "complémentaires", "droits"]),
        ("Deux angles complémentaires ont une somme de…", "90°", ["180°", "360°", "45°"]),
        ("Deux angles supplémentaires ont une somme de…", "180°", ["90°", "360°", "100°"]),
        ("Le symétrique d'un point par rapport à un point O est tel que O est…", "le milieu du segment", ["une extrémité", "sur la médiatrice seulement", "le sommet d'un angle droit"]),
        ("Quelle fréquence correspond à 15 élèves sur 60 ?", "25 %", ["15 %", "40 %", "4 %"]),
        ("Dans un repère, l'abscisse d'un point se lit sur l'axe…", "horizontal", ["vertical", "des ordonnées", "oblique"]),
        ("Un ratio 2 : 3 partage 50 bonbons en…", "20 et 30", ["25 et 25", "10 et 40", "2 et 3"]),
        ("2 × (x + 3) est…", "un produit", ["une somme", "une différence", "un quotient"]),
        ("Le point A(3 ; −2) a pour ordonnée…", "−2", ["3", "1", "−3"]),
        ("Que vaut 0,5 en fraction ?", "1/2", ["1/5", "5/100", "2/5"]),
    ],
    "4e": [
        ("Dans un triangle rectangle, l'hypoténuse est…", "le côté opposé à l'angle droit", ["le plus petit côté", "un côté de l'angle droit", "la hauteur"]),
        ("Le théorème de Pythagore dit que, dans un triangle rectangle…", "le carré de l'hypoténuse est égal à la somme des carrés des deux autres côtés", ["l'hypoténuse est la somme des deux autres côtés", "les trois angles sont égaux", "l'aire est la moitié du périmètre"]),
        ("Un triangle de côtés 6, 8 et 10 est-il rectangle ?", "Oui", ["Non", "Seulement s'il est isocèle", "On ne peut pas savoir"]),
        ("Un triangle de côtés 4, 5 et 6 est-il rectangle ?", "Non", ["Oui", "Seulement s'il est isocèle", "Oui, en 5"]),
        ("Le produit de deux nombres négatifs est…", "positif", ["négatif", "nul", "ça dépend"]),
        ("a^m × a^n = …", "a^(m+n)", ["a^(m×n)", "a^(m−n)", "2a^(m+n)"]),
        ("Que vaut 10^0 ?", "1", ["0", "10", "−10"]),
        ("Que vaut 5^0 ?", "1", ["0", "5", "−5"]),
        ("Le cosinus d'un angle aigu d'un triangle rectangle est…", "côté adjacent ÷ hypoténuse", ["côté opposé ÷ hypoténuse", "côté opposé ÷ côté adjacent", "hypoténuse ÷ côté adjacent"]),
        ("Le volume d'une pyramide est…", "aire de la base × hauteur ÷ 3", ["aire de la base × hauteur", "aire de la base × hauteur ÷ 2", "base + hauteur"]),
        ("Le volume d'un cône de révolution est…", "π × r² × h ÷ 3", ["π × r² × h", "2 × π × r × h", "π × r × h ÷ 2"]),
        ("Diviser par une fraction revient à…", "multiplier par son inverse", ["multiplier par son opposé", "diviser par son inverse", "ajouter son inverse"]),
        ("L'inverse de 2/5 est…", "5/2", ["−2/5", "2/5", "1/5"]),
        ("Si un tableau est de proportionnalité, on passe d'une ligne à l'autre en…", "multipliant par un même nombre", ["ajoutant un même nombre", "élevant au carré", "soustrayant un même nombre"]),
        ("La médiane d'une série ordonnée de 7 valeurs est…", "la 4e valeur", ["la moyenne", "la 7e valeur", "la plus fréquente"]),
        ("Factoriser 3x + 3y donne…", "3(x + y)", ["3xy", "x(3 + y)", "6xy"]),
        ("Le cercle circonscrit à un triangle rectangle a pour diamètre…", "l'hypoténuse", ["un côté de l'angle droit", "la hauteur", "la médiane"]),
        ("Une translation déplace une figure…", "sans la tourner ni la retourner", ["en la retournant", "en l'agrandissant", "en la tournant d'un quart de tour"]),
        ("Que vaut 2^(−1) ?", "1/2", ["−2", "−1/2", "2"]),
        ("Quelle vitesse correspond à 150 km parcourus en 2 h ?", "75 km/h", ["300 km/h", "150 km/h", "152 km/h"]),
    ],
    "3e": [
        ("Le théorème de Thalès s'applique avec…", "deux droites parallèles coupées par deux sécantes", ["un triangle rectangle seulement", "deux droites perpendiculaires", "un cercle"]),
        ("sin(30°) vaut…", "0,5", ["√3/2", "1", "0"]),
        ("cos(60°) vaut…", "0,5", ["√3/2", "1", "0"]),
        ("tan(45°) vaut…", "1", ["0,5", "0", "√2"]),
        ("Le sinus d'un angle aigu d'un triangle rectangle est…", "côté opposé ÷ hypoténuse", ["côté adjacent ÷ hypoténuse", "côté opposé ÷ côté adjacent", "hypoténuse ÷ côté opposé"]),
        ("La tangente d'un angle aigu d'un triangle rectangle est…", "côté opposé ÷ côté adjacent", ["côté adjacent ÷ côté opposé", "côté opposé ÷ hypoténuse", "côté adjacent ÷ hypoténuse"]),
        ("(a + b)² = …", "a² + 2ab + b²", ["a² + b²", "a² + ab + b²", "2a + 2b"]),
        ("(a − b)² = …", "a² − 2ab + b²", ["a² − b²", "a² + 2ab − b²", "a² − ab + b²"]),
        ("(a + b)(a − b) = …", "a² − b²", ["a² + b²", "a² − 2ab + b²", "2a − 2b"]),
        ("Une fonction linéaire s'écrit…", "f(x) = ax", ["f(x) = ax + b avec b ≠ 0", "f(x) = x²", "f(x) = a/x"]),
        ("La représentation graphique d'une fonction affine est…", "une droite", ["une parabole", "un cercle", "une courbe en U"]),
        ("Dans f(x) = 3x − 2, le coefficient directeur est…", "3", ["−2", "1", "x"]),
        ("Dans f(x) = 3x − 2, l'ordonnée à l'origine est…", "−2", ["3", "0", "2"]),
        ("Un produit de facteurs est nul si…", "l'un au moins des facteurs est nul", ["tous les facteurs sont positifs", "les facteurs sont opposés", "jamais"]),
        ("Les solutions de x² = 16 sont…", "4 et −4", ["4 seulement", "8 et −8", "16 et −16"]),
        ("Le volume d'une boule de rayon r est…", "4/3 × π × r³", ["4 × π × r²", "π × r² × h", "2 × π × r"]),
        ("L'aire d'une sphère de rayon r est…", "4 × π × r²", ["4/3 × π × r³", "π × r²", "2 × π × r"]),
        ("Un agrandissement de rapport 3 multiplie les aires par…", "9", ["3", "6", "27"]),
        ("Un agrandissement de rapport 2 multiplie les volumes par…", "8", ["2", "4", "6"]),
        ("Que vaut √2 arrondi au centième ?", "1,41", ["1,42", "1,73", "1,12"]),
        ("Deux nombres sont premiers entre eux si leur seul diviseur commun est…", "1", ["0", "2", "eux-mêmes"]),
        ("Combien vaut 2^10 ?", "1 024", ["1 000", "20", "512"]),
    ],
    "2nde": [
        ("Quel ensemble contient les nombres entiers relatifs ?", "ℤ", ["ℕ", "ℚ", "𝔻"]),
        ("Lequel de ces nombres est irrationnel ?", "√2", ["1/3", "0,25", "√9"]),
        ("Le nombre 1/3 est…", "rationnel mais pas décimal", ["décimal", "irrationnel", "entier"]),
        ("Que vaut [0 ; 5] ∩ [3 ; 8] ?", "[3 ; 5]", ["[0 ; 8]", "[3 ; 8]", "[0 ; 3]"]),
        ("Que vaut [0 ; 5] ∪ [3 ; 8] ?", "[0 ; 8]", ["[3 ; 5]", "[0 ; 3]", "[5 ; 8]"]),
        ("√(a × b) est égal à… (a et b positifs)", "√a × √b", ["√a + √b", "a × √b", "√a − √b"]),
        ("Combien vaut √(9 + 16) ?", "5", ["7", "25", "12"]),
        ("La courbe de la fonction carré est…", "une parabole", ["une droite", "une hyperbole", "un cercle"]),
        ("La courbe de la fonction inverse est…", "une hyperbole", ["une parabole", "une droite", "un segment"]),
        ("La fonction carré est décroissante sur…", "]−∞ ; 0]", ["[0 ; +∞[", "ℝ tout entier", "[−1 ; 1]"]),
        ("La fonction cube est…", "croissante sur ℝ", ["décroissante sur ℝ", "croissante puis décroissante", "constante"]),
        ("La fonction racine carrée est définie sur…", "[0 ; +∞[", ["ℝ", "]−∞ ; 0]", "]−∞ ; 0[ ∪ ]0 ; +∞["]),
        ("La fonction inverse n'est pas définie en…", "0", ["1", "−1", "2"]),
        ("Une fonction affine f(x) = ax + b est décroissante quand…", "a < 0", ["b < 0", "a > 0", "b = 0"]),
        ("Résoudre graphiquement f(x) = 3, c'est chercher…", "les abscisses des points de la courbe d'ordonnée 3", ["l'ordonnée du point d'abscisse 3", "le maximum de f", "le nombre f(3)"]),
        ("Le maximum d'une fonction se lit…", "sur l'axe des ordonnées", ["sur l'axe des abscisses", "à l'origine", "sur la légende"]),
        ("La relation de Chasles dit que AB + BC = … (vecteurs)", "le vecteur AC", ["le vecteur CA", "le vecteur BA", "le vecteur nul"]),
        ("Deux vecteurs sont colinéaires quand…", "leurs coordonnées sont proportionnelles", ["ils ont la même norme", "ils sont perpendiculaires", "leur somme est nulle seulement"]),
        ("ABCD est un parallélogramme quand…", "les vecteurs AB et DC sont égaux", ["les vecteurs AB et CD sont égaux", "AB = BC", "les vecteurs AC et BD sont égaux"]),
        ("Deux droites non verticales sont parallèles quand…", "elles ont le même coefficient directeur", ["elles ont la même ordonnée à l'origine", "leurs coefficients sont opposés", "elles passent par l'origine"]),
        ("L'équation x = 4 est celle d'une droite…", "verticale", ["horizontale", "de pente 4", "qui passe par l'origine"]),
        ("Le projeté orthogonal d'un point sur une droite est…", "le point de la droite le plus proche", ["le milieu de la droite", "le symétrique du point", "le point le plus éloigné"]),
        ("cos² x + sin² x = …", "1", ["0", "2", "cos 2x"]),
        ("L'écart interquartile est égal à…", "Q3 − Q1", ["Q1 + Q3", "le maximum − le minimum", "la médiane ÷ 2"]),
        ("Quelle part des valeurs est inférieure ou égale au 3e quartile ?", "au moins 75 %", ["au moins 25 %", "exactement 33 %", "au moins 90 %"]),
        ("Que mesure l'écart-type d'une série ?", "la dispersion autour de la moyenne", ["la valeur centrale", "l'effectif total", "la valeur la plus fréquente"]),
        ("Si deux événements sont incompatibles, P(A∪B) = …", "P(A) + P(B)", ["P(A) × P(B)", "0", "P(A) − P(B)"]),
        ("La probabilité du contraire de A est…", "1 − P(A)", ["P(A) − 1", "1 ÷ P(A)", "−P(A)"]),
        ("Quand on lance un dé un très grand nombre de fois, la fréquence du 6 s'approche de…", "1/6", ["1/2", "6", "0"]),
        ("Quelle est la contraposée de « Si A, alors B » ?", "Si non B, alors non A", ["Si B, alors A", "Si non A, alors non B", "A et non B"]),
    ],
}

EXPLICATIONS_COURS = {
    'Combien y a-t-il de minutes dans une heure ?':
        'Une heure compte 60 minutes, et une minute 60 secondes : le temps ne se compte pas par 100.',
    'Combien de côtés a un pentagone ?':
        '« Penta » veut dire cinq : un pentagone a 5 côtés (comme le bâtiment du même nom).',
    'Combien de côtés a un hexagone ?':
        "« Hexa » veut dire six : un hexagone a 6 côtés, comme une alvéole d'abeille.",
    'Un angle droit mesure…':
        "Un angle droit mesure 90°, c'est le coin d'une feuille ; on le vérifie avec l'équerre.",
    'Combien de sommets a un triangle ?':
        'Un triangle a 3 côtés et donc 3 sommets (« tri » veut dire trois).',
    'Un quadrilatère qui a 4 angles droits et 4 côtés égaux est…':
        "4 angles droits font un rectangle ; avec en plus 4 côtés égaux, c'est un carré.",
    "Comment s'écrit « deux mille quarante-cinq » en chiffres ?":
        '2 mille, 0 centaine, 4 dizaines, 5 unités : 2 045. Le zéro garde la place des centaines.',
    'Combien de jours a une année non bissextile ?':
        'Une année compte 365 jours ; une année bissextile en a 366 (29 février).',
    'Combien de mois ont 31 jours ?':
        'Janvier, mars, mai, juillet, août, octobre et décembre : 7 mois de 31 jours.',
    'Combien de centimes y a-t-il dans 1 € ?':
        '« Centime » vient de cent : 1 € = 100 centimes.',
    'Quelle fraction est égale à un demi ?':
        "2/4, c'est 2 parts sur 4 : la moitié. On multiplie 1/2 en haut et en bas par 2.",
    "Le cercle est l'ensemble des points situés à la même distance…":
        "Tous les points d'un cercle sont à la même distance du centre : cette distance est le rayon.",
    "Le diamètre d'un cercle mesure 10 cm. Combien mesure son rayon ?":
        'Le rayon est la moitié du diamètre : 10 ÷ 2 = 5 cm.',
    'Deux droites qui se coupent en formant un angle droit sont…':
        "Perpendiculaire = qui se coupe à angle droit (90°), on le vérifie à l'équerre.",
    'Deux droites qui ne se coupent jamais sont…':
        "Des droites parallèles gardent toujours le même écart, comme les rails d'un train.",
    'Combien font 0,5 + 0,5 ?':
        "0,5 c'est 5 dixièmes ; 5 dixièmes + 5 dixièmes = 10 dixièmes = 1.",
    'Combien y a-t-il de dixièmes dans une unité ?':
        "Un dixième, c'est une unité partagée en 10 : il en faut 10 pour faire 1.",
    'Que vaut le nombre romain X ?':
        'En chiffres romains : I = 1, V = 5, X = 10, L = 50, C = 100, D = 500, M = 1 000.',
    'Combien y a-t-il de secondes dans une minute ?':
        '1 minute = 60 secondes, et 1 heure = 60 minutes = 3 600 secondes.',
    'Combien de faces a un cube ?':
        'Un cube est comme un dé : 6 faces carrées.',
    "Combien d'arêtes a un cube ?":
        'Un cube a 4 arêtes en haut, 4 en bas et 4 verticales : 12 arêtes.',
    'Combien de sommets a un cube ?':
        '4 sommets en haut et 4 en bas : 8 sommets.',
    'Un angle aigu mesure…':
        "Aigu = pointu : plus petit qu'un angle droit, donc moins de 90°.",
    'Un angle obtus mesure…':
        "Obtus = plus ouvert qu'un angle droit, mais moins qu'un angle plat : entre 90° et 180°.",
    'Que vaut le nombre romain L ?':
        'En chiffres romains : I = 1, V = 5, X = 10, L = 50, C = 100, D = 500, M = 1 000.',
    'Que vaut le nombre romain C ?':
        'C comme « centum », cent en latin : C = 100.',
    "Quel nombre s'écrit 7/10 en écriture décimale ?":
        "7/10, c'est 7 dixièmes : le 7 se place juste après la virgule, 0,7.",
    "Quel nombre s'écrit 23/100 en écriture décimale ?":
        "23/100, c'est 23 centièmes : 2 dixièmes et 3 centièmes, 0,23.",
    'Combien y a-t-il de millimètres dans un mètre ?':
        '« Milli » veut dire millième : 1 m = 1 000 mm.',
    'Quel solide a 6 faces rectangulaires ?':
        'Le pavé droit (une boîte à chaussures) a 6 faces rectangulaires.',
    'Quel instrument sert à mesurer un angle ?':
        'Le rapporteur, gradué en degrés, mesure les angles.',
    'Quel instrument sert à tracer un cercle ?':
        'Le compas garde un écartement constant : celui du rayon.',
    'Un triangle qui a deux côtés égaux est…':
        'Isocèle veut dire « jambes égales » : deux côtés de même longueur.',
    'Un triangle qui a ses trois côtés égaux est…':
        'Équilatéral = côtés égaux : ses trois côtés (et ses trois angles de 60°) sont égaux.',
    'Combien y a-t-il de millièmes dans un centième ?':
        'Chaque rang vaut 10 fois le suivant : 1 centième = 10 millièmes.',
    'Que vaut 1/4 en écriture décimale ?':
        "1/4 = 1 ÷ 4 = 0,25 (un quart d'euro, c'est 25 centimes).",
    'Que vaut 3/4 en écriture décimale ?':
        "3/4 = 3 × 0,25 = 0,75 (trois quarts d'euro, c'est 75 centimes).",
    "Combien de minutes dans un quart d'heure ?":
        'Une heure = 60 min ; un quart : 60 ÷ 4 = 15 min.',
    "Combien de minutes dans trois quarts d'heure ?":
        "Un quart d'heure = 15 min ; trois quarts : 3 × 15 = 45 min.",
    'Combien de grammes dans un demi-kilogramme ?':
        '1 kg = 1 000 g ; la moitié : 1 000 ÷ 2 = 500 g.',
    "Comment s'appelle un nombre qui s'écrit sous la forme a/b ?":
        'a/b est une fraction : a est le numérateur, b le dénominateur (non nul).',
    "Le périmètre d'un cercle de rayon r est…":
        'Périmètre du cercle = π × diamètre = π × 2r, soit 2 × π × r.',
    "L'aire d'un disque de rayon r est…":
        "Aire du disque = π × r × r = π × r². Le 2 × π × r, c'est le périmètre.",
    'Combien de degrés mesure un angle plat ?':
        'Un angle plat forme une ligne droite : deux angles droits, 2 × 90° = 180°.',
    'Une figure symétrique par rapport à une droite a…':
        "Si on plie la figure le long de cette droite, les deux moitiés se superposent : c'est un axe de symétrie.",
    "Combien d'axes de symétrie a un carré ?":
        'Un carré a 4 axes : les 2 médianes (milieu à milieu) et les 2 diagonales.',
    "Combien d'axes de symétrie a un rectangle (non carré) ?":
        'Seulement les 2 médianes : plié selon une diagonale, un rectangle ne se superpose pas.',
    "Combien d'axes de symétrie a un triangle équilatéral ?":
        '3 axes : chacun passe par un sommet et le milieu du côté opposé.',
    "La médiatrice d'un segment le coupe…":
        'La médiatrice est perpendiculaire au segment et passe par son milieu.',
    'Combien vaut π arrondi au centième ?':
        'π ≈ 3,14159… ; au centième : 3,14.',
    'Un nombre divisible par 2 est…':
        'Divisible par 2 = pair : il se termine par 0, 2, 4, 6 ou 8.',
    'Un nombre est divisible par 3 si…':
        'Règle : la somme des chiffres est divisible par 3 (ex. 123 : 1+2+3 = 6).',
    'Un nombre est divisible par 9 si…':
        'Règle : la somme des chiffres est divisible par 9 (ex. 279 : 2+7+9 = 18).',
    "Un nombre est divisible par 5 s'il se termine par…":
        'Les multiples de 5 finissent par 0 ou 5 : 5, 10, 15, 20…',
    'Combien de m² dans un hectare ?':
        '1 ha = un carré de 100 m de côté : 100 × 100 = 10 000 m².',
    '1 L est égal à…':
        'Un cube de 1 dm de côté contient exactement 1 litre : 1 L = 1 dm³.',
    "Quelle est l'unité d'aire du système international ?":
        'Une aire se mesure en unités carrées : le mètre carré (m²).',
    "Comment s'appelle le point de rencontre des diagonales d'un rectangle ?":
        "Les diagonales se coupent en leur milieu : c'est le centre du rectangle (centre de symétrie).",
    'Quel quadrilatère a 4 côtés de même longueur ?':
        'Le losange a 4 côtés égaux ; le carré est un losange particulier qui a en plus des angles droits.',
    "La bissectrice d'un angle le partage en…":
        "Bissectrice : la demi-droite qui coupe l'angle en deux angles égaux.",
    "La somme des angles d'un triangle vaut…":
        'Dans tout triangle, les trois angles additionnés font 180°.',
    "Les diagonales d'un parallélogramme…":
        'Propriété du parallélogramme : ses diagonales ont le même milieu.',
    'Deux nombres relatifs opposés ont une somme égale à…':
        'Des opposés (comme −3 et +3) sont à la même distance de zéro de chaque côté : leur somme vaut 0.',
    "L'opposé de −7 est…":
        "L'opposé change seulement le signe : l'opposé de −7 est +7.",
    'Quel est le signe de (−3) + (−5) ?':
        'Deux négatifs ajoutés restent négatifs : (−3) + (−5) = −8.',
    'Un nombre premier a exactement…':
        "Un nombre premier n'a que deux diviseurs : 1 et lui-même (2, 3, 5, 7, 11…).",
    'Le nombre 1 est-il premier ?':
        "1 n'a qu'un seul diviseur (lui-même) ; il en faut exactement deux pour être premier.",
    "Le volume d'un prisme droit est…":
        "Volume d'un prisme = aire de la base × hauteur (comme on empile des tranches identiques).",
    "Le volume d'un cylindre de rayon r et hauteur h est…":
        'Le cylindre est un prisme à base ronde : aire du disque (π × r²) × hauteur.',
    'Dans un triangle, la plus grande longueur est…':
        'Inégalité triangulaire : aller tout droit est plus court que passer par le troisième sommet.',
    'Deux angles alternes-internes formés par deux parallèles et une sécante sont…':
        'Avec deux droites parallèles, les angles alternes-internes sont égaux.',
    'Deux angles complémentaires ont une somme de…':
        'Complémentaires : ensemble ils font un angle droit, 90°.',
    'Deux angles supplémentaires ont une somme de…':
        'Supplémentaires : ensemble ils font un angle plat, 180°.',
    "Le symétrique d'un point par rapport à un point O est tel que O est…":
        'Symétrie centrale : O est le milieu du segment qui relie le point à son image.',
    'Quelle fréquence correspond à 15 élèves sur 60 ?':
        '15 ÷ 60 = 0,25 = 25 %.',
    "Dans un repère, l'abscisse d'un point se lit sur l'axe…":
        "L'abscisse se lit sur l'axe horizontal, l'ordonnée sur l'axe vertical.",
    'Un ratio 2 : 3 partage 50 bonbons en…':
        '2 + 3 = 5 parts ; une part = 50 ÷ 5 = 10 ; donc 2 × 10 = 20 et 3 × 10 = 30.',
    '2 × (x + 3) est…':
        "La dernière opération à faire est la multiplication par 2 : c'est un produit.",
    'Le point A(3 ; −2) a pour ordonnée…':
        "Coordonnées (abscisse ; ordonnée) : l'ordonnée est le second nombre, −2.",
    'Que vaut 0,5 en fraction ?':
        "0,5 = 5/10 = 1/2 (cinq dixièmes, c'est la moitié).",
    "Dans un triangle rectangle, l'hypoténuse est…":
        "L'hypoténuse est en face de l'angle droit ; c'est le plus long côté.",
    'Le théorème de Pythagore dit que, dans un triangle rectangle…':
        'Pythagore : hypoténuse² = côté1² + côté2² (ex. 5² = 3² + 4²).',
    'Un triangle de côtés 6, 8 et 10 est-il rectangle ?':
        '10² = 100 et 6² + 8² = 36 + 64 = 100 : égalité, donc rectangle (réciproque de Pythagore).',
    'Un triangle de côtés 4, 5 et 6 est-il rectangle ?':
        "6² = 36 mais 4² + 5² = 16 + 25 = 41 : pas d'égalité, donc pas rectangle.",
    'Le produit de deux nombres négatifs est…':
        'Règle des signes : − × − = + ; le produit de deux négatifs est positif.',
    'a^m × a^n = …':
        'a^m × a^n : on multiplie m facteurs a puis n facteurs a, soit m + n facteurs, a^(m+n).',
    'Que vaut 10^0 ?':
        'Tout nombre non nul à la puissance 0 vaut 1 (10^1 ÷ 10 = 10^0 = 1).',
    'Que vaut 5^0 ?':
        'Tout nombre non nul à la puissance 0 vaut 1.',
    "Le cosinus d'un angle aigu d'un triangle rectangle est…":
        '« CAH » : Cosinus = Adjacent ÷ Hypoténuse.',
    "Le volume d'une pyramide est…":
        'Une pyramide remplit le tiers du prisme de même base et même hauteur : base × hauteur ÷ 3.',
    "Le volume d'un cône de révolution est…":
        'Comme la pyramide : un tiers du cylindre, π × r² × h ÷ 3.',
    'Diviser par une fraction revient à…':
        "Diviser par a/b, c'est multiplier par b/a, son inverse (ex. ÷ 1/2 = × 2).",
    "L'inverse de 2/5 est…":
        "L'inverse renverse la fraction : 5/2, car 2/5 × 5/2 = 1.",
    "Si un tableau est de proportionnalité, on passe d'une ligne à l'autre en…":
        'Proportionnalité : on multiplie toujours par le même coefficient.',
    "La médiane d'une série ordonnée de 7 valeurs est…":
        'La médiane coupe la série en deux : 3 valeurs avant, 3 après, donc la 4e.',
    'Factoriser 3x + 3y donne…':
        '3 est le facteur commun : 3x + 3y = 3 × (x + y).',
    'Le cercle circonscrit à un triangle rectangle a pour diamètre…':
        "Le centre du cercle circonscrit à un triangle rectangle est le milieu de l'hypoténuse : elle est un diamètre.",
    'Une translation déplace une figure…':
        'Une translation fait glisser la figure dans une direction, sans rotation ni retournement.',
    'Que vaut 2^(−1) ?':
        "Un exposant négatif donne l'inverse : 2^(−1) = 1/2.",
    'Quelle vitesse correspond à 150 km parcourus en 2 h ?':
        'Vitesse = distance ÷ durée = 150 ÷ 2 = 75 km/h.',
    "Le théorème de Thalès s'applique avec…":
        'Thalès : deux sécantes coupées par deux droites parallèles donnent des longueurs proportionnelles.',
    'sin(30°) vaut…':
        'Valeur à connaître : sin(30°) = 1/2 = 0,5 (et cos(60°) = 0,5).',
    'cos(60°) vaut…':
        'Valeur à connaître : cos(60°) = 1/2 = 0,5 (et sin(30°) = 0,5).',
    'tan(45°) vaut…':
        'À 45°, côté opposé et côté adjacent sont égaux : tan(45°) = 1.',
    "Le sinus d'un angle aigu d'un triangle rectangle est…":
        '« SOH » : Sinus = Opposé ÷ Hypoténuse.',
    "La tangente d'un angle aigu d'un triangle rectangle est…":
        '« TOA » : Tangente = Opposé ÷ Adjacent.',
    '(a + b)² = …':
        '(a + b)(a + b) = a² + ab + ba + b² = a² + 2ab + b² : ne pas oublier le double produit.',
    '(a − b)² = …':
        '(a − b)(a − b) = a² − ab − ba + b² = a² − 2ab + b².',
    '(a + b)(a − b) = …':
        "a² − ab + ba − b² : les termes en ab s'annulent, il reste a² − b².",
    "Une fonction linéaire s'écrit…":
        "Linéaire : f(x) = ax ; sa droite passe par l'origine (si b ≠ 0, elle est affine).",
    "La représentation graphique d'une fonction affine est…":
        'f(x) = ax + b se représente toujours par une droite.',
    'Dans f(x) = 3x − 2, le coefficient directeur est…':
        'Dans ax + b, a (ici 3) est le coefficient directeur : la pente.',
    "Dans f(x) = 3x − 2, l'ordonnée à l'origine est…":
        "Dans ax + b, b (ici −2) est l'ordonnée à l'origine : f(0) = −2.",
    'Un produit de facteurs est nul si…':
        'A × B = 0 seulement si A = 0 ou B = 0.',
    'Les solutions de x² = 16 sont…':
        '4² = 16 et (−4)² = 16 : deux solutions, 4 et −4.',
    "Le volume d'une boule de rayon r est…":
        "Formule à connaître : V = 4/3 × π × r³ (au cube, car c'est un volume).",
    "L'aire d'une sphère de rayon r est…":
        "Formule à connaître : A = 4 × π × r² (au carré, car c'est une aire).",
    'Un agrandissement de rapport 3 multiplie les aires par…':
        'Longueurs × k, aires × k², volumes × k³ : 3² = 9.',
    'Un agrandissement de rapport 2 multiplie les volumes par…':
        'Longueurs × k, aires × k², volumes × k³ : 2³ = 8.',
    'Que vaut √2 arrondi au centième ?':
        '1,41² = 1,9881 et 1,42² = 2,0164 : √2 ≈ 1,414…, donc 1,41.',
    'Deux nombres sont premiers entre eux si leur seul diviseur commun est…':
        'Premiers entre eux : leur PGCD vaut 1 (ex. 8 et 15).',
    'Combien vaut 2^10 ?':
        '2^10 = 2 × 2 × … (10 fois) = 1 024 (le « kilo » informatique).',
    "Quel ensemble contient les nombres entiers relatifs ?":
        "ℕ : entiers naturels ; ℤ : entiers relatifs ; 𝔻 : décimaux ; ℚ : rationnels ; ℝ : réels.",
    "Lequel de ces nombres est irrationnel ?":
        "√2 ne peut pas s'écrire comme une fraction d'entiers ; √9 = 3 et 0,25 = 1/4.",
    "Le nombre 1/3 est…":
        "1/3 = 0,333… ne s'arrête jamais : c'est une fraction d'entiers, donc un rationnel, mais pas un décimal.",
    "Que vaut [0 ; 5] ∩ [3 ; 8] ?":
        "∩ : l'intersection, les nombres qui sont dans les deux intervalles à la fois.",
    "Que vaut [0 ; 5] ∪ [3 ; 8] ?":
        "∪ : la réunion, les nombres qui sont dans l'un ou l'autre des intervalles.",
    "√(a × b) est égal à… (a et b positifs)":
        "La racine d'un produit est le produit des racines. C'est faux pour une somme : √(9 + 16) = 5, et non 7.",
    "Combien vaut √(9 + 16) ?":
        "On calcule d'abord sous la racine : √25 = 5. √9 + √16 = 7 est l'erreur classique.",
    "La courbe de la fonction carré est…":
        "La parabole a son sommet à l'origine et une forme de U.",
    "La courbe de la fonction inverse est…":
        "L'hyperbole a deux branches et ne coupe pas les axes : on ne divise pas par 0.",
    "La fonction carré est décroissante sur…":
        "Elle descend jusqu'à 0, puis remonte : décroissante sur ]−∞ ; 0], croissante sur [0 ; +∞[.",
    "La fonction cube est…":
        "Plus x est grand, plus x³ est grand, même chez les négatifs : (−2)³ = −8 < (−1)³ = −1.",
    "La fonction racine carrée est définie sur…":
        "Un carré n'est jamais négatif : √x n'existe que si x ≥ 0.",
    "La fonction inverse n'est pas définie en…":
        "1/x n'a pas de sens pour x = 0 : on ne divise pas par zéro.",
    "Une fonction affine f(x) = ax + b est décroissante quand…":
        "C'est le coefficient directeur a qui donne le sens ; b donne seulement le point de départ sur l'axe vertical.",
    "Résoudre graphiquement f(x) = 3, c'est chercher…":
        "On trace la droite horizontale y = 3 et on lit les abscisses des points communs. f(3), c'est l'inverse : l'image de 3.",
    "Le maximum d'une fonction se lit…":
        "Le maximum est la plus grande image, donc une ordonnée ; il est atteint pour une certaine abscisse.",
    "La relation de Chasles dit que AB + BC = … (vecteurs)":
        "Aller de A à B puis de B à C revient à aller de A à C.",
    "Deux vecteurs sont colinéaires quand…":
        "Ils ont la même direction : l'un est un multiple de l'autre, et leur déterminant est nul.",
    "ABCD est un parallélogramme quand…":
        "Attention à l'ordre : AB et DC vont dans le même sens, AB et CD en sens contraires.",
    "Deux droites non verticales sont parallèles quand…":
        "Même pente, même direction ; l'ordonnée à l'origine dit seulement où elles coupent l'axe vertical.",
    "L'équation x = 4 est celle d'une droite…":
        "Tous les points d'abscisse 4 sont alignés verticalement. y = 4 serait horizontale.",
    "Le projeté orthogonal d'un point sur une droite est…":
        "On trace la perpendiculaire à la droite passant par le point : c'est le plus court chemin.",
    "cos² x + sin² x = …":
        "C'est Pythagore dans un triangle rectangle dont l'hypoténuse mesure 1.",
    "L'écart interquartile est égal à…":
        "Il mesure l'étendue de la moitié centrale des valeurs ; maximum − minimum est l'étendue.",
    "Quelle part des valeurs est inférieure ou égale au 3e quartile ?":
        "Q1 : au moins 25 % des valeurs ; médiane : 50 % ; Q3 : au moins 75 %.",
    "Que mesure l'écart-type d'une série ?":
        "Petit écart-type : valeurs groupées autour de la moyenne ; grand : valeurs dispersées.",
    "Si deux événements sont incompatibles, P(A∪B) = …":
        "Ils ne peuvent pas se produire ensemble : P(A∩B) = 0, il n'y a rien à retirer.",
    "La probabilité du contraire de A est…":
        "A ou son contraire se produit forcément : les deux probabilités font 1.",
    "Quand on lance un dé un très grand nombre de fois, la fréquence du 6 s'approche de…":
        "Plus l'échantillon est grand, plus la fréquence observée est proche de la probabilité.",
    "Quelle est la contraposée de « Si A, alors B » ?":
        "Une implication et sa contraposée sont vraies ou fausses ensemble ; la réciproque « Si B, alors A » peut être fausse.",
}

# Gabarits par niveau : (fonction, combien).
GABARITS = {
    # 2.5.12.76 (décision de l'auteur) : du calcul de tête seulement. Pas de produit de deux nombres à deux chiffres
    # (61 × 48) ni de somme à quatre chiffres : au plus trois chiffres ± deux chiffres, deux chiffres × un chiffre.
    "cm1": [(lambda r: addition(r, 999, 99), 15), (lambda r: soustraction(r, 999, 99), 15),
            (lambda r: multiplication(r, (11, 99), (2, 9)), 15), (lambda r: division_exacte(r, (2, 9), (2, 12)), 15),
            (lambda r: chiffre_rang(r, 5), 12), (double_moitie, 12), (lambda r: comparer_decimaux(r, 1), 8),
            (lambda r: conversion(r, "cm1"), 15), (lambda r: fraction_de(r), 10), (perimetre_rectangle, 8),
            (perimetre_carre, 6), (heures, 10), (quotient_euclide, 8), (multiple, 6)],
    "cm2": [(lambda r: addition(r, 999, 99), 12), (lambda r: soustraction(r, 999, 99), 12),
            (lambda r: multiplication(r, (12, 99), (2, 9)), 12), (lambda r: division_exacte(r, (2, 9), (11, 30)), 12),
            (lambda r: chiffre_rang(r, 6), 10), (lambda r: comparer_decimaux(r, 2), 10), (addition_decimaux, 10),
            (dixieme, 10), (lambda r: conversion(r, "cm2"), 12), (lambda r: fraction_de(r, True), 10),
            (pourcentage, 8), (proportion, 10), (aire_rectangle, 8), (aire_carre, 6), (heures, 8),
            (division_euclide, 8), (multiple, 6)],
    "6e": [(lambda r: multiplication(r, (12, 99), (2, 9)), 10), (lambda r: division_exacte(r, (2, 9), (11, 50)), 10),
           (dixieme, 14), (addition_decimaux, 10), (lambda r: comparer_decimaux(r, 3), 10),
           (lambda r: conversion(r, "6e"), 14), (lambda r: fraction_de(r, True), 12), (pourcentage, 10), (proportion, 10),
           (aire_rectangle, 6), (aire_triangle, 8), (volume_pave, 8), (division_euclide, 8), (multiple, 8),
           (arrondi, 10), (heures, 6)],
    "5e": [(priorites, 15), (relatifs_add, 15), (relatifs_sous, 12), (simplifier, 12), (lambda r: fraction_op(r, "+"), 8),
           (pourcentage, 8), (litterale, 12), (aire_triangle, 6), (angles_triangle, 10), (volume_pave, 6),
           (moyenne, 8), (proba, 8), (premier, 8), (lambda r: conversion(r, "5e"), 8), (proportion, 6), (arrondi, 6)],
    "4e": [(relatifs_mul, 14), (lambda r: fraction_op(r, "×"), 10), (lambda r: fraction_op(r, "+"), 8),
           (lambda r: fraction_op(r, "−"), 6), (puissance, 12), (puissance_dix, 10), (scientifique, 10),
           (lambda r: equation(r, "4e"), 14), (developper, 12), (pythagore, 14), (moyenne, 6), (proba, 6),
           (priorites, 6), (litterale, 6), (evolution, 6)],
    "3e": [(lambda r: equation(r, "3e"), 12), (identite, 14), (racine, 10), (affine, 14), (premier, 8), (pgcd_q, 10),
           (scientifique, 8), (evolution, 10), (proba, 10), (pythagore, 8), (relatifs_mul, 6), (puissance, 6),
           (lambda r: fraction_op(r, "×"), 6), (developper, 6)],
    "2nde": [(intervalle, 12), (valeur_absolue, 8), (racine_simplifier, 12), (puissances_regles, 14), (factoriser, 14),
             (produit_nul, 12), (carre_egal, 8), (inequation, 14), (vecteur, 12), (milieu, 10), (distance, 8), (pente, 12),
             (determinant, 10), (systeme, 10), (coefficient, 12), (evolutions, 10), (fonctions_reference, 12), (union, 8),
             (proportion_de_proportion, 8)],
}


# L'aide (notion) d'un type de question : la règle ou la formule, jamais le résultat.
AIDES = {
    "perimetre_rectangle": "Périmètre d'un rectangle = 2 × (longueur + largeur).",
    "aire_rectangle": "Aire d'un rectangle = longueur × largeur (en unités carrées : cm²).",
    "aire_carre": "Aire d'un carré = côté × côté.",
    "perimetre_carre": "Périmètre d'un carré = 4 × côté.",
    "aire_triangle": "Aire d'un triangle = base × hauteur ÷ 2.",
    "angles_triangle": "La somme des angles d'un triangle fait 180°.",
    "volume_pave": "Volume d'un pavé droit = longueur × largeur × hauteur (en cm³).",
    "pythagore": "Triangle rectangle : hypoténuse² = côté² + autre côté² (l'hypoténuse est face à l'angle droit).",
    "fraction_de": "Prendre a/b d'un nombre : on le divise par b, puis on multiplie par a.",
    "pourcentage": "p % d'un nombre = ce nombre × p ÷ 100.",
    "dixieme": "× 10, × 100, × 1 000 : chaque chiffre devient 10, 100, 1 000 fois plus grand ; ÷ : plus petit.",
    "division_euclide": "Division euclidienne : dividende = diviseur × quotient + reste, avec reste < diviseur.",
    "quotient_euclide": "Division euclidienne : dividende = diviseur × quotient + reste, avec reste < diviseur.",
    "relatifs_add": "Mêmes signes : on additionne et on garde le signe. Signes contraires : on soustrait, signe du plus loin de 0.",
    "relatifs_sous": "Soustraire un nombre, c'est ajouter son opposé : a − (−b) = a + b.",
    "relatifs_mul": "Produit : deux signes pareils donnent +, deux signes différents donnent −.",
    "priorites": "Priorités : d'abord les parenthèses, puis × et ÷, puis + et −, de gauche à droite.",
    "puissance": "aⁿ = a × a × … × a (n fois).",
    "puissance_dix": "10ⁿ = 1 suivi de n zéros ; 10⁻ⁿ = 0,0…01 avec le 1 au n-ième rang après la virgule.",
    "scientifique": "Écriture scientifique : a × 10ⁿ avec 1 ≤ a < 10.",
    "racine": "√n est le nombre positif qui, multiplié par lui-même, donne n.",
    "developper": "k × (a + b) = k × a + k × b.",
    "identite": "(a + b)² = a² + 2ab + b² ; (a − b)² = a² − 2ab + b² ; (a + b)(a − b) = a² − b².",
    "affine": "f(x) = ax + b : on remplace x par la valeur donnée, puis on calcule.",
    "proportion": "Proportionnalité : on multiplie toujours par le même nombre (ou on passe par 1).",
    "moyenne": "Moyenne = somme des valeurs ÷ nombre de valeurs.",
    "intervalle": "Crochet vers l'intérieur : borne comprise (≤). Crochet vers l'extérieur : borne exclue (<).",
    "valeur_absolue": "La valeur absolue d'un nombre est sa distance à zéro.",
    "racine_simplifier": "√(k² × m) = k√m : on cherche le plus grand carré qui divise le nombre.",
    "puissances_regles": "aᵐ × aⁿ = aᵐ⁺ⁿ ; aᵐ ÷ aⁿ = aᵐ⁻ⁿ ; (aᵐ)ⁿ = aᵐˣⁿ.",
    "factoriser": "a² + 2ab + b² = (a + b)² ; a² − 2ab + b² = (a − b)² ; a² − b² = (a − b)(a + b).",
    "produit_nul": "Un produit est nul quand l'un au moins de ses facteurs est nul.",
    "inequation": "On change le sens d'une inégalité quand on multiplie ou divise par un nombre négatif.",
    "vecteur": "Vecteur AB : (xB − xA ; yB − yA), arrivée moins départ.",
    "milieu": "Milieu de [AB] : ((xA + xB) ÷ 2 ; (yA + yB) ÷ 2).",
    "distance": "AB = √((xB − xA)² + (yB − yA)²).",
    "pente": "Coefficient directeur : (yB − yA) ÷ (xB − xA).",
    "determinant": "Déterminant de (x ; y) et (x′ ; y′) : xy′ − yx′.",
    "systeme": "On additionne les deux équations pour éliminer une inconnue.",
    "coefficient": "Augmenter de p % : × (1 + p ÷ 100). Baisser de p % : × (1 − p ÷ 100).",
    "evolutions": "Pour des évolutions successives, on multiplie les coefficients multiplicateurs.",
    "fonctions_reference": "Carré : x² ; cube : x³ ; inverse : 1/x.",
    "union": "P(A∪B) = P(A) + P(B) − P(A∩B).",
    "proportion_de_proportion": "Une proportion d'une proportion : on multiplie les deux.",
    "simplifier": "Simplifier a/b : diviser a et b par un même diviseur commun.",
}


def generer(niveau: str) -> list[Q]:
    r = random.Random(f"maths-{niveau}")
    sortie: list[Q] = []
    vus: set[str] = set()
    for fonction, combien in GABARITS[niveau]:
        essais = 0
        fait = 0
        while fait < combien and essais < combien * 20:
            essais += 1
            q = fonction(r)
            if q is None or q.q in vus or len(set(q.faux)) < 2:
                continue
            vus.add(q.q)
            if not q.aide:
                q.aide = AIDES.get(getattr(fonction, "__name__", ""), "")
                q.aide_img = lecons.image(getattr(fonction, "__name__", "")) if q.aide else ""
            sortie.append(q)
            fait += 1
    for t, bon, faux in COURS[niveau]:
        sortie.append(Q(t, bon, faux, x=EXPLICATIONS_COURS[t]))
    return sortie

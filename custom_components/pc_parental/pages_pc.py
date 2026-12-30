"""2.5.12.122 : des tableaux de bord de Home Assistant, dessinés par la fenêtre d'un PC de Décideur (docs/fenetre-pc.md).

Un administrateur choisit des tableaux de bord ; la fenêtre en montre les pages, avec leurs titres, leurs valeurs, leurs
réglages et leurs courbes. Rien à refaire : une page changée dans Home Assistant change dans la fenêtre.

    POST /api/pc_parental/maison/tableau   {"id", "secret", "page", "vue"}   → {"page": {"vues", "vue", "sections", "autres"}}
    POST /api/pc_parental/maison/geste     {"id", "secret", "geste", "page", "vue", "appareil": clé, "valeur" ou "option"}
                                           gestes : nombre, choisir, basculer, appuyer, consigne

Règles :
- « Gérer » pour lire et le bloc « pages » montré par l'onglet ; « Piloter » pour changer quelque chose ;
- la page est lue comme par le compte Home Assistant de la personne du PC : un tableau, une page ou une carte réservés à
  d'autres ne sont pas montrés ;
- le PC ne reçoit aucun nom d'entité ; un geste désigne une ligne de la page par sa clé, cherchée dans la page relue ;
- seules les lignes qui sont déjà des réglages dans Home Assistant se règlent d'ici. Jamais une serrure, une alarme, un
  portail, un garage, un script ni une scène ;
- les modèles des cartes (Jinja) sont ceux de l'administrateur, calculés par Home Assistant comme sur sa page ;
- une carte sans équivalent (extension, liste, journal…) est comptée dans « autres », pas passée sous silence.
"""
from __future__ import annotations

import asyncio
import logging
import math
import re
import time
from datetime import timedelta
from typing import Any

from homeassistant.core import Context, HomeAssistant, State
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.template import Template
from homeassistant.util import dt as dt_util

from . import espace_personne as ep
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

VUES_MAX = 16
LIGNES_MAX = 120
PROFONDEUR_MAX = 8
TEXTE_MAX = 900
OPTIONS_MAX = 24
HEURES_MAX = 24 * 31
POINTS_MAX = 120
SERIES_MAX = 4
COURBES_S = 300
_COURBES = f"{DOMAIN}_courbes"
_ENTITE = re.compile(r"^[a-z_]+\.[a-z0-9_]+$")
# Un interrupteur ou un bouton qui peut ouvrir le lieu ou toucher à sa sécurité se lit, et ne se commande pas d'ici.
_JAMAIS = re.compile(r"alarm|siren|lock|serrure|portail|portillon|garage|gate|(?<!out)door|porte|gache|ouvre")

NOMBRES = ("input_number", "number")
CHOIX = ("input_select", "select")
BASCULES = ("input_boolean", "switch", "light", "fan", "automation")
BOUTONS = ("input_button", "button")
# Des cartes qui montrent une entité avec de quoi la régler ; ailleurs, un nombre ou une liste est seulement lu.
REGLANTES = ("entities", "custom:mushroom-number-card", "custom:mushroom-select-card", "custom:mushroom-climate-card",
             "thermostat", "custom:mushroom-light-card", "custom:mushroom-fan-card")
# Ce qui n'est que de l'habillage ou du déplacement d'une page à l'autre : la fenêtre a ses propres boutons.
IGNOREES = ("shortcut", "iframe", "picture", "custom:button-card", "custom:mod-card", "custom:gap-card", "spacer")
COURBES = ("history-graph", "statistics-graph", "custom:plotly-graph", "custom:mini-graph-card", "custom:apexcharts-card", "sensor")


# ------------------------------------------------------------------ Tableaux et compte


def _tableaux(hass: HomeAssistant) -> dict[str, Any]:
    return {str(k): t for k, t in getattr(hass.data.get("lovelace"), "dashboards", {}).items() if k}


def proposes(hass: HomeAssistant, choisis: list[str]) -> list[dict[str, str]]:
    """Les tableaux de bord que l'administrateur peut choisir."""
    tous = {k: str((t.config or {}).get("title") or k) for k, t in _tableaux(hass).items()}
    tous.update({c: c for c in choisis if c not in tous})
    return sorted(({"id": k, "nom": n} for k, n in tous.items()), key=lambda x: x["nom"].lower())


async def compte(hass: HomeAssistant, pc: dict[str, Any]) -> Any | None:
    """Le compte Home Assistant de la personne de ce PC."""
    fiche = hass.states.get(str(pc.get("person") or ""))
    ident = str(fiche.attributes.get("user_id") or "") if fiche is not None else ""
    compte = await hass.auth.async_get_user(ident) if ident else None
    return compte if compte is not None and compte.is_active else None


def _ouvert(tableau: Any, utilisateur: Any | None) -> bool:
    return not (tableau.config or {}).get("require_admin") or bool(utilisateur is not None and utilisateur.is_admin)


async def liste(hass: HomeAssistant, store, pc: dict[str, Any]) -> list[dict[str, str]]:
    """Les tableaux choisis, que cette personne a le droit d'ouvrir : pour les boutons de la fenêtre."""
    utilisateur, tous = await compte(hass, pc), _tableaux(hass)
    return [{"id": p, "nom": str((tous[p].config or {}).get("title") or p)[:40]} for p in store.fenetre_pc.get("pages") or []
            if p in tous and _ouvert(tous[p], utilisateur)]


# ------------------------------------------------------------------ Conditions d'affichage


def _seuil(hass: HomeAssistant, v: Any) -> float | None:
    if isinstance(v, str) and _ENTITE.match(v) and (e := hass.states.get(v)) is not None:
        v = e.state
    return _reel(v)


def _reel(v: Any) -> float | None:
    try:
        n = float(str(v).replace(",", "."))
    except (TypeError, ValueError):
        return None
    return n if math.isfinite(n) else None


def _vraie(hass: HomeAssistant, c: Any, utilisateur: Any | None) -> bool:
    if not isinstance(c, dict):
        return False
    genre = c.get("condition") or ("state" if "entity" in c else "")
    if genre in ("and", "or", "not"):
        dedans = [_vraie(hass, x, utilisateur) for x in c.get("conditions") or []]
        return all(dedans) if genre == "and" else any(dedans) if genre == "or" else not any(dedans)
    if genre == "user":
        return utilisateur is not None and utilisateur.id in (c.get("users") or [])
    if genre == "screen":
        # La fenêtre est large comme un ordinateur.
        largeur = re.search(r"max-width:\s*(\d+)", str(c.get("media_query") or ""))
        return largeur is None or int(largeur[1]) >= 1000
    etat = hass.states.get(str(c.get("entity") or ""))
    valeur = etat.state if etat is not None else "unavailable"
    if etat is not None and c.get("attribute"):
        valeur = str(etat.attributes.get(c["attribute"]))
    if genre == "numeric_state":
        n, haut, bas = _reel(valeur), _seuil(hass, c.get("above")), _seuil(hass, c.get("below"))
        return n is not None and (haut is None or n > haut) and (bas is None or n < bas)
    if genre != "state":
        return False
    for cle, veut in (("state", True), ("state_not", False)):
        if cle in c:
            voulus = [str(x) for x in (c[cle] if isinstance(c[cle], list) else [c[cle]])]
            voulus += [e.state for v in voulus if _ENTITE.match(v) and (e := hass.states.get(v)) is not None]
            if (valeur in voulus) is not veut:
                return False
    return True


def _montree(hass: HomeAssistant, carte: dict[str, Any], utilisateur: Any | None) -> bool:
    v = carte.get("visibility")
    if isinstance(v, list) and not all(_vraie(hass, c, utilisateur) for c in v):
        return False
    return not carte.get("disabled")


def _vue_ouverte(vue: dict[str, Any], utilisateur: Any | None) -> bool:
    v = vue.get("visible", True)
    if isinstance(v, list):
        return utilisateur is not None and utilisateur.id in [x.get("user") for x in v if isinstance(x, dict)]
    return v is not False


# ------------------------------------------------------------------ Textes et valeurs


def _modele(hass: HomeAssistant, texte: Any, carte: dict[str, Any], utilisateur: Any | None) -> str:
    texte = str(texte or "")
    if "{{" not in texte and "{%" not in texte:
        return texte
    try:
        return str(Template(texte, hass).async_render(
            {"config": carte, "entity": carte.get("entity"), "user": utilisateur.name if utilisateur is not None else ""},
            parse_result=False))
    except (HomeAssistantError, TypeError, ValueError) as err:
        _LOGGER.debug("Page : modèle sans résultat (%s)", type(err).__name__)
        return ""


def nu(texte: str) -> str:
    """Le texte d'une carte sans sa mise en forme : ni balise, ni étoiles, ni liens ; les aides repliées restent repliées."""
    texte = re.sub(r"(?is)<details.*?</details>", "", texte)
    texte = re.sub(r"(?i)<br\s*/?>", "\n", texte)
    texte = re.sub(r"(?s)<[^<>]{1,400}>", "", texte)
    texte = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", texte)
    lignes = []
    for ligne in texte.splitlines():
        if re.fullmatch(r"[\s|:\-]{3,}", ligne):
            continue
        ligne = re.sub(r"^\s*(#{1,6}|>|[-*+])\s+", "", ligne)
        ligne = re.sub(r"\*\*|__|`|~~", "", ligne)
        if ligne.count("|") >= 2:
            ligne = "  ·  ".join(x.strip() for x in ligne.strip().strip("|").split("|"))
        lignes.append(" ".join(ligne.split()) if "  ·  " not in ligne else ligne.strip())
    propre = re.sub(r"\n{2,}", "\n", "\n".join(lignes)).strip()
    return propre if len(propre) <= TEXTE_MAX else propre[:TEXTE_MAX].rsplit(" ", 1)[0] + "…"


def _virgule(hass: HomeAssistant, texte: str) -> str:
    return texte if str(hass.config.language or "").startswith("en") else re.sub(r"(?<=\d)\.(?=\d)", ",", texte)


def valeur(hass: HomeAssistant, etat: State) -> str:
    """La valeur comme Home Assistant l'écrit : arrondie, avec son unité, traduite. « – » si elle manque."""
    from homeassistant.components.sensor import async_rounded_state
    from homeassistant.helpers.translation import async_translate_state

    if etat.state in ep.ABSENTS:
        return "–"
    classe, unite = etat.attributes.get("device_class"), str(etat.attributes.get("unit_of_measurement") or "")
    if classe in ("timestamp", "date") or etat.domain in BOUTONS or etat.domain == "input_datetime":
        return _date(etat.state)
    if _reel(etat.state) is not None:
        brut = async_rounded_state(hass, etat.entity_id, etat) if etat.domain == "sensor" else etat.state
        n = _reel(brut)
        if n is not None and "." in brut and brut == etat.state:
            brut = f"{n:.2f}".rstrip("0").rstrip(".")
        if n is not None and abs(n) >= 10000:
            brut = f"{n:,.0f}".replace(",", "\u202f")
        return (_virgule(hass, brut) + (f"\u00a0{unite}" if unite else ""))[:60]
    fiche = er.async_get(hass).async_get(etat.entity_id)
    texte = async_translate_state(hass, etat.state, etat.domain, fiche.platform if fiche else None,
                                  fiche.translation_key if fiche else None, classe)
    return str(texte)[:120]


def _date(brut: str) -> str:
    if (d := dt_util.parse_datetime(brut)) is not None:
        d = dt_util.as_local(d) if d.tzinfo else d
        return d.strftime("%d/%m/%Y") if (d.hour, d.minute, len(brut)) == (0, 0, 10) else d.strftime("%d/%m/%Y %H:%M")
    if (j := dt_util.parse_date(brut)) is not None:
        return j.strftime("%d/%m/%Y")
    return brut[:40]


# ------------------------------------------------------------------ Lignes


class _Page:
    """Une page en cours de lecture : ses sections, et ce qu'on n'a pas su montrer."""

    def __init__(self, hass: HomeAssistant, utilisateur: Any | None, piloter: bool) -> None:
        self.hass, self.utilisateur, self.piloter = hass, utilisateur, piloter
        self.sections: list[dict[str, Any]] = []
        self.entites: dict[str, tuple[str, str]] = {}  # clé → (entité, genre), pour les gestes
        self.courbes: list[tuple[dict[str, Any], int, list[tuple[str, str]], str]] = []
        self.autres = self.n = 0

    def titre(self, texte: Any) -> None:
        texte = nu(_modele(self.hass, texte, {}, self.utilisateur))[:60]
        if texte:
            self.sections.append({"titre": texte, "lignes": []})

    def ajouter(self, ligne: dict[str, Any]) -> None:
        if self.n >= LIGNES_MAX:
            return
        if not self.sections:
            self.sections.append({"titre": "", "lignes": []})
        self.n += 1
        self.sections[-1]["lignes"].append(ligne)

    def note(self, texte: str) -> None:
        if texte := nu(texte):
            self.ajouter({"genre": "note", "texte": texte})

    def entite(self, carte: dict[str, Any], reglable: bool, nom: str = "", texte: str = "", lire: bool = False) -> None:
        """Une entité : sa valeur, et de quoi la régler si la carte le permet dans Home Assistant."""
        eid = str(carte.get("entity") or "")
        etat = self.hass.states.get(eid) if _ENTITE.match(eid) else None
        if etat is None:
            return
        domaine, la = etat.domain, etat.state not in ep.ABSENTS
        voulu = carte.get("name") if isinstance(carte.get("name"), str) else ""
        ligne: dict[str, Any] = {"genre": "valeur", "cle": ep.cle(eid), "nom": nu(nom or voulu or str(etat.name))[:60],
                                 "valeur": nu(texte)[:200] if texte else valeur(self.hass, etat), "la": la,
                                 "allume": etat.state in ("on", "heat", "heating", "playing", "open", "auto")}
        genre = "valeur"
        if not lire and (la or domaine in BOUTONS) and not _JAMAIS.search(eid):
            if domaine in NOMBRES and reglable and (n := _reel(etat.state)) is not None:
                a = etat.attributes
                genre = "nombre"
                ligne.update(n=n, min=_reel(a.get("min")), max=_reel(a.get("max")), pas=_reel(a.get("step")) or 1.0,
                             unite=str(a.get("unit_of_measurement") or ""))
            elif domaine in CHOIX and reglable and etat.attributes.get("options"):
                genre = "choix"
                ligne.update(options=[str(o)[:60] for o in etat.attributes["options"]][:OPTIONS_MAX], choisi=etat.state)
            elif domaine in BASCULES and etat.state in ("on", "off"):
                genre = "bascule"
            elif domaine in BOUTONS and self._bouton(etat):
                genre = "bouton"
            elif domaine == "climate" and reglable:
                genre = "consigne"
                a = etat.attributes
                ligne.update(n=_reel(a.get("temperature")), min=_reel(a.get("min_temp")), max=_reel(a.get("max_temp")),
                             pas=_reel(a.get("target_temp_step")) or 0.5, unite="°", mesure=_reel(a.get("current_temperature")))
                if ligne["n"] is None:
                    genre = "valeur"
        if domaine == "climate" and genre == "valeur" and (m := _reel(etat.attributes.get("current_temperature"))) is not None:
            ligne["valeur"] = _virgule(self.hass, f"{m:g}\u00a0°")
        ligne["genre"] = genre if self.piloter else "valeur"
        if genre != "valeur" and self.piloter:
            action = carte.get("tap_action")
            if isinstance(action, dict) and action.get("confirmation"):
                ligne["confirmer"] = True
            self.entites[ligne["cle"]] = (eid, genre)
        self.ajouter(ligne)

    @staticmethod
    def _bouton(etat: State) -> bool:
        return etat.domain == "input_button" or etat.attributes.get("device_class") not in ("restart", "update")

    # -------------------------------------------------------------- Cartes

    def carte(self, c: Any, profondeur: int = 0) -> None:
        if not isinstance(c, dict) or profondeur > PROFONDEUR_MAX or not _montree(self.hass, c, self.utilisateur):
            return
        genre = str(c.get("type") or "")
        if genre == "conditional":
            if all(_vraie(self.hass, x, self.utilisateur) for x in c.get("conditions") or []):
                self.carte(c.get("card"), profondeur + 1)
            return
        if genre in IGNOREES:
            return
        if genre == "heading":
            self.titre(c.get("heading"))
            for b in c.get("badges") or []:
                if isinstance(b, dict) and b.get("type", "entity") == "entity" and _montree(self.hass, b, self.utilisateur):
                    self.entite(b, False, lire=True)
            return
        if genre == "markdown":
            self.note(_modele(self.hass, c.get("content"), c, self.utilisateur))
            return
        if genre in COURBES or (genre.startswith("custom:") and "graph" in genre):
            self._courbe(c)
            return
        if genre in ("entities", "glance"):
            self._liste(c, genre == "entities")
            return
        dedans = c.get("cards") if isinstance(c.get("cards"), list) else [c["card"]] if isinstance(c.get("card"), dict) else None
        if dedans is not None:
            for x in dedans:
                self.carte(x, profondeur + 1)
            return
        if genre in ("custom:mushroom-template-card", "custom:mushroom-title-card"):
            self._mushroom(c)
            return
        if c.get("entity"):
            options = [x.get("type") for x in c.get("features") or [] if isinstance(x, dict)]
            reglable = genre in REGLANTES or bool({"numeric-input", "select-options", "target-temperature"} & set(options))
            avant = self.n
            self.entite(c, reglable)
            if self.n > avant and (genre == "gauge" or "bar-gauge" in options):
                self._jauge(c)
            return
        self.autres += 1

    def _jauge(self, c: dict[str, Any]) -> None:
        ligne = self.sections[-1]["lignes"][-1]
        reglage = next((x for x in c.get("features") or [] if isinstance(x, dict) and x.get("type") == "bar-gauge"), c)
        etat = self.hass.states.get(c["entity"])
        n, bas, haut = _reel(etat.state), _reel(reglage.get("min")) or 0.0, _reel(reglage.get("max"))
        haut = 100.0 if haut is None else haut
        if n is not None and haut > bas:
            ligne["part"] = round(max(0.0, min(1.0, (n - bas) / (haut - bas))), 3)

    def _mushroom(self, c: dict[str, Any]) -> None:
        haut = _modele(self.hass, c.get("primary") or c.get("title"), c, self.utilisateur)
        bas = _modele(self.hass, c.get("secondary") or c.get("subtitle"), c, self.utilisateur)
        eid = str(c.get("entity") or "")
        if _ENTITE.match(eid) and self.hass.states.get(eid) is not None:
            action = (c.get("tap_action") or {}).get("action") if isinstance(c.get("tap_action"), dict) else ""
            if eid.split(".", 1)[0] in (*BASCULES, *BOUTONS) and action != "toggle":
                self.ajouter({"genre": "valeur", "cle": ep.cle(eid), "nom": nu(haut)[:60], "valeur": nu(bas)[:200], "la": True,
                              "allume": self.hass.states.get(eid).state == "on"})
            else:
                self.entite(c, False, haut, bas)
        elif bas and nu(haut):
            self.ajouter({"genre": "valeur", "cle": "", "nom": nu(haut)[:60], "valeur": nu(bas)[:200], "la": True, "allume": False})
        else:
            self.note(haut)

    def _liste(self, c: dict[str, Any], reglable: bool) -> None:
        if c.get("title"):
            self.ajouter({"genre": "titre", "texte": nu(str(c["title"]))[:60]})
        for x in c.get("entities") or []:
            x = {"entity": x} if isinstance(x, str) else x
            if not isinstance(x, dict):
                continue
            if x.get("type") == "section" and x.get("label"):
                self.ajouter({"genre": "titre", "texte": nu(str(x["label"]))[:60]})
            elif x.get("type") == "conditional":
                if all(_vraie(self.hass, y, self.utilisateur) for y in x.get("conditions") or []) and isinstance(x.get("row"), dict):
                    self.entite(x["row"], reglable)
            elif x.get("entity") and _montree(self.hass, x, self.utilisateur):
                self.entite(x, reglable)

    def _courbe(self, c: dict[str, Any]) -> None:
        series = []
        for x in [*(c.get("entities") or []), *(c.get("series") or []), *([c["entity"]] if c.get("entity") else [])]:
            x = {"entity": x} if isinstance(x, str) else x
            if not isinstance(x, dict) or x.get("filters") and any("({" in str(f) for f in x["filters"]):
                continue  # une courbe calculée par du code de la carte : on ne la devine pas
            eid = str(x.get("entity") or "")
            etat = self.hass.states.get(eid) if _ENTITE.match(eid) else None
            if etat is None or (etat.state not in ep.ABSENTS and _reel(etat.state) is None):
                continue
            if eid not in [s[0] for s in series]:
                series.append((eid, str(x.get("name") or etat.name)[:40]))
        if not series:
            self.autres += 1
            return
        heures = _reel(c.get("hours_to_show")) or (_reel(c.get("days_to_show")) or 0) * 24 or 24
        mesure = str((c.get("stat_types") or [""])[0]) if isinstance(c.get("stat_types"), list) else str(c.get("stat_types") or "")
        ligne = {"genre": "courbe", "titre": nu(str(c.get("title") or ""))[:60], "series": []}
        self.ajouter(ligne)
        self.courbes.append((ligne, int(max(1, min(HEURES_MAX, heures))), series[:SERIES_MAX],
                             mesure if c.get("type") == "statistics-graph" else ""))


# ------------------------------------------------------------------ Courbes


def _relever(hass: HomeAssistant, series: list[str], heures: int, mesure: str) -> dict[str, list[list[float]]]:
    """Dans le fil du recorder. {entité: [[secondes, valeur], …]}, cent vingt points au plus par courbe."""
    from homeassistant.components.recorder.history import get_significant_states
    from homeassistant.components.recorder.statistics import statistics_during_period

    debut = dt_util.utcnow() - timedelta(hours=heures)
    sortie: dict[str, list[list[float]]] = {}
    if mesure or heures > 72:
        genre = mesure if mesure in ("mean", "min", "max", "state", "change", "sum") else "mean"
        periode = "day" if mesure and heures > 72 else "hour"
        lignes = statistics_during_period(hass, debut, None, set(series), periode, None, {genre, "state", "max"})
        for eid, xs in lignes.items():
            sortie[eid] = [[x["start"], float(v)] for x in xs
                           if (v := next((x.get(g) for g in (genre, "state", "max") if x.get(g) is not None), None)) is not None]
    manquent = [s for s in series if not sortie.get(s)] if heures <= 72 else []
    if manquent:
        for eid, etats in get_significant_states(hass, debut, None, manquent, significant_changes_only=False,
                                                 minimal_response=False, no_attributes=True).items():
            sortie[eid] = [[e.last_updated.timestamp(), n] for e in etats if isinstance(e, State) and (n := _reel(e.state)) is not None]
    return {k: _alleger(v) for k, v in sortie.items()}


def _alleger(points: list[list[float]]) -> list[list[float]]:
    """La moyenne par tranche de temps égale : une courbe courte garde ses points."""
    if len(points) <= POINTS_MAX:
        return [[round(t), round(v, 3)] for t, v in points]
    debut, fin = points[0][0], points[-1][0]
    pas = max(1.0, (fin - debut) / POINTS_MAX)
    tas: dict[int, list[float]] = {}
    for t, v in points:
        tas.setdefault(int((t - debut) / pas), []).append(v)
    return [[round(debut + (i + 0.5) * pas), round(sum(v) / len(v), 3)] for i, v in sorted(tas.items())]


async def _tracer(hass: HomeAssistant, page: _Page) -> None:
    if not page.courbes or "recorder" not in hass.config.components:
        for ligne, *_r in page.courbes:
            ligne["vide"] = True
        return
    from homeassistant.components.recorder import get_instance

    garde = hass.data.setdefault(_COURBES, {})
    maintenant = time.monotonic()
    for k in [k for k, v in garde.items() if maintenant - v[0] > COURBES_S]:
        del garde[k]
    for ligne, heures, series, mesure in page.courbes:
        cle = (heures, mesure, tuple(e for e, _n in series))
        if cle not in garde:
            try:
                garde[cle] = (maintenant, await get_instance(hass).async_add_executor_job(
                    _relever, hass, [e for e, _n in series], heures, mesure))
            except Exception as err:  # noqa: BLE001 - une courbe illisible n'emporte pas la page
                _LOGGER.warning("Page : courbe illisible (%s)", type(err).__name__)
                garde[cle] = (maintenant, {})
        points = garde[cle][1]
        ligne["heures"] = heures
        ligne["barres"] = bool(mesure and heures > 72)
        for eid, nom in series:
            if points.get(eid):
                etat = hass.states.get(eid)
                ligne["series"].append({"nom": nom, "unite": str(etat.attributes.get("unit_of_measurement") or "") if etat else "",
                                        "points": points[eid]})
        ligne["vide"] = not ligne["series"]


# ------------------------------------------------------------------ Lire une page, et la régler


async def _lire(hass: HomeAssistant, store, pc: dict[str, Any], page: str, vue: str, piloter: bool):
    """(page lue, les vues, la vue, le titre). ep.Refus si ce tableau n'est pas choisi ou pas ouvert à cette personne."""
    tableau = _tableaux(hass).get(page) if page in (store.fenetre_pc.get("pages") or []) else None
    utilisateur = await compte(hass, pc)
    if tableau is None or not _ouvert(tableau, utilisateur):
        raise ep.Refus("espace.inconnu", 404)
    try:
        config = await tableau.async_load(False)
    except HomeAssistantError as err:
        raise ep.Refus("espace.inconnu", 404) from err
    vues = [(str(v.get("path") or i), v) for i, v in enumerate(config.get("views") or [])
            if isinstance(v, dict) and _vue_ouverte(v, utilisateur) and not v.get("strategy")][:VUES_MAX]
    if not vues:
        raise ep.Refus("espace.inconnu", 404)
    choisie = next((v for v in vues if v[0] == vue), vues[0])
    lue = _Page(hass, utilisateur, piloter)
    v = choisie[1]
    for b in v.get("badges") or []:
        if isinstance(b, dict) and b.get("entity") and _montree(hass, b, utilisateur):
            lue.entite(b, False, lire=True)
    for section in v.get("sections") or []:
        if not isinstance(section, dict) or not _montree(hass, section, utilisateur):
            continue
        avant = len(lue.sections)
        if section.get("title"):
            lue.titre(section["title"])
        for c in section.get("cards") or []:
            if len(lue.sections) == avant and not (isinstance(c, dict) and c.get("type") == "heading"):
                lue.sections.append({"titre": "", "lignes": []})
            lue.carte(c)
    for c in v.get("cards") or []:
        lue.carte(c)
    lue.sections = [s for s in lue.sections if s["lignes"]]
    return lue, vues, choisie[0], str((tableau.config or {}).get("title") or page)[:40]


async def pour_fenetre(hass: HomeAssistant, store, pc: dict[str, Any], page: str, vue: str, piloter: bool) -> dict[str, Any]:
    lue, vues, choisie, titre = await _lire(hass, store, pc, page, vue, piloter)
    await _tracer(hass, lue)
    return {"id": page, "titre": titre, "vue": choisie, "autres": lue.autres,
            "vues": [{"id": i, "nom": nu(str(v.get("title") or i))[:40]} for i, v in vues], "sections": lue.sections}


GESTES = {"nombre": "nombre", "choisir": "choix", "basculer": "bascule", "appuyer": "bouton", "consigne": "consigne"}


async def _appeler(hass: HomeAssistant, qui: Any | None, domaine: str, service: str, donnees: dict[str, Any]) -> None:
    """Au nom du compte de la personne : le journal de Home Assistant dit qui a réglé, et ses droits à elle comptent."""
    try:
        async with asyncio.timeout(ep.DELAI):
            await hass.services.async_call(domaine, service, donnees, blocking=True,
                                           context=Context(user_id=qui.id) if qui is not None else None)
    except (HomeAssistantError, ValueError, TimeoutError) as err:
        _LOGGER.warning("Page : %s.%s sans effet (%s)", domaine, service, type(err).__name__)
        raise ep.Refus("espace.echec", 502) from err


async def regler(hass: HomeAssistant, store, pc: dict[str, Any], corps: dict[str, Any]) -> str:
    """Un réglage fait sur une page ; rend son nom. ep.Refus sinon."""
    lue, _vues, _vue, _titre = await _lire(hass, store, pc, str(corps.get("page") or ""), str(corps.get("vue") or ""), True)
    eid, genre = lue.entites.get(str(corps.get("appareil") or ""), ("", ""))
    if not eid or GESTES.get(str(corps.get("geste") or "")) != genre:
        raise ep.Refus("espace.inconnu", 404)
    qui = await compte(hass, pc)
    etat, domaine = hass.states.get(eid), eid.split(".", 1)[0]
    if genre in ("nombre", "consigne"):
        n = None if isinstance(corps.get("valeur"), bool) else _reel(corps.get("valeur"))
        bas, haut = (_reel(etat.attributes.get(k)) for k in (("min", "max") if genre == "nombre" else ("min_temp", "max_temp")))
        if n is None:
            raise ep.Refus("espace.inconnu", 400)
        if (bas is not None and n < bas - 1e-6) or (haut is not None and n > haut + 1e-6):
            raise ep.Refus("fenetre.marge", mini=f"{bas:g}" if bas is not None else "–", maxi=f"{haut:g}" if haut is not None else "–")
        if genre == "nombre":
            await _appeler(hass, qui, domaine, "set_value", {"entity_id": eid, "value": round(n, 4)})
        else:
            await _appeler(hass, qui, "climate", "set_temperature", {"entity_id": eid, "temperature": round(n, 2)})
    elif genre == "choix":
        option = str(corps.get("option") or "")
        if option not in [str(o) for o in etat.attributes.get("options") or []]:
            raise ep.Refus("espace.inconnu", 404)
        await _appeler(hass, qui, domaine, "select_option", {"entity_id": eid, "option": option})
    elif genre == "bascule":
        await _appeler(hass, qui, domaine, "turn_on" if corps.get("valeur") else "turn_off", {"entity_id": eid})
    else:
        await _appeler(hass, qui, domaine, "press", {"entity_id": eid})
    return str(etat.name)

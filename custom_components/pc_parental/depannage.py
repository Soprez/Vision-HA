"""Dépannage à distance d'un appareil Windows, par l'agent PC.

Le but : qu'un administrateur de Home Assistant (ou Claude, par le MCP de Home Assistant) puisse lancer une commande
PowerShell ou un diagnostic prédéfini sur un PC de la maison et en lire la sortie, sans rien ouvrir sur le PC.

Le transport est celui qui existe déjà : l'agent interroge Home Assistant avec l'identifiant et le secret de son
appareil (http.py). Rien n'écoute sur le PC, rien ne sort de Home Assistant.

Garde-fous :

- fermé par défaut, ouvert appareil par appareil (`pc_parental.depannage_autoriser`), pour une durée bornée
  (240 min au plus) ; `pc_parental.depannage_arreter` le referme, un redémarrage de Home Assistant aussi (les
  sessions ne sont jamais enregistrées sur le disque) ;
- services réservés aux administrateurs (service_admin) ;
- chaque ouverture, fermeture et commande est écrite dans le journal de Home Assistant (WARNING) et annoncée sur le
  bus (`pc_parental_depannage`, donc dans le journal de bord) ; l'agent la note aussi dans `depannage.log` sur le PC ;
- une notification persistante dans Home Assistant tant qu'une session est ouverte, une notification Windows sur le
  PC à l'ouverture et à la fermeture ;
- une commande n'est remise qu'à l'appareil visé, seulement pendant la session, et seulement à l'agent qui
  présente le secret de cet appareil.

Échange avec l'agent (contrat) :

- au relevé (`/api/pc_parental/poll`), la réponse porte `depannage: {"actif": bool, "jusqua": horodatage}` ;
- tant que `actif` est vrai, l'agent appelle `/api/pc_parental/depannage` toutes les 2 s avec
  `{"id", "secret", "resultats": [{"id", "etat", "code", "sortie", "erreur", "duree_s"}]}` ;
  la réponse : `{"actif", "jusqua", "ordres": [{"id", "script", "delai"}], "acquittes": [ids]}`. Un ordre est
  redonné tant que son résultat n'est pas arrivé (l'agent ne lance jamais deux fois le même identifiant) ; un
  résultat est renvoyé par l'agent tant qu'il n'est pas acquitté.

Captures d'écran (2.5.12.37, agent 1.99.0) : seulement si la session a été ouverte avec `captures: true`. Le relevé
et l'échange portent alors `captures: true` (l'agent affiche un témoin sur l'écran tant que c'est permis) ; un ordre
de capture porte `type: "capture"` et `ecran` (« actif », « tous » ou un numéro) au lieu d'un script. L'agent rend
`image` (JPEG en base64) avec `largeur` et `hauteur`. Le script du témoin (depannage_temoin/temoin.ps1) part dans l'échange (`temoin_script`, avec
`temoin_empreinte`) tant que l'agent ne renvoie pas la même empreinte dans `temoin`. L'image reste en mémoire, dans l'entité image « Capture du
dépannage » (cachée), et disparaît à la fermeture de la session ou au bout de 15 minutes. Jamais sur le disque.
"""

from __future__ import annotations

import asyncio
import base64
import binascii
import collections
import hashlib
import logging
import pathlib
import secrets
import time
from typing import Any, Callable

import voluptuous as vol
from aiohttp import web

from homeassistant.components import persistent_notification
from homeassistant.components.http import HomeAssistantView
from homeassistant.core import HomeAssistant, ServiceCall, ServiceResponse, SupportsResponse
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import config_validation as cv

from . import textes
from .const import DOMAIN, PRODUIT
from .entity import service_admin

_LOGGER = logging.getLogger(__name__)

URL_DEPANNAGE = "/api/pc_parental/depannage"
EVENEMENT = f"{DOMAIN}_depannage"
CLE = f"{DOMAIN}_depannage"
DOSSIER_DIAGNOSTICS = pathlib.Path(__file__).parent / "depannage_diagnostics"
# Le témoin des captures, lancé par l'agent dans la session de l'utilisateur. Envoyé à l'agent au premier échange
# d'une session avec captures (et quand il change), jamais intégré à l'agent : si un antivirus s'en méfie, seul le
# témoin est bloqué, l'agent continue.
FICHIER_TEMOIN = pathlib.Path(__file__).parent / "depannage_temoin" / "temoin.ps1"

DUREE_DEFAUT_MIN = 60
DUREE_MAX_MIN = 240
DELAI_DEFAUT_S = 60
DELAI_MAX_S = 900
ATTENTE_DEFAUT_S = 90
ATTENTE_MAX_S = 300
MARGE_TRANSPORT_S = 45  # au-delà du délai d'exécution : le temps que l'agent prenne l'ordre et rende le résultat
SCRIPT_MAX = 20_000
SORTIE_MAX = 60_000
JOURNAL_MAX = 200
INTERVALLE_AGENT_S = 2

# Captures d'écran : bornées par session, réduites par l'agent, gardées 15 minutes au plus en mémoire.
CAPTURES_MAX = 20
CAPTURE_DELAI_S = 40
CAPTURE_ATTENTE_DEFAUT_S = 60
CAPTURE_OCTETS_MAX = 4_000_000
CAPTURE_DUREE_S = 900
ECRANS = ("actif", "tous")

# Les diagnostics qui prennent du temps (recherche Windows Update) ont un délai plus long par défaut.
DELAIS_DIAGNOSTICS = {"mises_a_jour": 240, "evenements": 120}

ETATS_FINIS = ("termine", "erreur", "delai_depasse", "expire", "annule")


def _diagnostics_lus() -> dict[str, str]:
    """Les scripts de diagnostic livrés avec l'intégration (un fichier .ps1 par diagnostic)."""
    return {
        f.stem: f.read_text(encoding="utf-8")
        for f in sorted(DOSSIER_DIAGNOSTICS.glob("*.ps1"))
    }


def _temoin_lu() -> str:
    return FICHIER_TEMOIN.read_text(encoding="utf-8")


def _borne(texte: Any, maxi: int) -> str:
    """Un texte borné : le début et surtout la fin (là où sont les erreurs) quand il est trop long."""
    texte = str(texte or "")
    if len(texte) <= maxi:
        return texte
    tete = maxi // 3
    return texte[:tete] + "\n[...]\n" + texte[-(maxi - tete):]


class Depannage:
    """Les sessions de dépannage ouvertes et les commandes en cours, en mémoire seulement."""

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass
        self.diagnostics: dict[str, str] = {}
        self.temoin: str = ""
        # pc_id -> {"jusqua", "par", "debut", "captures", "nb_captures"}
        self.sessions: dict[str, dict[str, Any]] = {}
        # pc_id -> {"octets", "quand", "id", "appareil", "largeur", "hauteur"} : la dernière capture, en mémoire
        self.captures: dict[str, dict[str, Any]] = {}
        self._ecouteurs: list[Callable[[], None]] = []
        # id d'ordre -> ordre ; les plus anciens sortent du journal
        self.ordres: collections.OrderedDict[str, dict[str, Any]] = collections.OrderedDict()
        self._evenements: dict[str, asyncio.Event] = {}

    @property
    def coordinator(self) -> Any:
        """Le coordinateur du moment : Vision se recharge souvent (appareil inscrit, étiquette…), les sessions
        de dépannage, elles, vivent à côté et survivent au rechargement."""
        entrees = list(self.hass.data.get(DOMAIN, {}).values())
        if not entrees:
            raise HomeAssistantError(textes.t("commun.pas_charge", textes.ha(self.hass), produit=PRODUIT))
        return entrees[0]

    # ----------------------------------------------------------------- Sessions

    def _nom(self, pc_id: str) -> str:
        pc = self.coordinator.store.get(pc_id) or {}
        return str(pc.get("name") or pc_id)

    def actif(self, pc_id: str) -> dict[str, Any] | None:
        """La session de cet appareil si elle est ouverte ; une session échue est refermée ici."""
        session = self.sessions.get(pc_id)
        if session is None:
            return None
        if time.time() >= float(session["jusqua"]):
            self.arreter(pc_id, "")
            return None
        return session

    def autoriser(self, pc_id: str, minutes: int, par: str, captures: bool = False) -> dict[str, Any]:
        maintenant = time.time()
        precedente = self.sessions.get(pc_id) or {}
        session = {"jusqua": maintenant + 60 * minutes, "par": par, "debut": maintenant, "captures": bool(captures),
                   # Rouvrir une session ne remet pas le compteur de captures à zéro.
                   "nb_captures": int(precedente.get("nb_captures") or 0) if precedente else 0}
        self.sessions[pc_id] = session
        nom = self._nom(pc_id)
        _LOGGER.warning("%s : dépannage à distance OUVERT sur « %s » pour %s min (par %s, captures d'écran : %s).",
                        PRODUIT, nom, minutes, par or "?", "oui" if captures else "non")
        self.hass.bus.async_fire(EVENEMENT, {"pc": pc_id, "name": nom, "action": "ouvert", "minutes": minutes,
                                            "par": par, "captures": bool(captures)})
        langue = textes.ha(self.hass)
        cle = "depannage.notif_texte_captures" if captures else "depannage.notif_texte"
        persistent_notification.async_create(
            self.hass,
            textes.t(cle, langue, nom=nom, heure=textes.heure(session["jusqua"], langue)),
            title=textes.t("depannage.notif_titre", langue),
            notification_id=f"{DOMAIN}_depannage_{pc_id}",
        )
        return session

    def arreter(self, pc_id: str, par: str) -> bool:
        session = self.sessions.pop(pc_id, None)
        for ordre in self.ordres.values():
            if ordre["pc"] == pc_id and ordre["etat"] not in ETATS_FINIS:
                self._finir(ordre, "annule", {})
        persistent_notification.async_dismiss(self.hass, f"{DOMAIN}_depannage_{pc_id}")
        self.effacer_capture(pc_id)
        if session is None:
            return False
        nom = self._nom(pc_id)
        _LOGGER.warning("%s : dépannage à distance FERMÉ sur « %s » (%s).", PRODUIT, nom, par or "durée écoulée")
        self.hass.bus.async_fire(EVENEMENT, {"pc": pc_id, "name": nom, "action": "ferme", "par": par})
        return True

    def pour_releve(self, pc: dict[str, Any]) -> dict[str, Any]:
        """Ce que le relevé de l'agent porte : la session est-elle ouverte, et jusqu'à quand."""
        session = self.actif(str(pc.get("id") or ""))
        if session is None:
            return {"actif": False}
        return {"actif": True, "jusqua": int(session["jusqua"]), "intervalle": INTERVALLE_AGENT_S,
                "captures": bool(session.get("captures"))}

    # ----------------------------------------------------------------- Captures

    def ecouter(self, rappel: Callable[[], None]) -> Callable[[], None]:
        """L'entité image se fait prévenir quand une capture arrive ou s'efface."""
        self._ecouteurs.append(rappel)

        def _retirer() -> None:
            if rappel in self._ecouteurs:
                self._ecouteurs.remove(rappel)

        return _retirer

    def _signaler(self) -> None:
        for rappel in list(self._ecouteurs):
            try:
                rappel()
            except Exception:  # noqa: BLE001 - une entité en panne ne bloque pas le dépannage
                _LOGGER.exception("%s : dépannage, entité de capture", PRODUIT)

    def effacer_capture(self, pc_id: str | None = None) -> None:
        """Oublie la capture d'un appareil (fin de session), ou toutes celles qui ont plus de 15 minutes."""
        if pc_id is not None:
            if self.captures.pop(pc_id, None) is not None:
                self._signaler()
            return
        limite = time.time() - CAPTURE_DUREE_S
        vieilles = [p for p, c in self.captures.items() if c["quand"] < limite]
        for p in vieilles:
            del self.captures[p]
        if vieilles:
            self._signaler()

    def derniere_capture(self) -> dict[str, Any] | None:
        """La capture la plus récente encore valable, tous appareils confondus."""
        self.effacer_capture()
        if not self.captures:
            return None
        return max(self.captures.values(), key=lambda c: c["quand"])

    def _garder_capture(self, ordre: dict[str, Any], resultat: dict[str, Any]) -> str | None:
        """Vérifie l'image rendue par l'agent et la garde en mémoire. Rend une erreur lisible, ou None."""
        brut = resultat.get("image")
        if not brut:
            # Un agent antérieur à 1.99.0 ne connaît pas les captures : il a lancé un script vide (agent_sans_capture).
            # Les erreurs sont des codes, décrits dans docs/depannage.md.
            return str(resultat.get("erreur") or "") or "agent_sans_capture"
        try:
            octets = base64.b64decode(str(brut), validate=True)
        except (binascii.Error, ValueError):
            return "image_illisible"
        if len(octets) > CAPTURE_OCTETS_MAX or octets[:3] != b"\xff\xd8\xff":
            return "image_refusee"
        session = self.sessions.get(ordre["pc"])
        if session is None:
            return "session_fermee"

        def _entier(cle: str) -> int | None:
            try:
                return int(resultat.get(cle))
            except (TypeError, ValueError):
                return None

        self.captures[ordre["pc"]] = {
            "octets": octets, "quand": time.time(), "id": ordre["id"], "appareil": ordre["appareil"],
            "largeur": _entier("largeur"), "hauteur": _entier("hauteur"),
        }
        ordre["largeur"], ordre["hauteur"] = _entier("largeur"), _entier("hauteur")
        ordre["octets"] = len(octets)
        self._signaler()
        return None

    # ----------------------------------------------------------------- Ordres

    def creer(self, pc_id: str, script: str, delai: int, libelle: str, par: str,
              type_ordre: str = "commande", ecran: str = "") -> dict[str, Any]:
        ordre = {
            "id": secrets.token_hex(6),
            "type": type_ordre,
            "ecran": ecran,
            "pc": pc_id,
            "appareil": self._nom(pc_id),
            "libelle": libelle,
            "script": script,
            "delai": delai,
            "cree": time.time(),
            "par": par,
            "etat": "en_attente",
            "remis": None,
            "fini": None,
            "code": None,
            "sortie": "",
            "erreur": "",
            "duree_s": None,
        }
        self.ordres[ordre["id"]] = ordre
        self._evenements[ordre["id"]] = asyncio.Event()
        while len(self.ordres) > JOURNAL_MAX:
            ancien, _ = self.ordres.popitem(last=False)
            self._evenements.pop(ancien, None)
        _LOGGER.warning("%s : dépannage, commande %s envoyée à « %s » (par %s, délai %s s) : %s", PRODUIT,
                        ordre["id"], ordre["appareil"], par or "?", delai, libelle)
        self.hass.bus.async_fire(EVENEMENT, {"pc": pc_id, "name": ordre["appareil"], "action": "commande",
                                            "commande": ordre["id"], "libelle": libelle[:200], "par": par})
        return ordre

    def _finir(self, ordre: dict[str, Any], etat: str, resultat: dict[str, Any]) -> None:
        ordre["etat"] = etat
        ordre["fini"] = time.time()
        if resultat and ordre.get("type") == "capture" and etat == "termine":
            if (probleme := self._garder_capture(ordre, resultat)) is not None:
                etat = ordre["etat"] = "erreur"
                resultat = {**resultat, "erreur": probleme}
        # Jamais l'image dans le journal des commandes : elle ne vit que dans self.captures.
        resultat = {k: v for k, v in resultat.items() if k != "image"}
        if resultat:
            try:
                ordre["code"] = int(resultat.get("code")) if resultat.get("code") is not None else None
            except (TypeError, ValueError):
                ordre["code"] = None
            ordre["sortie"] = _borne(resultat.get("sortie"), SORTIE_MAX)
            ordre["erreur"] = _borne(resultat.get("erreur"), SORTIE_MAX)
            try:
                ordre["duree_s"] = round(float(resultat.get("duree_s")), 1)
            except (TypeError, ValueError):
                ordre["duree_s"] = None
        if etat in ("termine", "erreur", "delai_depasse"):
            _LOGGER.warning("%s : dépannage, commande %s sur « %s » : %s (code %s, %s s).", PRODUIT, ordre["id"],
                            ordre["appareil"], etat, ordre["code"], ordre["duree_s"])
        if (evenement := self._evenements.get(ordre["id"])) is not None:
            evenement.set()

    def _expirer(self) -> None:
        maintenant = time.time()
        for ordre in self.ordres.values():
            if ordre["etat"] in ETATS_FINIS:
                continue
            if maintenant > ordre["cree"] + ordre["delai"] + MARGE_TRANSPORT_S:
                self._finir(ordre, "expire", {})

    def echange(self, pc: dict[str, Any], corps: dict[str, Any]) -> dict[str, Any]:
        """Un passage de l'agent : il rend ses résultats, il reçoit les ordres qui l'attendent."""
        pc_id = str(pc.get("id") or "")
        acquittes: list[str] = []
        for brut in list(corps.get("resultats") or [])[:20]:
            if not isinstance(brut, dict):
                continue
            ident = str(brut.get("id") or "")
            ordre = self.ordres.get(ident)
            if ordre is None or ordre["pc"] != pc_id:
                # Inconnu (redémarrage de HA, journal tourné) : acquitté quand même, sinon l'agent le renverrait
                # sans fin. Jamais celui d'un autre appareil.
                if ordre is None:
                    acquittes.append(ident)
                continue
            acquittes.append(ident)
            if ordre["etat"] in ETATS_FINIS:
                continue
            etat = str(brut.get("etat") or "")
            self._finir(ordre, etat if etat in ("termine", "erreur", "delai_depasse") else "erreur", brut)
        self._expirer()
        session = self.actif(pc_id)
        if session is None:
            return {"actif": False, "ordres": [], "acquittes": acquittes}
        ordres = []
        for ordre in self.ordres.values():
            if ordre["pc"] != pc_id or ordre["etat"] in ETATS_FINIS:
                continue
            if ordre["etat"] == "en_attente":
                ordre["etat"] = "remis"
                ordre["remis"] = time.time()
            envoi = {"id": ordre["id"], "script": ordre["script"], "delai": ordre["delai"]}
            if ordre.get("type") == "capture":
                envoi.update({"type": "capture", "ecran": ordre["ecran"]})
            ordres.append(envoi)
        reponse = {"actif": True, "jusqua": int(session["jusqua"]), "intervalle": INTERVALLE_AGENT_S,
                   "captures": bool(session.get("captures")), "ordres": ordres, "acquittes": acquittes}
        if session.get("captures") and self.temoin:
            empreinte = hashlib.sha256(self.temoin.encode("utf-8")).hexdigest()[:16]
            reponse["temoin_empreinte"] = empreinte
            if str(corps.get("temoin") or "") != empreinte:
                reponse["temoin_script"] = self.temoin
        return reponse

    async def attendre(self, ordre: dict[str, Any], secondes: float) -> None:
        evenement = self._evenements.get(ordre["id"])
        if evenement is None or ordre["etat"] in ETATS_FINIS:
            return
        try:
            await asyncio.wait_for(evenement.wait(), timeout=secondes)
        except TimeoutError:
            pass

    @staticmethod
    def public(ordre: dict[str, Any], avec_sortie: bool = True) -> dict[str, Any]:
        """Un ordre tel que le service le rend (le script complet seulement s'il est court)."""
        rendu = {k: ordre[k] for k in ("id", "appareil", "libelle", "etat", "code", "duree_s", "par", "delai")}
        if ordre.get("type") == "capture":
            rendu.update({k: ordre.get(k) for k in ("type", "ecran", "largeur", "hauteur", "octets")})
        rendu["cree"] = _iso(ordre["cree"])
        rendu["fini"] = _iso(ordre["fini"]) if ordre["fini"] else None
        if avec_sortie:
            rendu["sortie"] = ordre["sortie"]
            rendu["erreur"] = ordre["erreur"]
        return rendu


def _iso(horodatage: float) -> str:
    from homeassistant.util import dt as dt_util

    return dt_util.as_local(dt_util.utc_from_timestamp(float(horodatage))).isoformat(timespec="seconds")


# --------------------------------------------------------------------- Vue de l'agent


class DepannageView(HomeAssistantView):
    """L'agent rend ses résultats et prend ses ordres. Même authentification que le relevé : id et secret."""

    url = URL_DEPANNAGE
    name = "api:pc_parental:depannage"
    requires_auth = False

    def __init__(self, hass: HomeAssistant) -> None:
        self.hass = hass

    async def post(self, request: web.Request) -> web.Response:
        try:
            corps: dict[str, Any] = await request.json()
        except ValueError:
            return self.json({"ok": False, "error": "json"}, status_code=400)
        entrees = list(self.hass.data.get(DOMAIN, {}).values())
        coord = entrees[0] if entrees else None
        gestion: Depannage | None = self.hass.data.get(CLE)
        if coord is None or gestion is None:
            return self.json({"ok": False, "error": "loading"}, status_code=503)
        pc = coord.store.by_secret(str(corps.get("id") or ""), str(corps.get("secret") or ""))
        if pc is None:
            return self.json({"ok": False, "error": "auth"}, status_code=401)
        return self.json({"ok": True, **gestion.echange(pc, corps)})


# --------------------------------------------------------------------- Services

SERVICE_AUTORISER = "depannage_autoriser"
SERVICE_ARRETER = "depannage_arreter"
SERVICE_EXECUTER = "depannage_executer"
SERVICE_RESULTAT = "depannage_resultat"
SERVICE_CAPTURE = "depannage_capture"
UNIQUE_ID_CAPTURE = f"{DOMAIN}_capture_depannage"


def gestion(hass: HomeAssistant) -> Depannage | None:
    return hass.data.get(CLE)


async def async_installer(hass: HomeAssistant) -> Depannage:
    """Crée le gestionnaire, la vue de l'agent et les cinq services, une seule fois : un rechargement de Vision
    garde les sessions ouvertes (seul un redémarrage de Home Assistant les ferme)."""
    if (deja := hass.data.get(CLE)) is not None:
        return deja
    g0 = Depannage(hass)
    g0.diagnostics = await hass.async_add_executor_job(_diagnostics_lus)
    g0.temoin = await hass.async_add_executor_job(_temoin_lu)
    hass.data[CLE] = g0
    hass.http.register_view(DepannageView(hass))

    def _gestion() -> Depannage:
        return g0

    def _appareil(g: Depannage, nom: str) -> dict[str, Any]:
        store = g.coordinator.store
        pc_id = store.by_name(nom) or (nom if store.get(nom) else None)
        lg = textes.ha(hass)
        if pc_id is None:
            connus = ", ".join(store.names()) or textes.t("init.aucun", lg)
            raise HomeAssistantError(textes.t("init.appareil_introuvable", lg, nom=nom, connus=connus))
        pc = store.get(pc_id)
        if str(pc.get("platform") or "") == "android":
            raise HomeAssistantError(textes.t("depannage.pas_windows", lg, nom=pc.get("name") or pc_id))
        return pc

    async def _qui(call: ServiceCall) -> str:
        if call.context.user_id:
            utilisateur = await hass.auth.async_get_user(call.context.user_id)
            if utilisateur is not None:
                return utilisateur.name or utilisateur.id
        return "automatisation"

    async def _autoriser(call: ServiceCall) -> ServiceResponse:
        g = _gestion()
        pc = _appareil(g, call.data["pc"])
        session = g.autoriser(pc["id"], int(call.data["minutes"]), await _qui(call), bool(call.data["captures"]))
        return {"appareil": pc.get("name"), "actif": True, "jusqua": _iso(session["jusqua"]),
                "captures": session["captures"], "diagnostics": sorted(g.diagnostics)}

    async def _arreter(call: ServiceCall) -> ServiceResponse:
        g = _gestion()
        pc = _appareil(g, call.data["pc"])
        return {"appareil": pc.get("name"), "ferme": g.arreter(pc["id"], await _qui(call))}

    async def _executer(call: ServiceCall) -> ServiceResponse:
        g = _gestion()
        pc = _appareil(g, call.data["pc"])
        lg = textes.ha(hass)
        commande = str(call.data.get("commande") or "").strip()
        diagnostic = str(call.data.get("diagnostic") or "").strip()
        if bool(commande) == bool(diagnostic):
            raise HomeAssistantError(textes.t("depannage.commande_ou_diagnostic", lg))
        if diagnostic and diagnostic not in g.diagnostics:
            raise HomeAssistantError(textes.t("depannage.diagnostic_inconnu", lg, nom=diagnostic,
                                              connus=", ".join(sorted(g.diagnostics))))
        if g.actif(pc["id"]) is None:
            raise HomeAssistantError(textes.t("depannage.pas_autorise", lg, nom=pc.get("name") or pc["id"]))
        script = g.diagnostics[diagnostic] if diagnostic else commande
        if len(script) > SCRIPT_MAX:
            raise HomeAssistantError(textes.t("depannage.trop_long", lg, maxi=SCRIPT_MAX))
        delai = int(call.data.get("delai") or DELAIS_DIAGNOSTICS.get(diagnostic, DELAI_DEFAUT_S))
        libelle = f"[{diagnostic}]" if diagnostic else commande
        ordre = g.creer(pc["id"], script, min(delai, DELAI_MAX_S), libelle[:500], await _qui(call))
        attente = int(call.data.get("attendre", ATTENTE_DEFAUT_S))
        if attente > 0:
            await g.attendre(ordre, min(attente, ordre["delai"] + MARGE_TRANSPORT_S))
        return Depannage.public(ordre)

    def _entite_capture() -> str | None:
        from homeassistant.helpers import entity_registry as er

        return er.async_get(hass).async_get_entity_id("image", DOMAIN, UNIQUE_ID_CAPTURE)

    async def _capture(call: ServiceCall) -> ServiceResponse:
        g = _gestion()
        pc = _appareil(g, call.data["pc"])
        lg = textes.ha(hass)
        nom = pc.get("name") or pc["id"]
        session = g.actif(pc["id"])
        if session is None:
            raise HomeAssistantError(textes.t("depannage.pas_autorise", lg, nom=nom))
        if not session.get("captures"):
            raise HomeAssistantError(textes.t("depannage.captures_non_autorisees", lg, nom=nom))
        if int(session.get("nb_captures") or 0) >= CAPTURES_MAX:
            raise HomeAssistantError(textes.t("depannage.captures_epuisees", lg, nom=nom, maxi=CAPTURES_MAX))
        ecran = str(call.data["ecran"]).strip().lower()
        session["nb_captures"] = int(session.get("nb_captures") or 0) + 1
        ordre = g.creer(pc["id"], "", CAPTURE_DELAI_S, f"[capture:{ecran}]", await _qui(call),
                        type_ordre="capture", ecran=ecran)
        attente = int(call.data.get("attendre", CAPTURE_ATTENTE_DEFAUT_S))
        if attente > 0:
            await g.attendre(ordre, min(attente, ordre["delai"] + MARGE_TRANSPORT_S))
        rendu = Depannage.public(ordre)
        rendu["entite"] = _entite_capture()
        rendu["restantes"] = CAPTURES_MAX - int(session.get("nb_captures") or 0)
        return rendu

    async def _resultat(call: ServiceCall) -> ServiceResponse:
        g = _gestion()
        g._expirer()
        ident = str(call.data.get("id") or "").strip()
        if ident:
            ordre = g.ordres.get(ident)
            if ordre is None:
                raise HomeAssistantError(textes.t("depannage.ordre_inconnu", textes.ha(hass), id=ident))
            attente = int(call.data.get("attendre") or 0)
            if attente > 0:
                await g.attendre(ordre, min(attente, ATTENTE_MAX_S))
            return Depannage.public(ordre)
        filtre = None
        if call.data.get("pc"):
            filtre = _appareil(g, call.data["pc"])["id"]
        sessions = {
            g._nom(pc_id): _iso(s["jusqua"]) for pc_id in list(g.sessions) if (s := g.actif(pc_id)) is not None
        }
        derniers = [Depannage.public(o, avec_sortie=False) for o in reversed(g.ordres.values())
                    if filtre is None or o["pc"] == filtre][:30]
        return {"sessions": sessions, "diagnostics": sorted(g.diagnostics), "commandes": derniers}

    service_admin(hass, SERVICE_AUTORISER, _autoriser, schema=vol.Schema({
        vol.Required("pc"): cv.string,
        vol.Optional("minutes", default=DUREE_DEFAUT_MIN): vol.All(vol.Coerce(int), vol.Range(min=5, max=DUREE_MAX_MIN)),
        vol.Optional("captures", default=False): cv.boolean,
    }), supports_response=SupportsResponse.OPTIONAL)
    service_admin(hass, SERVICE_ARRETER, _arreter, schema=vol.Schema({
        vol.Required("pc"): cv.string,
    }), supports_response=SupportsResponse.OPTIONAL)
    service_admin(hass, SERVICE_EXECUTER, _executer, schema=vol.Schema({
        vol.Required("pc"): cv.string,
        vol.Optional("commande"): cv.string,
        vol.Optional("diagnostic"): cv.string,
        vol.Optional("delai"): vol.All(vol.Coerce(int), vol.Range(min=5, max=DELAI_MAX_S)),
        vol.Optional("attendre", default=ATTENTE_DEFAUT_S): vol.All(vol.Coerce(int), vol.Range(min=0, max=ATTENTE_MAX_S)),
    }), supports_response=SupportsResponse.ONLY)
    service_admin(hass, SERVICE_CAPTURE, _capture, schema=vol.Schema({
        vol.Required("pc"): cv.string,
        vol.Optional("ecran", default="actif"): vol.All(
            cv.string, vol.Lower, vol.Any(vol.In(ECRANS), vol.Match(r"^[1-9]$"))),
        vol.Optional("attendre", default=CAPTURE_ATTENTE_DEFAUT_S): vol.All(
            vol.Coerce(int), vol.Range(min=0, max=ATTENTE_MAX_S)),
    }), supports_response=SupportsResponse.ONLY)
    service_admin(hass, SERVICE_RESULTAT, _resultat, schema=vol.Schema({
        vol.Optional("id"): cv.string,
        vol.Optional("pc"): cv.string,
        vol.Optional("attendre", default=0): vol.All(vol.Coerce(int), vol.Range(min=0, max=ATTENTE_MAX_S)),
    }), supports_response=SupportsResponse.ONLY)
    return g0

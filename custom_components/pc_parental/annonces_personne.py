"""2.5.12.102 : « Il y a du nouveau » : un message, une seule fois par nouveauté et par personne.

« Quoi de neuf » (nouveautes.py) dresse la liste des changements de chaque version ; ici, seules les nouveautés faites
pour la personne elle-même (un nouvel espace, une nouvelle fonction) lui valent un message. Elles se déclarent dans la
note de version (docs/nouveautes.md) :

    "annonce": {"lien": "espace", "agent": "1.121.0", "appli": "1.124.0", "texte": {"fr": "…", "en": "…", …}}

`agent` : la version de l'agent PC qui sait ouvrir la nouveauté ; `appli` (2.5.12.118) : celle de l'application sur
téléphone ou tablette. Sans l'une des deux, l'annonce ne concerne pas ces appareils-là.

Le message part par le même chemin que `pc_parental.envoyer`, au relevé d'un appareil de la personne, quand il sait
ouvrir la nouveauté et qu'il n'est pas fermé. Plusieurs annonces en retard : la plus récente seulement, jamais une
rafale. Un appareil partagé, celui d'un Décideur ou d'une personne sans espace réglé ne reçoit rien, une télé non plus.
"""
from __future__ import annotations

import logging
from typing import Any

from homeassistant.core import HomeAssistant

from . import ecran_personne, espace_personne, matrice, modules, nouveautes, roles, textes

_LOGGER = logging.getLogger(__name__)

LIENS = ("espace",)
EXPIRE_MINUTES = 7 * 24 * 60


def genre(pc: dict[str, Any]) -> str:
    """La clé de l'annonce qui parle à cet appareil ; vide pour une télé, l'écran de tout le monde."""
    return {"pc": "agent", "telephone": "appli", "tablette": "appli"}.get(matrice.type_appareil(pc), "")


def _cle_vue(personne: str, cle: str) -> str:
    # Les PC d'abord : leur clé reste celle d'avant.
    return personne if cle == "agent" else f"{personne}#{cle}"


def derniere(hass: HomeAssistant, cle: str = "agent") -> tuple[str, dict[str, Any]] | None:
    """La plus récente version installée qui porte une annonce pour ce genre d'appareil."""
    notes = hass.data.get(nouveautes._CACHE) or {}
    courante = nouveautes.cle_version(nouveautes.COURANTE) or ()
    versions = [v for v, n in notes.items() if isinstance(n.get("annonce"), dict)
                and n["annonce"].get("lien") in LIENS and n["annonce"].get(cle)
                and (nouveautes.cle_version(v) or ()) <= courante]
    if not versions:
        return None
    v = max(versions, key=lambda x: nouveautes.cle_version(x) or ())
    return v, notes[v]["annonce"]


def a_annoncer(hass: HomeAssistant, store, pc: dict[str, Any], etat: dict[str, Any]) -> tuple[str, dict[str, Any]] | None:
    personne = str(pc.get("person") or "")
    cle = genre(pc)
    trouvee = derniere(hass, cle) if cle else None
    if trouvee is None or not espace_personne.seul(store, pc) or etat.get("locked"):
        return None
    if modules.coupe(store, "messages") or roles.a(store, pc, "gerer") or not ecran_personne.reglage(store, personne):
        return None
    version, annonce = trouvee
    # Une annonce qui vaut pour les deux genres ne se lit qu'une fois, sur le premier appareil allumé.
    vue = max(nouveautes.cle_version(store.annonces_vues.get(_cle_vue(personne, c))) or ()
              for c in ("agent", "appli") if c == cle or annonce.get(c))
    if (nouveautes.cle_version(version) or ()) <= vue:
        return None
    installee = nouveautes.cle_version((pc.get("agent") or {}).get("version")) or ()
    if installee < (nouveautes.cle_version(annonce.get(cle)) or ()):
        return None  # cet appareil n'a pas encore la nouveauté : il se met à jour d'abord
    return trouvee


async def pour_releve(hass: HomeAssistant, coord, pc: dict[str, Any], etat: dict[str, Any]) -> bool:
    """Envoie l'annonce que la personne de cet appareil n'a pas encore eue. Vrai si un message est parti."""
    from . import messages

    await nouveautes.charger(hass)
    trouvee = a_annoncer(hass, coord.store, pc, etat)
    if trouvee is None:
        return False
    version, annonce = trouvee
    langue = textes.pour(hass, pc)
    # Notée avant l'envoi : deux relevés rapprochés, ou deux appareils, n'en font qu'un message.
    coord.store.annonces_vues[_cle_vue(str(pc["person"]), genre(pc))] = version
    await messages.async_envoyer(hass, coord, {
        "pc": pc["name"], "titre": textes.t("annonce.titre", langue), "message": nouveautes.texte(annonce, langue),
        "duree": 0, "expire": EXPIRE_MINUTES, "lien": annonce["lien"]})
    _LOGGER.info("Annonce de la version %s envoyée à « %s ».", version, pc.get("name"))
    return True

"""2.5.12.102 : « Il y a du nouveau » : un message, une seule fois par nouveauté et par personne.

« Quoi de neuf » (nouveautes.py) dresse la liste des changements de chaque version ; ici, seules les nouveautés faites
pour la personne elle-même (un nouvel espace, une nouvelle fonction) lui valent un message. Elles se déclarent dans la
note de version (docs/nouveautes.md) :

    "annonce": {"lien": "espace", "agent": "1.121.0", "texte": {"fr": "…", "en": "…", …}}

Le message part par le même chemin que `pc_parental.envoyer`, au relevé d'un PC de la personne, quand ce PC sait ouvrir
la nouveauté (`agent`) et qu'il n'est pas fermé. Plusieurs annonces en retard : la plus récente seulement, jamais une
rafale. Un PC partagé, celui d'un Décideur ou d'une personne sans espace réglé ne reçoit rien.
"""
from __future__ import annotations

import logging
from typing import Any

from homeassistant.core import HomeAssistant

from . import ecran_personne, espace_personne, modules, nouveautes, roles, son, textes

_LOGGER = logging.getLogger(__name__)

LIENS = ("espace",)
EXPIRE_MINUTES = 7 * 24 * 60


def derniere(hass: HomeAssistant) -> tuple[str, dict[str, Any]] | None:
    """La plus récente version installée qui porte une annonce."""
    notes = hass.data.get(nouveautes._CACHE) or {}
    courante = nouveautes.cle_version(nouveautes.COURANTE) or ()
    versions = [v for v, n in notes.items() if isinstance(n.get("annonce"), dict)
                and n["annonce"].get("lien") in LIENS and (nouveautes.cle_version(v) or ()) <= courante]
    if not versions:
        return None
    v = max(versions, key=lambda x: nouveautes.cle_version(x) or ())
    return v, notes[v]["annonce"]


def a_annoncer(hass: HomeAssistant, store, pc: dict[str, Any], etat: dict[str, Any]) -> tuple[str, dict[str, Any]] | None:
    personne = str(pc.get("person") or "")
    trouvee = derniere(hass)
    if trouvee is None or not espace_personne.seul(store, pc) or not son.est_pc(pc) or etat.get("locked"):
        return None
    if modules.coupe(store, "messages") or roles.a(store, pc, "gerer") or not ecran_personne.reglage(store, personne):
        return None
    version, annonce = trouvee
    vue = nouveautes.cle_version(store.annonces_vues.get(personne)) or ()
    if (nouveautes.cle_version(version) or ()) <= vue:
        return None
    agent = nouveautes.cle_version((pc.get("agent") or {}).get("version")) or ()
    if agent < (nouveautes.cle_version(annonce.get("agent")) or ()):
        return None  # ce PC n'a pas encore la nouveauté : il se met à jour d'abord
    return trouvee


async def pour_releve(hass: HomeAssistant, coord, pc: dict[str, Any], etat: dict[str, Any]) -> bool:
    """Envoie l'annonce que la personne de ce PC n'a pas encore eue. Vrai si un message est parti."""
    from . import messages

    await nouveautes.charger(hass)
    trouvee = a_annoncer(hass, coord.store, pc, etat)
    if trouvee is None:
        return False
    version, annonce = trouvee
    langue = textes.pour(hass, pc)
    # Notée avant l'envoi : deux relevés rapprochés, ou deux PC, n'en font qu'un message.
    coord.store.annonces_vues[str(pc["person"])] = version
    await messages.async_envoyer(hass, coord, {
        "pc": pc["name"], "titre": textes.t("annonce.titre", langue), "message": nouveautes.texte(annonce, langue),
        "duree": 0, "expire": EXPIRE_MINUTES, "lien": annonce["lien"]})
    _LOGGER.info("Annonce de la version %s envoyée à « %s ».", version, pc.get("name"))
    return True

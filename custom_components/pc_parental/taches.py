"""2.5.12.42 : les tâches de la maison sur l'écran de blocage (« À faire »).

Un administrateur choisit une liste de tâches Home Assistant (une entité `todo`, par exemple une liste locale « Tâches
maison ») avec `pc_parental.taches_regler`. Quand un appareil est fermé, le bloc `ecran_verrou` de son relevé porte
`taches` : les tâches encore à faire de cette liste, dans l'ordre de la liste, en lecture seule. L'écran de blocage du PC
et celui de l'appli Android les affichent sous la raison ; rien ne se coche depuis l'appareil (choix du 20/12/2026).

Sans liste réglée, ou si l'entité n'existe plus, `taches` est une liste vide : un appareil plus ancien l'ignore, un appareil
récent n'affiche rien de plus.

2.5.12.91 : les tâches se gèrent aussi depuis Vision, et l'écran de blocage a un bouton « Tâche faite » (taches_gestion.py) ;
`taches` reste ce texte simple pour les appareils plus anciens.
"""
from __future__ import annotations

from typing import Any

from homeassistant.core import HomeAssistant

MAX_TACHES = 8
MAX_CARACTERES = 120


def regler(store, liste: str | None) -> str:
    """Pose (ou retire, avec une valeur vide) la liste de tâches affichée sur les écrans de blocage."""
    valeur = str(liste or "").strip()
    if valeur and not valeur.startswith("todo."):
        raise ValueError(valeur)
    store.taches_liste = valeur
    return valeur


def elements(hass: HomeAssistant, liste: str) -> list[Any] | None:
    """Les éléments d'une liste, ou None si elle est absente ou illisible en ce moment (pas la même chose que vide)."""
    try:
        from homeassistant.components.todo.const import DATA_COMPONENT

        composant = hass.data.get(DATA_COMPONENT)
        entite = composant.get_entity(liste) if composant is not None else None
        brut = getattr(entite, "todo_items", None)
        return None if brut is None else list(brut)
    except Exception:  # noqa: BLE001  (une liste illisible n'empêche jamais l'écran de blocage)
        return None


def couper(texte: str) -> str:
    return texte if len(texte) <= MAX_CARACTERES else texte[: MAX_CARACTERES - 1].rstrip() + "…"


def _pour_un_autre(store, liste: str, element: Any, siens: list[str]) -> bool:
    """2.5.12.91 : une tâche de la maison donnée à quelqu'un ne se montre que sur ses appareils (taches_gestion.py)."""
    options = (getattr(store, "taches_options", None) or {}).get(liste) or {}
    if not options:
        return False
    ident = str(getattr(element, "uid", "") or " ".join(str(getattr(element, "summary", "") or "").split()))
    personne = str((options.get(ident) or {}).get("personne") or "")
    return bool(personne) and personne not in siens


def listes(hass: HomeAssistant, store, pc: dict[str, Any] | None = None) -> list[str]:
    """Les listes lues pour un appareil : celle de la maison, puis (2.5.12.72, sources.py) celles des personnes de
    l'appareil quand l'administrateur a réglé la source des tâches."""
    sortie = [str(getattr(store, "taches_liste", "") or "")] if getattr(store, "taches_liste", "") else []
    if pc is not None:
        from . import sources

        try:
            if sources.configure(store, "taches"):
                for e in sources.entites_appareil(hass, store, pc, "taches"):
                    if e not in sortie:
                        sortie.append(e)
        except Exception:  # noqa: BLE001
            pass
    return sortie


def ouvertes(hass: HomeAssistant, store, pc: dict[str, Any] | None = None) -> list[str]:
    """Les tâches encore à faire des listes de l'appareil (au plus MAX_TACHES, chacune coupée à MAX_CARACTERES) :
    la maison d'abord, une tâche présente dans deux listes une seule fois."""
    from homeassistant.components.todo import TodoItemStatus

    resultat: list[str] = []
    siens = store.proprietaires(pc) if pc is not None else []
    for liste in listes(hass, store, pc):
        for element in elements(hass, liste) or []:
            if getattr(element, "status", None) != TodoItemStatus.NEEDS_ACTION:
                continue
            if pc is not None and _pour_un_autre(store, liste, element, siens):
                continue
            texte = " ".join(str(getattr(element, "summary", "") or "").split())
            if not texte:
                continue
            texte = couper(texte)
            if texte in resultat:
                continue
            resultat.append(texte)
            if len(resultat) >= MAX_TACHES:
                return resultat
    return resultat


def etat(hass: HomeAssistant, store) -> dict[str, Any]:
    """Réponse du service : la liste réglée et ce qu'elle afficherait maintenant."""
    return {"liste": str(getattr(store, "taches_liste", "") or ""), "taches": ouvertes(hass, store)}

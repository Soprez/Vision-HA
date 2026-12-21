# Sources intégrées ou externes (agenda, tâches)

Depuis 2.5.12.72. Principe : pour chaque service qui peut vivre dans Home Assistant ou chez un fournisseur externe,
l'administrateur choisit. Vision ne fait jamais le choix à sa place, et changer d'avis ne supprime rien.

## Services

| Service | Entités lues | Intégrée | Externe |
|---|---|---|---|
| `agenda` | `calendar.*` | `local_calendar` | `google` (Google Agenda) |
| `taches` | `todo.*` | `local_todo` | `google_tasks` (Google Tasks) |

Ajouter un service ou un fournisseur : une ligne dans `SERVICES` (`sources.py`) et ses textes dans la carte.

## Réglage commun (administrateur)

Réglages › Agendas et tâches :

- **Source** : intégrée ou service externe, et le service externe choisi.
- **Agenda commun** et **Liste commune** : affichés sur tous les appareils. La liste commune est celle de
  `pc_parental.taches_regler` (2.5.12.42).

Tant que l'administrateur n'a jamais réglé l'agenda, l'écran de veille garde l'ancien comportement : tous les
calendriers sauf Pronote.

## Ce que chacun relie

Chaque personne de Home Assistant (liée à un compte utilisateur) relie ses sources depuis Réglages › Agendas et
tâches. Un administrateur le fait pour tous, depuis la même carte ou depuis la fiche de la personne.

- Mode intégré : Vision crée une liste (`local_todo`) ou un agenda (`local_calendar`) au prénom de la personne.
- Mode externe : Vision ouvre la connexion de l'intégration officielle. La personne se connecte avec son propre
  compte ; l'entrée créée est rattachée à elle. Google Agenda propose parfois un code à taper sur une page Google
  au lieu d'une redirection : la carte affiche alors le code.
- Un compte déjà présent dans Home Assistant peut être rattaché par un administrateur.
- Délier un compte externe que Vision avait relié le retire de Home Assistant s'il ne sert plus à personne. Une
  liste ou un agenda local est gardé.

## Ce que voit un appareil

- Écran de veille, tableau Agenda : l'agenda commun, puis ceux des personnes de l'appareil (rendez-vous en double
  affichés une fois).
- Écran de blocage, « À faire » : la liste commune, puis celles des personnes de l'appareil (8 tâches au plus).

Les entités venues d'un fournisseur externe sont relevées toutes les 5 minutes (`homeassistant.update_entity`), au
lieu de 15 minutes (Google Agenda) ou 30 minutes (Google Tasks).

## Prérequis pour Google

1. Un projet Google Cloud avec **Google Calendar API** et **Google Tasks API** activées.
2. Un écran de consentement OAuth **en production** : en mode test, Google retire l'accès au bout de 7 jours.
3. Dans Home Assistant, Paramètres › Appareils et services › Identifiants d'application : un identifiant pour
   « Google Calendar » et un pour « Google Tasks » (le même client OAuth peut servir aux deux).

Une liste Google Tasks ne se partage pas entre comptes. Pour une liste commune chez Google, il faut un compte
dédié ; la liste intégrée de Home Assistant reste souvent le plus simple.

## API

`/api/pc_parental/sources` (authentifiée) :

- `GET` → `{moi, admin, personnes, modes, services: {service: {mode, fournisseur, maison, domaine, identifiants,
  personnes: {personne: [{entree, nom, entites}]}, choix_maison?, disponibles?}}}`
- `POST {action: "regler", service, mode?, fournisseur?, maison?}` (administrateur)
- `POST {action: "lier", service, personne?}` → `{etat: fait | lien | code | identifiants | echec, url?, code?, flux?}`
- `POST {action: "suivre", flux}` → `{etat: en_cours | fait | echec | inconnu}`
- `POST {action: "delier", service, entree, personne?}`
- `POST {action: "rattacher", service, entree, personne}` (administrateur)

Sans `personne`, celle du compte connecté. Une personne qui n'est pas administrateur n'agit que pour elle.

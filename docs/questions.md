# Questions bonus : contrat des appareils (2.5.12.43)

Une personne gagne du temps en répondant juste à une série de questions. Home Assistant tire les questions, garde
les réponses attendues et corrige : l'appareil n'affiche que ce qu'on lui envoie.

Réglage par personne (Réglages › Avancé › Questions bonus) : niveau d'études, mode, bonnes réponses à donner
(10 par défaut), minutes gagnées (10), plafond du jour (30), tables de multiplication du niveau (oui).

- `immediat` : une série réussie ajoute ses minutes tout de suite sur tous les appareils de la personne.
- `avance` : les questions ne sont possibles que pendant une coupure qui finit dans les N minutes (plage du
  planning, ou fermeture posée avec une heure de fin par un Décideur ou une automatisation)
  (N = minutes gagnées) ; une série réussie rouvre l'appareil en avance.

En mode `immediat`, un appareil fermé par un Décideur ou une automatisation (dérogation « fermé ») ne gagne rien ;
en mode `avance`, seulement dans les N minutes avant l'heure de fin de cette fermeture. Les catégories fermées
par une automatisation restent fermées : le temps gagné rouvre l'appareil, pas ces catégories.

## Point d'accès : `POST /api/pc_parental/questions`

Authentification comme le relevé : `{"id", "secret"}` de l'appareil, plus `"langue"` facultatif. La personne est
celle à qui l'appareil est attribué. Chaque réponse porte `retour`, la phrase à afficher dans la langue de l'appareil.

| `op` | Corps en plus | Réponse |
|---|---|---|
| `etat` | | `actif`, `mode`, `objectif`, `minutes`, `max`, `reste` (minutes encore possibles aujourd'hui), `possible`, `raison`, `retour`, `serie` (série en cours ou `null`) |
| `commencer` | | `serie` : `{bonnes, erreurs, objectif, erreurs_max, question: {jeton, texte}}` (reprend la série en cours) |
| `repondre` | `jeton`, `reponse` | `juste`, `expiree`, `attendu` (la bonne réponse si faux), `fin` (`""`, `gagne`, `perdu`), `serie` (question suivante) ou `minutes` + `retour` à la fin |

Refus (`ok: false`, `error`, `retour`) : `inactif`, `plafond`, `pause`, `verrou`, `hors_creneau`, `vide`,
`aucun_appareil` (200) ; `jeton` (question périmée : relancer `commencer`) et `trop_vite` (409).

## Anti-triche (côté Home Assistant)

- Jeton à usage unique par question ; la réponse attendue n'est jamais envoyée avant la correction.
- Réponse en moins de 1,5 s : refusée (`trop_vite`, la question reste posée). Après 60 s : comptée fausse.
- 3 erreurs : série perdue, nouvelle série possible après 5 minutes.
- Plafond du jour tenu par Home Assistant ; une série gagnée au-delà ne donne rien.
- Réponses comparées sans accents, casse ni espaces superflus ; virgule décimale = point.

## Administration : `GET/POST /api/pc_parental/questions/admin` (administrateurs)

`regler`, `ajouter` (ou modifier avec `id`), `retirer`, `activer`, `importer` (`csv`, `remplacer`), `exporter`.
CSV : `niveaux;personnes;question;reponses`, listes séparées par `|`, une question par ligne.
Niveaux : `cp ce1 ce2 cm1 cm2 6e 5e 4e 3e 2nde 1re term superieur`.

## Agent PC (1.102.0)

L'écran de blocage montre « Gagner du temps avec des questions » quand le relevé porte un bloc `questions` avec
`possible: true`. Il dépose `question-<ticks>.json` (`op`, `jeton`, `reponse`, `t`) dans le dossier de la sonde ;
l'agent (SYSTEM) le porte à `/api/pc_parental/questions` et écrit la réponse dans `questions-retour.json`
(`{t, reseau, r}`), que l'écran lit chaque seconde. Pendant le blocage, l'agent regarde les questions toutes les
demi-secondes ; une série gagnée relance le relevé tout de suite.

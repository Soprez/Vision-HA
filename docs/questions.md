# Questions bonus : contrat des appareils (2.5.12.43, QCM et mode « par_bonne » en 2.5.12.47, CM1/CM2 et résultats en 2.5.12.48, banque CM1-3e en 2.5.12.55, explications en 2.5.12.58)

Une personne gagne du temps en répondant juste à une série de questions. Home Assistant tire les questions, garde
les réponses attendues et corrige : l'appareil n'affiche que ce qu'on lui envoie.

Réglage par personne (Réglages › Avancé › Questions bonus) : niveau d'études, mode, bonnes réponses à donner
(10 par défaut), minutes gagnées (10), plafond du jour (30), tables de multiplication du niveau (oui), questions
intégrées du niveau (oui), révision des niveaux d'avant du même cycle (oui par défaut en 3e et en terminale ; du CM1 à la 3e en 2.5.12.55).

- `immediat` : une série réussie ajoute ses minutes tout de suite sur tous les appareils de la personne.
- `avance` : les questions ne sont possibles que pendant une coupure qui finit dans les N minutes (plage du
  planning, ou fermeture posée avec une heure de fin par un Décideur ou une automatisation)
  (N = minutes gagnées) ; une série réussie rouvre l'appareil en avance.
- `par_bonne` (2.5.12.47) : pendant toute coupure dont l'heure de fin est connue (plage du planning, fermeture
  posée avec une heure de fin), chaque bonne réponse avance la réouverture de N minutes (N = « minutes gagnées »,
  par exemple 1). Quand l'avance rejoint l'heure actuelle, l'appareil rouvre. Pas d'objectif de série : on répond
  tant qu'on veut, dans la limite du plafond du jour ; 3 erreurs donnent la pause habituelle, l'avance est gardée.
  Une fermeture sans heure de fin ne peut pas être raccourcie ; une autre coupure repart de zéro.

## Banque

- Tables de multiplication du niveau (générées), un quart des tirages au plus quand il y a d'autres questions.
- Banque intégrée (`custom_components/pc_parental/questions_banque/<niveau>.json` et `<niveau>-<matière>.json`,
  2.5.12.55) : plus de 10 000 QCM du CM1 à la 3e, d'après les programmes 2026-2027 : maths (calculs générés,
  justes par construction), français (conjugaisons, homophones, pluriels, classes de mots, cours), anglais
  (2 000 mots dans les deux sens, verbes irréguliers, temps de base), espagnol de la 5e à la 3e (LV2 : 1 500 mots,
  conjugaisons), histoire, géographie, sciences, EMC. Questions illustrées (horloges, fractions, drapeaux, repère ;
  `images/`, noms neutres). Le tout est produit par `outils/questions_banque.py` à partir des sources de
  `outils/banque/` (listes et gabarits) : on corrige une source puis on relance le script, qui refuse d'écrire si
  une question est mal formée. Les cycles de révision : CP-CE2, CM1-3e (la 3e revoit tout depuis le CM1), lycée.
- Tirage : un quart de tables au plus, puis un thème au hasard pondéré par son nombre de questions, plafonné à 150
  (le vocabulaire ne noie pas l'histoire, un petit thème ne revient pas sans cesse), puis une question de ce thème.
- Explications (2.5.12.58) : chaque question de la banque intégrée porte un « pourquoi » (clé `x` des JSON, 300
  caractères au plus) : calcul détaillé, règle de grammaire, conjugaison complète, rappel de cours. Le générateur
  refuse d'écrire une question sans explication ; les tables en ont une calculée (9 fois = 10 fois moins 1 fois…).
  L'administrateur peut en donner une à ses questions (champ `explication`, colonne CSV `explication`).
- Questions de l'administrateur : réponses acceptées, mauvais choix (`faux` : la question devient un QCM), image
  (PNG ou JPEG de 150 Ko au plus, envoyée depuis la carte, gardée dans `/config/pc_parental/questions_images`),
  thème, par niveau et/ou par personne.

En mode `immediat`, un appareil fermé par un Décideur ou une automatisation (dérogation « fermé ») ne gagne rien ;
en mode `avance`, seulement dans les N minutes avant l'heure de fin de cette fermeture. Les catégories fermées
par une automatisation restent fermées : le temps gagné rouvre l'appareil, pas ces catégories.

## Point d'accès : `POST /api/pc_parental/questions`

Authentification comme le relevé : `{"id", "secret"}` de l'appareil, plus `"langue"` facultatif. La personne est
celle à qui l'appareil est attribué. Chaque réponse porte `retour`, la phrase à afficher dans la langue de l'appareil.

| `op` | Corps en plus | Réponse |
|---|---|---|
| `etat` | | `actif`, `mode`, `objectif`, `minutes`, `max`, `reste` (minutes encore possibles aujourd'hui), `possible`, `raison`, `retour`, `serie` (série en cours ou `null`) |
| `commencer` | | `serie` : `{bonnes, erreurs, objectif, erreurs_max, question: {jeton, texte, choix?, image?, image_type?, theme?}, progres?}` (reprend la série en cours) |
| `repondre` | `jeton`, `reponse` | `juste`, `expiree`, `attendu` (la bonne réponse si faux), `explication` (le « pourquoi », 2.5.12.58, absent si la question n'en a pas), `fin` (`""`, `gagne`, `perdu`), `serie` (question suivante) ou `minutes` + `retour` à la fin |

`choix` : un QCM, l'appareil montre un bouton par choix et renvoie le texte choisi comme `reponse`. `image` : PNG
ou JPEG en base64. `objectif` vaut 0 en mode `par_bonne` ; `progres` est alors la ligne à afficher (« 4 bonnes
réponses · réouverture à 13h40 »). En mode `par_bonne`, une bonne réponse qui ne suffit pas encore porte `retour`
(« réouverture avancée… ») ; celle qui rattrape l'heure porte `fin: "gagne"` et `minutes`.

Refus (`ok: false`, `error`, `retour`) : `inactif`, `plafond`, `pause`, `verrou`, `hors_creneau`, `hors_creneau_par_bonne`, `vide`,
`aucun_appareil` (200) ; `jeton` (question périmée : relancer `commencer`) et `trop_vite` (409).

## Anti-triche (côté Home Assistant)

- Jeton à usage unique par question ; la réponse attendue n'est jamais envoyée avant la correction, ni son explication.
- Réponse en moins de 1,5 s : refusée (`trop_vite`, la question reste posée). Après 60 s : comptée fausse.
- 3 erreurs : série perdue, nouvelle série possible après 5 minutes.
- Plafond du jour tenu par Home Assistant ; une série gagnée au-delà ne donne rien.
- Réponses comparées sans accents, casse ni espaces superflus ; virgule décimale = point.

## Administration : `GET/POST /api/pc_parental/questions/admin` (administrateurs)

`regler` (+ `integree`, `revision`, `adaptatif`), `ajouter` (ou modifier avec `id` ; + `faux`, `image`, `theme`), `retirer`,
`activer`, `image` (`donnees` en base64 → `nom`), `importer` (`csv`, `remplacer`), `exporter`.
CSV : `niveaux;personnes;question;reponses;faux;image;theme`, listes séparées par `|`, une question par ligne
(les trois dernières colonnes sont facultatives : l'ancien format à quatre colonnes passe toujours).
Niveaux : `cp ce1 ce2 cm1 cm2 6e 5e 4e 3e 2nde 1re term superieur`.

## Agent PC (1.102.0)

L'écran de blocage montre « Gagner du temps avec des questions » quand le relevé porte un bloc `questions` avec
`possible: true`. Il dépose `question-<ticks>.json` (`op`, `jeton`, `reponse`, `t`) dans le dossier de la sonde ;
l'agent (SYSTEM) le porte à `/api/pc_parental/questions` et écrit la réponse dans `questions-retour.json`
(`{t, reseau, r}`), que l'écran lit chaque seconde. Pendant le blocage, l'agent regarde les questions toutes les
demi-secondes ; une série gagnée relance le relevé tout de suite. 1.104.0 : boutons pour un QCM, image sous la
question, thème, « = ? » seulement pour un calcul, ligne `progres` du mode `par_bonne`.

## Appli Android (1.100.0, téléphones et télés)

Même contrat : un bouton par choix (parcouru à la télécommande sur une télé), l'image sous la question (au plus 40 %
de la hauteur de l'écran), la ligne `progres`. Sur l'écran de blocage, la règle affichée suit le mode.

## Résultats (2.5.12.48)

Chaque réponse corrigée est comptée par Home Assistant, par personne, jour, niveau et thème (`justes`, `fausses`),
jamais le texte de la question ni la réponse donnée. Les tables de multiplication ont le thème `tables`, une question
sans thème `autre`. 400 jours sont gardés. `GET /api/pc_parental/questions/admin` donne pour chaque personne
`stats` : `tout`, `periode` (30 derniers jours), `aujourdhui` (`justes`, `fausses`, `total`, `taux`, `themes`,
`niveaux`), `courbe` (un point par jour) et `depuis`. La carte `custom:vision-questions-card` avec `vue: resultats`
les montre pour tout le monde (onglet Statistiques) ; sans `vue`, la carte montre ceux de la personne choisie.

## Tirage adaptatif (2.5.12.74)

Avec `adaptatif` (vrai par défaut), chaque thème pèse selon les erreurs des 14 derniers jours de la personne :
facteur = 0,5 + 3 × taux d'erreur lissé ((fausses + 1) / (réponses + 2)), borné entre 0,5 et 3, appliqué au poids du
thème (et à la part des tables). Un thème de moins de 5 réponses garde son poids normal. Les statistiques renvoient
`faibles` : les 3 thèmes les plus ratés (au moins 10 réponses et une erreur), affichés dans l'onglet Questions.

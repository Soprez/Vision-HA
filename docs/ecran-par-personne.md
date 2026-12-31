# Écran de blocage par personne (2.5.12.94, agent 1.118.0)

Sans réglage, l'écran de blocage du PC reste celui d'avant. Avec un réglage, la colonne de droite devient une page
à onglets pour la personne de l'appareil : sa pièce, à faire, devoirs, notes.

## Régler

Service `pc_parental.ecran_personne_regler` (administrateur). Seuls les champs donnés changent.

| Champ | Rôle |
|---|---|
| `piece` | nom de l'onglet et de la pièce |
| `vue` | dossier d'images de la pièce |
| `temperature` | capteur ou thermostat |
| `devoirs`, `notes`, `moyenne` | capteurs de la personne |
| `chauffage` | radiateur de la pièce, réglable par la personne |
| `chauffage_base` | entité qui donne la consigne prévue ; sans elle, rien ne se règle |
| `chauffage_permis` | entité allumée quand le réglage est permis (facultatif) |
| `chauffage_ecart` | marge autour de la consigne prévue, 2 °C par défaut |
| `appareils` | appareils de la pièce (voir plus bas) |
| `chrome` | permettre d'ouvrir le navigateur pendant le blocage |
| `fermer_applis` | fermer les applis ouvertes au blocage |
| `fermer_fond` | programmes à arrêter aussi en arrière-plan, par nom de processus (vide par défaut) |
| `chrome_ferme` | catégories de sites fermées pendant ce temps (jeux et vidéos par défaut) |

## Vue de la pièce

Images JPEG `00.jpg`, `01.jpg`… (40 au plus, 400 Ko chacune) dans `<config>/pc_parental/ecran_vues/<vue>/`, prises en
tournant autour de la pièce. Le PC les garde ; il les relit seulement quand elles changent. La vue tourne une fois, puis
s'arrête ; on la tourne en glissant. Rien n'est calculé en 3D sur le PC.

### Tour complet et appareils allumés (2.5.12.108, agent 1.127.0)

Avec un fichier `vue.json` dans le même dossier, la vue fait le tour de la pièce et boucle, sur l'écran de blocage comme
dans « Mon espace ». Pour chaque appareil, un calque transparent par image, `<calque>-NN.png`, le montre allumé.

```json
{"taille": [960, 557],
 "calques": {"tele": [[204, 114], null]},
 "places": {"tele": [[35.4, 41.0], [36.2, 40.1]]}}
```

Chaque liste a une ligne par image. `calques` : le coin haut gauche du calque, en pixels ; `null`, rien à poser.
`places` : le centre de l'appareil, en pour cent. 8 calques au plus, 400 Ko par fichier.

- `pc` s'allume toujours sur le PC : c'est lui qui montre la vue.
- `radiateur` s'allume quand le radiateur réglé chauffe (`hvac_action: heating`).
- Les autres se relient à un appareil avec le champ `calque` de la liste `appareils`.

Sur une vue qui fait le tour, `x` et `y` ne servent plus : la place vient de `vue.json`. Un appareil sans place reste dans
la liste, sous le plan. Un PC d'avant la 1.127.0 montre les mêmes images, sans boucler ni allumer les appareils.

## Mon espace (2.5.12.102, agent 1.121.0)

La fenêtre Vision du PC gagne l'onglet « Mon espace » : la pièce et ses appareils, la télécommande, l'école, les tâches
et les messages. L'écran de blocage gagne l'onglet « Commande ».

Chauffage : Vision n'écrit que la consigne du radiateur, au demi-degré, entre la consigne prévue et l'écart choisi. Ce
qui pose la consigne prévue reprend donc la main à son prochain changement. Le radiateur doit être en mode manuel
(`heat`). Vision ne verrouille ni le radiateur lui-même, ni un compte Home Assistant de la personne.

Appareils : une liste, 12 au plus.

```yaml
appareils:
  - entite: light.lampe_bureau      # light, switch, fan, input_boolean, media_player, ou le radiateur ci-dessus
    nom: Lampe
    x: 40                           # place sur la première image de la vue, en pour cent
    y: 30
  - entite: media_player.tele
    nom: Télé
    telecommande: remote.tele       # télécommande Android TV, facultative
    vision: Télé du salon           # son nom dans Vision : fermée, elle ne se rouvre pas d'ici
    calque: tele                    # ce qui s'allume sur une vue qui fait le tour, facultatif
```

Le PC ne connaît aucun nom d'entité et ne commande que la pièce de sa personne. Un PC partagé ne commande rien.

### Sur téléphone et tablette (2.5.12.118, appli 1.124.0)

« Mon espace » s'ouvre depuis l'accueil de Vision, depuis l'écran de blocage quand tout l'appareil est fermé, et depuis le
message d'annonce. Il a jusqu'à trois pages : la pièce, l'école, à faire. Le doigt fait tourner la pièce ; les images
restent dans le cache de l'appareil et ne sont relues que si la vue change. Le même réglage sert au PC et au téléphone.
Il n'apparaît ni sur une télé, ni sur un appareil partagé. `pc` s'allume sur le plan quand le PC de la personne a donné
signe de vie dans les deux dernières minutes.

## Annoncer une nouveauté

Une note de version peut porter une `annonce` (voir `annonces_personne.py`), avec la version qui sait l'ouvrir : `agent`
pour les PC, `appli` pour les téléphones et tablettes. La personne reçoit alors un seul message, avec un bouton
« Regarder », quand son appareil est à jour et ouvert.

## Qui voit quoi

La personne vient de l'appareil, jamais du PC. Un appareil partagé ne reçoit ni devoirs ni notes.

## Chrome

Chrome passe devant l'écran de blocage, qui reste affiché dessous et revient dès qu'une autre fenêtre passe devant ou que
Chrome se ferme. Le bouton disparaît quand une tâche bloque l'appareil. Une adresse accordée à la personne dans une
catégorie fermée se ferme aussi, jusqu'à la réouverture. Les sites fermés le sont par le filtrage du PC :
si le filtrage est coupé, Chrome n'est pas proposé.

Sans Chrome, le bouton ouvre le navigateur choisi dans Windows, ou un autre installé (Edge, Firefox, Brave, Opera, Vivaldi).

## Applis ouvertes (2.5.12.96, agent 1.119.0)

Avec `fermer_applis`, chaque appli qui a une fenêtre reçoit la même demande qu'un clic sur la croix ; si elle est encore là
15 s plus tard, elle est arrêtée. Une appli lancée pendant le blocage subit le même sort. Les navigateurs et Windows
restent. Un travail non enregistré est perdu : le préavis de fermeture invite à enregistrer. Une appli réduite à une icône
près de l'heure, sans fenêtre, n'est pas fermée, sauf si `fermer_fond` la nomme.

Depuis l'agent 1.132.0, chaque fermeture laisse une ligne au journal du PC (`agent.log`) : « Appli fermée pour le blocage :
<nom> », fermée d'elle-même ou arrêtée après 15 s, avec la mention « ouverte pendant le blocage » quand elle n'était pas là
au départ. Une appli déjà fermée avant le blocage n'a pas de ligne.

### Programmes en arrière-plan (2.5.12.124, agent 1.133.0)

Une messagerie vocale ou un lanceur de jeux ferme sa fenêtre mais continue près de l'heure. `fermer_fond` liste ceux à
arrêter : 20 noms de processus au plus, sans « .exe ». L'agent les arrête quand ils tournent encore 20 s après le début du
blocage, ou 20 s après leur lancement. La liste ne sert qu'avec `fermer_applis`. Windows, Vision, les navigateurs et les
programmes d'une autre session restent, même nommés. N'y mettez pas un pilote de souris, de volant ou de casque : l'appareil
perdrait ses réglages. Le journal garde une ligne par programme : « Programme en arrière-plan arrêté pour le blocage : <nom> ».

## Poids

Le décor animé avance à 15 images par seconde et se dessine en petit, puis s'étire. Les écrans secondaires gardent un
décor fixe.

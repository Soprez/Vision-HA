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
| `chrome_ferme` | catégories de sites fermées pendant ce temps (jeux et vidéos par défaut) |

## Vue de la pièce

Images JPEG `00.jpg`, `01.jpg`… (40 au plus, 400 Ko chacune) dans `<config>/pc_parental/ecran_vues/<vue>/`, prises en
tournant autour de la pièce. Le PC les garde ; il les relit seulement quand elles changent. La vue tourne une fois, puis
s'arrête ; on la tourne en glissant. Rien n'est calculé en 3D sur le PC.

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
```

Le PC ne connaît aucun nom d'entité et ne commande que la pièce de sa personne. Un PC partagé ne commande rien.

## Annoncer une nouveauté

Une note de version peut porter une `annonce` (voir `annonces_personne.py`). La personne reçoit alors un seul message sur
son PC, avec un bouton « Regarder », quand son PC est à jour et ouvert.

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
près de l'heure, sans fenêtre, n'est pas fermée.

## Poids

Le décor animé avance à 15 images par seconde et se dessine en petit, puis s'étire. Les écrans secondaires gardent un
décor fixe.

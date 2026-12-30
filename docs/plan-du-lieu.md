# Plan du lieu

Un niveau du lieu sur l'accueil et l'écran de veille des appareils Android (télé, tablette, téléphone) : ses pièces, leur
température, leurs lumières allumées, et la caméra qui vient de détecter quelqu'un.

## Mettre en place

1. Dans Home Assistant, ranger les pièces par étage (**Paramètres › Pièces**) et mettre les capteurs, lampes et
   thermostats dans leur pièce. Vision ne demande rien d'autre : il lit cette organisation.
2. Dans Vision, page **Écran de veille**, carte **Plan du lieu**, ajouter une vue : le niveau, les appareils, où la montrer
   (accueil, écran de veille), les informations et les caméras.
3. Sur l'accueil d'un appareil choisi, ajouter le widget **Plan du lieu**. L'écran de veille prend la vue tout seul ; dans
   l'appli, *Tableaux* permet de la masquer ou de changer sa durée sur cet appareil.

Avec plusieurs vues (le sous-sol, le rez-de-chaussée, l'étage, l'extérieur…), elles défilent dans l'ordre de la carte, sur
l'accueil comme en veille, chacune pendant sa durée. OK ou un toucher passe à la suivante. Quand une caméra détecte quelqu'un,
la vue à laquelle elle est rattachée s'affiche avec son image, puis le défilement reprend. Pour montrer des informations
différentes sur l'accueil et en veille, créer deux vues du même niveau.

Une pièce s'éclaire quand une de ses lumières (`light.*`) est allumée. Une lampe branchée sur une prise connectée compte aussi
si Home Assistant la présente comme une lumière (réglages de la prise, « Afficher en tant que »). Un petit écran signale une
télé ou un PC allumé : les télés de Home Assistant et les appareils Vision, une fois leur pièce choisie dans leur fiche.

Seul un administrateur de Home Assistant voit et change ces réglages.

## L'image du plan (facultative)

Sans image, chaque pièce a sa carte. Avec une image (PNG, JPEG ou WebP, 8 Mo au plus), chaque pièce placée a son étiquette ;
une pièce qui n'est pas placée ne s'affiche pas. Une seconde image, la même vue lumières allumées, éclaire les pièces dont on
connaît le contour ; sans elle, la pièce est teintée.

Les images sont réduites à 1600 px, débarrassées de leurs métadonnées, et gardées dans `<config>/pc_parental/plans/`. Elles
ne passent jamais par `/local/` : seul un appareil à qui la vue est donnée peut les lire. Elles suivent les sauvegardes de Home
Assistant.

Le contour d'une pièce n'a pas encore d'éditeur. Il se donne par l'API d'administration, en pour cent de l'image :

```json
{"action": "vue", "id": "vue-1", "vue": {"pieces": {"<id de la pièce>": {"x": 24, "y": 31, "forme": [[3, 4], [46, 4], [46, 60], [3, 60]]}}}}
```

## Un plan qui tourne (facultatif, PC seulement)

Une suite d'images du même niveau, une par angle, dans `<config>/pc_parental/plans/<vue>/tour/` : `00.jpg`, `01.jpg`… (2 à
180 images, 3 Mo au plus chacune, toutes à la même taille), et `tour.json`, la place de chaque pièce sur chaque image, en pour
cent (`null` : cachée sous cet angle) :

```json
{"pieces": {"<id de la pièce>": [[24, 31], [25.5, 30], null]}}
```

Facultatif : `"nettes": {"0": 0, "45": 1}` nomme des images plus fines, `net-0.jpg`, `net-1.jpg`… (16 au plus), montrées quand
le plan s'arrête sur l'image 0 ou 45 du tour. Même cadre que l'image qu'elles remplacent.

Un tour incomplet ou illisible est ignoré, avec un avertissement dans le journal : l'image fixe reste. Il n'y a pas encore
de bouton pour l'envoyer depuis Home Assistant.

## Les caméras

| Réglage | Ce que montre l'appareil |
| --- | --- |
| Jamais | le plan seul |
| À la détection (défaut) | la caméra dès qu'elle détecte, puis pendant le délai réglé (10 à 60 s) |
| Toujours | les caméras choisies, à tour de rôle, à côté du plan |

- Le capteur proposé d'abord est celui de personne, puis de présence, puis de mouvement.
- Une même caméra ne revient pas dans la minute, et une détection qui ne finit pas rend l'écran au bout de trois minutes.
- Une photo s'affiche d'abord, la vidéo la remplace dès qu'elle est prête.
- « À la détection », Home Assistant refuse la caméra à l'appareil le reste du temps.
- Ce réglage est celui des télés et des téléphones. Dans la fenêtre d'un PC de Décideur, les mêmes caméras se regardent en direct
  à la demande (`fenetre-pc.md`).
- La détection passe devant l'écran de veille ouvert. Elle n'allume pas la télé et ne couvre aucune appli. Une flèche de la
  télécommande la referme.

**Caméras de l'écran de veille : pour qui** retire à un profil (écrans communs, Décideurs, Demandeurs) les caméras communes
de l'écran de veille. Tant que rien n'est décoché, tous les appareils les reçoivent, comme avant.

## Sans Home Assistant

Le dernier plan reste affiché, valeurs grisées avec leur heure, et « Caméras indisponibles ».

## Limites

- Quand l'écran de veille montre les vraies cartes de Home Assistant, le plan ne prend pas son tour ; les détections, si.
  Pour voir le plan, cocher **À la place des tableaux de bord** : l'écran de veille ne montre plus que lui.
- Sur Android, le plan ne commande rien et ne tourne pas. Dans la fenêtre Vision d'un PC de Décideur, si (`fenetre-pc.md`).

## Pour l'appli

Requêtes `POST` avec l'identifiant et le secret de l'appareil (`plan_lieu.py`) :

- `/api/pc_parental/plan` : `{"ok": true, "vues": [...]}` ;
- `/api/pc_parental/plan/flux` : le même contenu en événements, à chaque changement (`event: fin` quand le droit change) ;
- `/api/pc_parental/plan/image` avec `vue` et `genre` (`eteint`, `allume`) : l'image en WebP.

# La fenêtre Vision d'un PC

Vision 2.5.12.115, agent 1.128.0. Les onglets de la fenêtre, leur ordre, leur nom et ce qu'ils contiennent se choisissent dans
Home Assistant : Vision, Réglages, « Fenêtre Vision des PC ». Un réglage par rôle, et une exception possible par personne.

| Onglet | Contenu | Pour qui |
| --- | --- | --- |
| Le lieu | tout le plan, sa pièce, sa télécommande | le plan : rôles avec « Gérer » ; le reste : tous |
| Supervision | demandes, tâches, personnes, résultats aux questions | rôles avec « Gérer » |
| Ce PC | état, demandes d'accès | tous |
| École | s'entraîner, résultats, notes, devoirs, à faire | tous |
| Tableau de bord | un tableau de Home Assistant | rôles avec « Gérer » |

« Réglages » reste toujours en dernier. Un onglet qui n'a rien à montrer sur ce PC ne paraît pas.

**Un onglet n'ouvre aucun droit.** Home Assistant vérifie le rôle à chaque lecture et à chaque geste ; la gestion n'est montrée
qu'à un compte Windows qui administre un PC de Décideur.

## Windows Hello

Réglé d'office : Supervision, tout le plan et le tableau de bord demandent Windows Hello, puis restent ouverts 15 minutes
après la dernière activité (2 à 60 min au choix). Fermer la fenêtre les referme. Accorder du temps ou un accès redemande
Windows Hello à chaque fois ; refuser, non.

Windows Hello protège une session laissée ouverte. Il ne remplace pas un compte Windows séparé pour chacun. Un compte
sans Windows Hello garde la gestion ouverte, comme avant.

## Le plan

- Les niveaux et les images sont ceux du plan du lieu (`plan-du-lieu.md`). Rien à cocher : le PC d'un rôle avec « Gérer »
  montre toutes les vues du plan ; dès qu'une vue est donnée à ce PC, il ne montre que les siennes. Aucune vue créée : un
  niveau par étage de Home Assistant, avec un bouton par pièce.
- Avec un tour d'images, le plan tourne en le faisant glisser.
- Commandes : lampes (et prises présentées comme telles), ventilateurs, chauffage, télés et enceintes, volets. Le rôle doit aussi avoir
  « Piloter ». **Jamais** de serrure, d'alarme, de porte, de portail ni de garage.
- L'agent garde plan et images dans un dossier que seul le compte qui gère ce PC peut lire.

## S'entraîner

Les mêmes questions que les séries bonus, à son rythme. Aucune minute gagnée ni perdue ; les réponses comptent dans les
résultats, sans changer la difficulté des séries. Il faut des questions réglées pour la personne, et un PC qui n'est qu'à elle.

## Le tableau de bord

Il s'ouvre dans une fenêtre d'Edge sans barre d'adresse (à défaut, dans le navigateur du PC). La connexion est celle de la
personne, avec son propre compte Home Assistant, gardée par le navigateur dans sa session Windows. L'agent ne donne ni jeton
ni mot de passe. Si Home Assistant a une adresse `https`, c'est elle qui sert ; sinon la page prévient.

La fermeture de la gestion ne ferme pas cette fenêtre ni ne déconnecte ce compte.

## Essayer sans installer

`python essai/banc_fenetre.py <dossier>` écrit la fenêtre et des données inventées ; `fenetre.ps1`, lancé sous Windows,
essaie les boutons et photographie chaque page.

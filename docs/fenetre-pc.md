# La fenêtre Vision d'un PC

Vision 2.5.12.120, agent 1.129.0. Les onglets de la fenêtre, leur ordre, leur nom et ce qu'ils contiennent se choisissent dans
Home Assistant : Vision, Réglages, « Fenêtre Vision des PC ». Un réglage par rôle, et une exception possible par personne.

| Onglet | Contenu | Pour qui |
| --- | --- | --- |
| Le lieu | tout le plan, sa pièce, sa télécommande | le plan : rôles avec « Gérer » ; le reste : tous |
| Supervision | demandes, tâches, personnes, résultats aux questions | rôles avec « Gérer » |
| Ce PC | état, demandes d'accès | tous |
| École | s'entraîner, résultats, notes, devoirs, à faire | tous |
| Tableau de bord | mode du lieu, chauffage, enregistrements des caméras | rôles avec « Gérer » |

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
- Avec un tour d'images, le plan tourne en le faisant glisser, puis rejoint la vue nette la plus proche. Un clic sur une
  pièce s'en approche et montre ses appareils ; un clic à côté revient au plan entier ; la molette rapproche ou éloigne.
- Commandes : lampes (et prises présentées comme telles), ventilateurs, chauffage, télés et enceintes, volets. Le rôle doit aussi avoir
  « Piloter ». **Jamais** de serrure, d'alarme, de porte, de portail ni de garage.
- L'agent garde plan et images dans un dossier que seul le compte qui gère ce PC peut lire.

## S'entraîner

Les mêmes questions que les séries bonus, à son rythme. Aucune minute gagnée ni perdue ; les réponses comptent dans les
résultats, sans changer la difficulté des séries. Il faut des questions réglées pour la personne, et un PC qui n'est qu'à elle.

## Le tableau de bord

La fenêtre dessine elle-même ce qui vient de Home Assistant : ni navigateur, ni compte à connecter. Quatre blocs, à cocher
par rôle :

- **Mode du lieu** : une liste déroulante de Home Assistant (`input_select` ou `select`), choisie dans les réglages de la
  fenêtre. Sans choix, le bloc ne paraît pas.
- **Chauffage** : chaque thermostat rangé dans une pièce de Home Assistant, avec sa température et sa consigne. Une entité
  `climate` sans pièce n'est pas montrée.
- **Enregistrements** : les passages vus par Frigate ces sept derniers jours (60 au plus), par caméra. Un clic lit la vidéo
  dans la fenêtre. Il faut l'intégration Frigate dans Home Assistant.
- **Ouvrir Home Assistant** : le tableau choisi, dans une fenêtre d'Edge à part (à défaut, le navigateur du PC), avec le
  compte de la personne. Fermer la gestion ne ferme pas cette fenêtre.

Changer le mode ou une consigne demande aussi « Piloter ». Les vidéos passent par Home Assistant : le PC ne connaît ni
l'adresse de Frigate, ni celle des caméras. Une seule vidéo à la fois est posée dans le dossier protégé du PC, effacée dès
qu'on la quitte. Les caméras en H.265 demandent le module « Extensions vidéo HEVC » de Windows ; sans lui, la fenêtre montre
l'aperçu réduit de Frigate.

L'action `pc_parental.fenetre_regler` change ces réglages depuis Home Assistant : `mode`, `tableau`, `minutes`, `hello`.

## Essayer sans installer

`python essai/banc_fenetre.py <dossier>` écrit la fenêtre et des données inventées ; `fenetre.ps1`, lancé sous Windows,
essaie les boutons et photographie chaque page.

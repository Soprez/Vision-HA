# Tâches (2.5.12.91, agent et appli 1.117.0)

Les tâches vivent dans les listes `todo` de Home Assistant : la liste commune et, si une source est
réglée, la liste de chaque personne (voir [sources.md](sources.md)). Vision ne les copie pas ; il ajoute deux réglages
par tâche.

- **À valider par un Décideur** (oui par défaut) : « Tâche faite » envoie une demande. Décochée, la tâche se coche
  sans demander.
- **Bloque ses appareils** (non par défaut) : les appareils personnels restent fermés jusqu'à ce que la tâche soit
  faite, ou validée. Seulement pour une tâche donnée à une personne.

## Minutes gagnées ou perdues (2.5.12.103, agent 1.124.0, appli 1.118.0)

Deux réglages de plus par tâche, à 0 par défaut (120 au plus) : les minutes si elle est validée, et si elle est refusée.

- Les minutes rejoignent l'avance des questions bonus (voir [questions.md](questions.md)) : même plafond du jour (30 min
  sans réglage de questions), même usage (la prochaine réouverture est avancée), perdues au bout de 24 h. Une erreur aux
  questions reprend dans cette même avance.
- Un refus retire au plus ce qu'il y a en réserve, une seule fois par tâche, et ne ferme pas un appareil déjà ouvert.
- Seule la réponse d'un Décideur, ou `pc_parental.tache_valider`, compte. Une tâche qui se coche sans demander, ou cochée
  ailleurs (liste Home Assistant, voix), ne donne rien.
- Une tâche donnée à tout le monde compte pour la personne de l'appareil qui l'a déclarée faite.
- Une tâche qui a ses propres minutes ne compte pas en plus dans la récompense par liste (« Temps gagné » de la fiche).
- L'écran « Tâches » montre la réserve de chacun et les 20 dernières réponses ; Home Assistant en garde 200.
- Module « Temps gagné » ou « Temps d'écran » coupé : ni minutes, ni réglage.

## Ce qui ne bloque jamais

Une tâche donnée à tout le monde, un appareil commun, l'appareil d'un Décideur, une liste illisible. L'ouverture par un
Décideur passe toujours devant ; le temps gagné par des questions bonus, non.

## Où

- Décideurs : écran « Tâches » de l'application (Aujourd'hui) et du programme PC (première page). Les demandes de validation
  arrivent aussi avec les autres demandes (application, PC, tableau de Home Assistant).
  Jamais sur un écran commun (télé, appareil partagé avec tous) : ni message, ni écran de veille, ni accueil.
- Demandeurs : bouton « Tâche faite » sur l'écran de blocage. Après un refus, la même tâche se redéclare au bout de
  5 minutes.

Dans l'application, ajouter une tâche demande la garde ordinaire ; cocher, valider, modifier ou supprimer demande
l'empreinte ou le code à chaque fois, parce que cela peut rouvrir un appareil.

## Automatisations

Évènement `pc_parental_tache` : `etat` (`ajoutee`, `a_valider`, `faite`, `refusee`, `supprimee`, `temps`), `id`, `tache`,
`personne`, `prenom`, `liste`, `valider`, `bloquer`, `par`, `pc`,
`minutes` (état `temps` : gagnées, ou perdues en négatif).

Services :

- `pc_parental.tache_ajouter` : ajoute une tâche (texte, personne, à valider, bloque, `gain`, `perte`). Pas de doublon.
- `pc_parental.tache_valider` : coche les tâches dont le texte contient les mots donnés, ou refuse une demande.

Exemple : une étiquette NFC collée sur la poubelle valide la tâche.

```yaml
triggers:
  - trigger: tag
    tag_id: poubelles
actions:
  - action: pc_parental.tache_valider
    data:
      tache: poubelles
```

Exemple : valider d'office ce qui est déclaré fait en semaine avant 18 h.

```yaml
triggers:
  - trigger: event
    event_type: pc_parental_tache
    event_data:
      etat: a_valider
conditions:
  - condition: time
    before: "18:00:00"
    weekday: [mon, tue, wed, thu, fri]
actions:
  - action: pc_parental.tache_valider
    data:
      tache: "{{ trigger.event.data.id }}"
```

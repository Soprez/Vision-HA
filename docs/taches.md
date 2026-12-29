# Tâches (2.5.12.91, agent et appli 1.117.0)

Les tâches vivent dans les listes `todo` de Home Assistant : la liste commune et, si une source est
réglée, la liste de chaque personne (voir [sources.md](sources.md)). Vision ne les copie pas ; il ajoute deux réglages
par tâche.

- **À valider par un Décideur** (oui par défaut) : « Tâche faite » envoie une demande. Décochée, la tâche se coche
  sans demander.
- **Bloque ses appareils** (non par défaut) : les appareils personnels restent fermés jusqu'à ce que la tâche soit
  faite, ou validée. Seulement pour une tâche donnée à une personne.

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

Évènement `pc_parental_tache` : `etat` (`ajoutee`, `a_valider`, `faite`, `refusee`, `supprimee`), `id`, `tache`,
`personne`, `prenom`, `liste`, `valider`, `bloquer`, `par`, `pc`.

Services :

- `pc_parental.tache_ajouter` : ajoute une tâche (texte, personne, à valider, bloque). Pas de doublon.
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

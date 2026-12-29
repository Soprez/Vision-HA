# État des équipements (2.5.12.105, appli 1.119.0)

Les Décideurs voient dans l'application ce qui fonctionne et ce qui ne répond plus. Rien n'est notifié, rien n'est piloté.

- **« À regarder »**, en tête d'Aujourd'hui : seulement quand un équipement a un souci.
- **« État »**, dans les actions rapides : tous les équipements, l'heure du dernier relevé et le début du souci.

## Choisir les équipements

Service `pc_parental.etat_regler` (administrateurs). La liste remplace la précédente ; vide, tout disparaît de l'application.

```yaml
action: pc_parental.etat_regler
data:
  equipements:
    - nom: Passerelle
      entites: [sensor.eau, sensor.fumee]
      fige: 45
    - nom: Chaudière
      entites: [sensor.eau]
      defaut: sensor.code_panne
      normal: ["0"]
    - nom: Caméra de l'entrée
      entites: [camera.entree]
```

- `entites` : ce qui prouve que l'équipement répond. Une seule qui répond suffit.
- `delai` (5 min) : une coupure plus courte n'est pas un souci, par exemple pendant un redémarrage.
- `fige` (0 = jamais) : minutes sans aucun relevé avant de dire que l'équipement est figé.
- `defaut`, `normal` : l'entité de panne, et ses valeurs sans panne (`off` et `0` par défaut).

Après un redémarrage de Home Assistant, ces durées repartent de zéro.

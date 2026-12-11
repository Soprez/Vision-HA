# Dépannage à distance d'un appareil Windows

Depuis l'intégration 2.5.12.27 et l'agent PC 1.94.0, un administrateur de Home Assistant peut lancer une commande
PowerShell ou un diagnostic prédéfini sur un appareil Windows et en lire la sortie. Le code : `pc_parental/depannage.py`
(Home Assistant), les fonctions `*Depannage` de `client/ha-parental-agent.ps1` (agent), les diagnostics dans
`pc_parental/depannage_diagnostics/*.ps1`.

## Utilisation

1. Ouvrir la session : `pc_parental.depannage_autoriser` avec `pc: PC-LOU` et `minutes: 60` (5 à 240).
   Le PC affiche une notification ; une notification persistante reste dans Home Assistant tant que la session dure.
2. Lancer : `pc_parental.depannage_executer` en demandant une réponse, avec `pc` et soit `commande` (un script
   PowerShell), soit `diagnostic` (`systeme`, `disques`, `services`, `evenements`, `processus`, `reseau`, `securite`,
   `mises_a_jour`, `journal_agent`). Le service attend le résultat jusqu'à `attendre` secondes (90 par défaut) et rend
   `etat`, `code`, `sortie`, `erreur`, `duree_s`. Au-delà de `delai` (60 s par défaut, 900 au plus) la commande est
   arrêtée sur le PC.
3. Relire : `pc_parental.depannage_resultat` avec `id` (et `attendre` si la commande tourne encore), ou sans rien pour
   les sessions ouvertes et les 30 dernières commandes.
4. Fermer : `pc_parental.depannage_arreter`. Sinon la session se ferme seule à l'échéance.

États d'une commande : `en_attente` (pas encore prise par l'agent), `remis`, `termine` (le code dit la suite),
`erreur` (lancement impossible), `delai_depasse`, `expire` (l'agent n'a pas répondu à temps : PC éteint, hors ligne),
`annule` (session fermée).

## Garde-fous

- Fermé par défaut, ouvert par appareil et pour une durée bornée. Les sessions vivent en mémoire : un redémarrage de
  Home Assistant les ferme toutes (un simple rechargement de Vision les garde).
- Services réservés aux administrateurs de Home Assistant.
- Rien n'écoute sur le PC : l'agent va chercher les ordres chez Home Assistant avec l'identifiant et le secret de son
  appareil, comme pour son relevé. Un autre appareil ne voit pas les ordres et ne peut pas rendre leurs résultats.
- Journal : chaque ouverture, fermeture et commande est écrite dans le journal de Home Assistant (WARNING) et sur le
  bus (`pc_parental_depannage`) ; sur le PC, `%ProgramData%\HAParental\depannage.log` garde les commandes complètes
  et leurs résultats (taille, code, durée).
- Les commandes tournent en compte SYSTEM, comme l'agent. Cela ne donne pas plus de pouvoir qu'aujourd'hui : un
  administrateur de Home Assistant pouvait déjà pousser une nouvelle version de l'agent.
- Pas de session interactive : la commande ne voit pas le bureau de l'utilisateur (session 0).

## Contrat avec l'agent

- Relevé (`/api/pc_parental/poll`) : la réponse porte `depannage: {"actif": false}` ou
  `{"actif": true, "jusqua": <horodatage UNIX>, "intervalle": 2}`.
- Tant que la session est ouverte, ou qu'un résultat attend, l'agent appelle toutes les 2 s
  `POST /api/pc_parental/depannage` avec `{"id", "secret", "resultats": [{"id", "etat", "code", "sortie", "erreur",
  "duree_s"}]}`. Réponse : `{"ok", "actif", "jusqua", "ordres": [{"id", "script", "delai"}], "acquittes": [ids]}`.
- Un ordre est redonné tant que son résultat n'est pas arrivé ; l'agent garde les identifiants déjà lancés et ne
  relance jamais le même. Un résultat est renvoyé tant qu'il n'est pas acquitté.
- L'agent lance chaque ordre dans un `powershell.exe` à part, sans bloquer sa boucle ; sortie et erreurs sont bornées
  à 60 000 caractères (début et fin gardés).

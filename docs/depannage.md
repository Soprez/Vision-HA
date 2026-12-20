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

## Captures d'écran (intégration 2.5.12.37, agent 1.99.0)

Pour voir ce que la personne voit (un message d'erreur, une fenêtre bloquée), sans lui demander de photographier
l'écran.

1. Ouvrir la session **avec les captures** : `pc_parental.depannage_autoriser` avec `pc`, `minutes` et
   `captures: true`. Sans cette option, toute capture est refusée.
2. Prendre la capture : `pc_parental.depannage_capture` en demandant une réponse, avec `pc` et `ecran` : `actif`
   (l'écran de la fenêtre au premier plan, par défaut), `tous` ou un numéro (`1`, `2`…, de gauche à droite). Le
   service attend l'image jusqu'à `attendre` secondes (60 par défaut) et rend `etat`, `largeur`, `hauteur`, `octets`,
   `restantes` et `entite`, l'entité image où lire la capture.
3. Lire l'image : l'entité `entite` (« Capture du dépannage », cachée, rattachée à l'appareil Vision), par exemple
   avec l'outil d'image du MCP de Home Assistant. Elle montre la capture la plus récente, tous appareils confondus.

Ce que voit la personne devant le PC :

- à l'ouverture, une notification dit que les captures d'écran sont permises et jusqu'à quelle heure ;
- tant qu'elles le sont, un témoin reste en haut de l'écran : « Dépannage à distance : captures d'écran possibles
  jusqu'à 15h25 » ;
- avant chaque capture, le témoin annonce « Capture d'écran pour le dépannage dans 3 s », s'efface le temps de la
  prise, puis dit « Capture envoyée au dépannage ».

Où passe l'image : le témoin (`pc_parental/depannage_temoin/temoin.ps1`) tourne dans la session de l'utilisateur,
lancé par l'agent comme le compte à rebours, et fait la capture avec les fonctions d'écran standard de Windows. Son
script n'est pas dans l'agent : Home Assistant l'envoie au premier échange d'une session avec captures. Un antivirus
qui s'en méfie (Microsoft Defender reconnaît des scripts PowerShell de capture d'écran comme outils d'attaque) ne
bloque donc que le témoin, jamais l'agent. Il dépose un JPEG de 1920 px au plus dans
`%ProgramData%\HAParental-session`, que l'agent reprend et efface dans les deux secondes. Home Assistant le garde en
mémoire seulement : jamais sur le disque, jamais dans l'historique. L'image disparaît à la fermeture de la session ou
au bout de 15 minutes. Le journal (`depannage.log` sur le PC, journal de Home Assistant) note chaque capture, sans
l'image.

Limites : 20 captures par session ; 30 s pour répondre, sinon `delai_depasse`. Erreurs possibles :
`captures_non_permises`, `aucune_session` (personne n'est connecté), `temoin_muet` (session verrouillée, témoin
fermé ou bloqué), `capture_echouee: …` (message de Windows), `image_refusee` (pas un JPEG, plus de 4 Mo ou un lien à la place
du fichier), `image_illisible`, `session_fermee`, `agent_sans_capture` (agent PC antérieur à 1.99.0).

Vie privée : la capture montre tout ce qui est à l'écran, messages et mots de passe affichés compris, et l'image
quitte la maison si on la lit depuis un assistant en ligne. Ne l'ouvrir que pour un dépannage, quand la personne est
prévenue. Un antivirus qui bloque le témoin ne se contourne pas : on le signale comme faux positif à l'éditeur, ou
on s'en passe.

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
- Pas de session interactive : la commande ne voit pas le bureau de l'utilisateur (session 0). Seules les captures
  d'écran, quand elles sont permises, passent par la session de l'utilisateur, et toujours de façon visible.

## Contrat avec l'agent

- Relevé (`/api/pc_parental/poll`) : la réponse porte `depannage: {"actif": false}` ou
  `{"actif": true, "jusqua": <horodatage UNIX>, "intervalle": 2}`.
- Tant que la session est ouverte, ou qu'un résultat attend, l'agent appelle toutes les 2 s
  `POST /api/pc_parental/depannage` avec `{"id", "secret", "resultats": [{"id", "etat", "code", "sortie", "erreur",
  "duree_s"}]}`. Réponse : `{"ok", "actif", "jusqua", "ordres": [{"id", "script", "delai"}], "acquittes": [ids]}`.
- Un ordre est redonné tant que son résultat n'est pas arrivé ; l'agent garde les identifiants déjà lancés et ne
  relance jamais le même. Un résultat est renvoyé tant qu'il n'est pas acquitté.
- Captures (2.5.12.37) : le relevé et l'échange portent aussi `captures` (vrai si la session les permet). Un ordre de
  capture porte `type: "capture"` et `ecran`, avec un `script` vide (un agent plus ancien lance donc un script vide
  et ne rend pas d'image : erreur lisible). Le résultat porte `image` (JPEG en base64), `largeur` et `hauteur`.
- L'agent lance chaque ordre dans un `powershell.exe` à part, sans bloquer sa boucle ; sortie et erreurs sont bornées
  à 60 000 caractères (début et fin gardés).

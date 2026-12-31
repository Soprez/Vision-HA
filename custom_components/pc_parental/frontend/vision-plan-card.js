/*
 * Vision — carte « Plan du lieu » (2.5.12.110) : les vues montrées sur l'accueil et l'écran de veille des appareils.
 *
 * Pour chaque vue : le niveau (étage de Home Assistant), les informations des pièces, les caméras (jamais, à la
 * détection, toujours), les appareils, et l'image du plan (facultative) sur laquelle on place les pièces.
 * Administrateurs seulement. API pc_parental/plan/admin (plan_lieu.py) ; chaque changement est enregistré tout de suite.
 */
// ---- i18n:debut — les textes de cette carte, dans les six langues de Vision (fr source, en repli) ----
const TEXTES = /*i18n-json*/{
  "fr": {
    "carte_nom": "Vision — Plan du lieu",
    "carte_description": "Un niveau, ses pièces et ses caméras sur l'accueil et la veille des appareils choisis.",
    "titre": "Plan du lieu",
    "aide": "Une vue montre un niveau sur l'accueil ou l'écran de veille : ses pièces, leur température, leurs lumières et les caméras. Les pièces et les capteurs viennent de Home Assistant.",
    "vue": "Vue",
    "vue_n": "Vue {n}",
    "aucune_vue": "Aucune vue pour l'instant.",
    "ajouter": "Ajouter une vue",
    "supprimer": "Supprimer cette vue",
    "supprimer_sur": "Confirmer la suppression",
    "nom": "Nom",
    "niveau": "Niveau",
    "niveau_tous": "Toutes les pièces",
    "sans_niveau": "Home Assistant n'a pas encore d'étage. Crée-les pour montrer un niveau à la fois.",
    "ouvrir_pieces": "Ouvrir les pièces et étages",
    "infos": "Montrer",
    "info_temperature": "Températures",
    "info_lumieres": "Lumières allumées",
    "info_ecrans": "Écrans allumés (télés, PC)",
    "info_mode": "Mode du lieu",
    "info_reseau": "Box internet",
    "mode_absent": "Choisis d'abord le mode dans la carte des réglages de Vision, fenêtre des PC.",
    "defile": "Défilement",
    "defile_niveau": "Tout le niveau",
    "defile_pieces": "Pièce par pièce",
    "duree_piece": "Secondes par pièce",
    "defile_aide": "Chaque pièce passe à son tour, avec ce qui est allumé et éteint.",
    "piloter": "Ouvrir en grand et commander",
    "piloter_aide": "OK ou un toucher ouvre les pièces, les caméras en direct, le chauffage et le mode. Toute personne devant l'écran peut alors les changer.",
    "reseau_titre": "Box internet : ses capteurs",
    "reseau_aide": "Pour toutes les vues qui montrent la box. Vision lit ces capteurs, il ne coupe rien.",
    "reseau_etat": "Connexion",
    "reseau_descendant": "Débit descendant",
    "reseau_montant": "Débit montant",
    "reseau_wifi": "Wi-Fi",
    "reseau_aucun": "Ne pas montrer",
    "reseau_deviner": "Prendre les capteurs trouvés",
    "ou": "Où",
    "ou_accueil": "Accueil",
    "ou_veille": "Écran de veille",
    "duree": "Durée à l'écran (s)",
    "plus_tot": "Montrer plus tôt",
    "plus_tard": "Montrer plus tard",
    "ordre_aide": "Les vues défilent dans cet ordre, chacune pendant sa durée. Une détection montre aussitôt la vue de sa caméra.",
    "seul": "À la place des tableaux de bord",
    "appareils": "Appareils",
    "appareils_vide": "Aucun appareil Android inscrit.",
    "cameras": "Caméras",
    "cameras_vide": "Aucune caméra dans Home Assistant.",
    "mode_jamais": "Jamais",
    "mode_detection": "À la détection",
    "mode_toujours": "Toujours",
    "detecteur": "Détection de {nom}",
    "detecteur_aucun": "Aucune détection",
    "apres": "Secondes après la détection",
    "image": "Image du plan",
    "image_aide": "Facultatif. Sans image, l'appareil montre une carte par pièce. L'image reste dans ton Home Assistant.",
    "image_eteint": "Lumières éteintes",
    "image_allume": "Lumières allumées (facultatif)",
    "image_retirer": "Retirer l'image",
    "placer": "Pièce à placer",
    "placer_aide": "Choisis une pièce, puis touche le plan à l'endroit de son étiquette. Le numéro est celui de la liste, ✓ : déjà placée.",
    "placer_x": "Horizontal (%)",
    "placer_y": "Vertical (%)",
    "placer_retirer": "Retirer du plan",
    "publics_titre": "Caméras de l'écran de veille : pour qui",
    "publics_aide": "Un profil décoché ne reçoit plus ces caméras, ni sur l'accueil ni en veille.",
    "public_affichage": "Écrans communs",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Enregistré.",
    "chargement": "Chargement…",
    "erreur_image": "Image illisible : choisis un fichier PNG, JPEG ou WebP.",
    "erreur_image_lourde": "Image trop lourde : 8 Mo au plus.",
    "erreur_defaut": "Action impossible pour le moment : réessaie.",
    "erreur_admin": "Réservé aux administrateurs de Home Assistant."
  },
  "en": {
    "carte_nom": "Vision — Floor plan",
    "carte_description": "A floor, its rooms and its cameras on the home screen and screensaver of the chosen devices.",
    "titre": "Floor plan",
    "aide": "A view shows one floor on the home screen or the screensaver: its rooms, their temperature, their lights and the cameras. Rooms and sensors come from Home Assistant.",
    "vue": "View",
    "vue_n": "View {n}",
    "aucune_vue": "No view yet.",
    "ajouter": "Add a view",
    "supprimer": "Delete this view",
    "supprimer_sur": "Confirm deletion",
    "nom": "Name",
    "niveau": "Floor",
    "niveau_tous": "All rooms",
    "sans_niveau": "Home Assistant has no floor yet. Create them to show one floor at a time.",
    "ouvrir_pieces": "Open areas and floors",
    "infos": "Show",
    "info_temperature": "Temperatures",
    "info_lumieres": "Lights that are on",
    "info_ecrans": "Screens that are on (TVs, PCs)",
    "info_mode": "Mode of the place",
    "info_reseau": "Internet router",
    "mode_absent": "First choose the mode in the Vision settings card, PC window.",
    "defile": "Rotation",
    "defile_niveau": "Whole floor",
    "defile_pieces": "Room by room",
    "duree_piece": "Seconds per room",
    "defile_aide": "Each room takes its turn, with what is on and off.",
    "piloter": "Open full screen and control",
    "piloter_aide": "OK or a tap opens the rooms, live cameras, heating and mode. Anyone in front of the screen can then change them.",
    "reseau_titre": "Internet router: its sensors",
    "reseau_aide": "For every view that shows the router. Vision reads these sensors, it never switches anything off.",
    "reseau_etat": "Connection",
    "reseau_descendant": "Download rate",
    "reseau_montant": "Upload rate",
    "reseau_wifi": "Wi-Fi",
    "reseau_aucun": "Do not show",
    "reseau_deviner": "Use the sensors found",
    "ou": "Where",
    "ou_accueil": "Main screen",
    "ou_veille": "Screensaver",
    "duree": "Time on screen (s)",
    "plus_tot": "Show earlier",
    "plus_tard": "Show later",
    "ordre_aide": "Views scroll in this order, each for its own time. A detection shows the view of its camera at once.",
    "seul": "Instead of the dashboards",
    "appareils": "Devices",
    "appareils_vide": "No Android device enrolled.",
    "cameras": "Cameras",
    "cameras_vide": "No camera in Home Assistant.",
    "mode_jamais": "Never",
    "mode_detection": "On detection",
    "mode_toujours": "Always",
    "detecteur": "Detection for {nom}",
    "detecteur_aucun": "No detection",
    "apres": "Seconds after the detection",
    "image": "Plan image",
    "image_aide": "Optional. Without an image, the device shows one card per room. The image stays in your Home Assistant.",
    "image_eteint": "Lights off",
    "image_allume": "Lights on (optional)",
    "image_retirer": "Remove the image",
    "placer": "Room to place",
    "placer_aide": "Choose a room, then tap the plan where its label goes. The number is the one in the list; ✓ means placed.",
    "placer_x": "Horizontal (%)",
    "placer_y": "Vertical (%)",
    "placer_retirer": "Remove from the plan",
    "publics_titre": "Screensaver cameras: for whom",
    "publics_aide": "An unticked profile no longer receives these cameras, on the home screen or the screensaver.",
    "public_affichage": "Shared screens",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Saved.",
    "chargement": "Loading…",
    "erreur_image": "Unreadable image: choose a PNG, JPEG or WebP file.",
    "erreur_image_lourde": "Image too large: 8 MB at most.",
    "erreur_defaut": "Not possible right now: try again.",
    "erreur_admin": "Only for Home Assistant administrators."
  },
  "de": {
    "carte_nom": "Vision — Grundriss",
    "carte_description": "Ein Stockwerk mit Räumen und Kameras auf Startseite und Bildschirmschoner der gewählten Geräte.",
    "titre": "Grundriss",
    "aide": "Eine Ansicht zeigt ein Stockwerk auf der Startseite oder im Bildschirmschoner: Räume, Temperatur, Licht und Kameras. Räume und Sensoren kommen aus Home Assistant.",
    "vue": "Ansicht",
    "vue_n": "Ansicht {n}",
    "aucune_vue": "Noch keine Ansicht.",
    "ajouter": "Ansicht hinzufügen",
    "supprimer": "Diese Ansicht löschen",
    "supprimer_sur": "Löschen bestätigen",
    "nom": "Name",
    "niveau": "Stockwerk",
    "niveau_tous": "Alle Räume",
    "sans_niveau": "Home Assistant hat noch keine Etagen. Lege sie an, um ein Stockwerk nach dem anderen zu zeigen.",
    "ouvrir_pieces": "Bereiche und Etagen öffnen",
    "infos": "Anzeigen",
    "info_temperature": "Temperaturen",
    "info_lumieres": "Eingeschaltete Lichter",
    "info_ecrans": "Eingeschaltete Bildschirme (TV, PC)",
    "info_mode": "Modus des Ortes",
    "info_reseau": "Internet-Router",
    "mode_absent": "Wähle zuerst den Modus in der Karte der Vision-Einstellungen, PC-Fenster.",
    "defile": "Wechsel",
    "defile_niveau": "Ganzes Stockwerk",
    "defile_pieces": "Raum für Raum",
    "duree_piece": "Sekunden pro Raum",
    "defile_aide": "Jeder Raum kommt an die Reihe, mit allem, was an und aus ist.",
    "piloter": "Im Vollbild öffnen und steuern",
    "piloter_aide": "OK oder ein Tippen öffnet Räume, Live-Kameras, Heizung und Modus. Jeder vor dem Bildschirm kann sie dann ändern.",
    "reseau_titre": "Internet-Router: seine Sensoren",
    "reseau_aide": "Für alle Ansichten mit dem Router. Vision liest diese Sensoren und schaltet nichts ab.",
    "reseau_etat": "Verbindung",
    "reseau_descendant": "Download-Rate",
    "reseau_montant": "Upload-Rate",
    "reseau_wifi": "WLAN",
    "reseau_aucun": "Nicht anzeigen",
    "reseau_deviner": "Gefundene Sensoren nehmen",
    "ou": "Wo",
    "ou_accueil": "Startseite",
    "ou_veille": "Bildschirmschoner",
    "duree": "Anzeigedauer (s)",
    "plus_tot": "Früher zeigen",
    "plus_tard": "Später zeigen",
    "ordre_aide": "Die Ansichten wechseln in dieser Reihenfolge, jede für ihre Dauer. Eine Erkennung zeigt sofort die Ansicht ihrer Kamera.",
    "seul": "Anstelle der Dashboards",
    "appareils": "Geräte",
    "appareils_vide": "Kein Android-Gerät angemeldet.",
    "cameras": "Kameras",
    "cameras_vide": "Keine Kamera in Home Assistant.",
    "mode_jamais": "Nie",
    "mode_detection": "Bei Erkennung",
    "mode_toujours": "Immer",
    "detecteur": "Erkennung für {nom}",
    "detecteur_aucun": "Keine Erkennung",
    "apres": "Sekunden nach der Erkennung",
    "image": "Bild des Grundrisses",
    "image_aide": "Optional. Ohne Bild zeigt das Gerät eine Karte pro Raum. Das Bild bleibt in deinem Home Assistant.",
    "image_eteint": "Licht aus",
    "image_allume": "Licht an (optional)",
    "image_retirer": "Bild entfernen",
    "placer": "Zu platzierender Raum",
    "placer_aide": "Wähle einen Raum und tippe dann auf die Stelle für sein Etikett. Die Nummer steht in der Liste, ✓: schon platziert.",
    "placer_x": "Horizontal (%)",
    "placer_y": "Vertikal (%)",
    "placer_retirer": "Vom Grundriss entfernen",
    "publics_titre": "Kameras im Bildschirmschoner: für wen",
    "publics_aide": "Ein abgewähltes Profil erhält diese Kameras nicht mehr, weder auf der Startseite noch im Bildschirmschoner.",
    "public_affichage": "Gemeinsame Bildschirme",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Gespeichert.",
    "chargement": "Wird geladen…",
    "erreur_image": "Bild nicht lesbar: Wähle eine PNG-, JPEG- oder WebP-Datei.",
    "erreur_image_lourde": "Bild zu groß: höchstens 8 MB.",
    "erreur_defaut": "Im Moment nicht möglich: Versuche es erneut.",
    "erreur_admin": "Nur für Administratoren von Home Assistant."
  },
  "es": {
    "carte_nom": "Vision — Plano",
    "carte_description": "Una planta, sus habitaciones y sus cámaras en el inicio y el salvapantallas de los dispositivos elegidos.",
    "titre": "Plano",
    "aide": "Una vista muestra una planta en el inicio o el salvapantallas: sus habitaciones, su temperatura, sus luces y las cámaras. Las habitaciones y los sensores vienen de Home Assistant.",
    "vue": "Vista",
    "vue_n": "Vista {n}",
    "aucune_vue": "Ninguna vista por ahora.",
    "ajouter": "Añadir una vista",
    "supprimer": "Eliminar esta vista",
    "supprimer_sur": "Confirmar la eliminación",
    "nom": "Nombre",
    "niveau": "Planta",
    "niveau_tous": "Todas las habitaciones",
    "sans_niveau": "Home Assistant aún no tiene plantas. Créalas para mostrar una planta cada vez.",
    "ouvrir_pieces": "Abrir áreas y plantas",
    "infos": "Mostrar",
    "info_temperature": "Temperaturas",
    "info_lumieres": "Luces encendidas",
    "info_ecrans": "Pantallas encendidas (TV, PC)",
    "info_mode": "Modo del lugar",
    "info_reseau": "Router de internet",
    "mode_absent": "Elige antes el modo en la tarjeta de ajustes de Vision, ventana de los PC.",
    "defile": "Rotación",
    "defile_niveau": "Toda la planta",
    "defile_pieces": "Habitación por habitación",
    "duree_piece": "Segundos por habitación",
    "defile_aide": "Cada habitación pasa por turno, con lo que está encendido y apagado.",
    "piloter": "Abrir a pantalla completa y controlar",
    "piloter_aide": "OK o un toque abre las habitaciones, las cámaras en directo, la calefacción y el modo. Cualquiera ante la pantalla puede cambiarlos.",
    "reseau_titre": "Router de internet: sus sensores",
    "reseau_aide": "Para todas las vistas que muestran el router. Vision lee estos sensores, no corta nada.",
    "reseau_etat": "Conexión",
    "reseau_descendant": "Velocidad de bajada",
    "reseau_montant": "Velocidad de subida",
    "reseau_wifi": "Wi-Fi",
    "reseau_aucun": "No mostrar",
    "reseau_deviner": "Usar los sensores encontrados",
    "ou": "Dónde",
    "ou_accueil": "Inicio",
    "ou_veille": "Salvapantallas",
    "duree": "Duración en pantalla (s)",
    "plus_tot": "Mostrar antes",
    "plus_tard": "Mostrar después",
    "ordre_aide": "Las vistas pasan en este orden, cada una durante su tiempo. Una detección muestra enseguida la vista de su cámara.",
    "seul": "En lugar de los paneles",
    "appareils": "Dispositivos",
    "appareils_vide": "Ningún dispositivo Android inscrito.",
    "cameras": "Cámaras",
    "cameras_vide": "Ninguna cámara en Home Assistant.",
    "mode_jamais": "Nunca",
    "mode_detection": "Al detectar",
    "mode_toujours": "Siempre",
    "detecteur": "Detección de {nom}",
    "detecteur_aucun": "Sin detección",
    "apres": "Segundos tras la detección",
    "image": "Imagen del plano",
    "image_aide": "Opcional. Sin imagen, el dispositivo muestra una tarjeta por habitación. La imagen se queda en tu Home Assistant.",
    "image_eteint": "Luces apagadas",
    "image_allume": "Luces encendidas (opcional)",
    "image_retirer": "Quitar la imagen",
    "placer": "Habitación que colocar",
    "placer_aide": "Elige una habitación y toca el plano donde va su etiqueta. El número es el de la lista; ✓: ya colocada.",
    "placer_x": "Horizontal (%)",
    "placer_y": "Vertical (%)",
    "placer_retirer": "Quitar del plano",
    "publics_titre": "Cámaras del salvapantallas: para quién",
    "publics_aide": "Un perfil desmarcado deja de recibir estas cámaras, en el inicio y en el salvapantallas.",
    "public_affichage": "Pantallas comunes",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Guardado.",
    "chargement": "Cargando…",
    "erreur_image": "Imagen ilegible: elige un archivo PNG, JPEG o WebP.",
    "erreur_image_lourde": "Imagen demasiado grande: 8 MB como máximo.",
    "erreur_defaut": "No es posible ahora: inténtalo de nuevo.",
    "erreur_admin": "Solo para administradores de Home Assistant."
  },
  "it": {
    "carte_nom": "Vision — Planimetria",
    "carte_description": "Un piano, le sue stanze e le sue telecamere nella home e nel salvaschermo dei dispositivi scelti.",
    "titre": "Planimetria",
    "aide": "Una vista mostra un piano nella home o nel salvaschermo: le stanze, la temperatura, le luci e le telecamere. Stanze e sensori arrivano da Home Assistant.",
    "vue": "Vista",
    "vue_n": "Vista {n}",
    "aucune_vue": "Ancora nessuna vista.",
    "ajouter": "Aggiungi una vista",
    "supprimer": "Elimina questa vista",
    "supprimer_sur": "Conferma l'eliminazione",
    "nom": "Nome",
    "niveau": "Piano",
    "niveau_tous": "Tutte le stanze",
    "sans_niveau": "Home Assistant non ha ancora piani. Creali per mostrare un piano alla volta.",
    "ouvrir_pieces": "Apri aree e piani",
    "infos": "Mostra",
    "info_temperature": "Temperature",
    "info_lumieres": "Luci accese",
    "info_ecrans": "Schermi accesi (TV, PC)",
    "info_mode": "Modalità del luogo",
    "info_reseau": "Router internet",
    "mode_absent": "Scegli prima la modalità nella scheda delle impostazioni di Vision, finestra dei PC.",
    "defile": "Scorrimento",
    "defile_niveau": "Tutto il piano",
    "defile_pieces": "Stanza per stanza",
    "duree_piece": "Secondi per stanza",
    "defile_aide": "Ogni stanza passa a turno, con ciò che è acceso e spento.",
    "piloter": "Apri a schermo intero e comanda",
    "piloter_aide": "OK o un tocco apre stanze, telecamere in diretta, riscaldamento e modalità. Chiunque sia davanti allo schermo può cambiarli.",
    "reseau_titre": "Router internet: i suoi sensori",
    "reseau_aide": "Per tutte le viste che mostrano il router. Vision legge questi sensori, non spegne nulla.",
    "reseau_etat": "Connessione",
    "reseau_descendant": "Velocità in download",
    "reseau_montant": "Velocità in upload",
    "reseau_wifi": "Wi-Fi",
    "reseau_aucun": "Non mostrare",
    "reseau_deviner": "Usa i sensori trovati",
    "ou": "Dove",
    "ou_accueil": "Home",
    "ou_veille": "Salvaschermo",
    "duree": "Durata sullo schermo (s)",
    "plus_tot": "Mostra prima",
    "plus_tard": "Mostra dopo",
    "ordre_aide": "Le viste scorrono in quest'ordine, ciascuna per la sua durata. Un rilevamento mostra subito la vista della sua telecamera.",
    "seul": "Al posto delle plance",
    "appareils": "Dispositivi",
    "appareils_vide": "Nessun dispositivo Android registrato.",
    "cameras": "Telecamere",
    "cameras_vide": "Nessuna telecamera in Home Assistant.",
    "mode_jamais": "Mai",
    "mode_detection": "Al rilevamento",
    "mode_toujours": "Sempre",
    "detecteur": "Rilevamento di {nom}",
    "detecteur_aucun": "Nessun rilevamento",
    "apres": "Secondi dopo il rilevamento",
    "image": "Immagine della planimetria",
    "image_aide": "Facoltativo. Senza immagine, il dispositivo mostra una scheda per stanza. L'immagine resta nel tuo Home Assistant.",
    "image_eteint": "Luci spente",
    "image_allume": "Luci accese (facoltativo)",
    "image_retirer": "Rimuovi l'immagine",
    "placer": "Stanza da posizionare",
    "placer_aide": "Scegli una stanza, poi tocca il punto della sua etichetta. Il numero è quello dell'elenco; ✓: già posizionata.",
    "placer_x": "Orizzontale (%)",
    "placer_y": "Verticale (%)",
    "placer_retirer": "Togli dalla planimetria",
    "publics_titre": "Telecamere del salvaschermo: per chi",
    "publics_aide": "Un profilo deselezionato non riceve più queste telecamere, né nella home né nel salvaschermo.",
    "public_affichage": "Schermi comuni",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Salvato.",
    "chargement": "Caricamento…",
    "erreur_image": "Immagine illeggibile: scegli un file PNG, JPEG o WebP.",
    "erreur_image_lourde": "Immagine troppo grande: massimo 8 MB.",
    "erreur_defaut": "Non è possibile ora: riprova.",
    "erreur_admin": "Solo per gli amministratori di Home Assistant."
  },
  "nl": {
    "carte_nom": "Vision — Plattegrond",
    "carte_description": "Een verdieping met kamers en camera's op het startscherm en de screensaver van de gekozen apparaten.",
    "titre": "Plattegrond",
    "aide": "Een weergave toont één verdieping op het startscherm of de screensaver: de kamers, hun temperatuur, hun lampen en de camera's. Kamers en sensoren komen uit Home Assistant.",
    "vue": "Weergave",
    "vue_n": "Weergave {n}",
    "aucune_vue": "Nog geen weergave.",
    "ajouter": "Weergave toevoegen",
    "supprimer": "Deze weergave verwijderen",
    "supprimer_sur": "Verwijderen bevestigen",
    "nom": "Naam",
    "niveau": "Verdieping",
    "niveau_tous": "Alle kamers",
    "sans_niveau": "Home Assistant heeft nog geen verdiepingen. Maak ze aan om één verdieping tegelijk te tonen.",
    "ouvrir_pieces": "Ruimtes en verdiepingen openen",
    "infos": "Tonen",
    "info_temperature": "Temperaturen",
    "info_lumieres": "Lampen die aan zijn",
    "info_ecrans": "Schermen die aan zijn (tv, pc)",
    "info_mode": "Modus van de plek",
    "info_reseau": "Internetrouter",
    "mode_absent": "Kies eerst de modus in de kaart met Vision-instellingen, pc-venster.",
    "defile": "Wisselen",
    "defile_niveau": "Hele verdieping",
    "defile_pieces": "Kamer voor kamer",
    "duree_piece": "Seconden per kamer",
    "defile_aide": "Elke kamer komt aan de beurt, met wat aan en uit is.",
    "piloter": "Schermvullend openen en bedienen",
    "piloter_aide": "OK of een tik opent kamers, livecamera's, verwarming en modus. Iedereen bij het scherm kan ze dan wijzigen.",
    "reseau_titre": "Internetrouter: de sensoren",
    "reseau_aide": "Voor alle weergaven met de router. Vision leest deze sensoren en schakelt niets uit.",
    "reseau_etat": "Verbinding",
    "reseau_descendant": "Downloadsnelheid",
    "reseau_montant": "Uploadsnelheid",
    "reseau_wifi": "Wifi",
    "reseau_aucun": "Niet tonen",
    "reseau_deviner": "Gevonden sensoren gebruiken",
    "ou": "Waar",
    "ou_accueil": "Startscherm",
    "ou_veille": "Screensaver",
    "duree": "Duur op het scherm (s)",
    "plus_tot": "Eerder tonen",
    "plus_tard": "Later tonen",
    "ordre_aide": "Weergaven wisselen in deze volgorde, elk voor de eigen duur. Een detectie toont meteen de weergave van die camera.",
    "seul": "In plaats van de dashboards",
    "appareils": "Apparaten",
    "appareils_vide": "Geen Android-apparaat aangemeld.",
    "cameras": "Camera's",
    "cameras_vide": "Geen camera in Home Assistant.",
    "mode_jamais": "Nooit",
    "mode_detection": "Bij detectie",
    "mode_toujours": "Altijd",
    "detecteur": "Detectie van {nom}",
    "detecteur_aucun": "Geen detectie",
    "apres": "Seconden na de detectie",
    "image": "Afbeelding van de plattegrond",
    "image_aide": "Optioneel. Zonder afbeelding toont het apparaat één kaart per kamer. De afbeelding blijft in je Home Assistant.",
    "image_eteint": "Lampen uit",
    "image_allume": "Lampen aan (optioneel)",
    "image_retirer": "Afbeelding verwijderen",
    "placer": "Te plaatsen kamer",
    "placer_aide": "Kies een kamer en tik op de plek van het label. Het nummer staat in de lijst; ✓: al geplaatst.",
    "placer_x": "Horizontaal (%)",
    "placer_y": "Verticaal (%)",
    "placer_retirer": "Van de plattegrond halen",
    "publics_titre": "Camera's op de screensaver: voor wie",
    "publics_aide": "Een uitgevinkt profiel krijgt deze camera's niet meer, niet op het startscherm en niet op de screensaver.",
    "public_affichage": "Gedeelde schermen",
    "public_parent": "{Decideurs}",
    "public_enfant": "{Demandeurs}",
    "enregistre": "Opgeslagen.",
    "chargement": "Laden…",
    "erreur_image": "Onleesbare afbeelding: kies een PNG-, JPEG- of WebP-bestand.",
    "erreur_image_lourde": "Afbeelding te groot: maximaal 8 MB.",
    "erreur_defaut": "Nu niet mogelijk: probeer het opnieuw.",
    "erreur_admin": "Alleen voor beheerders van Home Assistant."
  }
}/*i18n-json:fin*/;
// Les catégories (étiquettes de la maison) : cette carte n'en affiche pas.
const CATEGORIES_I18N = /*i18n-categories*/{"jeux": {"fr": "Jeux", "en": "Games", "de": "Spiele", "es": "Juegos", "it": "Giochi", "nl": "Games"}, "videos": {"fr": "Vidéos", "en": "Videos", "de": "Videos", "es": "Vídeos", "it": "Video", "nl": "Video's"}, "reseaux_sociaux": {"fr": "Réseaux sociaux", "en": "Social media", "de": "Soziale Medien", "es": "Redes sociales", "it": "Social network", "nl": "Sociale media"}, "tv": {"fr": "TV", "en": "TV", "de": "TV", "es": "TV", "it": "TV", "nl": "tv"}, "vod": {"fr": "VOD", "en": "Streaming", "de": "Streaming", "es": "Streaming", "it": "Streaming", "nl": "Streaming"}, "musique": {"fr": "Musique", "en": "Music", "de": "Musik", "es": "Música", "it": "Musica", "nl": "Muziek"}, "ia": {"fr": "IA", "en": "AI", "de": "KI", "es": "IA", "it": "IA", "nl": "AI"}, "internet": {"fr": "Internet", "en": "Internet", "de": "Internet", "es": "Internet", "it": "Internet", "nl": "Internet"}, "travail": {"fr": "Travail", "en": "Work", "de": "Arbeit", "es": "Trabajo", "it": "Lavoro", "nl": "Werk"}, "creation": {"fr": "Création", "en": "Creativity", "de": "Kreativität", "es": "Creatividad", "it": "Creatività", "nl": "Creativiteit"}, "actu_medias": {"fr": "Actu & médias", "en": "News & media", "de": "Nachrichten & Medien", "es": "Noticias y medios", "it": "Notizie e media", "nl": "Nieuws & media"}, "pub_tracage": {"fr": "Pub & traçage", "en": "Ads & tracking", "de": "Werbung & Tracking", "es": "Anuncios y rastreo", "it": "Pubblicità e tracciamento", "nl": "Advertenties & tracking"}, "contournement": {"fr": "Contournement", "en": "Bypass tools", "de": "Umgehung", "es": "Elusión", "it": "Aggiramento", "nl": "Omzeiling"}, "dangereux": {"fr": "Dangereux", "en": "Dangerous", "de": "Gefährlich", "es": "Peligroso", "it": "Pericoloso", "nl": "Gevaarlijk"}, "adulte": {"fr": "Adulte", "en": "Adult", "de": "Erwachsene", "es": "Adultos", "it": "Adulti", "nl": "Volwassenen"}, "pegi_12": {"fr": "PEGI 12", "en": "PEGI 12", "de": "PEGI 12", "es": "PEGI 12", "it": "PEGI 12", "nl": "PEGI 12"}, "pegi_16": {"fr": "PEGI 16", "en": "PEGI 16", "de": "PEGI 16", "es": "PEGI 16", "it": "PEGI 16", "nl": "PEGI 16"}, "pegi_18": {"fr": "PEGI 18", "en": "PEGI 18", "de": "PEGI 18", "es": "PEGI 18", "it": "PEGI 18", "nl": "PEGI 18"}, "systeme": {"fr": "Système", "en": "System", "de": "System", "es": "Sistema", "it": "Sistema", "nl": "Systeem"}, "google": {"fr": "Google", "en": "Google", "de": "Google", "es": "Google", "it": "Google", "nl": "Google"}, "discord": {"fr": "Discord", "en": "Discord", "de": "Discord", "es": "Discord", "it": "Discord", "nl": "Discord"}, "annuaires_discord": {"fr": "Annuaires Discord", "en": "Discord directories", "de": "Discord-Verzeichnisse", "es": "Directorios de Discord", "it": "Directory Discord", "nl": "Discord-gidsen"}, "toujours_autorise": {"fr": "Toujours autorisé", "en": "Always allowed", "de": "Immer erlaubt", "es": "Siempre permitido", "it": "Sempre consentito", "nl": "Altijd toegestaan"}, "ecole": {"fr": "École", "en": "School", "de": "Schule", "es": "Escuela", "it": "Scuola", "nl": "School"}}/*i18n-categories:fin*/;
// ---- i18n:code — le même dans toutes les cartes de Vision (essai/i18n_cartes_test.py le vérifie) ----
// Langue : celle de l'utilisateur Home Assistant (hass.locale.language, sinon hass.language), sur deux lettres ;
// une langue que Vision ne parle pas → l'anglais. Un texte absent → l'anglais, puis le français, puis la clé.
const brutLangue = (hass) =>
  String((hass && ((hass.locale && hass.locale.language) || hass.language)) ||
    (typeof document !== "undefined" && document.documentElement && document.documentElement.lang) || "");
const langueDe = (hass) => {
  const base = brutLangue(hass).toLowerCase().split(/[-_]/)[0];
  return TEXTES[base] ? base : "en";
};
// La locale des dates, heures et nombres : l'étiquette complète (« de-CH ») si sa langue est parlée, sinon la langue.
const localeDe = (hass) => {
  const brut = brutLangue(hass).replace(/_/g, "-");
  const lg = langueDe(hass);
  return brut.toLowerCase().split("-")[0] === lg ? brut : lg;
};
let LANGUE = langueDe(null);
let LOCALE = localeDe(null);
// À l'arrivée de hass : rend la langue (une carte se redessine quand elle change).
const suivreLangue = (hass) => { LANGUE = langueDe(hass); LOCALE = localeDe(hass); return LANGUE; };
// Vocabulaire : Décideur, Demandeur, Lieu — jamais « maison », « parent », « enfant » écrits en dur. Les textes portent
// des champs {decideur} {decideurs} {demandeur} {demandeurs} {lieu} (et {Decideur}… avec majuscule initiale), remplis
// par tr(). Mots par défaut : ceux de pc_parental/vocabulaire.py (DEFAUTS, vérifié par le test) ; {lieu} : le nom du
// lieu configuré quand la carte le connaît, sinon un mot neutre par langue (lieu.DEFAUTS : « Lieu », « Place »…).
const VOCABULAIRE = /*i18n-vocabulaire*/{
  "fr": {"decideur": "décideur", "decideurs": "décideurs", "demandeur": "demandeur", "demandeurs": "demandeurs"},
  "en": {"decideur": "decider", "decideurs": "deciders", "demandeur": "requester", "demandeurs": "requesters"},
  "de": {"decideur": "Entscheider", "decideurs": "Entscheider", "demandeur": "Anfragender", "demandeurs": "Anfragende"},
  "es": {"decideur": "responsable", "decideurs": "responsables", "demandeur": "solicitante", "demandeurs": "solicitantes"},
  "it": {"decideur": "decisore", "decideurs": "decisori", "demandeur": "richiedente", "demandeurs": "richiedenti"},
  "nl": {"decideur": "beslisser", "decideurs": "beslissers", "demandeur": "aanvrager", "demandeurs": "aanvragers"}
}/*i18n-vocabulaire:fin*/;
const LIEU_DEFAUT = {"fr": "Lieu", "en": "Place", "de": "Ort", "es": "Lugar", "it": "Luogo", "nl": "Plek"};  // i18n-ignorer : lieu par défaut de chaque langue, lieu.DEFAUTS (vérifié par le test)
const CHAMPS_VOCABULAIRE = ["decideur", "decideurs", "demandeur", "demandeurs", "lieu"];
// Point unique de surcharge (nom du lieu reçu par la carte, futur réglage « Vocabulaire ») :
// poserVocabulaire({ lieu: "École", mots: { fr: { decideur: "responsable" } } }) — même forme que store.mots_vocabulaire.
const VOCABULAIRE_PERSO = { lieu: "", mots: {} };
const poserVocabulaire = (v) => {
  if (!v) return;
  if (typeof v.lieu === "string") VOCABULAIRE_PERSO.lieu = v.lieu.trim();
  if (v.mots && typeof v.mots === "object") VOCABULAIRE_PERSO.mots = v.mots;
};
const majuscule = (m) => (m ? m[0].toUpperCase() + m.slice(1) : m);
const vocabulaire = () => {
  const mots = Object.assign({}, VOCABULAIRE[LANGUE] || VOCABULAIRE.en);
  const perso = (VOCABULAIRE_PERSO.mots && VOCABULAIRE_PERSO.mots[LANGUE]) || {};
  for (const c of CHAMPS_VOCABULAIRE) if (typeof perso[c] === "string" && perso[c].trim()) mots[c] = perso[c].trim();
  if (!mots.lieu) mots.lieu = VOCABULAIRE_PERSO.lieu || LIEU_DEFAUT[LANGUE] || LIEU_DEFAUT.en;
  const sortie = {};
  for (const [c, v] of Object.entries(mots)) { sortie[c] = v; sortie[majuscule(c)] = majuscule(v); }
  return sortie;
};
const tr = (cle, champs) => {
  let texte = cle;
  for (const lg of [LANGUE, "en", "fr"]) {
    const x = TEXTES[lg] && TEXTES[lg][cle];
    if (typeof x === "string" && x !== "") { texte = x; break; }
  }
  if (!texte.includes("{")) return texte;
  const tous = Object.assign(vocabulaire(), champs || {});
  return texte.replace(/\{(\w+)\}/g, (m, k) => (tous[k] === undefined || tous[k] === null ? m : String(tous[k])));
};
// Pluriels : <clé>_one / <clé>_other, choisis par Intl.PluralRules (en français, 0 et 1 sont au singulier).
const trn = (cle, n, champs) => {
  let forme;
  try { forme = new Intl.PluralRules(LOCALE).select(n); } catch (e) { forme = n === 1 ? "one" : "other"; }
  return tr(`${cle}_${forme === "one" ? "one" : "other"}`, Object.assign({ n }, champs));
};
// Heures, dates et nombres : toujours par la locale, jamais écrits à la main.
const trHeure = (d) => d.toLocaleTimeString(LOCALE, { hour: "2-digit", minute: "2-digit" });
const trDate = (d, options) => new Intl.DateTimeFormat(LOCALE, options).format(d);
const trNombre = (n, options) => new Intl.NumberFormat(LOCALE, options).format(n);
// Les catégories gardent leur nom français dans les données : seul l'affichage les traduit (clé sans accents ni
// casse, « _ » pour le reste ; une catégorie inconnue, ou une maison en français, garde le nom tel qu'il est écrit).
const cleCategorie = (nom) => String(nom ?? "").normalize("NFKD").replace(/[^\x00-\x7f]/g, "").toLowerCase()
  .replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
const trCat = (nom) => {
  if (LANGUE === "fr") return nom;
  const e = CATEGORIES_I18N[cleCategorie(nom)];
  return (e && (e[LANGUE] || e.en)) || nom;
};
// ---- i18n:fin ----
const API = "pc_parental/plan/admin";
const LIEUX = ["accueil", "veille"];
const INFOS = ["temperature", "lumieres", "ecrans", "mode", "reseau"];
const DEFILES = ["niveau", "pieces"];
const RESEAU = ["etat", "descendant", "montant", "wifi"];
const BOX = "@reseau";  // la place de la box sur l'image (plan_lieu.BOX)
const MODES = ["jamais", "detection", "toujours"];
const GENRES = ["eteint", "allume"];
const POIDS_MAX = 8000000;
const esc = (t) =>
  String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const messageErreur = (e) => {
  const b = (e && e.body) || {};
  if (b.retour) return String(b.retour);
  if (b.error === "image" || b.error === "image_lourde") return tr("erreur_" + b.error);
  if (b.error === "admin" || (e && e.status_code === 401)) return tr("erreur_admin");
  return tr("erreur_defaut");
};

class VisionPlanCard extends HTMLElement {
  setConfig(config) { this._config = config || {}; }
  getCardSize() { return 8; }

  set hass(h) {
    const premier = !this._hass;
    this._hass = h;
    const langue = suivreLangue(h);
    if (premier) { this.attachShadow({ mode: "open" }); this._langue = langue; this._charger(); }
    else if (langue !== this._langue) { this._langue = langue; this._rendre(); }
  }

  get _vue() { return this._d && this._d.vues.find((v) => v.id === this._choix); }

  async _poser(d) {
    this._d = d;
    if (!this._vue) this._choix = d.vues.length ? d.vues[0].id : "";
    const v = this._vue;
    const version = v && v.images.eteint ? `${v.id}|${v.images.eteint}` : "";
    if (version !== this._apercuDe) {
      this._apercuDe = version;
      this._apercu = "";
      if (version) {
        try {
          const r = await this._hass.callApi("GET", `${API}?image=${encodeURIComponent(v.id)}`);
          if (this._apercuDe === version) this._apercu = "data:image/webp;base64," + r.image;
        } catch (e) { this._apercuDe = ""; }
      }
    }
  }

  async _charger() {
    try { await this._poser(await this._hass.callApi("GET", API)); this._erreur = ""; }
    catch (e) { this._erreur = messageErreur(e); }
    this._rendre();
  }

  async _envoyer(corps) {
    this._sur = false;
    try {
      const d = await this._hass.callApi("POST", API, corps);
      if (corps.action === "vue" && !corps.id) this._choix = d.vues[d.vues.length - 1].id;
      await this._poser(d);
      this._statut = tr("enregistre"); this._ko = false;
    } catch (e) { this._statut = messageErreur(e); this._ko = true; }
    this._rendre();
  }

  _changer(champs) { return this._envoyer({ action: "vue", id: this._vue.id, vue: champs }); }

  _nomVue(v) {
    const niveau = this._d.niveaux.find((n) => n.id === v.niveau);
    return v.nom || (niveau ? niveau.nom : tr("vue_n", { n: this._d.vues.indexOf(v) + 1 }));
  }

  _rendre() {
    if (!this.shadowRoot) return;
    const d = this._d;
    // Le champ qui avait la main la garde : la carte se redessine à chaque enregistrement.
    const actif = this.shadowRoot.activeElement && this.shadowRoot.activeElement.id;
    const corps = this._erreur ? `<div class="vide" role="alert">${esc(this._erreur)}</div>`
      : d ? this._contenu(d) : `<div class="vide">${esc(tr("chargement"))}</div>`;
    this.shadowRoot.innerHTML = `<style>${this._style()}</style><ha-card><div class="titre">${esc(tr("titre"))}</div>${corps}</ha-card>`;
    this._brancher();
    const retrouve = actif && this.shadowRoot.getElementById(actif);
    if (retrouve) retrouve.focus({ preventScroll: true });
  }

  _coches(champ, valeurs, choisies) {
    return `<div class="coches">${valeurs.map(([id, nom]) =>
      `<label class="coche"><input type="checkbox" id="${esc(champ + "-" + id)}" data-coche="${esc(champ)}" value="${esc(id)}" ${choisies.includes(id) ? "checked" : ""}> <span>${esc(nom)}</span></label>`).join("")}</div>`;
  }

  _options(valeurs, choisie) {
    return valeurs.map(([id, nom]) => `<option value="${esc(id)}" ${id === choisie ? "selected" : ""}>${esc(nom)}</option>`).join("");
  }

  _contenu(d) {
    const v = this._vue;
    const choix = d.vues.length > 1
      ? `<label class="champ">${esc(tr("vue"))} <select id="vue">${this._options(d.vues.map((x, i) => [x.id, `${i + 1}. ${this._nomVue(x)}`]), this._choix)}</select></label>` : "";
    const rang = d.vues.indexOf(v);
    const ordre = d.vues.length > 1 && v ? `<div class="ligne">
        <button class="lien" id="plus-tot" ${rang === 0 ? "disabled" : ""}>${esc(tr("plus_tot"))}</button>
        <button class="lien" id="plus-tard" ${rang === d.vues.length - 1 ? "disabled" : ""}>${esc(tr("plus_tard"))}</button></div>
      <div class="aide">${esc(tr("ordre_aide"))}</div>` : "";
    return `<div class="aide">${esc(tr("aide"))}</div>
      <div class="ligne">${choix}<button class="action" id="ajouter" ${d.vues.length >= d.max ? "disabled" : ""}>${esc(tr("ajouter"))}</button></div>${ordre}
      ${v ? this._reglages(d, v) : `<div class="vide">${esc(tr("aucune_vue"))}</div>`}
      <fieldset><legend>${esc(tr("publics_titre"))}</legend>
        ${this._coches("publics", d.publics.map((p) => [p, tr("public_" + p)]), d.cameras_publics)}
        <div class="aide">${esc(tr("publics_aide"))}</div></fieldset>
      <div class="statut ${this._ko ? "ko" : ""}" role="status">${esc(this._statut || "")}</div>`;
  }

  _reglages(d, v) {
    const niveaux = [["", tr("niveau_tous")], ...d.niveaux.map((n) => [n.id, n.nom])];
    const sansNiveau = d.niveaux.length ? "" : `<div class="aide">${esc(tr("sans_niveau"))}
      <a href="/config/areas" target="_top">${esc(tr("ouvrir_pieces"))}</a></div>`;
    const cameras = d.cameras.map((c) => {
      const prise = Object.prototype.hasOwnProperty.call(v.cameras, c.id);
      const connus = c.detecteurs.map((x) => [x.id, x.nom]);
      const actuel = v.cameras[c.id];
      if (actuel && !connus.some(([id]) => id === actuel)) {
        const e = this._hass.states && this._hass.states[actuel];
        connus.push([actuel, (e && e.attributes.friendly_name) || actuel]);
      }
      const detecteur = prise && v.cameras_mode !== "jamais"
        ? `<select id="det-${esc(c.id)}" data-detecteur="${esc(c.id)}" aria-label="${esc(tr("detecteur", { nom: c.nom }))}">${this._options([["", tr("detecteur_aucun")], ...connus], actuel)}</select>` : "";
      return `<div class="camera"><label class="coche"><input type="checkbox" id="cam-${esc(c.id)}" data-camera="${esc(c.id)}" ${prise ? "checked" : ""}> <span>${esc(c.nom)}</span></label>${detecteur}</div>`;
    }).join("");
    return `
      <div class="ligne">
        <label class="champ">${esc(tr("nom"))} <input type="text" id="nom" maxlength="40" value="${esc(v.nom)}"></label>
        <label class="champ">${esc(tr("niveau"))} <select id="niveau">${this._options(niveaux, v.niveau)}</select></label>
      </div>${sansNiveau}
      <fieldset><legend>${esc(tr("appareils"))}</legend>${d.appareils.length
        ? this._coches("appareils", d.appareils.map((a) => [a.id, a.nom]), v.appareils) : `<div class="aide">${esc(tr("appareils_vide"))}</div>`}</fieldset>
      <fieldset><legend>${esc(tr("ou"))}</legend>${this._coches("ou", LIEUX.map((o) => [o, tr("ou_" + o)]), v.ou)}
        ${v.ou.length ? `<div class="ligne"><label class="champ">${esc(tr("defile"))} <select id="defile">${this._options(DEFILES.map((x) => [x, tr("defile_" + x)]), v.defile)}</select></label>
        ${v.defile === "pieces"
          ? `<label class="champ">${esc(tr("duree_piece"))} <input type="number" id="duree-piece" data-nombre="duree_piece" min="5" max="60" value="${v.duree_piece}"></label></div><div class="aide">${esc(tr("defile_aide"))}</div>`
          : `<label class="champ">${esc(tr("duree"))} <input type="number" id="duree" data-nombre="duree" min="5" max="120" value="${v.duree}"></label></div>`}
        <label class="coche"><input type="checkbox" id="piloter" ${v.piloter ? "checked" : ""}> <span>${esc(tr("piloter"))}</span></label>
        <div class="aide">${esc(tr("piloter_aide"))}</div>` : ""}
        ${v.ou.includes("veille") ? `<label class="coche"><input type="checkbox" id="seul" ${v.seul ? "checked" : ""}> <span>${esc(tr("seul"))}</span></label>` : ""}</fieldset>
      <fieldset><legend>${esc(tr("infos"))}</legend>${this._coches("infos", INFOS.map((i) => [i, tr("info_" + i)]), v.infos)}
        ${v.infos.includes("mode") && !d.mode_choisi ? `<div class="aide">${esc(tr("mode_absent"))}</div>` : ""}</fieldset>
      ${v.infos.includes("reseau") ? this._reseau(d.reseau) : ""}
      <fieldset><legend>${esc(tr("cameras"))}</legend>
        <div class="ligne"><select id="mode" aria-label="${esc(tr("cameras"))}">${this._options(MODES.map((m) => [m, tr("mode_" + m)]), v.cameras_mode)}</select>
        ${v.cameras_mode === "jamais" ? "" : `<label class="champ">${esc(tr("apres"))} <input type="number" id="apres" data-nombre="apres" min="10" max="60" value="${v.apres}"></label>`}</div>
        ${v.cameras_mode === "jamais" ? "" : cameras || `<div class="aide">${esc(tr("cameras_vide"))}</div>`}</fieldset>
      ${this._plan(d, v)}
      <button class="lien danger" id="supprimer">${esc(tr(this._sur ? "supprimer_sur" : "supprimer"))}</button>`;
  }

  _reseau(b) {
    const vide = !Object.keys(b.choix).length && Object.keys(b.devine).length;
    return `<fieldset><legend>${esc(tr("reseau_titre"))}</legend><div class="aide">${esc(tr("reseau_aide"))}</div>
      ${vide ? `<button class="action" id="deviner">${esc(tr("reseau_deviner"))}</button>` : ""}
      <div class="ligne">${RESEAU.map((k) => `<label class="champ">${esc(tr("reseau_" + k))} <select id="reseau-${k}" data-reseau="${k}">${this._options(
        [["", tr("reseau_aucun")], ...b[k === "descendant" || k === "montant" ? "debit" : k].map((x) => [x.id, x.nom])], b.choix[k] || "")}</select></label>`).join("")}</div></fieldset>`;
  }

  _plan(d, v) {
    const pieces = d.pieces.filter((p) => !v.niveau || p.niveau === v.niveau);
    if (v.infos.includes("reseau")) pieces.push({ id: BOX, nom: tr("info_reseau") });
    if (!pieces.some((p) => p.id === this._piece)) this._piece = pieces.length ? pieces[0].id : "";
    const place = v.pieces[this._piece];
    const fichiers = GENRES.map((g) => g === "allume" && !v.images.eteint ? "" : `<div class="ligne"><label class="champ">${esc(tr("image_" + g))}
        <input type="file" id="image-${g}" data-image="${g}" accept="image/png,image/jpeg,image/webp"></label>
        ${v.images[g] ? `<button class="lien" data-retirer="${g}">${esc(tr("image_retirer"))}</button>` : ""}</div>`).join("");
    const epingles = pieces.filter((p) => v.pieces[p.id]).map((p) =>
      `<span class="epingle ${p.id === this._piece ? "choisie" : ""}" style="left:${v.pieces[p.id].x}%;top:${v.pieces[p.id].y}%" title="${esc(p.nom)}">${pieces.indexOf(p) + 1}</span>`).join("");
    const editeur = this._apercu ? `
      <label class="champ">${esc(tr("placer"))} <select id="piece">${this._options(pieces.map((p, i) =>
        [p.id, `${i + 1}. ${p.nom}${v.pieces[p.id] ? " ✓" : ""}`]), this._piece)}</select></label>
      <div class="aide">${esc(tr("placer_aide"))}</div>
      <div class="plan" id="plan" style="width:min(100%, calc(70vh * ${v.images.ratio}));aspect-ratio:${v.images.ratio}"><img src="${this._apercu}" alt="">${epingles}</div>
      ${place ? `<div class="ligne">
        <label class="champ">${esc(tr("placer_x"))} <input type="number" id="x" data-axe="x" min="0" max="100" step="0.5" value="${place.x}"></label>
        <label class="champ">${esc(tr("placer_y"))} <input type="number" id="y" data-axe="y" min="0" max="100" step="0.5" value="${place.y}"></label>
        <button class="lien" id="deplacer">${esc(tr("placer_retirer"))}</button></div>` : ""}` : "";
    return `<fieldset><legend>${esc(tr("image"))}</legend><div class="aide">${esc(tr("image_aide"))}</div>${fichiers}${editeur}</fieldset>`;
  }

  _placer(champs) {
    const v = this._vue;
    if (!this._piece) return;
    const pieces = Object.assign({}, v.pieces);
    if (champs) pieces[this._piece] = Object.assign({}, pieces[this._piece], champs);
    else delete pieces[this._piece];
    this._changer({ pieces });
  }

  async _importer(genre, fichier) {
    if (!fichier) return;
    if (fichier.size > POIDS_MAX) { this._statut = tr("erreur_image_lourde"); this._ko = true; this._rendre(); return; }
    const image = await new Promise((ok) => {
      const l = new FileReader();
      l.onload = () => ok(l.result);
      l.onerror = () => ok("");
      l.readAsDataURL(fichier);
    });
    if (!image) { this._statut = tr("erreur_image"); this._ko = true; this._rendre(); return; }
    this._envoyer({ action: "image", id: this._vue.id, genre, image });
  }

  _brancher() {
    const r = this.shadowRoot;
    const sur = (id, evenement, f) => { const e = r.getElementById(id); if (e) e.addEventListener(evenement, () => f(e)); };
    const tous = (sel, evenement, f) => r.querySelectorAll(sel).forEach((e) => e.addEventListener(evenement, () => f(e)));
    sur("vue", "change", async (e) => { this._choix = e.value; this._statut = ""; this._sur = false; await this._poser(this._d); this._rendre(); });
    sur("ajouter", "click", () => this._envoyer({ action: "vue", vue: {} }));
    sur("plus-tot", "click", () => this._envoyer({ action: "ordre", id: this._vue.id, sens: "avant" }));
    sur("plus-tard", "click", () => this._envoyer({ action: "ordre", id: this._vue.id, sens: "apres" }));
    sur("nom", "change", (e) => this._changer({ nom: e.value }));
    sur("niveau", "change", (e) => this._changer({ niveau: e.value }));
    sur("seul", "change", (e) => this._changer({ seul: e.checked }));
    sur("piloter", "change", (e) => this._changer({ piloter: e.checked }));
    sur("defile", "change", (e) => this._changer({ defile: e.value }));
    sur("deviner", "click", () => this._envoyer({ action: "reseau", reseau: this._d.reseau.devine }));
    tous("select[data-reseau]", "change", (e) =>
      this._envoyer({ action: "reseau", reseau: Object.assign({}, this._d.reseau.choix, { [e.dataset.reseau]: e.value }) }));
    sur("mode", "change", (e) => this._changer({ cameras_mode: e.value }));
    sur("piece", "change", (e) => { this._piece = e.value; this._rendre(); });
    sur("deplacer", "click", () => this._placer(null));
    sur("supprimer", "click", () => {
      if (this._sur) this._envoyer({ action: "supprimer", id: this._vue.id });
      else { this._sur = true; this._rendre(); }
    });
    tous("input[data-nombre]", "change", (e) => this._changer({ [e.dataset.nombre]: Number(e.value) }));
    tous("input[data-axe]", "change", (e) => this._placer({ [e.dataset.axe]: Math.max(0, Math.min(100, Number(e.value))) }));
    tous("input[data-coche]", "change", (e) => {
      const champ = e.dataset.coche;
      const choisis = [...r.querySelectorAll("input[data-coche]")].filter((x) => x.dataset.coche === champ && x.checked).map((x) => x.value);
      if (champ === "publics") this._envoyer({ action: "cameras_publics", publics: choisis });
      else this._changer({ [champ]: choisis });
    });
    tous("input[data-camera]", "change", (e) => {
      const cameras = Object.assign({}, this._vue.cameras);
      const c = this._d.cameras.find((x) => x.id === e.dataset.camera);
      // Le capteur le plus précis de la caméra est pris d'office (personne, sinon présence, sinon mouvement).
      if (e.checked) cameras[c.id] = c.detecteurs.length ? c.detecteurs[0].id : "";
      else delete cameras[c.id];
      this._changer({ cameras });
    });
    tous("select[data-detecteur]", "change", (e) =>
      this._changer({ cameras: Object.assign({}, this._vue.cameras, { [e.dataset.detecteur]: e.value }) }));
    tous("input[data-image]", "change", (e) => this._importer(e.dataset.image, e.files[0]));
    tous("button[data-retirer]", "click", (e) =>
      this._envoyer({ action: "image", id: this._vue.id, genre: e.dataset.retirer, image: null }));
    const plan = r.getElementById("plan");
    if (plan) plan.addEventListener("click", (ev) => {
      const b = plan.getBoundingClientRect();
      const en = (v, debut, taille) => Math.max(0, Math.min(100, Math.round(((v - debut) / taille) * 1000) / 10));
      this._placer({ x: en(ev.clientX, b.left, b.width), y: en(ev.clientY, b.top, b.height) });
    });
  }

  _style() {
    return `
      ha-card { padding: 16px; }
      .titre { font-size: 20px; font-weight: 600; margin-bottom: 6px; }
      .aide { color: var(--secondary-text-color); font-size: 13px; margin: 4px 0; } .aide a { color: var(--primary-color); }
      .ligne { display: flex; flex-wrap: wrap; gap: 8px 16px; align-items: center; }
      .champ { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 6px 0; min-width: 0; }
      .coches { display: flex; flex-wrap: wrap; gap: 4px 20px; }
      .coche { display: flex; gap: 8px; align-items: center; min-height: 44px; cursor: pointer; }
      .coche input { width: 20px; height: 20px; flex: none; accent-color: var(--primary-color); }
      .camera { display: flex; flex-wrap: wrap; gap: 4px 16px; align-items: center; justify-content: space-between; }
      .champ:has(select) { display: grid; gap: 4px; flex: 1 1 240px; } select { width: 100%; text-overflow: clip; }
      .camera select { flex: 1 1 240px; }
      select, input[type=text], input[type=number] { font: inherit; padding: 8px 10px; border-radius: 10px; border: 1px solid var(--divider-color); background: var(--card-background-color); color: var(--primary-text-color); min-height: 44px; max-width: 100%; box-sizing: border-box; }
      input[type=number] { width: 90px; } input[type=file] { max-width: 100%; }
      fieldset { border: 1px solid var(--divider-color); border-radius: 12px; margin: 10px 0 0; padding: 10px 12px; min-width: 0; }
      legend { font-weight: 600; padding: 0 4px; }
      .plan { position: relative; margin: 8px auto; cursor: crosshair; background: var(--secondary-background-color); border-radius: 10px; overflow: hidden; }
      .plan img { display: block; width: 100%; height: 100%; }
      .epingle { position: absolute; transform: translate(-50%, -50%); background: var(--card-background-color); color: var(--primary-text-color); border: 1px solid var(--divider-color); border-radius: 999px; min-width: 26px; height: 26px; box-sizing: border-box; display: grid; place-items: center; font-size: 13px; pointer-events: none; }
      .epingle.choisie { border: 2px solid var(--primary-color); font-weight: 600; }
      button { font: inherit; cursor: pointer; min-height: 44px; border-radius: 10px; }
      button.action { padding: 8px 14px; border: none; background: var(--primary-color); color: var(--text-primary-color, #fff); }
      button.action[disabled] { opacity: .5; cursor: default; }
      button.lien { border: none; background: none; color: var(--primary-color); padding: 8px; }
      button.lien[disabled] { opacity: .5; cursor: default; }
      button.danger { color: var(--error-color); margin-top: 8px; }
      .statut { min-height: 1.3em; margin-top: 8px; } .statut.ko { color: var(--error-color); }
      .vide { color: var(--secondary-text-color); padding: 8px 0; }`;
  }
}

if (!customElements.get("vision-plan-card")) customElements.define("vision-plan-card", VisionPlanCard);
window.customCards = window.customCards || [];
window.customCards.push({ type: "vision-plan-card", name: tr("carte_nom"), description: tr("carte_description") });

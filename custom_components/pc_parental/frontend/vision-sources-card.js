/*
 * Vision — carte « Agendas et tâches » (2.5.12.72, l'auteur, 21/12/2026 : « toujours laisser le choix à
 * l'administrateur entre solution intégrée et solution externe »).
 *
 * Réglage commun (administrateurs) : pour chaque service (agenda, tâches), source intégrée à Home Assistant ou
 * service externe (Google), et l'agenda ou la liste commune. Ce que chacun relie : chaque personne crée sa liste ou
 * son agenda intégré, ou relie son compte externe (connexion officielle de Home Assistant ouverte par Vision) ; un
 * administrateur le fait pour tous et rattache un compte déjà présent. Avec `personne:` (fiche d'une personne), la
 * carte ne montre que cette personne. API pc_parental/sources (sources.py).
 */
// ---- i18n:debut — les textes de cette carte, dans les six langues de Vision (fr source, en repli) ----
const TEXTES = /*i18n-json*/{
  "fr": {
    "carte_nom": "Vision — Agendas et tâches",
    "carte_description": "Source intégrée ou service externe pour l'agenda et les tâches ; chacun relie les siens.",
    "titre": "Agendas et tâches",
    "aide": "Les agendas s'affichent sur l'écran de veille, les tâches sur l'écran de blocage : les communs sur tous les appareils, ceux d'une personne sur ses appareils.",
    "reglage_titre": "Réglage commun",
    "reglage_aide": "Pour chaque service, choisis une solution intégrée à Home Assistant ou un service externe. Changer de choix ne supprime rien.",
    "service_agenda": "Agenda",
    "service_taches": "Tâches",
    "mode": "Source",
    "mode_integre": "Intégrée (Home Assistant)",
    "mode_externe": "Service externe",
    "fournisseur": "Service",
    "fournisseur_google": "Google",
    "commun_agenda": "Agenda commun",
    "commun_taches": "Liste commune",
    "commun_aucun": "Aucun",
    "identifiants_manquent": "Avant de relier un compte {fournisseur}, un administrateur ajoute les identifiants d'application de « {domaine} » dans Home Assistant.",
    "identifiants_lien": "Ouvrir les identifiants d'application",
    "personnes_titre": "Ce que chacun relie",
    "pour": "Pour",
    "rien": "Rien de relié.",
    "relier_integre_agenda": "Créer son agenda",
    "relier_integre_taches": "Créer sa liste",
    "relier_externe": "Relier un compte {fournisseur}",
    "delier": "Délier",
    "delier_nom": "Délier {nom}",
    "rattacher": "Rattacher un compte déjà présent",
    "rattacher_choisir": "Choisir…",
    "lien_ouvert": "La page de connexion s'est ouverte dans un nouvel onglet. Reviens ici une fois connecté.",
    "lien_ouvrir": "Ouvrir la page de connexion",
    "code_aide": "Ouvre la page ci-dessous et tape ce code :",
    "attente": "En attente de la connexion…",
    "fait": "C'est relié.",
    "enregistre": "Enregistré.",
    "echec": "La connexion n'a pas abouti. Si ce compte est déjà relié dans Home Assistant, un administrateur peut le rattacher.",
    "entites_agenda_one": "{n} agenda",
    "entites_agenda_other": "{n} agendas",
    "entites_taches_one": "{n} liste",
    "entites_taches_other": "{n} listes",
    "aucune_personne": "Ce compte n'est lié à aucune personne de Home Assistant.",
    "chargement": "Chargement…",
    "erreur_defaut": "Action impossible pour le moment : réessaie.",
    "erreur_connexion": "Connexion perdue avec Home Assistant : réessaie dans un instant.",
    "erreur_admin": "Réservé aux administrateurs de Home Assistant."
  },
  "en": {
    "carte_nom": "Vision — Calendars and tasks",
    "carte_description": "Built-in source or external service for calendars and tasks; everyone links their own.",
    "titre": "Calendars and tasks",
    "aide": "Calendars show on the screensaver, tasks on the lock screen: shared ones on every device, a person's own on their devices.",
    "reglage_titre": "Shared setting",
    "reglage_aide": "For each service, choose a solution built into Home Assistant or an external service. Changing your choice deletes nothing.",
    "service_agenda": "Calendar",
    "service_taches": "Tasks",
    "mode": "Source",
    "mode_integre": "Built-in (Home Assistant)",
    "mode_externe": "External service",
    "fournisseur": "Service",
    "fournisseur_google": "Google",
    "commun_agenda": "Shared calendar",
    "commun_taches": "Shared list",
    "commun_aucun": "None",
    "identifiants_manquent": "Before linking a {fournisseur} account, an administrator adds the application credentials for “{domaine}” in Home Assistant.",
    "identifiants_lien": "Open application credentials",
    "personnes_titre": "What each person links",
    "pour": "For",
    "rien": "Nothing linked.",
    "relier_integre_agenda": "Create a calendar",
    "relier_integre_taches": "Create a list",
    "relier_externe": "Link a {fournisseur} account",
    "delier": "Unlink",
    "delier_nom": "Unlink {nom}",
    "rattacher": "Attach an account already in Home Assistant",
    "rattacher_choisir": "Choose…",
    "lien_ouvert": "The sign-in page opened in a new tab. Come back here once you're signed in.",
    "lien_ouvrir": "Open the sign-in page",
    "code_aide": "Open the page below and enter this code:",
    "attente": "Waiting for the sign-in…",
    "fait": "Linked.",
    "enregistre": "Saved.",
    "echec": "The sign-in didn't complete. If this account is already linked in Home Assistant, an administrator can attach it.",
    "entites_agenda_one": "{n} calendar",
    "entites_agenda_other": "{n} calendars",
    "entites_taches_one": "{n} list",
    "entites_taches_other": "{n} lists",
    "aucune_personne": "This account isn't linked to any person in Home Assistant.",
    "chargement": "Loading…",
    "erreur_defaut": "Not possible right now: try again.",
    "erreur_connexion": "Connection to Home Assistant lost: try again in a moment.",
    "erreur_admin": "Only for Home Assistant administrators."
  },
  "de": {
    "carte_nom": "Vision — Kalender und Aufgaben",
    "carte_description": "Integrierte Quelle oder externer Dienst für Kalender und Aufgaben; jeder verknüpft seine eigenen.",
    "titre": "Kalender und Aufgaben",
    "aide": "Kalender erscheinen auf dem Bildschirmschoner, Aufgaben auf dem Sperrbildschirm: gemeinsame auf allen Geräten, persönliche auf den Geräten der Person.",
    "reglage_titre": "Gemeinsame Einstellung",
    "reglage_aide": "Wähle für jeden Dienst eine in Home Assistant integrierte Lösung oder einen externen Dienst. Ein Wechsel löscht nichts.",
    "service_agenda": "Kalender",
    "service_taches": "Aufgaben",
    "mode": "Quelle",
    "mode_integre": "Integriert (Home Assistant)",
    "mode_externe": "Externer Dienst",
    "fournisseur": "Dienst",
    "fournisseur_google": "Google",
    "commun_agenda": "Gemeinsamer Kalender",
    "commun_taches": "Gemeinsame Liste",
    "commun_aucun": "Keiner",
    "identifiants_manquent": "Bevor ein {fournisseur}-Konto verknüpft wird, fügt ein Administrator in Home Assistant die Anwendungsanmeldedaten für „{domaine}“ hinzu.",
    "identifiants_lien": "Anwendungsanmeldedaten öffnen",
    "personnes_titre": "Was jede Person verknüpft",
    "pour": "Für",
    "rien": "Nichts verknüpft.",
    "relier_integre_agenda": "Kalender erstellen",
    "relier_integre_taches": "Liste erstellen",
    "relier_externe": "{fournisseur}-Konto verknüpfen",
    "delier": "Trennen",
    "delier_nom": "{nom} trennen",
    "rattacher": "Ein vorhandenes Konto zuordnen",
    "rattacher_choisir": "Auswählen…",
    "lien_ouvert": "Die Anmeldeseite wurde in einem neuen Tab geöffnet. Komm nach der Anmeldung hierher zurück.",
    "lien_ouvrir": "Anmeldeseite öffnen",
    "code_aide": "Öffne die Seite unten und gib diesen Code ein:",
    "attente": "Warte auf die Anmeldung…",
    "fait": "Verknüpft.",
    "enregistre": "Gespeichert.",
    "echec": "Die Anmeldung wurde nicht abgeschlossen. Ist dieses Konto schon in Home Assistant verknüpft, kann ein Administrator es zuordnen.",
    "entites_agenda_one": "{n} Kalender",
    "entites_agenda_other": "{n} Kalender",
    "entites_taches_one": "{n} Liste",
    "entites_taches_other": "{n} Listen",
    "aucune_personne": "Dieses Konto ist mit keiner Person in Home Assistant verknüpft.",
    "chargement": "Wird geladen…",
    "erreur_defaut": "Gerade nicht möglich: versuche es erneut.",
    "erreur_connexion": "Verbindung zu Home Assistant verloren: versuche es gleich noch einmal.",
    "erreur_admin": "Nur für Home Assistant-Administratoren."
  },
  "es": {
    "carte_nom": "Vision — Calendarios y tareas",
    "carte_description": "Fuente integrada o servicio externo para calendarios y tareas; cada uno vincula los suyos.",
    "titre": "Calendarios y tareas",
    "aide": "Los calendarios aparecen en el salvapantallas y las tareas en la pantalla de bloqueo: los comunes en todos los dispositivos, los de una persona en sus dispositivos.",
    "reglage_titre": "Ajuste común",
    "reglage_aide": "Para cada servicio, elige una solución integrada en Home Assistant o un servicio externo. Cambiar de opción no borra nada.",
    "service_agenda": "Calendario",
    "service_taches": "Tareas",
    "mode": "Fuente",
    "mode_integre": "Integrada (Home Assistant)",
    "mode_externe": "Servicio externo",
    "fournisseur": "Servicio",
    "fournisseur_google": "Google",
    "commun_agenda": "Calendario común",
    "commun_taches": "Lista común",
    "commun_aucun": "Ninguno",
    "identifiants_manquent": "Antes de vincular una cuenta de {fournisseur}, un administrador añade las credenciales de aplicación de «{domaine}» en Home Assistant.",
    "identifiants_lien": "Abrir las credenciales de aplicación",
    "personnes_titre": "Lo que vincula cada persona",
    "pour": "Para",
    "rien": "Nada vinculado.",
    "relier_integre_agenda": "Crear un calendario",
    "relier_integre_taches": "Crear una lista",
    "relier_externe": "Vincular una cuenta de {fournisseur}",
    "delier": "Desvincular",
    "delier_nom": "Desvincular {nom}",
    "rattacher": "Asignar una cuenta ya presente",
    "rattacher_choisir": "Elegir…",
    "lien_ouvert": "La página de inicio de sesión se abrió en una pestaña nueva. Vuelve aquí cuando hayas iniciado sesión.",
    "lien_ouvrir": "Abrir la página de inicio de sesión",
    "code_aide": "Abre la página de abajo e introduce este código:",
    "attente": "Esperando el inicio de sesión…",
    "fait": "Vinculado.",
    "enregistre": "Guardado.",
    "echec": "El inicio de sesión no se completó. Si esta cuenta ya está vinculada en Home Assistant, un administrador puede asignarla.",
    "entites_agenda_one": "{n} calendario",
    "entites_agenda_other": "{n} calendarios",
    "entites_taches_one": "{n} lista",
    "entites_taches_other": "{n} listas",
    "aucune_personne": "Esta cuenta no está vinculada a ninguna persona de Home Assistant.",
    "chargement": "Cargando…",
    "erreur_defaut": "No es posible ahora: inténtalo de nuevo.",
    "erreur_connexion": "Conexión perdida con Home Assistant: inténtalo de nuevo en un momento.",
    "erreur_admin": "Solo para administradores de Home Assistant."
  },
  "it": {
    "carte_nom": "Vision — Calendari e attività",
    "carte_description": "Fonte integrata o servizio esterno per calendari e attività; ognuno collega i propri.",
    "titre": "Calendari e attività",
    "aide": "I calendari appaiono sul salvaschermo, le attività sulla schermata di blocco: quelli comuni su tutti i dispositivi, quelli di una persona sui suoi dispositivi.",
    "reglage_titre": "Impostazione comune",
    "reglage_aide": "Per ogni servizio, scegli una soluzione integrata in Home Assistant o un servizio esterno. Cambiare scelta non cancella nulla.",
    "service_agenda": "Calendario",
    "service_taches": "Attività",
    "mode": "Fonte",
    "mode_integre": "Integrata (Home Assistant)",
    "mode_externe": "Servizio esterno",
    "fournisseur": "Servizio",
    "fournisseur_google": "Google",
    "commun_agenda": "Calendario comune",
    "commun_taches": "Lista comune",
    "commun_aucun": "Nessuno",
    "identifiants_manquent": "Prima di collegare un account {fournisseur}, un amministratore aggiunge le credenziali dell'applicazione per «{domaine}» in Home Assistant.",
    "identifiants_lien": "Apri le credenziali dell'applicazione",
    "personnes_titre": "Cosa collega ogni persona",
    "pour": "Per",
    "rien": "Nulla di collegato.",
    "relier_integre_agenda": "Crea un calendario",
    "relier_integre_taches": "Crea una lista",
    "relier_externe": "Collega un account {fournisseur}",
    "delier": "Scollega",
    "delier_nom": "Scollega {nom}",
    "rattacher": "Assegna un account già presente",
    "rattacher_choisir": "Scegli…",
    "lien_ouvert": "La pagina di accesso si è aperta in una nuova scheda. Torna qui dopo aver effettuato l'accesso.",
    "lien_ouvrir": "Apri la pagina di accesso",
    "code_aide": "Apri la pagina qui sotto e inserisci questo codice:",
    "attente": "In attesa dell'accesso…",
    "fait": "Collegato.",
    "enregistre": "Salvato.",
    "echec": "L'accesso non è andato a buon fine. Se questo account è già collegato in Home Assistant, un amministratore può assegnarlo.",
    "entites_agenda_one": "{n} calendario",
    "entites_agenda_other": "{n} calendari",
    "entites_taches_one": "{n} lista",
    "entites_taches_other": "{n} liste",
    "aucune_personne": "Questo account non è collegato a nessuna persona di Home Assistant.",
    "chargement": "Caricamento…",
    "erreur_defaut": "Non è possibile ora: riprova.",
    "erreur_connexion": "Connessione con Home Assistant persa: riprova tra un attimo.",
    "erreur_admin": "Solo per gli amministratori di Home Assistant."
  },
  "nl": {
    "carte_nom": "Vision — Agenda's en taken",
    "carte_description": "Ingebouwde bron of externe dienst voor agenda's en taken; iedereen koppelt zijn eigen.",
    "titre": "Agenda's en taken",
    "aide": "Agenda's verschijnen op de schermbeveiliging, taken op het vergrendelscherm: gedeelde op alle apparaten, persoonlijke op de apparaten van die persoon.",
    "reglage_titre": "Gedeelde instelling",
    "reglage_aide": "Kies per dienst een oplossing die in Home Assistant is ingebouwd of een externe dienst. Wisselen verwijdert niets.",
    "service_agenda": "Agenda",
    "service_taches": "Taken",
    "mode": "Bron",
    "mode_integre": "Ingebouwd (Home Assistant)",
    "mode_externe": "Externe dienst",
    "fournisseur": "Dienst",
    "fournisseur_google": "Google",
    "commun_agenda": "Gedeelde agenda",
    "commun_taches": "Gedeelde lijst",
    "commun_aucun": "Geen",
    "identifiants_manquent": "Voordat een {fournisseur}-account wordt gekoppeld, voegt een beheerder de applicatiereferenties voor ‘{domaine}’ toe in Home Assistant.",
    "identifiants_lien": "Applicatiereferenties openen",
    "personnes_titre": "Wat iedereen koppelt",
    "pour": "Voor",
    "rien": "Niets gekoppeld.",
    "relier_integre_agenda": "Agenda maken",
    "relier_integre_taches": "Lijst maken",
    "relier_externe": "{fournisseur}-account koppelen",
    "delier": "Ontkoppelen",
    "delier_nom": "{nom} ontkoppelen",
    "rattacher": "Een bestaand account toewijzen",
    "rattacher_choisir": "Kiezen…",
    "lien_ouvert": "De aanmeldpagina is in een nieuw tabblad geopend. Kom hier terug zodra je bent aangemeld.",
    "lien_ouvrir": "Aanmeldpagina openen",
    "code_aide": "Open de pagina hieronder en voer deze code in:",
    "attente": "Wachten op de aanmelding…",
    "fait": "Gekoppeld.",
    "enregistre": "Opgeslagen.",
    "echec": "De aanmelding is niet gelukt. Is dit account al gekoppeld in Home Assistant, dan kan een beheerder het toewijzen.",
    "entites_agenda_one": "{n} agenda",
    "entites_agenda_other": "{n} agenda's",
    "entites_taches_one": "{n} lijst",
    "entites_taches_other": "{n} lijsten",
    "aucune_personne": "Dit account is aan geen enkele persoon in Home Assistant gekoppeld.",
    "chargement": "Laden…",
    "erreur_defaut": "Nu niet mogelijk: probeer het opnieuw.",
    "erreur_connexion": "Verbinding met Home Assistant verbroken: probeer het zo opnieuw.",
    "erreur_admin": "Alleen voor Home Assistant-beheerders."
  }
}
/*i18n-json:fin*/;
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
const API = "pc_parental/sources";
const SERVICES = ["agenda", "taches"];
const ATTENTE_MS = 3000;
const ATTENTE_MAX = 200;  // 10 min
const esc = (t) =>
  String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const messageErreur = (e) => {
  const b = e && e.body;
  if (b && b.retour) return String(b.retour);
  if (e && (e.status_code === 403 || (b && b.error === "admin"))) return tr("erreur_admin");
  if (e && e.error === "connection lost") return tr("erreur_connexion");  // i18n-ignorer : code d'erreur du websocket de Home Assistant (comparé, jamais affiché)
  return tr("erreur_defaut");
};

class VisionSourcesCard extends HTMLElement {
  setConfig(config) { this._config = config || {}; }
  getCardSize() { return 6; }

  set hass(h) {
    const premier = !this._hass;
    this._hass = h;
    const langue = suivreLangue(h);
    if (premier) { this.attachShadow({ mode: "open" }); this._langue = langue; this._charger(); }
    else if (langue !== this._langue) { this._langue = langue; this._rendre(); }
  }

  disconnectedCallback() { clearTimeout(this._minuterie); }

  _poser(d) {
    this._d = d;
    const ps = (d.personnes || []).map((p) => p.personne);
    const fixe = this._config.personne;
    if (fixe && ps.includes(fixe)) this._personne = fixe;
    else if (!ps.includes(this._personne)) this._personne = ps.includes(d.moi) ? d.moi : ps[0];
  }

  async _charger() {
    try { this._poser(await this._hass.callApi("GET", API)); this._erreur = ""; }
    catch (e) { this._erreur = messageErreur(e); }
    this._rendre();
  }

  async _envoyer(corps, apres) {
    this._statut = ""; this._ko = false;
    try {
      const r = await this._hass.callApi("POST", API, corps);
      if (r && r.services) { this._poser(r); this._statut = tr(apres || "enregistre"); }
      return r;
    } catch (e) { this._statut = messageErreur(e); this._ko = true; return null; }
    finally { this._rendre(); }
  }

  async _lier(service) {
    clearTimeout(this._minuterie);
    this._connexion = null;
    const r = await this._envoyer({ action: "lier", service, personne: this._personne });
    if (!r) return;
    if (r.etat === "fait") { this._statut = tr("fait"); await this._charger(); return; }
    if (r.etat === "identifiants") { this._statut = tr("identifiants_manquent", { fournisseur: tr("fournisseur_google"), domaine: r.domaine || "" }); this._ko = true; this._rendre(); return; }
    if (r.etat === "lien" || r.etat === "code") {
      let ouvert = false;
      if (r.etat === "lien") { try { ouvert = !!window.open(r.url, "_blank", "noopener"); } catch (e) { ouvert = false; } }
      this._connexion = { service, url: r.url, code: r.code || "", flux: r.flux, ouvert, tours: 0 };
      this._rendre();
      this._suivre();
      return;
    }
    this._statut = tr("echec"); this._ko = true; this._rendre();
  }

  _suivre() {
    const c = this._connexion;
    if (!c) return;
    this._minuterie = setTimeout(async () => {
      if (this._connexion !== c) return;
      c.tours += 1;
      let r = null;
      try { r = await this._hass.callApi("POST", API, { action: "suivre", flux: c.flux }); } catch (e) { r = null; }
      if (this._connexion !== c) return;
      if (r && r.etat === "fait") { this._connexion = null; this._statut = tr("fait"); this._ko = false; await this._charger(); return; }
      if ((r && r.etat !== "en_cours") || c.tours >= ATTENTE_MAX) {
        this._connexion = null; this._statut = tr("echec"); this._ko = true; this._rendre(); return;
      }
      this._suivre();
    }, ATTENTE_MS);
  }

  _rendre() {
    if (!this.shadowRoot) return;
    const d = this._d;
    let corps;
    if (this._erreur) corps = `<div class="vide" role="alert">${esc(this._erreur)}</div>`;
    else if (!d) corps = `<div class="vide">${esc(tr("chargement"))}</div>`;
    else corps = this._contenu(d);
    this.shadowRoot.innerHTML = `<style>${this._style()}</style><ha-card><div class="titre">${esc(tr("titre"))}</div>${corps}</ha-card>`;
    this._brancher();
  }

  _reglage(d) {
    const blocs = SERVICES.map((s) => {
      const v = d.services[s];
      const modes = d.modes.map((m) => `<option value="${esc(m)}" ${v.mode === m ? "selected" : ""}>${esc(tr("mode_" + m))}</option>`).join("");
      const fournisseurs = v.mode === "externe"
        ? `<label class="champ">${esc(tr("fournisseur"))} <select data-regler="fournisseur" data-service="${s}">${v.fournisseurs.map((f) =>
          `<option value="${esc(f)}" ${v.fournisseur === f ? "selected" : ""}>${esc(tr("fournisseur_" + f))}</option>`).join("")}</select></label>`
        : "";
      const communs = `<option value="" ${v.maison ? "" : "selected"}>${esc(tr("commun_aucun"))}</option>` + (v.choix_maison || []).map((c) =>
        `<option value="${esc(c.entite)}" ${v.maison === c.entite ? "selected" : ""}>${esc(c.nom)}</option>`).join("");
      return `<fieldset><legend>${esc(tr("service_" + s))}</legend>
        <div class="ligne"><label class="champ">${esc(tr("mode"))} <select data-regler="mode" data-service="${s}">${modes}</select></label>${fournisseurs}</div>
        <label class="champ">${esc(tr("commun_" + s))} <select data-regler="maison" data-service="${s}">${communs}</select></label>
        ${this._identifiants(v)}</fieldset>`;
    }).join("");
    return `<div class="sous-titre">${esc(tr("reglage_titre"))}</div><div class="aide">${esc(tr("reglage_aide"))}</div>${blocs}`;
  }

  _identifiants(v) {
    if (v.identifiants) return "";
    return `<div class="note">${esc(tr("identifiants_manquent", { fournisseur: tr("fournisseur_" + v.fournisseur), domaine: v.domaine }))}
      ${this._d.admin ? `<a href="/config/application_credentials" target="_top">${esc(tr("identifiants_lien"))}</a>` : ""}</div>`;
  }

  _personneBloc(d) {
    const p = this._personne;
    const choix = !this._config.personne && d.personnes.length > 1
      ? `<label class="champ">${esc(tr("pour"))} <select id="personne">${d.personnes.map((x) =>
        `<option value="${esc(x.personne)}" ${x.personne === p ? "selected" : ""}>${esc(x.nom)}</option>`).join("")}</select></label>`
      : "";
    const services = SERVICES.map((s) => {
      const v = d.services[s];
      const liees = (v.personnes[p] || []).map((e) => `<li><span>${esc(e.nom)} <span class="sous">· ${esc(trn("entites_" + s, e.entites.length))}</span></span>
        <button class="lien" data-delier="${esc(e.entree)}" data-service="${s}" aria-label="${esc(tr("delier_nom", { nom: e.nom }))}">${esc(tr("delier"))}</button></li>`).join("");
      const relier = v.mode === "externe" ? tr("relier_externe", { fournisseur: tr("fournisseur_" + v.fournisseur) }) : tr("relier_integre_" + s);
      const dispo = d.admin && (v.disponibles || []).length
        ? `<label class="champ">${esc(tr("rattacher"))} <select data-rattacher="${s}"><option value="">${esc(tr("rattacher_choisir"))}</option>${v.disponibles.map((x) =>
          `<option value="${esc(x.entree)}">${esc(x.nom)}</option>`).join("")}</select></label>`
        : "";
      const c = this._connexion && this._connexion.service === s ? this._connexion : null;
      const attente = c ? `<div class="connexion" role="status">
          ${c.code ? `<div>${esc(tr("code_aide"))}</div><div class="code">${esc(c.code)}</div>` : (c.ouvert ? `<div>${esc(tr("lien_ouvert"))}</div>` : "")}
          <a href="${esc(c.url)}" target="_blank" rel="noopener">${esc(tr("lien_ouvrir"))}</a>
          <div class="sous">${esc(tr("attente"))}</div></div>` : "";
      return `<fieldset><legend>${esc(tr("service_" + s))}</legend>
        ${liees ? `<ul class="liees">${liees}</ul>` : `<div class="sous">${esc(tr("rien"))}</div>`}
        <div class="ligne"><button class="action" data-lier="${s}" ${v.identifiants ? "" : "disabled"}>${esc(relier)}</button>${dispo}</div>
        ${v.identifiants ? "" : this._identifiants(v)}${attente}</fieldset>`;
    }).join("");
    return `${this._config.personne ? "" : `<div class="sous-titre">${esc(tr("personnes_titre"))}</div>`}${choix}${services}`;
  }

  _contenu(d) {
    const parties = [];
    if (!this._config.personne) parties.push(`<div class="aide">${esc(tr("aide"))}</div>`);
    if (d.admin && !this._config.personne) parties.push(this._reglage(d));
    if ((d.personnes || []).length) parties.push(this._personneBloc(d));
    else parties.push(`<div class="vide">${esc(tr("aucune_personne"))}</div>`);
    parties.push(`<div class="statut ${this._ko ? "ko" : ""}" role="status">${esc(this._statut || "")}</div>`);
    return parties.join("");
  }

  _brancher() {
    const r = this.shadowRoot;
    const sel = r.getElementById("personne");
    if (sel) sel.addEventListener("change", () => { this._personne = sel.value; this._statut = ""; this._connexion = null; this._rendre(); });
    r.querySelectorAll("select[data-regler]").forEach((x) => x.addEventListener("change", () =>
      this._envoyer({ action: "regler", service: x.dataset.service, [x.dataset.regler]: x.value })));
    r.querySelectorAll("button[data-lier]").forEach((b) => b.addEventListener("click", () => this._lier(b.dataset.lier)));
    r.querySelectorAll("button[data-delier]").forEach((b) => b.addEventListener("click", () =>
      this._envoyer({ action: "delier", service: b.dataset.service, entree: b.dataset.delier, personne: this._personne })));
    r.querySelectorAll("select[data-rattacher]").forEach((x) => x.addEventListener("change", () => {
      if (x.value) this._envoyer({ action: "rattacher", service: x.dataset.rattacher, entree: x.value, personne: this._personne }, "fait");
    }));
  }

  _style() {
    return `
      ha-card { padding: 16px; }
      .titre { font-size: 20px; font-weight: 600; margin-bottom: 6px; }
      .sous-titre { font-weight: 600; margin: 14px 0 4px; }
      .aide, .sous, .note { color: var(--secondary-text-color); font-size: 13px; }
      .aide { margin-bottom: 6px; }
      .ligne { display: flex; flex-wrap: wrap; gap: 8px 16px; align-items: center; }
      .champ { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 6px 0; }
      select { font: inherit; padding: 8px 10px; border-radius: 10px; border: 1px solid var(--divider-color); background: var(--card-background-color); color: var(--primary-text-color); min-height: 44px; max-width: 100%; }
      fieldset { border: 1px solid var(--divider-color); border-radius: 12px; margin: 10px 0 0; padding: 10px 12px; min-width: 0; }
      legend { font-weight: 600; padding: 0 4px; }
      .liees { list-style: none; margin: 4px 0 8px; padding: 0; }
      .liees li { display: flex; justify-content: space-between; align-items: center; gap: 8px; min-height: 40px; border-bottom: 1px solid var(--divider-color); }
      button { font: inherit; cursor: pointer; min-height: 44px; border-radius: 10px; }
      button.action { padding: 8px 14px; border: none; background: var(--primary-color); color: var(--text-primary-color, #fff); }
      button.action[disabled] { opacity: .5; cursor: default; }
      button.lien { border: none; background: none; color: var(--primary-color); padding: 8px; }
      .note { margin-top: 6px; } .note a, .connexion a { color: var(--primary-color); }
      .connexion { margin-top: 10px; padding: 10px 12px; border-radius: 10px; background: var(--secondary-background-color); display: grid; gap: 6px; }
      .code { font-size: 24px; font-weight: 700; letter-spacing: .12em; font-family: monospace; }
      .statut { min-height: 1.3em; margin-top: 8px; } .statut.ko { color: var(--error-color); }
      .vide { color: var(--secondary-text-color); padding: 8px 0; }`;
  }
}

if (!customElements.get("vision-sources-card")) customElements.define("vision-sources-card", VisionSourcesCard);
window.customCards = window.customCards || [];
window.customCards.push({ type: "vision-sources-card", name: tr("carte_nom"), description: tr("carte_description") });

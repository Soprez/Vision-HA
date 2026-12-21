/*
 * Vision — carte « Questions bonus » (2.5.12.43) : gagner du temps en répondant juste.
 *
 * Par personne : niveau d'études, mode (tout de suite / rouvrir en avance), bonnes réponses à donner, minutes gagnées,
 * plafond du jour, tables de multiplication. Banque : questions saisies par niveau ou par personne, mises de côté,
 * import et export CSV. API pc_parental/questions/admin (questions_http.py), réservée aux administrateurs.
 */
// ---- i18n:debut — les textes de cette carte, dans les six langues de Vision (fr source, en repli) ----
const TEXTES = /*i18n-json*/{
  "fr": {
    "carte_nom": "Vision — Questions bonus",
    "carte_description": "Gagner du temps en répondant juste : réglages par personne et banque de questions.",
    "titre": "Questions bonus",
    "aide": "Une série de bonnes réponses donne du temps en plus. Home Assistant tire les questions et corrige : l'appareil ne voit jamais la réponse.",
    "section_personne": "Par personne",
    "pour": "Pour",
    "aucune_personne": "Aucune personne n'a d'appareil dans Vision.",
    "niveau": "Niveau d'études",
    "mode": "Comment le temps est donné",
    "mode_immediat": "Tout de suite, à toute heure",
    "mode_avance": "Rouvrir en avance, juste avant la fin d'une coupure",
    "objectif": "Bonnes réponses pour gagner",
    "minutes": "Minutes gagnées",
    "max": "Au plus par jour (minutes)",
    "tables": "Tables de multiplication du niveau",
    "enregistrer": "Enregistrer",
    "retirer_reglage": "Couper les questions",
    "inactif": "Questions bonus coupées pour cette personne.",
    "jour": "Aujourd'hui : {minutes} min gagnées, {series} séries ({gagnees} réussies).",
    "section_banque": "Banque de questions",
    "banque_aide": "Vos questions, en plus des tables. Une question va à un ou plusieurs niveaux, ou à des personnes précises.",
    "filtre": "Afficher",
    "filtre_tous": "Toutes",
    "banque_vide": "Aucune question saisie.",
    "question": "Question",
    "reponses": "Réponses acceptées (séparées par |)",
    "niveaux": "Niveaux",
    "personnes": "Personnes",
    "ajouter": "Ajouter la question",
    "modifier": "Modifier",
    "enregistrer_question": "Enregistrer la question",
    "annuler": "Annuler",
    "retirer": "Retirer",
    "activer": "Activer",
    "desactiver": "Mettre de côté",
    "mise_de_cote": "mise de côté",
    "section_csv": "Importer, exporter",
    "csv_aide": "Format CSV, une question par ligne : niveaux;personnes;question;reponses (listes séparées par |). Ex. : cm2;;Capitale de l'Italie ?;Rome",
    "csv_champ": "Lignes à importer",
    "remplacer": "Remplacer toute la banque",
    "importer": "Importer",
    "exporter": "Exporter (fichier CSV)",
    "importe": "{n} questions ajoutées.",
    "refusees": "Lignes refusées : {lignes}.",
    "fait": "Enregistré.",
    "module_coupe": "Le module « Temps gagné » est coupé : les questions bonus ne servent pas.",
    "chargement": "Chargement…",
    "erreur_defaut": "Le geste n'a pas pu être enregistré : réessaie.",
    "erreur_connexion": "Connexion perdue avec Home Assistant : réessaie dans un instant.",
    "erreur_admin": "Réservé aux administrateurs de Home Assistant.",
    "niv_cp": "CP",
    "niv_ce1": "CE1",
    "niv_ce2": "CE2",
    "niv_cm1": "CM1",
    "niv_cm2": "CM2",
    "niv_6e": "6e",
    "niv_5e": "5e",
    "niv_4e": "4e",
    "niv_3e": "3e",
    "niv_2nde": "Seconde",
    "niv_1re": "Première",
    "niv_term": "Terminale",
    "niv_superieur": "Études supérieures"
  },
  "en": {
    "carte_nom": "Vision — Bonus questions",
    "carte_description": "Earn time by answering correctly: settings per person and question bank.",
    "titre": "Bonus questions",
    "aide": "A round of correct answers gives extra time. Home Assistant picks the questions and checks them: the device never sees the answer.",
    "section_personne": "Per person",
    "pour": "For",
    "aucune_personne": "No person has a device in Vision.",
    "niveau": "Level of study",
    "mode": "How the time is given",
    "mode_immediat": "Right away, at any time",
    "mode_avance": "Reopen early, just before a block ends",
    "objectif": "Correct answers to win",
    "minutes": "Minutes earned",
    "max": "At most per day (minutes)",
    "tables": "Multiplication tables for the level",
    "enregistrer": "Save",
    "retirer_reglage": "Turn questions off",
    "inactif": "Bonus questions off for this person.",
    "jour": "Today: {minutes} min earned, {series} rounds ({gagnees} won).",
    "section_banque": "Question bank",
    "banque_aide": "Your questions, on top of the tables. A question goes to one or more levels, or to specific people.",
    "filtre": "Show",
    "filtre_tous": "All",
    "banque_vide": "No question entered.",
    "question": "Question",
    "reponses": "Accepted answers (separated by |)",
    "niveaux": "Levels",
    "personnes": "People",
    "ajouter": "Add the question",
    "modifier": "Edit",
    "enregistrer_question": "Save the question",
    "annuler": "Cancel",
    "retirer": "Remove",
    "activer": "Turn on",
    "desactiver": "Set aside",
    "mise_de_cote": "set aside",
    "section_csv": "Import, export",
    "csv_aide": "CSV format, one question per line: niveaux;personnes;question;reponses (lists separated by |). E.g.: cm2;;Capital of Italy?;Rome",
    "csv_champ": "Lines to import",
    "remplacer": "Replace the whole bank",
    "importer": "Import",
    "exporter": "Export (CSV file)",
    "importe": "{n} questions added.",
    "refusees": "Lines refused: {lignes}.",
    "fait": "Saved.",
    "module_coupe": "The “Earned time” module is off: bonus questions aren't used.",
    "chargement": "Loading…",
    "erreur_defaut": "The action couldn't be saved: try again.",
    "erreur_connexion": "Connection to Home Assistant lost: try again in a moment.",
    "erreur_admin": "Reserved for Home Assistant administrators.",
    "niv_cp": "Grade 1",
    "niv_ce1": "Grade 2",
    "niv_ce2": "Grade 3",
    "niv_cm1": "Grade 4",
    "niv_cm2": "Grade 5",
    "niv_6e": "Grade 6",
    "niv_5e": "Grade 7",
    "niv_4e": "Grade 8",
    "niv_3e": "Grade 9",
    "niv_2nde": "Grade 10",
    "niv_1re": "Grade 11",
    "niv_term": "Grade 12",
    "niv_superieur": "Higher education"
  },
  "de": {
    "carte_nom": "Vision — Bonusfragen",
    "carte_description": "Zeit gewinnen durch richtige Antworten: Einstellungen pro Person und Fragensammlung.",
    "titre": "Bonusfragen",
    "aide": "Eine Runde richtiger Antworten gibt mehr Zeit. Home Assistant wählt die Fragen und prüft sie: Das Gerät sieht die Antwort nie.",
    "section_personne": "Pro Person",
    "pour": "Für",
    "aucune_personne": "Keine Person hat ein Gerät in Vision.",
    "niveau": "Schulstufe",
    "mode": "Wie die Zeit gegeben wird",
    "mode_immediat": "Sofort, zu jeder Zeit",
    "mode_avance": "Früher öffnen, kurz vor dem Ende einer Sperre",
    "objectif": "Richtige Antworten zum Gewinnen",
    "minutes": "Gewonnene Minuten",
    "max": "Höchstens pro Tag (Minuten)",
    "tables": "Einmaleins der Stufe",
    "enregistrer": "Speichern",
    "retirer_reglage": "Fragen ausschalten",
    "inactif": "Bonusfragen für diese Person aus.",
    "jour": "Heute: {minutes} Min. gewonnen, {series} Runden ({gagnees} gewonnen).",
    "section_banque": "Fragensammlung",
    "banque_aide": "Ihre Fragen, zusätzlich zum Einmaleins. Eine Frage gilt für eine oder mehrere Stufen oder für bestimmte Personen.",
    "filtre": "Anzeigen",
    "filtre_tous": "Alle",
    "banque_vide": "Keine Frage eingegeben.",
    "question": "Frage",
    "reponses": "Akzeptierte Antworten (getrennt durch |)",
    "niveaux": "Stufen",
    "personnes": "Personen",
    "ajouter": "Frage hinzufügen",
    "modifier": "Bearbeiten",
    "enregistrer_question": "Frage speichern",
    "annuler": "Abbrechen",
    "retirer": "Entfernen",
    "activer": "Aktivieren",
    "desactiver": "Zurückstellen",
    "mise_de_cote": "zurückgestellt",
    "section_csv": "Importieren, exportieren",
    "csv_aide": "CSV-Format, eine Frage pro Zeile: niveaux;personnes;question;reponses (Listen getrennt durch |). Z. B.: cm2;;Hauptstadt Italiens?;Rom",
    "csv_champ": "Zu importierende Zeilen",
    "remplacer": "Gesamte Sammlung ersetzen",
    "importer": "Importieren",
    "exporter": "Exportieren (CSV-Datei)",
    "importe": "{n} Fragen hinzugefügt.",
    "refusees": "Abgelehnte Zeilen: {lignes}.",
    "fait": "Gespeichert.",
    "module_coupe": "Das Modul „Verdiente Zeit“ ist aus: Bonusfragen werden nicht genutzt.",
    "chargement": "Wird geladen…",
    "erreur_defaut": "Die Aktion konnte nicht gespeichert werden: versuche es erneut.",
    "erreur_connexion": "Verbindung zu Home Assistant verloren: versuche es gleich noch einmal.",
    "erreur_admin": "Nur für Administratoren von Home Assistant.",
    "niv_cp": "Klasse 1",
    "niv_ce1": "Klasse 2",
    "niv_ce2": "Klasse 3",
    "niv_cm1": "Klasse 4",
    "niv_cm2": "Klasse 5",
    "niv_6e": "Klasse 6",
    "niv_5e": "Klasse 7",
    "niv_4e": "Klasse 8",
    "niv_3e": "Klasse 9",
    "niv_2nde": "Klasse 10",
    "niv_1re": "Klasse 11",
    "niv_term": "Klasse 12",
    "niv_superieur": "Studium"
  },
  "es": {
    "carte_nom": "Vision — Preguntas extra",
    "carte_description": "Ganar tiempo respondiendo bien: ajustes por persona y banco de preguntas.",
    "titre": "Preguntas extra",
    "aide": "Una serie de respuestas correctas da tiempo extra. Home Assistant elige las preguntas y corrige: el dispositivo nunca ve la respuesta.",
    "section_personne": "Por persona",
    "pour": "Para",
    "aucune_personne": "Ninguna persona tiene un dispositivo en Vision.",
    "niveau": "Nivel de estudios",
    "mode": "Cómo se da el tiempo",
    "mode_immediat": "Al instante, a cualquier hora",
    "mode_avance": "Reabrir antes, justo antes de que acabe un corte",
    "objectif": "Respuestas correctas para ganar",
    "minutes": "Minutos ganados",
    "max": "Como máximo al día (minutos)",
    "tables": "Tablas de multiplicar del nivel",
    "enregistrer": "Guardar",
    "retirer_reglage": "Desactivar las preguntas",
    "inactif": "Preguntas extra desactivadas para esta persona.",
    "jour": "Hoy: {minutes} min ganados, {series} series ({gagnees} ganadas).",
    "section_banque": "Banco de preguntas",
    "banque_aide": "Sus preguntas, además de las tablas. Una pregunta va a uno o varios niveles, o a personas concretas.",
    "filtre": "Mostrar",
    "filtre_tous": "Todas",
    "banque_vide": "Ninguna pregunta introducida.",
    "question": "Pregunta",
    "reponses": "Respuestas aceptadas (separadas por |)",
    "niveaux": "Niveles",
    "personnes": "Personas",
    "ajouter": "Añadir la pregunta",
    "modifier": "Editar",
    "enregistrer_question": "Guardar la pregunta",
    "annuler": "Cancelar",
    "retirer": "Quitar",
    "activer": "Activar",
    "desactiver": "Apartar",
    "mise_de_cote": "apartada",
    "section_csv": "Importar, exportar",
    "csv_aide": "Formato CSV, una pregunta por línea: niveaux;personnes;question;reponses (listas separadas por |). Ej.: cm2;;¿Capital de Italia?;Roma",
    "csv_champ": "Líneas para importar",
    "remplacer": "Reemplazar todo el banco",
    "importer": "Importar",
    "exporter": "Exportar (archivo CSV)",
    "importe": "{n} preguntas añadidas.",
    "refusees": "Líneas rechazadas: {lignes}.",
    "fait": "Guardado.",
    "module_coupe": "El módulo «Tiempo ganado» está desactivado: las preguntas extra no se usan.",
    "chargement": "Cargando…",
    "erreur_defaut": "No se pudo guardar la acción: inténtalo de nuevo.",
    "erreur_connexion": "Conexión perdida con Home Assistant: inténtalo en un momento.",
    "erreur_admin": "Reservado a los administradores de Home Assistant.",
    "niv_cp": "1.º de primaria",
    "niv_ce1": "2.º de primaria",
    "niv_ce2": "3.º de primaria",
    "niv_cm1": "4.º de primaria",
    "niv_cm2": "5.º de primaria",
    "niv_6e": "6.º de primaria",
    "niv_5e": "1.º de ESO",
    "niv_4e": "2.º de ESO",
    "niv_3e": "3.º de ESO",
    "niv_2nde": "4.º de ESO",
    "niv_1re": "1.º de bachillerato",
    "niv_term": "2.º de bachillerato",
    "niv_superieur": "Estudios superiores"
  },
  "it": {
    "carte_nom": "Vision — Domande bonus",
    "carte_description": "Guadagnare tempo rispondendo giusto: impostazioni per persona e banca delle domande.",
    "titre": "Domande bonus",
    "aide": "Una serie di risposte giuste dà tempo in più. Home Assistant sceglie le domande e corregge: il dispositivo non vede mai la risposta.",
    "section_personne": "Per persona",
    "pour": "Per",
    "aucune_personne": "Nessuna persona ha un dispositivo in Vision.",
    "niveau": "Livello di studi",
    "mode": "Come viene dato il tempo",
    "mode_immediat": "Subito, a qualsiasi ora",
    "mode_avance": "Riaprire in anticipo, poco prima della fine di un blocco",
    "objectif": "Risposte giuste per vincere",
    "minutes": "Minuti guadagnati",
    "max": "Al massimo al giorno (minuti)",
    "tables": "Tabelline del livello",
    "enregistrer": "Salva",
    "retirer_reglage": "Disattiva le domande",
    "inactif": "Domande bonus disattivate per questa persona.",
    "jour": "Oggi: {minutes} min guadagnati, {series} serie ({gagnees} vinte).",
    "section_banque": "Banca delle domande",
    "banque_aide": "Le vostre domande, oltre alle tabelline. Una domanda va a uno o più livelli, o a persone precise.",
    "filtre": "Mostra",
    "filtre_tous": "Tutte",
    "banque_vide": "Nessuna domanda inserita.",
    "question": "Domanda",
    "reponses": "Risposte accettate (separate da |)",
    "niveaux": "Livelli",
    "personnes": "Persone",
    "ajouter": "Aggiungi la domanda",
    "modifier": "Modifica",
    "enregistrer_question": "Salva la domanda",
    "annuler": "Annulla",
    "retirer": "Rimuovi",
    "activer": "Attiva",
    "desactiver": "Metti da parte",
    "mise_de_cote": "messa da parte",
    "section_csv": "Importa, esporta",
    "csv_aide": "Formato CSV, una domanda per riga: niveaux;personnes;question;reponses (liste separate da |). Es.: cm2;;Capitale d'Italia?;Roma",
    "csv_champ": "Righe da importare",
    "remplacer": "Sostituisci tutta la banca",
    "importer": "Importa",
    "exporter": "Esporta (file CSV)",
    "importe": "{n} domande aggiunte.",
    "refusees": "Righe rifiutate: {lignes}.",
    "fait": "Salvato.",
    "module_coupe": "Il modulo «Tempo guadagnato» è disattivato: le domande bonus non servono.",
    "chargement": "Caricamento…",
    "erreur_defaut": "Non è stato possibile salvare l'azione: riprova.",
    "erreur_connexion": "Connessione con Home Assistant persa: riprova tra un attimo.",
    "erreur_admin": "Riservato agli amministratori di Home Assistant.",
    "niv_cp": "1ª primaria",
    "niv_ce1": "2ª primaria",
    "niv_ce2": "3ª primaria",
    "niv_cm1": "4ª primaria",
    "niv_cm2": "5ª primaria",
    "niv_6e": "1ª media",
    "niv_5e": "2ª media",
    "niv_4e": "3ª media",
    "niv_3e": "1ª superiore",
    "niv_2nde": "2ª superiore",
    "niv_1re": "3ª-4ª superiore",
    "niv_term": "5ª superiore",
    "niv_superieur": "Università"
  },
  "nl": {
    "carte_nom": "Vision — Bonusvragen",
    "carte_description": "Tijd verdienen door goed te antwoorden: instellingen per persoon en vragenbank.",
    "titre": "Bonusvragen",
    "aide": "Een reeks goede antwoorden geeft extra tijd. Home Assistant kiest de vragen en verbetert: het apparaat ziet het antwoord nooit.",
    "section_personne": "Per persoon",
    "pour": "Voor",
    "aucune_personne": "Niemand heeft een apparaat in Vision.",
    "niveau": "Onderwijsniveau",
    "mode": "Hoe de tijd wordt gegeven",
    "mode_immediat": "Meteen, op elk moment",
    "mode_avance": "Eerder openen, vlak voor het einde van een blokkering",
    "objectif": "Goede antwoorden om te winnen",
    "minutes": "Verdiende minuten",
    "max": "Hoogstens per dag (minuten)",
    "tables": "Tafels van vermenigvuldiging van het niveau",
    "enregistrer": "Opslaan",
    "retirer_reglage": "Vragen uitzetten",
    "inactif": "Bonusvragen uit voor deze persoon.",
    "jour": "Vandaag: {minutes} min verdiend, {series} reeksen ({gagnees} gewonnen).",
    "section_banque": "Vragenbank",
    "banque_aide": "Uw vragen, naast de tafels. Een vraag hoort bij een of meer niveaus, of bij bepaalde personen.",
    "filtre": "Tonen",
    "filtre_tous": "Alle",
    "banque_vide": "Geen vraag ingevoerd.",
    "question": "Vraag",
    "reponses": "Geaccepteerde antwoorden (gescheiden door |)",
    "niveaux": "Niveaus",
    "personnes": "Personen",
    "ajouter": "Vraag toevoegen",
    "modifier": "Bewerken",
    "enregistrer_question": "Vraag opslaan",
    "annuler": "Annuleren",
    "retirer": "Verwijderen",
    "activer": "Aanzetten",
    "desactiver": "Opzijzetten",
    "mise_de_cote": "opzijgezet",
    "section_csv": "Importeren, exporteren",
    "csv_aide": "CSV-formaat, één vraag per regel: niveaux;personnes;question;reponses (lijsten gescheiden door |). Bijv.: cm2;;Hoofdstad van Italië?;Rome",
    "csv_champ": "Te importeren regels",
    "remplacer": "Hele bank vervangen",
    "importer": "Importeren",
    "exporter": "Exporteren (CSV-bestand)",
    "importe": "{n} vragen toegevoegd.",
    "refusees": "Geweigerde regels: {lignes}.",
    "fait": "Opgeslagen.",
    "module_coupe": "De module „Verdiende tijd” staat uit: bonusvragen worden niet gebruikt.",
    "chargement": "Laden…",
    "erreur_defaut": "De actie kon niet worden opgeslagen: probeer opnieuw.",
    "erreur_connexion": "Verbinding met Home Assistant verloren: probeer het zo opnieuw.",
    "erreur_admin": "Alleen voor beheerders van Home Assistant.",
    "niv_cp": "Groep 3",
    "niv_ce1": "Groep 4",
    "niv_ce2": "Groep 5",
    "niv_cm1": "Groep 6",
    "niv_cm2": "Groep 7",
    "niv_6e": "Groep 8",
    "niv_5e": "Klas 1",
    "niv_4e": "Klas 2",
    "niv_3e": "Klas 3",
    "niv_2nde": "Klas 4",
    "niv_1re": "Klas 5",
    "niv_term": "Klas 6",
    "niv_superieur": "Hoger onderwijs"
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
const API = "pc_parental/questions/admin";
const esc = (t) =>
  String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const messageErreur = (e) => {
  const b = e && e.body;
  if (b && b.retour) return String(b.retour);
  if (e && (e.status_code === 403 || (b && b.error === "admin"))) return tr("erreur_admin");
  if (e && e.error === "connection lost") return tr("erreur_connexion");  // i18n-ignorer : code d'erreur du websocket de Home Assistant (comparé, jamais affiché)
  return tr("erreur_defaut");
};

class VisionQuestionsCard extends HTMLElement {
  setConfig(config) { this._config = config || {}; }
  getCardSize() { return 12; }

  set hass(h) {
    const premier = !this._hass;
    this._hass = h;
    const langue = suivreLangue(h);
    if (premier) {
      this.attachShadow({ mode: "open" });
      this._langue = langue; this._filtre = ""; this._edition = null; this._csv = "";
      this._charger();
    } else if (langue !== this._langue) { this._langue = langue; this._rendre(); }
  }

  async _charger() {
    try {
      this._d = await this._hass.callApi("GET", API);
      this._erreur = "";
      const ps = (this._d.personnes || []).map((p) => p.entite);
      if (!ps.includes(this._personne)) this._personne = ps[0] || "";
    } catch (e) { this._erreur = messageErreur(e); }
    this._rendre();
  }

  async _poster(corps, apres) {
    if (this._occupe) return;
    this._occupe = true; this._statut = ""; this._ko = false;
    try {
      const r = await this._hass.callApi("POST", API, corps);
      if (r && r.banque) this._d = r;
      this._statut = apres ? apres(r) : tr("fait");
      return r;
    } catch (e) { this._statut = messageErreur(e); this._ko = true; return null; }
    finally { this._occupe = false; this._rendre(); }
  }

  _rendre() {
    if (!this.shadowRoot) return;
    const d = this._d;
    let corps;
    if (this._erreur) corps = `<div class="vide" role="alert">${esc(this._erreur)}</div>`;
    else if (!d) corps = `<div class="vide">${esc(tr("chargement"))}</div>`;
    else corps = `${d.actif ? "" : `<div class="note">${esc(tr("module_coupe"))}</div>`}
      <div class="aide">${esc(tr("aide"))}</div>
      ${this._personneHtml(d)}${this._banqueHtml(d)}${this._csvHtml()}
      <div class="statut ${this._ko ? "ko" : ""}" role="status">${esc(this._statut || "")}</div>`;
    this.shadowRoot.innerHTML = `<style>${this._style()}</style><ha-card><div class="titre">${esc(tr("titre"))}</div>${corps}</ha-card>`;
    this._brancher();
  }

  _options(valeurs, actuelle, libelle) {
    return valeurs.map((v) => `<option value="${esc(v)}" ${v === actuelle ? "selected" : ""}>${esc(libelle(v))}</option>`).join("");
  }

  _personneHtml(d) {
    const ps = d.personnes || [];
    if (!ps.length) return `<fieldset><legend>${esc(tr("section_personne"))}</legend><div class="vide">${esc(tr("aucune_personne"))}</div></fieldset>`;
    const p = ps.find((x) => x.entite === this._personne) || ps[0];
    const r = p.reglage || { niveau: "", mode: "immediat", objectif: d.defauts.objectif, minutes: d.defauts.minutes, max: d.defauts.max, tables: true };
    const j = p.jour || {};
    const off = this._occupe ? "disabled" : "";
    return `<fieldset><legend>${esc(tr("section_personne"))}</legend>
      <label class="ligne">${esc(tr("pour"))} <select id="personne">${this._options(ps.map((x) => x.entite), p.entite, (e) => (ps.find((x) => x.entite === e) || {}).nom || e)}</select></label>
      ${p.reglage ? `<div class="note">${esc(tr("jour", { minutes: j.accorde || 0, series: j.series || 0, gagnees: j.gagnees || 0 }))}</div>` : `<div class="note">${esc(tr("inactif"))}</div>`}
      <div class="grille">
        <label class="champ"><span>${esc(tr("niveau"))}</span><select id="niveau">${this._options(d.niveaux, r.niveau || "cm1", (n) => tr("niv_" + n))}</select></label>
        <label class="champ"><span>${esc(tr("mode"))}</span><select id="mode">${this._options(d.modes, r.mode, (m) => tr("mode_" + m))}</select></label>
        <label class="champ"><span>${esc(tr("objectif"))}</span><input id="objectif" type="number" inputmode="numeric" min="1" max="50" value="${esc(r.objectif)}"></label>
        <label class="champ"><span>${esc(tr("minutes"))}</span><input id="minutes" type="number" inputmode="numeric" min="1" max="240" value="${esc(r.minutes)}"></label>
        <label class="champ"><span>${esc(tr("max"))}</span><input id="max" type="number" inputmode="numeric" min="1" max="720" step="5" value="${esc(r.max)}"></label>
      </div>
      <label class="case"><input id="tables" type="checkbox" ${r.tables !== false ? "checked" : ""}> ${esc(tr("tables"))}</label>
      <div class="boutons"><button class="principal" data-action="regler" ${off}>${esc(tr("enregistrer"))}</button>
        ${p.reglage ? `<button class="secondaire" data-action="couper" ${off}>${esc(tr("retirer_reglage"))}</button>` : ""}</div>
    </fieldset>`;
  }

  _cible(q) {
    const noms = Object.fromEntries((this._d.personnes || []).map((p) => [p.entite, p.nom]));
    return [...(q.niveaux || []).map((n) => tr("niv_" + n)), ...(q.personnes || []).map((p) => noms[p] || p.split(".").pop())].join(", ");
  }

  _banqueHtml(d) {
    const f = this._filtre;
    const liste = (d.banque || []).filter((q) => !f || (q.niveaux || []).includes(f) || (q.personnes || []).includes(f));
    const off = this._occupe ? "disabled" : "";
    const lignes = liste.map((q) => `<li class="${q.actif === false ? "cote" : ""}">
        <div class="q"><b>${esc(q.question)}</b> → ${esc((q.reponses || []).join(" | "))}
          <div class="sous">${esc(this._cible(q))}${q.actif === false ? ` · ${esc(tr("mise_de_cote"))}` : ""}</div></div>
        <div class="petits">
          <button class="secondaire" data-modifier="${esc(q.id)}" ${off}>${esc(tr("modifier"))}</button>
          <button class="secondaire" data-activer="${esc(q.id)}" data-etat="${q.actif === false ? "1" : ""}" ${off}>${esc(tr(q.actif === false ? "activer" : "desactiver"))}</button>
          <button class="secondaire" data-retirer="${esc(q.id)}" ${off}>${esc(tr("retirer"))}</button></div></li>`).join("");
    const filtres = [["", tr("filtre_tous")], ...d.niveaux.map((n) => [n, tr("niv_" + n)]), ...(d.personnes || []).map((p) => [p.entite, p.nom])];
    return `<fieldset><legend>${esc(tr("section_banque"))}</legend>
      <div class="sous">${esc(tr("banque_aide"))}</div>
      <label class="ligne">${esc(tr("filtre"))} <select id="filtre">${filtres.map(([v, l]) => `<option value="${esc(v)}" ${v === f ? "selected" : ""}>${esc(l)}</option>`).join("")}</select></label>
      ${lignes ? `<ul class="banque">${lignes}</ul>` : `<div class="vide">${esc(tr("banque_vide"))}</div>`}
      ${this._formulaireHtml(d)}
    </fieldset>`;
  }

  _formulaireHtml(d) {
    const e = this._edition || { id: "", question: "", reponses: [], niveaux: this._filtre && d.niveaux.includes(this._filtre) ? [this._filtre] : [], personnes: [] };
    const off = this._occupe ? "disabled" : "";
    const cases = (nom, valeurs, coches, libelle) => valeurs.map((v) =>
      `<label class="case"><input type="checkbox" data-${nom}="${esc(v)}" ${coches.includes(v) ? "checked" : ""}> ${esc(libelle(v))}</label>`).join("");
    return `<div class="formulaire">
      <label class="champ"><span>${esc(tr("question"))}</span><input id="q_texte" type="text" maxlength="300" value="${esc(e.question)}"></label>
      <label class="champ"><span>${esc(tr("reponses"))}</span><input id="q_reponses" type="text" maxlength="300" value="${esc((e.reponses || []).join(" | "))}"></label>
      <div class="sous">${esc(tr("niveaux"))}</div><div class="cases">${cases("niv", d.niveaux, e.niveaux || [], (n) => tr("niv_" + n))}</div>
      ${(d.personnes || []).length ? `<div class="sous">${esc(tr("personnes"))}</div><div class="cases">${cases("pers", d.personnes.map((p) => p.entite), e.personnes || [], (x) => (d.personnes.find((p) => p.entite === x) || {}).nom || x)}</div>` : ""}
      <div class="boutons"><button class="principal" data-action="question" ${off}>${esc(tr(e.id ? "enregistrer_question" : "ajouter"))}</button>
        ${e.id ? `<button class="secondaire" data-action="annuler" ${off}>${esc(tr("annuler"))}</button>` : ""}</div>
    </div>`;
  }

  _csvHtml() {
    const off = this._occupe ? "disabled" : "";
    return `<fieldset><legend>${esc(tr("section_csv"))}</legend>
      <div class="sous">${esc(tr("csv_aide"))}</div>
      <label class="champ"><span>${esc(tr("csv_champ"))}</span><textarea id="csv" rows="4">${esc(this._csv)}</textarea></label>
      <label class="case"><input id="remplacer" type="checkbox"> ${esc(tr("remplacer"))}</label>
      <div class="boutons"><button class="principal" data-action="importer" ${off}>${esc(tr("importer"))}</button>
        <button class="secondaire" data-action="exporter" ${off}>${esc(tr("exporter"))}</button></div>
    </fieldset>`;
  }

  _brancher() {
    const r = this.shadowRoot;
    const val = (id) => { const x = r.getElementById(id); return x ? x.value : ""; };
    const action = (n, f) => { const b = r.querySelector(`[data-action="${n}"]`); if (b) b.addEventListener("click", f); };
    const sel = r.getElementById("personne");
    if (sel) sel.addEventListener("change", () => { this._personne = sel.value; this._statut = ""; this._rendre(); });
    const filtre = r.getElementById("filtre");
    if (filtre) filtre.addEventListener("change", () => { this._filtre = filtre.value; this._rendre(); });
    action("regler", () => this._poster({ op: "regler", personne: this._personne, niveau: val("niveau"), mode: val("mode"),
      objectif: Number(val("objectif")), minutes: Number(val("minutes")), max: Number(val("max")), tables: r.getElementById("tables").checked }));
    action("couper", () => this._poster({ op: "regler", personne: this._personne, niveau: "" }));
    action("question", async () => {
      const corps = { op: "ajouter", question: val("q_texte"), reponses: val("q_reponses").split("|").map((x) => x.trim()).filter(Boolean),
        niveaux: [...r.querySelectorAll("[data-niv]")].filter((x) => x.checked).map((x) => x.dataset.niv),
        personnes: [...r.querySelectorAll("[data-pers]")].filter((x) => x.checked).map((x) => x.dataset.pers) };
      if (this._edition && this._edition.id) corps.id = this._edition.id;
      if (await this._poster(corps)) this._edition = null;
      this._rendre();
    });
    action("annuler", () => { this._edition = null; this._rendre(); });
    r.querySelectorAll("[data-modifier]").forEach((b) => b.addEventListener("click", () => {
      this._edition = Object.assign({}, (this._d.banque || []).find((q) => q.id === b.dataset.modifier));
      this._rendre();
    }));
    r.querySelectorAll("[data-activer]").forEach((b) => b.addEventListener("click", () =>
      this._poster({ op: "activer", id: b.dataset.activer, actif: !!b.dataset.etat })));
    r.querySelectorAll("[data-retirer]").forEach((b) => b.addEventListener("click", () =>
      this._poster({ op: "retirer", id: b.dataset.retirer })));
    const zone = r.getElementById("csv");
    if (zone) zone.addEventListener("input", () => { this._csv = zone.value; });
    action("importer", async () => {
      const res = await this._poster({ op: "importer", csv: this._csv, remplacer: r.getElementById("remplacer").checked }, (x) =>
        [tr("importe", { n: x.ajoutees }), ...(x.refusees && x.refusees.length ? [tr("refusees", { lignes: x.refusees.join(", ") })] : [])].join(" "));
      if (res && !(res.refusees || []).length) { this._csv = ""; this._rendre(); }
    });
    action("exporter", async () => {
      const res = await this._poster({ op: "exporter" });
      if (!res || typeof res.csv !== "string") return;
      const lien = document.createElement("a");
      lien.href = URL.createObjectURL(new Blob([res.csv], { type: "text/csv;charset=utf-8" }));
      lien.download = "vision-questions.csv";
      r.appendChild(lien); lien.click(); lien.remove();
      setTimeout(() => URL.revokeObjectURL(lien.href), 1000);
    });
  }

  _style() {
    return `
      ha-card { padding: 16px; }
      .titre { font-size: 20px; font-weight: 600; margin-bottom: 6px; }
      .aide, .sous, .note { color: var(--secondary-text-color); font-size: 13px; }
      .aide { margin-bottom: 10px; }
      .ligne { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 6px 0 10px; }
      select, input[type="text"], input[type="number"], textarea { font: inherit; padding: 8px 10px; border-radius: 10px; border: 1px solid var(--divider-color); background: var(--card-background-color); color: var(--primary-text-color); min-height: 44px; max-width: 100%; box-sizing: border-box; }
      textarea { width: 100%; font-family: monospace; }
      fieldset { border: 1px solid var(--divider-color); border-radius: 12px; margin: 12px 0 0; padding: 10px 12px; min-width: 0; }
      legend { font-weight: 600; padding: 0 4px; }
      .grille { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 10px; margin-top: 8px; }
      .champ { display: grid; gap: 4px; margin-top: 8px; } .champ span { font-size: 13px; color: var(--secondary-text-color); }
      .cases { display: flex; flex-wrap: wrap; gap: 4px 16px; margin: 4px 0 6px; }
      .case { display: flex; gap: 8px; align-items: center; min-height: 36px; }
      input[type="checkbox"] { width: 20px; height: 20px; margin: 0; flex: none; }
      .boutons, .petits { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 10px; }
      .petits { margin-top: 0; }
      button { font: inherit; min-height: 44px; padding: 8px 14px; border-radius: 999px; cursor: pointer; }
      button.principal { border: 0; background: var(--primary-color); color: var(--text-primary-color); }
      button.secondaire { border: 1px solid var(--divider-color); background: none; color: var(--primary-text-color); }
      .petits button { min-height: 36px; padding: 4px 10px; font-size: 13px; }
      button:disabled { opacity: .5; cursor: default; }
      .banque { list-style: none; padding: 0; margin: 8px 0; display: grid; gap: 8px; }
      .banque li { display: flex; gap: 10px; justify-content: space-between; align-items: center; flex-wrap: wrap; border-top: 1px solid var(--divider-color); padding-top: 8px; }
      .banque li.cote .q { opacity: .55; }
      .q { min-width: 0; overflow-wrap: anywhere; flex: 1 1 240px; }
      .formulaire { border-top: 1px dashed var(--divider-color); margin-top: 10px; padding-top: 4px; }
      .statut { min-height: 1.3em; margin-top: 8px; } .statut.ko { color: var(--error-color); }
      .vide { color: var(--secondary-text-color); padding: 8px 0; }`;
  }
}

if (!customElements.get("vision-questions-card")) customElements.define("vision-questions-card", VisionQuestionsCard);
window.customCards = window.customCards || [];
window.customCards.push({ type: "vision-questions-card", name: tr("carte_nom"), description: tr("carte_description") });

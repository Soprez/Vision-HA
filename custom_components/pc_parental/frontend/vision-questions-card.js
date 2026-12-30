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
    "res_titre": "Résultats des questions",
    "res_aide": "Réponses corrigées par Home Assistant, sur les {jours} derniers jours.",
    "res_aucune": "Pas encore de réponse.",
    "res_resume": "questions · {justes} justes · {fausses} fausses",
    "res_reussite": "réussite",
    "res_echec": "échec",
    "res_aujourdhui": "Aujourd'hui : {total} questions, {taux} de réussite.",
    "res_tout": "Depuis le {date} : {total} questions, {taux} de réussite.",
    "res_par_theme": "Par type de question",
    "adaptatif": "Plus de questions dans les matières les plus ratées (tirage adaptatif)",
    "defi": "Défis : questions du niveau au-dessus dans les matières réussies",
    "defi_part": "Part de défis",
    "defi_part_n": "1 question sur {n}",
    "defi_valeur": "Un défi réussi vaut",
    "defi_valeur_1": "une bonne réponse",
    "defi_valeur_2": "deux bonnes réponses",
    "defi_exclus": "Matières sans défi",
    "defi_aide": "Monte avec {j} justes sur {n} au niveau, revient avec {rj} justes ou moins sur {rn} défis.",
    "defis": "Défis par matière",
    "defi_etat_non": "{theme} : {j}/{n} justes",
    "defi_etat_oui": "{theme} : défi, {j}/{n} réussis",
    "defi_etat_revision": "{theme} : sans révision",
    "defi_temps": "{s} s",
    "defi_lancer": "Lancer les défis : {theme}",
    "defi_arreter": "Revenir au niveau : {theme}",
    "defi_vide": "Aucune matière avec assez de questions au-dessus.",
    "res_faibles": "À renforcer (14 derniers jours)",
    "res_faible": "{theme} : {taux} de réussite sur {n} réponses",
    "res_par_niveau": "Par niveau",
    "res_par_jour": "Par jour",
    "res_jour": "{date} : {justes} justes, {fausses} fausses",
    "theme_tables": "Tables de multiplication",
    "theme_calcul": "Calculs (additions)",
    "paliers": "Paliers de calcul (montent à 85 % de réussite, descendent sous 50 %)",
    "pal_+": "Additions : palier {p}/5, {detail}",
    "pal_x": "Multiplications : palier {p}/5, {detail}",
    "pal_moins": "Palier plus facile",
    "pal_plus": "Palier plus difficile",
    "pal_+_1": "sommes jusqu'à 10",
    "pal_+_2": "sommes jusqu'à 20",
    "pal_+_3": "deux chiffres + un chiffre",
    "pal_+_4": "deux chiffres + deux chiffres",
    "pal_+_5": "jusqu'à trois chiffres + deux chiffres",
    "pal_x_1": "tables de 1, 2, 5 et 10",
    "pal_x_2": "tables de 1 à 5 et 10",
    "pal_x_3": "tables de 1 à 10",
    "pal_x_4": "× 10, × 100, deux chiffres × un chiffre",
    "pal_x_5": "tables et calculs mélangés",
    "theme_autre": "Sans thème",
    "niv_inconnu": "Niveau inconnu",
    "res_nom": "Vision — Résultats des questions",
    "res_description": "Taux de réussite et d'échec des questions bonus, par personne, type et niveau.",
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
    "mode_par_bonne": "Chaque bonne réponse avance la réouverture",
    "integree": "Questions intégrées du niveau ({n})",
    "revision": "Réviser aussi les niveaux d'avant du même cycle",
    "chrono": "Temps par question",
    "chrono_auto": "Selon le niveau et la question (30 à 10 s)",
    "chrono_aucun": "Sans limite",
    "chrono_s": "{n} s",
    "par_bonne_aide": "Mode « par bonne réponse » : « Minutes gagnées » = minutes par bonne réponse ; seulement pendant une coupure dont l'heure de fin est connue.",
    "faux": "Mauvais choix pour un QCM (séparés par |, vide : réponse à taper)",
    "theme": "Thème (ex. Maths)",
    "explication": "Explication montrée après la réponse (le pourquoi)",
    "image": "Image (PNG ou JPEG, 150 Ko au plus)",
    "image_retirer": "Retirer l'image",
    "image_ok": "Image envoyée.",
    "qcm": "QCM",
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
    "csv_aide": "Format CSV, une question par ligne : niveaux;personnes;question;reponses;faux;image;theme (listes séparées par |, les 3 dernières colonnes facultatives). Ex. : cm2;;Capitale de l'Italie ?;Rome;Milan|Naples;;Géographie",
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
    "res_titre": "Question results",
    "res_aide": "Answers marked by Home Assistant over the last {jours} days.",
    "res_aucune": "No answers yet.",
    "res_resume": "questions · {justes} right · {fausses} wrong",
    "res_reussite": "success",
    "res_echec": "failure",
    "res_aujourdhui": "Today: {total} questions, {taux} success.",
    "res_tout": "Since {date}: {total} questions, {taux} success.",
    "res_par_theme": "By question type",
    "adaptatif": "More questions in the most-missed subjects (adaptive draw)",
    "defi": "Challenges: questions from the next level up in subjects that go well",
    "defi_part": "Share of challenges",
    "defi_part_n": "1 question in {n}",
    "defi_valeur": "A correct challenge counts as",
    "defi_valeur_1": "one correct answer",
    "defi_valeur_2": "two correct answers",
    "defi_exclus": "Subjects without challenges",
    "defi_aide": "Starts with {j} correct out of {n} at the level, stops with {rj} or fewer correct out of {rn} challenges.",
    "defis": "Challenges by subject",
    "defi_etat_non": "{theme}: {j}/{n} correct",
    "defi_etat_oui": "{theme}: challenge, {j}/{n} correct",
    "defi_etat_revision": "{theme}: no review",
    "defi_temps": "{s} s",
    "defi_lancer": "Start challenges: {theme}",
    "defi_arreter": "Back to the level: {theme}",
    "defi_vide": "No subject has enough questions at the next level.",
    "res_faibles": "To work on (last 14 days)",
    "res_faible": "{theme}: {taux} correct out of {n} answers",
    "res_par_niveau": "By level",
    "res_par_jour": "By day",
    "res_jour": "{date}: {justes} right, {fausses} wrong",
    "theme_tables": "Multiplication tables",
    "theme_calcul": "Arithmetic (addition)",
    "paliers": "Arithmetic steps (up at 85% correct, down below 50%)",
    "pal_+": "Addition: step {p}/5, {detail}",
    "pal_x": "Multiplication: step {p}/5, {detail}",
    "pal_moins": "Easier step",
    "pal_plus": "Harder step",
    "pal_+_1": "sums up to 10",
    "pal_+_2": "sums up to 20",
    "pal_+_3": "two digits + one digit",
    "pal_+_4": "two digits + two digits",
    "pal_+_5": "up to three digits + two digits",
    "pal_x_1": "tables of 1, 2, 5 and 10",
    "pal_x_2": "tables of 1 to 5 and 10",
    "pal_x_3": "tables of 1 to 10",
    "pal_x_4": "× 10, × 100, two digits × one digit",
    "pal_x_5": "tables and sums mixed",
    "theme_autre": "No topic",
    "niv_inconnu": "Unknown level",
    "res_nom": "Vision — Question results",
    "res_description": "Success and failure rates of bonus questions, by person, type and level.",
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
    "mode_par_bonne": "Each correct answer brings reopening forward",
    "integree": "Built-in questions for the level ({n})",
    "revision": "Also review earlier levels of the same cycle",
    "chrono": "Time per question",
    "chrono_auto": "Based on level and question (30 to 10 s)",
    "chrono_aucun": "No limit",
    "chrono_s": "{n} s",
    "par_bonne_aide": "“Per correct answer” mode: “Minutes earned” = minutes per correct answer; only during a block whose end time is known.",
    "faux": "Wrong choices for a multiple-choice question (separated by |, empty: typed answer)",
    "theme": "Topic (e.g. Maths)",
    "explication": "Explanation shown after the answer (the why)",
    "image": "Picture (PNG or JPEG, 150 KB at most)",
    "image_retirer": "Remove the picture",
    "image_ok": "Picture uploaded.",
    "qcm": "Multiple choice",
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
    "csv_aide": "CSV format, one question per line: niveaux;personnes;question;reponses;faux;image;theme (lists separated by |, last 3 columns optional). E.g.: cm2;;Capital of Italy?;Rome;Milan|Naples;;Geography",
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
    "res_titre": "Ergebnisse der Fragen",
    "res_aide": "Von Home Assistant korrigierte Antworten der letzten {jours} Tage.",
    "res_aucune": "Noch keine Antwort.",
    "res_resume": "Fragen · {justes} richtig · {fausses} falsch",
    "res_reussite": "Erfolg",
    "res_echec": "Fehler",
    "res_aujourdhui": "Heute: {total} Fragen, {taux} Erfolg.",
    "res_tout": "Seit {date}: {total} Fragen, {taux} Erfolg.",
    "res_par_theme": "Nach Fragetyp",
    "adaptatif": "Mehr Fragen in den am häufigsten verfehlten Fächern (adaptive Auswahl)",
    "defi": "Herausforderungen: Fragen der nächsthöheren Stufe in Fächern, die gut laufen",
    "defi_part": "Anteil der Herausforderungen",
    "defi_part_n": "1 von {n} Fragen",
    "defi_valeur": "Eine gelöste Herausforderung zählt als",
    "defi_valeur_1": "eine richtige Antwort",
    "defi_valeur_2": "zwei richtige Antworten",
    "defi_exclus": "Fächer ohne Herausforderungen",
    "defi_aide": "Beginnt bei {j} von {n} richtigen Antworten auf der Stufe, endet bei höchstens {rj} von {rn} gelösten Herausforderungen.",
    "defis": "Herausforderungen je Fach",
    "defi_etat_non": "{theme}: {j}/{n} richtig",
    "defi_etat_oui": "{theme}: Herausforderung, {j}/{n} gelöst",
    "defi_etat_revision": "{theme}: ohne Wiederholung",
    "defi_temps": "{s} s",
    "defi_lancer": "Herausforderungen starten: {theme}",
    "defi_arreter": "Zurück zur Stufe: {theme}",
    "defi_vide": "Kein Fach hat genug Fragen der nächsten Stufe.",
    "res_faibles": "Zu üben (letzte 14 Tage)",
    "res_faible": "{theme}: {taux} richtig bei {n} Antworten",
    "res_par_niveau": "Nach Stufe",
    "res_par_jour": "Pro Tag",
    "res_jour": "{date}: {justes} richtig, {fausses} falsch",
    "theme_tables": "Einmaleins",
    "theme_calcul": "Rechnen (Addition)",
    "paliers": "Rechenstufen (hoch ab 85 % richtig, runter unter 50 %)",
    "pal_+": "Addition: Stufe {p}/5, {detail}",
    "pal_x": "Multiplikation: Stufe {p}/5, {detail}",
    "pal_moins": "Leichtere Stufe",
    "pal_plus": "Schwerere Stufe",
    "pal_+_1": "Summen bis 10",
    "pal_+_2": "Summen bis 20",
    "pal_+_3": "zweistellig + einstellig",
    "pal_+_4": "zweistellig + zweistellig",
    "pal_+_5": "bis dreistellig + zweistellig",
    "pal_x_1": "Reihen 1, 2, 5 und 10",
    "pal_x_2": "Reihen 1 bis 5 und 10",
    "pal_x_3": "Reihen 1 bis 10",
    "pal_x_4": "× 10, × 100, zweistellig × einstellig",
    "pal_x_5": "Reihen und Rechnungen gemischt",
    "theme_autre": "Ohne Thema",
    "niv_inconnu": "Unbekannte Stufe",
    "res_nom": "Vision — Ergebnisse der Fragen",
    "res_description": "Erfolgs- und Fehlerquote der Bonusfragen nach Person, Typ und Stufe.",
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
    "mode_par_bonne": "Jede richtige Antwort zieht die Öffnung vor",
    "integree": "Eingebaute Fragen der Stufe ({n})",
    "revision": "Auch frühere Stufen desselben Zyklus wiederholen",
    "chrono": "Zeit pro Frage",
    "chrono_auto": "Je nach Stufe und Frage (30 bis 10 s)",
    "chrono_aucun": "Ohne Limit",
    "chrono_s": "{n} s",
    "par_bonne_aide": "Modus „pro richtiger Antwort“: „Gewonnene Minuten“ = Minuten pro richtiger Antwort; nur während einer Sperre mit bekanntem Ende.",
    "faux": "Falsche Antworten für Multiple Choice (getrennt durch |, leer: Antwort eintippen)",
    "theme": "Thema (z. B. Mathe)",
    "explication": "Erklärung nach der Antwort (das Warum)",
    "image": "Bild (PNG oder JPEG, höchstens 150 KB)",
    "image_retirer": "Bild entfernen",
    "image_ok": "Bild hochgeladen.",
    "qcm": "Multiple Choice",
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
    "csv_aide": "CSV-Format, eine Frage pro Zeile: niveaux;personnes;question;reponses;faux;image;theme (Listen getrennt durch |, letzte 3 Spalten optional). Z. B.: cm2;;Hauptstadt Italiens?;Rom;Mailand|Neapel;;Erdkunde",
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
    "res_titre": "Resultados de las preguntas",
    "res_aide": "Respuestas corregidas por Home Assistant en los últimos {jours} días.",
    "res_aucune": "Todavía no hay respuestas.",
    "res_resume": "preguntas · {justes} correctas · {fausses} incorrectas",
    "res_reussite": "aciertos",
    "res_echec": "errores",
    "res_aujourdhui": "Hoy: {total} preguntas, {taux} de aciertos.",
    "res_tout": "Desde el {date}: {total} preguntas, {taux} de aciertos.",
    "res_par_theme": "Por tipo de pregunta",
    "adaptatif": "Más preguntas en las materias más falladas (selección adaptativa)",
    "defi": "Retos: preguntas del nivel superior en las materias que van bien",
    "defi_part": "Proporción de retos",
    "defi_part_n": "1 pregunta de cada {n}",
    "defi_valeur": "Un reto acertado vale",
    "defi_valeur_1": "una respuesta correcta",
    "defi_valeur_2": "dos respuestas correctas",
    "defi_exclus": "Materias sin retos",
    "defi_aide": "Empieza con {j} aciertos de {n} en el nivel, termina con {rj} aciertos o menos de {rn} retos.",
    "defis": "Retos por materia",
    "defi_etat_non": "{theme}: {j}/{n} aciertos",
    "defi_etat_oui": "{theme}: reto, {j}/{n} acertados",
    "defi_etat_revision": "{theme}: sin repaso",
    "defi_temps": "{s} s",
    "defi_lancer": "Empezar los retos: {theme}",
    "defi_arreter": "Volver al nivel: {theme}",
    "defi_vide": "Ninguna materia tiene suficientes preguntas del nivel superior.",
    "res_faibles": "A reforzar (últimos 14 días)",
    "res_faible": "{theme}: {taux} de aciertos en {n} respuestas",
    "res_par_niveau": "Por nivel",
    "res_par_jour": "Por día",
    "res_jour": "{date}: {justes} correctas, {fausses} incorrectas",
    "theme_tables": "Tablas de multiplicar",
    "theme_calcul": "Cálculo (sumas)",
    "paliers": "Niveles de cálculo (suben con 85 % de aciertos, bajan por debajo del 50 %)",
    "pal_+": "Sumas: nivel {p}/5, {detail}",
    "pal_x": "Multiplicaciones: nivel {p}/5, {detail}",
    "pal_moins": "Nivel más fácil",
    "pal_plus": "Nivel más difícil",
    "pal_+_1": "sumas hasta 10",
    "pal_+_2": "sumas hasta 20",
    "pal_+_3": "dos cifras + una cifra",
    "pal_+_4": "dos cifras + dos cifras",
    "pal_+_5": "hasta tres cifras + dos cifras",
    "pal_x_1": "tablas del 1, 2, 5 y 10",
    "pal_x_2": "tablas del 1 al 5 y 10",
    "pal_x_3": "tablas del 1 al 10",
    "pal_x_4": "× 10, × 100, dos cifras × una cifra",
    "pal_x_5": "tablas y cálculos mezclados",
    "theme_autre": "Sin tema",
    "niv_inconnu": "Nivel desconocido",
    "res_nom": "Vision — Resultados de las preguntas",
    "res_description": "Tasa de aciertos y errores de las preguntas extra, por persona, tipo y nivel.",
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
    "mode_par_bonne": "Cada respuesta correcta adelanta la reapertura",
    "integree": "Preguntas integradas del nivel ({n})",
    "revision": "Repasar también los niveles anteriores del mismo ciclo",
    "chrono": "Tiempo por pregunta",
    "chrono_auto": "Según el nivel y la pregunta (de 30 a 10 s)",
    "chrono_aucun": "Sin límite",
    "chrono_s": "{n} s",
    "par_bonne_aide": "Modo «por respuesta correcta»: «Minutos ganados» = minutos por acierto; solo durante un corte con hora de fin conocida.",
    "faux": "Opciones incorrectas para un test (separadas por |, vacío: respuesta escrita)",
    "theme": "Tema (p. ej. Mates)",
    "explication": "Explicación mostrada tras la respuesta (el porqué)",
    "image": "Imagen (PNG o JPEG, 150 KB como máximo)",
    "image_retirer": "Quitar la imagen",
    "image_ok": "Imagen enviada.",
    "qcm": "Tipo test",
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
    "csv_aide": "Formato CSV, una pregunta por línea: niveaux;personnes;question;reponses;faux;image;theme (listas separadas por |, las 3 últimas columnas opcionales). Ej.: cm2;;¿Capital de Italia?;Roma;Milán|Nápoles;;Geografía",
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
    "res_titre": "Risultati delle domande",
    "res_aide": "Risposte corrette da Home Assistant negli ultimi {jours} giorni.",
    "res_aucune": "Ancora nessuna risposta.",
    "res_resume": "domande · {justes} giuste · {fausses} sbagliate",
    "res_reussite": "successo",
    "res_echec": "errori",
    "res_aujourdhui": "Oggi: {total} domande, {taux} di successo.",
    "res_tout": "Dal {date}: {total} domande, {taux} di successo.",
    "res_par_theme": "Per tipo di domanda",
    "adaptatif": "Più domande nelle materie sbagliate più spesso (estrazione adattiva)",
    "defi": "Sfide: domande del livello superiore nelle materie che vanno bene",
    "defi_part": "Quota di sfide",
    "defi_part_n": "1 domanda su {n}",
    "defi_valeur": "Una sfida riuscita vale",
    "defi_valeur_1": "una risposta giusta",
    "defi_valeur_2": "due risposte giuste",
    "defi_exclus": "Materie senza sfide",
    "defi_aide": "Inizia con {j} risposte giuste su {n} al livello, finisce con {rj} o meno su {rn} sfide.",
    "defis": "Sfide per materia",
    "defi_etat_non": "{theme}: {j}/{n} giuste",
    "defi_etat_oui": "{theme}: sfida, {j}/{n} riuscite",
    "defi_etat_revision": "{theme}: senza ripasso",
    "defi_temps": "{s} s",
    "defi_lancer": "Avvia le sfide: {theme}",
    "defi_arreter": "Torna al livello: {theme}",
    "defi_vide": "Nessuna materia ha abbastanza domande del livello superiore.",
    "res_faibles": "Da rinforzare (ultimi 14 giorni)",
    "res_faible": "{theme}: {taux} di risposte giuste su {n}",
    "res_par_niveau": "Per livello",
    "res_par_jour": "Per giorno",
    "res_jour": "{date}: {justes} giuste, {fausses} sbagliate",
    "theme_tables": "Tabelline",
    "theme_calcul": "Calcolo (addizioni)",
    "paliers": "Livelli di calcolo (salgono all'85 % di risposte giuste, scendono sotto il 50 %)",
    "pal_+": "Addizioni: livello {p}/5, {detail}",
    "pal_x": "Moltiplicazioni: livello {p}/5, {detail}",
    "pal_moins": "Livello più facile",
    "pal_plus": "Livello più difficile",
    "pal_+_1": "somme fino a 10",
    "pal_+_2": "somme fino a 20",
    "pal_+_3": "due cifre + una cifra",
    "pal_+_4": "due cifre + due cifre",
    "pal_+_5": "fino a tre cifre + due cifre",
    "pal_x_1": "tabelline dell'1, 2, 5 e 10",
    "pal_x_2": "tabelline da 1 a 5 e 10",
    "pal_x_3": "tabelline da 1 a 10",
    "pal_x_4": "× 10, × 100, due cifre × una cifra",
    "pal_x_5": "tabelline e calcoli misti",
    "theme_autre": "Senza tema",
    "niv_inconnu": "Livello sconosciuto",
    "res_nom": "Vision — Risultati delle domande",
    "res_description": "Tasso di successo e di errore delle domande bonus, per persona, tipo e livello.",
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
    "mode_par_bonne": "Ogni risposta giusta anticipa la riapertura",
    "integree": "Domande integrate del livello ({n})",
    "revision": "Ripassare anche i livelli precedenti dello stesso ciclo",
    "chrono": "Tempo per domanda",
    "chrono_auto": "In base al livello e alla domanda (da 30 a 10 s)",
    "chrono_aucun": "Senza limite",
    "chrono_s": "{n} s",
    "par_bonne_aide": "Modalità «per risposta giusta»: «Minuti guadagnati» = minuti per risposta giusta; solo durante un blocco con ora di fine nota.",
    "faux": "Scelte sbagliate per un quiz (separate da |, vuoto: risposta da scrivere)",
    "theme": "Tema (es. Matematica)",
    "explication": "Spiegazione mostrata dopo la risposta (il perché)",
    "image": "Immagine (PNG o JPEG, al massimo 150 KB)",
    "image_retirer": "Togli l'immagine",
    "image_ok": "Immagine inviata.",
    "qcm": "Scelta multipla",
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
    "csv_aide": "Formato CSV, una domanda per riga: niveaux;personnes;question;reponses;faux;image;theme (liste separate da |, ultime 3 colonne facoltative). Es.: cm2;;Capitale d'Italia?;Roma;Milano|Napoli;;Geografia",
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
    "res_titre": "Resultaten van de vragen",
    "res_aide": "Antwoorden nagekeken door Home Assistant, de laatste {jours} dagen.",
    "res_aucune": "Nog geen antwoorden.",
    "res_resume": "vragen · {justes} goed · {fausses} fout",
    "res_reussite": "geslaagd",
    "res_echec": "fout",
    "res_aujourdhui": "Vandaag: {total} vragen, {taux} goed.",
    "res_tout": "Sinds {date}: {total} vragen, {taux} goed.",
    "res_par_theme": "Per soort vraag",
    "adaptatif": "Meer vragen in de vakken die het vaakst fout gaan (adaptieve selectie)",
    "defi": "Uitdagingen: vragen van een niveau hoger in vakken die goed gaan",
    "defi_part": "Aandeel uitdagingen",
    "defi_part_n": "1 op de {n} vragen",
    "defi_valeur": "Een geslaagde uitdaging telt als",
    "defi_valeur_1": "één goed antwoord",
    "defi_valeur_2": "twee goede antwoorden",
    "defi_exclus": "Vakken zonder uitdagingen",
    "defi_aide": "Begint bij {j} van de {n} goed op het niveau, stopt bij {rj} of minder goed van de {rn} uitdagingen.",
    "defis": "Uitdagingen per vak",
    "defi_etat_non": "{theme}: {j}/{n} goed",
    "defi_etat_oui": "{theme}: uitdaging, {j}/{n} goed",
    "defi_etat_revision": "{theme}: zonder herhaling",
    "defi_temps": "{s} s",
    "defi_lancer": "Uitdagingen starten: {theme}",
    "defi_arreter": "Terug naar het niveau: {theme}",
    "defi_vide": "Geen enkel vak heeft genoeg vragen van een hoger niveau.",
    "res_faibles": "Te oefenen (laatste 14 dagen)",
    "res_faible": "{theme}: {taux} goed van {n} antwoorden",
    "res_par_niveau": "Per niveau",
    "res_par_jour": "Per dag",
    "res_jour": "{date}: {justes} goed, {fausses} fout",
    "theme_tables": "Tafels van vermenigvuldiging",
    "theme_calcul": "Rekenen (optellen)",
    "paliers": "Rekenniveaus (omhoog bij 85 % goed, omlaag onder 50 %)",
    "pal_+": "Optellen: niveau {p}/5, {detail}",
    "pal_x": "Vermenigvuldigen: niveau {p}/5, {detail}",
    "pal_moins": "Makkelijker niveau",
    "pal_plus": "Moeilijker niveau",
    "pal_+_1": "sommen tot 10",
    "pal_+_2": "sommen tot 20",
    "pal_+_3": "twee cijfers + één cijfer",
    "pal_+_4": "twee cijfers + twee cijfers",
    "pal_+_5": "tot drie cijfers + twee cijfers",
    "pal_x_1": "tafels van 1, 2, 5 en 10",
    "pal_x_2": "tafels van 1 tot 5 en 10",
    "pal_x_3": "tafels van 1 tot 10",
    "pal_x_4": "× 10, × 100, twee cijfers × één cijfer",
    "pal_x_5": "tafels en sommen door elkaar",
    "theme_autre": "Zonder thema",
    "niv_inconnu": "Onbekend niveau",
    "res_nom": "Vision — Resultaten van de vragen",
    "res_description": "Slagings- en foutpercentage van de bonusvragen, per persoon, soort en niveau.",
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
    "mode_par_bonne": "Elk goed antwoord haalt de heropening naar voren",
    "integree": "Ingebouwde vragen van het niveau ({n})",
    "revision": "Ook eerdere niveaus van dezelfde cyclus herhalen",
    "chrono": "Tijd per vraag",
    "chrono_auto": "Volgens niveau en vraag (30 tot 10 s)",
    "chrono_aucun": "Zonder limiet",
    "chrono_s": "{n} s",
    "par_bonne_aide": "Modus „per goed antwoord”: „Verdiende minuten” = minuten per goed antwoord; alleen tijdens een blokkering met bekend einde.",
    "faux": "Foute keuzes voor meerkeuze (gescheiden door |, leeg: antwoord typen)",
    "theme": "Onderwerp (bijv. Wiskunde)",
    "explication": "Uitleg na het antwoord (het waarom)",
    "image": "Afbeelding (PNG of JPEG, hoogstens 150 kB)",
    "image_retirer": "Afbeelding verwijderen",
    "image_ok": "Afbeelding verstuurd.",
    "qcm": "Meerkeuze",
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
    "csv_aide": "CSV-formaat, één vraag per regel: niveaux;personnes;question;reponses;faux;image;theme (lijsten gescheiden door |, laatste 3 kolommen optioneel). Bijv.: cm2;;Hoofdstad van Italië?;Rome;Milaan|Napels;;Aardrijkskunde",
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
      // 2.5.12.59 : « personne: person.x » (page de la personne) : cette personne-là, sans choix.
      const fixe = this._config && this._config.personne;
      if (fixe) this._personne = fixe;
      else if (!ps.includes(this._personne)) this._personne = ps[0] || "";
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
    // 2.5.12.48 : « vue: resultats » ne montre que les résultats de chacun (onglet Statistiques de Vision).
    const resultats = this._config && this._config.vue === "resultats";
    if (this._erreur) corps = `<div class="vide" role="alert">${esc(this._erreur)}</div>`;
    else if (!d) corps = `<div class="vide">${esc(tr("chargement"))}</div>`;
    else if (resultats) corps = this._resultatsHtml(d, (d.personnes || []).filter((p) => p.reglage || (p.stats && p.stats.tout.total)));
    else if (this._config && this._config.personne) {
      // 2.5.12.59 : la page de la personne : ses réglages et ses résultats ; la banque reste dans Réglages › Avancé.
      corps = `${d.actif ? "" : `<div class="note">${esc(tr("module_coupe"))}</div>`}
      ${this._personneHtml(d)}${this._resultatsHtml(d, (d.personnes || []).filter((p) => p.entite === this._personne))}
      <div class="statut ${this._ko ? "ko" : ""}" role="status">${esc(this._statut || "")}</div>`;
    }
    else corps = `${d.actif ? "" : `<div class="note">${esc(tr("module_coupe"))}</div>`}
      <div class="aide">${esc(tr("aide"))}</div>
      ${this._personneHtml(d)}${this._resultatsHtml(d, (d.personnes || []).filter((p) => p.entite === this._personne))}${this._banqueHtml(d)}${this._csvHtml()}
      <div class="statut ${this._ko ? "ko" : ""}" role="status">${esc(this._statut || "")}</div>`;
    this.shadowRoot.innerHTML = this._config && this._config.integre
      ? `<style>${this._style()}</style><div class="integre">${corps}</div>`
      : `<style>${this._style()}</style><ha-card><div class="titre">${esc(tr(resultats ? "res_titre" : "titre"))}</div>${corps}</ha-card>`;
    this._brancher();
  }

  _options(valeurs, actuelle, libelle) {
    return valeurs.map((v) => `<option value="${esc(v)}" ${v === actuelle ? "selected" : ""}>${esc(libelle(v))}</option>`).join("");
  }

  _personneHtml(d) {
    const ps = d.personnes || [];
    if (!ps.length) return `<fieldset><legend>${esc(tr("section_personne"))}</legend><div class="vide">${esc(tr("aucune_personne"))}</div></fieldset>`;
    const p = ps.find((x) => x.entite === this._personne) || (this._config && this._config.personne ? null : ps[0]);
    if (!p) return `<div class="vide">${esc(tr("aucune_personne"))}</div>`;
    const r = p.reglage || { niveau: "", mode: "immediat", objectif: d.defauts.objectif, minutes: d.defauts.minutes, max: d.defauts.max, tables: true };
    const j = p.jour || {};
    const off = this._occupe ? "disabled" : "";
    return `<fieldset><legend>${esc(tr("section_personne"))}</legend>
      ${this._config && this._config.personne ? "" : `<label class="ligne">${esc(tr("pour"))} <select id="personne">${this._options(ps.map((x) => x.entite), p.entite, (e) => (ps.find((x) => x.entite === e) || {}).nom || e)}</select></label>`}
      ${p.reglage ? `<div class="note">${esc(tr("jour", { minutes: j.accorde || 0, series: j.series || 0, gagnees: j.gagnees || 0 }))}</div>` : `<div class="note">${esc(tr("inactif"))}</div>`}
      <div class="grille">
        <label class="champ"><span>${esc(tr("niveau"))}</span><select id="niveau">${this._options(d.niveaux, r.niveau || "cm1", (n) => tr("niv_" + n))}</select></label>
        <label class="champ"><span>${esc(tr("mode"))}</span><select id="mode">${this._options(d.modes, r.mode, (m) => tr("mode_" + m))}</select></label>
        <label class="champ"><span>${esc(tr("objectif"))}</span><input id="objectif" type="number" inputmode="numeric" min="1" max="50" value="${esc(r.objectif)}"></label>
        <label class="champ"><span>${esc(tr("minutes"))}</span><input id="minutes" type="number" inputmode="numeric" min="1" max="240" value="${esc(r.minutes)}"></label>
        <label class="champ"><span>${esc(tr("max"))}</span><input id="max" type="number" inputmode="numeric" min="1" max="720" step="5" value="${esc(r.max)}"></label>
        <label class="champ"><span>${esc(tr("chrono"))}</span><select id="chrono">${this._options(["0", "-1", "10", "15", "20", "25", "30", "45", "60"], String(r.chrono ?? 0),
          (v) => (v === "0" ? tr("chrono_auto") : v === "-1" ? tr("chrono_aucun") : tr("chrono_s", { n: v })))}</select></label>
      </div>
      ${r.mode === "par_bonne" ? `<div class="sous">${esc(tr("par_bonne_aide"))}</div>` : ""}
      <label class="case"><input id="tables" type="checkbox" ${r.tables !== false ? "checked" : ""}> ${esc(tr("tables"))}</label>
      <label class="case"><input id="integree" type="checkbox" ${r.integree !== false ? "checked" : ""}> ${esc(tr("integree", { n: (d.integree || {})[r.niveau || "cm1"] || 0 }))}</label>
      <label class="case"><input id="revision" type="checkbox" ${(r.revision ?? (d.revision_defaut || []).includes(r.niveau)) ? "checked" : ""}> ${esc(tr("revision"))}</label>
      <label class="case"><input id="adaptatif" type="checkbox" ${r.adaptatif !== false ? "checked" : ""}> ${esc(tr("adaptatif"))}</label>
      ${this._defiReglagesHtml(d, p, r)}
      <div class="boutons"><button class="principal" data-action="regler" ${off}>${esc(tr("enregistrer"))}</button>
        ${p.reglage ? `<button class="secondaire" data-action="couper" ${off}>${esc(tr("retirer_reglage"))}</button>` : ""}</div>
    </fieldset>`;
  }

  // 2.5.12.112 : les défis ; leurs réglages ne se montrent que s'ils sont permis.
  _defiReglagesHtml(d, p, r) {
    const themes = (p.defis || []).map((x) => ({ cle: x.theme, libelle: x.theme === "autre" ? tr("theme_autre") : x.theme }));
    return `<label class="case"><input id="defi" type="checkbox" ${r.defi ? "checked" : ""}> ${esc(tr("defi"))}</label>
      <div id="defi_reglages" ${r.defi ? "" : "hidden"}>
        <div class="sous">${esc(tr("defi_aide", d.defi_regles || {}))}</div>
        <div class="grille">
          <label class="champ"><span>${esc(tr("defi_part"))}</span><select id="defi_part">${this._options((d.defi_parts || [2, 3, 4]).map(String), String(r.defi_part || 2), (n) => tr("defi_part_n", { n }))}</select></label>
          <label class="champ"><span>${esc(tr("defi_valeur"))}</span><select id="defi_valeur">${this._options(["2", "1"], String(r.defi_valeur || 2), (n) => tr("defi_valeur_" + n))}</select></label>
          ${themes.length ? `<div class="champ"><span>${esc(tr("defi_exclus"))}</span><vision-choix id="defi_exclus" multiple titre="${esc(tr("defi_exclus"))}"
            options="${esc(JSON.stringify(themes))}" valeurs="${esc(JSON.stringify(r.defi_exclus || []))}"></vision-choix></div>` : ""}
        </div>
      </div>`;
  }

  // 2.5.12.48 : taux de réussite et d'échec, nombre de réponses, par type (thème) et par niveau, et par jour.
  _resultatsHtml(d, personnes) {
    if (!personnes.length) return "";
    const pc = (j, f) => (j + f ? `${trNombre(j / (j + f), { style: "percent" })}` : "—");
    const nomTheme = (t) => (t === "tables" ? tr("theme_tables") : t === "calcul" ? tr("theme_calcul") : t === "autre" ? tr("theme_autre") : t);
    // 2.5.12.76 : les paliers de calcul de la personne, à forcer d'un cran (− / +).
    const off = this._occupe ? "disabled" : "";
    const paliers = (p) => {
      const pal = (p.stats && p.stats.paliers) || p.paliers;
      if (!pal || !p.reglage) return "";
      return `<div class="soustitre">${esc(tr("paliers"))}</div>${["+", "x"].map((e) => `<div class="sous palier">
        <button class="secondaire" data-palier="${esc(p.entite)}" data-echelle="${e}" data-valeur="${pal[e] - 1}" aria-label="${esc(tr("pal_moins"))}" ${pal[e] <= 1 ? "disabled" : off}>−</button>
        <button class="secondaire" data-palier="${esc(p.entite)}" data-echelle="${e}" data-valeur="${pal[e] + 1}" aria-label="${esc(tr("pal_plus"))}" ${pal[e] >= 5 ? "disabled" : off}>+</button>
        ${esc(tr("pal_" + e, { p: pal[e], detail: tr("pal_" + e + "_" + pal[e]) }))}</div>`).join("")}`;
    };
    // 2.5.12.112 : où en est chaque matière, à lancer ou à ramener au niveau (+ / −).
    const defis = (p) => {
      if (!p.reglage || !p.reglage.defi) return "";
      const l = (p.defis || []).filter((x) => !x.exclu);
      if (!l.length) return `<div class="soustitre">${esc(tr("defis"))}</div><div class="sous">${esc(tr("defi_vide"))}</div>`;
      return `<div class="soustitre">${esc(tr("defis"))}</div><div class="defis">${l.map((x) => {
        const theme = nomTheme(x.theme);
        const texte = x.actif && !x.dessus ? tr("defi_etat_revision", { theme })
          : x.actif ? tr("defi_etat_oui", { theme, j: x.defis_justes, n: x.defis })
          : tr("defi_etat_non", { theme, j: x.justes, n: x.reponses });
        return `<div class="sous palier"><button class="secondaire" data-defi="${esc(p.entite)}" data-theme="${esc(x.theme)}" data-actif="${x.actif ? "" : "1"}"
          aria-label="${esc(tr(x.actif ? "defi_arreter" : "defi_lancer", { theme }))}" ${off}>${x.actif ? "−" : "+"}</button>
          <span class="${x.actif ? "en-defi" : ""}">${esc(texte)}${x.temps === null || x.temps === undefined ? "" : ` · ${esc(tr("defi_temps", { s: trNombre(x.temps, { maximumFractionDigits: 0 }) }))}`}</span></div>`;
      }).join("")}</div>`;
    };
    const nomNiveau = (n) => ((d.niveaux || []).includes(n) ? tr("niv_" + n) : tr("niv_inconnu"));
    const barres = (tab, nom) => Object.entries(tab || {}).sort((a, b) => (b[1].justes + b[1].fausses) - (a[1].justes + a[1].fausses))
      .map(([k, v]) => {
        const n = v.justes + v.fausses;
        return `<div class="barre"><span class="lib">${esc(nom(k))}</span>
          <span class="jauge" role="img" aria-label="${esc(tr("res_jour", { date: nom(k), justes: v.justes, fausses: v.fausses }))}"><i class="ok" style="width:${n ? (100 * v.justes) / n : 0}%"></i><i class="ko" style="width:${n ? (100 * v.fausses) / n : 0}%"></i></span>
          <span class="val">${esc(pc(v.justes, v.fausses))} · ${esc(trNombre(n))}</span></div>`;
      }).join("");
    const blocs = personnes.map((p) => {
      const s = p.stats;
      if (!s || !s.tout.total) return `<div class="res"><div class="nom">${esc(p.nom)}</div><div class="vide">${esc(tr("res_aucune"))}</div>${paliers(p)}${defis(p)}</div>`;
      const per = s.periode, auj = s.aujourdhui;
      const haut = Math.max(1, ...s.courbe.map((c) => c.justes + c.fausses));
      const courbe = s.courbe.map((c) => {
        const lib = tr("res_jour", { date: trDate(new Date(c.jour + "T12:00:00"), { day: "numeric", month: "short" }), justes: c.justes, fausses: c.fausses });
        return `<span class="col" title="${esc(lib)}"><i class="ko" style="height:${(100 * c.fausses) / haut}%"></i><i class="ok" style="height:${(100 * c.justes) / haut}%"></i></span>`;
      }).join("");
      return `<div class="res">
        <div class="nom">${esc(p.nom)}${p.reglage ? ` <span class="sous">· ${esc(tr("niv_" + p.reglage.niveau))}</span>` : ""}</div>
        <div class="chiffres"><div><b class="grand ok">${esc(pc(per.justes, per.fausses))}</b><span class="sous">${esc(tr("res_reussite"))}</span></div>
          <div><b class="grand ko">${esc(pc(per.fausses, per.justes))}</b><span class="sous">${esc(tr("res_echec"))}</span></div>
          <div><b class="grand">${esc(trNombre(per.total))}</b><span class="sous">${esc(tr("res_resume", { justes: trNombre(per.justes), fausses: trNombre(per.fausses) }))}</span></div></div>
        <div class="sous">${esc(tr("res_aide", { jours: s.jours }))}</div>
        <div class="sous">${esc(tr("res_aujourdhui", { total: trNombre(auj.total), taux: pc(auj.justes, auj.fausses) }))}
          ${esc(tr("res_tout", { date: s.depuis ? trDate(new Date(s.depuis + "T12:00:00"), { day: "numeric", month: "long" }) : "", total: trNombre(s.tout.total), taux: pc(s.tout.justes, s.tout.fausses) }))}</div>
        ${(s.faibles || []).length ? `<div class="soustitre">${esc(tr("res_faibles"))}</div>${s.faibles.map((f) =>
          `<div class="sous faible">${esc(tr("res_faible", { theme: nomTheme(f.theme), taux: pc(f.justes, f.fausses), n: trNombre(f.justes + f.fausses) }))}</div>`).join("")}` : ""}
        ${paliers(p)}${defis(p)}
        <div class="soustitre">${esc(tr("res_par_jour"))}</div><div class="courbe">${courbe}</div>
        <div class="soustitre">${esc(tr("res_par_theme"))}</div>${barres(per.themes, nomTheme)}
        <div class="soustitre">${esc(tr("res_par_niveau"))}</div>${barres(per.niveaux, nomNiveau)}
      </div>`;
    }).join("");
    if (this._config && this._config.vue === "resultats") return `<div class="resultats">${blocs}</div>`;
    return `<fieldset><legend>${esc(tr("res_titre"))}</legend><div class="resultats">${blocs}</div></fieldset>`;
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
          <div class="sous">${esc(this._cible(q))}${q.theme ? ` · ${esc(q.theme)}` : ""}${(q.faux || []).length ? ` · ${esc(tr("qcm"))} (${esc(q.faux.join(" | "))})` : ""}${q.image ? ` · 🖼 ${esc(q.image)}` : ""}${q.actif === false ? ` · ${esc(tr("mise_de_cote"))}` : ""}</div></div>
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
      <label class="champ"><span>${esc(tr("faux"))}</span><input id="q_faux" type="text" maxlength="600" value="${esc((e.faux || []).join(" | "))}"></label>
      <label class="champ"><span>${esc(tr("theme"))}</span><input id="q_theme" type="text" maxlength="40" value="${esc(e.theme || "")}"></label>
      <label class="champ"><span>${esc(tr("explication"))}</span><input id="q_explication" type="text" maxlength="300" value="${esc(e.explication || "")}"></label>
      <label class="champ"><span>${esc(tr("image"))}${e.image ? ` · ${esc(e.image)}` : ""}</span><input id="q_image" type="file" accept="image/png,image/jpeg"></label>
      ${e.image ? `<div class="petits"><button class="secondaire" data-action="sans_image" ${off}>${esc(tr("image_retirer"))}</button></div>` : ""}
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
      objectif: Number(val("objectif")), minutes: Number(val("minutes")), max: Number(val("max")), tables: r.getElementById("tables").checked,
      integree: r.getElementById("integree").checked, revision: r.getElementById("revision").checked, chrono: Number(val("chrono") || 0),
      adaptatif: r.getElementById("adaptatif").checked, defi: r.getElementById("defi").checked,
      defi_part: Number(val("defi_part")), defi_valeur: Number(val("defi_valeur")),
      ...(exclus && Array.isArray(exclus.valeurs) ? { defi_exclus: exclus.valeurs } : {}) }));
    const defi = r.getElementById("defi"), exclus = r.getElementById("defi_exclus");
    if (defi) defi.addEventListener("change", () => { r.getElementById("defi_reglages").hidden = !defi.checked; });
    r.querySelectorAll("[data-defi]").forEach((b) => b.addEventListener("click", () =>
      this._poster({ op: "defi", personne: b.dataset.defi, theme: b.dataset.theme, actif: !!b.dataset.actif })));
    action("couper", () => this._poster({ op: "regler", personne: this._personne, niveau: "" }));
    // Garde ce qui est tapé dans le formulaire quand l'écran se redessine (envoi d'une image).
    const saisie = () => (this._edition = Object.assign(this._edition || { id: "" }, { question: val("q_texte"),
      reponses: val("q_reponses").split("|").map((x) => x.trim()).filter(Boolean),
      faux: val("q_faux").split("|").map((x) => x.trim()).filter(Boolean), theme: val("q_theme"), explication: val("q_explication"),
      niveaux: [...r.querySelectorAll("[data-niv]")].filter((x) => x.checked).map((x) => x.dataset.niv),
      personnes: [...r.querySelectorAll("[data-pers]")].filter((x) => x.checked).map((x) => x.dataset.pers) }));
    const fichier = r.getElementById("q_image");
    if (fichier) fichier.addEventListener("change", () => {
      const f = fichier.files && fichier.files[0];
      if (!f) return;
      const lecteur = new FileReader();
      lecteur.onload = async () => {
        const e = saisie();
        const res = await this._poster({ op: "image", donnees: String(lecteur.result || "") }, () => tr("image_ok"));
        if (res && res.nom) { e.image = res.nom; this._edition = e; }
        this._rendre();
      };
      lecteur.readAsDataURL(f);
    });
    action("sans_image", () => { const e = saisie(); e.image = ""; this._edition = e; this._rendre(); });
    action("question", async () => {
      const e = saisie();
      const corps = { op: "ajouter", question: e.question, reponses: e.reponses, faux: e.faux, theme: e.theme, explication: e.explication || "", image: e.image || "",
        niveaux: e.niveaux, personnes: e.personnes };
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
    r.querySelectorAll("[data-palier]").forEach((b) => b.addEventListener("click", () =>
      this._poster({ op: "palier", personne: b.dataset.palier, echelle: b.dataset.echelle, palier: Number(b.dataset.valeur) })));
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
      .champ { display: grid; grid-template-columns: minmax(0, 1fr); gap: 4px; margin-top: 8px; min-width: 0; } .champ span { font-size: 13px; color: var(--secondary-text-color); }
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
      .vide { color: var(--secondary-text-color); padding: 8px 0; }
      .resultats { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 16px; }
      .res { min-width: 0; }
      .nom { font-weight: 600; font-size: 16px; margin: 4px 0 8px; }
      .chiffres { display: flex; gap: 18px; flex-wrap: wrap; margin-bottom: 6px; }
      .chiffres div { display: grid; }
      .grand { font-size: 26px; line-height: 1.1; }
      b.ok { color: var(--success-color, #2e7d32); } b.ko { color: var(--error-color, #c62828); }
      .soustitre { font-size: 13px; font-weight: 600; margin: 12px 0 4px; }
      .barre { display: grid; grid-template-columns: minmax(80px, 34%) 1fr 84px; gap: 8px; align-items: center; font-size: 13px; margin: 3px 0; }
      .lib { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
      .val { color: var(--secondary-text-color); white-space: nowrap; text-align: right; }
      .defis { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 4px 12px; }
      .defis .palier { display: flex; align-items: center; gap: 8px; min-width: 0; }
      .defis button { flex: none; min-width: 44px; padding: 4px 10px; } .en-defi { color: var(--primary-text-color); font-weight: 600; }
      .jauge { display: flex; height: 10px; border-radius: 5px; overflow: hidden; background: var(--divider-color); }
      .jauge i.ok, .col i.ok { background: var(--success-color, #2e7d32); } .jauge i.ko, .col i.ko { background: var(--error-color, #c62828); }
      .courbe { display: flex; align-items: flex-end; gap: 2px; height: 56px; border-bottom: 1px solid var(--divider-color); }
      .col { flex: 1; height: 100%; display: flex; flex-direction: column-reverse; min-width: 2px; }
      .col i { display: block; }`;
  }
}

if (!customElements.get("vision-questions-card")) customElements.define("vision-questions-card", VisionQuestionsCard);
window.customCards = window.customCards || [];
window.customCards.push({ type: "vision-questions-card", name: tr("carte_nom"), description: tr("carte_description") });
window.customCards.push({ type: "vision-questions-card", name: tr("res_nom"), description: tr("res_description"), preview: false });

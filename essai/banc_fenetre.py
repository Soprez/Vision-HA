"""Banc d'essai de la fenêtre Vision du PC : la fenêtre sortie de l'agent, avec des données inventées, qui se photographie
page par page hors de l'écran puis sort. Rien n'est envoyé : ni agent, ni Home Assistant, ni Windows Hello (simulé).

    python essai/banc_fenetre.py <dossier de sortie> [dossier d'un tour : 00.jpg…, tour.json]
puis, sur un PC Windows, dans ce dossier :
    powershell -STA -ExecutionPolicy Bypass -File fenetre.ps1 -Dossier <dossier de sortie>\\essai-session
Les images : essai-session\\photo-*.png ; le journal : essai-session\\essai.log.
"""
from __future__ import annotations

import base64
import json
import math
import pathlib
import re
import sys
import time

AGENT = pathlib.Path(__file__).parents[1] / "custom_components/pc_parental/client/ha-parental-agent.ps1"
FONCTIONS = ("ConvertTo-Dico", "Initialize-Langues", "Set-Langue", "T", "Tn", "Format-Heure")
FIN = "if ($Depart) { $script:Page = $Depart; Montrer }"

BANC = r'''
# ---- Banc d'essai
$tray.Visible = $false; $script:Deverrouille = $true
$script:HelloLa = $false; $script:HelloOui = $true; $script:HelloVus = 0
function HelloDisponible() { return $script:HelloLa }
function HelloDemander([string]$pourquoi) { $script:HelloVus++; return $script:HelloOui }
$script:EspaceTic.Stop(); $horloge.Stop()
$script:W.WindowStartupLocation = 'Manual'; $script:W.Left = -4000; $script:W.Top = 0; $script:W.ShowActivated = $false; $script:W.ShowInTaskbar = $false
$journal = Join-Path $script:Dossier 'essai.log'; 'debut' | Set-Content $journal
$script:Rates = 0
function Verifier([string]$quoi, $obtenu, $attendu) {
    if ("$obtenu" -eq "$attendu") { "ok    $quoi" | Add-Content $journal } else { $script:Rates++; "RATE  $quoi : obtenu « $obtenu », attendu « $attendu »" | Add-Content $journal }
}
function Photo([string]$nom) {
    $script:W.Dispatcher.Invoke([action]{}, [System.Windows.Threading.DispatcherPriority]::ContextIdle)
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$script:W.ActualWidth, [int]$script:W.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($script:W.Content)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [System.IO.File]::Create((Join-Path $script:Dossier "photo-$nom.png")); $enc.Save($fs); $fs.Close()
    $sv = $script:Contenu.Parent
    "photo $nom : hauteur $([int]$script:Contenu.ActualHeight) pour $([int]$sv.ViewportHeight) visibles" | Add-Content $journal
}
function Boutons($racine) {
    if ($null -eq $racine) { return }
    if ($racine -is [System.Windows.Controls.Primitives.ButtonBase]) { $racine; return }
    if ($racine -is [System.Windows.Controls.Panel]) { foreach ($e in $racine.Children) { Boutons $e } }
    elseif ($racine -is [System.Windows.Controls.Decorator]) { Boutons $racine.Child }
    elseif ($racine -is [System.Windows.Controls.ContentControl]) { Boutons $racine.Content }
}
function Cliquer([string]$debut) {
    $b = @(Boutons $script:Contenu | Where-Object { $x = $_.Content; if ($x -is [System.Windows.Controls.TextBlock]) { $x = $x.Text }; ([string]$x).StartsWith($debut) })[0]
    if ($null -eq $b) { $script:Rates++; "RATE  bouton introuvable : $debut" | Add-Content $journal; return }
    $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
}
function Patienter([int]$ms) {
    # Laisse vivre la fenêtre : minuteries, vidéo.
    $cadre = New-Object System.Windows.Threading.DispatcherFrame; $m = New-Object System.Windows.Threading.DispatcherTimer; $m.Interval = [TimeSpan]::FromMilliseconds($ms)
    $script:Attente = $cadre; $m.Add_Tick({ param($s, $e) $s.Stop(); $script:Attente.Continue = $false }); $m.Start(); [System.Windows.Threading.Dispatcher]::PushFrame($cadre)
}
function Deposes([string]$dossier, [string]$filtre) {
    foreach ($f in @(Get-ChildItem -Path $dossier -Filter $filtre | Sort-Object Name)) { (Get-Content $f.FullName -Raw -Encoding UTF8).Trim() | ConvertFrom-Json; Remove-Item $f.FullName -Force }
}
function NomsOnglets() { return (@($script:Onglets.Children | ForEach-Object { [string]$_.Tag }) -join ',') }
$gestion = $script:PlanDossier
try {
    $script:Page = 'maison'; $script:W.Show(); Patienter 500; Rafraichir; PlanArriver
    Verifier 'onglets du gestionnaire' (NomsOnglets) 'maison,supervision,pc,ecole,tableau,reglages'
    Photo '01-plan'
    $script:PlanTrajet = $null; PlanTourner 9; Photo '02a-plan-tourne'; PlanLancer; Verifier 'rejoint une vue nette' (@($script:PlanN.nettes) -contains (TourBoucle ([int]$script:PlanTrajet.vers) ([int]$script:PlanN.images))) 'True'; PlanArriver
    $script:PlanPiece = 'salon'; Rafraichir; Verifier 'un mouvement vers la pièce' ($null -ne $script:PlanTrajet) 'True'; Patienter 900; Verifier 'arrivé' "$($null -eq $script:PlanTrajet) $($script:PlanVue.z)" 'True 2.1'; Photo '02-plan-salon-de-pres'
    Cliquer (T 'espace.g_eteindre'); $g = @(Deposes $gestion 'geste-*.json')
    Verifier 'un geste déposé' $g.Count 1; Verifier 'le bon geste' ($g[0].geste + ' ' + $g[0].appareil) 'eteindre aaaaaaaaaa'
    Cliquer '+'; Cliquer '+'; Verifier 'consigne en attente' $script:PlanVoulu.v 21
    Verifier 'rien envoyé tant qu''on appuie' @(Deposes $gestion 'geste-*.json').Count 0
    $script:PlanVoulu.a = (Get-Date).AddSeconds(-1); $script:PlanLireA = Get-Date; PlanTic; $g = @(Deposes $gestion 'geste-*.json')
    Verifier 'un seul réglage part' "$($g.Count) $($g[0].geste) $($g[0].valeur)" '1 consigne 21'
    Cliquer 'Étage'; Verifier 'niveau changé' "$($script:PlanNiveau) $($script:EspaceOnglet)" 'vue-2 plan'; Photo '03-niveau-sans-image'
    $script:EspaceOnglet = 'piece'; Rafraichir; Photo '04-ma-piece'
    $script:EspaceOnglet = 'commande'; Rafraichir; Photo '05-commande'
    $script:Page = 'supervision'; Rafraichir; Photo '06-suivi'
    $script:SuperOnglet = 'resultats'; Rafraichir; Photo '07-resultats'
    $script:Page = 'ecole'; Rafraichir; Photo '08-questions'
    Cliquer '56'; $g = @(Deposes $script:Dossier 'espace-*.json')
    Verifier 'réponse déposée' "$($g[0].geste) $($g[0].op) $($g[0].jeton) $($g[0].reponse)" 'question repondre j1 56'
    foreach ($o in 'notes', 'devoirs', 'a_faire') { $script:EcoleOnglet = $o; Rafraichir; Photo "09-$o" }
    # Une caméra : le direct demandé, les images reçues d'un petit serveur, en grand puis en pause.
    $script:Page = 'maison'; $script:EspaceOnglet = 'plan:vue-3'; [void](Deposes $gestion 'geste-*.json'); Rafraichir; $g = @(Deposes $gestion 'geste-*.json')
    Verifier 'direct demandé, sans la caméra muette' "$($g.Count) $($g[0].geste) $($g[0].appareil)" '1 direct 0000000001,0000000002,0000000003'; Photo '03b-cameras-attente'
    Rafraichir; Verifier 'pas redemandé quand la page se refait' @(Deposes $gestion 'geste-*.json').Count 0
    $jpg = $null; try { $jpg = [Convert]::FromBase64String([IO.File]::ReadAllText((Join-Path $gestion 'plan-vue-1-00.txt'))) } catch { }
    if ($null -ne $jpg) {
        $ecoute = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0; $ecoute.Start(); $port = $ecoute.LocalEndpoint.Port
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript({ param($ecoute, $jpg, $cles, $n) $cl = $ecoute.AcceptTcpClient(); $s = $cl.GetStream(); $b = New-Object byte[] 4096; $lu = $s.Read($b, 0, 4096)
            $h = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nConnection: close`r`n`r`n"); $s.Write($h, 0, $h.Length)
            for ($i = 0; $i -lt $n; $i++) { foreach ($c in $cles) { $l = $(if ($c -eq '0000000003') { 0 } else { $jpg.Length }); $h = [Text.Encoding]::ASCII.GetBytes("$c $l`n"); $s.Write($h, 0, $h.Length); if ($l) { $s.Write($jpg, 0, $l) } }; Start-Sleep -Milliseconds 150 }
            $cl.Close(); return [Text.Encoding]::ASCII.GetString($b, 0, $lu) }).AddArgument($ecoute).AddArgument($jpg).AddArgument(@('0000000001', '0000000002', '0000000003')).AddArgument(20)
        $fait = $ps.BeginInvoke()
        [IO.File]::WriteAllText((Join-Path $gestion 'direct.json'), (@{ t = $script:Direct.t; ok = $true; jeton = 'jeton-essai'; adresse = "http://127.0.0.1:$port/x"; sans_controle = $false } | ConvertTo-Json -Compress))
        Patienter 2000; Verifier 'direct reçu' "$($script:Direct.etat) $($script:Direct.images.Count) $($script:Direct.muettes['0000000003'])" 'direct 2 True'; Photo '03c-cameras'
        for ($k = 0; $k -lt 40 -and $script:Direct.etat -eq 'direct'; $k++) { Patienter 200 }; Verifier 'fin du direct dite' $script:Direct.etat 'fin'; Photo '03d-cameras-pause'
        Verifier 'jeton dans un en-tête' ((@($ps.EndInvoke($fait)) -join '') -match 'X-Vision-Direct: jeton-essai') 'True'; $ecoute.Stop(); $rs.Close()
    }
    [void](Deposes $gestion 'geste-*.json'); $script:PlanCamera = '0000000002'; Rafraichir; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'une seule en grand' "$($g[-1].geste) $($g[-1].appareil)" 'direct 0000000002'; Photo '03e-camera-grande'
    Cliquer ([string][char]0x2190); Verifier 'retour au niveau' $script:PlanCamera ''
    $script:EspaceOnglet = 'plan:vue-4'; Rafraichir; Photo '03f-cameras-sans-plan'
    $script:EspaceOnglet = 'plan:vue-1'; Rafraichir; Verifier 'niveau quitté : direct coupé' ($null -eq $script:Direct) 'True'
    $script:Page = 'tableau'; Rafraichir; Photo '10-tableau'
    [void](Deposes $gestion 'geste-*.json'); Cliquer 'Absent'; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'mode demandé' "$($g[0].geste) $($g[0].option)" 'mode Absent'
    Cliquer '+'; Verifier 'chauffage voulu' "$($script:PlanVoulu.cle) $($script:PlanVoulu.v)" '0000000000 19.5'; $script:PlanVoulu = $null
    Cliquer 'Jardin'; Verifier 'une caméra' $script:FilmCamera 'Jardin'; Cliquer ([string][char]0x203A); Verifier 'page suivante' $script:FilmPage 1; Photo '10b-tableau-jardin'
    [void](Deposes $gestion 'geste-*.json'); FilmOuvrir $script:Tableau.enregistrements.liste[1]; $g = @(Deposes $gestion 'geste-*.json'); Photo '10c-video-attente'
    Verifier 'vidéo demandée' "$($g[0].geste) $($g[0].appareil) $($g[0].t -eq $script:Film.t)" 'video 000000001f True'
    $video = Join-Path $script:Dossier 'essai.mp4'
    if (Test-Path $video) {
        Copy-Item $video (Join-Path $gestion "film-$($script:Film.t).mp4")
        $script:Tableau | Add-Member film ([pscustomobject]@{ t = $script:Film.t; ok = $true }) -Force; FilmSuivre; Rafraichir; for ($k = 0; $k -lt 40 -and -not $script:Film.media.HasVideo; $k++) { Patienter 250 }; "      vidéo ouverte après $k quarts de seconde" | Add-Content $journal; Patienter 1200; FilmTic
        Verifier 'la vidéo joue' "$($script:Film.etat) $($script:Film.media.HasVideo) $($script:Film.media.Position.TotalSeconds -gt 0.5)" 'pret True True'; Photo '10d-video'
        $avant = $script:Film.media.Position; Rafraichir; Patienter 400; Verifier 'elle continue quand la page se refait' ($script:Film.media.Position -gt $avant) 'True'
    }
    FilmFermer; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'quittée' "$($null -eq $script:Film) $($g[-1].geste)" 'True videofin'
    # Une vidéo qui ne vient pas : l'aperçu est demandé, puis on le dit.
    FilmOuvrir $script:Tableau.enregistrements.liste[1]; FilmRate; Verifier 'aperçu demandé' "$($script:Film.leger) $($script:Film.etat)" 'True attente'; FilmRate; Verifier 'puis dit' $script:Film.etat 'echec'; Photo '10e-video-echec'; FilmFermer; [void](Deposes $gestion 'geste-*.json')
    # Les pages de Home Assistant.
    Cliquer 'Chaudière'; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'page demandée' "$($g[-1].geste) $($g[-1].option) $($g[-1].page)" 'lire tableau chaudiere'; Photo '20-page'
    Cliquer '+'; Cliquer '+'; Verifier 'réglage en attente' "$($script:PageVoulu.geste) $($script:PageVoulu.n) $(@(Deposes $gestion 'geste-*.json').Count)" 'nombre 1.4 0'
    $script:PageVoulu.a = (Get-Date).AddSeconds(-2); TableauTic; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'un seul part' "$($g.Count) $($g[0].geste) $($g[0].valeur) $($g[0].page) $($g[0].vue)" '1 nombre 1.4 chaudiere reglages'
    Cliquer 'Eau chaude seule'; Photo '21-page-choix'; Cliquer 'Arrêt'; $g = @(Deposes $gestion 'geste-*.json'); Verifier 'choix' "$($g[0].geste) $($g[0].option)" 'choisir Arrêt'
    $b = @(Boutons $script:Contenu | Where-Object { $_ -is [System.Windows.Controls.Primitives.ToggleButton] }); $b[1].IsChecked = $true; $b[1].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    Verifier 'confirmation demandée' @(Deposes $gestion 'geste-*.json').Count 0; Photo '22-page-confirmer'; Cliquer (T 'page.confirmer'); $g = @(Deposes $gestion 'geste-*.json'); Verifier 'confirmé' "$($g[0].geste) $($g[0].valeur)" 'basculer 1'
    Cliquer 'Piscine'; Verifier 'autre page : attend' @(Boutons $script:Contenu | Where-Object { [string]$_.Content -like 'Cuve*' }).Count 0
    $script:TableauOnglet = 'page:chaudiere'
    # Toutes les tailles : rien ne dépasse de la place libre, sauf une longue page de réglages.
    foreach ($taille in @(@(760, 560), @(1366, 768), @(1920, 1080), @(2560, 1440))) {
        $script:W.Width = $taille[0]; $script:W.Height = $taille[1]; Patienter 400
        foreach ($quoi in 'plan', 'piece', 'cameras', 'tableau', 'page') {
            $script:Page = $(if ('tableau', 'page' -contains $quoi) { 'tableau' } else { 'maison' }); $script:TableauOnglet = $(if ($quoi -eq 'page') { 'page:chaudiere' } else { 'essentiel' })
            $script:EspaceOnglet = $(if ($quoi -eq 'cameras') { 'plan:vue-3' } else { 'plan:vue-1' }); if ($quoi -ne 'piece') { $script:PlanPiece = '' }; Rafraichir; if ($quoi -eq 'piece') { $script:PlanPiece = 'salon'; Rafraichir; PlanArriver }
            Photo "30-$($taille[0])-$quoi"; $sv = $script:Contenu.Parent
            if ($quoi -ne 'page') { Verifier "$($taille[0]) $quoi : sans défiler" ($script:Contenu.ActualHeight -le $sv.ViewportHeight + 1) 'True' }
        }
    }
    DirectTaire; [void](Deposes $gestion 'geste-*.json'); $script:PlanPiece = ''; $script:W.Width = 940; $script:W.Height = 780; Patienter 300; $script:TableauOnglet = 'essentiel'
    $script:Page = 'pc'; Rafraichir; Photo '11-ce-pc'
    $script:Page = 'reglages'; Rafraichir; Photo '12-reglages'

    # Windows Hello : la gestion est fermée, s'ouvre, se referme seule, et se redemande pour accorder.
    $script:HelloLa = $true; $script:LieuVu = $false; $script:Page = 'maison'; Rafraichir
    Verifier 'fermée : sa pièce d''abord' $script:EspaceOnglet 'piece'
    $script:EspaceOnglet = 'plan'; Rafraichir; Photo '13-plan-ferme'
    Verifier 'fermée : aucune pièce montrée' @(Boutons $script:Contenu | Where-Object { [string]$_.Content -like 'Cuisine*' }).Count 0
    $script:Page = 'supervision'; $script:SuperOnglet = 'suivi'; $script:Vue = @{ type = 'personne'; personne = 'person.lea' }; Rafraichir; Photo '14-supervision-fermee'
    Verifier 'fermée : la fiche aussi' ($null -eq $script:Vue) 'True'
    Cliquer (T 'verrou.bouton_hello'); Verifier 'ouverte par Windows Hello' (GestionOuverte) 'True'; Photo '15-supervision-ouverte'
    [void](Deposes $gestion 'action-*.json'); $script:HelloVus = 0; $script:HelloOui = $false
    Cliquer (T 'maison.bouton_1h'); Verifier 'accord refusé par Windows Hello' "$($script:HelloVus) $(@(Deposes $gestion 'action-*.json').Count)" '1 0'
    $script:HelloOui = $true; Cliquer (T 'maison.bouton_1h'); $g = @(Deposes $gestion 'action-*.json'); Verifier 'accord donné' "$($g.Count) $($g[0].action) $($g[0].decision)" '1 acces temporaire'
    $script:HelloVus = 0; Rafraichir; Cliquer (T 'maison.bouton_refuser'); Verifier 'refuser ne demande rien' "$($script:HelloVus) $(@(Deposes $gestion 'action-*.json').Count)" '0 1'
    $script:GestionJusqua = (Get-Date).AddSeconds(-1); Verifier 'refermée après le délai' (GestionOuverte) 'False'

    # Une adresse posée dans le dossier ouvert à tous ne sert jamais.
    Remove-Item (Join-Path $gestion 'plan.json') -Force; Remove-Item (Join-Path $script:Dossier 'maison.json') -Force
    $script:HelloLa = $false; $script:Page = 'maison'; $script:LieuVu = $false; Rafraichir
    Verifier 'sans gestion' (NomsOnglets) 'maison,pc,ecole,reglages'; Photo '16-demandeur'
    if ($script:Rates) { "$($script:Rates) échec(s)" | Add-Content $journal } else { 'tout est bon' | Add-Content $journal }
} catch { ('ERREUR: ' + $_ + ' @ ' + $_.ScriptStackTrace) | Add-Content $journal }
$script:W.Hide(); $tray.Dispose()
exit 0
'''


def _entre(texte: str, debut: str, fin: str) -> str:
    a = texte.index(debut) + len(debut)
    return texte[a:texte.index(fin, a)]


def _reponses(j, f, t):
    return {"aujourdhui": {"justes": j, "fausses": f, "total": j + f, "taux": round(100 * j / (j + f)) if j + f else None},
            "periode": {"justes": 84 + t, "fausses": 21, "total": 105 + t, "taux": round(100 * (84 + t) / (105 + t))},
            "courbe": [{"jour": f"2026-01-{d:02d}", "justes": (d * 5 + t) % 13, "fausses": (d * 3) % 5} for d in range(5, 12)],
            "themes": [{"nom": n, "justes": a, "fausses": b} for n, a, b in
                       (("Tables", 40, 4), ("Français", 22, 9), ("Histoire", 12, 5), ("Anglais", 10, 3))]}


def donnees(tour: pathlib.Path | None, racine: pathlib.Path) -> None:
    session, gestion = racine / "essai-session", racine / "essai-gestion"
    for d in (session, gestion):
        d.mkdir(parents=True, exist_ok=True)

    def poser(d, nom, o):
        (d / nom).write_text(json.dumps(o, ensure_ascii=False), encoding="utf-8")

    onglets = [("maison", "Chez nous", ["plan", "piece", "commande"]),
               ("supervision", "Supervision", ["demandes", "taches", "personnes", "resultats"]), ("pc", "Ce PC", []),
               ("ecole", "École", ["questions", "resultats", "notes", "devoirs", "a_faire"]), ("tableau", "Tableau de bord", ["mode", "chauffage", "enregistrements", "pages", "lien"])]
    poser(session, "etat.json", {"ferme": False, "texte": "Accès ouvert", "lieu": "Chez nous", "decideur": True, "fenetre": {
        "hello": True, "minutes": 15, "tableau": "/lovelace", "onglets": [{"id": i, "nom": n, "blocs": b} for i, n, b in onglets]}})

    def app(cle, nom, genre, allume, gestes, **x):
        return {"cle": cle * 10, "nom": nom, "la": True, "genre": genre, "allume": allume, "gestes": gestes, **x}

    salon = [app("a", "Lampadaire", "lampe", True, ["allumer", "eteindre"]),
             app("b", "Radiateur", "chauffage", True, ["consigne"], mesure=19.4, consigne=20.0, min=5, max=25),
             app("c", "Télé", "lecteur", True, ["eteindre", "moins", "muet", "plus", "lecture"]),
             app("d", "Volet", "volet", False, ["ouvrir", "fermer"]), {**app("e", "Guirlande", "prise", False, []), "la": False}]
    noms = {"salon": "Salon", "chambre": "Chambre", "bureau": "Bureau", "entree": "Entrée", "cuisine": "Cuisine"}
    pieces = [{"id": k, "nom": n, "temperature": 19.4 - i * 0.6 if k != "entree" else None, "allumees": int(i == 0), "ecrans": 0,
               "appareils": salon if k == "salon" else [], "x": 10 + 18 * i, "y": 50} for i, (k, n) in enumerate(noms.items())]
    pieces[2].update(allumees=0, ecrans=1, appareils=[{**app("f", "Ordinateur", "ecran", True, [])}, {**app("0", "Fenêtre", "contact", True, [])}])
    niveau = {"id": "vue-1", "nom": "Rez-de-chaussée", "pieces": pieces, "cameras": []}
    images: list[pathlib.Path] = []
    if tour is not None:
        images = sorted((f for f in tour.glob("*.jpg") if f.stem.isdigit()), key=lambda f: int(f.stem))
        reglage = json.loads((tour / "tour.json").read_text())
        nettes = {int(i): tour / f"net-{k}.jpg" for i, k in (reglage.get("nettes") or {}).items()}
        for i, f in nettes.items():
            (gestion / f"plan-vue-1-net-{i}.txt").write_text(base64.b64encode(f.read_bytes()).decode())
        places = {k: v for k, v in zip(noms, reglage["pieces"].values())}
        for i, f in enumerate(images):
            (gestion / f"plan-vue-1-{i:02d}.txt").write_text(base64.b64encode(f.read_bytes()).decode())
        poser(gestion, "plan-vue-1-tour.json", places)
        niveau.update(images=len(images), tour=True, nettes=list(nettes), version="v1", prete=True)
    autre = {"id": "vue-2", "nom": "Étage", "prete": False, "pieces": [{**p, "id": p["id"] + "2"} for p in pieces[1:]]}
    dehors = {"id": "vue-3", "nom": "Extérieur", "prete": False, "pieces": [], "cameras": [
        {"cle": f"{i:010x}", "nom": n, "la": i != 4, "vu": i == 1} for i, n in ((1, "Jardin"), (2, "Allée nord"), (3, "Terrasse"), (4, "Cour"))]}
    if images:
        for f in list(gestion.glob("plan-vue-1-*")):
            (gestion / f.name.replace("vue-1", "vue-3")).write_bytes(f.read_bytes())
        dehors.update({k: niveau[k] for k in ("images", "tour", "nettes", "version", "prete")})
    sans = {"id": "vue-4", "nom": "Parking", "prete": False, "pieces": [], "cameras": [{"cle": f"{i:010x}", "nom": n, "la": True, "vu": False} for i, n in ((5, "Portail"), (6, "Rampe"))]}
    poser(gestion, "plan.json", {"tableau": "https://exemple.test/lovelace", "hello": True, "minutes": 15, "niveaux": [niveau, autre, dehors, sans], "retour": None,
                               "pages": [{"id": "chaudiere", "nom": "Chaudière"}, {"id": "piscine", "nom": "Piscine"}]})

    # Le tableau de bord : le mode, six chauffages dont un injoignable, trente passages devant deux caméras.
    chauffages = [{**salon[1], "cle": f"{i:010x}", "piece": n, "mesure": 18.5 + i / 2, "consigne": 19 + i % 3, "allume": i % 2 == 0, "la": i != 5}
                  for i, n in enumerate([*noms.values(), "Couloir"])]
    films = [{"cle": f"{i:09x}f", "camera": ("Jardin", "Allée nord")[i % 2], "debut": int(time.time()) - 5400 * i, "duree": 6 + i * 7 % 90 if i else 0,
              "objets": ("Personne", "Voiture", "Personne, Chien")[i % 3], "alerte": i % 3 == 0, "image": i != 2} for i in range(30)]
    poser(gestion, "tableau.json", {"mode": {"nom": "Mode du lieu", "options": ["Normal", "Absent", "Retour"], "choisi": "Normal", "la": True, "piloter": True},
                                    "chauffage": chauffages, "pages": [{"id": "chaudiere", "nom": "Chaudière"}, {"id": "piscine", "nom": "Piscine"}], "enregistrements": {"jours": 7, "liste": films}, "film": None, "retour": None})
    def l(genre, nom, **x):
        return {"genre": genre, "cle": f"{abs(hash(nom)) % 16**10:010x}", "nom": nom, "la": True, "allume": False, "valeur": "", **x}

    def points(n, base, ampl, pas=900):
        return [[int(time.time()) - pas * (n - i), round(base + ampl * math.sin(i / 7), 2)] for i in range(n)]

    poser(gestion, "page.json", {"id": "chaudiere", "titre": "Chaudière", "vue": "reglages", "autres": 2, "vues": [
        {"id": i, "nom": n} for i, n in (("apercu", "Aperçu"), ("reglages", "Réglages chaudière"), ("cuve", "Cuve"), ("historique", "Historique"))],
        "sections": [
            {"titre": "État", "lignes": [{"genre": "note", "texte": "Tout va bien.\nDernière chauffe il y a 20 minutes."}, l("valeur", "Brûleur", valeur="Allumé", allume=True),
                l("valeur", "Départ des radiateurs", valeur="48,2\u00a0°C"), l("valeur", "Niveau de la cuve", valeur="1\u202f240\u00a0L", part=0.62),
                l("valeur", "Statut", valeur="Chauffage et eau chaude, rythme de jour jusqu'à 22 h 00"), l("valeur", "Sonde", la=False)]},
            {"titre": "Réglages", "lignes": [l("choix", "Mode de chauffage", options=["Arrêt", "Eau chaude seule", "Chauffage et eau chaude"], choisi="Eau chaude seule"),
                l("nombre", "Pente de la courbe", n=1.2, min=0.2, max=3.5, pas=0.1, unite=""), l("nombre", "Consigne eau chaude", n=50, min=10, max=60, pas=1, unite="°C"),
                l("bascule", "Pente automatique", allume=True), l("bascule", "Marche forcée", confirmer=True), l("bouton", "Relancer le brûleur"),
                l("consigne", "Confort", n=20, min=5, max=25, pas=0.5, unite="°", mesure=19.4)]},
            {"titre": "Températures", "lignes": [{"genre": "courbe", "titre": "Vingt-quatre heures", "heures": 24, "barres": False, "vide": False, "series": [
                {"nom": "Départ", "unite": "°C", "points": points(96, 45, 9)}, {"nom": "Dehors", "unite": "°C", "points": points(96, 6, 3)}, {"nom": "Cuve", "unite": "%", "points": points(96, 62, 1)}]}]},
            {"titre": "Consommation", "lignes": [{"genre": "courbe", "titre": "Par jour", "heures": 720, "barres": True, "vide": False, "series": [{"nom": "Fioul", "unite": "L", "points": points(30, 9, 5, 86400)}]},
                l("titre", "x", texte="Cumul"), l("valeur", "Ce mois-ci", valeur="212\u00a0L")]}]})
    if images:
        for i, f in enumerate(films[:12]):
            if f["image"]:
                (gestion / f"vign-{f['cle']}.txt").write_text(base64.b64encode(images[i * 7 % len(images)].read_bytes()).decode())

    def pc(i, nom, qui, ouvert, android=False):
        return {"id": i, "nom": nom, "personne": qui, "en_ligne": True, "verrouille": not ouvert, "android": android, "focus": "Navigateur"}

    gens = [("person.alix", "Alix"), ("person.lea", "Léa"), ("person.tom", "Tom"), ("person.zoe", "Zoé")]
    poser(session, "maison.json", {"ok": True, "lieu": "Chez nous",
        "demandes": [{"pc": "p1", "id": "d1", "prenom": "Léa", "libelle": "jeu.exe", "genre": "apps", "motif": "avec Tom", "duree": "1h"}],
        "taches": {"liste": [{"id": "t1", "texte": "Ranger"}]},
        "personnes": [{"entite": e, "prenom": n, "appareils": [f"p{i}", f"q{i}"]} for i, (e, n) in enumerate(gens)],
        "maison": [{"entite": e, "prenom": n} for e, n in gens],
        "appareils": [x for i, (e, n) in enumerate(gens) for x in (pc(f"p{i}", f"PC {n}", e, i % 2 == 0), pc(f"q{i}", f"Téléphone {n}", e, True, True))],
        "resultats": {e: _reponses(8 - i, 2 + i, i) for i, (e, n) in enumerate(gens[1:])}})
    poser(session, "fermes.json", {"apps": [{"nom": "jeu", "raison": "Jeux"}], "sites": [], "recents": []})
    tv = {**salon[2], "genre": "tele", "gestes": ["eteindre", "haut", "bas", "gauche", "droite", "ok", "retour", "accueil", "plus", "moins", "muet"], "volume": 30}
    poser(session, "espace.json", {"personne": {"piece": "Bureau", "vue": None, "appareils": [{**salon[0], "gestes": ["allumer", "eteindre"]}, tv],
        "chauffage": {"mesure": 19.1, "consigne": 20, "prevu": 20, "min": 18, "max": 22, "reglable": True, "chauffe": True},
        "notes": {"moyenne": 14.2, "liste": [{"date": "2026-01-08", "matiere": "Maths", "note": "15/20", "classe": "12,1", "sujet": "Fractions"}]},
        "devoirs": [{"date": "2026-01-12", "matiere": "Histoire", "texte": "Lire la page 42.", "fait": False}, {"date": "2026-01-13", "matiere": "Anglais", "texte": "Verbes irréguliers.", "fait": True}],
        "a_faire": [{"id": "t1", "texte": "Ranger le bureau", "attente": False}], "resultats": _reponses(8, 2, 0)}, "retour": None,
        "entrainement": {"t": "1", "ok": True, "texte": "", "juste": False, "attendu": "Paris", "explication": "Paris est la capitale de la France.",
                         "serie": {"bonnes": 4, "erreurs": 1, "question": {"jeton": "j1", "texte": "7 × 8 = ?", "theme": "Tables", "choix": ["54", "56", "63", "64"]}}}})


def script() -> str:
    agent = AGENT.read_text(encoding="utf-8-sig").replace("\r\n", "\n")
    langues = {f.stem: json.loads(f.read_text(encoding="utf-8")) for f in sorted((AGENT.parent / "langues").glob("*.json"))}
    b64 = base64.b64encode(json.dumps(langues, ensure_ascii=False).encode()).decode()
    fonctions = "\n".join(re.search(rf"^function {f} \{{\n.*?^\}}\n", agent, re.S | re.M).group(0) for f in FONCTIONS)
    preambule = (f"$script:LanguesB64 = '{b64}'\n{fonctions}\nInitialize-Langues -Json "
                 "([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($script:LanguesB64)))\nSet-Langue -Langue 'fr-FR'\n")
    fenetre = _entre(agent, "$script:TraySource = @'\n", "\n'@\n").replace("# @@LANGUE@@", preambule)
    fenetre = fenetre.replace("# @@TOUR@@", _entre(agent, "$script:TourSource = @'\n", "\n'@\n")).replace("'Local\\VisionTray'", "'Local\\VisionTrayEssai'")
    assert fenetre.count(FIN) == 1
    return fenetre[:fenetre.index(FIN)] + BANC


if __name__ == "__main__":
    sortie = pathlib.Path(sys.argv[1])
    donnees(pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else None, sortie)
    (sortie / "fenetre.ps1").write_text(script(), encoding="utf-8-sig", newline="\r\n")

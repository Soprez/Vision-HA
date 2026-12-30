<#
    Le plan de la fenêtre d'un Décideur, côté agent : ce qui est posé dans le dossier de gestion, qui peut le lire, et ce
    que ses gestes envoient. Sans Home Assistant (simulé), sans droits d'administrateur, dans le dossier temporaire.

    powershell -NoProfile -ExecutionPolicy Bypass -File plan_agent_essai.ps1 -Agent <ha-parental-agent.ps1>
#>
param([Parameter(Mandatory)][string]$Agent)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$bac = Join-Path $env:TEMP ('vision-plan-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$script:SondeDir = Join-Path $bac 'HAParental-session'; $script:GestionDir = Join-Path $bac 'HAParental-gestion'
New-Item -ItemType Directory -Path $script:SondeDir | Out-Null

$erreurs = $null
$arbre = [System.Management.Automation.Language.Parser]::ParseFile($Agent, [ref]$null, [ref]$erreurs)
if ($erreurs.Count) { throw "L'agent ne se lit pas : $($erreurs[0].Message)" }
$voulues = 'Get-PropOrDefault', 'Test-FichierProtege', 'Initialize-DossierGestion', 'Write-FichierLecteur', 'Test-AuteurGestion', 'Get-RetourHa',
    'Test-GesteDepose', 'Get-AdresseTableau', 'Sync-PlanImages', 'Sync-Plan', 'Write-Plan', 'Send-Gestes', 'Send-Entrainement', 'Write-EtatSonde', 'Remove-FichiersTableau', 'Sync-Tableau', 'Write-Tableau', 'Write-Page', 'Sync-Page', 'Write-Direct', 'Save-Film', 'Get-CodeHttp'
foreach ($f in $arbre.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($voulues -contains $f.Name) { . ([scriptblock]::Create($f.Extent.Text)) }
}
$moi = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$config = [pscustomobject]@{ id = 'pc-1'; secret = 'vrai'; url = 'http://ha.exemple:8123' }
$script:AdressesHa = @('https://ha.exemple', 'http://192.0.2.1:8123'); $script:LangueSession = 'fr-FR'
$script:PlanPath = Join-Path $script:GestionDir 'plan.json'; $script:PlanNiveaux = $null; $script:PlanRetour = $null; $script:PlanSigne = ''
$script:PlanLuA = [datetime]::MinValue; $script:PlanVif = [datetime]::MinValue; $script:PlanRelire = [datetime]::MaxValue; $script:PlanSuite = @{}; $script:PlanFini = @{}
$script:TableauPath = Join-Path $script:GestionDir 'tableau.json'; $script:TableauHa = $null; $script:TableauFilm = $null; $script:TableauSigne = ''; $script:TableauVign = @{}
$script:PagePath = Join-Path $script:GestionDir 'page.json'; $script:DirectPath = Join-Path $script:GestionDir 'direct.json'; $script:PageDemande = '|'; $script:PageLuA = [datetime]::MinValue; $script:PageTexte = ''; $script:PlanPages = @()
$script:TableauLuA = [datetime]::MinValue; $script:TableauVif = [datetime]::MinValue; $script:TableauRelire = [datetime]::MaxValue
$script:EspaceVite = [datetime]::MinValue; $script:EstParent = $true; $script:Lecteur = $moi; $script:LecteurMaison = $moi
$script:PagePersonne = [pscustomobject]@{ piece = 'Bureau' }; $script:Entrainement = $null
$script:Lieu = 'Ici'; $script:Modules = $null; $script:Soutien = $false; $script:EtatSondePath = Join-Path $script:SondeDir 'etat.json'
$script:Fenetre = '{"hello":true,"minutes":15,"tableau":"/tableau-un/0","onglets":[{"id":"maison","nom":"Ici","blocs":["plan","piece"]},{"id":"tableau","nom":"HA","blocs":["mode","chauffage","enregistrements","pages","lien"]}]}' | ConvertFrom-Json
$script:Journal = @(); $script:Envois = @(); $script:Rate = $false
function Write-Journal { param([string]$Message, [string]$Niveau = 'INFO') $script:Journal += "[$Niveau] $Message" }
function Get-LecteurMaison { return $script:Lecteur }
function T { param($c) return $c }
$niveaux = '{"ok":true,"retour":"","niveaux":[{"id":"vue-1","nom":"Bas","images":3,"tour":true,"nettes":[0,2],"version":"v1","pieces":[{"id":"salon","nom":"Salon","temperature":19.5,"appareils":[{"cle":"aaaaaaaaaa","gestes":["allumer"]}]}]},{"id":"vue-2","nom":"Haut","pieces":[]}]}'
function Invoke-Ha { param($Chemin, $Corps, $Config)
    $script:Envois += , @{ chemin = $Chemin; corps = $Corps }
    if ($Chemin -like '*/entrainement') { return ('{"ok":true,"juste":true,"attendu":"","explication":"","serie":{"bonnes":1,"erreurs":0,"question":{"jeton":"j2","texte":"2+2","choix":["3","4"]}},"resultats":{"themes":[]}}' | ConvertFrom-Json) }
    if ($Corps.ContainsKey('tour')) { return ('{"ok":true,"tour":"{\"salon\":[[1,2],[3,4],null]}"}' | ConvertFrom-Json) }
    if ($Corps.ContainsKey('direct')) { return ('{"ok":true,"jeton":"abcdefghijklmnopqrstuvwxyz012345","chemin":"/api/pc_parental/maison/direct"}' | ConvertFrom-Json) }
    if ($Corps.ContainsKey('page')) { return ('{"ok":true,"retour":"","page":"{\"id\":\"chaudiere\",\"vue\":\"a\",\"sections\":[[1,2]]}"}' | ConvertFrom-Json) }
    if ($Chemin -like '*/tableau') {
        if ($Corps.ContainsKey('vignette')) { return ('{"ok":true,"image":"QUJD"}' | ConvertFrom-Json) }
        return ('{"ok":true,"mode":{"nom":"Mode","options":["A","B"],"choisi":"A","la":true,"piloter":true},"chauffage":[{"cle":"aaaaaaaaaa","piece":"Salon"}],"enregistrements":{"jours":7,"liste":[{"cle":"bbbbbbbbbb","image":true},{"cle":"cccccccccc","image":false}]}}' | ConvertFrom-Json)
    }
    if ($Corps.ContainsKey('nette')) { return ('{"ok":true,"image":"QUJD"}' | ConvertFrom-Json) }
    if ($Corps.ContainsKey('image')) { return ('{"ok":true,"image":"QUJD"}' | ConvertFrom-Json) }
    return ($niveaux | ConvertFrom-Json)
}
function Invoke-WebRequest { param($Uri, $Method, $Body, $ContentType, [switch]$UseBasicParsing, $TimeoutSec, $OutFile)
    $script:Telecharge = $Body | ConvertFrom-Json
    $script:FilmDroits = @((Get-Item $OutFile).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique) -join ','
    Liberer; if ($script:Rate) { throw 'coupé' }; [IO.File]::WriteAllBytes($OutFile, (New-Object byte[] 5000)) }
$script:Rates = 0
function Verifier { param([string]$Quoi, $Obtenu, $Attendu)
    if ("$Obtenu" -eq "$Attendu") { Write-Output "ok    $Quoi" } else { $script:Rates++; Write-Output "RATE  $Quoi : obtenu « $Obtenu », attendu « $Attendu »" } }
function Liberer { foreach ($f in @(Get-ChildItem $script:GestionDir -File -ErrorAction SilentlyContinue)) { $l = New-Object Security.AccessControl.FileSecurity; $l.SetAccessRuleProtection($false, $false); [IO.File]::SetAccessControl($f.FullName, $l) } }
function Poser([string]$json) { $n = Join-Path $script:GestionDir ('geste-{0}.json' -f [DateTime]::UtcNow.Ticks); [IO.File]::WriteAllText($n, $json) }

try {
    Verifier 'dossier prêt' (Initialize-DossierGestion -Lecteur $moi) 'True'
    Sync-Plan -Config $config
    $p = [IO.File]::ReadAllText($script:PlanPath) | ConvertFrom-Json
    Verifier 'deux niveaux' @($p.niveaux).Count 2
    Verifier 'images prêtes' "$($p.niveaux[0].prete) $($p.niveaux[1].prete)" 'True False'
    Verifier 'profondeur du fichier gardée' $p.niveaux[0].pieces[0].appareils[0].gestes[0] 'allumer'
    Verifier 'adresse chiffrée préférée' $p.tableau 'https://ha.exemple/tableau-un/0'
    Verifier 'les trois images et le tour' @(Get-ChildItem $script:GestionDir -Filter 'plan-vue-1*').Count 7
    Verifier 'le tour se lit' ([IO.File]::ReadAllText((Join-Path $script:GestionDir 'plan-vue-1-tour.json')) | ConvertFrom-Json).salon[1][0] 3
    foreach ($f in 'plan.json', 'plan-vue-1-00.txt') {
        $qui = @((Get-Item (Join-Path $script:GestionDir $f)).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique)
        Verifier "lisible par trois comptes : $f" ($qui -join ',') ((@('S-1-5-18', 'S-1-5-32-544', $moi) | Sort-Object) -join ',')
    }
    $n = $script:Envois.Count; Sync-Plan -Config $config; Verifier 'rien de redemandé tout de suite' ($script:Envois.Count - $n) 0
    $script:PlanFini = @{}; $script:PlanSuite = @{}; $script:PlanLuA = [datetime]::MinValue; $n = $script:Envois.Count; Sync-Plan -Config $config
    Verifier 'agent relancé : images gardées' ($script:Envois.Count - $n) 1

    $script:Envois = @(); Poser '{"t":"1","geste":"allumer","appareil":"aaaaaaaaaa","id":"faux","secret":"faux"}'; Send-Gestes -Config $config
    Verifier 'geste envoyé, identité du PC' "$($script:Envois.Count) $($script:Envois[0].chemin) $($script:Envois[0].corps.id) $($script:Envois[0].corps.geste)" '1 /api/pc_parental/maison/geste pc-1 allumer'
    Verifier 'retour gardé' "$($script:PlanRetour.t) $($script:PlanRetour.ok)" '1 True'
    $script:Envois = @(); Poser '{"t":"2","geste":"consigne","appareil":"aaaaaaaaaa","valeur":20.5}'; Send-Gestes -Config $config
    Verifier 'consigne envoyée' $script:Envois[0].corps.valeur 20.5
    $script:Envois = @(); foreach ($x in '{"geste":"allumer","appareil":"light.salon"}', '{"geste":"../x","appareil":"aaaaaaaaaa"}', '{"geste":"lire"}', 'cassé') { Poser $x; Start-Sleep -Milliseconds 5 }
    Send-Gestes -Config $config; Verifier 'gestes invalides écartés' "$($script:Envois.Count) $(Test-GesteDepose)" '0 False'
    $script:Lecteur = 'S-1-5-21-1-2-3-1001'; Poser '{"geste":"allumer","appareil":"aaaaaaaaaa"}'; Send-Gestes -Config $config
    Verifier 'autre compte : rien ne part' "$($script:Envois.Count) $(Test-GesteDepose)" '0 False'; $script:Lecteur = $moi

    # Le tableau de bord : lu seulement quand la fenêtre le montre.
    $script:Envois = @(); Sync-Tableau -Config $config; Verifier 'pas montré : rien de lu' "$($script:Envois.Count) $(Test-Path $script:TableauPath)" '0 False'
    Poser '{"t":"3","geste":"lire","option":"tableau"}'; Send-Gestes -Config $config; Sync-Tableau -Config $config
    $p = [IO.File]::ReadAllText($script:TableauPath) | ConvertFrom-Json
    Verifier 'tableau posé' "$($p.mode.options -join ',') $(@($p.chauffage).Count) $(@($p.enregistrements.liste).Count)" 'A,B 1 2'
    Verifier 'une image par passage qui en a une' (@(Get-ChildItem $script:GestionDir -Filter 'vign-*').Name -join ',') 'vign-bbbbbbbbbb.txt'
    $script:Envois = @(); Sync-Tableau -Config $config; Verifier 'rien de redemandé' $script:Envois.Count 0
    Poser '{"t":"4","geste":"mode","appareil":"","option":"B"}'; Send-Gestes -Config $config; Verifier 'mode envoyé' "$($script:Envois[0].chemin) $($script:Envois[0].corps.geste) $($script:Envois[0].corps.option)" '/api/pc_parental/maison/geste mode B'
    $script:Envois = @(); Poser '{"t":"5","geste":"mode","option":""}'; Send-Gestes -Config $config; Verifier 'mode vide écarté' $script:Envois.Count 0
    # Une page de Home Assistant, puis un réglage dessus ; le direct des caméras.
    $script:Envois = @(); Liberer; Poser '{"t":"6","geste":"lire","option":"tableau","page":"chaudiere","vue":"a"}'; Send-Gestes -Config $config; Liberer; Sync-Tableau -Config $config
    Verifier 'page lue' "$($script:Envois[0].corps.page) $($script:Envois[0].corps.vue)" 'chaudiere a'; Verifier 'page écrite telle quelle' ([IO.File]::ReadAllText($script:PagePath)) '{"id":"chaudiere","vue":"a","sections":[[1,2]]}'
    $script:Envois = @(); Liberer; Poser '{"t":"7","geste":"nombre","appareil":"aaaaaaaaaa","valeur":1.3,"option":"","page":"chaudiere","vue":"a"}'; Send-Gestes -Config $config
    Verifier 'réglage envoyé' "$($script:Envois[0].corps.geste) $($script:Envois[0].corps.valeur) $($script:Envois[0].corps.page) $($script:Envois[0].corps.vue)" 'nombre 1.3 chaudiere a'
    $script:Envois = @(); Liberer; Poser '{"t":"8","geste":"nombre","appareil":"aaaaaaaaaa","valeur":1,"page":"../x"}'; Send-Gestes -Config $config; Verifier 'page fausse écartée' $script:Envois.Count 0
    Liberer; Poser '{"t":"63900000000000009","geste":"direct","appareil":"aaaaaaaaaa,bbbbbbbbbb"}'; Send-Gestes -Config $config; $j = [IO.File]::ReadAllText($script:DirectPath) | ConvertFrom-Json
    Verifier 'direct prêt' "$($j.t) $($j.ok) $($j.adresse) $($script:Envois[-1].corps.direct -join ',')" '63900000000000009 True http://ha.exemple:8123/api/pc_parental/maison/direct aaaaaaaaaa,bbbbbbbbbb'
    Verifier 'sans le secret du PC' ([IO.File]::ReadAllText($script:DirectPath) -match 'vrai') 'False'
    $script:Envois = @(); Liberer; Poser '{"t":"63900000000000010","geste":"direct","appareil":"camera.jardin"}'; Send-Gestes -Config $config; Verifier 'caméra nommée écartée' $script:Envois.Count 0
    Liberer; Poser '{"t":"9","geste":"lire","option":"tableau"}'; Send-Gestes -Config $config
    Liberer; Poser '{"t":"63900000000000001","geste":"video","appareil":"bbbbbbbbbb"}'; Send-Gestes -Config $config
    $p = [IO.File]::ReadAllText($script:TableauPath) | ConvertFrom-Json; $film = Join-Path $script:GestionDir 'film-63900000000000001.mp4'
    Verifier 'vidéo posée' "$($p.film.t) $($p.film.ok) $((Get-Item $film).Length) $($script:Telecharge.video) $($script:Telecharge.leger)" '63900000000000001 True 5000 bbbbbbbbbb False'
    Verifier 'vidéo lisible par trois comptes' $script:FilmDroits ((@('S-1-5-18', 'S-1-5-32-544', $moi) | Sort-Object) -join ',')
    foreach ($x in '{"t":"../x","geste":"video","appareil":"bbbbbbbbbb"}', '{"t":"63900000000000002","geste":"video","appareil":"../../x"}') { Poser $x; Start-Sleep -Milliseconds 5 }
    $script:Telecharge = $null; Send-Gestes -Config $config; Verifier 'vidéos invalides écartées' ($null -eq $script:Telecharge) 'True'
    Liberer; $script:Rate = $true; Poser '{"t":"63900000000000003","geste":"videoleger","appareil":"bbbbbbbbbb"}'; Send-Gestes -Config $config; $script:Rate = $false
    $p = [IO.File]::ReadAllText($script:TableauPath) | ConvertFrom-Json; Verifier 'vidéo non reçue : dit' "$($p.film.ok) $($script:Telecharge.leger) $(@(Get-ChildItem $script:GestionDir -Filter 'film-*').Count)" 'False True 0'
    Liberer; Poser '{"t":"63900000000000004","geste":"video","appareil":"bbbbbbbbbb"}'; Send-Gestes -Config $config; Liberer; Poser '{"t":"7","geste":"videofin"}'; Send-Gestes -Config $config
    Verifier 'vidéo quittée : effacée' @(Get-ChildItem $script:GestionDir -Filter 'film-*').Count 0

    Send-Entrainement -Demande ('{"t":"9","op":"repondre","jeton":"j1","reponse":"4"}' | ConvertFrom-Json) -Config $config
    Verifier 'entraînement' "$($script:Entrainement.juste) $($script:Entrainement.serie.question.jeton) $($null -ne $script:PagePersonne.resultats)" 'True j2 True'
    Write-EtatSonde -Decision $null
    $e = [IO.File]::ReadAllText($script:EtatSondePath) | ConvertFrom-Json
    Verifier 'onglets transmis à la fenêtre' "$($e.fenetre.onglets[0].blocs -join ',')" 'plan,piece'

    # L'agent est SYSTEM ; l'essai, lui, doit d'abord reprendre ses propres fichiers pour les effacer.
    Liberer
    $script:LecteurMaison = ''; Sync-Plan -Config $config; Verifier 'session fermée : le plan est retiré' "$(Test-Path $script:PlanPath) $(@(Get-ChildItem $script:GestionDir -Filter 'plan-*').Count)" 'False 7'
    $script:EstParent = $false; Sync-Tableau -Config $config; Verifier 'tableau de bord retiré' @(Get-ChildItem $script:GestionDir | Where-Object { $_.Name -match '^(tableau|vign|film)' }).Count 0
    Sync-Plan -Config $config; Verifier 'plus un PC de gestion : les images aussi' @(Get-ChildItem $script:GestionDir -Filter 'plan-*').Count 0
} finally {
    Liberer; $l = New-Object Security.AccessControl.DirectorySecurity; $l.SetAccessRuleProtection($false, $false); [IO.Directory]::SetAccessControl($script:GestionDir, $l)
    Remove-Item -LiteralPath $bac -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:Rates) { Write-Output ($script:Journal -join "`n"); Write-Output "$($script:Rates) RATE(S)"; exit 1 }
Write-Output 'Tout est bon.'

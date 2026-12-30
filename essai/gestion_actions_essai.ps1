<#
    Les actions d'un Décideur sur son PC : seules celles du compte de la session ouverte, s'il administre le PC, partent
    à Home Assistant ; et les scripts lancés dans une session ne sont modifiables par aucun compte ordinaire.

    Le dossier d'essai imite celui de la sonde : le groupe Utilisateurs y a « Modifier » sur le contenu (hérité).
    L'essai tourne sans droits d'administrateur et n'écrit que dans le dossier temporaire.

    powershell -NoProfile -ExecutionPolicy Bypass -File gestion_actions_essai.ps1 -Agent <ha-parental-agent.ps1>
#>
param([Parameter(Mandatory)][string]$Agent)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$bac = Join-Path $env:TEMP ('vision-gestion-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$script:SondeDir = Join-Path $bac 'HAParental-session'
$script:GestionDir = Join-Path $bac 'HAParental-gestion'
New-Item -ItemType Directory -Path $script:SondeDir | Out-Null
$utilisateurs = 'S-1-5-32-545'
$acl = Get-Acl $script:SondeDir
$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($utilisateurs)), 'Modify', 'ContainerInherit,ObjectInherit', 'InheritOnly', 'Allow')))
Set-Acl -Path $script:SondeDir -AclObject $acl

$erreurs = $null
$arbre = [System.Management.Automation.Language.Parser]::ParseFile($Agent, [ref]$null, [ref]$erreurs)
if ($erreurs.Count) { throw "L'agent ne se lit pas : $($erreurs[0].Message)" }
$voulues = 'Get-PropOrDefault', 'Send-Actions', 'Test-AuteurGestion', 'Test-FichierProtege', 'Write-ScriptProtege', 'Write-FichierSysteme', 'Initialize-DossierGestion'
foreach ($f in $arbre.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($voulues -contains $f.Name) { . ([scriptblock]::Create($f.Extent.Text)) }
}
# Agir : la vraie fonction de la fenêtre (elle est dans le texte de TraySource).
$texte = [IO.File]::ReadAllText($Agent)
$debut = $texte.IndexOf('function Agir($objet) {')
. ([scriptblock]::Create($texte.Substring($debut, $texte.IndexOf("`n}", $debut) + 2 - $debut)))

$script:GestionFermee = ''
$script:Journal = @(); $script:Envois = @()
function Write-Journal { param([string]$Message, [string]$Niveau = 'INFO') $script:Journal += "[$Niveau] $Message" }
function Get-LecteurMaison { return $script:Lecteur }
function Invoke-Ha { param($Chemin, $Corps, $Config) $script:Envois += , $Corps; return ('{"ok": true, "retour": ""}' | ConvertFrom-Json) }
function Send-Message { param($Texte, $Titre, $Secondes, $Son) }
function Sync-Maison { param($Config, $Force) }
function T { param($c) return $c }
$config = [pscustomobject]@{ id = 'pc-1'; secret = 'vrai' }
$moi = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$autre = 'S-1-5-21-1-2-3-1001'
$script:Dossier = $script:SondeDir
$script:EstParent = $true

$script:Rates = 0
function Verifier {
    param([string]$Quoi, $Obtenu, $Attendu)
    if ("$Obtenu" -eq "$Attendu") { Write-Output "ok    $Quoi" }
    else { $script:Rates++; Write-Output "RATE  $Quoi : obtenu « $Obtenu », attendu « $Attendu »" }
}
function Restants { return @(Get-ChildItem $script:SondeDir, $script:GestionDir -Filter 'action-*' -ErrorAction SilentlyContinue).Count }

try {
    # 1. Le dossier de gestion : fermé au groupe Utilisateurs, ouvert au seul compte voulu.
    $script:Lecteur = $moi
    Verifier 'dossier de gestion prêt' (Initialize-DossierGestion -Lecteur $moi) 'True'
    $regles = @((Get-Item $script:GestionDir).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    Verifier 'dossier de gestion : trois comptes' ((@($regles | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique)) -join ',') ((@('S-1-5-18', 'S-1-5-32-544', $moi) | Sort-Object) -join ',')
    Verifier 'dossier de gestion : deuxième appel' (Initialize-DossierGestion -Lecteur $moi) 'True'

    # 2. La fenêtre du Décideur dépose, l'agent envoie, avec l'identité du PC et pas celle du fichier.
    Agir @{ action = 'temps'; pc = 'pc-2'; minutes = 15; id = 'faux'; secret = 'faux' }
    Verifier 'action déposée dans le dossier de gestion' @(Get-ChildItem $script:GestionDir -Filter 'action-*.json').Count 1
    Send-Actions -Config $config
    Verifier 'action envoyée' $script:Envois.Count 1
    if ($script:Envois.Count) {
        Verifier 'identité du PC gardée' ($script:Envois[0].id + '/' + $script:Envois[0].secret) 'pc-1/vrai'
        Verifier 'minutes transmises' $script:Envois[0].minutes 15
    }
    Verifier 'rien ne reste' (Restants) 0

    # 3. Un fichier posé dans le dossier ouvert à tous ne part pas.
    $script:Envois = @()
    Set-Content (Join-Path $script:SondeDir 'action-1.json') '{"action":"temps","pc":"pc-2","minutes":600}' -Encoding UTF8
    Send-Actions -Config $config
    Verifier 'dossier ouvert à tous : rien ne part' $script:Envois.Count 0
    Verifier 'dossier ouvert à tous : fichier retiré' (Restants) 0

    # 4. L'auteur n'est pas le compte de la session ouverte, ou ce compte n'administre pas le PC.
    foreach ($l in @($autre, '')) {
        $script:Lecteur = $l
        Agir @{ action = 'temps'; pc = 'pc-2'; minutes = 600 }
        Send-Actions -Config $config
        Verifier "auteur refusé (session « $l »)" "$($script:Envois.Count)/$(Restants)" '0/0'
    }
    $script:Lecteur = $moi

    # 5. Un autre Décideur ouvre sa session : l'ancien compte n'a plus de droit sur le dossier.
    Verifier 'changement de compte' (Initialize-DossierGestion -Lecteur $autre) 'True'
    $qui = @((Get-Item $script:GestionDir).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value })
    Verifier 'changement de compte : droits' ((($qui -contains $autre)) -and -not ($qui -contains $moi)) 'True'

    # 6. Un dossier du même nom, avec les droits ordinaires (créé par un autre) : jamais repris.
    $script:GestionFermee = $script:GestionDir; $script:GestionDir = Join-Path $bac 'etranger'
    New-Item -ItemType Directory $script:GestionDir | Out-Null
    Verifier 'dossier étranger refusé' (Initialize-DossierGestion -Lecteur $moi) 'False'

    # 7. Les scripts : un fichier au bon texte mais modifiable par tous est réécrit, protégé, puis laissé tranquille.
    $s = Join-Path $script:SondeDir 'tray.ps1'
    $source = "Write-Output 'é'`nexit 0"
    Set-Content -Path $s -Value $source -Encoding UTF8
    Verifier 'script ouvert à tous : vu' (Test-FichierProtege -Chemin $s) 'False'
    Verifier 'script ouvert à tous : réécrit' (Write-ScriptProtege -Chemin $s -Source $source) 'True'
    Verifier 'script protégé' (Test-FichierProtege -Chemin $s) 'True'
    Verifier 'script inchangé : pas réécrit (la fenêtre n''est pas relancée)' (Write-ScriptProtege -Chemin $s -Source $source) 'False'
    # L'essai tourne avec un compte sans privilège : il n'y peut plus rien, comme n'importe quel compte du PC.
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $dit = 'permis'; try { [IO.File]::AppendAllText($s, '# ajout') } catch { $dit = 'refusé' }
        Verifier 'script protégé : y écrire' $dit 'refusé'
    }
} finally {
    # Le dossier donné à un autre compte : son propriétaire en reprend les droits pour l'effacer.
    if ($script:GestionFermee) {
        $libre = New-Object Security.AccessControl.DirectorySecurity
        $libre.SetAccessRuleProtection($false, $false)
        [IO.Directory]::SetAccessControl($script:GestionFermee, $libre)
    }
    foreach ($f in @(Get-ChildItem $script:SondeDir -File)) {
        $libre = New-Object Security.AccessControl.FileSecurity
        $libre.SetAccessRuleProtection($false, $false)
        [IO.File]::SetAccessControl($f.FullName, $libre)
    }
    Remove-Item -LiteralPath $bac -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:Rates) { Write-Output ($script:Journal -join "`n"); Write-Output "$($script:Rates) RATE(S)"; exit 1 }
Write-Output 'Tout est bon.'

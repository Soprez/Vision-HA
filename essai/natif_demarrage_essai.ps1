<#
    1.130.0 : le code natif gardé compilé, avec les vraies fonctions de l'agent tirées du script. La compilation demande
    Windows PowerShell 5.1 ; ailleurs, seule la partie sans compilateur est essayée. Rien n'est installé ni affiché.

        powershell -NoProfile -ExecutionPolicy Bypass -File essai\natif_demarrage_essai.ps1
    Code de sortie : nombre d'échecs (0 si tout passe).
#>
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$agent = Join-Path $PSScriptRoot '../custom_components/pc_parental/client/ha-parental-agent.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $agent), [ref]$null, [ref]$null)
foreach ($nom in @('Get-NomNatif', 'Get-EmpreinteFichier', 'Test-Natif', 'Import-Natif', 'New-Natif', 'Get-SourcesNatifVerrou', 'Get-NatifVerrou', 'Update-Natif')) {
    $f = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom }, $true))
    if ($f.Count -ne 1) { throw "$nom introuvable dans l'agent" }
    Invoke-Expression $f[0].Extent.Text
}
foreach ($nom in @('$signature', '$script:VerrouSource')) {
    $a = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq $nom })[0]
    Invoke-Expression $a.Extent.Text
}
$script:Notes = @()
function Write-Journal { param($m, $n) $script:Notes += [string]$m }
# Les droits du dossier de la session demandent un administrateur : essayés par ailleurs, simulés ici.
function Test-FichierProtege { param($Chemin) return $true }
function Write-FichierSysteme { param($Chemin, $Texte, $Octets) [IO.File]::WriteAllBytes($Chemin, $Octets) }
$racine = Join-Path ([IO.Path]::GetTempPath()) ('vision-natif-{0}' -f [guid]::NewGuid().ToString('N'))
$script:NatifDir = Join-Path $racine 'natif'; $script:SondeDir = Join-Path $racine 'session'
New-Item -ItemType Directory -Path $script:NatifDir, $script:SondeDir -Force | Out-Null
$script:NatifVerrouNom = ''; $script:NatifAFaire = $true
$script:echecs = 0
function Verifier([string]$quoi, $obtenu, $attendu) {
    if ([string]$obtenu -eq [string]$attendu) { Write-Host "ok    $quoi" }
    else { Write-Host "ECHEC $quoi : obtenu $obtenu, attendu $attendu"; $script:echecs++ }
}
$types = @('VisionVerrou.Natif', 'VisionVerrouEcrans.Ecrans', 'VisionVerrouSon.Volume', 'VisionVerrouApplis.Fenetres')
$sources = @(Get-SourcesNatifVerrou)
Verifier 'morceaux de C# de l''ecran de blocage' $sources.Count ([regex]::Matches($script:VerrouSource, 'Add-Type -(TypeDefinition|Namespace)').Count)
# Un « $ » ou un accent grave serait interprété par PowerShell dans l'écran, mais pas ici : les deux codes différeraient.
Verifier 'C# sans texte interprete' (@($sources | Where-Object { $_ -match '[$`]' }).Count) 0
Verifier 'nom stable' ((Get-NomNatif 'x' @("a`r`nb")) -eq (Get-NomNatif 'x' @("a`nb"))) 'True'
Verifier 'un code change change de fichier' ((Get-NomNatif 'x' @('a')) -ne (Get-NomNatif 'x' @('b'))) 'True'
Verifier 'rien de garde : l''ecran compile lui-meme' (Get-NatifVerrou) ''
$faux = Join-Path $script:NatifDir 'faux.dll'
[IO.File]::WriteAllText($faux, 'abc'); [IO.File]::WriteAllText("$faux.sha256", (Get-EmpreinteFichier $faux))
Verifier 'fichier entier mais pas une bibliotheque : compile' (Import-Natif -Chemin $faux -Type 'Rien') 'False'
[IO.File]::WriteAllText($faux, 'ab')
Verifier 'fichier tronque : refuse' (Test-Natif $faux) 'False'

if ($PSVersionTable.PSEdition -eq 'Desktop') {
    $ancien = Join-Path $script:NatifDir 'agent-0123456789abcdef.dll'; [IO.File]::WriteAllText($ancien, 'x')
    Update-Natif
    Verifier 'journal' ($script:Notes -join ' | ' -replace '-[0-9a-f]{16}', '') 'Code natif gardé pour le prochain démarrage : agent.dll. | Code natif gardé pour le prochain démarrage : verrou.dll.'
    Verifier 'ancienne bibliotheque retiree' (Test-Path $ancien) 'False'
    $script:Notes = @(); Update-Natif
    Verifier 'deuxieme passage : rien a compiler' $script:Notes.Count 0
    $a = Join-Path $script:NatifDir (Get-NomNatif 'agent' @($signature)); $v = Get-NatifVerrou
    Verifier 'deposee dans le dossier de la session' (Split-Path -Parent $v) $script:SondeDir
    [IO.File]::WriteAllText($v, 'remplacee')
    Verifier 'copie touchee : remise' ((Get-EmpreinteFichier (Get-NatifVerrou)) -eq (Get-EmpreinteFichier (Join-Path $script:NatifDir $script:NatifVerrouNom))) 'True'
    Verifier 'agent : charge sans compiler' (Import-Natif -Chemin $a -Type 'Wts') 'True'
    Verifier 'agent : session lisible' ([Wts].GetMethod('RunAsUserProtege') -ne $null) 'True'
    Add-Type -Path $v
    foreach ($t in $types) { Verifier "ecran : $t" ($null -ne ($t -as [type])) 'True' }
    Verifier 'ecran : un ecran au moins' ([VisionVerrouEcrans.Ecrans]::Liste().Count -ge 1) 'True'
    Verifier 'ecran : liste des applis' ($null -ne [VisionVerrouApplis.Fenetres]::Liste()) 'True'
}
Remove-Item $racine -Recurse -Force -ErrorAction SilentlyContinue
exit $script:echecs

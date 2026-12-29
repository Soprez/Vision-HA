<#
    1.120.0 : le blocage dès le démarrage de Windows, avec les vraies fonctions de l'agent (Update-DecisionGardee,
    Set-VerrouAvance, Save-Etat, Read-Etat), tirées du script. Session, écran de blocage et journal sont simulés.

        powershell -NoProfile -ExecutionPolicy Bypass -File essai\demarrage_agent_essai.ps1
    Code de sortie : nombre d'échecs (0 si tout passe).
#>
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$agent = Join-Path $PSScriptRoot '../custom_components/pc_parental/client/ha-parental-agent.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $agent), [ref]$null, [ref]$null)
foreach ($nom in @('Get-PropOrDefault', 'Update-DecisionGardee', 'Set-VerrouAvance', 'Get-ModeVerrou', 'Read-Etat', 'Save-Etat')) {
    $f = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom }, $true))
    if ($f.Count -lt 1) { throw "$nom introuvable dans l'agent" }
    Invoke-Expression $f[0].Extent.Text
}
function Write-Journal { param($m, $n) }
function Lock-Poste { $script:Deconnexions++ }
function Get-SessionConsole { $script:Vues++; if ($script:Vues -gt $script:SessionApres) { return [pscustomobject]@{ Id = 1; Etat = 0; User = 'x' } }; return $null }
function Set-EcranVerrou { param($Decision) $script:Poses += , $Decision; $script:ProvisoireVu = $script:VerrouProvisoire; $script:VerrouActif = $true }
$script:WTS_ACTIVE = 0; $script:Modules = $null; $script:DnsPose = ''; $script:AdressesHa = @(); $script:Deconnexions = 0
$script:VerrouProvisoire = $false
$script:EtatPath = Join-Path ([IO.Path]::GetTempPath()) ('vision-etat-{0}.json' -f [guid]::NewGuid())
$script:echecs = 0
function Verifier([string]$quoi, $obtenu, $attendu) {
    if ([string]$obtenu -eq [string]$attendu) { Write-Host "ok    $quoi" }
    else { Write-Host "ECHEC $quoi : obtenu $obtenu, attendu $attendu"; $script:echecs++ }
}
$t = [DateTimeOffset]::Now.ToUnixTimeSeconds()
function Agenda($plages, [int64]$jusqua = ($t + 500000)) { return @{ mode = 'vision'; jusqua = $jusqua; fermetures = @($plages) } }
# Comme en vrai : la réponse JSON de Home Assistant, écrite puis relue sur le disque.
function Garder([string]$action, $agenda, $ecran = $null) {
    $d = @{ action = $action; apps = @(); sites = @(); agenda = $agenda; ecran_verrou = $ecran } | ConvertTo-Json -Depth 6 | ConvertFrom-Json
    Save-Etat -Decision $d
    return (Update-DecisionGardee (Read-Etat))
}

$r = Garder 'none' (Agenda @(@{ debut = $t - 300; fin = $t + 7200; motif = 'Soir' }))
Verifier 'ouvert a l''extinction, ferme au rallumage : bloque' $r.action 'lock'
Verifier 'ecran de Vision, pas la deconnexion' (Get-ModeVerrou $r) 'vision'
Verifier 'heure de reouverture' $r.ecran_verrou.reouverture ($t + 7200)
Verifier 'raison' $r.ecran_verrou.motif 'Soir'
$r = Garder 'lock' (Agenda @(@{ debut = $t - 9000; fin = $t - 60; motif = 'Nuit' }, @{ debut = $t + 3600; fin = $t + 7200; motif = 'Midi' })) @{ mode = 'vision'; motif = 'Nuit'; reouverture = $t - 60 }
Verifier 'ferme a l''extinction, plage finie : ouvert' $r.action 'none'
$r = Garder 'lock' (Agenda @(@{ debut = $t - 9000; fin = $t + 60; motif = 'Nuit' })) @{ mode = 'vision'; motif = 'Nuit'; reouverture = $t + 60; taches = @('Ranger') }
Verifier 'meme blocage : ecran complet garde' (@($r.ecran_verrou.taches) -join ',') 'Ranger'
$r = Garder 'lock' (Agenda @(@{ debut = $t - 10; fin = 0; motif = 'Tache' }))
Verifier 'sans heure de fin : bloque' $r.action 'lock'
$r = Garder 'none' (Agenda @())
Verifier 'aucune fermeture : ouvert' $r.action 'none'
$r = Garder 'lock' (Agenda @(@{ debut = $t - 10; fin = $t + 60; motif = 'x' }) ($t - 5)) @{ mode = 'vision'; motif = 'x'; reouverture = $t - 5 }
Verifier 'agenda perime, reouverture passee : ouvert' $r.action 'none'
$r = Garder 'lock' $null @{ mode = 'vision'; motif = 'x'; reouverture = $t + 60 }
Verifier 'Home Assistant ancien, blocage en cours : bloque' $r.action 'lock'
Verifier 'aucun etat garde' ($null -eq (Update-DecisionGardee $null)) 'True'
Verifier 'pas de fichier temporaire laisse' (Test-Path ($script:EtatPath + '.tmp')) 'False'

$ferme = Garder 'none' (Agenda @(@{ debut = $t - 300; fin = $t + 7200; motif = 'Soir' }))
$script:Vues = 0; $script:SessionApres = 3; $script:Poses = @(); $script:VerrouActif = $false; $script:ProvisoireVu = $false
Set-VerrouAvance -Decision $ferme -Attendre 5
Verifier 'session ouverte apres l''agent : ecran pose' @($script:Poses).Count 1
Verifier 'pose avant les sites : Chrome non propose' $script:ProvisoireVu 'True'
Verifier 'provisoire remis a zero' $script:VerrouProvisoire 'False'
Set-VerrouAvance -Decision $ferme
Verifier 'ecran deja la : pas pose deux fois' @($script:Poses).Count 1
$script:VerrouActif = $false; $script:Poses = @()
Set-VerrouAvance -Decision ([pscustomobject]@{ action = 'none' })
Verifier 'PC ouvert : rien' @($script:Poses).Count 0
$script:Vues = 0; $script:SessionApres = 999
Set-VerrouAvance -Decision $ferme -Attendre 1
Verifier 'personne devant le PC : l''agent continue' @($script:Poses).Count 0

Remove-Item $script:EtatPath -Force -ErrorAction SilentlyContinue
exit $script:echecs

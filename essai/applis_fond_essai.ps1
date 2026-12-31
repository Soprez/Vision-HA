<#
    1.133.0 : la vraie fonction Stop-ApplisFond de l'agent, tirée du script, sur de faux processus. Rien n'est arrêté
    sur le PC de l'essai.

        powershell -NoProfile -ExecutionPolicy Bypass -File essai\applis_fond_essai.ps1
    Code de sortie 0 si tout passe.
#>
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$texte = [IO.File]::ReadAllText((Resolve-Path (Join-Path $PSScriptRoot '../custom_components/pc_parental/client/ha-parental-agent.ps1')))
foreach ($nom in 'Get-PropOrDefault', 'Test-Protege', 'Stop-ApplisFond') {
    $m = [regex]::Match($texte, "(?ms)^function $nom\b.*?^\}\r?$")
    if (-not $m.Success) { throw "$nom introuvable dans l'agent" }
    Invoke-Expression $m.Value
}
foreach ($v in 'ProcessusProteges', 'FondVus', 'FondPassage', 'FondGardes') {
    $m = [regex]::Match($texte, "(?ms)^\`$script:$v\s*= (@\(.*?\)|@\{\}|\[datetime\]::MinValue)\r?$")
    if (-not $m.Success) { throw "$v introuvable dans l'agent" }
    Invoke-Expression $m.Value
}
if (-not $env:windir) { $env:windir = 'C:\Windows' }
$script:VerrouProvisoire = $false
$script:Horloge = [datetime]'2030-01-01 10:00:00'
$script:Journal = @(); $script:Arretes = @(); $script:Refus = @(); $script:P = @()
function Get-Date { $script:Horloge }
function Get-SessionConsole { [pscustomobject]@{ Id = 1 } }
function Get-Process {
    param($Id, $Name, $ErrorAction)
    if ($null -ne $Id) { return $script:P | Where-Object { $_.Id -eq $Id } }
    $script:P | Where-Object { $Name -contains $_.ProcessName }
}
function Stop-Process { param($Id, [switch]$Force, $ErrorAction) if ($script:Refus -contains $Id) { throw 'refusé' }; $script:Arretes += $Id; $script:P = @($script:P | Where-Object { $_.Id -ne $Id }) }
function Write-Journal { param($m, $n) $script:Journal += $m }
function Lancer($id, $nom, $chemin = "D:\Applis\$nom.exe", $session = 1) { $script:P += [pscustomobject]@{ Id = $id; ProcessName = $nom; Path = $chemin; SessionId = $session } }
function Decision($noms, $fermer = $true) { [pscustomobject]@{ ecran_verrou = [pscustomobject]@{ fermer_applis = $fermer; fermer_fond = $noms } } }
$echecs = 0
function Verifier([string]$quoi, [bool]$ok) { if ($ok) { Write-Host "ok    $quoi" } else { Write-Host "ÉCHEC $quoi"; $script:echecs++ } }
function Passer([int]$s, $d) { $script:Horloge = $script:Horloge.AddSeconds($s); Stop-ApplisFond -Decision $d }

$d = Decision @('Causette', 'svchost', 'explorer', 'powershell', 'chrome', 'Outil', 'SansChemin', 'Autre', '*', 'a[b]')
Lancer 1 'Causette'; Lancer 2 'Causette'; Lancer 3 'svchost'; Lancer 4 'explorer'; Lancer 5 'powershell'; Lancer 6 'chrome'
Lancer 7 'Outil' "$($env:windir)\System32\Outil.exe"; Lancer 8 'SansChemin' ''; Lancer 9 'Autre' 'D:\Autre.exe' 2; Lancer 10 'PasNomme'
Passer 0 $d; Passer 6 $d; Passer 6 $d
Verifier 'rien avant 20 s' ($script:Arretes.Count -eq 0)
Passer 10 $d
Verifier 'le programme nommé est arrêté, tous ses processus' (($script:Arretes -join ',') -eq '1,2')
Verifier 'une seule ligne au journal' ($script:Journal.Count -eq 1 -and $script:Journal[0] -like '*: Causette (2 processus).')
Verifier 'Windows, Vision, navigateur, chemin illisible, autre session et non nommé gardés' ($script:P.Count -eq 8)
Lancer 11 'Causette'; Passer 6 $d; Passer 6 $d
Verifier 'relancé pendant le blocage : 20 s de délai aussi' ($script:Arretes.Count -eq 2)
Passer 20 $d
Verifier 'puis arrêté' ($script:Arretes -contains 11)
Lancer 12 'Causette'; Passer 6 $d; Passer 600 $d
Verifier 'autre blocage : le délai repart' ($script:Arretes -notcontains 12)
$script:Refus = @(12); Passer 21 $d
Verifier 'échec écrit au journal' ($script:Journal[-1] -like '*non arrêté*Causette*refusé*')
$script:Refus = @(); $avant = $script:Arretes.Count
Passer 21 (Decision @('Causette') $false); Passer 21 (Decision @()); Passer 21 ([pscustomobject]@{ action = 'lock' }); Passer 21 $null
$script:VerrouProvisoire = $true; Passer 21 $d; $script:VerrouProvisoire = $false
Verifier 'réglage éteint, liste vide ou écran posé d''avance : rien' ($script:Arretes.Count -eq $avant)
if ($echecs) { Write-Host "$echecs échec(s)"; exit 1 }
Write-Host 'Tout passe.'; exit 0

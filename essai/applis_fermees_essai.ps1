<#
    1.132.0 : les vraies fonctions FermerApplis (écran de blocage) et Write-ApplisFermees (agent), tirées du script,
    sur de fausses fenêtres et de faux processus. Rien n'est fermé sur le PC de l'essai.

        powershell -NoProfile -ExecutionPolicy Bypass -File essai\applis_fermees_essai.ps1
    Code de sortie 0 si tout passe.
#>
$ErrorActionPreference = 'Stop'
$texte = [IO.File]::ReadAllText((Resolve-Path (Join-Path $PSScriptRoot '..\custom_components\pc_parental\client\ha-parental-agent.ps1')))
foreach ($nom in 'Prop', 'FermerApplis', 'Get-PropOrDefault', 'Write-ApplisFermees') {
    $m = [regex]::Match($texte, "(?ms)^function $nom\b.*?^\}\r?$")
    if (-not $m.Success) { $m = [regex]::Match($texte, "(?m)^function $nom\b.*\}\r?$") }
    if (-not $m.Success) { throw "$nom introuvable dans l'agent" }
    Invoke-Expression ($m.Value -replace '\[VisionVerrouApplis\.Fenetres\]', '[EssaiFenetres]')
}
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic;
public class EssaiFenetre { public IntPtr H; public int Pid; public string Classe; }
public static class EssaiFenetres {
    public static List<EssaiFenetre> L = new List<EssaiFenetre>(); public static List<int> Demandes = new List<int>();
    public static void Ajouter(int pid) { EssaiFenetre f = new EssaiFenetre(); f.H = new IntPtr(pid); f.Pid = pid; f.Classe = "X"; L.Add(f); }
    public static void Retirer(int pid) { L.RemoveAll(delegate(EssaiFenetre f) { return f.Pid == pid; }); }
    public static EssaiFenetre[] Liste() { return L.ToArray(); }
    public static void Fermer(IntPtr h) { Demandes.Add(h.ToInt32()); }
}
"@
$Dossier = Join-Path ([IO.Path]::GetTempPath()) ('vision-applis-{0}' -f [guid]::NewGuid())
New-Item -ItemType Directory -Path $Dossier | Out-Null
$script:SondeDir = $Dossier
$script:Horloge = [datetime]'2030-01-01 10:00:00'
$script:Noms = @{ 900001 = 'Jeu Poli'; 900002 = 'JeuTetu'; 900003 = 'chrome'; 900004 = 'JeuAdmin'; 900005 = 'powershell'; 900006 = 'JeuTardif'; 900007 = 'StartMenuExperienceHost' }
$script:Journal = @(); $script:Arretes = @()
function Get-Date { $script:Horloge }
function Get-Process { param($Id, $ErrorAction) [pscustomobject]@{ ProcessName = $script:Noms[[int]$Id]; Id = $Id } }
function Get-CimInstance { [pscustomobject]@{ CommandLine = 'powershell -File C:\ProgramData\HAParental\x.ps1' } }
function Stop-Process { param($Id, [switch]$Force, $ErrorAction) if ($Id -eq 900004) { throw 'refusé' }; $script:Arretes += $Id; [EssaiFenetres]::Retirer($Id) }
function Write-Journal { param($m, $n) $script:Journal += $m }
$script:Navigateurs = [ordered]@{ chrome = 'Chrome' }
$script:ApplisGardees = @('taskmgr', 'startmenuexperiencehost')
$script:ApplisVues = @{}; $script:ApplisDemande = [datetime]::MinValue
$script:Etat = [pscustomobject]@{ fermer_applis = $true }
$script:Tours = 3
$echecs = 0
function Verifier([string]$quoi, [bool]$ok) { if ($ok) { Write-Host "ok    $quoi" } else { Write-Host "ÉCHEC $quoi"; $script:echecs++ } }
function Passer([int]$s) { $script:Horloge = $script:Horloge.AddSeconds($s); $script:Tours += $s; FermerApplis }
try {
    foreach ($i in 900001..900005 + 900007) { [EssaiFenetres]::Ajouter($i) }
    FermerApplis
    Verifier 'fermeture demandée aux trois jeux seulement' ((@([EssaiFenetres]::Demandes | Sort-Object) -join ',') -eq '900001,900002,900004')
    Verifier 'rien au journal avant la fermeture' (@(Get-ChildItem $Dossier -Filter 'fermees-*').Count -eq 0)
    [EssaiFenetres]::Retirer(900001)
    Passer 1; Write-ApplisFermees
    Verifier 'appli fermée d''elle-même écrite' ($script:Journal.Count -eq 1 -and $script:Journal[0] -like "*: Jeu Poli (fermée d'elle-même à la demande, *")
    Passer 15; Passer 1; Write-ApplisFermees
    Verifier 'appli arrêtée après 15 s écrite' ($script:Journal.Count -eq 2 -and $script:Journal[1] -like '*: JeuTetu (arrêtée après 15 s, *')
    Verifier 'appli en administrateur confiée à l''agent' (@(Get-ChildItem $Dossier -Filter 'fermer-*').Count -ge 1)
    [EssaiFenetres]::Retirer(900004); [EssaiFenetres]::Retirer(900005); Passer 1; Write-ApplisFermees
    Verifier 'celle de l''agent et la fenêtre de Vision : pas de seconde ligne' ($script:Journal.Count -eq 2)
    [EssaiFenetres]::Ajouter(900006); Passer 1; [EssaiFenetres]::Retirer(900006); Passer 1; Write-ApplisFermees
    Verifier 'appli ouverte pendant le blocage signalée' ($script:Journal.Count -eq 3 -and $script:Journal[2] -like '*JeuTardif*ouverte pendant le blocage*')
    Verifier 'navigateur et menu Démarrer gardés' ([EssaiFenetres]::L.Count -eq 2 -and $script:Arretes.Count -eq 1)
    # Un fichier déposé par la session : ligne forgée, noms trop longs, trop nombreux, trop gros, illisible.
    $faux = @(@{ nom = "a`r`n2030 [INFO] faux"; fin = 'x' }) + @(1..40 | ForEach-Object { @{ nom = 'b' * 100 } })
    Set-Content (Join-Path $Dossier 'fermees-1.json') (@{ applis = $faux } | ConvertTo-Json -Depth 4) -Encoding UTF8
    Write-ApplisFermees
    Verifier '20 lignes au plus par passage' ($script:Journal.Count -eq 23)
    Verifier 'ni saut de ligne ni crochet, noms bornés' (@($script:Journal | Where-Object { $_ -match '[\r\n\[\]]' -or $_.Length -gt 160 }).Count -eq 0)
    Set-Content (Join-Path $Dossier 'fermees-2.json') ('x' * 9000); Set-Content (Join-Path $Dossier 'fermees-3.json') '{'
    Write-ApplisFermees
    Verifier 'fichiers trop gros ou illisibles jetés sans bruit' ($script:Journal.Count -eq 23 -and @(Get-ChildItem $Dossier -Filter 'fermees-*').Count -eq 0)
    $script:Etat = [pscustomobject]@{ fermer_applis = $false }; [EssaiFenetres]::Ajouter(900002); $avant = [EssaiFenetres]::Demandes.Count
    Passer 1
    Verifier 'réglage éteint : rien ne se ferme' ([EssaiFenetres]::Demandes.Count -eq $avant)
} finally { Remove-Item -LiteralPath $Dossier -Recurse -Force -ErrorAction SilentlyContinue }
if ($echecs) { Write-Host "$echecs échec(s)"; exit 1 }
Write-Host 'Tout passe.'; exit 0

param([string]$Dossier)
# 1.99.0 : lancé par l'agent dans la session de l'utilisateur pendant une session de dépannage ouverte avec les
# captures d'écran. Tant qu'elles sont permises, un témoin reste en haut de l'écran. Pour chaque capture demandée
# (depannage-ecran.json, écrit par l'agent seul), un bandeau l'annonce trois secondes avant, le témoin s'efface le
# temps de la prise, puis dit « Capture envoyée ». L'image (JPEG, 1920 px au plus) est déposée dans ce dossier, que
# l'agent reprend et efface aussitôt. Il ne prend ni le clavier ni la souris et n'apparaît pas dans Alt+Tab.

$verrou = New-Object Threading.Mutex($false, 'Local\VisionDepannageEcran')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -Namespace VisionDepEcran -Name Natif -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowLong(System.IntPtr h, int i);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int SetWindowLong(System.IntPtr h, int i, int v);
"@
# En pixels réels : sans cela, un écran à 150 % serait capturé en partie seulement.
[void][VisionDepEcran.Natif]::SetProcessDPIAware()
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing, System.Windows.Forms

# Les thèmes de Vision, glissés ici par l'agent : le témoin prend celui que l'utilisateur a choisi sur ce PC.
# @@THEMES@@
if (-not (Get-Variable -Scope Script -Name Themes -ErrorAction SilentlyContinue)) { $script:Themes = [ordered]@{} }
$chemin = Join-Path $Dossier 'depannage-ecran.json'
function Lire {
    try { return (Get-Content -LiteralPath $chemin -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Pinceau([string]$c, [string]$defaut) {
    if (-not $c) { $c = $defaut }
    try { return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($c)) }
    catch { return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($defaut)) }
}
function Valable($e) { return ($null -ne $e -and [bool]$e.actif -and [double]$e.jusqua -gt [DateTimeOffset]::Now.ToUnixTimeSeconds()) }
$etat = Lire
if (-not (Valable $etat)) { exit 0 }

function Capturer([string]$Id, [string]$Ecran) {
    <# Une capture : l'écran de la fenêtre au premier plan (« actif »), tous les écrans, ou l'écran n° 1, 2… #>
    $ecrans = @([System.Windows.Forms.Screen]::AllScreens | Sort-Object { $_.Bounds.Left }, { $_.Bounds.Top })
    if ($Ecran -eq 'tous') { $b = [System.Windows.Forms.SystemInformation]::VirtualScreen }
    elseif ($Ecran -match '^[1-9]$') {
        $i = [int]$Ecran - 1
        if ($i -ge $ecrans.Count) { throw ('Écran {0} absent : {1} écran(s) sur ce PC.' -f $Ecran, $ecrans.Count) }
        $b = $ecrans[$i].Bounds
    } else {
        $h = [VisionDepEcran.Natif]::GetForegroundWindow()
        $b = $(if ($h -ne [IntPtr]::Zero) { [System.Windows.Forms.Screen]::FromHandle($h).Bounds } else { [System.Windows.Forms.Screen]::PrimaryScreen.Bounds })
    }
    $image = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    try {
        $g = [System.Drawing.Graphics]::FromImage($image)
        try { $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $image.Size) } finally { $g.Dispose() }
        $r = [math]::Min(1.0, 1920.0 / [math]::Max($b.Width, $b.Height))
        if ($r -lt 1.0) {
            $petite = New-Object System.Drawing.Bitmap ([int]($b.Width * $r)), ([int]($b.Height * $r))
            $g = [System.Drawing.Graphics]::FromImage($petite)
            try {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.DrawImage($image, 0, 0, $petite.Width, $petite.Height)
            } finally { $g.Dispose() }
            $image.Dispose(); $image = $petite
        }
        $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
        $reglages = New-Object System.Drawing.Imaging.EncoderParameters 1
        $reglages.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), ([long]75)
        $tmp = Join-Path $Dossier ('capture-{0}.tmp' -f $Id)
        $image.Save($tmp, $codec, $reglages)
        [IO.File]::WriteAllText((Join-Path $Dossier ('capture-{0}.taille' -f $Id)), ('{0}x{1}' -f $image.Width, $image.Height))
        Move-Item -LiteralPath $tmp -Destination (Join-Path $Dossier ('capture-{0}.jpg' -f $Id)) -Force
    } finally { $image.Dispose() }
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False"
        ShowActivated="False" Focusable="False" ResizeMode="NoResize" SizeToContent="WidthAndHeight" FontFamily="Segoe UI">
  <Border x:Name="Bulle" CornerRadius="16" BorderThickness="1" Padding="14,7" Margin="8">
    <Border.Effect><DropShadowEffect BlurRadius="14" ShadowDepth="2" Opacity="0.35"/></Border.Effect>
    <StackPanel Orientation="Horizontal">
      <TextBlock x:Name="Icone" FontSize="15" VerticalAlignment="Center" Margin="0,0,8,0"/>
      <TextBlock x:Name="Texte" FontSize="13" VerticalAlignment="Center"/>
    </StackPanel>
  </Border>
</Window>
"@
$f = [Windows.Markup.XamlReader]::Parse($xaml)
$c = @{}
try {
    $nom = [string]((Get-Content (Join-Path $env:APPDATA 'Vision\veille.json') -Raw -Encoding UTF8 | ConvertFrom-Json).theme)
    if ($nom -and $script:Themes.Contains($nom)) { $c = $script:Themes[$nom] }
} catch { }
if (-not $c.Count -and $script:Themes.Contains('Vision')) { $c = $script:Themes['Vision'] }
$fond = Pinceau ([string]$c.Carte) '#FF27111A'
$or = Pinceau ([string]$c.Or) '#FFF2C14E'
$texte2 = Pinceau ([string]$c.Texte2) '#FFCDA8A6'
$f.FindName('Bulle').Background = $fond
$f.FindName('Bulle').BorderBrush = Pinceau ([string]$c.Ligne) '#FF4C2231'
$f.FindName('Icone').Foreground = $or
$f.FindName('Icone').Text = [char]::ConvertFromUtf32(0x1F4F7)
$f.FindName('Texte').Foreground = $texte2

function Placer {
    $zone = [System.Windows.SystemParameters]::WorkArea
    $f.Left = $zone.Left + ($zone.Width - $f.ActualWidth) / 2; $f.Top = $zone.Top + 6
}
$f.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $f).Handle
    $ex = [VisionDepEcran.Natif]::GetWindowLong($h, -20)
    [void][VisionDepEcran.Natif]::SetWindowLong($h, -20, ($ex -bor 0x20 -bor 0x80 -bor 0x08000000))
})
$f.Add_SizeChanged({ Placer })

function Dire([string]$Message, [bool]$Fort) {
    $f.FindName('Texte').Text = $Message
    $f.FindName('Texte').Foreground = $(if ($Fort) { $or } else { $texte2 })
    $f.FindName('Texte').FontWeight = $(if ($Fort) { 'SemiBold' } else { 'Normal' })
    $f.FindName('Texte').FontSize = $(if ($Fort) { 16 } else { 13 })
}

# Une capture à la fois : 3 s d'annonce, le témoin s'efface, la prise, puis « Capture envoyée » 2 s.
$script:Faites = @{}
$script:Courante = $null
function Tour {
    $e = Lire
    if (-not (Valable $e)) { $f.Close(); return }
    if ($null -eq $script:Courante) {
        foreach ($d in @($e.demandes)) {
            if ($null -eq $d -or $script:Faites.ContainsKey([string]$d.id)) { continue }
            $script:Courante = @{ id = [string]$d.id; ecran = [string]$d.ecran; debut = Get-Date; phase = 'annonce' }
            $script:Faites[[string]$d.id] = $true
            break
        }
    }
    $cur = $script:Courante
    if ($null -eq $cur) { $f.Opacity = 1; Dire ([string]$e.temoin) $false; return }
    $ecoule = ((Get-Date) - $cur.debut).TotalSeconds
    switch ($cur.phase) {
        'annonce' {
            $reste = [math]::Ceiling(3 - $ecoule)
            if ($reste -ge 1) { $f.Opacity = 1; Dire (([string]$e.avant).Replace('{n}', [string]$reste)) $true; return }
            $f.Opacity = 0; $cur.phase = 'prise'; return
        }
        'prise' {
            try { Capturer $cur.id $cur.ecran }
            catch {
                try { [IO.File]::WriteAllText((Join-Path $Dossier ('capture-{0}.err' -f $cur.id)), [string]$_.Exception.Message) } catch { }
            }
            $f.Opacity = 1; Dire ([string]$e.apres) $true
            $cur.phase = 'apres'; $cur.debut = Get-Date; return
        }
        default {
            if ($ecoule -ge 2) { $script:Courante = $null }
        }
    }
}

$minuterie = New-Object System.Windows.Threading.DispatcherTimer
$minuterie.Interval = [TimeSpan]::FromMilliseconds(250)
$minuterie.Add_Tick({ try { Tour } catch { } })
$f.Add_Loaded({ Tour; Placer; $minuterie.Start() })
$f.Add_Closed({ $minuterie.Stop(); [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
$f.Show()
[System.Windows.Threading.Dispatcher]::Run()

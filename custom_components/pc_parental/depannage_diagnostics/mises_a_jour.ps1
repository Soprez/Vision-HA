# Mises a jour : derniers correctifs installes, redemarrage en attente, mises a jour a installer.
Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending -ErrorAction SilentlyContinue |
    Select-Object -First 10 HotFixID, Description, InstalledOn | Format-Table -AutoSize
$cles = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
"RebootPending : $([bool](@($cles | Where-Object { Test-Path $_ }).Count))"
try {
    $recherche = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0')
    "PendingUpdates : $($recherche.Updates.Count)"
    foreach ($u in $recherche.Updates) { " - $($u.Title)" }
} catch { "Windows Update : $_" }

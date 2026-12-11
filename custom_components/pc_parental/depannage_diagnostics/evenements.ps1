# Erreurs et evenements critiques des 24 dernieres heures (Systeme, Application).
$depuis = (Get-Date).AddHours(-24)
foreach ($journal in 'System', 'Application') {
    "== $journal"
    Get-WinEvent -FilterHashtable @{ LogName = $journal; Level = 1, 2; StartTime = $depuis } -MaxEvents 40 -ErrorAction SilentlyContinue |
        Select-Object TimeCreated, Id, ProviderName,
            @{ n = 'Message'; e = { (([string]$_.Message) -split "`n")[0].Trim() } } |
        Format-Table -AutoSize -Wrap
}

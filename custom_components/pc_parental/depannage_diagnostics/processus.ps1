# Processus les plus gourmands : temps processeur cumule, puis memoire.
"== CPU"
Get-Process | Sort-Object CPU -Descending | Select-Object -First 15 Name, Id,
    @{ n = 'CPUSeconds'; e = { [math]::Round($_.CPU) } },
    @{ n = 'RAM_MB'; e = { [math]::Round($_.WorkingSet64 / 1MB) } } |
    Format-Table -AutoSize
"== RAM"
Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 Name, Id,
    @{ n = 'RAM_MB'; e = { [math]::Round($_.WorkingSet64 / 1MB) } } |
    Format-Table -AutoSize

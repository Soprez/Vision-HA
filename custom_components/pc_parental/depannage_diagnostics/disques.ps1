# Disques : place libre par volume, sante des disques physiques.
Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' |
    Select-Object DeviceID, VolumeName,
        @{ n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB, 1) } },
        @{ n = 'FreeGB'; e = { [math]::Round($_.FreeSpace / 1GB, 1) } },
        @{ n = 'FreePct'; e = { if ($_.Size) { [math]::Round(100 * $_.FreeSpace / $_.Size) } } } |
    Format-Table -AutoSize
Get-PhysicalDisk -ErrorAction SilentlyContinue |
    Select-Object FriendlyName, MediaType, HealthStatus, OperationalStatus,
        @{ n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) } } |
    Format-Table -AutoSize

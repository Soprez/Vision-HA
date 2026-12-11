# Systeme : version de Windows, demarrage, processeur, memoire.
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
[pscustomobject]@{
    Computer    = $env:COMPUTERNAME
    Model       = "$($cs.Manufacturer) $($cs.Model)"
    OS          = $os.Caption
    Build       = "$($os.Version) ($($os.BuildNumber))"
    LastBoot    = $os.LastBootUpTime
    UptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
    CPU         = $cpu.Name
    CPULoadPct  = $cpu.LoadPercentage
    RAMTotalGB  = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    RAMFreeGB   = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
    User        = $cs.UserName
} | Format-List

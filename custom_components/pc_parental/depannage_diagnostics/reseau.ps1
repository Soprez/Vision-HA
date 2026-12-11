# Reseau : cartes actives, DNS, acces a Internet.
Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' } |
    Select-Object InterfaceAlias,
        @{ n = 'IPv4'; e = { ($_.IPv4Address.IPAddress) -join ', ' } },
        @{ n = 'Gateway'; e = { ($_.IPv4DefaultGateway.NextHop) -join ', ' } },
        @{ n = 'DNS'; e = { ($_.DNSServer | Where-Object AddressFamily -eq 2 | ForEach-Object { $_.ServerAddresses }) -join ', ' } } |
    Format-List
"Ping 1.1.1.1 : $(Test-Connection -ComputerName 1.1.1.1 -Count 2 -Quiet -ErrorAction SilentlyContinue)"
try {
    $r = Resolve-DnsName -Name www.google.com -Type A -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 1
    "DNS www.google.com : $($r.IPAddress)"
} catch { "DNS www.google.com : $_" }

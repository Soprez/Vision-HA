# Les 150 dernieres lignes du journal de l'agent Vision.
Get-Content -LiteralPath (Join-Path $env:ProgramData 'HAParental\agent.log') -Tail 150 -Encoding UTF8

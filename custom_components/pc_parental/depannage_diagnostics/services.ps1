# Services en demarrage automatique qui ne tournent pas (certains s'arretent normalement apres usage).
Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" |
    Sort-Object Name |
    Select-Object Name, DisplayName, State, ExitCode |
    Format-Table -AutoSize

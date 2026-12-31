<#
.SYNOPSIS
    Agent Vision : supervision des PC pilotée par Home Assistant.

.DESCRIPTION
    Interroge Home Assistant en boucle et applique sa décision :
      - verrouillage de la session (réappliqué si elle est rouverte) ;
      - fermeture des logiciels interdits ;
      - blocage de sites via le fichier hosts.

    Prévu pour tourner en compte SYSTEM, lancé par une tâche planifiée au
    démarrage de la machine. Voir install.ps1.

    En cas de perte du réseau, la dernière décision connue est conservée
    pendant OfflineGraceMinutes, puis le PC est laissé ouvert : une panne
    de Home Assistant ne doit pas condamner l'ordinateur de la famille.
#>

[CmdletBinding()]
param(
    [string]$ConfigPath = "$env:ProgramData\HAParental\config.json"
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:Version           = '1.134.0'
$script:LectureFinie      = Get-Date   # 1.130.0 : où passe le temps du démarrage (Write-DureeChargement)
$script:Racine            = Split-Path -Parent $ConfigPath
$script:JournalPath       = Join-Path $script:Racine 'agent.log'
$script:EtatPath          = Join-Path $script:Racine 'etat.json'
$script:NoirePath         = Join-Path $script:Racine 'liste-noire.json'
$script:NoireVersion      = ''
$script:NoireConnus       = @{}
$script:NoireHosts        = @()
$script:NoireSignalees    = @{}
$script:DnsPose           = ''
$script:Tentatives        = @()
$script:DerniersBlocages  = @()
$script:AppsInterdites    = @()
$script:BalayageApps      = 10
$script:VeilleApps        = 'Vision-Lancements'
$script:VeilleActive      = $false
$script:VeilleForme       = ''
$script:AlerteApp         = @{}
$script:AvertisDits       = @()
$script:PreavisDits       = @()   # 1.85.0 : seuils de préavis déjà annoncés
$script:AlerteAppRepos    = 30
$script:HostsPath         = "$env:SystemRoot\System32\drivers\etc\hosts"
# Garde-fou : un domaine bloque tres frequente ne doit pas faire enfler le
# fichier hosts sans limite.
$script:MaxSousDomaines   = 60
# 1.93.2 : reconstruction de sécurité du fichier hosts, même si Home Assistant n'a rien changé (Sync-HostsSiNecessaire).
$script:HostsSecuriteSecondes = 600
$script:HostsEtat         = $null
$script:HostsDureeMs      = 0
$script:FlushDnsDemande   = $false
$script:ChargePrecedente  = $null
$script:DernierVu         = @()
$script:Recents           = @()   # derniers refus (apps et sites), pour « Bloqué récemment »
# 1.94.0 : dépannage à distance (depannage.py côté Home Assistant). Fermé tant que HA ne l'a pas ouvert pour ce PC.
$script:DepDossier        = Join-Path $script:Racine 'depannage'
$script:DepJournal        = Join-Path $script:Racine 'depannage.log'
$script:DepActif          = $false
$script:DepJusqua         = [int64]0
$script:DepEnCours        = @{}   # id -> processus lancé, début, délai, fichiers
$script:DepResultats      = @{}   # id -> résultat à rendre, renvoyé tant que HA ne l'a pas acquitté
$script:DepFaits          = @{}   # id -> date : un ordre n'est jamais lancé deux fois
$script:DepProchain       = [datetime]::MinValue
$script:DepErreurDite     = $false
# 1.99.0 : captures d'écran du dépannage, seulement quand Home Assistant a ouvert la session avec « captures ».
$script:DepCapturesPermises = $false
$script:DepCaptures       = @{}   # id -> demande de capture en cours (début, écran)
$script:DepEcranJson      = ''
$script:DepEcranVerifie   = [datetime]::MinValue
# Le script du témoin vient de Home Assistant (depannage_temoin/temoin.ps1) au premier échange d'une session avec
# captures : il n'est jamais dans ce fichier, pour qu'un antivirus qui s'en méfierait ne bloque que lui, pas l'agent.
$script:DepEcranSource    = ''
$script:DepEcranEmpreinte = ''
# Quand chaque domaine a ete remonte pour la derniere fois. Sert a faire
# tourner le choix, pour qu'aucun ne reste invisible.
$script:VusEnvoyes        = @{}
# Signature et emplacement de chaque programme, vus une fois pour toutes :
# lire un certificat coute cher, et cela ne change pas entre deux tours.
$script:Signatures        = @{}
# Au-dela, pas d'empreinte : le calcul lit tout le fichier.
$script:EmpreinteMaxMo    = 400
$script:MarqueDebut       = '# >>> Controle parental Home Assistant >>>'
$script:MarqueFin         = '# <<< Controle parental Home Assistant <<<'
$script:JournalMaxOctets  = 1MB
$script:NomTache          = 'HA Controle Parental'
$script:MoiMeme           = $PSCommandPath

$script:Aumid             = 'HomeAssistant.ControleParental'
# La sonde tourne sous le compte de l'enfant, qui n'a aucun droit sur le
# dossier de configuration — c'est voulu, le secret y est. Son dossier est
# donc posé **à côté**, et non dedans : sans droit de traversée sur le
# parent, des droits sur un sous-dossier ne serviraient à rien.
$script:SondeDir          = Join-Path $env:ProgramData 'HAParental-session'
$script:SondePath         = Join-Path $script:SondeDir 'sonde.ps1'
$script:ToastPath         = Join-Path $script:SondeDir 'toast.ps1'
$script:DemandePath       = Join-Path $script:SondeDir 'demande.ps1'
$script:LogoPath          = Join-Path $script:SondeDir 'vision.png'
$script:TrayPath          = Join-Path $script:SondeDir 'tray.ps1'
$script:EtatSondePath     = Join-Path $script:SondeDir 'etat.json'
$script:FermesPath        = Join-Path $script:SondeDir 'fermes.json'
$script:MaisonPath        = Join-Path $script:SondeDir 'maison.json'
# Les actions d'un Décideur ont leur propre dossier, à côté de celui de la sonde : voir Initialize-DossierGestion.
$script:GestionDir        = Join-Path $env:ProgramData 'HAParental-gestion'
$script:EstParent         = $false
# Le nom du lieu (« Maison », « École »…), tel que le relevé le renvoie : il titre la fenêtre et les notifications.
$script:Lieu              = ''
# Les modules actifs de Vision (1.82.0), tels que le relevé les renvoie. $null : Home Assistant ne dit rien
# (serveur plus ancien), donc tout est actif. Gardés dans etat.json pour la grâce hors ligne.
$script:Modules           = $null
# Soutien du projet (« soutien.actif » du relevé) : décoratif seulement, déposé dans etat.json pour la fenêtre.
$script:Soutien           = $false
$script:DnsAncien         = ''
$script:DohPose           = $null
$script:ScrRetraitDit     = $false
$script:DerniereMaison    = [datetime]::MinValue
$script:VeilleRestesFaits = $false
$script:DemandeTemps      = 0
$script:Raisons           = @{}
$script:RaisonsCodes      = @{}
$script:TrayRenouvelee    = $false
# L'œil de Vision (PNG 96 px, le même dessin que sur la veille et dans la fenêtre), posé à côté de la sonde pour les notifications.
$script:LogoBase64        = 'iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAbkUlEQVR42u18e5hdZXnv7/2+ddl77dtcMpMwuUwuJIFJCBcJCAgJSAXveupEQURtj7b0Ea23U7TqzrZUaT3WY6Xaelp7RHuEjH2eStESpYWAIFaakJgEciHJkGQmyWRu+7pu3/eeP9bek5nMnmQSkhA9+/ck/yRr7fWt9/e+7/fevgU00EADDTTQQAMNNNBAAw000EADDTTQQAMNNNBAAw000MBvM+h8XyCDCdm11LN9GbUd2UYAsHo1dL1rn3gCAgAG2pdxd9c2Rm4tE4gbBJyKwLNZ8QQgVm9fxmu7tnEul9Ov5Pey2axYu30ZPdG1jVYDml7h7/1WEsBgQnePQNc2Pl5AP+v+k4wpzI6kIecWw2ClYJrFxBcRSAJc1W4iBitielETH0oa5q+Kodof6KDvd3r+YvR4grF9GaGnW58P1vGqEZDNZsWy7dupu6trgtCfXpNdbkh6u6/DRVLQokDri4m5NWHFhCQBBqBZg+u8iCABAqBYo+S7mokGTSFeUJpfsoTxUqj4R9ety22t3bOuu1sC3dh2BiztN4aAmuDX9PSo2r/94j2fmSmFdV2g1Z0MvDFtxa2QNbTW8HUIpTU0syaq+X6aYt2RRTBDCCIhhYAlDAghYJBA3q/4BPybKeQDSvtPX/Pglw+PJ2NbV9c5J+JcEUDcvU6gZ40mRMr7VHd2npDqKgJ9KGS+NGXZMzUzyoEPzTqMREzEYEHRMk91rcxgEEgDzMyAIGE4pgVBhFLoHybwM0rhAceWG6/8Xu7lyB2C0L1OUM8a9VtBQDabFeO16hfvzs5XpL4giLpNIZOCBDwVINBKRYshcRbXxQBrBmAIKePShGJGoMOiZu6RLL94zUO5fWP7EoCzvU+cVQIeX5U1btyQC//uNR82ly9ufx+R+LDSalnSiiVLgQeltSZCpJxTupWztvEzAE0gCCKZMG0UfbcohdzGrL993YP3fmf8O/xGEZDNZsVaAJTL6Sfffc8SU1jfcUz7Ok8F8FUIxVoBJKj2fEGAPscBybhnctUyJAlpSQO2NFEMvHXM9PHXPZjry2azAgDOxv5wpgmgx1dlZU1jnn7P5z8niD5lCpkpBV4IQICICDjm1pmh3QAibgLnigMCdCWAiJnV/ZyP/WFmAnTCihmh0kcC1ve+7sEvfuNsWQOdSa2vaciT775niSmtv3YM+5aCX0GolRYkxNgTGRAxE9oLoV0fTdcugT+QR2XvAMgQZ48IAjjUiC9og9WWxsgzOyFiFoRtQLtBRAbXrIKVQVI6pg1X+esD5X/0hofu28lV6z5T1nBGCKhpxk9uvdue0dpyl2JeawkjU/TdEARJIIKOPD0IUAUX8QXtyFx9IczmBPKb9qGw5eXIKZ0L/68ZqRXzkL58PoLhEkZ/uRvlvUcgHRvCENVtOjIHAlTCjBmBVqOh5s+faWt4RW9cq9OM8/XfSpj2TaN+BZq1irLVKCA0Mg50JYByfbTefAna3nw5wnwZB/9xA0ov9kEmY8cS27Puggiq6CJxUQdmf3AVjFQcRx/djJFndsIfKkI6diSZY0QoSUImzNgka3il9abTJmBdd7esJVM/f88X7jYE/ZkhRKbke8e0HgBJgioHIFOg6bWLkX7NAjRddSFKL/Zhz1f+FbrsQyZssNLTWi1FkXqkmxNkWnPiNC0XRlJAlTwIx8LCT78VzuJZcA8OY/CnmzH4+HYAgIxbY+s6kTWMl8U5IaBmfv/ytk+nZibi/yth2r83SeurUYaq+IjPm4GWG7uQuXIhhGMjHC6h968fhXtgENI5ufCpqmA6FNChiOJWOVHKWkWUC0NDGFWhMZ2chLKH2NxWdN59K2QqBpICpRf6cORHz6G0sx8yYR8XMbESJGTGiqMUeN85XKr88Tse/krhdF3SqRJAnM0S5XL6P95zz9WOsL8VM8zLR93ycVovoCo+yJBou/VStL5hBWTMhCp7INPAy3/zUxS29MJIxU8s/OrqlCcAJsSaXTizynDaK3DaKiBRFYomlAfiKB+Jo3zIgTscA4ghbT2Wfp2IhLBQQWpFJ+Z95A3QbhApRRDi6PotGHh0MzhUk6wBDJWJOYYbBpvK2rvrpgfv+yVns4JyOcYphBF0ev7+c38mCP/DlqZVDryQiIwJWl/24CyehQvWXAPnwllQZQ8cKBgZB0d+9BwO/8uvTip8EgwdCGhFyCzIo7VrGJkFeZhOABKR0I+/njUQlE2M7k1jcHszRvemISRDmHrS9fVImPmOlWh/+5UI82WQISEdG+Xdh9C/7hco7zoU7Q3jrYE5dEzb8FTga8Zf3vDQvZ8/1X2Bpiv8nu41Yk1Pj3rq3Z/7dnMs8aEht8jMmqkaXpIgKC+EkAKtt6xA262XggwZWQIRhG2ivO8Iev/qJ2PR0FR6QsQIPQkrFWDO6n5uvXgYRAzlE3GtmkSTiwygiAhpKYAJg9ubsX/DbPgFE4atpnZJtbVoRucn3gRnQTu0G4CZI80PFQYe3YzB9VuglYa0jWOREmtNJKgllqRht/S/r3/o3g+v6+6W3T3rplXultOJ7wfavzkm/Iwd/9CQWwpALCYIv+zDnpnB3D94PZqvvxjaD8GBAslq+G9I9H3vKXiHhkGWMbWREqBcicyiApa8czea5g6QdhVxqAlkgohBhCn/AoAOJLQSSM4uoWXJCCqDMVQGHAiTT5gZa9dHOFxG09UXgpUGCQEOor01taITzoUzUdl9GMFwCaL6DkREDEYlCMKmmLPy9ouunf2mdX/78LLu7bKru5s2bNjAp01ALbnq2b6dn3rP5z+XtuOfGvVKIRGZY7UbQdAlD+mVizDvD2+GPasJquhWCw2RuYq4heL2gxj48SaImDVluEnEUK5E22VDWPy2XSDT1Dq5ekS2Xp2HjGt4fTaBwBBgZmiu/dTESlKNDO1LSFuh7ZIh+CUTxQNJSFPXN3wGyDTgHRqBs3Am7I7mSPjV3ES7PuyZTcisXAR/sAh33wDIrpIQpffSVX6YsZ2V7734OvWmdd/asGHDBs5ms+JEJNCJWoOUy+mnbr+n2dDWDyzDuKUUuCFQ9fc135mvoOXGLnTccT04CMGhHlt0LQcQtoneb6xHcdt+iLhVt+5DghG6EpkFBSzt3gmtk6Fc/Nles+3SAjQIAhz2/nNbsO87HSCDYraAIaPnhIrhehpKMaSk42rSBCKGtDR29CzC6N40jJiqvycIgq74SC6bi867b4H2gomtB80gQ4BMA33ffwpDj2+HkT5+L+MwYcYMPwzXh8K/7fr/e99wTZbTtoDaDY/cfk9zgq31Ccu+Ie9XQqoJnyYLX3sBxrLdcQsWtonK/qMYeGQjyJBTuh4OBcxkiMXv3AMpPIj5Hz1gXXDNqK6MWNCBQOhJzLi8YASDFkovONv3hrx1d5H2HHBRqii0NplIp034vobWDKoKblx1AZnOIoZ2NEN5Mip617MCQyIYLCC5bA6slhQ4VMdIqFo0K430FQsQFioo7eiHjFvjNjQSvg7DlB1fEirc9M4V1/xw6f1/XuFsVuTqWIJxIuG3sLU+ZpgrR9xSQETm+EUE+RJab74EHe99XSR85kmNKgaDDIn8c3ugKj6MZBysdf3imCbMXdWHWKaMwG9WseZLShx4koSlAYLSIcUAsbN0Sf7DH/3L1l37NVW8KOyO2xKLO+N41+vb8IG3zkIiLlEsqzFrIIpyCLvJw9xVB/HSj+dDGlxXGUgIhMUK8s/tgbNgJtjza5VDjGdUewE67rgeIMLgY7+GkYxHyscMAhkjbilI2fGVLSHWP3L7PbdQLlfXEsTJhF/wyuFE4WuQITD7zhvQcft1Uwo/ulxABwHKew6DDAmu88ZEDOUJZObn0do1hNA1QQgIrChaXnSPCqN1/3rXEP1yyyikJCQdA0nHABGwdXcJf/L1PXjHJ7Zi654SUkkDSvFEF1eRUTg7Pw/libEEr57SlPcchg4CUD1TGU/C7ddh9p03REVErcfkQERmwSuHMcNc2cLW+kduv6eZcjnN1dL2JAKymEr4wpj00Pe+DjPeeBmUG1TDvzr+VFc3tf4RuAeqkU+9mj8BYEJr13C1xCAhdEGowz9rgmkqpUFBGFDccTQA/uGDD7YkHAECWGuGrv6mExNobzHx3PYC/tsnt2Hr7iISjoQa90zmKPxt7RoGmOrvgJpBlgH3wDC8/hGQaaDuFBJF4bByA8x442V1PQGRMOqRkMUxEkQtzl+bBR6/LTujRRsnFv77bkDmqkUIhorjWyp1HSoZAl7fyFguUA86EIg1u8gsyEP7BBIammLQBx+c5e9d1x6Lx7WTSKvAD+gPf/9D8x79yfq04ySh9MRdVGsgCBnNaQNDowE++VcvwfU1pKBx3pmh/SixizW70IGYIhojqIoPr28k0uwpE5YoBA+GishctQgd77vhxCRoa/3P3nFP61qs5VrLM1pBNcOVOvzblO2szHuVoK7w77geLTd2QZW8sfj+BMkbSBD8o/nIbdV1UQwdEpxZZZhOOCEyCZQBZ/B7Hd/90u8uuWnVmxde85qrlvY81NOcTCWh9dQZdI2EZ7bk8cC/HkIqNdEVsSaYTghnVhk6pLpuiKqu1j+aBwmq6zrrFfYmBCSTSKgECcteGbONB8cnaHJd9zq57Jsf4Zu6//RTjml9LO9VQjHe5x8n/DBfOanwa56FDIHRZ3fD3X8UZE6OgEgAKpCYsWwY6XkFqECOeTMhCKGS+NRXnjOefe5FS4WejMXi4FMoWQ+OBHjXze3HRcUEaWm4Q3GM7ktDWho4PkMmAKGC1ZZBasU8INQ4acuaCNoNkLioA0baQX7T3khOx/YE6YZBkLRji2+/6FrzP7sGN6xb1i1E97o1+pk7sm2GEJ+1pBxrFka++fSEP96f+kfzUy6emSAkw2mrRNpPx9xJ3BLY0VvC7gMK7TOaWBrmCTX/eHcUswR2vlzBrt4y4pbA2K0UWYHTVoGQfILyRM16p0943dB8fIBCLMCAFHTXbHtbK9at0QLEuHYRjpIprioF/sMxYUrWWoOj7O+0hV9blDENaxE8yX1JSTg67KPiKQCa+BSbNUIQKp7GwLAPKSe7keOfebprPxkJquIDKoqkHcOWrvKfDFR49XXfzx0BMQSBGLkce/uxz/P8H3LK2h1LxIVyfT37A6vRsvr0hf//K6LqqouWGy7GvD96A2AILZlkAD0YhOEDN/bct5uzWUEgFgCwFlmy2/OmFNQUeMGzZmdrf8vyTmHNymgO1ZQRzLQqqeHJ3cak0jIISjHami3EbTEWap4KtGbEbYG2ZgtK8cRkqs4zT3ftJ9gSwKGC2ZrUTUtmC0pYh0LoRxk86+e/9+kUcjnm6hQacsjxtT1fqxhzZ/y9yrtbS3sO/zu1OofKv9wjijv6dDQychptT0GwZqRPWHzTKmqmkDiWmQoBVHyNxZ0OlsyLw/U1hDgV9wO4vsaSeXEs7nRQGX8/R+6nPBCvdtGmqo1wtPbTGRRghoiZKO7q16WndwlOWYdUED4GL9ySbLa/9rrvfKVA1e1IHLsFdO3XPllpWth6vypWtg7/6qXH/MA/5D6/XxRf7NMidmokMDNICJitSbCerIFjwiBG+UgMrCcKI1SMZELiXTe3oexG8fx0IQWh7Gq86+Y2JBMS4fiMmDjqoB2JjfWRJ0dwBNYMszUZlaRPRflqwn+xT7vP7xd+4B8a2bjnMVWsbE3HWv7mym/nytUcgCdkwgRwNpsVl33106Wmhe33s6u2jmzqfcz3vYkkTNMd1F4i0qL6L8FMEAajfMhBUDYmbIxSEgqFEHe+dRauXZHGcD6EaZycBNMgDOdDXLsijTvfOguFQjihQkqCEZQNlA85EEb9KCia5BWwZqSnVp4por4Jwve9QyObeh/jitratLD9/su+/+lStur769aCcrmcPkZC6/1cCSaTELemaQkEDjXsjqaoqzTFPcLUcIdjUfvQ4jHfTACUZsQsga9+YhFaMuYYCfXckRDHhN+SMfHVTyxCzBJQmsfEx5ogLMbo3jTc4RiEqae0Xhm3YHc0VfcBmp7mx606wg+2Ni1svf+yr0bCP36ga1I5utZEuO3Lf+r/8Zvf/rw7UJzvHS0UzfZkOx8tpZSEttszdFJLiCQIIxNHcdt+BEcL9ZOx6kSDDgVmdA1HNbhaMkYEz9eYOyuGG1c2YevuEnbsq0RlXEkQgkDV6d6KpzFaULh6eRr/sHYpLrkwiWJJTdR+RNMU+zd0wBuxq5MVNGnfYi9EfP4MzHjDimpTZhrqZhoo7jiovS0Hpi38KfsB9UgIjhaKRluqjY6W0kEY6FhHy0lJYNaQMRte/3A04mHV20ciN1QZjCHW7CE5uwzlT8yIXU9jTruNd93chrZmE0dHAwyOhCi7Cn6gYUiBixc6+Nhtc3DfRxeiY4Y9SfhRCUJhcFsL+n81M5qY4CkquK6PpqsuROqSTmg/OGkUSIZEfvM+HWzvF77v9+c39f67nobwT9qUr924/o6vJOzK4EfIEMszKzovjzenltEFad302sWCA1W/SX5cQ2bf/3zkhOk8K4LhhOh6704YTjA25zM+rBSCkEoZKBZD7Hq5goHhAADQ1mxi8bw4kkkDhUI4du047wAhGWHZxPZ/WoKwbIAkn9CdzP/UWxCfOyPKZkX9AAIEkCkx8uwuzf15URkubBvd0ruJQ73Vi7fef8v3Tyz8aU1FMDMREe99fzbWWwrWIAyvT1+x4LVOJrlczGuOSAj1hFr4JN94Si3JPJZ2vwTli7F24njU2o6vSktyAqMCZAiMPLtL65eHRXm0uDW/ce+zMIynOhPmugXfzbk12Z2BsZRa9Rt4svszd+hQr85cMf+qeCZ1Cc3OcOY1CyEsSRyoyQuuNeW3HUDvNx6FsM0T5gWha6DtsqNYcMvL0GG0N9QrG0QNeR6rXtZVUk3VSTnG3vXzMPD8DBix8IT1H+0F6Lz7ViSXzYGu+JO1nxlkSmhf8eh/7QEfHKXKaOHXoxv3/acwxBM39Hz5+8fL7BWNpUSJWrX5n82KD3zz3s0fXLE65fYPx5G2hPDULPfAEMlMnM2mBHGoqrZ57KU4VLAvaEJlzxF4fUMnGEshCJNRPJBEsd9BprMAMxVABxLgyZMPggiCJp+tibQ7cmlBwcTuhxdg6IUWyJiq6/ePab+HZNcctL/lismuJzr+B2Gb8A6N8OjPd5AaKFB5JL+lsGX/RjKM/1jV86V/ymaz4okNG6Y5oXo6o4nRwTfecNtnf5dLwWtjna1difkzVxuW4cQumasTF3UIhCqaFBgb1OHTHsyau+pgtVvGUL7EORnMmt8+kQDmqBZmSJRe7NPur/eL0A/LpX2Hn3B7B7dTwnx21Q++9M8MpmrOcOZHE+u5pMfuvHe2zI/8kdGcXJq5aM5rLSc2my5II3VpJ5upOGkvGLMG1hpGMv6bMZpYrICEmKD1QaHChc29xP15+GX34OiLB54Nh4s7VLrpmzc/8LmD03U5Z4QA4NhI9uPvz86SRfc2lmJ5anHHpWZL8lIzFTfsZR2cWDiToPQxa2CGsEz03r/+vBzO7fzILdB+MDb5QYYApEBpz2H2tvVRUKiEwVBxc2FX32ZSeqtKxn5w43dzh875ePq4uj0RiJmZNrz7C1fqSuVtsdnNlycXzLzCjNsXiI7MRGvgqMau3RD7vv4TuPvPo/H0j70JMmZEmS8RhG2Mab3uG0VQ8fqLew9vdA8ObxLx+MOrHvric0TENRmcdtX0lda+x5veU3d9uTnsG3w7xcwb0ks6VphNiUvNlBNZw4J2gEHaDyHjFtwDQ9j3tR9DlXxIx3p1DmiUfciEhfkffzNic1qgyj6EbQDMKO09or0X+0WQr4TBSHFzfmffFnaDJ42O1h9d/63PDJ9KpHNWCTh+pggAnlhzz0pdCceswUrELkA6jsTyORzraCbthxCWAffAEA5+dwMq+47CSMWmR8IZbJjE58/A7PevQmxOC2pr8oeKXHy+l/RAAYHr9xf3HN7o9g1vEnHj4dXr7vvV8e/6SiHP1EvlNmzgSDez4oPb/vzgf3/9W58P+oe0d2TUZ0YejFZ1aNRWzCwTNgOA3Z6h1GWd8PqG4b58FMIyolGXs3RUrPbbqlhBasU8zL3rd2DPaoKu+KzcgMt7j6CysZeCwULFHcxvyW/b/3Q4Uvo3c3br/1n13dxLWWTFE9gAOsnE86tiAVNZw9NrPrPcc/01VnNqaXLpBVcbTqzTiFmgpA1n+Wy22zMQtkkDj2zEwCOboLzohAoRxmbwz4TgmQFV9iBtE21vuRxtUazP3pFRlLceJC56CCseVNnrLe45vNE7nP8v4Rg/PRtaf9YJqPnHtdks5XI5/dRdX25Wh0e7Gbws3tFysd2eniti1pxY2kmSY4GaHSSWdujgaJ6O/nQLFbceAAcq8seiOhjFp/Nm0XyP9kKQKZFcPgcz3rCCzRlpLu3oEzxcBpd9uPlyUbv+Ae9Ifr/bP7QDmp70Frb+5JZqIW1tLsdnyy7P6cc6Hrvzs7PFaHgrES8xU87c+JzWpWbGmccGtVqmRbItCaMthbDocn7jXpRfOgLtBUSCorh8wkdTeIpXqX14QIOjBJCdRe1IX7EARjJG4UABaqAIP/CZQh4MRssvVw4M7ggK5f3MtFNnjEdvfuBLB49f+1nbj87FpjfeGgDgmd/PtrjDpYsR4mbTsTrNltQsqzU1WzjWbDJka7w1DZmKwRsqoLijH/5wkVXJY4Sqdh4iOhLB49p5zBxNJoNhSMiETVZzkpJLL4DdkoIquKgM5sGhGtRl/6A/WDgYDBUOBWW/FwYeizUnXrj2H3JD4wR/SoftzmsCxucN1WM9DADPfPyrcXXwyJLADZYTiSUibs21m1MzzbbUImkaGXLMlLDNmBRSshtAlTyEpaqvHjdvWutgGXEbRsKGTNigmAmlldJe4HI5KKggHA0GCi95w4XDuuLvZ9Y7zZi5Vc5u33nt1z5ZqVV+o1D33H3K7FX5ZFm1sEfjN7XnPvx3Tjm/78Kg4l8qIS4my7CFIdtE3EobyVhaJmNN0rFSIm4lSYo0AMETX0Kz0nld8Yuq7BdU0R0Ji25eV/y8DtUA+6GnoF8w49ZmJz1/95Xf/oPy+KABZ9HPn3cEjH9+NpultYg+bXOMjKzjDyNWQbkNnp7JSrcSaJaUsg2CmqRjt0FQ9cMmVYuKjscOQPOIUmqAwYdIikHY4nAczoDVDPfKb+cmCH1t1Ac/J67mfCVgEhm14YB6F+y8++t270h/0i6gVSlo0tFHtlhIlhLCS2Gws+mC4pJvfMybKiDAeSD085WA48rewNqqdUSZ3vQPP9cOlQPAWgDVMBLni9B/Ewg4KTH1/vN8FnQDDTTQQAMNNNBAAw000EADDTTQQAMNNNBAAw000EADDTTQwKuA/wfsJ9CT0p9IbwAAAABJRU5ErkJggg=='
$script:IdlePath          = Join-Path $script:SondeDir 'inactivite.json'
# Niveau sonore (1.93.4, module « son » de Home Assistant) : une seconde sonde dans la session de l'utilisateur, qui
# écoute tous les micros et n'écrit que des nombres. Lancée seulement quand le relevé dit « son.actif ».
$script:SonPath           = Join-Path $script:SondeDir 'son.ps1'
$script:SonSortiePath     = Join-Path $script:SondeDir 'niveau-son.json'
$script:SonReglagesPath   = Join-Path $script:SondeDir 'son-reglages.json'
# 1.95.0 : l'animation « trop de bruit », lancée par la sonde du niveau sonore (à côté de son.ps1).
$script:AnimPath          = Join-Path $script:SondeDir 'anim.ps1'
# 1.97.0 : les animations jointes aux messages (pc_parental.envoyer, champ « animation »), lancées par la fenêtre de Vision.
$script:AnimMsgPath       = Join-Path $script:SondeDir 'anim-message.ps1'
# 1.100.0 : l'écran de blocage couvre chaque écran branché (fenêtres ajoutées ou retirées pendant le blocage) et prend
# toujours le fond du thème (il était blanc tant qu'on n'avait pas changé de thème).
# 1.96.0 : l'écran de blocage de Vision (à la place de la déconnexion de la session) et le compte à rebours avant une
# fermeture. Scripts et états écrits par l'agent seul (lisibles, pas modifiables par l'utilisateur).
$script:VerrouPath        = Join-Path $script:SondeDir 'verrou.ps1'
$script:VerrouEtatPath    = Join-Path $script:SondeDir 'verrou.json'
$script:VerrouVivantPath  = Join-Path $script:SondeDir 'verrou-vivant.txt'
$script:CompteurPath      = Join-Path $script:SondeDir 'compteur.ps1'
$script:CompteurEtatPath  = Join-Path $script:SondeDir 'compteur.json'
# 1.99.0 : le témoin du dépannage et les captures d'écran, dans la session de l'utilisateur (script et état écrits par
# l'agent seul ; l'image, elle, est déposée par le script et reprise aussitôt par l'agent).
$script:DepEcranPath      = Join-Path $script:SondeDir 'depannage-ecran.ps1'
$script:DepEcranEtatPath  = Join-Path $script:SondeDir 'depannage-ecran.json'
$script:VerrouPid         = 0
# 1.130.0 : l'écran dont le temps d'affichage est déjà au journal.
$script:VerrouPidNote     = 0
# 1.134.0 : la session dont l'écran de blocage a déjà été demandé (-1 : aucune).
$script:VerrouSession     = -1
$script:VerrouLance       = [datetime]::MinValue
$script:VerrouLancements  = @()
$script:VerrouRepli       = $false
$script:VerrouActif       = $false
$script:VerrouOrphelinsVus = $false   # 1.111.0 : écran laissé par un agent précédent, cherché une fois
$script:VerrouJson        = ''
$script:VerrouProvisoire  = $false    # 1.120.0 : écran posé avant que les sites fermés soient appliqués : pas de Chrome
$script:PremierReleve     = $true     # 1.120.0 : rien de lourd avant la première réponse de Home Assistant
$script:DelaiHa           = 15
$script:VerrouCodeRetour  = $null
$script:VerrouRelever     = $false
$script:TacheRetour       = $null   # 1.117.0 : la réponse de Home Assistant au dernier « Tâche faite »
$script:VerrouScriptsJson = ''
$script:CompteurFin       = 0
$script:CompteurJson      = ''
$script:DemandeTempsMotif = ''
$script:SonVoulu          = $false
$script:SonReglagesJson   = ''
$script:LangueSession     = ''
$script:FormatsSession    = ''

# ---------------------------------------------------------------- Langues
# Les textes affichés (fenêtre, notifications, messages) viennent des dictionnaires de pc_parental/client/langues
# (fr, en, de, es, it, nl). Home Assistant les glisse à la place du marqueur ci-dessous quand il sert l'agent :
# un seul fichier, une seule empreinte, et la mise à jour automatique les apporte avec l'agent. Copié à la main,
# l'agent lit le dossier « langues » posé à côté de lui. Les journaux (Write-Journal) restent en français.
# Les mêmes fonctions sont recopiées dans install.ps1 et uninstall.ps1 (essai/i18n_agent_test.py vérifie
# qu'elles restent identiques), et glissées dans la fenêtre de la session (Get-LanguePreambule).
$script:LanguesJson = @'
@@LANGUES@@
'@

function ConvertTo-Dico {
    param($Objet)
    $h = @{}
    if ($null -ne $Objet) { foreach ($p in $Objet.PSObject.Properties) { $h[$p.Name] = [string]$p.Value } }
    return $h
}

function Initialize-Langues {
    <#
        Charge les dictionnaires : le JSON intégré ({"fr": {...}, "en": {...}}), sinon les fichiers
        <langue>.json du dossier donné, lus explicitement en UTF-8 (Windows PowerShell 5.1 les lirait en ANSI).
    #>
    param([string]$Json = '', [string]$Dossier = '')
    $script:Dicos = @{}
    $script:LanguesTout = ''
    $tout = $null
    if ($Json -and $Json.Trim() -and -not $Json.Trim().StartsWith('@@')) {
        try { $tout = $Json | ConvertFrom-Json } catch { $tout = $null }
    }
    if ($null -ne $tout) {
        foreach ($p in $tout.PSObject.Properties) { $script:Dicos[$p.Name] = (ConvertTo-Dico $p.Value) }
        $script:LanguesTout = $Json
    } elseif ($Dossier -and (Test-Path -LiteralPath $Dossier)) {
        $morceaux = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $Dossier -Filter '*.json' -ErrorAction SilentlyContinue)) {
            try {
                $brut = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
                $code = $f.BaseName.ToLowerInvariant()
                $script:Dicos[$code] = (ConvertTo-Dico ($brut | ConvertFrom-Json))
                $morceaux += ('"' + $code + '":' + $brut)
            } catch { }
        }
        if ($morceaux.Count -gt 0) { $script:LanguesTout = '{' + ($morceaux -join ',') + '}' }
    }
    Set-Langue
}

function Set-Langue {
    <#
        La langue des textes : celle de Windows ((Get-UICulture).Name) ou celle donnée, réduite à deux lettres ;
        une langue sans dictionnaire passe à l'anglais. Repli de chaque clé : la langue, l'anglais, le français,
        puis la clé elle-même. Les heures suivent la culture donnée (Get-Culture), sinon celle du processus.
    #>
    param([string]$Langue = '', [string]$Formats = '')
    if (-not $Langue) { try { $Langue = [string](Get-UICulture).Name } catch { $Langue = '' } }
    $code = (([string]$Langue) -split '[-_]')[0].ToLowerInvariant()
    if (-not $script:Dicos.ContainsKey($code)) { $code = 'en' }
    $script:Langue = $code
    $script:LangueOrdre = @(@($code, 'en', 'fr') | Select-Object -Unique)
    $script:Culture = [Globalization.CultureInfo]::CurrentCulture
    if ($Formats) { try { $script:Culture = [Globalization.CultureInfo]::GetCultureInfo($Formats) } catch { } }
}

function T {
    <# Le texte d'une clé, champs {nom} remplacés : T 'cle' @{ nom = 'x' }. #>
    param([string]$Cle, [hashtable]$Champs = $null)
    $texte = $null
    foreach ($l in @($script:LangueOrdre)) {
        $d = $script:Dicos[$l]
        if ($null -ne $d -and $d.ContainsKey($Cle)) { $texte = [string]$d[$Cle]; break }
    }
    if ($null -eq $texte) { $texte = $Cle }
    if ($null -ne $Champs) { foreach ($k in @($Champs.Keys)) { $texte = $texte.Replace('{' + $k + '}', [string]$Champs[$k]) } }
    # Vocabulaire : {decideur}, {Decideurs}, {demandeur}, {lieu}… remplis ici (un champ passé l'emporte). Un seul
    # point de surcharge, $script:VocabPerso (champ -> mot), que Home Assistant pourra remplir ; sinon le mot par
    # défaut de la langue (vocab.*), et pour {lieu} le nom reçu du relevé ($script:Lieu).
    if ($texte.IndexOf('{') -ge 0) {
        $perso = Get-Variable -Scope Script -Name 'VocabPerso' -ValueOnly -ErrorAction SilentlyContinue
        foreach ($c in @('decideurs', 'decideur', 'demandeurs', 'demandeur', 'lieu')) {
            if ($texte.IndexOf('{' + $c + '}', [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            $mot = ''
            if ($perso -is [hashtable] -and $perso[$c]) { $mot = [string]$perso[$c] }
            elseif ($c -eq 'lieu') {
                $mot = [string](Get-Variable -Scope Script -Name 'Lieu' -ValueOnly -ErrorAction SilentlyContinue)
                if (-not $mot) { $mot = T 'lieu_defaut' }
            } else { $mot = T ('vocab.' + $c) }
            $maj = $(if ($mot) { $mot.Substring(0, 1).ToUpper() + $mot.Substring(1) } else { $mot })
            $texte = $texte.Replace('{' + $c + '}', $mot).Replace('{' + $c.Substring(0, 1).ToUpper() + $c.Substring(1) + '}', $maj)
        }
    }
    return $texte
}

function Tn {
    <# Pluriel : clé_one ou clé_other selon le nombre (0 et 1 au singulier en français), champ {n} compris. #>
    param([string]$Cle, $Nombre, [hashtable]$Champs = $null)
    $x = [double]$Nombre
    $un = $(if ($script:Langue -eq 'fr') { [Math]::Abs($x) -lt 2 } else { $x -eq 1 })
    $h = @{ n = $Nombre }
    if ($null -ne $Champs) { foreach ($k in @($Champs.Keys)) { $h[$k] = $Champs[$k] } }
    return (T ($Cle + $(if ($un) { '_one' } else { '_other' })) $h)
}

function Format-Heure {
    <#
        Une heure pour l'écran. Par défaut le format « format_heure » du dictionnaire (en français « HH\hmm » :
        18h05, comme avant) ; vide, l'heure courte de la culture. -Locale : toujours l'heure courte de la culture
        (18:05 en français, 6:05 PM en anglais américain). -Secondes : l'heure longue de la culture.
    #>
    param($Date, [switch]$Locale, [switch]$Secondes)
    if ($Date -is [DateTimeOffset]) { $Date = $Date.LocalDateTime }
    $f = 't'
    if ($Secondes) { $f = 'T' }
    elseif (-not $Locale) { $f = T 'format_heure'; if (-not $f -or $f -eq 'format_heure') { $f = 't' } }
    return ([datetime]$Date).ToString($f, $script:Culture)
}

Initialize-Langues -Json $script:LanguesJson -Dossier (Join-Path $PSScriptRoot 'langues')
$script:LanguesPretes = Get-Date
$script:Lieu = T 'lieu_defaut'

# Les fonctions de langue, recopiées dans la fenêtre de la session avec tous les dictionnaires (en base64 :
# aucun caractère ne peut casser le script). La fenêtre choisit sa langue elle-même, celle de l'utilisateur.
$script:LangueFonctions = @('ConvertTo-Dico', 'Initialize-Langues', 'Set-Langue', 'T', 'Tn', 'Format-Heure')
function Get-LanguePreambule {
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$script:LanguesTout))
    $code = @(foreach ($f in $script:LangueFonctions) { "function $f {`n" + (Get-Item "function:$f").ScriptBlock.ToString() + "`n}" })
    return ("`$script:LanguesB64 = '$b64'`n" + ($code -join "`n") +
        "`nInitialize-Langues -Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(`$script:LanguesB64)))`n")
}

# ---------------------------------------------------------------- Journal

function Write-Journal {
    param([string]$Message, [string]$Niveau = 'INFO')
    $ligne = ('{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Niveau, $Message)
    try {
        if ((Test-Path $script:JournalPath) -and
            ((Get-Item $script:JournalPath).Length -gt $script:JournalMaxOctets)) {
            Move-Item $script:JournalPath "$($script:JournalPath).1" -Force
        }
        Add-Content -Path $script:JournalPath -Value $ligne -Encoding UTF8
    } catch { }
    Write-Verbose $ligne
}

# ------------------------------------------------- Appels Windows natifs

$signature = @'
using System;
using System.Runtime.InteropServices;

public static class Wts
{
    [DllImport("kernel32.dll")]
    public static extern uint WTSGetActiveConsoleSessionId();

    [DllImport("wtsapi32.dll", SetLastError = true)]
    public static extern bool WTSDisconnectSession(IntPtr hServer, uint sessionId, bool bWait);

    [DllImport("wtsapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool WTSSendMessageW(
        IntPtr hServer, uint sessionId,
        string pTitle, int titleLength,
        string pMessage, int messageLength,
        uint style, int timeout, out uint pResponse, bool bWait);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    public static extern bool WTSQuerySessionInformationW(
        IntPtr hServer, uint sessionId, int infoClass,
        out IntPtr ppBuffer, out uint pBytesReturned);

    [DllImport("wtsapi32.dll")]
    public static extern void WTSFreeMemory(IntPtr pMemory);

    public const int WTSConnectState = 8;
    public const int WTSUserName = 5;
    public const int WTSSessionInfo = 24;

    // WTSINFOW : la variante Unicode, puisque l'on appelle la fonction W.
    // Les tailles viennent de wtsapi32.h (WINSTATIONNAME_LENGTH = 32,
    // DOMAIN_LENGTH = 17, USERNAME_LENGTH = 20). Une seule erreur ici
    // décale tout ce qui suit et rend LastInputTime absurde.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct WTSINFO
    {
        public int State;
        public int SessionId;
        public int IncomingBytes;
        public int OutgoingBytes;
        public int IncomingFrames;
        public int OutgoingFrames;
        public int IncomingCompressedBytes;
        public int OutgoingCompressedBytes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string WinStationName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 17)]
        public string Domain;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 21)]
        public string UserName;
        public long ConnectTime;
        public long DisconnectTime;
        public long LastInputTime;
        public long LogonTime;
        public long CurrentTime;
    }

    /// <summary>
    /// Secondes écoulées depuis la dernière frappe ou action souris dans
    /// cette session, ou -1 si Windows ne le dit pas.
    /// </summary>
    public static double IdleSeconds(uint sessionId)
    {
        IntPtr buffer; uint taille;
        if (!WTSQuerySessionInformationW(IntPtr.Zero, sessionId, WTSSessionInfo, out buffer, out taille))
            return -1;
        try
        {
            WTSINFO infos = (WTSINFO)Marshal.PtrToStructure(buffer, typeof(WTSINFO));
            if (infos.LastInputTime <= 0 || infos.CurrentTime <= 0) return -1;
            double secondes = (infos.CurrentTime - infos.LastInputTime) / 10000000.0;
            // Garde-fou : une valeur aberrante signifie que la structure a
            // été mal lue. Mieux vaut ne rien dire que dire n'importe quoi.
            if (secondes < 0 || secondes > 2592000) return -1;
            return secondes;
        }
        catch { return -1; }
        finally { WTSFreeMemory(buffer); }
    }

    public static int SessionState(uint sessionId)
    {
        IntPtr buffer; uint taille;
        if (!WTSQuerySessionInformationW(IntPtr.Zero, sessionId, WTSConnectState, out buffer, out taille))
            return -1;
        int etat = Marshal.ReadInt32(buffer);
        WTSFreeMemory(buffer);
        return etat;
    }

    public static string SessionUser(uint sessionId)
    {
        IntPtr buffer; uint taille;
        if (!WTSQuerySessionInformationW(IntPtr.Zero, sessionId, WTSUserName, out buffer, out taille))
            return "";
        string nom = Marshal.PtrToStringUni(buffer);
        WTSFreeMemory(buffer);
        return nom == null ? "" : nom;
    }

    public static bool Disconnect(uint sessionId)
    {
        return WTSDisconnectSession(IntPtr.Zero, sessionId, false);
    }

    // --- Lancer un programme dans la session de l'utilisateur ---
    // Un service SYSTEM vit dans la session 0, qui n'a pas d'interface.
    // Pour afficher une vraie notification Windows il faut emprunter le
    // jeton de l'utilisateur connecté et démarrer le processus chez lui.

    [DllImport("wtsapi32.dll", SetLastError = true)]
    static extern bool WTSQueryUserToken(uint sessionId, out IntPtr phToken);

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool DuplicateTokenEx(IntPtr hToken, uint access, IntPtr attrs,
        int impersonationLevel, int tokenType, out IntPtr phNewToken);

    [DllImport("userenv.dll", SetLastError = true)]
    static extern bool CreateEnvironmentBlock(out IntPtr lpEnvironment,
        IntPtr hToken, bool bInherit);

    [DllImport("userenv.dll", SetLastError = true)]
    static extern bool DestroyEnvironmentBlock(IntPtr lpEnvironment);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessAsUserW(IntPtr hToken, string appName,
        string commandLine, IntPtr procAttrs, IntPtr threadAttrs,
        bool inherit, uint flags, IntPtr environment, string currentDir,
        ref STARTUPINFO si, out PROCESS_INFORMATION pi);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO
    {
        public int cb;
        public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars;
        public int dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION
    {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }

    const uint MAXIMUM_ALLOWED = 0x02000000;
    const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
    const uint CREATE_NO_WINDOW = 0x08000000;
    const uint CREATE_SUSPENDED = 0x00000004;

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern uint SetSecurityInfo(IntPtr handle, int objectType, uint securityInfo,
        IntPtr owner, IntPtr group, byte[] dacl, IntPtr sacl);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint ResumeThread(IntPtr hThread);

    /// <summary>
    /// Démarre une ligne de commande dans la session indiquée, sous le
    /// compte de l'utilisateur qui s'y trouve. Renvoie false si Windows
    /// refuse : à l'appelant de se rabattre sur autre chose.
    /// </summary>
    public static bool RunAsUser(uint sessionId, string commandLine)
    {
        return Lancer(sessionId, commandLine, false) > 0;
    }

    /// <summary>
    /// 1.96.0 : comme RunAsUser, mais le processus ne peut pas être arrêté par l'utilisateur (gestionnaire des
    /// tâches, taskkill) : seuls SYSTEM et les administrateurs ont tous les droits dessus. Il démarre suspendu, reçoit
    /// ses droits, puis repart. Renvoie son numéro, 0 si Windows refuse.
    /// </summary>
    public static int RunAsUserProtege(uint sessionId, string commandLine)
    {
        return Lancer(sessionId, commandLine, true);
    }

    static int Lancer(uint sessionId, string commandLine, bool proteger)
    {
        IntPtr jeton = IntPtr.Zero, copie = IntPtr.Zero, env = IntPtr.Zero;
        try
        {
            if (!WTSQueryUserToken(sessionId, out jeton)) return 0;
            // 2 = SecurityImpersonation, 1 = TokenPrimary
            if (!DuplicateTokenEx(jeton, MAXIMUM_ALLOWED, IntPtr.Zero, 2, 1, out copie))
                return 0;
            if (!CreateEnvironmentBlock(out env, copie, false)) env = IntPtr.Zero;

            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.lpDesktop = "winsta0\\default";

            PROCESS_INFORMATION pi;
            uint drapeaux = CREATE_UNICODE_ENVIRONMENT | CREATE_NO_WINDOW;
            if (proteger) drapeaux |= CREATE_SUSPENDED;
            bool ok = CreateProcessAsUserW(copie, null, commandLine,
                IntPtr.Zero, IntPtr.Zero, false,
                drapeaux, env, null, ref si, out pi);
            if (!ok) return 0;
            if (proteger)
            {
                // SYSTEM et Administrateurs : tous les droits. Utilisateur interactif : SYNCHRONIZE et
                // PROCESS_QUERY_LIMITED_INFORMATION seulement, donc aucun arrêt possible.
                System.Security.AccessControl.RawSecurityDescriptor sd =
                    new System.Security.AccessControl.RawSecurityDescriptor("D:P(A;;0x1FFFFF;;;SY)(A;;0x1FFFFF;;;BA)(A;;0x101000;;;IU)");
                byte[] acl = new byte[sd.DiscretionaryAcl.BinaryLength];
                sd.DiscretionaryAcl.GetBinaryForm(acl, 0);
                // 6 = SE_KERNEL_OBJECT ; 0x4 = DACL_SECURITY_INFORMATION, 0x80000000 = PROTECTED_DACL_SECURITY_INFORMATION
                SetSecurityInfo(pi.hProcess, 6, 0x80000004, IntPtr.Zero, IntPtr.Zero, acl, IntPtr.Zero);
                ResumeThread(pi.hThread);
            }
            int numero = pi.dwProcessId;
            CloseHandle(pi.hProcess);
            CloseHandle(pi.hThread);
            return numero;
        }
        catch { return 0; }
        finally
        {
            if (env != IntPtr.Zero) DestroyEnvironmentBlock(env);
            if (copie != IntPtr.Zero) CloseHandle(copie);
            if (jeton != IntPtr.Zero) CloseHandle(jeton);
        }
    }

    public static void Message(uint sessionId, string titre, string texte, int secondes)
    {
        uint reponse;
        WTSSendMessageW(IntPtr.Zero, sessionId, titre, titre.Length * 2,
                        texte, texte.Length * 2, 0x40, secondes, out reponse, false);
    }
}
'@

# 1.130.0 : le code natif gardé compilé. Add-Type lance le compilateur C# à chaque démarrage, au moment où le disque et
# le processeur sont le plus pris : l'agent, puis l'écran de blocage, attendaient. Le résultat est gardé dans le dossier
# de l'agent (SYSTEM et Administrateurs seuls, comme l'agent lui-même), sous l'empreinte de son code source, avec
# l'empreinte du fichier à côté. Absent, abîmé ou refusé par Windows : Add-Type compile, comme avant.
$script:NatifDir     = Join-Path $script:Racine 'natif'
$script:NatifAFaire  = $true
$script:NatifGarde   = $false
$script:NatifVerrouNom = ''

function Get-NomNatif {
    <# Le fichier d'une bibliothèque : son nom, et l'empreinte de ses sources (un code changé change de fichier). #>
    param([string]$Nom, [string[]]$Sources)
    $texte = (@($Sources) -join "`n") -replace "`r`n", "`n"
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $o = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($texte)) } finally { $sha.Dispose() }
    return ('{0}-{1}.dll' -f $Nom, ([BitConverter]::ToString($o, 0, 8) -replace '-', '').ToLowerInvariant())
}

function Get-EmpreinteFichier {
    param([string]$Chemin)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Chemin))) -replace '-', '') } finally { $sha.Dispose() }
}

function Test-Natif {
    <# La bibliothèque est-elle là, entière ? (un arrêt brutal peut laisser un fichier tronqué) #>
    param([string]$Chemin)
    try {
        if (-not [IO.File]::Exists($Chemin) -or -not [IO.File]::Exists("$Chemin.sha256")) { return $false }
        return ([IO.File]::ReadAllText("$Chemin.sha256").Trim() -eq (Get-EmpreinteFichier $Chemin))
    } catch { return $false }
}

function Import-Natif {
    <# Charge une bibliothèque gardée. Rend $false s'il faut compiler. #>
    param([string]$Chemin, [string]$Type)
    if (-not (Test-Natif $Chemin)) { return $false }
    try { Add-Type -Path $Chemin -ErrorAction Stop } catch { return $false }
    return ($null -ne ($Type -as [type]))
}

function New-Natif {
    <# Compile des sources C# dans un fichier, écrit à côté puis renommé : jamais de bibliothèque à moitié écrite. #>
    param([string]$Chemin, [string[]]$Sources)
    if (-not (Test-Path -LiteralPath $script:NatifDir)) { New-Item -ItemType Directory -Path $script:NatifDir -Force | Out-Null }
    $tmp = '{0}.{1}.tmp' -f $Chemin, ([guid]::NewGuid().ToString('N'))
    $compilateur = New-Object Microsoft.CSharp.CSharpCodeProvider
    try {
        $options = New-Object System.CodeDom.Compiler.CompilerParameters
        $options.GenerateInMemory = $false
        $options.GenerateExecutable = $false
        $options.OutputAssembly = $tmp
        [void]$options.ReferencedAssemblies.Add('System.dll')
        $r = $compilateur.CompileAssemblyFromSource($options, [string[]]$Sources)
        if ($r.Errors.HasErrors) { throw [string]$r.Errors[0] }
        $empreinte = Get-EmpreinteFichier $tmp
        foreach ($f in @($Chemin, "$Chemin.sha256")) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        Move-Item -LiteralPath $tmp -Destination $Chemin -Force
        [IO.File]::WriteAllText("$Chemin.sha256", $empreinte)
    } finally {
        $compilateur.Dispose()
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

if (-not ('Wts' -as [type])) {
    $script:NatifGarde = Import-Natif -Chemin (Join-Path $script:NatifDir (Get-NomNatif 'agent' @($signature))) -Type 'Wts'
    if (-not $script:NatifGarde) { Add-Type -TypeDefinition $signature -Language CSharp }
}
$script:NatifPret = Get-Date

# WTSActive = 0 : quelqu'un utilise réellement la machine.
$script:WTS_ACTIVE = 0

function Get-SessionConsole {
    $id = [Wts]::WTSGetActiveConsoleSessionId()
    if ($id -eq 0xFFFFFFFF) { return $null }
    return [pscustomobject]@{
        Id    = $id
        Etat  = [Wts]::SessionState($id)
        User  = [Wts]::SessionUser($id)
        Idle  = [Wts]::IdleSeconds($id)
    }
}

# ----------------------------------------------------------- Configuration

function Read-Config {
    if (-not (Test-Path $ConfigPath)) {
        throw "Configuration introuvable : $ConfigPath"
    }
    $brut = Get-Content -Path $ConfigPath -Raw -Encoding UTF8
    return $brut | ConvertFrom-Json
}

function Save-Config {
    param($Config)
    $Config | ConvertTo-Json -Depth 6 |
        Set-Content -Path $ConfigPath -Encoding UTF8
}

function Get-PropOrDefault {
    param($Objet, [string]$Nom, $Defaut)
    if ($null -eq $Objet) { return $Defaut }
    $p = $Objet.PSObject.Properties[$Nom]
    if ($null -eq $p -or $null -eq $p.Value -or $p.Value -eq '') { return $Defaut }
    return $p.Value
}

# ------------------------------------------------------ Modules activables

function Module-Actif {
    <#
        Le module est-il actif ? Absent de la réponse (serveur ancien) :
        tout est actif. Une liste, même vide, fait foi.
    #>
    param([string]$Nom)
    if ($null -eq $script:Modules) { return $true }
    return (@($script:Modules) -contains $Nom.ToLowerInvariant())
}

function Read-Modules {
    <#
        Mémorise la liste « modules » d'un relevé (ou de l'état gardé pour
        la grâce hors ligne), et note dans le journal ce qui change.
    #>
    param($Decision)
    $avant = $script:Modules
    $liste = $null
    if ($null -ne $Decision -and $Decision.PSObject.Properties['modules'] -and $null -ne $Decision.modules) {
        $liste = @(@($Decision.modules) | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
    }
    $script:Modules = $liste
    $a = if ($null -eq $avant) { '*' } else { (@($avant) | Sort-Object) -join ',' }
    $b = if ($null -eq $liste) { '*' } else { (@($liste) | Sort-Object) -join ',' }
    if ($a -ne $b) {
        if ($null -eq $liste) { Write-Journal 'Modules : Home Assistant ne les précise pas, tout est actif.' }
        else { Write-Journal ("Modules actifs : " + $(if ($b) { $b } else { 'aucun' }) + '.') }
    }
}

# ------------------------------------------------------ Appels Home Assistant

function Invoke-Ha {
    param([string]$Chemin, [hashtable]$Corps, $Config)

    $url = ($Config.url.TrimEnd('/')) + $Chemin
    $parametres = @{
        Uri         = $url
        Method      = 'Post'
        Body        = ($Corps | ConvertTo-Json -Depth 5 -Compress)
        ContentType = 'application/json; charset=utf-8'
        TimeoutSec  = $script:DelaiHa
    }
    if (Get-PropOrDefault $Config 'insecure' $false) {
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $parametres['SkipCertificateCheck'] = $true
        } else {
            [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
        }
    }
    # On ne laisse pas Invoke-RestMethod deviner l'encodage : Home Assistant
    # renvoie « application/json » sans préciser le jeu de caractères, et
    # Windows PowerShell 5.1 se rabat alors sur ISO-8859-1. « Contrôle »
    # arrivait en « ContrÃ´le ». On lit donc les octets et on décode nous-même.
    $parametres['UseBasicParsing'] = $true
    $reponse = Invoke-WebRequest @parametres
    $texte = [Text.Encoding]::UTF8.GetString($reponse.RawContentStream.ToArray())
    if ([string]::IsNullOrWhiteSpace($texte)) { return $null }
    return ($texte | ConvertFrom-Json)
}

function Register-Agent {
    param($Config)

    $corps = @{
        key  = $Config.key
        host = $env:COMPUTERNAME
        user = (Get-PropOrDefault (Get-SessionConsole) 'User' '')
    }
    $reponse = Invoke-Ha -Chemin '/api/pc_parental/enroll' -Corps $corps -Config $Config
    if (-not $reponse.ok) { throw "Inscription refusée par Home Assistant." }

    $Config | Add-Member -NotePropertyName id     -NotePropertyValue $reponse.id     -Force
    $Config | Add-Member -NotePropertyName secret -NotePropertyValue $reponse.secret -Force
    Save-Config -Config $Config
    Write-Journal "Inscrit auprès de Home Assistant sous « $($reponse.name) »."
    return $Config
}

function Get-CodeHttp {
    param($Erreur)
    if ($Erreur.Exception.PSObject.Properties['Response'] -and $Erreur.Exception.Response) {
        try { return [int]$Erreur.Exception.Response.StatusCode } catch { return 0 }
    }
    return 0
}

# Le relevé des comptes est lent et ne change presque jamais : une fois par
# heure suffit largement.
$script:AdminCache = $null
$script:AdminVu    = [datetime]::MinValue

# 1.88.0 (point 10, diagnostic seulement) : qui administre ce PC. Lecture seule, rien n'est changé : les membres
# du groupe Administrateurs (SID S-1-5-32-544, quel que soit le nom localisé), local ou compte Microsoft, activé ou
# non, et l'état de l'UAC. Relevé au plus toutes les 6 heures ; Home Assistant le garde pour le diagnostic.
$script:DiagAdmin   = $null
$script:DiagAdminVu = [datetime]::MinValue
function Get-DiagAdmin {
    if (((Get-Date) - $script:DiagAdminVu).TotalHours -lt 6) { return $null }
    $script:DiagAdminVu = Get-Date
    $membres = @()
    try {
        foreach ($m in @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop)) {
            $actif = $null
            # La classe est traduite (« Utilisateur ») : on essaie le compte local, un groupe échoue sans bruit.
            if ([string]$m.PrincipalSource -eq 'Local') {
                try { $actif = [bool](Get-LocalUser -SID $m.SID -ErrorAction Stop).Enabled } catch { }
            }
            $membres += @{ nom = ([string]$m.Name).Split('\')[-1]; type = [string]$m.ObjectClass; source = [string]$m.PrincipalSource; actif = $actif }
        }
    } catch {
        # Ancienne console sans le module des comptes locaux : la liste brute de « net localgroup ».
        try {
            $nomGroupe = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')).Translate([System.Security.Principal.NTAccount]).Value.Split('\')[-1]
            $lignes = @(& net localgroup $nomGroupe 2>$null)
            $dans = $false
            foreach ($l in $lignes) {
                if ($l -match '^-{5,}') { $dans = $true; continue }
                if ($dans -and $l -and $l -notmatch '\.$' -and $l -notmatch 'command') { $membres += @{ nom = $l.Trim(); type = ''; source = ''; actif = $null } }
            }
        } catch { }
    }
    $uac = $null; $invite = $null
    try {
        $cle = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
        $uac = [int]$cle.EnableLUA; $invite = [int]$cle.ConsentPromptBehaviorAdmin
    } catch { }
    return @{ membres = @($membres | Select-Object -First 20); uac = $uac; invite_admin = $invite }
}

function Get-Administrateur {
    if (((Get-Date) - $script:AdminVu).TotalMinutes -lt 60) {
        return $script:AdminCache
    }
    $script:AdminCache = Test-SessionAdministrateur
    $script:AdminVu    = Get-Date
    return $script:AdminCache
}

function Read-ListeNoire {
    <#
        Relit la liste noire gardee sur le disque. On la garde en table de
        hachage : verifier l'appartenance de soixante noms a chaque tour
        doit couter zero, meme avec cinquante mille entrees.
    #>
    if (-not (Test-Path $script:NoirePath)) { return }
    try {
        $donnees = Get-Content $script:NoirePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch { return }
    $table = @{}
    foreach ($d in @(Get-PropOrDefault $donnees 'connus' @())) {
        if ($d) { $table[[string]$d] = $true }
    }
    $script:NoireConnus  = $table
    $script:NoireHosts   = @(Get-PropOrDefault $donnees 'hosts' @())
    $script:NoireVersion = [string](Get-PropOrDefault $donnees 'version' '')
}

function Sync-ListeNoire {
    <#
        Home Assistant n'envoie que la **version** a chaque tour : cinquante
        mille domaines toutes les vingt secondes n'auraient aucun sens. Quand
        elle change, on va chercher la liste une fois, et on la garde.
    #>
    param($Config, [string]$Version)

    if ([string]::IsNullOrWhiteSpace($Version)) {
        if ($script:NoireConnus.Count -gt 0) {
            $script:NoireConnus  = @{}
            $script:NoireHosts   = @()
            $script:NoireVersion = ''
            Remove-Item $script:NoirePath -Force -ErrorAction SilentlyContinue
            Write-Journal 'Liste noire desactivee.'
        }
        return
    }
    if ($Version -eq $script:NoireVersion) { return }

    try {
        $recu = Invoke-Ha -Chemin '/api/pc_parental/liste-noire' -Corps @{
            id = $Config.id; secret = $Config.secret
        } -Config $Config
    } catch {
        Write-Journal "Liste noire non recuperee : $_" 'WARN'
        return
    }
    if ($null -eq $recu -or -not (Get-PropOrDefault $recu 'ok' $false)) { return }

    try {
        @{
            version = [string](Get-PropOrDefault $recu 'version' '')
            connus  = @(Get-PropOrDefault $recu 'connus' @())
            hosts   = @(Get-PropOrDefault $recu 'hosts' @())
        } | ConvertTo-Json -Depth 3 -Compress |
            Set-Content -Path $script:NoirePath -Encoding UTF8
    } catch {
        Write-Journal "Liste noire non enregistree : $_" 'WARN'
    }
    Read-ListeNoire
    Write-Journal ("Liste noire : $($script:NoireConnus.Count) domaines connus, " +
        "$($script:NoireHosts.Count) dans le fichier hosts.")
}

function Set-DnsFiltrant {
    <#
        Pose le resolveur filtrant sur les cartes reseau actives, ou rend la
        main au DHCP de la box. C'est lui qui encaisse la masse : le fichier
        hosts ne peut pas porter des millions de noms.

        Ne marche que parce que le DNS chiffre des navigateurs est desactive
        par ailleurs : sans cela Chrome resoudrait lui-meme.
    #>
    param([string[]]$Serveurs, [bool]$Flush = $true)

    $voulu = (@($Serveurs) -join ',')
    if ($voulu -eq $script:DnsPose) { return }

    try {
        $cartes = Get-NetAdapter -Physical -ErrorAction Stop |
            Where-Object { $_.Status -eq 'Up' }
        foreach ($carte in $cartes) {
            if ($Serveurs.Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceIndex $carte.ifIndex `
                    -ServerAddresses $Serveurs -ErrorAction Stop
            } else {
                Set-DnsClientServerAddress -InterfaceIndex $carte.ifIndex `
                    -ResetServerAddresses -ErrorAction Stop
            }
        }
        # 1.93.2 : -Flush $false laisse le vidage à Invoke-FlushDnsGroupe (un seul par tour avec le fichier hosts).
        if ($Flush) { ipconfig /flushdns | Out-Null } else { $script:FlushDnsDemande = $true }
        $script:DnsPose = $voulu
        if ($Serveurs.Count -gt 0) {
            Write-Journal "Filtre DNS pose : $voulu"
        } else {
            Write-Journal 'Filtre DNS retire : DNS de la box.'
        }
    } catch {
        Write-Journal "Filtre DNS non applique : $_" 'WARN'
    }
}

function Test-SousDomaineDe([string]$Nom, $Domaines) {
    # 1.89.1 : « c0.rbxcdn.com » bloqué parce que « rbxcdn.com » l'est par une règle de la maison. Avant, il
    # remontait comme « filtre DNS » et gonflait le compteur des sites dangereux.
    $bouts = $Nom.Split('.')
    for ($i = 1; $i -lt $bouts.Count - 1; $i++) {
        if ($Domaines.ContainsKey(($bouts[$i..($bouts.Count - 1)] -join '.'))) { return $true }
    }
    return $false
}

function Get-Tentatives {
    <#
        Les domaines dangereux qui viennent d'etre demandes.

        Deux traces possibles dans le cache DNS : le nom figure dans la liste
        noire, ou il a ete resolu en 0.0.0.0 par le resolveur filtrant sans
        etre l'un de nos blocages a nous. Dans les deux cas quelqu'un a
        essaye d'y aller, et c'est ca qui merite d'etre dit.

        Un meme domaine ne ressort pas a chaque tour : on previent une fois,
        Home Assistant decide du reste.
    #>
    param([string[]]$NotresBlocages, [bool]$FiltreActif)

    $tentatives = @()
    try {
        # Ici, contrairement au releve des sites consultes, on veut
        # justement les entrees resolues en 0.0.0.0 : ce sont les
        # tentatives vers ce qui est bloque.
        $entrees = Get-DnsClientCache -ErrorAction Stop |
            Where-Object { $_.Entry -and $_.Type -in 1, 5 }
    } catch {
        return @()
    }
    $nous = @{}
    foreach ($n in @($NotresBlocages)) { if ($n) { $nous[[string]$n] = $true } }

    foreach ($entree in $entrees) {
        $nom = $entree.Entry.ToLowerInvariant().TrimEnd('.')
        if (-not $nom -or $nom -notlike '*.*') { continue }
        if ($script:NoireSignalees.ContainsKey($nom)) { continue }
        $source = ''
        if ($script:NoireConnus.ContainsKey($nom)) {
            $source = 'liste noire'
        } elseif ($nous.ContainsKey($nom) -or (Test-SousDomaineDe $nom $nous)) {
            # Un site bloque par une decision de la maison. On le comptait
            # pas : seuls les domaines dangereux remontaient. Mais essayer
            # d'aller sur un site qu'on a soi-meme ferme est exactement ce
            # qu'un parent veut voir -- c'est meme la seule chose que la
            # courbe raconte vraiment.
            $source = 'regle'
        } elseif ($FiltreActif -and ([string]$entree.Data) -eq '0.0.0.0') {
            $source = 'filtre DNS'
        }
        if (-not $source) { continue }
        $script:NoireSignalees[$nom] = (Get-Date)
        $tentatives += @{ domaine = $nom; source = $source }
    }
    # On oublie au bout d'une heure : une tentative refaite le lendemain est
    # une nouvelle information.
    foreach ($cle in @($script:NoireSignalees.Keys)) {
        if (((Get-Date) - $script:NoireSignalees[$cle]).TotalMinutes -gt 60) {
            $script:NoireSignalees.Remove($cle)
        }
    }
    return @($tentatives | Select-Object -First 20)
}

function Get-Decision {
    param($Config)

    $session = Get-SessionConsole
    $releve  = Get-Releve
    # La langue de la personne devant l'écran (la sonde tourne dans sa session) ; l'agent, en SYSTEM, n'a que
    # celle de Windows. Gardée tant que la sonde se tait : un écran verrouillé ne change pas de langue.
    if ($releve.langue -and ($releve.langue -ne $script:LangueSession -or $releve.formats -ne $script:FormatsSession)) {
        $script:LangueSession = [string]$releve.langue; $script:FormatsSession = [string]$releve.formats
        Set-Langue -Langue $script:LangueSession -Formats $script:FormatsSession
        Write-Journal "Langue de la session : $($script:LangueSession) (textes en « $($script:Langue) »)."
    }
    # Les mêmes noms servent deux fois : à dire ce qui a été consulté, et à
    # étendre un domaine bloqué à ses sous-domaines. On ne lit donc le cache
    # DNS qu'une fois par tour.
    # 1.120.0 : au démarrage, le premier relevé part léger (ni cache DNS, ni signatures, ni inventaire) : ces lectures
    # prenaient une quinzaine de secondes pendant que Windows démarre, et l'écran de blocage attendait derrière.
    $leger = $script:PremierReleve
    $script:DernierVu = @(if (-not $leger) { Get-SitesConsultes })
    $script:Tentatives = @()
    # Filtrage web coupé : on ne guette plus les tentatives vers ce qui était bloqué.
    if (-not $leger -and (Module-Actif 'filtrage')) {
        $script:Tentatives = @(Get-Tentatives -NotresBlocages $script:DerniersBlocages `
            -FiltreActif ($script:DnsPose -ne ''))
    }
    # Protections coupées : on ne surveille plus si le compte est administrateur.
    $admin = $null
    if (Module-Actif 'protections') { $admin = Get-Administrateur }
    $corps = @{
        id           = $Config.id
        secret       = $Config.secret
        host         = $env:COMPUTERNAME
        user         = (Get-PropOrDefault $session 'User' '')
        locked       = ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE)
        version      = $script:Version
        langue       = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name })
        idle_seconds = $releve.idle
        focus        = $releve.premier
        apps_ouverts = @($releve.ouverts)
        sites_vus    = @(Select-ARemonter -Noms $script:DernierVu -Plafond 120)
        admin        = $admin
        alertes      = @($script:Tentatives)
        diag_admin   = $(if (-not $leger -and (Module-Actif 'protections')) { Get-DiagAdmin } else { $null })
        origines     = $(if ($leger) { @{} } else { Get-Origines })
        signatures   = $(if ($leger) { @{} } else { Get-Signatures -Noms @($releve.ouverts + @($releve.premier)) })
        agent_charge = (Get-ChargeAgent)
    }
    # Niveau sonore (1.93.4) : ce que la sonde a mesuré, des nombres seulement (docs/son-contrat-appareils.md).
    if ($script:SonVoulu) {
        $son = Get-ReleveSon
        if ($null -ne $son) { $corps.son = $son }
    }
    if ($script:DemandeTemps -gt 0) {
        # Module Demandes coupé entre le clic et le relevé : la demande ne part pas.
        if (Module-Actif 'demandes') {
            $corps.demande_temps = $script:DemandeTemps
            # 1.96.0 : le motif tapé sur l'écran de blocage.
            if ($script:DemandeTempsMotif) { $corps.demande_temps_motif = $script:DemandeTempsMotif }
        }
        $script:DemandeTemps = 0
        $script:DemandeTempsMotif = ''
    }
    # Ce qui tourne et ce qui se lance tout seul : lourd a relever, donc
    # toutes les dix minutes, pas a chaque tour. Ce que l'agent a deja
    # applique part a chaque fois : c'est court, et Home Assistant doit
    # pouvoir dire « appliqué » sans attendre le prochain inventaire.
    if (-not $leger) { try {
        $corps.appliques = (Get-Appliques)
        $rendus = @(Get-ComptesRendusDesinstall)
        if ($rendus.Count -gt 0) { $corps.desinstallations = $rendus }
        if (((Get-Date) - $script:DernierInventaire).TotalSeconds -ge $script:InventaireSecondes) {
            $corps.inventaire = @(Get-Inventaire)
            $script:DernierInventaire = Get-Date
        }
    } catch { Write-Journal "Inventaire des processus impossible : $_" 'WARN' } }
    return Invoke-Ha -Chemin '/api/pc_parental/poll' -Corps $corps -Config $Config
}

# ------------------------------------------------------------- Application

function Lock-Poste {
    $session = Get-SessionConsole
    if ($null -eq $session) { return $false }
    if ($session.Etat -ne $script:WTS_ACTIVE) { return $false }
    $ok = [Wts]::Disconnect($session.Id)
    if ($ok) {
        Write-Journal "Session de « $($session.User) » verrouillée."
    } else {
        Write-Journal "Échec du verrouillage de la session $($session.Id)." 'WARN'
    }
    return $ok
}

# 1.96.0 : l'écran de blocage de Vision. Au lieu de déconnecter la session (l'utilisateur tombait sur l'écran de
# connexion et ne pouvait plus rien demander), l'agent lance dans la session un écran plein écran, au-dessus des
# fenêtres, protégé contre l'arrêt, d'où l'on peut demander du temps ou ouvrir avec le code de gestion. Repli sur la
# déconnexion : réglage « Écran de blocage Vision » éteint dans Home Assistant, Home Assistant plus ancien (pas de bloc
# « ecran_verrou »), écran impossible à lancer, ou arrêté / figé quatre fois en cinq minutes.

function Write-FichierSysteme {
    <# Écrit un fichier que les utilisateurs peuvent lire mais ni modifier ni supprimer (SYSTEM et Administrateurs seuls). #>
    param([string]$Chemin, [string]$Texte, [byte[]]$Octets = $null)
    $tmp = '{0}.{1}.tmp' -f $Chemin, ([guid]::NewGuid().ToString('N'))
    $sec = New-Object System.Security.AccessControl.FileSecurity
    $sec.SetAccessRuleProtection($true, $false)
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'Allow')))
    }
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'ReadAndExecute', 'Allow')))
    $fs = New-Object System.IO.FileStream($tmp, [System.IO.FileMode]::CreateNew, [System.Security.AccessControl.FileSystemRights]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]::None, $sec)
    try {
        $enc = New-Object System.Text.UTF8Encoding($true)
        $o = $(if ($null -ne $Octets) { $Octets } else { $enc.GetPreamble() + $enc.GetBytes($Texte) })
        $fs.Write($o, 0, $o.Length)
    } finally { $fs.Dispose() }
    if (Test-Path -LiteralPath $Chemin) { Remove-Item -LiteralPath $Chemin -Force }
    Move-Item -LiteralPath $tmp -Destination $Chemin -Force
}

function Test-FichierProtege {
    <#
        Ce fichier (ou ce dossier) n'est-il modifiable que par SYSTEM, les administrateurs ou le compte de l'agent ?
        Propriétaire compris : il peut toujours réécrire les droits. Un lien, ou des droits illisibles : non.
    #>
    param([Parameter(Mandatory)][string]$Chemin, [string[]]$Tolere = @())
    try {
        $it = Get-Item -LiteralPath $Chemin -Force -ErrorAction Stop
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        $surs = @('S-1-5-18', 'S-1-5-32-544', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
        $acl = $it.GetAccessControl()
        if (-not $acl.AreAccessRulesProtected) { return $false }
        if ($surs -notcontains $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value) { return $false }
        # Lire et exécuter, rien de plus, pour les autres comptes.
        $lecture = [int]([Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize')
        foreach ($regle in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($regle.AccessControlType -ne 'Allow') { continue }
            $qui = $regle.IdentityReference.Value
            if ($surs -contains $qui -or $Tolere -contains $qui) { continue }
            if (([int]$regle.FileSystemRights -band (-bnot $lecture)) -ne 0) { return $false }
        }
        return $true
    } catch { return $false }
}

function Write-ScriptProtege {
    <#
        Dépose un script que l'agent lance dans la session d'un utilisateur. Le dossier de la sonde est ouvert à tous
        les comptes du PC : le script, lui, ne doit être modifiable par aucun, sinon un compte ferait exécuter son
        code dans la session d'un autre. Rend $true s'il a fallu l'écrire (absent, changé ou droits trop larges).
        La fin de ligne ajoutée par Windows ne compte pas comme un changement.
    #>
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][string]$Source)
    $norme = { param($t) ([string]$t -replace "`r`n", "`n").Trim() }
    # Les droits d'abord : une fois le fichier protégé, ce qu'on lit ensuite ne peut plus changer.
    if ((Test-Path -LiteralPath $Chemin) -and (Test-FichierProtege -Chemin $Chemin)) {
        $surDisque = [string](Get-Content -LiteralPath $Chemin -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)
        if ((& $norme $surDisque) -eq (& $norme $Source)) { return $false }
    }
    Write-FichierSysteme -Chemin $Chemin -Texte $Source
    return $true
}

function Get-ThemesSource {
    # La table des thèmes de la fenêtre Vision (TraySource), glissée dans l'écran de blocage et le compteur : une seule source.
    $m = [regex]::Match($script:TraySource, '(?s)\$script:Themes = \[ordered\]@\{.*?\r?\n\}\r?\n')
    if ($m.Success) { return $m.Value }
    return ''
}

function Get-SourcesNatifVerrou {
    <# Les morceaux de C# de l'écran de blocage, lus dans son script : une seule source, qu'il soit compilé ici ou là-bas. #>
    $sources = @()
    foreach ($m in [regex]::Matches($script:VerrouSource, '(?s)Add-Type (?:-Namespace (\w+) -Name (\w+) -MemberDefinition|-TypeDefinition) @"\r?\n(.*?)\r?\n"@')) {
        $c = $m.Groups[3].Value
        if ($m.Groups[1].Success) {
            $c = "using System;`nusing System.Runtime.InteropServices;`nnamespace $($m.Groups[1].Value) { public class $($m.Groups[2].Value) {`n$c`n} }"
        }
        $sources += $c
    }
    return $sources
}

function Get-NatifVerrou {
    <#
        1.130.0 : la bibliothèque de l'écran de blocage, déposée à côté de son script avec les mêmes droits (lisible,
        modifiable par SYSTEM et les administrateurs seuls). Rend son chemin, ou rien : l'écran compile alors lui-même.
    #>
    try {
        if (-not $script:NatifVerrouNom) { $script:NatifVerrouNom = Get-NomNatif 'verrou' @(Get-SourcesNatifVerrou) }
        $garde = Join-Path $script:NatifDir $script:NatifVerrouNom
        if (-not (Test-Natif $garde)) { return '' }
        $pose = Join-Path $script:SondeDir $script:NatifVerrouNom
        if ((Test-Path -LiteralPath $pose) -and (Test-FichierProtege -Chemin $pose) -and (Get-EmpreinteFichier $pose) -eq (Get-EmpreinteFichier $garde)) { return $pose }
        Write-FichierSysteme -Chemin $pose -Octets ([IO.File]::ReadAllBytes($garde))
        return $pose
    } catch { return '' }
}

function Update-Natif {
    <# Une fois par démarrage, quand Windows a fini de s'ouvrir : compiler ce qui manque, pour la prochaine fois. #>
    $script:NatifAFaire = $false
    try {
        $script:NatifVerrouNom = Get-NomNatif 'verrou' @(Get-SourcesNatifVerrou)
        $voulus = [ordered]@{}
        $voulus[(Get-NomNatif 'agent' @($signature))] = @($signature)
        $voulus[$script:NatifVerrouNom] = @(Get-SourcesNatifVerrou)
        foreach ($nom in @($voulus.Keys)) {
            $chemin = Join-Path $script:NatifDir $nom
            if (Test-Natif $chemin) { continue }
            New-Natif -Chemin $chemin -Sources $voulus[$nom]
            Write-Journal "Code natif gardé pour le prochain démarrage : $nom."
        }
        # Les bibliothèques d'une version précédente (une encore chargée ne se supprime pas : au démarrage suivant).
        foreach ($d in @($script:NatifDir, $script:SondeDir)) {
            foreach ($f in @(Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(agent|verrou)-[0-9a-f]{16}\.dll' })) {
                if ($voulus.Contains(($f.Name -replace '\.sha256$', ''))) { continue }
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { Write-Journal "Code natif non gardé, il sera recompilé à chaque démarrage : $_" 'WARN' }
}

function Write-VerrouScripts {
    <# Écrit verrou.ps1 et compteur.ps1 s'ils ont changé (ou si quelqu'un y a touché). Rend $true s'ils sont en place. #>
    try {
        $themes = Get-ThemesSource
        $natif = Get-NatifVerrou
        if ($natif) { $natif = "`$natif = '" + $natif.Replace("'", "''") + "'" }
        $sources = @(@($script:VerrouPath, $script:VerrouSource.Replace('# @@THEMES@@', $themes).Replace('# @@TOUR@@', $script:TourSource).Replace('# @@NATIF@@', $natif)),
                     @($script:CompteurPath, $script:CompteurSource.Replace('# @@THEMES@@', $themes)))
        foreach ($s in $sources) { [void](Write-ScriptProtege -Chemin $s[0] -Source $s[1]) }
        return $true
    } catch { Write-Journal "Écran de blocage non écrit : $_" 'WARN'; return $false }
}

function Get-ModeVerrou {
    param($Decision)
    $e = Get-PropOrDefault $Decision 'ecran_verrou' $null
    # Home Assistant d'avant 2.5.12.31 : pas de bloc, le verrou reste celui de Windows.
    if ($null -eq $e) { return 'windows' }
    if ([string](Get-PropOrDefault $e 'mode' 'vision') -eq 'windows') { return 'windows' }
    return 'vision'
}

function Get-TextesVerrou {
    $t = @{}
    foreach ($c in @('titre', 'reouverture', 'sans_reouverture', 'dans', 'duree_h', 'duree_m', 'min', 'autre', 'demander_titre',
                     'demander_aide', 'motif_indice', 'envoyer', 'envoyee', 'attente', 'redemander', 'ouvrir_titre', 'ouvrir_aide',
                     # 1.102.0 : questions bonus (Home Assistant 2.5.12.43, docs/questions.md).
                     'questions_bouton', 'questions_aide_immediat', 'questions_aide_avance', 'questions_titre', 'questions_progres',
                     # 1.104.0 : QCM, images, mode « par_bonne » (Home Assistant 2.5.12.46).
                     'questions_aide_par_bonne',
                     # 1.106.0 : Chrome pendant une fermeture sans heure de réouverture.
                     'chrome',
                     'questions_valider', 'questions_juste', 'questions_faux', 'questions_attente', 'questions_injoignable',
                     'questions_indice',
                     'code_indice', 'ouvrir_bouton', 'son_coupe', 'theme', 'fermer', 'maintenant', 'protege', 'taches',
                     # 1.117.0 : « Tâche faite » (Home Assistant 2.5.12.91, taches_gestion.py).
                     'tache_faite', 'tache_attente', 'tache_envoi', 'tache_ouvre',
                     # 1.118.0 : la page de la personne (Home Assistant 2.5.12.94, ecran_personne.py).
                     'onglet_piece', 'onglet_devoirs', 'onglet_notes', 'tourner', 'devoirs_vide', 'devoir_fait', 'notes_vide',
                     'moyenne', 'classe', 'aujourdhui', 'demain', 'taches_vide', 'questions_commencer', 'questions_pause')) {
        $t['verrou_ecran.' + $c] = T ('verrou_ecran.' + $c)
    }
    # 1.121.0 : l'onglet « Commande » (les mêmes textes que la fenêtre Vision).
    foreach ($c in @('commande', 'chauffage', 'prevu', 'allume', 'eteint', 'g_allumer', 'g_eteindre', 'g_ok', 'g_retour', 'g_accueil',
                     'g_plus', 'g_moins', 'g_muet', 'g_lecture', 'g_precedent', 'g_suivant')) {
        $t['espace.' + $c] = T ('espace.' + $c)
    }
    $t['code.verification'] = T 'code.verification'
    return $t
}

function Get-NomsThemes {
    $n = @{}
    foreach ($m in [regex]::Matches((Get-ThemesSource), "Horloge = '([a-z0-9-]+)'")) {
        $h = $m.Groups[1].Value
        $n[$h] = T ('theme.' + ($h -replace '-', '_'))
    }
    return $n
}

# 1.103.0 : les widgets de l'écran de blocage. Ce sont ceux que Home Assistant donne à cet appareil (module
# « entites », docs/widgets-ha.md), relus toutes les deux minutes pendant un blocage : quatre au plus, en lecture seule.
$script:WidgetsVerrou = @()
$script:WidgetsVerrouA = [datetime]::MinValue
function ConvertTo-WidgetVerrou {
    param($Entite)
    $etat = [string](Get-PropOrDefault $Entite 'etat' '')
    if (@('unavailable', 'unknown', '') -contains $etat) { return $null }
    $titre = [string](Get-PropOrDefault $Entite 'nom' '')
    $unite = [string](Get-PropOrDefault $Entite 'unite' '')
    $attr = Get-PropOrDefault $Entite 'attributs_utiles' $null
    $lignes = @()
    $valeur = $etat
    switch ([string](Get-PropOrDefault $Entite 'domaine' '')) {
        'todo' {
            $detail = @(Get-PropOrDefault $Entite 'detail' @())
            $valeur = [string](Get-PropOrDefault $Entite 'detail_total' $detail.Count)
            $lignes = @($detail | ForEach-Object { [string](Get-PropOrDefault $_ 'texte' '') } | Where-Object { $_ } | Select-Object -First 5)
        }
        'weather' {
            $t = Get-PropOrDefault $attr 'temperature' $null
            if ($null -eq $t) { return $null }
            $valeur = ('{0}°' -f [math]::Round([double]$t))
        }
        default {
            $n = 0.0
            if ([double]::TryParse($etat, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
                $valeur = ([math]::Round($n, 1)).ToString([Globalization.CultureInfo]::CurrentCulture)
                if ($unite) { $valeur = $valeur + ' ' + $unite }
            }
        }
    }
    if ($valeur.Length -gt 40) { $valeur = $valeur.Substring(0, 40) }
    # 1.107.0 : l'id (entity_id) sert au choix des widgets fait sur ce PC (veille.json, wCaches / wOrdre).
    return [ordered]@{ id = [string](Get-PropOrDefault $Entite 'entity_id' ''); titre = $titre; valeur = $valeur; lignes = $lignes }
}
function Update-WidgetsVerrou {
    param($Config)
    if (((Get-Date) - $script:WidgetsVerrouA).TotalSeconds -lt 120) { return }
    $script:WidgetsVerrouA = Get-Date
    $liste = @()
    try {
        $r = Invoke-Ha -Chemin '/api/pc_parental/widgets/entites' -Corps @{ id = $Config.id; secret = $Config.secret } -Config $Config
        foreach ($e in @(Get-PropOrDefault $r 'entites' @())) {
            $w = ConvertTo-WidgetVerrou $e
            if ($null -ne $w) { $liste += $w }
            # 1.107.0 : jusqu'à 8 ; l'écran en garde 4 au plus, choisis et rangés par l'utilisateur de ce PC.
            if ($liste.Count -ge 8) { break }
        }
    } catch {
        # Module coupé, appareil sans le droit de voir, Home Assistant injoignable : pas de widget, rien d'autre.
    }
    $script:WidgetsVerrou = $liste
}

# 1.118.0 : la page de la personne à qui est ce PC (Home Assistant 2.5.12.94, ecran_personne.py) : sa pièce, sa
# température, ses devoirs, ses notes. Relue toutes les deux minutes pendant un blocage. Les images de la vue ne sont
# téléchargées qu'une fois (vue-00.txt…, en base64, que seul l'agent peut écrire), une seconde et demie par passage au
# plus, pour ne jamais retarder les questions ni les demandes.
# 1.127.0 : une vue peut faire le tour complet de la pièce (Home Assistant 2.5.12.108) : vue-tour.json dit où sont les
# appareils sur chaque image, et vue-<calque>-NN.txt est l'appareil allumé, à poser sur l'image NN.
$script:PagePersonne = $null
$script:PagePersonneA = [datetime]::MinValue
$script:VueSuite = 0
$script:VueListe = @()
$script:VueSuiteVersion = ''
function Update-PagePersonne {
    param($Config, [int]$Age = 120)
    $corps = @{ id = $Config.id; secret = $Config.secret }
    if ($script:LangueSession) { $corps.langue = $script:LangueSession }
    if (((Get-Date) - $script:PagePersonneA).TotalSeconds -ge $Age) {
        $script:PagePersonneA = Get-Date
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/ecran/personne' -Corps $corps -Config $Config
            $script:PagePersonne = Get-PropOrDefault $r 'personne' $null
        } catch {
            # Home Assistant plus ancien ou injoignable : la page d'avant reste, ou l'écran s'en passe.
        }
    }
    $vue = Get-PropOrDefault $script:PagePersonne 'vue' $null
    if ($null -eq $vue) { return }
    $version = [string](Get-PropOrDefault $vue 'version' '')
    $marque = Join-Path $script:SondeDir 'vue-version.txt'
    $posee = ''
    if (Test-Path -LiteralPath $marque) { $posee = ([string](Get-Content -LiteralPath $marque -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim() }
    $n = [math]::Min(40, [int](Get-PropOrDefault $vue 'images' 0))
    if ($posee -ne $version) {
        if ($script:VueSuiteVersion -ne $version) {
            $liste = New-Object System.Collections.ArrayList
            for ($i = 0; $i -lt $n; $i++) { [void]$liste.Add(@{ corps = @{ image = $i }; fichier = ('vue-{0:00}.txt' -f $i) }) }
            if ([bool](Get-PropOrDefault $vue 'tour' $false)) {
                try {
                    $texte = [string](Invoke-Ha -Chemin '/api/pc_parental/ecran/personne' -Corps ($corps + @{ tour = $true }) -Config $Config).tour
                    $calques = Get-PropOrDefault ($texte | ConvertFrom-Json) 'calques' $null
                    Write-FichierSysteme -Chemin (Join-Path $script:SondeDir 'vue-tour.json') -Texte $texte
                } catch { return }
                foreach ($c in @(if ($null -ne $calques) { $calques.PSObject.Properties })) {
                    if ($c.Name -notmatch '^[a-z][a-z0-9_]{0,19}$') { continue }
                    for ($i = 0; $i -lt $n; $i++) {
                        if ($null -ne $c.Value[$i]) { [void]$liste.Add(@{ corps = @{ image = $i; calque = $c.Name }; fichier = ('vue-{0}-{1:00}.txt' -f $c.Name, $i) }) }
                    }
                }
            }
            $script:VueListe = $liste.ToArray(); $script:VueSuite = 0; $script:VueSuiteVersion = $version
        }
        $debut = Get-Date
        while ($script:VueSuite -lt $script:VueListe.Count -and ((Get-Date) - $debut).TotalSeconds -lt 1.5) {
            $l = $script:VueListe[$script:VueSuite]
            try {
                $i = Invoke-Ha -Chemin '/api/pc_parental/ecran/personne' -Corps ($corps + $l.corps) -Config $Config
                Write-FichierSysteme -Chemin (Join-Path $script:SondeDir $l.fichier) -Texte ([string]$i.image)
                $script:VueSuite++
            } catch { return }
        }
        if ($script:VueSuite -lt $script:VueListe.Count) { return }
        Write-FichierSysteme -Chemin $marque -Texte $version
        $posee = $version
    }
    $vue | Add-Member -NotePropertyName prete -NotePropertyValue ($posee -eq $version) -Force
}

# 1.121.0 : l'espace de la personne (Home Assistant 2.5.12.102, espace_personne.py) : le chauffage de sa pièce, dans une
# marge, et ses appareils. La fenêtre Vision et l'écran de blocage déposent espace-*.json (un geste, et la clé de
# l'appareil) ; Home Assistant vérifie tout et répond l'état à jour. La fenêtre lit espace.json, que seul le compte de
# la session peut lire (devoirs et notes) ; l'écran de blocage lit verrou.json, comme avant.
$script:EspacePath   = Join-Path $script:SondeDir 'espace.json'
$script:EspaceSigne  = ''
$script:EspaceRetour = $null
$script:Entrainement = $null                    # 1.128.0 : la question d'entraînement en cours
$script:EspaceVif    = [datetime]::MinValue    # la fenêtre est ouverte sur l'espace : l'attente passe à une seconde
$script:EspaceCompte = ''
$script:EspaceVite   = [datetime]::MinValue    # un geste vient de partir : dix regards par seconde
function Test-EspaceDepose {
    return ([System.IO.Directory]::Exists($script:SondeDir) -and [System.IO.Directory]::GetFiles($script:SondeDir, 'espace-*.json').Length -gt 0)
}
function Write-Espace {
    $lecteur = ''
    if ($null -ne $script:PagePersonne) {
        $session = Get-SessionConsole
        if ($null -ne $session -and [string]$session.User) {
            try { $lecteur = (New-Object Security.Principal.NTAccount([string]$session.User)).Translate([Security.Principal.SecurityIdentifier]).Value } catch { }
        }
    }
    try {
        if (-not $lecteur) {
            if ([System.IO.File]::Exists($script:EspacePath)) { [System.IO.File]::Delete($script:EspacePath) }
            $script:EspaceSigne = ''
            return
        }
        $texte = [pscustomobject]@{ personne = $script:PagePersonne; retour = $script:EspaceRetour; entrainement = $script:Entrainement } | ConvertTo-Json -Compress -Depth 7
        if ($script:EspaceSigne -eq ($lecteur + $texte) -and [System.IO.File]::Exists($script:EspacePath)) { return }
        if (-not (Grant-DossierSonde)) { return }
        Write-FichierLecteur -Chemin $script:EspacePath -Texte $texte -Lecteur $lecteur
        $script:EspaceSigne = $lecteur + $texte
    } catch { Write-Journal "Espace de la personne non écrit : $_" 'WARN' }
}
function Send-Espace {
    <# Porte les gestes déposés à Home Assistant. Rend $true si l'état ou la réponse a changé. #>
    param($Config)
    if ($null -eq $Config -or -not (Test-EspaceDepose)) { return $false }
    $change = $false
    foreach ($f in @(Get-ChildItem -Path $script:SondeDir -Filter 'espace-*.json' -ErrorAction SilentlyContinue |
        Sort-Object Name | Select-Object -First 5)) {
        $a = $null
        try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        # Un geste resté là (agent arrêté, réseau absent) ne se rejoue pas plus tard.
        $vieux = ((Get-Date) - $f.LastWriteTime).TotalSeconds -gt 30
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        if ($null -eq $a -or $vieux) { continue }
        $geste = [string](Get-PropOrDefault $a 'geste' '')
        if ($geste -eq 'lire') {
            # La fenêtre est ouverte : des données fraîches, sans jamais en demander plus d'une fois toutes les 5 s.
            $script:EspaceVif = (Get-Date).AddSeconds(45)
            Update-PagePersonne -Config $Config -Age 5
            $change = $true
            continue
        }
        if ($geste -eq 'question') { Send-Entrainement -Demande $a -Config $Config; $change = $true; continue }
        if ($geste -notmatch '^[a-z]{2,12}$') { continue }
        $corps = @{ id = $Config.id; secret = $Config.secret; geste = $geste
                    langue = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name }) }
        if ($geste -eq 'consigne') {
            $corps.valeur = [double]0
            try { $corps.valeur = [double](Get-PropOrDefault $a 'valeur' 0) } catch { continue }
        } else {
            $corps.appareil = [string](Get-PropOrDefault $a 'appareil' '')
            if ($corps.appareil -notmatch '^[0-9a-f]{10}$') { continue }
        }
        $script:EspaceVite = (Get-Date).AddSeconds(15)
        $r = $null; $ok = $false; $texte = ''
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/ecran/action' -Corps $corps -Config $Config
            $ok = [bool](Get-PropOrDefault $r 'ok' $false)
        } catch {
            try { if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $r = [string]$_.ErrorDetails.Message | ConvertFrom-Json } } catch { }
        }
        $texte = [string](Get-PropOrDefault $r 'retour' '')
        if (-not $ok -and -not $texte) { $texte = T 'verrou_ecran.questions_injoignable' }
        foreach ($n in 'chauffage', 'appareils', 'allumes') {
            if ($null -ne $script:PagePersonne -and $null -ne $r -and $r.PSObject.Properties[$n]) {
                $script:PagePersonne | Add-Member -NotePropertyName $n -NotePropertyValue $r.$n -Force
            }
        }
        $script:EspaceRetour = @{ t = [string](Get-PropOrDefault $a 't' ''); ok = $ok; texte = $texte }
        # La plupart des appareils mettent une à deux secondes à dire leur nouvel état : on relit peu après.
        $script:PagePersonneA = (Get-Date).AddSeconds(-117)
        $change = $true
        if (-not $ok) { Write-Journal "Espace : geste « $geste » refusé : $texte" }
    }
    return $change
}
function Get-RetourHa {
    <# Ce que Home Assistant répond avec un refus (4xx) : l'objet JSON, ou $null. #>
    param($Erreur)
    try { if ($Erreur.ErrorDetails -and $Erreur.ErrorDetails.Message) { return ([string]$Erreur.ErrorDetails.Message | ConvertFrom-Json) } } catch { }
    return $null
}
function Send-Entrainement {
    <# 1.128.0 : une question d'entraînement, PC ouvert, sans minutes (Home Assistant, questions_entrainement.py). #>
    param($Demande, $Config)
    $op = [string](Get-PropOrDefault $Demande 'op' '')
    if (@('commencer', 'repondre') -notcontains $op) { return }
    $corps = @{ id = $Config.id; secret = $Config.secret; op = $op
                langue = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name }) }
    if ($op -eq 'repondre') {
        $corps.jeton = [string](Get-PropOrDefault $Demande 'jeton' ''); $corps.reponse = [string](Get-PropOrDefault $Demande 'reponse' '')
        if ($corps.jeton.Length -gt 80 -or $corps.reponse.Length -gt 300) { return }
    }
    $script:EspaceVite = (Get-Date).AddSeconds(15)
    $r = $null; $ok = $false
    try {
        $r = Invoke-Ha -Chemin '/api/pc_parental/questions/entrainement' -Corps $corps -Config $Config
        $ok = [bool](Get-PropOrDefault $r 'ok' $false)
    } catch { $r = Get-RetourHa $_ }
    $texte = [string](Get-PropOrDefault $r 'retour' '')
    if (-not $ok -and -not $texte) { $texte = T 'verrou_ecran.questions_injoignable' }
    $script:Entrainement = @{ t = [string](Get-PropOrDefault $Demande 't' ''); ok = $ok; texte = $texte
        juste = (Get-PropOrDefault $r 'juste' $null); attendu = [string](Get-PropOrDefault $r 'attendu' '')
        explication = [string](Get-PropOrDefault $r 'explication' ''); serie = (Get-PropOrDefault $r 'serie' $null) }
    $res = Get-PropOrDefault $r 'resultats' $null
    if ($null -ne $res -and $null -ne $script:PagePersonne) { $script:PagePersonne | Add-Member -NotePropertyName 'resultats' -NotePropertyValue $res -Force }
}
function Sync-Espace {
    <# PC ouvert : les gestes de la fenêtre Vision et ses tâches déclarées faites. #>
    param($Config)
    $change = Send-Espace -Config $Config
    if ([System.IO.Directory]::Exists($script:SondeDir) -and [System.IO.Directory]::GetFiles($script:SondeDir, 'tache-*.json').Length -gt 0) {
        Send-Taches -Config $Config
        if ($null -ne $script:TacheRetour) { $script:EspaceRetour = @{ t = $script:TacheRetour.t; ok = $script:TacheRetour.ok; texte = $script:TacheRetour.texte } }
        Update-PagePersonne -Config $Config -Age 0
        $change = $true
    }
    # Fenêtre ouverte sur l'espace : relue toutes les deux minutes, et peu après un geste ; sinon, toutes les dix.
    $avant = $script:PagePersonneA
    Update-PagePersonne -Config $Config -Age $(if ((Get-Date) -lt $script:EspaceVif) { 120 } else { 600 })
    # Un autre compte a ouvert sa session : le fichier est refait pour lui tout de suite.
    $compte = [string](Get-PropOrDefault (Get-SessionConsole) 'User' '')
    if ($change -or $script:PagePersonneA -ne $avant -or $compte -ne $script:EspaceCompte) {
        # La question en cours appartient à celui qui la lisait.
        if ($compte -ne $script:EspaceCompte) { $script:Entrainement = $null }
        $script:EspaceCompte = $compte; Write-Espace
    }
}

function Write-VerrouEtat {
    param($Decision)
    $e = Get-PropOrDefault $Decision 'ecran_verrou' $null
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    $r = [int64](Get-PropOrDefault $e 'reouverture' 0)
    $motif = [string](Get-PropOrDefault $e 'motif' '')
    if (-not $motif) {
        $motif = $(if ([string](Get-PropOrDefault $e 'source' '') -eq 'override') { T 'verrou_ecran.motif_derogation' } else { T 'verrou_ecran.motif_defaut' })
    }
    $demande = $null
    $d = Get-PropOrDefault $e 'demande' $null
    if ($null -ne $d) {
        $demande = @{ minutes = [int](Get-PropOrDefault $d 'minutes' 0)
                      heure = (Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds([int64](Get-PropOrDefault $d 'ts' $maintenant)))) }
    }
    $redemander = [int64](Get-PropOrDefault $e 'redemander' 0)
    $code = $null
    if ($null -ne $script:VerrouCodeRetour -and ((Get-Date) - $script:VerrouCodeRetour.quand).TotalSeconds -lt 60) {
        $code = @{ t = $script:VerrouCodeRetour.t; ok = $script:VerrouCodeRetour.ok; texte = $script:VerrouCodeRetour.texte }
    }
    $etat = [ordered]@{
        actif = $true
        motif = $motif
        reouverture = $(if ($r -gt $maintenant) { $r } else { 0 })
        reouverture_texte = $(if ($r -gt $maintenant) { Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($r)) } else { '' })
        demande = $demande
        redemander_texte = $(if ($redemander -gt $maintenant) { Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($redemander)) } else { '' })
        demandes = (Module-Actif 'demandes')
        # 1.102.0 : questions bonus, si Home Assistant en propose à ce PC (bloc « questions » du relevé).
        questions = (Get-PropOrDefault $Decision 'questions' $null)
        couper_son = [bool](Get-PropOrDefault $e 'couper_son' $true)
        # 1.101.0 : les tâches de la maison encore à faire (HA 2.5.12.42, taches.py), en lecture seule.
        taches = @(@(Get-PropOrDefault $e 'taches' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ } | Select-Object -First 8)
        # 1.117.0 : les mêmes, avec de quoi les déclarer faites ; « tache » : c'est une tâche qui garde le PC fermé.
        taches_detail = @(@(Get-PropOrDefault $e 'taches_detail' @()) | Where-Object { $_ -and (Get-PropOrDefault $_ 'id' '') } | Select-Object -First 8 |
            ForEach-Object { @{ id = [string]$_.id; texte = [string](Get-PropOrDefault $_ 'texte' ''); attente = [bool](Get-PropOrDefault $_ 'attente' $false); bloque = [bool](Get-PropOrDefault $_ 'bloque' $false); gain = [int](Get-PropOrDefault $_ 'gain' 0); perte = [int](Get-PropOrDefault $_ 'perte' 0) } })
        tache = [bool](Get-PropOrDefault $e 'tache' $false)
        # 1.121.0 : la réponse au dernier geste (chauffage, appareils de la pièce).
        espace_retour = $script:EspaceRetour
        tache_retour = $(if ($null -ne $script:TacheRetour -and ((Get-Date) - $script:TacheRetour.quand).TotalSeconds -lt 60) { @{ t = $script:TacheRetour.t; ok = $script:TacheRetour.ok; texte = $script:TacheRetour.texte } } else { $null })
        widgets = @($script:WidgetsVerrou)
        personne = $script:PagePersonne
        # 1.118.0 : Chrome par-dessus l'écran : vrai ou faux si c'est réglé pour la personne, rien sinon (règle d'avant).
        # Les sites que Home Assistant ferme avec lui sont dans la même décision, appliquée avant d'arriver ici.
        # 1.120.0 : écran posé d'avance, sites pas encore fermés : non, quoi que dise la décision.
        chrome = $(if ($script:VerrouProvisoire) { $false } else { Get-PropOrDefault $e 'chrome' $null })
        # 1.119.0 : fermer les applis ouvertes (Home Assistant 2.5.12.96). 1.120.0 : jamais sur un écran posé d'avance,
        # le PC a pu être ouvert entre-temps.
        fermer_applis = (-not $script:VerrouProvisoire -and [bool](Get-PropOrDefault $e 'fermer_applis' $false))
        choix = @(15, 30, 60, 120)
        code = $code
        appareil = $env:COMPUTERNAME
        version = $script:Version
        textes = (Get-TextesVerrou)
        noms_themes = (Get-NomsThemes)
    }
    $json = $etat | ConvertTo-Json -Compress -Depth 7
    if ($json -ne $script:VerrouJson -or -not (Test-Path $script:VerrouEtatPath)) {
        Write-FichierSysteme -Chemin $script:VerrouEtatPath -Texte $json
        $script:VerrouJson = $json
    }
}

function Get-VerrouProcessus {
    # Les écrans de blocage en vie (toutes sessions, ou une seule), reconnus à leur ligne de commande.
    param([int]$Session = -1)
    return @(
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { ($Session -lt 0 -or $_.SessionId -eq $Session) -and $_.CommandLine -like '*HAParental-session\verrou.ps1*' } |
            Sort-Object CreationDate
    )
}

function Write-DureeVerrou {
    <# 1.130.0 : une ligne de journal par écran lancé : le temps entre son lancement et son affichage. #>
    if (-not $script:VerrouPid -or $script:VerrouPidNote -eq $script:VerrouPid) { return }
    try {
        $f = Join-Path $script:SondeDir 'verrou-affiche.txt'
        if (-not (Test-Path -LiteralPath $f)) { return }
        # Le dossier est ouvert aux utilisateurs : deux nombres, rien d'autre.
        if ([string](Get-Content -LiteralPath $f -TotalCount 1) -match '^(\d{1,9}) (\d{1,7})$' -and [int]$Matches[1] -eq $script:VerrouPid) {
            $script:VerrouPidNote = $script:VerrouPid
            Write-Journal "Écran de blocage affiché $([math]::Round([int]$Matches[2] / 1000, 1)) s après son lancement."
        }
    } catch { }
}

function Set-EcranVerrou {
    <# Le PC est fermé : l'écran de Vision dans la session active (ou, en repli, la déconnexion d'avant). #>
    param($Decision)
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }
    $script:VerrouSession = [int]$session.Id
    if ((Get-ModeVerrou $Decision) -eq 'windows' -or $script:VerrouRepli) { Lock-Poste | Out-Null; return }
    if (-not (Grant-DossierSonde) -or -not (Write-VerrouScripts)) { Lock-Poste | Out-Null; return }
    Write-VerrouEtat -Decision $Decision
    $script:VerrouActif = $true
    $vivant = $null
    if ($script:VerrouPid) {
        $vivant = Get-Process -Id $script:VerrouPid -ErrorAction SilentlyContinue
        if ($null -ne $vivant -and $vivant.SessionId -ne $session.Id) {
            # L'utilisateur a changé : l'écran part avec l'ancienne session, un autre vient dans la nouvelle.
            Stop-Process -Id $script:VerrouPid -Force -ErrorAction SilentlyContinue
            $vivant = $null
        }
    }
    if ($null -eq $vivant) {
        # Un écran déjà là (agent redémarré pendant un blocage) : on le reprend au lieu d'en lancer un second.
        # 1.120.0 : aucun PowerShell dans la session (démarrage de Windows) : inutile d'interroger WMI, lent à froid.
        $deja = @()
        if (@(Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session.Id }).Count -gt 0) {
            $deja = @(Get-VerrouProcessus -Session $session.Id)
        }
        if ($deja.Count -gt 0) { $script:VerrouPid = [int]$deja[-1].ProcessId; $script:VerrouLance = Get-Date; return }
    } else {
        Write-DureeVerrou
        # Figé : plus de signe de vie depuis 20 s, passé les 30 premières secondes.
        $age = 9999
        if (Test-Path $script:VerrouVivantPath) { $age = ((Get-Date) - (Get-Item $script:VerrouVivantPath).LastWriteTime).TotalSeconds }
        if ($age -lt 20 -or ((Get-Date) - $script:VerrouLance).TotalSeconds -lt 30) { return }
        Write-Journal "Écran de blocage muet depuis $([int]$age) s : relancé." 'WARN'
        Stop-Process -Id $script:VerrouPid -Force -ErrorAction SilentlyContinue
    }
    $script:VerrouLancements = @(@($script:VerrouLancements) | Where-Object { ((Get-Date) - $_).TotalMinutes -lt 5 })
    if ($script:VerrouLancements.Count -ge 4) {
        $script:VerrouRepli = $true
        Write-Journal "Écran de blocage arrêté ou figé quatre fois en cinq minutes : verrou de Windows jusqu'à la fin du blocage." 'WARN'
        Lock-Poste | Out-Null
        return
    }
    $ligne = ('powershell.exe -NoProfile -NonInteractive -Sta -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Dossier "{1}"') -f $script:VerrouPath, $script:SondeDir
    $script:VerrouLancements = @($script:VerrouLancements) + (Get-Date)
    $numero = [Wts]::RunAsUserProtege($session.Id, $ligne)
    if ($numero -gt 0) {
        $script:VerrouPid = $numero; $script:VerrouLance = Get-Date
        Write-Journal "Écran de blocage lancé dans la session $($session.Id) (processus $numero, protégé)."
    } else {
        Write-Journal "Écran de blocage impossible à lancer : verrou de Windows." 'WARN'
        Lock-Poste | Out-Null
    }
}

function Update-DecisionGardee {
    <#
        1.120.0 : la décision gardée sur le disque, remise à l'heure qu'il est. Home Assistant 2.5.12.101 donne les
        fermetures des prochains jours (« agenda ») : l'agent sait seul s'il faut fermer maintenant, au démarrage de
        Windows ou quand Home Assistant ne répond pas. Sans agenda (Home Assistant plus ancien, ou PC éteint plus
        d'une semaine), un blocage gardé ne vaut plus passé son heure de réouverture.
    #>
    param($Decision)
    if ($null -eq $Decision) { return $null }
    if (@('lock', 'none') -notcontains [string](Get-PropOrDefault $Decision 'action' '')) { return $Decision }
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    $ecran = Get-PropOrDefault $Decision 'ecran_verrou' $null
    $agenda = Get-PropOrDefault $Decision 'agenda' $null
    if ($null -eq $agenda -or [int64](Get-PropOrDefault $agenda 'jusqua' 0) -le $maintenant) {
        $fin = [int64](Get-PropOrDefault $ecran 'reouverture' 0)
        if ($Decision.action -eq 'lock' -and $fin -gt 0 -and $fin -le $maintenant) { $Decision.action = 'none' }
        return $Decision
    }
    $enCours = $null
    foreach ($f in @(Get-PropOrDefault $agenda 'fermetures' @())) {
        $fin = [int64](Get-PropOrDefault $f 'fin' 0)
        if ([int64](Get-PropOrDefault $f 'debut' 0) -le $maintenant -and ($fin -eq 0 -or $fin -gt $maintenant)) { $enCours = $f; break }
    }
    if ($null -eq $enCours) { $Decision.action = 'none'; return $Decision }
    $fin = [int64](Get-PropOrDefault $enCours 'fin' 0)
    # Le même blocage qu'au dernier relevé : son écran complet (raison, demande, tâches) sert encore.
    $meme = ($Decision.action -eq 'lock' -and $null -ne $ecran -and [string](Get-PropOrDefault $ecran 'motif' '') -eq [string](Get-PropOrDefault $enCours 'motif' ''))
    $Decision.action = 'lock'
    if (-not $meme) {
        $ecran = [pscustomobject]@{
            mode = [string](Get-PropOrDefault $agenda 'mode' 'vision'); source = 'planning'
            motif = [string](Get-PropOrDefault $enCours 'motif' ''); reouverture = $fin; couper_son = $true
        }
        $Decision | Add-Member -NotePropertyName ecran_verrou -NotePropertyValue $ecran -Force
    }
    return $Decision
}

function Set-VerrouAvance {
    <#
        1.120.0 : l'écran de blocage tout de suite, avant la sonde, le filtrage et (au démarrage) Home Assistant.
        $Attendre : secondes laissées à la session pour s'ouvrir. Rien si le PC n'est pas fermé ou l'écran déjà là.
    #>
    param($Decision, [int]$Attendre = 0)
    if ($null -eq $Decision -or [string](Get-PropOrDefault $Decision 'action' '') -ne 'lock' -or $script:VerrouActif) { return }
    $script:VerrouProvisoire = $true
    try {
        $fin = (Get-Date).AddSeconds($Attendre)
        while ($true) {
            $session = Get-SessionConsole
            if ($null -ne $session -and $session.Etat -eq $script:WTS_ACTIVE) { Set-EcranVerrou -Decision $Decision; break }
            if ((Get-Date) -ge $fin) { break }
            Start-Sleep -Milliseconds 200
        }
    } catch {
        Write-Journal "Écran de blocage : $_" 'WARN'
        Lock-Poste | Out-Null
    } finally { $script:VerrouProvisoire = $false }
}

function Test-SessionNouvelle {
    <# 1.134.0 : une session est ouverte et aucun écran de blocage n'y a encore été demandé. #>
    $session = Get-SessionConsole
    return ($null -ne $session -and $session.Etat -eq $script:WTS_ACTIVE -and [int]$session.Id -ne $script:VerrouSession)
}

function Set-PrioriteAgent {
    param([switch]$Normale)
    try {
        [Diagnostics.Process]::GetCurrentProcess().PriorityClass = $(if ($Normale) { [Diagnostics.ProcessPriorityClass]::Normal } else { [Diagnostics.ProcessPriorityClass]::BelowNormal })
    } catch { Write-Journal "Priorité de l'agent inchangée : $_" 'WARN' }
}

function Set-EcranSession {
    <#
        1.134.0 : la session s'ouvre alors que l'agent tourne déjà (Windows démarré, puis code tapé plus tard) : l'écran
        de blocage avant tout le reste du tour. Il attendait derrière la sonde, l'icône et Home Assistant : 19 s mesurées.
        Le temps de le lancer, l'agent repasse en priorité normale : l'écran hérite de sa priorité.
    #>
    param($Decision)
    if ($null -eq $Decision -or [string](Get-PropOrDefault $Decision 'action' '') -ne 'lock' -or -not (Test-SessionNouvelle)) { return }
    Set-PrioriteAgent -Normale
    $script:VerrouProvisoire = $true
    try { Set-EcranVerrou -Decision $Decision }
    catch { Write-Journal "Écran de blocage : $_" 'WARN'; Lock-Poste | Out-Null }
    finally { $script:VerrouProvisoire = $false; Set-PrioriteAgent }
}

function Set-PrioriteTache {
    <#
        1.120.0 : la tâche planifiée était créée avec la priorité 7 de Windows : processeur ET disque au plus bas. Au
        démarrage, l'agent passait après tout le reste et mettait dix secondes à se charger. Priorité 4 (normale) ;
        une fois lancé, l'agent se remet lui-même derrière les jeux pour le processeur.
    #>
    try {
        $t = Get-ScheduledTask -TaskName $script:NomTache -ErrorAction Stop
        if ([int]$t.Settings.Priority -le 4) { return }
        $t.Settings.Priority = 4
        $t | Set-ScheduledTask -ErrorAction Stop | Out-Null
        Write-Journal 'Tâche planifiée : priorité normale au démarrage de Windows.'
    } catch { Write-Journal "Priorité de la tâche planifiée inchangée : $_" 'WARN' }
}

function Stop-EcranVerrou {
    <# Le PC rouvre : l'écran se ferme de lui-même (et rend le son) ; de force s'il traîne plus de 5 s. #>
    if (-not $script:VerrouActif) {
        # 1.111.0 : un agent qui redémarre (mise à jour) pendant un blocage ne sait pas qu'un écran est ouvert. Si le
        # PC rouvre avant qu'il l'ait repris, l'écran restait affiché pour rien. Au premier tour ouvert, on regarde une
        # fois s'il en traîne un.
        if ($script:VerrouOrphelinsVus) { return }
        $script:VerrouOrphelinsVus = $true
        if (@(Get-VerrouProcessus).Count -eq 0) { return }
        Write-Journal "Écran de blocage laissé par l'agent précédent alors que le PC est ouvert : retiré."
    }
    $script:VerrouActif = $false; $script:VerrouRepli = $false; $script:VerrouLancements = @(); $script:VerrouCodeRetour = $null
    try { Write-FichierSysteme -Chemin $script:VerrouEtatPath -Texte '{"actif":false}' } catch { }
    $script:VerrouJson = ''
    $fin = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $fin -and @(Get-VerrouProcessus).Count -gt 0) { Start-Sleep -Milliseconds 500 }
    foreach ($p in @(Get-VerrouProcessus)) {
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { Write-Journal "Écran de blocage $($p.ProcessId) non arrêté : $_" 'WARN' }
    }
    $script:VerrouPid = 0
    $script:VerrouSession = -1
    Write-Journal "Écran de blocage retiré."
}

function Sync-Compteur {
    <#
        1.96.0 : « Fermeture dans 4:59 » en bas à droite avant une fermeture annoncée par Home Assistant (module
        « Préavis ») : `fermeture_prevue` jusqu'à une heure avant (Home Assistant 2.5.12.31), sinon `preavis`.
        Le compteur se lance dans l'heure et ne paraît qu'au délai choisi sur ce PC (réglages de la fenêtre
        Vision, 10 min par défaut). Rien pendant un blocage ni quand rien n'est annoncé.
    #>
    param($Decision)
    $fin = 0; $motif = ''
    if ($null -ne $Decision -and $Decision.action -ne 'lock' -and (Module-Actif 'preavis')) {
        $pre = Get-PropOrDefault $Decision 'fermeture_prevue' $null
        if ($null -eq $pre) { $pre = Get-PropOrDefault $Decision 'preavis' $null }
        if ($null -ne $pre) { $fin = [int64](Get-PropOrDefault $pre 'fin' 0); $motif = [string](Get-PropOrDefault $pre 'motif' '') }
    }
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    if ($fin -le $maintenant -or ($fin - $maintenant) -gt 3630) {
        if ($script:CompteurFin -ne 0) {
            try { Write-FichierSysteme -Chemin $script:CompteurEtatPath -Texte '{"fin":0}' } catch { }
            $script:CompteurFin = 0; $script:CompteurJson = ''
        }
        return
    }
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }
    if (-not (Grant-DossierSonde) -or -not (Write-VerrouScripts)) { return }
    $json = @{ fin = $fin; titre = (T 'compteur.titre'); motif = $motif } | ConvertTo-Json -Compress
    if ($json -ne $script:CompteurJson) { Write-FichierSysteme -Chemin $script:CompteurEtatPath -Texte $json; $script:CompteurJson = $json }
    $script:CompteurFin = $fin
    $vivants = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session.Id -and $_.CommandLine -like '*HAParental-session\compteur.ps1*' })
    if ($vivants.Count -gt 0) { return }
    $ligne = ('powershell.exe -NoProfile -NonInteractive -Sta -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Dossier "{1}"') -f $script:CompteurPath, $script:SondeDir
    if ([Wts]::RunAsUser($session.Id, $ligne)) { Write-Journal "Compte à rebours avant fermeture affiché." }
}

# Sonde d'inactivité, exécutée dans la session de l'utilisateur.
#
# WTSINFOW.LastInputTime n'est tenu à jour que pour les sessions distantes :
# sur la session console il reste figé à l'ouverture et donnerait des durées
# absurdes. GetLastInputInfo, lui, est fiable — mais ne renvoie que
# l'activité de la session qui l'appelle. D'où cette petite boucle lancée
# chez l'utilisateur, qui écrit son résultat là où le service peut le lire.
$script:SondeSource = @'
param([string]$Sortie)

# Une seule sonde par session. Le lanceur y veille deja ; c'est ici que la
# garantie tient pour de bon. Un verrou abandonne (sonde tuee) se reprend.
$verrou = New-Object Threading.Mutex($false, 'Local\VisionSonde')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -Namespace Sonde -Name Entree -MemberDefinition @"
[StructLayout(LayoutKind.Sequential)]
public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

[DllImport("user32.dll")]
public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

[DllImport("kernel32.dll")]
public static extern uint GetTickCount();

[DllImport("user32.dll")]
public static extern IntPtr GetForegroundWindow();

[DllImport("user32.dll")]
public static extern int GetWindowThreadProcessId(IntPtr fenetre, out int pid);

public static double Secondes()
{
    LASTINPUTINFO infos = new LASTINPUTINFO();
    infos.cbSize = (uint)Marshal.SizeOf(infos);
    if (!GetLastInputInfo(ref infos)) return -1;
    return (GetTickCount() - infos.dwTime) / 1000.0;
}

public static int PidAuPremierPlan()
{
    int pid = 0;
    IntPtr fenetre = GetForegroundWindow();
    if (fenetre == IntPtr.Zero) return 0;
    GetWindowThreadProcessId(fenetre, out pid);
    return pid;
}
"@

# Programmes qui ont une fenêtre mais que personne n'utilise : les compter
# reviendrait à dire que l'enfant « se sert de l'explorateur » en permanence.
# Programmes de Windows et utilitaires de barre des taches : ils tournent
# tout le temps, personne ne les choisit. Home Assistant ecarte les memes
# noms de son cote (BRUIT_APPS) : ici c'est pour ne pas les transmettre.
$script:Ignores = @(
    'applicationframehost', 'textinputhost', 'shellexperiencehost',
    'searchhost', 'searchapp', 'searchui', 'startmenuexperiencehost',
    'systemsettings', 'lockapp', 'explorer', 'dwm', 'sihost', 'taskhostw',
    'runtimebroker', 'dllhost', 'backgroundtaskhost', 'useroobebroker',
    'ctfmon', 'conhost', 'smartscreen', 'securityhealthsystray',
    'rtkuwp', 'rtkauduservice64', 'nahimic3', 'nahimicservice',
    'razerappengine', 'razercentralservice', 'razersynapseservice',
    'armourycrate', 'nvcontainer', 'nvsphelper64',
    'widgets', 'widgetboard', 'phoneexperiencehost'
)

function Get-NomProcessus {
    param([int]$Identifiant)
    if ($Identifiant -le 0) { return '' }
    $p = Get-Process -Id $Identifiant -ErrorAction SilentlyContinue
    if ($null -eq $p) { return '' }
    return $p.ProcessName.ToLowerInvariant()
}

while ($true) {
    try {
        $premier = Get-NomProcessus ([Sonde.Entree]::PidAuPremierPlan())
        if ($script:Ignores -contains $premier) { $premier = '' }

        $ouverts = @(
            Get-Process |
                Where-Object { $_.MainWindowHandle -ne 0 } |
                ForEach-Object { $_.ProcessName.ToLowerInvariant() } |
                Where-Object { $script:Ignores -notcontains $_ } |
                Sort-Object -Unique
        )

        # Pas de conversion de date ici : sur un Windows français,
        # [double]::Parse d'un horodatage à point décimal lève une
        # exception et la sonde n'écrirait jamais rien. La fraîcheur du
        # relevé se juge sur la date du fichier.
        # On ne remonte que des noms de programmes, jamais les titres de
        # fenêtres : ils en diraient beaucoup trop.
        @{
            idle    = [int][Sonde.Entree]::Secondes()
            pid     = $PID
            premier = $premier
            ouverts = $ouverts
            langue  = [string](Get-UICulture).Name
            formats = [string](Get-Culture).Name
        } | ConvertTo-Json -Compress | Set-Content -Path "$Sortie.tmp" -Encoding UTF8
        # Ecrire a cote puis remplacer : un lecteur ne tombe jamais sur un
        # fichier tronque a zero le temps d'une ecriture.
        Move-Item -LiteralPath "$Sortie.tmp" -Destination $Sortie -Force
    } catch { }
    Start-Sleep -Seconds 5
}
'@

# Sonde « niveau sonore » (1.93.4) : voir l'en-tête du script. Même mécanique que la sonde d'inactivité
# (un processus dans la session de l'utilisateur, un verrou nommé, un fichier écrit à côté puis remplacé).
$script:SonSource = @'
param([string]$Sortie, [string]$Reglages, [int]$DureeS = 0)

# Niveau sonore (agent Vision 1.93.4, module « son » de Home Assistant 2.5.12.3).
# Tourne dans la session de l'utilisateur. Ecoute TOUS les micros actifs (WASAPI, mode partage : les autres
# programmes gardent le micro), calcule un niveau RMS toutes les 100 ms, et n'ecrit que des NOMBRES dans $Sortie :
# moyenne de la derniere minute, maximum, pic des 10 dernieres secondes, instant, nombre de micros, depassements,
# plus le nombre et les noms des micros pris en compte, et pour CHAQUE micro son niveau et son etat (1.93.5).
# 1.93.5 : la composante continue (DC) de chaque canal est retiree avant le RMS (on soustrait sa moyenne sur la
# lecture) : un micro decale ne gonfle plus le plancher de la piece vide.
# Le niveau d'une tranche est la moyenne (en energie) des SEULS micros allumes (retour d'essai) : un micro muet dans Windows, un
# silence numerique (drapeau SILENT ou echantillons tous a 0) ou un niveau fige plus de micro_fige_s secondes est
# exclu et ne tire jamais le niveau vers le bas ; desactive ou debranche, il n'est plus enumere (re-ouverture 60 s).
# 1.93.5 : un micro dont le nom contient un des micros_exclus (ex. un casque colle a la bouche) est ignore (etat exclu).
# 1.93.5 (retour d'essai) : un micro sous micro_plancher_dbfs (-90 par defaut, avant calibration) ne capte rien : il compte
# comme eteint (etat sous_plancher).
# Aucun micro actif : pas de niveau du tout (Home Assistant affiche « indisponible », jamais 0).
# Aucun echantillon n'est garde ni envoye : le tampon est remis a zero apres chaque calcul.
# Echelle : dB relatifs 0..100 = dBFS + 100 + calibration (la meme que l'appli Android, NiveauSonoreCalcul).
# $Reglages (JSON ecrit par l'agent) : { seuil_db, sensibilite_s, calibration_db, micro_fige_s, micro_plancher_dbfs,
# micros_exclus:[morceaux de noms], plages:[{debut,fin}] }.
# $DureeS > 0 : essai, s'arrete apres ce delai (banc).

$verrou = New-Object Threading.Mutex($false, 'Local\VisionSon')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace VisionSon
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumeratorCom { }

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
        int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        int RegisterEndpointNotificationCallback(IntPtr client);
        int UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection
    {
        int GetCount(out uint count);
        int Item(uint index, out IMMDevice device);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        int Activate(ref Guid iid, uint clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object itf);
        int OpenPropertyStore(uint access, out IPropertyStore properties);
        int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        int GetState(out uint state);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PropertyKey { public Guid fmtid; public int pid; }

    [StructLayout(LayoutKind.Explicit)]
    struct PropVariant
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr p;
        [FieldOffset(16)] public long reserve; // 24 octets en 64 bits ; plus grand que necessaire en 32 bits
    }

    [Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        int GetCount(out uint count);
        int GetAt(uint index, out PropertyKey key);
        int GetValue(ref PropertyKey key, out PropVariant value);
        int SetValue(ref PropertyKey key, ref PropVariant value);
        int Commit();
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume
    {
        int RegisterControlChangeNotify(IntPtr notify);
        int UnregisterControlChangeNotify(IntPtr notify);
        int GetChannelCount(out uint count);
        int SetMasterVolumeLevel(float level, ref Guid context);
        int SetMasterVolumeLevelScalar(float level, ref Guid context);
        int GetMasterVolumeLevel(out float level);
        int GetMasterVolumeLevelScalar(out float level);
        int SetChannelVolumeLevel(uint channel, float level, ref Guid context);
        int SetChannelVolumeLevelScalar(uint channel, float level, ref Guid context);
        int GetChannelVolumeLevel(uint channel, out float level);
        int GetChannelVolumeLevelScalar(uint channel, out float level);
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid context);
        int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioClient
    {
        int Initialize(int shareMode, uint streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
        int GetBufferSize(out uint frames);
        int GetStreamLatency(out long latency);
        int GetCurrentPadding(out uint padding);
        int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closest);
        int GetMixFormat(out IntPtr format);
        int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
        int Start();
        int Stop();
        int Reset();
        int SetEventHandle(IntPtr handle);
        int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
    }

    [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioCaptureClient
    {
        int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong qpcPosition);
        int ReleaseBuffer(uint frames);
        int GetNextPacketSize(out uint frames);
    }

    /// Un micro ouvert en capture partagee. LireRms() vide ce qui attend et rend le RMS (0..1) des echantillons lus,
    /// composante continue retiree canal par canal (1.93.5), 0 pour un silence numerique (drapeau SILENT,
    /// echantillons tous exactement a 0, ou rien d'autre qu'un niveau continu), ou -1 s'il n'y avait rien.
    /// Rien n'est garde : le tampon de Windows est rendu aussitot.
    public class Micro
    {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
        static readonly Guid IID_IAudioEndpointVolume = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
        static readonly Guid IID_IAudioClient = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        static readonly Guid IID_IAudioCaptureClient = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
        static readonly Guid SousFormatFlottant = new Guid("00000003-0000-0010-8000-00AA00389B71");
        static readonly Guid SousFormatPcm = new Guid("00000001-0000-0010-8000-00AA00389B71");

        IAudioClient client;
        IAudioCaptureClient capture;
        IAudioEndpointVolume volume;
        int canaux, bits, blocOctets;
        bool flottant;
        public string Id;
        public string Nom;
        public bool EnPanne;

        /// Coupe dans Windows (micro « muet ») ; faux si on ne sait pas le lire.
        public bool Muet()
        {
            if (volume == null) return false;
            try { bool m; return volume.GetMute(out m) == 0 && m; } catch { return false; }
        }

        static string NomAmical(IMMDevice appareil)
        {
            IPropertyStore props = null;
            try
            {
                if (appareil.OpenPropertyStore(0 /* STGM_READ */, out props) != 0 || props == null) return null;
                PropertyKey cle = new PropertyKey();
                cle.fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"); cle.pid = 14; // PKEY_Device_FriendlyName
                PropVariant v;
                if (props.GetValue(ref cle, out v) != 0) return null;
                try { return v.vt == 31 /* VT_LPWSTR */ && v.p != IntPtr.Zero ? Marshal.PtrToStringUni(v.p) : null; }
                finally { PropVariantClear(ref v); }
            }
            catch { return null; }
            finally { if (props != null) { try { Marshal.ReleaseComObject(props); } catch { } } }
        }

        public static List<Micro> Ouvrir()
        {
            List<Micro> sortie = new List<Micro>();
            IMMDeviceEnumerator enumerateur = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
            IMMDeviceCollection liste;
            if (enumerateur.EnumAudioEndpoints(1 /* eCapture */, 1 /* DEVICE_STATE_ACTIVE */, out liste) != 0) return sortie;
            uint n; liste.GetCount(out n);
            for (uint i = 0; i < n; i++)
            {
                IMMDevice appareil;
                if (liste.Item(i, out appareil) != 0) continue;
                Micro m = new Micro();
                try { if (m.Demarrer(appareil)) sortie.Add(m); else m.Fermer(); }
                catch { m.Fermer(); }
            }
            return sortie;
        }

        bool Demarrer(IMMDevice appareil)
        {
            string id; appareil.GetId(out id); Id = id;
            Nom = NomAmical(appareil);
            if (string.IsNullOrEmpty(Nom)) Nom = id;
            object o;
            Guid vid = IID_IAudioEndpointVolume;
            try { if (appareil.Activate(ref vid, 23, IntPtr.Zero, out o) == 0) volume = (IAudioEndpointVolume)o; } catch { volume = null; }
            Guid iid = IID_IAudioClient;
            if (appareil.Activate(ref iid, 23 /* CLSCTX_ALL */, IntPtr.Zero, out o) != 0) return false;
            client = (IAudioClient)o;
            IntPtr fmt;
            if (client.GetMixFormat(out fmt) != 0 || fmt == IntPtr.Zero) return false;
            try
            {
                int tag = Marshal.ReadInt16(fmt, 0) & 0xFFFF;
                canaux = Marshal.ReadInt16(fmt, 2);
                blocOctets = Marshal.ReadInt16(fmt, 12);
                bits = Marshal.ReadInt16(fmt, 14);
                if (tag == 0xFFFE)
                {
                    byte[] g = new byte[16]; Marshal.Copy(new IntPtr(fmt.ToInt64() + 24), g, 0, 16);
                    Guid sous = new Guid(g);
                    flottant = sous == SousFormatFlottant;
                    if (!flottant && sous != SousFormatPcm) return false;
                }
                else if (tag == 3) flottant = true;
                else if (tag == 1) flottant = false;
                else return false;
                // Partage (0), sans drapeau, tampon d'une seconde : le micro reste disponible aux autres programmes.
                if (client.Initialize(0, 0, 10000000, 0, fmt, IntPtr.Zero) != 0) return false;
            }
            finally { Marshal.FreeCoTaskMem(fmt); }
            Guid cid = IID_IAudioCaptureClient;
            if (client.GetService(ref cid, out o) != 0) return false;
            capture = (IAudioCaptureClient)o;
            return client.Start() == 0;
        }

        public double LireRms()
        {
            if (capture == null) return -1;
            // Par canal : somme et somme des carres, pour retirer la moyenne (composante continue) a la fin.
            double[] somme = new double[Math.Max(1, canaux)], carres = new double[Math.Max(1, canaux)];
            long n = 0; long silencieux = 0;
            uint paquet;
            while (true)
            {
                if (capture.GetNextPacketSize(out paquet) != 0) { EnPanne = true; break; }
                if (paquet == 0) break;
                IntPtr data; uint frames, flags; ulong pos, qpc;
                if (capture.GetBuffer(out data, out frames, out flags, out pos, out qpc) != 0) { EnPanne = true; break; }
                bool silence = (flags & 2) != 0; // AUDCLNT_BUFFERFLAGS_SILENT
                int total = (int)frames * canaux;
                if (!silence && data != IntPtr.Zero && total > 0)
                {
                    if (flottant && bits == 32)
                    {
                        float[] e = new float[total]; Marshal.Copy(data, e, 0, total);
                        for (int i = 0; i < total; i++) { double v = e[i]; int c = i % canaux; somme[c] += v; carres[c] += v * v; }
                        Array.Clear(e, 0, total);
                    }
                    else if (!flottant && bits == 16)
                    {
                        short[] e = new short[total]; Marshal.Copy(data, e, 0, total);
                        for (int i = 0; i < total; i++) { double v = e[i] / 32768.0; int c = i % canaux; somme[c] += v; carres[c] += v * v; }
                        Array.Clear(e, 0, total);
                    }
                    else if (!flottant && bits == 32)
                    {
                        int[] e = new int[total]; Marshal.Copy(data, e, 0, total);
                        for (int i = 0; i < total; i++) { double v = e[i] / 2147483648.0; int c = i % canaux; somme[c] += v; carres[c] += v * v; }
                        Array.Clear(e, 0, total);
                    }
                    n += total;
                }
                // Un paquet marque silencieux ne compte pas comme des zeros : il ne tire pas le niveau vers le bas.
                else if (silence) silencieux += total;
                capture.ReleaseBuffer(frames);
            }
            if (n == 0) return silencieux > 0 ? 0.0 : -1.0;
            return RmsSansContinu(somme, carres, n);
        }

        /// RMS sans composante continue : par canal, variance = moyenne des carres - carre de la moyenne ; puis la
        /// moyenne des variances. Rien d'autre qu'un niveau continu (ou des zeros) : 0, un silence numerique.
        public static double RmsSansContinu(double[] somme, double[] carres, long n)
        {
            int k = somme.Length; double par = (double)n / k, total = 0;
            if (par <= 0) return 0.0;
            for (int c = 0; c < k; c++)
            {
                double q = carres[c] / par, m = somme[c] / par, v = q - m * m;
                // Sous 1e-10 de l energie du canal (100 dB sous le continu) : un reste d arrondi, pas du son.
                if (v > 1e-10 * q) total += v;
            }
            double r = Math.Sqrt(total / k);
            return r < 1e-9 ? 0.0 : r; // sous -180 dBFS : arrondis de calcul, pas du son
        }

        public void Fermer()
        {
            try { if (client != null) client.Stop(); } catch { }
            if (capture != null) { try { Marshal.ReleaseComObject(capture); } catch { } capture = null; }
            if (volume != null) { try { Marshal.ReleaseComObject(volume); } catch { } volume = null; }
            if (client != null) { try { Marshal.ReleaseComObject(client); } catch { } client = null; }
        }
    }
}
"@

function Lire-Config {
    param([string]$Chemin)
    $c = @{ seuil = 75; sensibilite = 3; calibration = 0; fige = 10; plancher = -90; exclus = @(); plages = @()
            anim = $false; animSon = $true; animVolume = 40; animRepos = 60; animTitre = ''; animTexte = '' }
    if (-not $Chemin -or -not (Test-Path $Chemin)) { return $c }
    try {
        $j = Get-Content -LiteralPath $Chemin -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.PSObject.Properties['seuil_db']) { $c.seuil = [double]$j.seuil_db }
        if ($j.PSObject.Properties['sensibilite_s']) { $c.sensibilite = [double]$j.sensibilite_s }
        if ($j.PSObject.Properties['calibration_db']) { $c.calibration = [double]$j.calibration_db }
        if ($j.PSObject.Properties['micro_fige_s']) { $c.fige = [math]::Max(2.0, [double]$j.micro_fige_s) }
        if ($j.PSObject.Properties['micros_exclus'] -and $null -ne $j.micros_exclus) {
            $c.exclus = @(@($j.micros_exclus) | ForEach-Object { [string]$_ } | Where-Object { $_ })
        }
        if ($j.PSObject.Properties['micro_plancher_dbfs']) { $c.plancher = [math]::Min(-40.0, [math]::Max(-120.0, [double]$j.micro_plancher_dbfs)) }
        # 1.95.0 : l'animation « trop de bruit » (absente : aucune animation).
        if ($j.PSObject.Properties['animation'] -and $null -ne $j.animation) {
            $a = $j.animation
            $c.anim = [bool]$a.actif
            if ($a.PSObject.Properties['son']) { $c.animSon = [bool]$a.son }
            if ($a.PSObject.Properties['volume']) { $c.animVolume = [int][math]::Min(100, [math]::Max(0, [double]$a.volume)) }
            if ($a.PSObject.Properties['repos_s']) { $c.animRepos = [math]::Max(10.0, [double]$a.repos_s) }
            if ($a.PSObject.Properties['titre']) { $c.animTitre = ([string]$a.titre) -replace '"', '' }
            if ($a.PSObject.Properties['texte']) { $c.animTexte = ([string]$a.texte) -replace '"', '' }
        }
        if ($j.PSObject.Properties['plages'] -and $null -ne $j.plages) {
            $c.plages = @(@($j.plages) | ForEach-Object {
                $d = ([string]$_.debut).Split(':'); $f = ([string]$_.fin).Split(':')
                @{ d = [int]$d[0] * 60 + [int]$d[1]; f = [int]$f[0] * 60 + [int]$f[1] }
            })
        }
    } catch { }
    return $c
}

function Dans-Plages {
    param($Plages, [int]$Minute)
    if (-not $Plages -or @($Plages).Count -eq 0) { return $true }
    foreach ($p in @($Plages)) {
        if ($p.d -eq $p.f) { return $true }
        if ($p.d -lt $p.f -and $Minute -ge $p.d -and $Minute -lt $p.f) { return $true }
        if ($p.d -gt $p.f -and ($Minute -ge $p.d -or $Minute -lt $p.f)) { return $true }
    }
    return $false
}

function Niveau-Relatif {
    # RMS (0..1) -> dB relatifs 0..100 (dBFS + 100 + calibration), comme NiveauSonoreCalcul.niveauRms.
    param([double]$Rms, [double]$Calibration)
    if ($Rms -le 0) { return 0.0 }
    $db = 20.0 * [math]::Log10($Rms) + 100.0 + $Calibration
    return [math]::Max(0.0, [math]::Min(100.0, $db))
}

function Mesurer-Tranche {
    <# Une tranche de 100 ms : le RMS moyen (en energie) des seuls micros allumes, ou -1 s'il n'y en a aucun.
       Exclus : muet dans Windows, silence numerique (0 exact, -inf dBFS), niveau fige depuis plus de $Fige secondes.
       Un micro sans donnees cette tranche ne compte pas non plus. $Figes et $VusActifs (par Id) sont tenus a jour.
       1.93.5 : $ParMicro (par Id) recoit l'etat de chaque micro (actif, muet, silence, sous_plancher, fige,
       sans_donnees) et son energie (actif, sous_plancher ou fige), pour le niveau par micro. Un micro sous
       $PlancherDbfs (avant calibration) ne capte rien : il compte comme eteint (retour d'essai). #>
    param($Micros, [hashtable]$Figes, [hashtable]$VusActifs, [datetime]$Maintenant, [double]$Fige, [hashtable]$ParMicro = @{},
          [double]$PlancherDbfs = -90, [string[]]$Exclus = @())
    $sommeCarres = 0.0; $nActifs = 0
    foreach ($m in @($Micros)) {
        $p = $ParMicro[$m.Id]
        if ($null -eq $p) { $p = @{ nom = [string]$m.Nom; energie = 0.0; n = 0; etat = 'sans_donnees' }; $ParMicro[$m.Id] = $p }
        try { $r = [double]$m.LireRms() } catch { $r = -1.0 }
        if ($r -lt 0) { continue }
        $exclu = $false
        foreach ($x in @($Exclus)) { if ($x -and ([string]$m.Nom).IndexOf([string]$x, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $exclu = $true; break } }
        if ($exclu) { if ($r -gt 0) { $p.energie += $r * $r; $p.n++ }; $Figes.Remove($m.Id); $p.etat = 'exclu'; continue }
        $muet = $false; try { $muet = [bool]$m.Muet() } catch { }
        if ($muet -or $r -le 0) { $Figes.Remove($m.Id); $p.etat = $(if ($muet) { 'muet' } else { 'silence' }); continue }
        $p.energie += $r * $r; $p.n++
        $dbm = 20.0 * [math]::Log10($r)
        if ($dbm -lt $PlancherDbfs) { $Figes.Remove($m.Id); $p.etat = 'sous_plancher'; continue }
        $f = $Figes[$m.Id]
        if ($null -eq $f -or [math]::Abs($f.db - $dbm) -gt 0.01) { $Figes[$m.Id] = @{ db = $dbm; depuis = $Maintenant } }
        elseif (($Maintenant - $f.depuis).TotalSeconds -ge $Fige) { $p.etat = 'fige'; continue }
        $p.etat = 'actif'
        $sommeCarres += $r * $r; $nActifs++
        $VusActifs[$m.Id] = @{ quand = $Maintenant; nom = [string]$m.Nom }
    }
    if ($nActifs -eq 0) { return -1.0 }
    return [math]::Sqrt($sommeCarres / $nActifs)
}

function Detail-Micros {
    <# 1.93.5 : pour chaque micro encore ouvert, son nom, son etat et son niveau relatif (0..100, calibre) sur la
       fenetre ecoulee ; puis la fenetre repart de zero. Oublie les micros fermes. #>
    param($Micros, [hashtable]$ParMicro, [double]$Calibration)
    $ouverts = @{}; foreach ($m in @($Micros)) { $ouverts[$m.Id] = $true }
    foreach ($id in @($ParMicro.Keys)) { if (-not $ouverts.ContainsKey($id)) { $ParMicro.Remove($id) } }
    $sortie = @()
    foreach ($id in @($ParMicro.Keys)) {
        $p = $ParMicro[$id]
        $d = [ordered]@{ nom = $p.nom; etat = $p.etat }
        if ($p.n -gt 0) { $d.niveau = [math]::Round((Niveau-Relatif -Rms ([math]::Sqrt($p.energie / $p.n)) -Calibration $Calibration), 1) }
        $sortie += [pscustomobject]$d
        $p.energie = 0.0; $p.n = 0
    }
    return @($sortie | Sort-Object nom)
}

function Micros-Pris {
    <# Les Id des micros pris en compte ces $FenetreS dernieres secondes et encore ouverts ; oublie les autres. #>
    param($Micros, [hashtable]$Figes, [hashtable]$VusActifs, [datetime]$Maintenant, [double]$FenetreS = 5)
    $ouverts = @{}; foreach ($m in @($Micros)) { $ouverts[$m.Id] = $true }
    foreach ($id in @($VusActifs.Keys)) { if (-not $ouverts.ContainsKey($id)) { $VusActifs.Remove($id); $Figes.Remove($id) } }
    return @($VusActifs.Keys | Where-Object { ($Maintenant - $VusActifs[$_].quand).TotalSeconds -le $FenetreS })
}

$TRANCHES_MINUTE = 600   # 100 ms par tranche
$energies = New-Object double[] $TRANCHES_MINUTE
$niveaux  = New-Object double[] $TRANCHES_MINUTE
$pos = 0; $rempli = 0
$depassements = New-Object System.Collections.ArrayList
$config = Lire-Config $Reglages
$derniereConfig = Get-Date
$derniereEcriture = Get-Date
$derniereOuverture = [datetime]::MinValue
$micros = @()
$figes = @{}        # par micro (Id) : dernier niveau (dB) et depuis quand il ne bouge plus
$vusActifs = @{}    # par micro (Id) : derniere fois qu'il a compte dans la moyenne, et son nom
$parMicro = @{}     # par micro (Id) : etat et energie de la fenetre en cours (niveau par micro, 1.93.5)
$auDessusDepuis = $null   # depuis quand le niveau depasse le seuil sans interruption
$armee = $true            # une alerte par passage au-dessus du seuil
$derniereAnim = [datetime]::MinValue   # 1.95.0 : au plus une animation par « repos » (animation.repos_s)
$animScript = Join-Path (Split-Path -Parent $Reglages) 'anim.ps1'
$debut = Get-Date

while ($true) {
    $maintenant = Get-Date
    if ($DureeS -gt 0 -and ($maintenant - $debut).TotalSeconds -ge $DureeS) { break }
    # Les micros : ouverts au depart, puis re-ouverts toutes les 60 s (branchements) ou des qu'un tombe en panne.
    $panne = @($micros | Where-Object { $_.EnPanne }).Count -gt 0
    if ($panne -or ($maintenant - $derniereOuverture).TotalSeconds -ge 60) {
        foreach ($m in $micros) { try { $m.Fermer() } catch { } }
        try { $micros = @([VisionSon.Micro]::Ouvrir()) } catch { $micros = @() }
        $derniereOuverture = $maintenant
    }
    if (($maintenant - $derniereConfig).TotalSeconds -ge 10) { $config = Lire-Config $Reglages; $derniereConfig = $maintenant }

    # Une tranche de 100 ms : la moyenne des seuls micros allumes (Mesurer-Tranche).
    $rmsMoyen = Mesurer-Tranche -Micros $micros -Figes $figes -VusActifs $vusActifs -Maintenant $maintenant -Fige $config.fige -ParMicro $parMicro -PlancherDbfs $config.plancher -Exclus $config.exclus
    if ($rmsMoyen -ge 0) {
        $db = Niveau-Relatif -Rms $rmsMoyen -Calibration $config.calibration
        $energies[$pos] = [math]::Pow(10.0, $db / 10.0); $niveaux[$pos] = $db
        $pos = ($pos + 1) % $TRANCHES_MINUTE; if ($rempli -lt $TRANCHES_MINUTE) { $rempli++ }
        # Detection : au-dessus du seuil pendant « sensibilite » secondes sans interruption, une alerte, puis
        # il faut repasser sous le seuil pour en avoir une autre.
        if ($db -ge $config.seuil) {
            if ($null -eq $auDessusDepuis) { $auDessusDepuis = $maintenant }
            elseif ($armee -and ($maintenant - $auDessusDepuis).TotalSeconds -ge $config.sensibilite) {
                $armee = $false
                if (Dans-Plages -Plages $config.plages -Minute ($maintenant.Hour * 60 + $maintenant.Minute)) {
                    $ts = [long]([DateTimeOffset]::new($maintenant.ToUniversalTime())).ToUnixTimeMilliseconds()
                    [void]$depassements.Add(@{ ts = $ts; db = [math]::Round($db, 1) })
                    # 1.95.0 : l'animation « trop de bruit », tout de suite, sans attendre Home Assistant.
                    if ($config.anim -and ($maintenant - $derniereAnim).TotalSeconds -ge $config.animRepos -and (Test-Path $animScript)) {
                        $derniereAnim = $maintenant
                        try {
                            $arg = ('-NoProfile -NonInteractive -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" ' +
                                    '-Titre "{1}" -Texte "{2}" -Volume {3} -Son {4}') -f $animScript, $config.animTitre,
                                    $config.animTexte, $config.animVolume, [int][bool]$config.animSon
                            Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -WindowStyle Hidden
                        } catch { }
                    }
                }
            }
        } else { $auDessusDepuis = $null; $armee = $true }
    }

    if (($maintenant - $derniereEcriture).TotalSeconds -ge 5) {
        $derniereEcriture = $maintenant
        try {
            # Les micros pris en compte ces 5 dernieres secondes (encore ouverts). Aucun : la minute est oubliee et
            # aucun niveau n'est ecrit (jamais 0), le capteur passe a « indisponible ».
            $pris = @(Micros-Pris -Micros $micros -Figes $figes -VusActifs $vusActifs -Maintenant $maintenant)
            if ($pris.Count -eq 0) { $rempli = 0; $pos = 0; $auDessusDepuis = $null; $armee = $true }
            $n = $rempli
            $sortieObj = @{ pid = $PID; micros = @($micros).Count; micros_actifs = $pris.Count
                            micros_liste = @($pris | ForEach-Object { $vusActifs[$_].nom } | Sort-Object)
                            micros_detail = @(Detail-Micros -Micros $micros -ParMicro $parMicro -Calibration $config.calibration) }
            if ($n -gt 0) {
                $sommeE = 0.0; $max = 0.0
                for ($i = 0; $i -lt $n; $i++) { $sommeE += $energies[$i]; if ($niveaux[$i] -gt $max) { $max = $niveaux[$i] } }
                $sortieObj.niveau = [math]::Round(10.0 * [math]::Log10($sommeE / $n), 1)
                $sortieObj.maximum = [math]::Round($max, 1)
                $pic = 0.0; $inst = 0.0; $k = 0
                for ($i = 1; $i -le [math]::Min(100, $n); $i++) {
                    $v = $niveaux[(($pos - $i) % $TRANCHES_MINUTE + $TRANCHES_MINUTE) % $TRANCHES_MINUTE]
                    if ($v -gt $pic) { $pic = $v }
                    if ($i -le 10) { $inst += $v; $k++ }
                }
                $sortieObj.pic10 = [math]::Round($pic, 1)
                if ($k -gt 0) { $sortieObj.instant = [math]::Round($inst / $k, 1) }
            }
            # Les depassements des 10 dernieres minutes : Home Assistant ignore ceux qu'il a deja vus.
            $limite = [long]([DateTimeOffset]::new($maintenant.ToUniversalTime().AddMinutes(-10))).ToUnixTimeMilliseconds()
            $garder = @($depassements | Where-Object { $_.ts -ge $limite })
            $depassements.Clear(); foreach ($d in $garder) { [void]$depassements.Add($d) }
            $sortieObj.depassements = @($garder)
            $sortieObj | ConvertTo-Json -Compress -Depth 4 | Set-Content -Path "$Sortie.tmp" -Encoding UTF8
            Move-Item -LiteralPath "$Sortie.tmp" -Destination $Sortie -Force
        } catch { }
    }
    Start-Sleep -Milliseconds 100
}
foreach ($m in $micros) { try { $m.Fermer() } catch { } }
'@

# 1.95.0 : l'animation « trop de bruit » (validée sur maquette). Lancée par la sonde du niveau sonore, dans la session
# de l'utilisateur, sous Windows PowerShell 5.1 en STA (WPF).
$script:AnimSource = @'
param([string]$Titre = '', [string]$Texte = '', [int]$Volume = 40, [int]$Son = 1, [int]$DureeS = 5)
# 1.95.0 : l'animation « trop de bruit », lancée par la sonde du niveau sonore dans la session de l'utilisateur.
# Une petite fenêtre transparente en bas à droite, au-dessus des autres, qui ne prend ni le clavier ni la souris
# (les clics passent au travers) : rien n'est fermé ni réduit. Un petit son synthétisé (sifflet puis « pouf »),
# aucun fichier. Elle se ferme seule au bout de $DureeS secondes.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -Namespace VisionAnim -Name Fenetre -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowLong(System.IntPtr h, int i);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int SetWindowLong(System.IntPtr h, int i, int v);
"@

function Son-Bruit([int]$Vol) {
    # Sifflet de bouilloire qui monte (1 s), puis un « pouf » de bruit filtré (0,4 s) : WAV 16 bits mono en mémoire.
    $taux = 22050; $n1 = [int]($taux * 1.0); $n2 = [int]($taux * 0.4)
    $a = [math]::Min(1.0, [math]::Max(0.0, $Vol / 100.0)) * 0.6
    $ech = New-Object 'System.Int16[]' ($n1 + $n2)
    $phase = 0.0
    for ($i = 0; $i -lt $n1; $i++) {
        $t = $i / $taux
        $f = 900.0 * [math]::Pow(2200.0 / 900.0, $t / 0.9) + 40.0 * [math]::Sin(2 * [math]::PI * 18 * $t)
        $phase += 2 * [math]::PI * $f / $taux
        $env = [math]::Min(1.0, $t / 0.15) * [math]::Min(1.0, [math]::Max(0.0, (1.0 - $t) / 0.2))
        $ech[$i] = [int16](32000 * $a * $env * [math]::Sin($phase))
    }
    $alea = New-Object System.Random 7; $bas = 0.0
    for ($i = 0; $i -lt $n2; $i++) {
        $bas += 0.22 * (($alea.NextDouble() * 2 - 1) - $bas)
        $ech[$n1 + $i] = [int16](32000 * [math]::Min(1.0, $a * 2.2) * $bas * (1.0 - $i / $n2))
    }
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $donnees = $ech.Length * 2
    $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $donnees)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$taux); $w.Write([int]($taux * 2)); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]$donnees)
    foreach ($s in $ech) { $w.Write($s) }
    $w.Flush(); $ms.Position = 0
    return $ms
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False"
        ShowActivated="False" Focusable="False" ResizeMode="NoResize" Width="470" Height="320" FontFamily="Segoe UI">
  <Grid x:Name="Scene" RenderTransformOrigin="0.8,1">
    <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Echelle" ScaleX="1" ScaleY="1"/><TranslateTransform x:Name="Monte" Y="0"/></TransformGroup></Grid.RenderTransform>
    <Border x:Name="Bulle" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="0,24,0,0" Width="200" Background="White" CornerRadius="18" Padding="14,10" Opacity="0">
      <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="4" Opacity="0.35"/></Border.Effect>
      <StackPanel>
        <TextBlock x:Name="LeTitre" FontSize="19" FontWeight="Bold" Foreground="#1D2233" TextWrapping="Wrap"/>
        <TextBlock x:Name="LeTexte" FontSize="15" Foreground="#1D2233" TextWrapping="Wrap"/>
      </StackPanel>
    </Border>
    <Viewbox Width="300" Height="300" HorizontalAlignment="Right" VerticalAlignment="Bottom">
      <Canvas Width="240" Height="260">
        <Canvas x:Name="Fumees">
          <Ellipse x:Name="G1" Width="32" Height="32" Canvas.Left="28" Canvas.Top="104" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
          <Ellipse x:Name="G2" Width="26" Height="26" Canvas.Left="31" Canvas.Top="107" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
          <Ellipse x:Name="G3" Width="36" Height="36" Canvas.Left="26" Canvas.Top="102" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
          <Ellipse x:Name="D1" Width="32" Height="32" Canvas.Left="180" Canvas.Top="104" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
          <Ellipse x:Name="D2" Width="26" Height="26" Canvas.Left="183" Canvas.Top="107" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
          <Ellipse x:Name="D3" Width="36" Height="36" Canvas.Left="178" Canvas.Top="102" Fill="#F2F2F2" Opacity="0" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup></Ellipse.RenderTransform></Ellipse>
        </Canvas>
        <Canvas x:Name="Tete">
          <Canvas.RenderTransform><TransformGroup><RotateTransform x:Name="Penche" CenterX="120" CenterY="150"/><TranslateTransform x:Name="Secoue"/></TransformGroup></Canvas.RenderTransform>
          <Path Data="M70,250 Q70,200 120,196 Q170,200 170,250 Z" Fill="#2F6FD6"/>
          <Path Data="M100,200 L120,228 L140,200 Z" Fill="White"/>
          <Ellipse Canvas.Left="38" Canvas.Top="110" Width="28" Height="36"><Ellipse.Fill><SolidColorBrush x:Name="Peau1" Color="#FFD9B8"/></Ellipse.Fill></Ellipse>
          <Ellipse Canvas.Left="174" Canvas.Top="110" Width="28" Height="36"><Ellipse.Fill><SolidColorBrush x:Name="Peau2" Color="#FFD9B8"/></Ellipse.Fill></Ellipse>
          <Ellipse Canvas.Left="50" Canvas.Top="55" Width="140" Height="140"><Ellipse.Fill><SolidColorBrush x:Name="Peau3" Color="#FFD9B8"/></Ellipse.Fill></Ellipse>
          <Path Data="M50,110 Q46,50 96,42 L104,22 L116,40 L132,18 L138,42 L160,30 L156,52 Q194,66 190,110 Q170,80 120,78 Q72,80 50,110 Z" Fill="#1D1D2B"/>
          <Rectangle Canvas.Left="52" Canvas.Top="86" Width="136" Height="16" RadiusX="6" RadiusY="6" Fill="White"/>
          <Ellipse Canvas.Left="114" Canvas.Top="88" Width="12" Height="12" Fill="#E63946"/>
          <Path Data="M188,92 L214,80 L210,100 Z" Fill="White"/>
          <Path Data="M80,112 L108,124 M160,112 L132,124" Stroke="#1D1D2B" StrokeThickness="7" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          <Ellipse Canvas.Left="89" Canvas.Top="129" Width="14" Height="14" Fill="#1D1D2B"/>
          <Ellipse Canvas.Left="137" Canvas.Top="129" Width="14" Height="14" Fill="#1D1D2B"/>
          <Rectangle Canvas.Left="92" Canvas.Top="160" Width="56" Height="24" RadiusX="8" RadiusY="8" Fill="White" Stroke="#1D1D2B" StrokeThickness="4"/>
          <Path Data="M106,160 V184 M120,160 V184 M134,160 V184 M92,172 H148" Stroke="#1D1D2B" StrokeThickness="3"/>
          <Path x:Name="Eclair" Data="M182,54 L196,46 M188,66 L204,64 M178,42 L184,28" Stroke="#E63946" StrokeThickness="6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Opacity="0"/>
        </Canvas>
      </Canvas>
    </Viewbox>
  </Grid>
</Window>
"@

$f = [Windows.Markup.XamlReader]::Parse($xaml)
$f.FindName('LeTitre').Text = $Titre
$f.FindName('LeTexte').Text = $Texte
if (-not $Texte) { $f.FindName('LeTexte').Visibility = 'Collapsed' }
$zone = [System.Windows.SystemParameters]::WorkArea
$f.Left = $zone.Right - $f.Width - 16; $f.Top = $zone.Bottom - $f.Height - 8

# Clics au travers, jamais au premier plan du clavier, absent d'Alt+Tab.
$f.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $f).Handle
    $ex = [VisionAnim.Fenetre]::GetWindowLong($h, -20)
    [void][VisionAnim.Fenetre]::SetWindowLong($h, -20, ($ex -bor 0x20 -bor 0x80 -bor 0x08000000))
})

function Anim([string]$nom, [string]$prop, $de, $a, [double]$debut, [double]$duree, [int]$fois = 1, [bool]$retour = $false) {
    $d = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $de) { $d.From = $de }
    $d.To = $a; $d.BeginTime = [TimeSpan]::FromSeconds($debut); $d.Duration = [TimeSpan]::FromSeconds($duree)
    $d.AutoReverse = $retour
    if ($fois -gt 1) { $d.RepeatBehavior = New-Object System.Windows.Media.Animation.RepeatBehavior ([double]$fois) }
    [System.Windows.Media.Animation.Storyboard]::SetTargetName($d, $nom)
    [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($d, (New-Object System.Windows.PropertyPath $prop))
    return $d
}
$sb = New-Object System.Windows.Media.Animation.Storyboard
$facile = New-Object System.Windows.Media.Animation.BackEase; $facile.Amplitude = 0.5; $facile.EasingMode = 'EaseOut'
# Entrée : monte du bas et grossit avec un petit rebond.
foreach ($p in 'ScaleX', 'ScaleY') { $x = Anim 'Echelle' $p 0.6 1.0 0 0.6; $x.EasingFunction = $facile; $sb.Children.Add($x) }
$x = Anim 'Monte' 'Y' 320 0 0 0.6; $x.EasingFunction = $facile; $sb.Children.Add($x)
# Le visage rougit, la bulle apparaît, la tête tremble, les éclairs clignotent.
foreach ($b in 'Peau1', 'Peau2', 'Peau3') {
    $c = New-Object System.Windows.Media.Animation.ColorAnimation
    $c.To = [Windows.Media.ColorConverter]::ConvertFromString('#FF6B5A'); $c.BeginTime = [TimeSpan]::FromSeconds(0.3); $c.Duration = [TimeSpan]::FromSeconds(0.9)
    [System.Windows.Media.Animation.Storyboard]::SetTargetName($c, $b)
    [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($c, (New-Object System.Windows.PropertyPath 'Color'))
    $sb.Children.Add($c)
}
$sb.Children.Add((Anim 'Bulle' 'Opacity' 0 1 0.45 0.3))
$sb.Children.Add((Anim 'Secoue' 'X' -3 3 0.7 0.09 20 $true))
$sb.Children.Add((Anim 'Penche' 'Angle' -2 2 0.7 0.09 20 $true))
$sb.Children.Add((Anim 'Eclair' 'Opacity' 0 1 0.8 0.25 6 $true))
# La fumée : trois bouffées par oreille, qui montent en grossissant puis s'effacent, en boucle.
$i = 0
foreach ($nom in 'G1', 'G2', 'G3', 'D1', 'D2', 'D3') {
    $retard = 0.9 + 0.35 * ($i % 3); $sens = $(if ($nom.StartsWith('G')) { -46 } else { 46 }); $i++
    $sb.Children.Add((Anim $nom '(UIElement.RenderTransform).(TransformGroup.Children)[1].(TranslateTransform.X)' 0 $sens $retard 1.1 3))
    $sb.Children.Add((Anim $nom '(UIElement.RenderTransform).(TransformGroup.Children)[1].(TranslateTransform.Y)' 0 -70 $retard 1.1 3))
    $sb.Children.Add((Anim $nom '(UIElement.RenderTransform).(TransformGroup.Children)[0].(ScaleTransform.ScaleX)' 0.3 1.5 $retard 1.1 3))
    $sb.Children.Add((Anim $nom '(UIElement.RenderTransform).(TransformGroup.Children)[0].(ScaleTransform.ScaleY)' 0.3 1.5 $retard 1.1 3))
    $sb.Children.Add((Anim $nom 'Opacity' 0.95 0 $retard 1.1 3))
}
# Sortie : s'efface et redescend.
$sb.Children.Add((Anim 'Scene' 'Opacity' 1 0 ($DureeS - 0.6) 0.6))
$sb.Children.Add((Anim 'Monte' 'Y' 0 30 ($DureeS - 0.6) 0.6))

$f.Add_Loaded({
    $sb.Begin($f)
    if ($Son -and $Volume -gt 0) {
        try { $script:Lecteur = New-Object System.Media.SoundPlayer (Son-Bruit $Volume); $script:Lecteur.Play() } catch { }
    }
    $script:Fin = New-Object System.Windows.Threading.DispatcherTimer
    $script:Fin.Interval = [TimeSpan]::FromSeconds($DureeS)
    $script:Fin.Add_Tick({ $script:Fin.Stop(); $f.Close() })
    $script:Fin.Start()
})
# Show (et non ShowDialog) : la fenêtre ne prend jamais le premier plan.
$f.Add_Closed({ [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
$f.Show()
[System.Windows.Threading.Dispatcher]::Run()
'@

# 1.127.0 : le tour de la pièce, commun à l'écran de blocage et à la fenêtre Vision (posé à la place de « @@TOUR@@ »). Rien
# n'est calculé en 3D : une image par angle, et par-dessus un calque pour chaque appareil allumé.
$script:TourSource = @'
$script:Tour = $null; $script:TourV = ''; $script:TourCache = @{}
function TourLire($vue) {
    $v = [string](Prop $vue 'version' '')
    if ($v -ne $script:TourV) {
        $script:TourV = $v; $script:Tour = $null; $script:TourCache = @{}
        if ([bool](Prop $vue 'tour' $false)) {
            try { $script:Tour = [IO.File]::ReadAllText((Join-Path $script:Dossier 'vue-tour.json')) | ConvertFrom-Json } catch { }
        }
    }
    return $script:Tour
}
function TourBoucle([int]$i, [int]$n) { if ($n -le 0) { return 0 }; return ((($i % $n) + $n) % $n) }
function TourImage([string]$fichier) {
    # Lue au besoin ; au-delà de 48 images gardées, on repart de zéro pour ne pas remplir la mémoire.
    if ($script:TourCache.ContainsKey($fichier)) { return $script:TourCache[$fichier] }
    try {
        $o = [Convert]::FromBase64String([IO.File]::ReadAllText((Join-Path $script:Dossier $fichier)).Trim())
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object System.IO.MemoryStream(, $o); $bi.EndInit(); $bi.Freeze()
    } catch { return $null }
    if ($script:TourCache.Count -ge 48) { $script:TourCache = @{} }
    $script:TourCache[$fichier] = $bi
    return $bi
}
function TourSource([int]$i, $allumes, $image) {
    # L'image de l'angle i, avec les calques des appareils allumés. Une vue simple reste telle quelle.
    if ($null -eq $script:Tour) { return $image }
    $g = New-Object System.Windows.Media.DrawingGroup
    $l = [double]$script:Tour.taille[0]; $h = [double]$script:Tour.taille[1]
    $g.Children.Add([System.Windows.Media.ImageDrawing]::new($image, [System.Windows.Rect]::new(0, 0, $l, $h)))
    foreach ($nom in @($allumes)) {
        $coins = Prop $script:Tour.calques ([string]$nom) $null
        if ($null -eq $coins -or $null -eq $coins[$i]) { continue }
        $c = TourImage ('vue-{0}-{1:00}.txt' -f $nom, $i)
        if ($null -ne $c) { $g.Children.Add([System.Windows.Media.ImageDrawing]::new($c, [System.Windows.Rect]::new([double]$coins[$i][0], [double]$coins[$i][1], $c.PixelWidth, $c.PixelHeight))) }
    }
    $d = New-Object System.Windows.Media.DrawingImage($g); $d.Freeze()
    return $d
}
'@

# 1.96.0 : l'écran de blocage de Vision (Set-EcranVerrou), sous Windows PowerShell 5.1 en STA (WPF).
$script:VerrouSource = @'
param([string]$Dossier)
# 1.96.0 : l'écran de blocage de Vision, à la place de l'écran de connexion de Windows. Lancé par l'agent (SYSTEM)
# dans la session de l'utilisateur, protégé contre l'arrêt depuis le gestionnaire des tâches, relancé s'il disparaît.
# Il couvre chaque écran, reste au-dessus des fenêtres, coupe le son, et laisse demander du temps ou ouvrir avec le
# code de gestion (vérifié par Home Assistant, jamais ici). Il lit verrou.json, que seul l'agent peut écrire, et ne
# s'arrête que lorsque ce fichier dit « actif = faux » (l'agent l'arrête de force sinon).

$verrou = New-Object Threading.Mutex($false, 'Local\VisionVerrou')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
# 1.130.0 : le code natif déjà compilé par l'agent, s'il l'a déposé (sinon compilé ici, comme avant : plus d'une seconde).
$natif = ''
# @@NATIF@@
if ($natif) { try { Add-Type -Path $natif -ErrorAction Stop } catch { } }
if (-not ('VisionVerrou.Natif' -as [type])) {
Add-Type -Namespace VisionVerrou -Name Natif -MemberDefinition @"
[DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr h, IntPtr apres, int x, int y, int cx, int cy, uint f);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
"@
}
# 1.100.0 : la conscience DPI est fixée avant toute mesure. Avant, les écrans étaient lus (Screen.AllScreens, gardés
# en cache) avant que WPF ne rende le processus « DPI aware » : avec une mise à l'échelle de 125 % ou 150 %, les
# fenêtres étaient posées avec des mesures fausses et un écran sur deux restait libre.
try { [void][VisionVerrou.Natif]::SetProcessDPIAware() } catch { }
if (-not ('VisionVerrouEcrans.Ecrans' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace VisionVerrouEcrans {
    public static class Ecrans {
        [StructLayout(LayoutKind.Sequential)] struct RECT { public int G, H, D, B; }
        [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
        delegate bool Rappel(IntPtr moniteur, IntPtr dc, IntPtr rect, IntPtr donnee);
        [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr zone, Rappel rappel, IntPtr donnee);
        [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr moniteur, ref MONITORINFO info);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
        /// Chaque écran branché, lu à l'instant (jamais de cache) : { x, y, largeur, hauteur, principal (1/0) }.
        /// L'écran principal d'abord, puis de gauche à droite et de haut en bas.
        public static int[][] Liste() {
            List<int[]> l = new List<int[]>();
            Rappel r = delegate (IntPtr m, IntPtr dc, IntPtr rect, IntPtr d) {
                MONITORINFO i = new MONITORINFO();
                i.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                if (GetMonitorInfo(m, ref i))
                    l.Add(new int[] { i.rcMonitor.G, i.rcMonitor.H, i.rcMonitor.D - i.rcMonitor.G, i.rcMonitor.B - i.rcMonitor.H, (i.dwFlags & 1) != 0 ? 1 : 0 });
                return true;
            };
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, r, IntPtr.Zero);
            GC.KeepAlive(r);
            l.Sort(delegate (int[] a, int[] b) {
                if (a[4] != b[4]) return b[4].CompareTo(a[4]);
                if (a[0] != b[0]) return a[0].CompareTo(b[0]);
                return a[1].CompareTo(b[1]);
            });
            return l.ToArray();
        }
        /// Vrai si la fenêtre couvre tout le rectangle (sinon on la remet en place).
        public static bool Couvre(IntPtr h, int x, int y, int l, int ht) {
            RECT r;
            if (!GetWindowRect(h, out r)) return false;
            return r.G <= x && r.H <= y && r.D >= x + l && r.B >= y + ht;
        }
    }
}
"@
}
if (-not ('VisionVerrouSon.Volume' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace VisionVerrouSon {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator { }
    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator {
        int EnumAudioEndpoints();
        [PreserveSig] int GetDefaultAudioEndpoint(int flux, int role, out IMMDevice appareil);
    }
    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice {
        [PreserveSig] int Activate(ref Guid iid, int contexte, IntPtr parametres, [MarshalAs(UnmanagedType.IUnknown)] out object interfaceObtenue);
    }
    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume {
        int R0(); int R1(); int R2(); int R3(); int R4(); int R5(); int R6(); int R7(); int R8(); int R9(); int R10();
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool muet, ref Guid contexte);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool muet);
    }
    public static class Volume {
        static IAudioEndpointVolume Sortie() {
            IMMDeviceEnumerator e = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice d;
            if (e.GetDefaultAudioEndpoint(0, 1, out d) != 0 || d == null) return null;
            Guid iid = typeof(IAudioEndpointVolume).GUID;
            object o;
            if (d.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) return null;
            return (IAudioEndpointVolume)o;
        }
        // 1 : muet, 0 : son ouvert, -1 : aucune sortie ou erreur.
        public static int Muet() {
            try { IAudioEndpointVolume v = Sortie(); if (v == null) return -1; bool m; if (v.GetMute(out m) != 0) return -1; return m ? 1 : 0; }
            catch { return -1; }
        }
        public static bool Couper(bool muet) {
            try { IAudioEndpointVolume v = Sortie(); if (v == null) return false; Guid g = Guid.Empty; return v.SetMute(muet, ref g) == 0; }
            catch { return false; }
        }
    }
}
"@
}

# 1.119.0 : les applis ouvertes de la session, pour les fermer pendant un blocage.
if (-not ('VisionVerrouApplis.Fenetres' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
namespace VisionVerrouApplis {
    public class Fenetre { public IntPtr H; public int Pid; public string Classe; }
    public static class Fenetres {
        delegate bool Rappel(IntPtr h, IntPtr p);
        [DllImport("user32.dll")] static extern bool EnumWindows(Rappel r, IntPtr p);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int n);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint n);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
        [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int t);
        /// Les fenêtres que montrerait Alt+Tab, réduites et autres bureaux compris.
        public static Fenetre[] Liste() {
            List<Fenetre> l = new List<Fenetre>();
            Rappel r = delegate (IntPtr h, IntPtr p) {
                if (!IsWindowVisible(h) || GetWindowTextLength(h) == 0) return true;
                int style = GetWindowLong(h, -20);
                // WS_EX_APPWINDOW ; sinon ni fenêtre fille, ni TOOLWINDOW, ni NOACTIVATE (surimpressions).
                if ((style & 0x40000) == 0 && (GetWindow(h, 4) != IntPtr.Zero || (style & 0x08000080) != 0)) return true;
                StringBuilder c = new StringBuilder(128); GetClassName(h, c, 128);
                string classe = c.ToString();
                // Une appli du Store endormie garde une fenêtre masquée par Windows.
                int masquee = 0;
                if (classe == "ApplicationFrameWindow" || classe == "Windows.UI.Core.CoreWindow") DwmGetWindowAttribute(h, 14, out masquee, 4);
                if (masquee != 0) return true;
                Fenetre f = new Fenetre(); f.H = h; f.Classe = classe; GetWindowThreadProcessId(h, out f.Pid);
                l.Add(f);
                return true;
            };
            EnumWindows(r, IntPtr.Zero);
            GC.KeepAlive(r);
            return l.ToArray();
        }
        public static void Fermer(IntPtr h) { PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); }
    }
}
"@
}

# Les thèmes de Vision, glissés ici par l'agent (la même table que la fenêtre Vision).
# @@THEMES@@
if (-not (Get-Variable -Scope Script -Name Themes -ErrorAction SilentlyContinue)) {
    $script:Themes = [ordered]@{ 'Vision' = @{ Fond = '#FF120609'; Carte = '#FF27111A'; Haute = '#FF361724'; Ligne = '#FF4C2231'; Or = '#FFF2C14E'; OrSombre = '#FF1E1605'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFFBF3EE'; Texte2 = '#FFCDA8A6'; Texte3 = '#FF8C666C'; Horloge = 'defaut' } }
}

$script:Etat = $null
$script:EtatDate = [datetime]::MinValue
$script:EtatChemin = Join-Path $Dossier 'verrou.json'
$script:VivantChemin = Join-Path $Dossier 'verrou-vivant.txt'
$script:SonChemin = Join-Path $Dossier 'verrou-son.txt'
# Le thème est celui de Vision sur ce PC, choisi par chaque utilisateur (Réglages de la fenêtre Vision, ou ici).
$script:ThemeChemin = Join-Path $env:APPDATA 'Vision\veille.json'
$script:Sortie = $false
$script:Fenetres = @()
$script:Principale = $null
$script:EnvoiA = [datetime]::MinValue
$script:CodeA = [datetime]::MinValue
$script:ChoixTemps = 30
$script:ChoixOuvrir = 30
$script:Tours = 0
$script:DebutEpoch = [DateTimeOffset]::Now.ToUnixTimeSeconds()
$script:WHeure = $null
$script:WDate = $null
# Peu de ressources (deux cœurs, ou rendu sans accélération) : moins de particules, ni halos ni reflets.
# 1.118.0 (retour d'essai, deux PC saccadés) : le décor couvre l'écran entier et tournait à la fréquence de l'écran. Mesuré
# sur un écran 5120 x 2880 : la moitié de la carte graphique pour lui seul. Il est plafonné à 15 images par seconde, dessiné
# à 1280 points de large puis agrandi (il est flou par nature), allégé au-delà de 8 millions de points, et arrêté sur
# les écrans secondaires.
$script:ImagesParSeconde = 15
$script:LargeurDecor = 1280.0
$script:Pixels = 0
try { foreach ($e in [VisionVerrouEcrans.Ecrans]::Liste()) { $script:Pixels = [math]::Max([int64]$script:Pixels, [int64]$e[2] * [int64]$e[3]) } } catch { }
$script:Leger = ([Environment]::ProcessorCount -le 2) -or (([System.Windows.Media.RenderCapability]::Tier -shr 16) -lt 2) -or ($script:Pixels -gt 8000000)
$script:Alea = New-Object System.Random

function Prop($o, [string]$n, $d = $null) {
    if ($null -ne $o -and $o.PSObject.Properties[$n] -and $null -ne $o.$n) { return $o.$n }
    return $d
}
function Txt([string]$cle, [hashtable]$champs = $null) {
    $t = [string](Prop (Prop $script:Etat 'textes' $null) $cle $cle)
    if ($champs) { foreach ($k in $champs.Keys) { $t = $t.Replace('{' + $k + '}', [string]$champs[$k]) } }
    return $t
}
function LireEtat {
    try {
        $f = Get-Item -LiteralPath $script:EtatChemin -ErrorAction Stop
        if ($f.LastWriteTimeUtc -eq $script:EtatDate -and $null -ne $script:Etat) { return $false }
        $script:Etat = Get-Content -LiteralPath $script:EtatChemin -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:EtatDate = $f.LastWriteTimeUtc
        return $true
    } catch { return $false }
}

# ------------------------------------------------------------------ Couleurs et thème
function Coul([string]$argb, [int]$alpha = -1) {
    $c = [System.Windows.Media.ColorConverter]::ConvertFromString($argb)
    if ($alpha -ge 0) { $c.A = [byte]$alpha }
    return $c
}
function Pinceau([string]$argb, [int]$alpha = -1) {
    $b = New-Object System.Windows.Media.SolidColorBrush (Coul $argb $alpha)
    $b.Freeze()
    return $b
}
function ThemeVoulu {
    $nom = ''
    try { $nom = [string](Prop (Get-Content $script:ThemeChemin -Raw -Encoding UTF8 | ConvertFrom-Json) 'theme' '') } catch { }
    if (-not $nom -or -not $script:Themes.Contains($nom)) { $nom = 'Vision' }
    return $nom
}
function ThemeGarder([string]$nom) {
    # Seul le champ « theme » change : les autres réglages de Vision sur ce PC restent tels quels.
    try {
        $v = $null
        if (Test-Path $script:ThemeChemin) { $v = Get-Content $script:ThemeChemin -Raw -Encoding UTF8 | ConvertFrom-Json }
        if ($null -eq $v) { $v = New-Object psobject }
        if ($v.PSObject.Properties['theme']) { $v.theme = $nom } else { $v | Add-Member -NotePropertyName theme -NotePropertyValue $nom }
        $d = Split-Path $script:ThemeChemin -Parent
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        Set-Content -Path $script:ThemeChemin -Value ($v | ConvertTo-Json -Depth 8 -Compress) -Encoding UTF8
    } catch { }
}
function EffetDe([string]$nom) {
    $p = $script:Themes[$nom]
    if ($p.ContainsKey('Fx') -and $p.Fx) { return [string]$p.Fx }
    switch ($nom) {
        'Galaxie' { return 'etoiles' } 'Féerie' { return 'etoiles' } 'Royale' { return 'etoiles' }
        'Banquise' { return 'neige' } 'Sommet' { return 'neige' } 'Grimoire' { return 'braises' } 'Rétro 85' { return 'vitesse' }
        'Code' { return 'pluie' } 'Tactique' { return 'braises' } 'Circuit' { return 'vitesse' } 'Cockpit' { return 'vitesse' }
        'Briques' { return 'pixels' } 'Lagon' { return 'bulles' } 'Corsaire' { return 'bulles' } 'Large' { return 'bulles' }
        'Étincelle' { return 'confettis' } 'Prairie' { return 'lucioles' } 'Sous-bois' { return 'lucioles' }
    }
    return 'halos'
}
function AppliquerTheme([string]$nom) {
    $script:ThemeNom = $nom
    $p = $script:Themes[$nom]
    foreach ($f in $script:Fenetres) {
        Colorer $f
        $decor = $f.FindName('Decor')
        if ($decor -and $f.IsLoaded) { Effets $decor $p (EffetDe $nom) $f }
    }
}

# ------------------------------------------------------------------ Effets : halos, reflet, particules
# Tout est confié aux animations de WPF (fil de rendu) : rien n'est recalculé ici image par image.
function Anim($cible, [string]$prop, $de, $a, [double]$debut, [double]$duree, [bool]$retour = $false, [bool]$toujours = $true) {
    $d = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $de) { $d.From = [double]$de }
    $d.To = [double]$a; $d.BeginTime = [TimeSpan]::FromSeconds($debut); $d.Duration = [TimeSpan]::FromSeconds($duree)
    $d.AutoReverse = $retour
    if ($toujours) { $d.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever }
    [System.Windows.Media.Animation.Storyboard]::SetTarget($d, $cible)
    [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($d, (New-Object System.Windows.PropertyPath $prop))
    return $d
}
function Entre([double]$a, [double]$b) { return $a + $script:Alea.NextDouble() * ($b - $a) }
function Transfo($el) {
    $g = New-Object System.Windows.Media.TransformGroup
    $g.Children.Add((New-Object System.Windows.Media.ScaleTransform)); $g.Children.Add((New-Object System.Windows.Media.RotateTransform))
    $g.Children.Add((New-Object System.Windows.Media.TranslateTransform))
    $el.RenderTransform = $g; $el.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
}
$script:PX = '(UIElement.RenderTransform).(TransformGroup.Children)[2].(TranslateTransform.X)'
$script:PY = '(UIElement.RenderTransform).(TransformGroup.Children)[2].(TranslateTransform.Y)'
$script:PR = '(UIElement.RenderTransform).(TransformGroup.Children)[1].(RotateTransform.Angle)'
$script:PSX = '(UIElement.RenderTransform).(TransformGroup.Children)[0].(ScaleTransform.ScaleX)'
$script:PSY = '(UIElement.RenderTransform).(TransformGroup.Children)[0].(ScaleTransform.ScaleY)'
function Poser($canvas, $el, [double]$x, [double]$y) {
    [System.Windows.Controls.Canvas]::SetLeft($el, $x); [System.Windows.Controls.Canvas]::SetTop($el, $y)
    $canvas.Children.Add($el) | Out-Null
}
# ------------------------------------------------------------------ Scènes des thèmes jeux, sports et sciences (1.103.0)
# Une scène est dessinée dans un repère de 1280 x 720, mis à l'échelle pour couvrir l'écran (comme une image en fond).
# Les motifs vivent surtout au centre, entre le texte (à gauche) et les widgets (à droite). Tout bouge par les
# animations de WPF : rien n'est recalculé ici image par image.
function Geo([string]$d) { $g = [System.Windows.Media.Geometry]::Parse($d); $g.Freeze(); return $g }
function Trace($c, [string]$d, [string]$coul, [int]$alpha, [double]$ep = 3, [string]$tirets = '') {
    $p = New-Object System.Windows.Shapes.Path
    $p.Data = Geo $d; $p.Stroke = Pinceau $coul $alpha; $p.StrokeThickness = $ep
    $p.StrokeStartLineCap = 'Round'; $p.StrokeEndLineCap = 'Round'; $p.StrokeLineJoin = 'Round'
    if ($tirets) { $p.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse($tirets) }
    [void]$c.Children.Add($p)
    return $p
}
function Aplat($c, [string]$d, $pinceau) {
    $p = New-Object System.Windows.Shapes.Path
    $p.Data = Geo $d; $p.Fill = $pinceau
    [void]$c.Children.Add($p)
    return $p
}
function Rond($c, [double]$x, [double]$y, [double]$r, $plein, $bord = $null, [double]$ep = 0) {
    $e = New-Object System.Windows.Shapes.Ellipse
    $e.Width = 2 * $r; $e.Height = 2 * $r
    if ($null -ne $plein) { $e.Fill = $plein }
    if ($null -ne $bord) { $e.Stroke = $bord; $e.StrokeThickness = $ep }
    Transfo $e; Poser $c $e ($x - $r) ($y - $r)
    return $e
}
function Lueur([string]$coul, [int]$alpha) {
    $b = New-Object System.Windows.Media.RadialGradientBrush
    $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $coul $alpha), 0)))
    $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $coul 0), 1)))
    $b.Freeze()
    return $b
}
function Degrade([string]$coul, [int]$haut, [int]$bas) {
    $b = New-Object System.Windows.Media.LinearGradientBrush
    $b.StartPoint = New-Object System.Windows.Point(0.5, 0); $b.EndPoint = New-Object System.Windows.Point(0.5, 1)
    $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $coul $haut), 0)))
    $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $coul $bas), 1)))
    $b.Freeze()
    return $b
}
# Un calque : un Canvas qui tourne, glisse ou grandit d'un bloc. (ox, oy) : son point fixe, en fraction de sa taille.
function Calque($c, [double]$x, [double]$y, [double]$l, [double]$h, [double]$ox = 0.5, [double]$oy = 0.5) {
    $k = New-Object System.Windows.Controls.Canvas
    $k.Width = $l; $k.Height = $h
    Transfo $k; $k.RenderTransformOrigin = New-Object System.Windows.Point($ox, $oy)
    Poser $c $k $x $y
    return $k
}
function Texte($c, [string]$t, [double]$x, [double]$y, [double]$taille, $pinceau) {
    $b = New-Object System.Windows.Controls.TextBlock
    $b.Text = $t; $b.FontSize = $taille; $b.Foreground = $pinceau; $b.FontStyle = 'Italic'; $b.FontWeight = 'SemiBold'
    Transfo $b; Poser $c $b $x $y
    return $b
}
# Un élément posé en (0, 0) et centré sur son milieu suit un chemin (son centre reste sur la ligne).
function SurChemin($sb, $el, [string]$d, [double]$duree, [double]$debut = 0, [double]$cycle = 0) {
    $g = [System.Windows.Media.PathGeometry]::CreateFromGeometry((Geo $d)); $g.Freeze()
    $groupe = New-Object System.Windows.Media.Animation.ParallelTimeline
    $groupe.BeginTime = [TimeSpan]::FromSeconds($debut)
    $groupe.Duration = [TimeSpan]::FromSeconds([math]::Max($duree, $cycle))
    $groupe.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    foreach ($axe in 'X', 'Y') {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingPath
        $a.PathGeometry = $g; $a.Source = $axe; $a.Duration = [TimeSpan]::FromSeconds($duree)
        [System.Windows.Media.Animation.Storyboard]::SetTarget($a, $el)
        [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($a, (New-Object System.Windows.PropertyPath $(if ($axe -eq 'X') { $script:PX } else { $script:PY })))
        $groupe.Children.Add($a)
    }
    $sb.Children.Add($groupe)
}
# Un trait qui se dessine (pointillé d'un seul tiret, décalé), puis reste affiché jusqu'à la fin du cycle.
function SeDessine($sb, $p, [double]$longueur, [double]$duree, [double]$cycle) {
    $u = $longueur / $p.StrokeThickness
    $p.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse(('{0} {0}' -f [math]::Ceiling($u)).Replace(',', '.'))
    $p.StrokeDashOffset = $u
    $g = New-Object System.Windows.Media.Animation.ParallelTimeline
    $g.Duration = [TimeSpan]::FromSeconds($cycle); $g.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $g.Children.Add((Anim $p 'StrokeDashOffset' $u 0 0 $duree $false $false))
    $sb.Children.Add($g)
}
function Doux($a) { $e = New-Object System.Windows.Media.Animation.SineEase; $e.EasingMode = 'EaseInOut'; $a.EasingFunction = $e; return $a }
# Des immeubles, du plus bas au plus haut, répétés deux fois pour défiler sans couture (graine fixe : même ville).
function Ville([double]$base, [double]$hmax, [int]$graine) {
    $r = New-Object System.Random $graine
    $d = 'M0 720 L0 ' + $base
    $x = 0
    $immeubles = @()
    while ($x -lt 1280) { $l = $r.Next(40, 92); $h = $r.Next(40, [int]$hmax); $immeubles += , @($x, $l, $h); $x += $l }
    foreach ($rep in 0, 1) {
        foreach ($i in $immeubles) {
            $x0 = $i[0] + $rep * $x
            $d += (' L{0} {1} L{2} {1}' -f $x0, ($base - $i[2]), ($x0 + $i[1]))
        }
    }
    $d += (' L{0} {1} L{0} 720 Z' -f (2 * $x), $base)
    return @($d, $x, $immeubles)
}

function Scene($canvas, $p, [string]$nom, $fenetre, $sb) {
    $L = [double]$fenetre.ActualWidth; $H = [double]$fenetre.ActualHeight
    if ($L -lt 100 -or $H -lt 100) { $L = [double][System.Windows.SystemParameters]::PrimaryScreenWidth; $H = [double][System.Windows.SystemParameters]::PrimaryScreenHeight }
    $k = [math]::Max($L / 1280, $H / 720)
    $s = New-Object System.Windows.Controls.Canvas
    $s.Width = 1280; $s.Height = 720
    $s.RenderTransform = New-Object System.Windows.Media.ScaleTransform($k, $k)
    Poser $canvas $s (($L - 1280 * $k) / 2) (($H - 720 * $k) / 2)
    $or = [string]$p.Or; $tx = [string]$p.Texte; $fond = [string]$p.Fond; $haute = [string]$p.Haute
    $vif = -not $script:Leger
    switch ($nom) {
        'jungle' {
            [void](Rond $s 1000 140 520 (Lueur $or 0x1A))
            $xs = @(90, 210, 330, 950, 1080, 1200)
            for ($v = 0; $v -lt 6; $v++) {
                $long = 300 + ($v * 97) % 260
                $g = Calque $s ($xs[$v] - 60) -10 120 ($long + 20) 0.5 0
                [void](Trace $g ('M60 0 C90 {0} 30 {1} 70 {2}' -f [int]($long * 0.35), [int]($long * 0.7), $long) $or 0x52 3)
                for ($f = 1; $f -lt 5; $f++) {
                    $y = $long * $f / 5; $sens = $(if ($f % 2) { 1 } else { -1 })
                    $feuille = New-Object System.Windows.Shapes.Ellipse
                    $feuille.Width = 36; $feuille.Height = 14; $feuille.Fill = Pinceau $or 0x48
                    $feuille.RenderTransform = New-Object System.Windows.Media.RotateTransform((40 * $sens), 0, 7)
                    Poser $g $feuille (60 + 6 * $sens) ($y - 7)
                }
                $sb.Children.Add((Doux (Anim $g $script:PR (-3 - $v % 2) (3 + $v % 3) ($v * 0.4) (3 + $v * 0.3) $true)))
            }
            if ($vif) {
                for ($i = 0; $i -lt 9; $i++) {
                    $f = New-Object System.Windows.Shapes.Ellipse
                    $f.Width = 24; $f.Height = 10; $f.Fill = Pinceau $or 0x5A; Transfo $f
                    Poser $s $f (($i * 151) % 1280) -30
                    $du = 12 + ($i % 4) * 2
                    $sb.Children.Add((Anim $f $script:PY 0 790 ($i * 1.6) $du))
                    $sb.Children.Add((Anim $f $script:PR 0 360 0 (2.5 + $i % 3)))
                    $sb.Children.Add((Doux (Anim $f $script:PX -40 40 0 (2 + $i % 2) $true)))
                }
            }
            [void](Trace $s 'M0 712 H1280' $or 0x33 2)
            $t = Calque $s -36 640 72 72
            [void](Rond $t 36 36 33 $null (Pinceau $or 0x8C) 4)
            [void](Trace $t 'M3 36 H69 M36 3 V69' $or 0x66 3)
            $sb.Children.Add((Anim $t $script:PX -160 1440 0 14))
            $sb.Children.Add((Anim $t $script:PR 0 2620 0 14))
        }
        'cavale' {
            [void](Aplat $s 'M0 0 H1280 V720 H0 Z' (Degrade $or 0 0x29))
            $soleil = Calque $s 550 200 260 260
            $soleil.Clip = New-Object System.Windows.Media.EllipseGeometry((New-Object System.Windows.Point(130, 130)), 130, 130)
            $disque = New-Object System.Windows.Shapes.Rectangle
            $disque.Width = 260; $disque.Height = 260; $disque.Fill = Degrade $or 0xE6 0x40
            Poser $soleil $disque 0 0
            $bandes = Calque $soleil 0 0 260 300
            for ($i = 0; $i -lt 8; $i++) {
                $b = New-Object System.Windows.Shapes.Rectangle
                $b.Width = 260; $b.Height = 3 + $i * 1.6; $b.Fill = Pinceau $fond
                Poser $bandes $b 0 (130 + $i * 34 - 34)
            }
            $sb.Children.Add((Anim $bandes $script:PY -34 0 0 2.2))
            $arriere = Ville 560 150 7
            $avant = Ville 600 220 3
            $c1 = Calque $s 0 0 ($arriere[1] * 2) 720
            [void](Aplat $c1 $arriere[0] (Pinceau $haute))
            $c2 = Calque $s 0 0 ($avant[1] * 2) 720
            [void](Aplat $c2 $avant[0] (Pinceau $fond))
            if ($vif) {
                $n = 0
                foreach ($rep in 0, 1) {
                    foreach ($i in $avant[2]) {
                        $n++
                        if ($n % 3) { continue }
                        $fenetreLumiere = New-Object System.Windows.Shapes.Rectangle
                        $fenetreLumiere.Width = 6; $fenetreLumiere.Height = 8; $fenetreLumiere.Fill = Pinceau $or 0x99
                        Poser $c2 $fenetreLumiere ($i[0] + $rep * $avant[1] + 12) (600 - $i[2] + 16)
                        $sb.Children.Add((Anim $fenetreLumiere 'Opacity' 1 0.1 ($n % 7) (1.2 + ($n % 5) * 0.7) $true))
                    }
                }
            }
            $sb.Children.Add((Anim $c1 $script:PX 0 (-$arriere[1]) 0 60))
            $sb.Children.Add((Anim $c2 $script:PX 0 (-$avant[1]) 0 34))
            $route = Trace $s 'M0 690 H1280' $or 0x99 3 '13 17'
            $sb.Children.Add((Anim $route 'StrokeDashOffset' 0 -30 0 0.6))
        }
        'parcours' {
            [void](Rond $s 640 780 620 (Lueur $or 0x3A))
            $Y = @(470, 400, 520, 430, 500)
            $c = Calque $s 0 0 3000 720
            for ($i = 0; $i -lt 10; $i++) {
                $x = $i * 300 + 560; $y = $Y[$i % 5]
                [void](Aplat $c ('M{0} {1} h170 v22 h-170 Z' -f $x, $y) (Pinceau $or 0x38))
                [void](Aplat $c ('M{0} {1} h170 v4 h-170 Z' -f $x, $y) (Pinceau $or 0x80))
            }
            $sb.Children.Add((Anim $c $script:PX 0 -1500 0 9.375))
            $cube = Calque $s 655 0 30 30
            $carre = New-Object System.Windows.Shapes.Rectangle
            $carre.Width = 30; $carre.Height = 30; $carre.Fill = Pinceau $or 0xF2
            Poser $cube $carre 0 0
            $saut = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
            $saut.Duration = [TimeSpan]::FromSeconds(9.375); $saut.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
            for ($j = 0; $j -le 5; $j++) {
                $t0 = $j * 1.875
                $bas = New-Object System.Windows.Media.Animation.EasingDoubleKeyFrame(($Y[$j % 5] - 30), [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($t0)))
                $e1 = New-Object System.Windows.Media.Animation.QuadraticEase; $e1.EasingMode = 'EaseIn'; $bas.EasingFunction = $e1
                $saut.KeyFrames.Add($bas)
                if ($j -lt 5) {
                    $haut = New-Object System.Windows.Media.Animation.EasingDoubleKeyFrame(([math]::Min($Y[$j % 5], $Y[($j + 1) % 5]) - 180), [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($t0 + 0.94)))
                    $e2 = New-Object System.Windows.Media.Animation.QuadraticEase; $e2.EasingMode = 'EaseOut'; $haut.EasingFunction = $e2
                    $saut.KeyFrames.Add($haut)
                }
            }
            [System.Windows.Media.Animation.Storyboard]::SetTarget($saut, $cube)
            [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($saut, (New-Object System.Windows.PropertyPath $script:PY))
            $sb.Children.Add($saut)
            $sb.Children.Add((Anim $cube $script:PR 0 450 0 9.375))
            if ($vif) {
                for ($i = 0; $i -lt 16; $i++) {
                    $e = New-Object System.Windows.Shapes.Rectangle
                    $e.Width = 4; $e.Height = 4; $e.Fill = Pinceau $or 0x99; Transfo $e
                    Poser $s $e (($i * 83) % 1280) 720
                    $sb.Children.Add((Anim $e $script:PY 0 -230 ($i * 0.25) 4))
                    $sb.Children.Add((Anim $e 'Opacity' 1 0 ($i * 0.25) 4))
                }
            }
        }
        'protocole' {
            $grille = ''
            for ($x = 64; $x -lt 1280; $x += 64) { $grille += " M$x 0 V720" }
            for ($y = 64; $y -lt 720; $y += 64) { $grille += " M0 $y H1280" }
            [void](Trace $s $grille $or 0x14 1)
            $scan = Calque $s 0 -90 1280 82
            [void](Aplat $scan 'M0 0 H1280 V80 H0 Z' (Degrade $or 0 0x38))
            [void](Trace $scan 'M0 80 H1280' $or 0x99 2)
            $sb.Children.Add((Anim $scan $script:PY 0 900 0 5.6))
            $cx = 680; $cy = 330
            $arcs = Calque $s ($cx - 160) ($cy - 160) 320 320
            [void](Trace $arcs 'M300 160 A140 140 0 0 1 216 289 M160 300 A140 140 0 0 1 31 216 M20 160 A140 140 0 0 1 104 31 M160 20 A140 140 0 0 1 289 104' $or 0x73 3)
            $sb.Children.Add((Anim $arcs $script:PR 0 360 0 15))
            $pointilles = Calque $s ($cx - 110) ($cy - 110) 220 220
            [void](Trace $pointilles 'M110 0 A110 110 0 1 1 109.9 0 Z' $or 0x4D 2 '3 5')
            $sb.Children.Add((Anim $pointilles $script:PR 360 0 0 6))
            [void](Trace $s ('M{0} {1} h28 M{2} {1} h28 M{3} {4} v28 M{3} {5} v28' -f ($cx - 40), $cy, ($cx + 12), $cx, ($cy - 40), ($cy + 12)) $or 0xB3 2)
            [void](Rond $s $cx $cy 3 (Pinceau $or 0xE6))
            [void](Trace $s 'M120 40 H40 V120 M1160 40 H1240 V120 M120 680 H40 V600 M1160 680 H1240 V600' $or 0x80 3)
            $losange = Calque $s ($cx - 14) ($cy - 224) 28 28
            [void](Aplat $losange 'M14 0 L28 14 L14 28 L0 14 Z' (Pinceau $or 0x99))
            $sb.Children.Add((Anim $losange 'Opacity' 1 0.25 0 1.1 $true))
        }
        'tribune' {
            foreach ($cote in @(@(120, 1), @(1160, -1))) {
                $f = Calque $s ($cote[0] - 200) -40 400 900 0.5 0
                [void](Aplat $f 'M190 0 L30 900 L370 900 L210 0 Z' (Degrade $tx 0x29 0))
                $f.RenderTransform.Children[1].Angle = 26 * $cote[1]
                $sb.Children.Add((Doux (Anim $f $script:PR (20 * $cote[1]) (33 * $cote[1]) 0 (6 + ($cote[1] + 1)) $true)))
            }
            [void](Trace $s 'M70 50 H1210 V670 H70 Z M640 50 V670 M70 210 H250 V510 H70 M1210 210 H1030 V510 H1210 M70 300 H130 V420 H70 M1210 300 H1150 V420 H1210 M640 250 A110 110 0 1 1 639.9 250 Z' $or 0x4D 2.5)
            $J = @(@(300, 200), @(480, 520), @(700, 260), @(880, 480), @(1060, 330), @(560, 380))
            $i = 0
            foreach ($j in $J) {
                $e = Rond $s $j[0] $j[1] 9 (Pinceau $or 0x66)
                $sb.Children.Add((Doux (Anim $e $script:PX -6 6 0 (1.6 + $i * 0.2) $true)))
                $sb.Children.Add((Doux (Anim $e $script:PY -4 4 0 (2.1 + $i * 0.15) $true)))
                $i++
            }
            $chemin = 'M' + (($J + , $J[0] | ForEach-Object { '{0} {1}' -f $_[0], $_[1] }) -join ' L')
            $halo = Rond $s 0 0 40 (Lueur $tx 0x59)
            $balle = Rond $s 0 0 7 (Pinceau $tx)
            SurChemin $sb $halo $chemin 9.6
            SurChemin $sb $balle $chemin 9.6
        }
        'fairway' {
            foreach ($n in 0, 1, 2) {
                $d = 'M0 720'
                $onde = 1280 / (2 + $n)
                for ($x = 0; $x -le 2560; $x += 20) { $d += (' L{0} {1}' -f $x, [int](560 + $n * 50 + 30 * [math]::Sin(2 * [math]::PI * $x / $onde + $n))) }
                $d += ' L2560 720 Z'
                $c = Calque $s 0 0 2560 720
                [void](Aplat $c $d (Pinceau $or (0x12 + $n * 0x0F)))
                $sb.Children.Add((Anim $c $script:PX 0 -1280 0 (90 - $n * 25)))
            }
            $fx = 720; $fy = 610
            [void](Trace $s ('M{0} {1} V300' -f $fx, $fy) $or 0xCC 4)
            $drapeau = Calque $s $fx 300 100 60 0 0.5
            [void](Aplat $drapeau 'M0 0 L100 32 L0 60 Z' (Pinceau $or 0xBF))
            $sb.Children.Add((Doux (Anim $drapeau $script:PSY 1 0.78 0 0.9 $true)))
            $sb.Children.Add((Doux (Anim $drapeau $script:PR -4 5 0 1.3 $true)))
            [void](Aplat $s ('M{0} {1} A34 9 0 1 0 {2} {1} A34 9 0 1 0 {0} {1} Z' -f ($fx - 34), ($fy + 4), ($fx + 34)) (Pinceau $or 0x80))
            $courbe = 'M400 610 Q550 -150 700 600'
            [void](Trace $s $courbe $or 0x4D 2.5 '4 5')
            $ombre = Rond $s 0 0 12 (Lueur $tx 0x66)
            $balle = Rond $s 0 0 9 (Pinceau '#FFFFFFFF') (Pinceau $or 0x80) 1.5
            SurChemin $sb $ombre $courbe 3.6 0 4.5
            SurChemin $sb $balle $courbe 3.6 0 4.5
        }
        'parquet' {
            $lames = ''
            for ($y = 0; $y -lt 720; $y += 36) { $lames += " M0 $y H1280" }
            [void](Trace $s $lames $tx 0x0F 1)
            [void](Aplat $s 'M60 270 H290 V450 H60 Z M990 270 H1220 V450 H990 Z' (Pinceau $or 0x1F))
            [void](Trace $s 'M60 60 H1220 V660 H60 Z M640 60 V660 M640 270 A90 90 0 1 1 639.9 270 Z M60 270 H290 V450 H60 M1220 270 H990 V450 H1220 M60 100 A260 260 0 0 1 60 620 M1220 100 A260 260 0 0 0 1220 620' $or 0x61 3)
            $chemin = 'M480 600 L600 500 L720 600 L650 440 L720 360'
            $ballon = Calque $s 0 0 0 0
            $b = Rond $ballon 0 0 24 (Pinceau $or) (Pinceau '#FF000000' 0x59) 2
            [void](Trace $ballon 'M-24 0 H24 M0 -24 V24' '#FF000000' 0x59 2)
            SurChemin $sb $ballon $chemin 2.8 0 3.2
            $sb.Children.Add((Doux (Anim $b $script:PSX 1 1.28 0 0.2 $true)))
            $sb.Children.Add((Doux (Anim $b $script:PSY 1 1.28 0 0.2 $true)))
            $onde = Rond $s 720 360 30 $null (Pinceau $or 0xB3) 4
            $g = New-Object System.Windows.Media.Animation.ParallelTimeline
            $g.Duration = [TimeSpan]::FromSeconds(3.2); $g.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
            $g.Children.Add((Anim $onde $script:PSX 0.6 2.6 2.8 0.4 $false $false))
            $g.Children.Add((Anim $onde $script:PSY 0.6 2.6 2.8 0.4 $false $false))
            $g.Children.Add((Anim $onde 'Opacity' 1 0 2.8 0.4 $false $false))
            $onde.Opacity = 0
            $sb.Children.Add($g)
        }
        'tapis' {
            [void](Rond $s 640 360 330 (Pinceau $or 0x2E))
            [void](Rond $s 640 360 290 (Pinceau $fond))
            for ($i = 0; $i -lt 4; $i++) {
                $r = Rond $s 640 360 300 $null (Pinceau $or 0x80) 3
                $sb.Children.Add((Anim $r $script:PSX 0.13 1 ($i * 0.72) 2.86))
                $sb.Children.Add((Anim $r $script:PSY 0.13 1 ($i * 0.72) 2.86))
                $sb.Children.Add((Anim $r 'Opacity' 1 0 ($i * 0.72) 2.86))
            }
            $bord = Calque $s 290 10 700 700
            [void](Trace $bord 'M350 0 A350 350 0 1 1 349.9 0 Z' $tx 0x40 2 '9 11')
            $sb.Children.Add((Anim $bord $script:PR 0 360 0 42))
            $centre = Rond $s 640 360 34 (Pinceau $or 0xCC)
            $sb.Children.Add((Doux (Anim $centre $script:PSX 1 1.1 0 1 $true)))
            $sb.Children.Add((Doux (Anim $centre $script:PSY 1 1.1 0 1 $true)))
            [void](Trace $s 'M590 360 H615 M665 360 H690' $tx 0x80 5)
        }
        'ardoise' {
            [void](Rond $s 400 300 600 (Lueur $tx 0x0D))
            $axes = 'M100 620 H1200 M140 670 V70'
            for ($x = 240; $x -lt 1200; $x += 100) { $axes += " M$x 614 V626" }
            [void](Trace $s $axes $tx 0x59 2.5)
            $sinus = 'M140 360'
            for ($x = 150; $x -le 1730; $x += 10) { $sinus += (' L{0} {1}' -f $x, [int](360 - 90 * [math]::Sin(($x - 140) / 530 * 2 * [math]::PI))) }
            $zone = New-Object System.Windows.Controls.Canvas
            $zone.Width = 1280; $zone.Height = 720
            $zone.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(140, 0, 1060, 720)))
            Poser $s $zone 0 0
            $vague = Calque $zone 0 0 1800 720
            [void](Trace $vague $sinus $or 0x73 3 '3.3 4')
            $sb.Children.Add((Anim $vague $script:PX 0 -530 0 3.5))
            $parabole = Trace $s 'M260 140 Q640 1080 1020 140' $or 0xE6 3.5
            SeDessine $sb $parabole 1150 4 7
            $point = Rond $s 0 0 7 (Pinceau $or)
            $halo = Rond $s 0 0 36 (Lueur $or 0x80)
            SurChemin $sb $halo 'M260 140 Q640 1080 1020 140' 4 0 7
            SurChemin $sb $point 'M260 140 Q640 1080 1020 140' 4 0 7
            [void](Texte $s 'f(x) = x²' 560 96 30 (Pinceau $tx 0x59))
            [void](Texte $s 'sin x' 700 226 30 (Pinceau $tx 0x59))
        }
        'quadrille' {
            $grille = ''
            for ($x = 40; $x -lt 1280; $x += 40) { $grille += " M$x 0 V720" }
            for ($y = 40; $y -lt 720; $y += 40) { $grille += " M0 $y H1280" }
            [void](Trace $s $grille $or 0x1A 1)
            [void](Trace $s 'M120 0 V720' '#FFD63031' 0x73 2)
            $pts = @(@(470, 600), @(530, 530), @(590, 560), @(650, 420), @(710, 450), @(770, 300), @(820, 330))
            [void](Aplat $s ('M470 640 L' + (($pts | ForEach-Object { '{0} {1}' -f $_[0], $_[1] }) -join ' L') + ' L820 640 Z') (Pinceau $or 0x1A))
            [void](Trace $s 'M450 640 H840' $or 0x59 2)
            $ligne = Trace $s ('M' + (($pts | ForEach-Object { '{0} {1}' -f $_[0], $_[1] }) -join ' L')) $or 0xD9 3.5
            SeDessine $sb $ligne 820 4 6
            foreach ($q in $pts) { [void](Rond $s $q[0] $q[1] 6 (Pinceau $or)) }
            $i = 0
            foreach ($f in @(@('π ≈ 3,14', 480, 150), @('a² + b² = c²', 560, 210), @('∑', 720, 140), @('√2', 790, 230))) {
                $t = Texte $s $f[0] $f[1] $f[2] 28 (Pinceau $or 0x4D)
                $sb.Children.Add((Doux (Anim $t $script:PY -14 14 0 (3 + $i * 0.6) $true)))
                $i++
            }
        }
        'eprouvette' {
            $fx = 680
            $fiole = ('M{0} 250 V380 L{1} 590 Q{2} 630 {3} 630 H{4} Q{5} 630 {6} 590 L{7} 380 V250 Z' -f ($fx - 26), ($fx - 120), ($fx - 128), ($fx - 92), ($fx + 92), ($fx + 128), ($fx + 120), ($fx + 26))
            $dedans = New-Object System.Windows.Controls.Canvas
            $dedans.Width = 1280; $dedans.Height = 720; $dedans.Clip = Geo $fiole
            Poser $s $dedans 0 0
            $d = 'M0 720'
            for ($x = 0; $x -le 640; $x += 10) { $d += (' L{0} {1}' -f ($fx - 200 + $x), [int](520 + 8 * [math]::Sin($x / 160 * 2 * [math]::PI))) }
            $d += (' L{0} 720 Z' -f ($fx + 440))
            $liquide = Calque $dedans 0 0 1280 720
            [void](Aplat $liquide $d (Pinceau $or 0x4D))
            $sb.Children.Add((Anim $liquide $script:PX 0 -160 0 1.8))
            for ($i = 0; $i -lt 10; $i++) {
                $b = Rond $dedans ($fx - 70 + ($i * 37) % 140) 620 (4 + ($i % 3) * 2) $null (Pinceau $or 0xB3) 2
                $sb.Children.Add((Anim $b $script:PY 0 -130 ($i * 0.25) 2.5))
                $sb.Children.Add((Anim $b 'Opacity' 1 0 ($i * 0.25) 2.5))
            }
            [void](Trace $s $fiole $or 0x80 3)
            [void](Trace $s ('M{0} 250 H{1}' -f ($fx - 40), ($fx + 40)) $or 0x80 3)
            if ($vif) {
                for ($i = 0; $i -lt 8; $i++) {
                    $b = Rond $s ($fx + ($i % 3 - 1) * 12) 240 (3 + $i % 4) $null (Pinceau $or 0x80) 1.5
                    $sb.Children.Add((Anim $b $script:PY 0 -190 ($i * 0.42) 3.4))
                    $sb.Children.Add((Doux (Anim $b $script:PX -18 18 0 (1.2 + $i * 0.1) $true)))
                    $sb.Children.Add((Anim $b 'Opacity' 1 0 ($i * 0.42) 3.4))
                }
            }
            $mol = Calque $s 920 60 260 220
            $hexa = {
                param([double]$cx, [double]$cy, [double]$r)
                $pts = for ($j = 0; $j -lt 6; $j++) { $a = [math]::PI / 6 + $j * [math]::PI / 3; '{0} {1}' -f [int]($cx + $r * [math]::Cos($a)), [int]($cy + $r * [math]::Sin($a)) }
                return 'M' + ($pts -join ' L') + ' Z'
            }
            [void](Trace $mol ((& $hexa 80 90 50) + ' ' + (& $hexa 167 90 50) + ' ' + (& $hexa 123 165 50)) $or 0x8C 3)
            foreach ($a in @(@(80, 40), @(217, 65), @(37, 115), @(167, 140))) {
                $at = Rond $mol $a[0] $a[1] 7 (Pinceau $or)
                $sb.Children.Add((Anim $at 'Opacity' 1 0.35 ($a[0] / 100) 1.4 $true))
            }
            $sb.Children.Add((Anim $mol $script:PR 0 360 0 60))
        }
        'code' {
            # 1.103.0 : une pluie de chiffres qui tombent en colonnes, la tête claire, la traîne qui s'efface.
            $police = New-Object System.Windows.Media.FontFamily('Consolas')
            $colonnes = New-Object System.Collections.ArrayList
            $plans = @(@{ taille = 14; pas = 22; alpha = 0x55; lent = 1.6 }, @{ taille = 22; pas = 32; alpha = 0xA0; lent = 1.0 })
            if (-not $vif) { $plans = @(@{ taille = 22; pas = 48; alpha = 0xB0; lent = 1.0 }) }
            foreach ($pl in $plans) {
                for ($x = 6; $x -lt 1280; $x += $pl.pas) {
                    $n = $script:Alea.Next(10, 24)
                    $lignes = New-Object System.Collections.ArrayList
                    for ($i = 0; $i -lt $n; $i++) { [void]$lignes.Add([string]$script:Alea.Next(0, 10)) }
                    $t = New-Object System.Windows.Controls.TextBlock
                    $t.FontFamily = $police; $t.FontSize = $pl.taille; $t.LineHeight = $pl.taille * 1.1
                    $t.LineStackingStrategy = 'BlockLineHeight'; $t.TextAlignment = 'Center'
                    $t.Text = $lignes -join "`n"
                    # La traîne : transparente en haut, couleur du thème vers le bas, la dernière ligne presque blanche.
                    $g = New-Object System.Windows.Media.LinearGradientBrush
                    $g.StartPoint = New-Object System.Windows.Point(0.5, 0); $g.EndPoint = New-Object System.Windows.Point(0.5, 1)
                    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0), 0)))
                    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or $pl.alpha), (1 - 1.5 / $n))))
                    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $tx $pl.alpha), (1 - 0.9 / $n))))
                    $g.Freeze(); $t.Foreground = $g
                    Transfo $t; Poser $s $t $x 0
                    $haut = $n * $pl.taille * 1.1
                    $du = (Entre 5 11) * $pl.lent
                    # Départ négatif : dès l'ouverture, chaque colonne est déjà en route, à sa hauteur.
                    $sb.Children.Add((Anim $t $script:PY (-$haut) 740 (Entre (-$du) 0) $du))
                    [void]$colonnes.Add(@($t, $lignes))
                }
            }
            if ($vif) {
                # Les chiffres changent : quelques lignes au hasard, quatre fois par seconde. ($alea : dans un GetNewClosure,
                # $script: désigne un autre module et $script:Alea y serait vide.)
                $alea = $script:Alea
                $min = New-Object System.Windows.Threading.DispatcherTimer
                $min.Interval = [TimeSpan]::FromMilliseconds(250)
                $min.Add_Tick({
                    for ($j = 0; $j -lt 3; $j++) {
                        $c = $colonnes[$alea.Next(0, $colonnes.Count)]
                        $c[1][$alea.Next(0, $c[1].Count)] = [string]$alea.Next(0, 10)
                        $c[0].Text = $c[1] -join "`n"
                    }
                }.GetNewClosure())
                $s.Tag = $min
                $min.Start()
            }
        }
        'silicium' {
            $pistes = @('M0 140 H220 L300 220 H520', 'M0 600 H160 L260 500 H440', 'M1280 110 H1080 L1000 190 H860',
                        'M1280 600 H1120 L1040 680 H800', 'M300 0 V80 L380 160 V330', 'M980 720 V640 L900 560 H760',
                        'M1280 330 H1200', 'M0 400 H90 L140 350')
            $fins = @(@(520, 220), @(440, 500), @(860, 190), @(800, 680), @(380, 330), @(760, 560), @(1200, 330), @(140, 350))
            foreach ($d in $pistes) { [void](Trace $s $d $or 0x47 3) }
            foreach ($f in $fins) { [void](Rond $s $f[0] $f[1] 8 (Pinceau $or 0x80)); [void](Rond $s $f[0] $f[1] 3 (Pinceau $fond)) }
            for ($i = 0; $i -lt $pistes.Count; $i++) {
                $halo = Rond $s 0 0 30 (Lueur $or 0x8C)
                $point = Rond $s 0 0 3.5 (Pinceau '#FFFFFFFF')
                $du = 3 + ($i % 3) * 1.1
                SurChemin $sb $halo $pistes[$i] $du ($i * 0.45)
                SurChemin $sb $point $pistes[$i] $du ($i * 0.45)
            }
            $cx = 560; $cy = 230
            [void](Rond $s ($cx + 75) ($cy + 75) 110 (Lueur $or 0x33))
            [void](Aplat $s ('M{0} {1} h150 v150 h-150 Z' -f $cx, $cy) (Pinceau $or 0x24))
            [void](Trace $s ('M{0} {1} h150 v150 h-150 Z' -f $cx, $cy) $or 0x8C 3)
            for ($i = 0; $i -lt 6; $i++) {
                $x = $cx + 15 + $i * 24
                $broche = Trace $s ('M{0} {1} v-22 M{0} {2} v22' -f $x, $cy, ($cy + 150)) $or 0xE6 3
                $sb.Children.Add((Anim $broche 'Opacity' 1 0.35 ($i * 0.3) 0.8 $true))
            }
        }
    }
}

# Un voile du côté du texte (à gauche) : le texte reste net quand le décor bouge derrière.
function Voile($canvas, $p, [double]$L, [double]$H) {
    $v = New-Object System.Windows.Shapes.Rectangle
    $v.Width = $L * 0.56; $v.Height = $H
    $g = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = New-Object System.Windows.Point(0, 0.5); $g.EndPoint = New-Object System.Windows.Point(1, 0.5)
    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul ([string]$p.Fond) 0xC8), 0)))
    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul ([string]$p.Fond) 0x80), 0.6)))
    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul ([string]$p.Fond) 0), 1)))
    $v.Fill = $g
    Poser $canvas $v 0 0
}

# Lance le décor : images par seconde plafonnées ; sur un écran secondaire, une image fixe prise en cours d'animation.
function LancerDecor($canvas, $sb, $fenetre, [double]$L) {
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($sb, $script:ImagesParSeconde)
    $cache = New-Object System.Windows.Media.BitmapCache
    $cache.RenderAtScale = [math]::Min([double]1, [double]($script:LargeurDecor / $L))
    $canvas.CacheMode = $cache
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($canvas, 'Linear')
    $canvas.Tag = $sb
    $sb.Begin($fenetre, $true)
    if ($fenetre -ne $script:Principale) {
        $sb.Seek($fenetre, [TimeSpan]::FromSeconds(9), 'BeginTime')
        $sb.Pause($fenetre)
        foreach ($c in @($canvas.Children)) { if ($c.Tag -is [System.Windows.Threading.DispatcherTimer]) { $c.Tag.Stop() } }
    }
}

function Effets($canvas, $p, [string]$fx, $fenetre) {
    if ($canvas.Tag -is [System.Windows.Media.Animation.Storyboard]) { try { $canvas.Tag.Stop($fenetre) } catch { } }
    # Une scène qui change ses chiffres elle-même (Code) range sa minuterie dans le Tag de son calque : on l'arrête.
    foreach ($c in @($canvas.Children)) { if ($c.Tag -is [System.Windows.Threading.DispatcherTimer]) { $c.Tag.Stop() } }
    $canvas.Children.Clear()
    $L = [double]$fenetre.ActualWidth; $H = [double]$fenetre.ActualHeight
    if ($L -lt 100 -or $H -lt 100) { $L = [double][System.Windows.SystemParameters]::PrimaryScreenWidth; $H = [double][System.Windows.SystemParameters]::PrimaryScreenHeight }
    $sb = New-Object System.Windows.Media.Animation.Storyboard
    $or = [string]$p.Or; $t2 = [string]$p.Texte2; $vert = [string]$p.Vert; $rouge = [string]$p.Rouge
    # 1.103.0 : un thème à scène (jeux, sports, sciences) dessine sa scène à la place des halos et des particules.
    if ($p.ContainsKey('Scene') -and $p.Scene) {
        try { Scene $canvas $p ([string]$p.Scene) $fenetre $sb } catch { }
        Voile $canvas $p $L $H
        LancerDecor $canvas $sb $fenetre $L
        return
    }
    # Le fond : un dégradé doux vers l'accent, en haut.
    $voile = New-Object System.Windows.Shapes.Rectangle
    $voile.Width = $L; $voile.Height = $H
    $rg = New-Object System.Windows.Media.RadialGradientBrush
    $rg.Center = New-Object System.Windows.Point(0.5, 0.3); $rg.GradientOrigin = $rg.Center; $rg.RadiusX = 0.75; $rg.RadiusY = 0.7
    $rg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0x26), 0))); $rg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0), 1)))
    $voile.Fill = $rg
    Poser $canvas $voile 0 0
    if (-not $script:Leger) {
        # Halos : trois grandes lueurs qui dérivent lentement.
        for ($i = 0; $i -lt 3; $i++) {
            $d = $H * (Entre 0.45 0.75)
            $e = New-Object System.Windows.Shapes.Ellipse
            $e.Width = $d; $e.Height = $d
            $b = New-Object System.Windows.Media.RadialGradientBrush
            $c = @($or, $t2, $or)[$i]
            $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $c 0x40), 0))); $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $c 0), 1)))
            $e.Fill = $b; Transfo $e
            Poser $canvas $e ((Entre 0.05 0.75) * $L) ((Entre 0.0 0.6) * $H)
            $sb.Children.Add((Anim $e $script:PX 0 (Entre -160 160) 0 (Entre 11 17) $true))
            $sb.Children.Add((Anim $e $script:PY 0 (Entre -110 110) 0 (Entre 13 19) $true))
            $sb.Children.Add((Anim $e 'Opacity' 0.45 1.0 0 (Entre 5 9) $true))
        }
        # Reflet : un trait de lumière qui traverse l'écran, de temps en temps.
        $r = New-Object System.Windows.Shapes.Rectangle
        $r.Width = $L * 0.22; $r.Height = $H * 2.2
        $lg = New-Object System.Windows.Media.LinearGradientBrush
        $lg.StartPoint = New-Object System.Windows.Point(0, 0.5); $lg.EndPoint = New-Object System.Windows.Point(1, 0.5)
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul '#FFFFFFFF' 0), 0)))
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul '#FFFFFFFF' 0x1C), 0.5)))
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul '#FFFFFFFF' 0), 1)))
        $r.Fill = $lg; Transfo $r
        Poser $canvas $r (-$L * 0.3) (-$H * 0.6)
        $r.RenderTransform.Children[1].Angle = 18
        $g = New-Object System.Windows.Media.Animation.ParallelTimeline
        $g.Duration = [TimeSpan]::FromSeconds(11); $g.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $g.Children.Add((Anim $r $script:PX 0 ($L * 1.6) 2 2.6 $false $false))
        $sb.Children.Add($g)
    }
    # Particules, selon l'effet du thème.
    $n = $(if ($script:Leger) { 14 } else { 38 })
    $couleurs = @($or, $t2, $vert, $rouge)
    for ($i = 0; $i -lt $n; $i++) {
        $x = Entre 0 $L; $debut = Entre 0 8
        switch ($fx) {
            'braises' {
                $s = Entre 3 7; $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $s; $e.Height = $s
                $e.Fill = Pinceau $(if ($i % 3) { $or } else { $rouge }) 0xE0; Transfo $e; Poser $canvas $e $x ($H + 10)
                $du = Entre 4 8
                $sb.Children.Add((Anim $e $script:PY 0 (-(Entre 0.4 0.9) * $H) $debut $du))
                $sb.Children.Add((Anim $e $script:PX 0 (Entre -60 60) $debut $du))
                $sb.Children.Add((Anim $e 'Opacity' 1 0 $debut $du))
            }
            'pixels' {
                $s = Entre 6 13; $e = New-Object System.Windows.Shapes.Rectangle; $e.Width = $s; $e.Height = $s
                $e.Fill = Pinceau $(if ($i % 2) { $or } else { $t2 }) 0x90; Transfo $e; Poser $canvas $e ([math]::Round($x / 16) * 16) ($H + 10)
                $du = Entre 9 16
                $sb.Children.Add((Anim $e $script:PY 0 (-$H - 40) $debut $du))
                $sb.Children.Add((Anim $e 'Opacity' 0.9 0.1 $debut $du))
            }
            'bulles' {
                $s = Entre 10 42; $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $s; $e.Height = $s
                $e.Stroke = Pinceau $or 0x80; $e.StrokeThickness = 2; $e.Fill = Pinceau $or 0x14; Transfo $e; Poser $canvas $e $x ($H + 50)
                $du = Entre 8 15
                $sb.Children.Add((Anim $e $script:PY 0 (-$H - 100) $debut $du))
                $sb.Children.Add((Anim $e $script:PX (Entre -25 0) (Entre 0 25) 0 (Entre 1.6 3) $true))
            }
            'etoiles' {
                $s = Entre 6 16
                $e = New-Object System.Windows.Shapes.Path
                $e.Data = [System.Windows.Media.Geometry]::Parse([string]::Format([Globalization.CultureInfo]::InvariantCulture, 'M {0},0 L {1},{1} L {2},{0} L {1},{3} L {0},{2} L {4},{3} L 0,{0} L {4},{1} Z', [object[]]@(($s / 2), ($s * 0.4), $s, ($s * 0.6), ($s * 0.4))))
                $e.Fill = Pinceau $(if ($i % 3) { '#FFFFFFFF' } else { $or }) 0xE0; Transfo $e; Poser $canvas $e $x (Entre 0 $H)
                $sb.Children.Add((Anim $e 'Opacity' 0.08 1 $debut (Entre 1.5 4) $true))
                $sb.Children.Add((Anim $e $script:PR 0 90 0 (Entre 6 12)))
            }
            'lucioles' {
                $s = Entre 14 26; $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $s; $e.Height = $s
                $b = New-Object System.Windows.Media.RadialGradientBrush
                $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0xF0), 0))); $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0x40), 0.25)))
                $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((Coul $or 0), 1)))
                $e.Fill = $b; Transfo $e; Poser $canvas $e $x (Entre ($H * 0.15) $H)
                $sb.Children.Add((Anim $e $script:PX 0 (Entre -90 90) 0 (Entre 4 9) $true))
                $sb.Children.Add((Anim $e $script:PY 0 (Entre -70 70) 0 (Entre 5 10) $true))
                $sb.Children.Add((Anim $e 'Opacity' 0.15 1 $debut (Entre 1.5 3.5) $true))
            }
            'confettis' {
                $e = New-Object System.Windows.Shapes.Rectangle; $e.Width = Entre 6 10; $e.Height = Entre 12 18
                $e.Fill = Pinceau $couleurs[$i % 4] 0xD0; Transfo $e; Poser $canvas $e $x -30
                $du = Entre 5 9
                $sb.Children.Add((Anim $e $script:PY 0 ($H + 60) $debut $du))
                $sb.Children.Add((Anim $e $script:PR 0 (Entre 240 720) $debut $du))
                $sb.Children.Add((Anim $e $script:PX (Entre -30 0) (Entre 0 30) 0 (Entre 1 2) $true))
            }
            'pluie' {
                $e = New-Object System.Windows.Shapes.Rectangle; $e.Width = 2; $e.Height = Entre 40 90
                $e.Fill = Pinceau $(if ($i % 4) { $t2 } else { $or }) 0x60; Transfo $e; Poser $canvas $e ($x + $H * 0.25) -120
                $e.RenderTransform.Children[1].Angle = 15
                $du = Entre 0.8 1.6
                $sb.Children.Add((Anim $e $script:PY 0 ($H + 200) $debut $du))
                $sb.Children.Add((Anim $e $script:PX 0 (-($H + 200) * 0.27) $debut $du))
            }
            'vitesse' {
                $e = New-Object System.Windows.Shapes.Rectangle; $e.Width = Entre 80 260; $e.Height = 2
                $e.Fill = Pinceau $(if ($i % 3) { $t2 } else { $or }) 0x70; Transfo $e; Poser $canvas $e ($L + 20) (Entre 0 $H)
                $sb.Children.Add((Anim $e $script:PX 0 (-$L - 320) $debut (Entre 0.7 1.6)))
            }
            'neige' {
                $s = Entre 3 8; $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $s; $e.Height = $s
                $e.Fill = Pinceau '#FFFFFFFF' 0xD0; Transfo $e; Poser $canvas $e $x -20
                $du = Entre 8 14
                $sb.Children.Add((Anim $e $script:PY 0 ($H + 40) $debut $du))
                $sb.Children.Add((Anim $e $script:PX (Entre -30 0) (Entre 0 30) 0 (Entre 2 4) $true))
            }
            default {
                $s = Entre 3 6; $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $s; $e.Height = $s
                $e.Fill = Pinceau $or 0x90; Transfo $e; Poser $canvas $e $x ($H + 10)
                $du = Entre 10 18
                $sb.Children.Add((Anim $e $script:PY 0 (-$H - 20) $debut $du))
                $sb.Children.Add((Anim $e 'Opacity' 0.9 0 $debut $du))
            }
        }
    }
    Voile $canvas $p $L $H
    LancerDecor $canvas $sb $fenetre $L
}

# ------------------------------------------------------------------ Fenêtres
$xamlPrincipale = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" ResizeMode="NoResize" Topmost="True" ShowInTaskbar="False" FontFamily="Segoe UI" Width="1280" Height="800"
        Background="{DynamicResource Fond}">
  <Window.Resources>
    <Style x:Key="Puce" TargetType="ToggleButton">
      <Setter Property="Foreground" Value="{DynamicResource Texte}"/><Setter Property="FontSize" Value="18"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,10,0"/><Setter Property="MinWidth" Value="92"/><Setter Property="Height" Value="46"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" CornerRadius="12" Background="{DynamicResource Haute}" BorderBrush="{DynamicResource Ligne}" BorderThickness="1" Padding="14,0">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="B" Property="Background" Value="{DynamicResource Or}"/><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource Or}"/><Setter Property="Foreground" Value="{DynamicResource OrSombre}"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource Or}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Bouton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource OrSombre}"/><Setter Property="FontSize" Value="20"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Height" Value="54"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" CornerRadius="14" Background="{DynamicResource Or}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Bouton2" TargetType="Button" BasedOn="{StaticResource Bouton}">
      <Setter Property="Foreground" Value="{DynamicResource Texte}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" CornerRadius="14" Background="{DynamicResource Haute}" BorderBrush="{DynamicResource Ligne}" BorderThickness="1"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource Or}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pastille" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource Carte}"/><Setter Property="BorderBrush" Value="{DynamicResource Ligne}"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="999"/><Setter Property="Padding" Value="18,8"/><Setter Property="Margin" Value="12,0,0,0"/>
    </Style>
    <Style x:Key="CarteS" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource Carte}"/><Setter Property="BorderBrush" Value="{DynamicResource Ligne}"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="22"/><Setter Property="Padding" Value="30,26"/>
    </Style>
    <Style x:Key="Verre" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource VerreFond}"/><Setter Property="BorderBrush" Value="{DynamicResource Ligne}"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="26"/><Setter Property="Padding" Value="26,20"/>
    </Style>
  </Window.Resources>
  <Grid>
    <Canvas x:Name="Decor" IsHitTestVisible="False" ClipToBounds="True"/>
    <!-- 1.103.0 : mise en page en 1600 x 900, agrandie à la taille de chaque écran. Marges de 6 % sur les côtés et
         près de 7 % en haut et en bas : tout reste dans la zone sûre (télé comprise) ; seul le décor touche les bords. -->
    <Viewbox Stretch="Uniform">
      <Grid Width="1600" Height="900">
        <Grid Margin="96,60,96,54">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <DockPanel>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
              <Canvas x:Name="Oeil" Width="52" Height="44"/>
              <TextBlock Text="Vision" Margin="14,0,0,0" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
              <Border x:Name="PastilleSon" Style="{StaticResource Pastille}" CornerRadius="14" Height="40" Padding="18,0" Background="{DynamicResource VerreFond}"><TextBlock x:Name="TexteSon" VerticalAlignment="Center" FontSize="17" FontWeight="SemiBold" Foreground="{DynamicResource Texte}"/></Border>
              <Button x:Name="BoutonChrome" Style="{StaticResource Bouton2}" Height="40" FontSize="17" Margin="12,0,0,0" Padding="0" Visibility="Collapsed"><TextBlock x:Name="TexteChrome" Margin="20,0"/></Button>
              <Button x:Name="BoutonTheme" Style="{StaticResource Bouton2}" Height="40" FontSize="17" Margin="12,0,0,0" Padding="0"><TextBlock x:Name="TexteTheme" Margin="20,0"/></Button>
              <TextBlock x:Name="Heure" Margin="22,0,0,0" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center" TextWrapping="NoWrap"/>
            </StackPanel>
          </DockPanel>
          <Grid Grid.Row="1">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition x:Name="ColonneDroite" Width="520"/></Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center" MaxWidth="680" HorizontalAlignment="Left">
              <StackPanel Orientation="Horizontal">
                <Grid Width="16" Height="16" VerticalAlignment="Center">
                  <Ellipse x:Name="Anneau" Width="16" Height="16" Fill="{DynamicResource Or}" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><ScaleTransform/></Ellipse.RenderTransform></Ellipse>
                  <Ellipse Width="12" Height="12" Fill="{DynamicResource Or}"/>
                </Grid>
                <TextBlock x:Name="Titre" FontSize="24" Foreground="{DynamicResource Texte2}" Margin="14,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
              <TextBlock x:Name="Motif" FontSize="56" FontWeight="SemiBold" FontFamily="Segoe UI Variable Display, Segoe UI" LineHeight="62" Foreground="{DynamicResource Texte}" TextWrapping="Wrap" Margin="0,16,0,0"/>
              <StackPanel Orientation="Horizontal" Margin="0,26,0,0">
                <TextBlock x:Name="ReouvertureTexte" FontSize="26" Foreground="{DynamicResource Texte2}" VerticalAlignment="Bottom" Margin="0,0,20,22"/>
                <TextBlock x:Name="ReouvertureHeure" FontSize="150" FontWeight="Light" FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="{DynamicResource Or}" LineHeight="150" LineStackingStrategy="BlockLineHeight"/>
                <TextBlock x:Name="ReouvertureDans" FontSize="26" Foreground="{DynamicResource Texte2}" VerticalAlignment="Bottom" Margin="20,0,0,22"/>
              </StackPanel>
              <Grid x:Name="ProgresFond" Width="520" Height="8" HorizontalAlignment="Left" Margin="0,18,0,0">
                <Border CornerRadius="4" Background="{DynamicResource Ligne}"/>
                <Border x:Name="Progres" CornerRadius="4" Background="{DynamicResource Or}" HorizontalAlignment="Left" Width="0"/>
              </Grid>
              <!-- Le bouton des questions passe à la ligne si les deux ne tiennent pas côte à côte (langues longues). -->
              <WrapPanel Margin="0,34,0,0" MaxWidth="680">
                <Button x:Name="BoutonDemander" Style="{StaticResource Bouton}" Height="62" Margin="0,0,16,12"><TextBlock x:Name="DemanderBoutonTexte" FontSize="22" Margin="36,0"/></Button>
                <Button x:Name="BoutonQuestions" Visibility="Collapsed" Style="{StaticResource Bouton2}" Height="62" Margin="0,0,0,12"><TextBlock x:Name="BoutonQuestionsTexte" FontSize="20" Margin="28,0"/></Button>
              </WrapPanel>
              <TextBlock x:Name="QuestionsAide" Visibility="Collapsed" FontSize="17" Foreground="{DynamicResource Texte3}" TextWrapping="Wrap" MaxWidth="600" HorizontalAlignment="Left" Margin="2,0,0,0"/>
              <Border x:Name="EtatDemande" Visibility="Collapsed" Margin="0,18,0,0" Style="{StaticResource Verre}" Padding="18,12" HorizontalAlignment="Left" CornerRadius="16">
                <StackPanel Orientation="Horizontal">
                  <Ellipse x:Name="Point" Width="10" Height="10" Fill="{DynamicResource Or}" VerticalAlignment="Center" Margin="0,0,12,0"/>
                  <TextBlock x:Name="EtatDemandeTexte" FontSize="18" Foreground="{DynamicResource Texte2}" TextWrapping="Wrap" MaxWidth="600"/>
                </StackPanel>
              </Border>
            </StackPanel>
            <StackPanel x:Name="PileDroite" Grid.Column="2" VerticalAlignment="Center">
              <!-- 1.118.0 : la page de la personne (sa pièce, à faire, devoirs, notes). Sans elle, tâches et widgets comme avant. -->
              <WrapPanel x:Name="Onglets" Visibility="Collapsed" Margin="0,0,0,6"/>
              <Border x:Name="CarteVue" Visibility="Collapsed" Height="360" CornerRadius="22" BorderThickness="1" BorderBrush="{DynamicResource Ligne}" Cursor="SizeWE" Margin="0,0,0,16">
                <Grid>
                  <Border VerticalAlignment="Top" HorizontalAlignment="Left" Margin="16" CornerRadius="16" Padding="18,8" Background="{DynamicResource VerreFond}">
                    <StackPanel Orientation="Horizontal">
                      <TextBlock x:Name="VueNom" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
                      <TextBlock x:Name="VueTemperature" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Or}" VerticalAlignment="Center" Margin="14,0,0,0"/>
                    </StackPanel>
                  </Border>
                  <TextBlock x:Name="VueAide" VerticalAlignment="Bottom" HorizontalAlignment="Right" Margin="18,12" FontSize="15" Foreground="#C8FFFFFF"/>
                </Grid>
              </Border>
              <Border x:Name="CarteQuestions" Visibility="Collapsed" Style="{StaticResource Verre}" Padding="22,14" Margin="0,0,0,16">
                <DockPanel>
                  <Button x:Name="BoutonQuestions2" DockPanel.Dock="Right" Style="{StaticResource Bouton}" Height="52" Margin="16,0,0,0" VerticalAlignment="Center"><TextBlock x:Name="BoutonQuestions2Texte" FontSize="19" Margin="24,0"/></Button>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="CarteQuestionsTitre" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource Texte}"/>
                    <TextBlock x:Name="CarteQuestionsAide" FontSize="15" Foreground="{DynamicResource Texte2}" TextWrapping="Wrap" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <Border x:Name="CarteListe" Visibility="Collapsed" Style="{StaticResource Verre}" MaxHeight="600" Padding="26,18,14,18">
                <ScrollViewer VerticalScrollBarVisibility="Auto" PanningMode="VerticalOnly"><StackPanel x:Name="PageListe" Margin="0,0,12,0"/></ScrollViewer>
              </Border>
              <Border x:Name="CarteTaches" Visibility="Collapsed" Style="{StaticResource Verre}" Margin="0,0,0,16">
                <StackPanel>
                  <DockPanel>
                    <TextBlock x:Name="TachesNombre" DockPanel.Dock="Right" FontSize="17" FontWeight="SemiBold" Foreground="{DynamicResource Texte2}"/>
                    <TextBlock x:Name="TachesTitre" FontSize="17" FontWeight="SemiBold" Foreground="{DynamicResource Texte2}"/>
                  </DockPanel>
                  <TextBlock x:Name="TachesListe" FontSize="22" Foreground="{DynamicResource Texte}" TextWrapping="Wrap" LineHeight="36" Margin="0,8,0,0"/>
                  <StackPanel x:Name="TachesBoutons" Visibility="Collapsed" Margin="0,8,0,0"/>
                  <TextBlock x:Name="TachesRetour" Visibility="Collapsed" FontSize="17" TextWrapping="Wrap" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
              <WrapPanel x:Name="Widgets" Width="536" Margin="0,0,-16,0"/>
            </StackPanel>
          </Grid>
          <DockPanel Grid.Row="2">
            <TextBlock x:Name="Protege" DockPanel.Dock="Right" FontSize="16" Foreground="{DynamicResource Texte3}"/>
          </DockPanel>
        </Grid>
      </Grid>
    </Viewbox>
    <!-- La demande de temps s'ouvre par-dessus, au bouton ; la carte « Ouvrir » (code de gestion) reste cachée (1.101.0). -->
    <Border x:Name="Demande" Visibility="Collapsed" Background="#CC000000">
      <Viewbox StretchDirection="DownOnly" Margin="40">
        <Grid Width="640">
          <Border x:Name="CarteDemande" Style="{StaticResource CarteS}">
            <StackPanel>
              <DockPanel>
                <Button x:Name="FermerDemande" DockPanel.Dock="Right" Style="{StaticResource Bouton2}" Height="42" FontSize="17"><TextBlock x:Name="FermerDemandeTexte" Margin="20,0"/></Button>
                <TextBlock x:Name="DemanderTitre" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock x:Name="DemanderAide" FontSize="17" Foreground="{DynamicResource Texte2}" TextWrapping="Wrap" Margin="0,8,0,18"/>
              <WrapPanel x:Name="ChoixTemps" Margin="0,0,0,14"/>
              <TextBox x:Name="AutreMinutes" Visibility="Collapsed" FontSize="18" Padding="12,10" Margin="0,0,0,12" MaxLength="3" Background="{DynamicResource Fond}" Foreground="{DynamicResource Texte}" BorderBrush="{DynamicResource Ligne}" CaretBrush="{DynamicResource Or}"/>
              <Grid Margin="0,0,0,16">
                <TextBox x:Name="MotifDemande" FontSize="18" Padding="14,12" MaxLength="140" Background="{DynamicResource Fond}" Foreground="{DynamicResource Texte}" BorderBrush="{DynamicResource Ligne}" CaretBrush="{DynamicResource Or}"/>
                <TextBlock x:Name="MotifIndice" FontSize="18" Margin="17,13,0,0" Foreground="{DynamicResource Texte3}" IsHitTestVisible="False"/>
              </Grid>
              <Button x:Name="Envoyer" Style="{StaticResource Bouton}"><TextBlock x:Name="EnvoyerTexte"/></Button>
            </StackPanel>
          </Border>
          <Border x:Name="CarteOuvrir" Visibility="Collapsed" Style="{StaticResource CarteS}">
            <StackPanel>
              <TextBlock x:Name="OuvrirTitre" FontSize="24" FontWeight="SemiBold" Foreground="{DynamicResource Texte}"/>
              <TextBlock x:Name="OuvrirAide" FontSize="17" Foreground="{DynamicResource Texte2}" TextWrapping="Wrap" Margin="0,6,0,18"/>
              <WrapPanel x:Name="ChoixOuvrir" Margin="0,0,0,14"/>
              <Grid Margin="0,0,0,16">
                <PasswordBox x:Name="Code" FontSize="22" Padding="14,10" MaxLength="32" Background="{DynamicResource Fond}" Foreground="{DynamicResource Or}" BorderBrush="{DynamicResource Ligne}" CaretBrush="{DynamicResource Or}"/>
                <TextBlock x:Name="CodeIndice" FontSize="18" Margin="17,13,0,0" Foreground="{DynamicResource Texte3}" IsHitTestVisible="False"/>
              </Grid>
              <Button x:Name="Ouvrir" Style="{StaticResource Bouton2}"><TextBlock x:Name="OuvrirTexte"/></Button>
              <TextBlock x:Name="CodeNote" Visibility="Collapsed" FontSize="17" TextWrapping="Wrap" Margin="2,14,0,0"/>
            </StackPanel>
          </Border>
        </Grid>
      </Viewbox>
    </Border>
    <Border x:Name="Questions" Visibility="Collapsed" Background="#CC000000">
      <Border Style="{StaticResource CarteS}" Margin="60" VerticalAlignment="Center" HorizontalAlignment="Center">
        <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <StackPanel Width="760">
          <DockPanel Margin="0,0,0,10">
            <Button x:Name="FermerQuestions" DockPanel.Dock="Right" Style="{StaticResource Bouton2}" Height="42" FontSize="17"><TextBlock x:Name="FermerQuestionsTexte" Margin="20,0"/></Button>
            <TextBlock x:Name="QuestionsTitre" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
          </DockPanel>
          <TextBlock x:Name="QProgres" FontSize="18" Foreground="{DynamicResource Texte2}"/>
          <Grid x:Name="QChronoCadre" Visibility="Collapsed" Margin="0,12,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <ProgressBar x:Name="QChronoBarre" Height="8" Minimum="0" Maximum="1000" Value="1000" BorderThickness="0" VerticalAlignment="Center" Foreground="{DynamicResource Or}" Background="{DynamicResource Ligne}"/>
            <TextBlock x:Name="QChrono" Grid.Column="1" FontSize="20" FontWeight="SemiBold" Margin="14,0,0,0" MinWidth="56" TextAlignment="Right" Foreground="{DynamicResource Texte2}"/>
          </Grid>
          <TextBlock x:Name="QTheme" FontSize="16" Foreground="{DynamicResource Texte3}" HorizontalAlignment="Center" Margin="0,18,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="QTexte" FontSize="54" FontWeight="SemiBold" Foreground="{DynamicResource Or}" TextAlignment="Center" TextWrapping="Wrap" Margin="0,18,0,18"/>
          <Border x:Name="QCadreImage" Visibility="Collapsed" CornerRadius="12" Background="#FFFAF8F2" HorizontalAlignment="Center" Margin="0,0,0,18" Padding="6">
            <Image x:Name="QImage" MaxHeight="260" MaxWidth="560" Stretch="Uniform"/>
          </Border>
          <UniformGrid x:Name="QChoix" Columns="2" Visibility="Collapsed" Margin="0,0,0,10"/>
          <Grid x:Name="QSaisie" Margin="0,0,0,14">
            <TextBox x:Name="QReponse" FontSize="28" Padding="14,10" MaxLength="80" HorizontalContentAlignment="Center" Background="{DynamicResource Fond}" Foreground="{DynamicResource Texte}" BorderBrush="{DynamicResource Ligne}" CaretBrush="{DynamicResource Or}"/>
            <TextBlock x:Name="QIndice" FontSize="22" Margin="0,14,0,0" HorizontalAlignment="Center" Foreground="{DynamicResource Texte3}" IsHitTestVisible="False"/>
          </Grid>
          <Button x:Name="QValider" Style="{StaticResource Bouton}"><TextBlock x:Name="QValiderTexte"/></Button>
          <TextBlock x:Name="QRetour" FontSize="19" TextWrapping="Wrap" TextAlignment="Center" Margin="0,16,0,0"/>
        </StackPanel>
        <!-- 1.116.0 (demande de l'auteur) : la leçon à droite de la question, avec son illustration. -->
        <Border x:Name="QCadreAide" Grid.Column="1" Visibility="Collapsed" Width="340" Margin="28,0,0,0" VerticalAlignment="Center" CornerRadius="12" BorderThickness="1" BorderBrush="{DynamicResource Ligne}" Padding="18,16">
          <StackPanel>
            <TextBlock x:Name="QAide" FontSize="18" LineHeight="26" Foreground="{DynamicResource Texte2}" TextWrapping="Wrap"/>
            <Border x:Name="QCadreAideImage" Visibility="Collapsed" CornerRadius="10" Background="#FFFAF8F2" Margin="0,14,0,0" Padding="4">
              <Image x:Name="QAideImage" MaxWidth="300" Stretch="Uniform"/>
            </Border>
          </StackPanel>
        </Border>
        </Grid>
      </Border>
    </Border>
    <Border x:Name="Themes" Visibility="Collapsed" Background="#CC000000">
      <Border Style="{StaticResource CarteS}" MaxWidth="1100" MaxHeight="760" Margin="60" VerticalAlignment="Center">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,18">
            <Button x:Name="FermerThemes" DockPanel.Dock="Right" Style="{StaticResource Bouton2}" Height="42" FontSize="17"><TextBlock x:Name="FermerThemesTexte" Margin="20,0"/></Button>
            <TextBlock x:Name="ThemesTitre" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
          </DockPanel>
          <ScrollViewer VerticalScrollBarVisibility="Auto"><WrapPanel x:Name="ListeThemes"/></ScrollViewer>
        </DockPanel>
      </Border>
    </Border>
  </Grid>
</Window>
"@
$xamlAutre = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" ResizeMode="NoResize" Topmost="True" ShowInTaskbar="False" ShowActivated="False" FontFamily="Segoe UI" Width="800" Height="600"
        Background="{DynamicResource Fond}">
  <Grid>
    <Canvas x:Name="Decor" IsHitTestVisible="False" ClipToBounds="True"/>
    <Grid Margin="48,34,48,30">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <DockPanel>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Canvas x:Name="Oeil" Width="52" Height="44"/>
          <TextBlock Text="Vision" Margin="14,0,0,0" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock x:Name="Horloge" HorizontalAlignment="Right" FontSize="26" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" VerticalAlignment="Center" TextWrapping="NoWrap"/>
      </DockPanel>
      <Viewbox Grid.Row="1" StretchDirection="DownOnly" Margin="0,10">
        <StackPanel Width="1000" HorizontalAlignment="Center" VerticalAlignment="Center">
          <Grid Width="170" Height="170" HorizontalAlignment="Center" Margin="0,0,0,10">
            <Ellipse x:Name="Anneau" Width="116" Height="116" Stroke="{DynamicResource Or}" StrokeThickness="3" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><ScaleTransform/></Ellipse.RenderTransform></Ellipse>
            <Ellipse Width="110" Height="110" Fill="{DynamicResource Haute}" Stroke="{DynamicResource Ligne}" StrokeThickness="1"/>
            <Viewbox Width="54" Height="56">
              <Grid Width="44" Height="46">
                <Path Fill="{DynamicResource Or}" Data="M 8,18 H 36 A 4,4 0 0 1 40,22 V 40 A 4,4 0 0 1 36,44 H 8 A 4,4 0 0 1 4,40 V 22 A 4,4 0 0 1 8,18 Z"/>
                <Path Stroke="{DynamicResource Or}" StrokeThickness="5" Data="M 11,19 V 13 A 11,11 0 0 1 33,13 V 19"/>
              </Grid>
            </Viewbox>
          </Grid>
          <TextBlock x:Name="Titre" FontSize="64" FontWeight="SemiBold" Foreground="{DynamicResource Texte}" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"/>
          <TextBlock x:Name="Motif" FontSize="26" Foreground="{DynamicResource Texte2}" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" Margin="0,12,0,0"/>
          <Border Background="{DynamicResource Carte}" BorderBrush="{DynamicResource Ligne}" BorderThickness="1" CornerRadius="22" HorizontalAlignment="Center" Margin="0,34,0,0" Padding="36,18">
            <StackPanel Orientation="Horizontal">
              <TextBlock x:Name="ReouvertureTexte" FontSize="24" Foreground="{DynamicResource Texte2}" VerticalAlignment="Bottom" Margin="0,0,18,14"/>
              <TextBlock x:Name="ReouvertureHeure" FontSize="72" FontWeight="SemiBold" Foreground="{DynamicResource Or}"/>
              <TextBlock x:Name="ReouvertureDans" FontSize="24" Foreground="{DynamicResource Texte3}" VerticalAlignment="Bottom" Margin="18,0,0,14"/>
            </StackPanel>
          </Border>
          <Border x:Name="CarteTaches" Visibility="Collapsed" Background="{DynamicResource Carte}" BorderBrush="{DynamicResource Ligne}" BorderThickness="1" CornerRadius="22" HorizontalAlignment="Center" MinWidth="520" MaxWidth="900" Margin="0,26,0,0" Padding="34,16">
            <StackPanel>
              <TextBlock x:Name="TachesTitre" FontSize="22" FontWeight="SemiBold" Foreground="{DynamicResource Or}"/>
              <TextBlock x:Name="TachesListe" FontSize="24" Foreground="{DynamicResource Texte}" TextWrapping="Wrap" LineHeight="34" Margin="0,6,0,0"/>
            </StackPanel>
          </Border>
        </StackPanel>
      </Viewbox>
    </Grid>
  </Grid>
</Window>
"@

function Puce($panneau, [string]$texte, $valeur, [scriptblock]$choisi) {
    $t = New-Object System.Windows.Controls.Primitives.ToggleButton
    $t.Style = $script:Principale.Resources['Puce']; $t.Content = $texte; $t.Tag = $valeur
    $t.Add_Click({
        param($s, $e)
        foreach ($autre in $s.Parent.Children) { $autre.IsChecked = ($autre -eq $s) }
        & $choisi $s.Tag
    }.GetNewClosure())
    $panneau.Children.Add($t) | Out-Null
    return $t
}
function Duree([double]$secondes) {
    $m = [int][math]::Ceiling([math]::Max(0, $secondes) / 60)
    if ($m -ge 60) { return (Txt 'verrou_ecran.duree_h' @{ h = [int][math]::Floor($m / 60); m = ('{0:00}' -f ($m % 60)) }) }
    return (Txt 'verrou_ecran.duree_m' @{ m = $m })
}

# Le code de gestion part à Home Assistant par l'agent (SYSTEM), dans un fichier que son auteur ne peut ni relire ni
# rouvrir (comme pour les messages bloquants). Rien n'est vérifié ici.
function CodeFichier([string]$json) {
    $nom = Join-Path $Dossier ('code-{0}.json' -f [DateTime]::UtcNow.Ticks)
    $sec = New-Object System.Security.AccessControl.FileSecurity
    $sec.SetAccessRuleProtection($true, $false)
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'Allow')))
    }
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-3-4')), 'ReadAttributes', 'Allow')))
    $fs = New-Object System.IO.FileStream($nom, [System.IO.FileMode]::CreateNew, [System.Security.AccessControl.FileSystemRights]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]::None, $sec)
    try { $o = [System.Text.Encoding]::UTF8.GetBytes($json); $fs.Write($o, 0, $o.Length) } finally { $fs.Dispose() }
}

function Textes {
    $f = $script:Principale
    $f.FindName('Titre').Text = Txt 'verrou_ecran.titre'
    $f.FindName('TexteSon').Text = [char]::ConvertFromUtf32(0x1F507) + ' ' + (Txt 'verrou_ecran.son_coupe')
    $f.FindName('TexteTheme').Text = Txt 'verrou_ecran.theme'
    $f.FindName('TexteChrome').Text = (Txt 'verrou_ecran.chrome').Replace('{navigateur}', (NomNavigateur))
    $f.FindName('DemanderTitre').Text = Txt 'verrou_ecran.demander_titre'
    $f.FindName('DemanderAide').Text = Txt 'verrou_ecran.demander_aide'
    $f.FindName('MotifIndice').Text = Txt 'verrou_ecran.motif_indice'
    $f.FindName('EnvoyerTexte').Text = Txt 'verrou_ecran.envoyer'
    $f.FindName('OuvrirTitre').Text = Txt 'verrou_ecran.ouvrir_titre'
    $f.FindName('OuvrirAide').Text = Txt 'verrou_ecran.ouvrir_aide'
    $f.FindName('CodeIndice').Text = Txt 'verrou_ecran.code_indice'
    $f.FindName('OuvrirTexte').Text = Txt 'verrou_ecran.ouvrir_bouton'
    $f.FindName('Protege').Text = (Txt 'verrou_ecran.protege') + ' · Vision ' + [string](Prop $script:Etat 'version' '')
    $f.FindName('ThemesTitre').Text = Txt 'verrou_ecran.theme'
    $f.FindName('FermerThemesTexte').Text = Txt 'verrou_ecran.fermer'
    $f.FindName('FermerDemandeTexte').Text = Txt 'verrou_ecran.fermer'
    $f.FindName('DemanderBoutonTexte').Text = Txt 'verrou_ecran.demander_titre'
    $f.FindName('BoutonDemander').Visibility = $(if ([bool](Prop $script:Etat 'demandes' $true)) { 'Visible' } else { 'Collapsed' })
    # 1.102.0 : questions bonus, proposées si Home Assistant les a réglées pour ce PC.
    $q = Prop $script:Etat 'questions' $null
    $f.FindName('BoutonQuestionsTexte').Text = Txt 'verrou_ecran.questions_bouton'
    $f.FindName('QuestionsTitre').Text = Txt 'verrou_ecran.questions_titre'
    $f.FindName('FermerQuestionsTexte').Text = Txt 'verrou_ecran.fermer'
    $f.FindName('QValiderTexte').Text = Txt 'verrou_ecran.questions_valider'
    $f.FindName('QIndice').Text = Txt 'verrou_ecran.questions_indice'
    if ($null -ne $q) {
        $cleAide = 'verrou_ecran.questions_aide_' + $(if (@('avance', 'par_bonne') -contains [string](Prop $q 'mode' '')) { [string]$q.mode } else { 'immediat' })
        $f.FindName('QuestionsAide').Text = Txt $cleAide @{ n = [int](Prop $q 'objectif' 10); min = [int](Prop $q 'minutes' 10) }
        # 1.125.0 : Home Assistant (2.5.12.104) dit lui-même ce que rapportent les questions pendant une pause fixe.
        $aideHa = [string](Prop $q 'aide' '')
        if ($aideHa) { $f.FindName('QuestionsAide').Text = $aideHa }
    }
    $voir = $(if ($null -ne $q -and [bool](Prop $q 'possible' $false)) { 'Visible' } else { 'Collapsed' })
    $f.FindName('BoutonQuestions').Visibility = $voir; $f.FindName('QuestionsAide').Visibility = $voir
    $script:QPossible = ($voir -eq 'Visible')
    $f.FindName('CarteQuestionsTitre').Text = Txt 'verrou_ecran.questions_titre'
    $f.FindName('CarteQuestionsAide').Text = $f.FindName('QuestionsAide').Text
    $f.FindName('BoutonQuestions2Texte').Text = Txt 'verrou_ecran.questions_commencer'
    $f.FindName('VueAide').Text = Txt 'verrou_ecran.tourner'
    $f.FindName('CarteDemande').Visibility = $(if ([bool](Prop $script:Etat 'demandes' $true)) { 'Visible' } else { 'Collapsed' })
    $f.FindName('PastilleSon').Visibility = $(if ([bool](Prop $script:Etat 'couper_son' $true)) { 'Visible' } else { 'Collapsed' })
    $p = $f.FindName('ChoixTemps'); $p.Children.Clear()
    foreach ($m in @(Prop $script:Etat 'choix' @(15, 30, 60, 120))) {
        $t = Puce $p (Txt 'verrou_ecran.min' @{ n = [int]$m }) ([int]$m) { param($v) $script:ChoixTemps = [int]$v; $script:Principale.FindName('AutreMinutes').Visibility = 'Collapsed' }
        if ([int]$m -eq $script:ChoixTemps) { $t.IsChecked = $true }
    }
    [void](Puce $p (Txt 'verrou_ecran.autre') 0 { param($v) $script:ChoixTemps = 0; $b = $script:Principale.FindName('AutreMinutes'); $b.Visibility = 'Visible'; [void]$b.Focus() })
    $p = $f.FindName('ChoixOuvrir'); $p.Children.Clear()
    foreach ($m in @(15, 30, 60)) {
        $t = Puce $p (Txt 'verrou_ecran.min' @{ n = $m }) $m { param($v) $script:ChoixOuvrir = [int]$v }
        if ($m -eq $script:ChoixOuvrir) { $t.IsChecked = $true }
    }
    Widgets
    PagePersonne
    foreach ($a in $script:Fenetres) { if ($a -ne $f) { RemplirAutre $a } }
}

# 1.103.0 : les widgets de droite. D'abord l'heure (toujours là), puis ceux que Home Assistant donne à cet appareil
# (l'agent les dépose dans verrou.json). Deux par ligne ; un dernier tout seul prend toute la largeur.
function TexteW([string]$t, [double]$taille, [string]$couleur, [bool]$gras = $false) {
    $b = New-Object System.Windows.Controls.TextBlock
    $b.Text = $t; $b.FontSize = $taille; $b.Foreground = $script:Principale.Resources[$couleur]; $b.TextWrapping = 'Wrap'
    if ($gras) { $b.FontWeight = 'SemiBold' }
    return $b
}
# 1.107.0 : les widgets que l'utilisateur de ce PC a choisis, comme son thème (réglages de la fenêtre Vision,
# veille.json : « wCaches » les masqués, « wOrdre » l'ordre). Sans choix : tout, l'heure d'abord, puis l'ordre de HA.
function ChoixWidgets {
    $c = @{ caches = @(); ordre = @() }
    try {
        $v = Get-Content $script:ThemeChemin -Raw -Encoding UTF8 | ConvertFrom-Json
        $c.caches = @(@(Prop $v 'wCaches' @()) | ForEach-Object { [string]$_ })
        $c.ordre = @(@(Prop $v 'wOrdre' @()) | ForEach-Object { [string]$_ })
    } catch { }
    return $c
}
function TrierWidgets($liste, $choix) {
    $i = 0
    $rangs = foreach ($w in @($liste)) {
        $id = [string](Prop $w 'id' '')
        if ($choix.caches -contains $id) { continue }
        $k = [array]::IndexOf([string[]]@($choix.ordre), $id)
        if ($k -lt 0) { $k = 1000 + $i }
        $i++
        [pscustomobject]@{ k = $k; w = $w }
    }
    return @(@($rangs | Sort-Object k | ForEach-Object { $_.w }) | Select-Object -First 5)
}
# Les widgets que Home Assistant donne à ce PC (id et titre), pour la liste des réglages de la fenêtre Vision.
function WidgetsVus {
    try {
        $vus = @(@(Prop $script:Etat 'widgets' @()) | Where-Object { [string](Prop $_ 'id' '') } | ForEach-Object { [ordered]@{ id = [string](Prop $_ 'id' ''); titre = [string](Prop $_ 'titre' '') } })
        $json = ConvertTo-Json -InputObject @($vus) -Compress
        $chemin = Join-Path (Split-Path $script:ThemeChemin -Parent) 'widgets_vus.json'
        $avant = ''
        if (Test-Path $chemin) { $avant = [IO.File]::ReadAllText($chemin) }
        if ($avant -ne $json) { [IO.File]::WriteAllText($chemin, $json, (New-Object Text.UTF8Encoding($false))) }
    } catch { }
}
function Widgets {
    $f = $script:Principale
    $p = $f.FindName('Widgets'); $p.Children.Clear()
    $script:ChoixW = ChoixWidgets
    WidgetsVus
    $liste = TrierWidgets (@([pscustomobject]@{ id = 'horloge' }) + @(Prop $script:Etat 'widgets' @())) $script:ChoixW
    # 1.118.0 : sous la vue de la pièce, une seule rangée de widgets tient.
    $script:LargeurDroite = 520
    if ($null -ne (Prop $script:Etat 'personne' $null)) { $script:LargeurDroite = 620; $liste = @($liste | Select-Object -First 2) }
    $f.FindName('ColonneDroite').Width = New-Object System.Windows.GridLength($script:LargeurDroite)
    $p.Width = $script:LargeurDroite + 16
    $script:WHeure = $null; $script:WDate = $null
    $n = $liste.Count
    for ($i = 0; $i -lt $n; $i++) {
        $w = $liste[$i]
        $b = New-Object System.Windows.Controls.Border
        $b.Style = $f.Resources['Verre']; $b.Margin = '0,0,16,16'
        $large = [double]$script:LargeurDroite
        $b.Width = $(if ($i -eq $n - 1 -and $n % 2 -eq 1) { $large } else { ($large - 16) / 2 })
        $pile = New-Object System.Windows.Controls.StackPanel
        if ([string](Prop $w 'id' '') -eq 'horloge') {
            $pile.Children.Add((TexteW (Txt 'verrou_ecran.maintenant') 16 'Texte2' $true)) | Out-Null
            $script:WHeure = TexteW '' 36 'Texte' $true; $script:WHeure.FontFamily = 'Segoe UI Variable Display, Segoe UI'
            $script:WDate = TexteW '' 17 'Texte2'
            $pile.Children.Add($script:WHeure) | Out-Null; $pile.Children.Add($script:WDate) | Out-Null
        } else {
            $pile.Children.Add((TexteW ([string](Prop $w 'titre' '')) 16 'Texte2' $true)) | Out-Null
            $v = TexteW ([string](Prop $w 'valeur' '')) 36 'Texte' $true; $v.FontFamily = 'Segoe UI Variable Display, Segoe UI'
            $pile.Children.Add($v) | Out-Null
            foreach ($l in @(Prop $w 'lignes' @())) { $pile.Children.Add((TexteW ([string][char]0x2022 + '  ' + [string]$l) 17 'Texte2')) | Out-Null }
        }
        $b.Child = $pile
        $p.Children.Add($b) | Out-Null
    }
}

# ------------------------------------------------------------------ 1.118.0 : la page de la personne
# Des onglets (sa pièce, à faire, devoirs, notes) avec ce que Home Assistant donne pour la personne de ce PC, et rien
# d'autre. La pièce est une suite d'images préparées à l'avance : la souris fait tourner la vue, sans calcul 3D ici.
$script:Page = 'piece'
$script:PageChoisie = $false
$script:LargeurDroite = 520
$script:QPossible = $false
$script:VueImages = @{}; $script:VueVersion = ''; $script:VueN = 0; $script:VueIndex = -1
$script:VuePinceau = $null; $script:VueTic = $null; $script:VuePas = 0; $script:VueSaisie = $null; $script:VueSigne = ''
# @@TOUR@@
function PagesDe($pers) {
    # Les onglets de cette personne : seulement ceux qui ont une source (pas de devoirs réglés, pas d'onglet).
    if ($null -eq $pers) { return @() }
    $piece = [string](Prop $pers 'piece' '')
    $nb = @(@(Prop $script:Etat 'taches' @()) | Where-Object { $_ }).Count
    $l = @(@{ id = 'piece'; nom = $(if ($piece) { $piece } else { Txt 'verrou_ecran.onglet_piece' }) })
    $l += @{ id = 'taches'; nom = (Txt 'verrou_ecran.taches') + $(if ($nb) { ' · ' + $nb } else { '' }) }
    if ($null -ne (Prop $pers 'devoirs' $null)) {
        $nd = @(@($pers.devoirs) | Where-Object { $_ -and -not [bool](Prop $_ 'fait' $false) }).Count
        $l += @{ id = 'devoirs'; nom = (Txt 'verrou_ecran.onglet_devoirs') + $(if ($nd) { ' · ' + $nd } else { '' }) }
    }
    if ($null -ne (Prop $pers 'notes' $null)) { $l += @{ id = 'notes'; nom = Txt 'verrou_ecran.onglet_notes' } }
    if ($null -ne (Prop $pers 'chauffage' $null) -or @(AppareilsDe $pers).Count) { $l += @{ id = 'commande'; nom = Txt 'espace.commande' } }
    return $l
}
# 1.121.0 : « Commande » : le chauffage de la pièce et ses appareils. L'écran dépose espace-*.json, l'agent le porte à
# Home Assistant, qui vérifie tout ; la réponse revient dans verrou.json.
$script:ConsigneVoulue = $null; $script:ConsigneA = [datetime]::MinValue; $script:ConsigneTic = $null
function AppareilsDe($pers) { return @(@(Prop $pers 'appareils' @()) | Where-Object { $_ -and [string]$_.genre -ne 'chauffage' }) }
function Degres($n) { return ([double]$n).ToString('0.0', [Globalization.CultureInfo]::CurrentCulture) + ' °' }
function EspaceDeposer([string]$geste, [string]$appareil = '', $valeur = $null) {
    $o = @{ t = [string][DateTime]::UtcNow.Ticks; geste = $geste }
    if ($appareil) { $o.appareil = $appareil }
    if ($null -ne $valeur) { $o.valeur = [double]$valeur }
    try { Set-Content -Path (Join-Path $Dossier ('espace-{0}.json' -f $o.t)) -Value ($o | ConvertTo-Json -Compress) -Encoding UTF8 } catch { }
}
function ConsigneBouger([double]$pas) {
    # Plusieurs appuis de suite ne font qu'un réglage : il part sept dixièmes de seconde après le dernier.
    $c = Prop (Prop $script:Etat 'personne' $null) 'chauffage' $null
    if ($null -eq $c -or -not [bool]$c.reglable) { return }
    $de = $(if ($null -ne $script:ConsigneVoulue) { $script:ConsigneVoulue } elseif ($null -ne $c.consigne) { [double]$c.consigne } else { [double]$c.prevu })
    $script:ConsigneVoulue = [math]::Max([double]$c.min, [math]::Min([double]$c.max, [double]$de + $pas))
    $script:ConsigneA = Get-Date
    if ($null -eq $script:ConsigneTic) {
        $script:ConsigneTic = New-Object System.Windows.Threading.DispatcherTimer
        $script:ConsigneTic.Interval = [TimeSpan]::FromMilliseconds(700)
        $script:ConsigneTic.Add_Tick({ $script:ConsigneTic.Stop(); if ($null -ne $script:ConsigneVoulue) { EspaceDeposer 'consigne' '' $script:ConsigneVoulue } })
    }
    $script:ConsigneTic.Stop(); $script:ConsigneTic.Start()
    PagePersonne
}
function BoutonGeste([string]$texte, $tag, [double]$largeur = 0) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $script:Principale.Resources['Bouton2']; $b.Height = 48; $b.Margin = '0,0,8,8'; $b.Tag = $tag
    if ($largeur) { $b.Width = $largeur }
    $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $texte; $t.FontSize = 18; $t.Margin = '16,0'
    $b.Content = $t
    return $b
}
function PageCommande($pile, $pers) {
    $r = Prop $script:Etat 'espace_retour' $null
    if ($null -ne $r -and -not [bool]$r.ok -and [string]$r.texte) { LigneTexte $pile ([string]$r.texte) 17 'Rouge' $false '0,0,0,10' }
    $c = Prop $pers 'chauffage' $null
    if ($null -ne $c) {
        if ($null -ne $script:ConsigneVoulue -and ([double]$script:ConsigneVoulue -eq [double]$c.consigne -or ((Get-Date) - $script:ConsigneA).TotalSeconds -gt 20)) { $script:ConsigneVoulue = $null }
        $v = $(if ($null -ne $script:ConsigneVoulue) { $script:ConsigneVoulue } else { $c.consigne })
        LigneTexte $pile (Txt 'espace.chauffage') 20 'Texte' $true
        $rang = New-Object System.Windows.Controls.StackPanel; $rang.Orientation = 'Horizontal'; $rang.Margin = '0,8,0,4'
        $moins = BoutonGeste ([string][char]0x2212) (-0.5) 64; $plus = BoutonGeste '+' 0.5 64
        $moins.IsEnabled = [bool]$c.reglable -and ($null -eq $v -or [double]$v -gt [double]$c.min)
        $plus.IsEnabled = [bool]$c.reglable -and ($null -eq $v -or [double]$v -lt [double]$c.max)
        foreach ($b in $moins, $plus) { $b.Add_Click({ param($s, $e) ConsigneBouger ([double]$s.Tag) }) }
        $t = TexteW $(if ($null -ne $v) { Degres $v } else { [string][char]0x2013 }) 36 'Or' $true; $t.Width = 130; $t.TextAlignment = 'Center'
        $rang.Children.Add($moins) | Out-Null; $rang.Children.Add($t) | Out-Null; $rang.Children.Add($plus) | Out-Null
        $pile.Children.Add($rang) | Out-Null
        $aide = [string]$c.raison
        if ([bool]$c.reglable) { $aide = Txt 'espace.prevu' @{ n = (Degres $c.prevu); min = (Degres $c.min); max = (Degres $c.max) } }
        LigneTexte $pile $aide 16 'Texte2' $false '0,0,0,8'
    }
    foreach ($a in @(AppareilsDe $pers)) {
        LigneTexte $pile ([string]$a.nom) 20 'Texte' $true '0,14,0,0'
        $etat = $(if ([string]$a.raison) { [string]$a.raison } elseif ([bool]$a.allume) { Txt 'espace.allume' } else { Txt 'espace.eteint' })
        LigneTexte $pile $etat 16 'Texte2' $false '0,2,0,8'
        # La télécommande : des rangées, chacune avec les seuls gestes que l'appareil accepte en ce moment.
        # Le son se range à droite des flèches : tout tient sans faire défiler la page.
        $croix = @($a.gestes) -contains 'ok'
        $rangees = $(if ($croix) { @(@('allumer', 'eteindre'), @('haut', 'plus'), @('gauche', 'ok', 'droite', 'muet'), @('bas', 'moins'), @('retour', 'accueil', 'lecture'), @('precedent', 'suivant')) }
            else { @(@('allumer', 'eteindre'), @('precedent', 'lecture', 'suivant'), @('moins', 'muet', 'plus')) })
        foreach ($rangee in $rangees) {
            $la = @($rangee | Where-Object { @($a.gestes) -contains $_ })
            if (-not $la.Count) { continue }
            $rang = New-Object System.Windows.Controls.StackPanel; $rang.Orientation = 'Horizontal'
            $fleches = @{ haut = [char]0x25B2; bas = [char]0x25BC; gauche = [char]0x25C0; droite = [char]0x25B6 }
            if ('haut', 'bas' -contains $la[0]) { $rang.Margin = '80,0,0,0' }
            foreach ($g in $la) {
                $b = BoutonGeste $(if ($fleches[$g]) { [string]$fleches[$g] } else { Txt ('espace.g_' + $g) }) @($g, [string]$a.cle) $(if ($fleches[$g] -or $g -eq 'ok') { 72 } else { 0 })
                if ($croix -and 'plus', 'muet', 'moins' -contains $g) { $b.MinWidth = 104; $b.Margin = $(if ($g -eq 'muet') { '24,0,8,8' } else { '104,0,8,8' }) }
                $b.Add_Click({ param($s, $e) EspaceDeposer ([string]$s.Tag[0]) ([string]$s.Tag[1]) })
                $rang.Children.Add($b) | Out-Null
            }
            $pile.Children.Add($rang) | Out-Null
        }
    }
}
function JourDe([string]$iso) {
    $d = [datetime]::ParseExact($iso, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $n = ($d - (Get-Date).Date).Days
    if ($n -eq 0) { return (Txt 'verrou_ecran.aujourdhui') }
    if ($n -eq 1) { return (Txt 'verrou_ecran.demain') }
    return $d.ToString('dddd d MMMM')
}
function LigneTexte($pile, [string]$t, [double]$taille, [string]$couleur, [bool]$gras = $false, [string]$marge = '0') {
    $b = TexteW $t $taille $couleur $gras; $b.Margin = $marge
    $pile.Children.Add($b) | Out-Null
}
function PageDevoirs($pile, $liste) {
    if ($liste.Count -eq 0) { LigneTexte $pile (Txt 'verrou_ecran.devoirs_vide') 20 'Texte2'; return }
    $jour = ''
    foreach ($d in $liste) {
        if ([string]$d.date -ne $jour) { LigneTexte $pile (JourDe ([string]$d.date)) 17 'Or' $true $(if ($jour) { '0,18,0,2' } else { '0,0,0,2' }); $jour = [string]$d.date }
        $fait = [bool](Prop $d 'fait' $false)
        LigneTexte $pile ([string]$d.matiere + $(if ($fait) { '  ' + [char]0x2713 + ' ' + (Txt 'verrou_ecran.devoir_fait') } else { '' })) 20 $(if ($fait) { 'Vert' } else { 'Texte' }) $true '0,8,0,0'
        if ([string]$d.texte) { LigneTexte $pile ([string]$d.texte) 17 'Texte2' $false '0,2,0,0' }
    }
}
function PageNotes($pile, $notes) {
    $m = Prop $notes 'moyenne' $null
    if ($null -ne $m) {
        LigneTexte $pile (Txt 'verrou_ecran.moyenne') 17 'Texte2' $true
        LigneTexte $pile (([double]$m).ToString('0.0', [Globalization.CultureInfo]::CurrentCulture)) 48 'Or' $true '0,0,0,10'
    }
    $liste = @(@(Prop $notes 'liste' @()) | Where-Object { $_ })
    if ($liste.Count -eq 0) { LigneTexte $pile (Txt 'verrou_ecran.notes_vide') 20 'Texte2'; return }
    foreach ($n in $liste) {
        $rang = New-Object System.Windows.Controls.DockPanel; $rang.Margin = '0,8,0,4'
        $v = TexteW ([string]$n.note) 24 'Texte' $true; $v.VerticalAlignment = 'Center'; $v.Margin = '16,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($v, 'Right'); $rang.Children.Add($v) | Out-Null
        $g = New-Object System.Windows.Controls.StackPanel
        LigneTexte $g ([string]$n.matiere) 20 'Texte' $true
        $bas = @(JourDe ([string]$n.date))
        if ([string]$n.classe) { $bas += (Txt 'verrou_ecran.classe' @{ n = [string]$n.classe }) }
        if ([string]$n.sujet) { $bas += [string]$n.sujet }
        LigneTexte $g ($bas -join ' · ') 16 'Texte2'
        $rang.Children.Add($g) | Out-Null
        $pile.Children.Add($rang) | Out-Null
    }
}
function PagePersonne {
    # Refaite quand verrou.json change, ou au clic sur un onglet.
    $f = $script:Principale
    $pers = Prop $script:Etat 'personne' $null
    $pages = @(PagesDe $pers)
    $barre = $f.FindName('Onglets')
    $barre.Visibility = $(if ($pages.Count) { 'Visible' } else { 'Collapsed' })
    # Avec des onglets, la colonne part du haut : ils ne bougent pas d'une page à l'autre.
    $pileD = $f.FindName('PileDroite')
    $pileD.VerticalAlignment = $(if ($pages.Count) { 'Top' } else { 'Center' }); $pileD.Margin = $(if ($pages.Count) { '0,24,0,0' } else { '0' })
    if (-not $pages.Count) {
        foreach ($n in 'CarteVue', 'CarteQuestions', 'CarteListe') { $f.FindName($n).Visibility = 'Collapsed' }
        $f.FindName('Widgets').Visibility = 'Visible'; $script:Page = ''
        return
    }
    # Fermé par une tâche : l'écran s'ouvre sur elle, tant que la personne n'a pas choisi un onglet.
    if (-not $script:PageChoisie) { $script:Page = $(if ([bool](Prop $script:Etat 'tache' $false)) { 'taches' } else { 'piece' }) }
    if (@($pages | ForEach-Object { $_.id }) -notcontains $script:Page) { $script:Page = 'piece' }
    $barre.Children.Clear()
    foreach ($pg in $pages) {
        $t = Puce $barre ([string]$pg.nom) ([string]$pg.id) { param($v) $script:Page = [string]$v; $script:PageChoisie = $true; PagePersonne; Rafraichir; if ($v -eq 'piece') { VueBalancer } }
        $t.IsChecked = ([string]$pg.id -eq $script:Page); $t.Margin = '0,0,10,10'
    }
    $surPiece = ($script:Page -eq 'piece')
    VueCharger (Prop $pers 'vue' $null)
    if ($script:VueIndex -ge 0) { VuePoser $script:VueIndex }
    $temp = Prop $pers 'temperature' $null
    $f.FindName('VueNom').Text = [string](Prop $pers 'prenom' '')
    $f.FindName('VueTemperature').Text = $(if ($null -ne $temp) { ([double]$temp.valeur).ToString('0.0', [Globalization.CultureInfo]::CurrentCulture) + ' ' + [string]$temp.unite } else { '' })
    $f.FindName('CarteVue').Visibility = $(if ($surPiece -and ($script:VueN -gt 0 -or $null -ne $temp)) { 'Visible' } else { 'Collapsed' })
    $f.FindName('CarteVue').Height = $(if ($script:VueN -gt 0) { 360 } else { 84 })
    $f.FindName('VueAide').Visibility = $(if ($script:VueN -gt 1) { 'Visible' } else { 'Collapsed' })
    # Les questions sont là, sous la pièce ; elles ne partent qu'au clic, car chaque question a un temps limité.
    $f.FindName('CarteQuestions').Visibility = $(if ($surPiece -and $script:QPossible) { 'Visible' } else { 'Collapsed' })
    $f.FindName('BoutonQuestions').Visibility = 'Collapsed'; $f.FindName('QuestionsAide').Visibility = 'Collapsed'
    $f.FindName('Widgets').Visibility = $(if ($surPiece) { 'Visible' } else { 'Collapsed' })
    $pile = $f.FindName('PageListe')
    $liste = @('devoirs', 'notes', 'commande') -contains $script:Page
    $sansTache = ($script:Page -eq 'taches' -and @(@(Prop $script:Etat 'taches' @()) | Where-Object { $_ }).Count -eq 0)
    $f.FindName('CarteListe').Visibility = $(if ($liste -or $sansTache) { 'Visible' } else { 'Collapsed' })
    $f.FindName('CarteListe').Height = [double]::NaN; $f.FindName('CarteListe').MaxHeight = 600
    $pile.Children.Clear()
    if ($script:Page -eq 'devoirs') { PageDevoirs $pile @(@($pers.devoirs) | Where-Object { $_ }) }
    elseif ($script:Page -eq 'notes') { PageNotes $pile $pers.notes }
    elseif ($script:Page -eq 'commande') { PageCommande $pile $pers }
    elseif ($sansTache) { LigneTexte $pile (Txt 'verrou_ecran.taches_vide') 20 'Texte2' }
}
function VuePoser([int]$i) {
    # 1.127.0 : un tour complet boucle, et ce qui est allumé dans la pièce l'est aussi sur l'image.
    $i = $(if ($null -ne $script:Tour) { TourBoucle $i $script:VueN } else { [math]::Max(0, [math]::Min($script:VueN - 1, $i)) })
    $allumes = @(@(Prop (Prop $script:Etat 'personne' $null) 'allumes' @()) | Where-Object { $_ })
    $signe = "$i " + ($allumes -join ' ')
    if ($signe -eq $script:VueSigne -or -not $script:VueImages.ContainsKey($i)) { return }
    $script:VueIndex = $i; $script:VueSigne = $signe
    $script:VuePinceau.ImageSource = TourSource $i $allumes $script:VueImages[$i]
}
function VueCharger($vue) {
    # Une image toutes les 40 ms, celle du milieu d'abord : l'écran ne se fige pas pendant la lecture.
    if ($null -eq $vue -or -not [bool](Prop $vue 'prete' $false)) { return }
    $version = [string](Prop $vue 'version' '')
    if ($version -eq $script:VueVersion) { return }
    $script:VueVersion = $version; $script:VueN = [int](Prop $vue 'images' 0); $script:VueImages = @{}; $script:VueIndex = -1; $script:VueSigne = ''
    if ($script:VueN -le 0) { return }
    $tour = TourLire $vue
    $script:VuePinceau = New-Object System.Windows.Media.ImageBrush
    $script:VuePinceau.Stretch = 'UniformToFill'
    $script:Principale.FindName('CarteVue').Background = $script:VuePinceau
    $milieu = $(if ($null -ne $tour) { 0 } else { [int][math]::Floor($script:VueN / 2) })
    $script:VueReste = New-Object System.Collections.Queue
    foreach ($i in (0..($script:VueN - 1) | Sort-Object { [math]::Abs($_ - $milieu) })) { $script:VueReste.Enqueue([int]$i) }
    if ($null -ne $script:VueTic) { $script:VueTic.Stop() }
    $script:VueTic = New-Object System.Windows.Threading.DispatcherTimer
    $script:VueTic.Interval = [TimeSpan]::FromMilliseconds(40)
    $script:VueTic.Add_Tick({
        if ($script:VueReste.Count -eq 0) { $script:VueTic.Stop(); VueBalancer; return }
        $i = [int]$script:VueReste.Dequeue()
        try {
            $o = [Convert]::FromBase64String([IO.File]::ReadAllText((Join-Path $Dossier ('vue-{0:00}.txt' -f $i))).Trim())
            $bi = New-Object System.Windows.Media.Imaging.BitmapImage
            $bi.BeginInit(); $bi.CacheOption = 'OnLoad'
            if ($script:Leger -and $script:Pixels -le 8000000) { $bi.DecodePixelWidth = 640 }
            $bi.StreamSource = New-Object System.IO.MemoryStream(, $o); $bi.EndInit(); $bi.Freeze()
            $script:VueImages[$i] = $bi
            if ($script:VueIndex -lt 0) { VuePoser $i }
        } catch { }
    })
    $script:VueTic.Start()
}
function VueBalancer {
    # La pièce tourne une fois d'elle-même, puis s'arrête : au repos, elle ne coûte rien.
    if ($script:VueN -lt 2 -or ($null -ne $script:VueReste -and $script:VueReste.Count -gt 0)) { return }
    if ($null -ne $script:VueTic) { $script:VueTic.Stop() }
    $script:VuePas = 0
    $script:VueTic = New-Object System.Windows.Threading.DispatcherTimer
    $script:VueTic.Interval = [TimeSpan]::FromMilliseconds($(if ($null -ne $script:Tour) { 140 } else { 70 }))
    $script:VueTic.Add_Tick({
        $script:VuePas++
        if ($null -ne $script:Tour) {
            VuePoser $script:VuePas
            if ($script:VuePas -ge $script:VueN -or $script:Page -ne 'piece') { $script:VueTic.Stop() }
            return
        }
        $m = ($script:VueN - 1) / 2.0
        VuePoser ([int][math]::Round($m + $m * [math]::Sin(2 * [math]::PI * $script:VuePas / 110.0)))
        if ($script:VuePas -ge 110 -or $script:Page -ne 'piece') { $script:VueTic.Stop() }
    })
    $script:VueTic.Start()
}
function VueBrancher {
    $c = $script:Principale.FindName('CarteVue')
    $c.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($script:VueN -lt 2 -or $script:VueReste.Count -gt 0) { return }
        $script:VueTic.Stop()
        $script:VueSaisie = @($e.GetPosition($s).X, [math]::Max(0, $script:VueIndex)); [void]$s.CaptureMouse()
    })
    $c.Add_MouseMove({
        param($s, $e)
        if ($null -eq $script:VueSaisie) { return }
        VuePoser ([int][math]::Round($script:VueSaisie[1] - ($e.GetPosition($s).X - $script:VueSaisie[0]) / $(if ($null -ne $script:Tour) { 24.0 } else { 18.0 })))
    })
    $c.Add_MouseLeftButtonUp({ param($s, $e) $script:VueSaisie = $null; $s.ReleaseMouseCapture() })
    $c.Add_LostMouseCapture({ $script:VueSaisie = $null })
}

# 1.100.0 : les autres écrans disent la même chose que l'écran principal (titre, raison, heure de réouverture), dans
# le même thème ; la demande de temps et le code restent sur l'écran principal.
function RemplirAutre($a) {
    $p = $script:Principale
    $a.FindName('Titre').Text = $p.FindName('Titre').Text
    $a.FindName('Horloge').Text = $p.FindName('Heure').Text
    foreach ($n in 'Motif', 'ReouvertureTexte', 'ReouvertureHeure', 'ReouvertureDans', 'TachesTitre', 'TachesListe') {
        $de = $p.FindName($n); $vers = $a.FindName($n)
        $vers.Text = $de.Text; $vers.Visibility = $de.Visibility
    }
    $a.FindName('TachesListe').Visibility = 'Visible'  # 1.117.0 : les boutons restent sur l'écran principal
    $a.FindName('CarteTaches').Visibility = $(if ($script:TachesAilleurs) { 'Visible' } else { 'Collapsed' })
    $a.FindName('ReouvertureTexte').Margin = $(if ($p.FindName('ReouvertureHeure').Visibility -eq 'Visible') { '0,0,18,14' } else { '0' })
}

# 1.117.0 : « Tâche faite ». L'écran dépose tache-*.json, l'agent le porte à Home Assistant, qui coche la tâche ou demande
# l'accord d'un Décideur. Les lignes ne sont refaites que si quelque chose change (l'écran se relit chaque seconde).
$script:TachesVues = ''; $script:TachesEnvoi = @{}; $script:TachesAilleurs = $false
# 1.124.0 : ce que la tâche fait gagner ou perdre (Home Assistant 2.5.12.103) : « +15 min / −5 min », ou rien.
function TacheMinutes($d) {
    $m = @()
    if ([int](Prop $d 'gain' 0) -gt 0) { $m += '+{0} min' -f [int](Prop $d 'gain' 0) }
    if ([int](Prop $d 'perte' 0) -gt 0) { $m += '{0}{1} min' -f [char]0x2212, [int](Prop $d 'perte' 0) }
    return ($m -join ' / ')
}
function TachesMontrer($detail) {
    $f = $script:Principale
    $pile = $f.FindName('TachesBoutons')
    $f.FindName('TachesListe').Visibility = $(if ($detail.Count -gt 0) { 'Collapsed' } else { 'Visible' })
    $pile.Visibility = $(if ($detail.Count -gt 0) { 'Visible' } else { 'Collapsed' })
    $r = Prop $script:Etat 'tache_retour' $null
    if ($null -ne $r) { $script:TachesEnvoi.Remove([string](Prop $r 't' '')) }
    foreach ($id in @($script:TachesEnvoi.Keys)) { if (((Get-Date) - $script:TachesEnvoi[$id]).TotalSeconds -gt 30) { $script:TachesEnvoi.Remove($id) } }
    $retour = $f.FindName('TachesRetour')
    $retour.Text = [string](Prop $r 'texte' '')
    $retour.Visibility = $(if ($retour.Text) { 'Visible' } else { 'Collapsed' })
    $retour.Foreground = $f.Resources[$(if ([bool](Prop $r 'ok' $false)) { 'Vert' } else { 'Rouge' })]
    $vues = (@($detail | ForEach-Object { '{0}|{1}|{2}|{3}|{4}' -f $_.id, $_.texte, [bool](Prop $_ 'attente' $false), $script:TachesEnvoi.ContainsKey([string]$_.id), (TacheMinutes $_) }) -join "`n")
    if ($vues -eq $script:TachesVues) { return }
    $script:TachesVues = $vues
    $pile.Children.Clear()
    foreach ($d in $detail) {
        $id = [string]$d.id
        $ligne = New-Object System.Windows.Controls.DockPanel; $ligne.Margin = '0,6,0,6'
        if ([bool](Prop $d 'attente' $false) -or $script:TachesEnvoi.ContainsKey($id)) {
            $droite = TexteW (Txt $(if ([bool](Prop $d 'attente' $false)) { 'verrou_ecran.tache_attente' } else { 'verrou_ecran.tache_envoi' })) 17 'Or' $true
            $droite.MaxWidth = 170; $droite.TextAlignment = 'Right'
        } else {
            $droite = New-Object System.Windows.Controls.Button
            $droite.Style = $f.Resources['Bouton2']; $droite.MinHeight = 44; $droite.Tag = $id
            $t = New-Object System.Windows.Controls.TextBlock
            $t.Text = Txt 'verrou_ecran.tache_faite'; $t.FontSize = 18; $t.Margin = '18,8'
            $droite.Content = $t
            $droite.Add_Click({ param($s, $e) TacheFaite ([string]$s.Tag) })
        }
        $droite.VerticalAlignment = 'Center'; $droite.Margin = '14,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($droite, 'Right')
        $ligne.Children.Add($droite) | Out-Null
        $texte = TexteW ([string]$d.texte) 22 'Texte'; $texte.TextWrapping = 'Wrap'; $texte.VerticalAlignment = 'Center'
        $minutes = TacheMinutes $d
        if ($minutes) {
            $bloc = New-Object System.Windows.Controls.StackPanel; $bloc.VerticalAlignment = 'Center'
            $bloc.Children.Add($texte) | Out-Null
            $bloc.Children.Add((TexteW $minutes 16 'Or' $true)) | Out-Null
            $ligne.Children.Add($bloc) | Out-Null
        } else { $ligne.Children.Add($texte) | Out-Null }
        $pile.Children.Add($ligne) | Out-Null
    }
}
function TacheFaite([string]$id) {
    if (-not $id -or $script:TachesEnvoi.ContainsKey($id)) { return }
    try {
        Set-Content -Path (Join-Path $Dossier ('tache-{0}.json' -f [DateTime]::UtcNow.Ticks)) -Value (@{ tache = $id } | ConvertTo-Json -Compress) -Encoding UTF8
        $script:TachesEnvoi[$id] = Get-Date
    } catch { }
    Rafraichir
}

function Rafraichir {
    $f = $script:Principale
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    $heure = (Get-Date).ToString('t')
    $f.FindName('Heure').Text = $heure
    $motif = [string](Prop $script:Etat 'motif' '')
    $f.FindName('Motif').Text = $motif
    $f.FindName('Motif').Visibility = $(if ($motif) { 'Visible' } else { 'Collapsed' })
    # 1.101.0 : « À faire », les tâches de la maison (lecture seule).
    $taches = @(@(Prop $script:Etat 'taches' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ })
    $f.FindName('TachesTitre').Text = Txt 'verrou_ecran.taches'
    $f.FindName('TachesListe').Text = (($taches | ForEach-Object { [char]0x2022 + '  ' + $_ }) -join "`n")
    if ($null -eq $script:ChoixW) { $script:ChoixW = ChoixWidgets }
    # 1.117.0 : une tâche qui garde le PC fermé se montre toujours, même si la carte a été masquée dans les réglages.
    $detail = @(@(Prop $script:Etat 'taches_detail' @()) | Where-Object { $_ })
    $bloque = @($detail | Where-Object { [bool](Prop $_ 'bloque' $false) }).Count -gt 0
    $voirTaches = ($taches.Count -gt 0 -and ($bloque -or $script:ChoixW.caches -notcontains 'taches'))
    # 1.118.0 : avec la page de la personne, les tâches ont leur onglet.
    if ($script:Page) { $voirTaches = ($script:Page -eq 'taches' -and $taches.Count -gt 0) }
    $script:TachesAilleurs = ($taches.Count -gt 0 -and ($bloque -or $script:ChoixW.caches -notcontains 'taches'))
    $f.FindName('CarteTaches').Visibility = $(if ($voirTaches) { 'Visible' } else { 'Collapsed' })
    # L'autre écran n'a pas les boutons : sa liste dit aussi ce qui attend une validation.
    if ($detail.Count -gt 0) {
        $f.FindName('TachesListe').Text = (($detail | ForEach-Object {
            [char]0x2022 + '  ' + [string]$_.texte + $(if ([bool](Prop $_ 'attente' $false)) { ' (' + (Txt 'verrou_ecran.tache_attente') + ')' } else { '' })
        }) -join "`n")
    }
    TachesMontrer $detail
    $f.FindName('TachesNombre').Text = [string]$taches.Count
    if ($null -ne $script:WHeure) { $script:WHeure.Text = $heure; $script:WDate.Text = (Get-Date).ToString('dddd d MMMM') }
    $r = [double](Prop $script:Etat 'reouverture' 0)
    # La barre avance du début du blocage (vu par cet écran) jusqu'à la réouverture.
    if ($r -gt $maintenant) {
        $total = [math]::Max(60, $r - $script:DebutEpoch)
        # [double] partout : [math]::Min(1, 0.33) prend la surcharge entière et rend 0.
        $f.FindName('Progres').Width = 520.0 * [math]::Min([double]1, [math]::Max([double]0.02, [double]($maintenant - $script:DebutEpoch) / [double]$total))
        $f.FindName('ProgresFond').Visibility = 'Visible'
    } else { $f.FindName('ProgresFond').Visibility = 'Collapsed' }
    if ($r -gt $maintenant) {
        $f.FindName('ReouvertureTexte').Text = Txt 'verrou_ecran.reouverture'
        $f.FindName('ReouvertureHeure').Text = [string](Prop $script:Etat 'reouverture_texte' '')
        $f.FindName('ReouvertureDans').Text = Txt 'verrou_ecran.dans' @{ duree = (Duree ($r - $maintenant)) }
        $f.FindName('ReouvertureHeure').Visibility = 'Visible'; $f.FindName('ReouvertureDans').Visibility = 'Visible'
    } else {
        # 1.106.0 (décision de l'auteur) : sans heure de réouverture, Chrome reste ouvrable, avec le filtrage habituel.
        # 1.117.0 : fermé par une tâche : il s'ouvre quand elle est faite, et Chrome n'est pas proposé.
        $f.FindName('ReouvertureTexte').Text = Txt $(if ([bool](Prop $script:Etat 'tache' $false)) { 'verrou_ecran.tache_ouvre' } else { 'verrou_ecran.sans_reouverture' })
        $f.FindName('ReouvertureTexte').Margin = '0'
        $f.FindName('ReouvertureHeure').Visibility = 'Collapsed'; $f.FindName('ReouvertureDans').Visibility = 'Collapsed'
    }
    $f.FindName('BoutonChrome').Visibility = $(if ((ChromePermis) -and (CheminChrome)) { 'Visible' } else { 'Collapsed' })
    foreach ($a in $script:Fenetres) { if ($a -ne $f) { RemplirAutre $a } }
    # La demande en cours, ou l'attente avant de redemander, ou celle que l'on vient d'envoyer.
    $d = Prop $script:Etat 'demande' $null
    $texte = ''
    if ($null -ne $d) { $texte = Txt 'verrou_ecran.attente' @{ min = [int](Prop $d 'minutes' 0); heure = [string](Prop $d 'heure' '') } }
    elseif ([string](Prop $script:Etat 'redemander_texte' '')) { $texte = Txt 'verrou_ecran.redemander' @{ heure = [string](Prop $script:Etat 'redemander_texte' '') } }
    elseif (((Get-Date) - $script:EnvoiA).TotalSeconds -lt 90) { $texte = Txt 'verrou_ecran.envoyee' }
    $f.FindName('EtatDemandeTexte').Text = $texte
    $f.FindName('EtatDemande').Visibility = $(if ($texte) { 'Visible' } else { 'Collapsed' })
    $f.FindName('Envoyer').IsEnabled = (-not $texte -or $null -eq $d) -and -not [string](Prop $script:Etat 'redemander_texte' '') -and ((Get-Date) - $script:EnvoiA).TotalSeconds -ge 20
    # La réponse au code, déposée par l'agent (texte déjà dans la bonne langue).
    $c = Prop $script:Etat 'code' $null
    $note = $f.FindName('CodeNote')
    if ($null -ne $c -and [string](Prop $c 'texte' '')) {
        $note.Text = [string]$c.texte
        $note.Foreground = $script:Principale.Resources[$(if ([bool](Prop $c 'ok' $false)) { 'Vert' } else { 'Rouge' })]
        $note.Visibility = 'Visible'
    } elseif (((Get-Date) - $script:CodeA).TotalSeconds -lt 30) {
        $note.Text = [string](Prop (Prop $script:Etat 'textes' $null) 'code.verification' '')
        $note.Foreground = $script:Principale.Resources['Texte2']; $note.Visibility = 'Visible'
    } else { $note.Visibility = 'Collapsed' }
}

function Envoyer {
    $f = $script:Principale
    $m = $script:ChoixTemps
    if ($m -le 0) { $n = 0; [void][int]::TryParse(([string]$f.FindName('AutreMinutes').Text).Trim(), [ref]$n); $m = $n }
    if ($m -le 0) { [void]$f.FindName('AutreMinutes').Focus(); return }
    $m = [math]::Min(240, [math]::Max(5, $m))
    $motif = ([string]$f.FindName('MotifDemande').Text).Trim()
    try {
        $json = @{ genre = 'temps'; minutes = $m; motif = $motif } | ConvertTo-Json -Compress
        Set-Content -Path (Join-Path $Dossier ('demande-{0}.json' -f [DateTime]::UtcNow.Ticks)) -Value $json -Encoding UTF8
        $script:EnvoiA = Get-Date
        $f.FindName('MotifDemande').Text = ''
        $f.FindName('Demande').Visibility = 'Collapsed'
    } catch { }
    Rafraichir
}
function OuvrirCode {
    # 1.101.0 : l'écran de blocage n'ouvre plus le PC par le code de gestion (carte cachée) ; rien ne part.
    return
    $pb = $script:Principale.FindName('Code')
    $code = $pb.Password; $pb.Clear()
    if (-not $code -or ((Get-Date) - $script:CodeA).TotalSeconds -lt 15) { return }
    try {
        CodeFichier ((@{ ouvrir = [int]$script:ChoixOuvrir; code = $code } | ConvertTo-Json -Compress))
        $script:CodeA = Get-Date
    } catch { }
    $code = $null
    Rafraichir
}

# 1.102.0 : questions bonus. L'écran dépose question-*.json, l'agent répond dans questions-retour.json (Home Assistant
# tire les questions et corrige ; la bonne réponse n'arrive ici qu'après correction).
$script:QChemin = Join-Path $Dossier 'questions-retour.json'
$script:QAttendu = ''; $script:QJeton = ''; $script:QDepuis = [datetime]::MinValue; $script:QFini = $false
# 1.114.0 (demande de l'auteur) : un temps limité par question (« limite », 30 à 10 s, donné par Home Assistant). Le
# compte à rebours part après « lecture » s (le temps de lire la correction d'avant) ; à zéro, la question part vide et
# compte comme fausse. Home Assistant vérifie lui-même le temps (avec une marge) : l'heure du PC n'y change rien.
$script:QChronoDebut = $null; $script:QChronoFin = $null; $script:QChronoLimite = 0; $script:QVides = 0
function QChronoPoser($q) {
    $f = $script:Principale
    $limite = [int](Prop $q 'limite' 0)
    if ($limite -le 0) { QChronoArreter; return }
    $script:QChronoLimite = $limite
    $script:QChronoDebut = (Get-Date).AddSeconds([int](Prop $q 'lecture' 0))
    $script:QChronoFin = $script:QChronoDebut.AddSeconds($limite)
    $f.FindName('QChronoCadre').Visibility = 'Visible'
    QChronoTour
}
function QChronoArreter {
    $script:QChronoDebut = $null; $script:QChronoFin = $null
    try { $script:Principale.FindName('QChronoCadre').Visibility = 'Collapsed' } catch { }
}
function QChronoTour {
    if ($null -eq $script:QChronoFin -or -not $script:QJeton -or $script:QAttendu) { return }
    $f = $script:Principale
    $maintenant = Get-Date
    $reste = [Math]::Max(0.0, ($script:QChronoFin - $maintenant).TotalSeconds)
    if ($maintenant -lt $script:QChronoDebut) { $reste = [double]$script:QChronoLimite }
    $f.FindName('QChronoBarre').Value = [int](1000 * $reste / [Math]::Max(1, $script:QChronoLimite))
    $f.FindName('QChrono').Text = ('{0} s' -f [int][Math]::Ceiling($reste))
    $f.FindName('QChrono').Foreground = $f.Resources[$(if ($reste -le 5) { 'Rouge' } else { 'Texte2' })]
    $f.FindName('QChronoBarre').Foreground = $f.Resources[$(if ($reste -le 5) { 'Rouge' } else { 'Or' })]
    if ($reste -le 0) {
        $jeton = $script:QJeton
        QChronoArreter
        # 1.118.0 : deux questions de suite sans réponse, personne n'est là : la série se met en pause au lieu de
        # compter des fautes toute seule (l'écran reste souvent ouvert des heures).
        $script:QVides++
        if ($script:QVides -ge 2) {
            $script:QVides = 0; $script:QJeton = ''
            $f.FindName('Questions').Visibility = 'Collapsed'
            $f.FindName('CarteQuestionsAide').Text = Txt 'verrou_ecran.questions_pause'
            return
        }
        QDeposer @{ op = 'repondre'; jeton = $jeton; reponse = '' }
    }
}
function QDeposer([hashtable]$corps) {
    $t = [string][DateTime]::UtcNow.Ticks
    $corps['t'] = $t
    try {
        Set-Content -Path (Join-Path $Dossier ('question-{0}.json' -f $t)) -Value ($corps | ConvertTo-Json -Compress) -Encoding UTF8
        $script:QAttendu = $t; $script:QDepuis = Get-Date
        $f = $script:Principale
        $f.FindName('QValider').IsEnabled = $false; $f.FindName('QChoix').IsEnabled = $false
        $f.FindName('QRetour').Foreground = $f.Resources['Texte2']
        if ($corps['op'] -ne 'repondre') { $f.FindName('QRetour').Text = Txt 'verrou_ecran.questions_attente' }
    } catch { }
}
function QOuvrir {
    $f = $script:Principale
    $script:QFini = $false; $script:QJeton = ''; $script:QVides = 0
    $f.FindName('QTexte').Text = ''; $f.FindName('QProgres').Text = ''; $f.FindName('QReponse').Text = ''
    QMontrer $null
    $f.FindName('Questions').Visibility = 'Visible'
    QDeposer @{ op = 'commencer' }
}
function QChoisir([string]$choix) {
    if (-not $choix -or -not $script:QJeton -or $script:QAttendu) { return }
    $script:QVides = 0
    QDeposer @{ op = 'repondre'; jeton = $script:QJeton; reponse = $choix }
}
function QMontrer($q) {
    # 1.104.0 : une question de calcul (« 7 × 8 = ? ») se tape ; un QCM se choisit par boutons ; une image l'illustre.
    $f = $script:Principale
    $theme = [string](Prop $q 'theme' '')
    $f.FindName('QTheme').Text = $theme
    $f.FindName('QTheme').Visibility = $(if ($theme) { 'Visible' } else { 'Collapsed' })
    # 1.115.0 (demande de l'auteur) : la notion à côté de la question (une règle, une formule), tant que Home
    # Assistant juge qu'elle n'est pas acquise ; jamais la réponse. 1.116.0 : à droite, avec son illustration.
    $aide = ([string](Prop $q 'aide' '')).Trim()
    $f.FindName('QAide').Text = $(if ($aide) { [char]::ConvertFromUtf32(0x1F4A1) + ' ' + $aide } else { '' })
    $f.FindName('QCadreAide').Visibility = $(if ($aide) { 'Visible' } else { 'Collapsed' })
    $f.FindName('QCadreAideImage').Visibility = 'Collapsed'; $f.FindName('QAideImage').Source = $null
    $b64a = [string](Prop $q 'aide_image' '')
    if ($aide -and $b64a) {
        try {
            $fluxA = New-Object System.IO.MemoryStream(, [Convert]::FromBase64String($b64a))
            $biA = New-Object System.Windows.Media.Imaging.BitmapImage
            $biA.BeginInit(); $biA.CacheOption = 'OnLoad'; $biA.StreamSource = $fluxA; $biA.EndInit(); $biA.Freeze()
            $f.FindName('QAideImage').Source = $biA; $f.FindName('QCadreAideImage').Visibility = 'Visible'
        } catch { }
    }
    $cadre = $f.FindName('QCadreImage'); $cadre.Visibility = 'Collapsed'; $f.FindName('QImage').Source = $null
    $b64 = [string](Prop $q 'image' '')
    if ($b64) {
        try {
            $flux = New-Object System.IO.MemoryStream(, [Convert]::FromBase64String($b64))
            $bi = New-Object System.Windows.Media.Imaging.BitmapImage
            $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = $flux; $bi.EndInit(); $bi.Freeze()
            $f.FindName('QImage').Source = $bi; $cadre.Visibility = 'Visible'
        } catch { }
    }
    $grille = $f.FindName('QChoix'); $grille.Children.Clear()
    $choix = @(Prop $q 'choix' @() | Where-Object { [string]$_ })
    if ($choix.Count -gt 0) {
        $grille.Columns = $(if ($choix.Count -le 2 -or (@($choix | Where-Object { ([string]$_).Length -gt 26 }).Count -gt 0)) { 1 } else { 2 })
        foreach ($c in $choix) {
            $b = New-Object System.Windows.Controls.Button
            $b.Style = $f.Resources['Bouton2']; $b.MinHeight = 58; $b.Margin = '6'; $b.FontSize = 22; $b.Tag = [string]$c
            $t = New-Object System.Windows.Controls.TextBlock
            $t.Text = [string]$c; $t.TextWrapping = 'Wrap'; $t.TextAlignment = 'Center'; $t.Margin = '16,8'
            $b.Content = $t
            $b.Add_Click({ param($s, $e) QChoisir ([string]$s.Tag) })
            $grille.Children.Add($b) | Out-Null
        }
        $grille.Visibility = 'Visible'; $grille.IsEnabled = $true
        $f.FindName('QSaisie').Visibility = 'Collapsed'; $f.FindName('QValider').Visibility = 'Collapsed'
        [void]$grille.Children[0].Focus()
    } else {
        $grille.Visibility = 'Collapsed'
        $f.FindName('QSaisie').Visibility = 'Visible'; $f.FindName('QValider').Visibility = 'Visible'
    }
}
function QValider {
    $f = $script:Principale
    $rep = ([string]$f.FindName('QReponse').Text).Trim()
    if (-not $rep -or -not $script:QJeton -or $script:QAttendu) { return }
    $script:QVides = 0
    QDeposer @{ op = 'repondre'; jeton = $script:QJeton; reponse = $rep }
}
function QTour {
    if (-not $script:QAttendu) { return }
    $f = $script:Principale
    $r = $null
    try { $r = Get-Content -LiteralPath $script:QChemin -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
    if ($null -eq $r -or [string](Prop $r 't' '') -ne $script:QAttendu) {
        if (((Get-Date) - $script:QDepuis).TotalSeconds -gt 20) {
            $script:QAttendu = ''
            $f.FindName('QRetour').Text = Txt 'verrou_ecran.questions_injoignable'
            $f.FindName('QValider').IsEnabled = [bool]$script:QJeton; $f.FindName('QChoix').IsEnabled = [bool]$script:QJeton
        }
        return
    }
    $script:QAttendu = ''
    $retour = $f.FindName('QRetour')
    if ([bool](Prop $r 'reseau' $false)) { $retour.Text = Txt 'verrou_ecran.questions_injoignable'; $f.FindName('QValider').IsEnabled = [bool]$script:QJeton; $f.FindName('QChoix').IsEnabled = [bool]$script:QJeton; return }
    $x = Prop $r 'r' $null
    $erreur = [string](Prop $x 'error' '')
    if ($erreur -eq 'jeton') { QDeposer @{ op = 'commencer' }; return }
    $texte = ''; $couleur = 'Texte2'
    if ($x.PSObject.Properties['juste']) {
        if ([bool]$x.juste) { $texte = Txt 'verrou_ecran.questions_juste'; $couleur = 'Vert' }
        else { $texte = Txt 'verrou_ecran.questions_faux' @{ reponse = [string](Prop $x 'attendu' '') }; $couleur = 'Rouge' }
    }
    if ([string](Prop $x 'retour' '')) { $texte = [string]$x.retour }
    # 1.109.0 (retour de l'auteur) : la correction dit pourquoi (champ « explication » de la question, s'il existe).
    $explication = ([string](Prop $x 'explication' '')).Trim()
    if ($explication) { $texte = $(if ($texte) { $texte + "`n" + $explication } else { $explication }) }
    $s = Prop $x 'serie' $null
    $q = Prop $s 'question' $null
    if ($null -ne $q -and -not [string](Prop $x 'fin' '') -and -not $erreur) {
        $script:QJeton = [string](Prop $q 'jeton' '')
        $enonce = [string](Prop $q 'texte' '')
        # Un calcul (« 7 × 8 ») reçoit « = ? » ; une phrase reste telle quelle, en plus petit si elle est longue.
        if ($enonce -match '^[\s\d+\-\u2212\u00d7x*\u00f7/:().,]+$') { $enonce += ' = ?' }
        $f.FindName('QTexte').Text = $enonce
        $f.FindName('QTexte').FontSize = $(if ($enonce.Length -le 18) { 54 } elseif ($enonce.Length -le 60) { 32 } else { 26 })
        $progres = [string](Prop $s 'progres' '')
        if (-not $progres) { $progres = Txt 'verrou_ecran.questions_progres' @{ n = [int](Prop $s 'bonnes' 0); total = [int](Prop $s 'objectif' 10); e = [int](Prop $s 'erreurs' 0); emax = [int](Prop $s 'erreurs_max' 3) } }
        $f.FindName('QProgres').Text = $progres
        QMontrer $q
        $f.FindName('QReponse').Text = ''; $f.FindName('QReponse').IsEnabled = $true; $f.FindName('QValider').IsEnabled = $true
        if ($f.FindName('QSaisie').Visibility -eq 'Visible') { [void]$f.FindName('QReponse').Focus() }
        QChronoPoser $q
    } elseif ($erreur -eq 'trop_vite') {
        $f.FindName('QValider').IsEnabled = $true; $f.FindName('QChoix').IsEnabled = $true
    } else {
        # Série finie (gagnée, perdue) ou refusée : plus de question.
        $script:QJeton = ''; $script:QFini = $true
        QChronoArreter
        QMontrer $null; $f.FindName('QChoix').Visibility = 'Collapsed'
        $f.FindName('QTexte').Text = ''; $f.FindName('QReponse').IsEnabled = $false; $f.FindName('QValider').IsEnabled = $false
        if ([string](Prop $x 'fin' '') -eq 'gagne') { $couleur = 'Vert' }
    }
    $retour.Text = $texte
    $retour.Foreground = $f.Resources[$couleur]
}

function ListeThemes {
    $liste = $script:Principale.FindName('ListeThemes'); $liste.Children.Clear()
    $noms = Prop $script:Etat 'noms_themes' $null
    foreach ($cle in $script:Themes.Keys) {
        $p = $script:Themes[$cle]
        $b = New-Object System.Windows.Controls.Button
        $b.Style = $script:Principale.Resources['Bouton2']; $b.Width = 190; $b.Height = 112; $b.Margin = '0,0,14,14'; $b.Tag = $cle
        $g = New-Object System.Windows.Controls.Grid
        $fond = New-Object System.Windows.Controls.Border
        $fond.Width = 160; $fond.Height = 56; $fond.CornerRadius = 10; $fond.Background = Pinceau ([string]$p.Fond)
        $fond.BorderBrush = Pinceau $(if ($cle -eq $script:ThemeNom) { [string]$p.Or } else { [string]$p.Ligne }); $fond.BorderThickness = $(if ($cle -eq $script:ThemeNom) { 3 } else { 1 })
        $rang = New-Object System.Windows.Controls.StackPanel; $rang.Orientation = 'Horizontal'; $rang.HorizontalAlignment = 'Center'; $rang.VerticalAlignment = 'Center'
        foreach ($k in 'Carte', 'Or', 'Texte') {
            $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = 22; $e.Height = 22; $e.Margin = '4,0'; $e.Fill = Pinceau ([string]$p[$k]); $rang.Children.Add($e) | Out-Null
        }
        $fond.Child = $rang
        $pile = New-Object System.Windows.Controls.StackPanel
        $pile.Children.Add($fond) | Out-Null
        $nom = New-Object System.Windows.Controls.TextBlock
        $affiche = [string](Prop $noms ([string]$p.Horloge) $cle)
        $nom.Text = $affiche; $nom.FontSize = 16; $nom.Margin = '0,8,0,0'; $nom.HorizontalAlignment = 'Center'
        $pile.Children.Add($nom) | Out-Null
        $b.Content = $pile
        $b.Add_Click({
            param($s, $e)
            AppliquerTheme ([string]$s.Tag)
            ThemeGarder ([string]$s.Tag)
            $script:Principale.FindName('Themes').Visibility = 'Collapsed'
        })
        $liste.Children.Add($b) | Out-Null
    }
}

function Sortir {
    $script:Sortie = $true
    try {
        if (Test-Path $script:SonChemin) {
            if (([string](Get-Content $script:SonChemin -Raw)).Trim() -eq '0') { [void][VisionVerrouSon.Volume]::Couper($false) }
            Remove-Item $script:SonChemin -Force -ErrorAction SilentlyContinue
        }
    } catch { }
    foreach ($f in $script:Fenetres) { try { $f.Close() } catch { } }
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown()
}

function AuDessus {
    Synchroniser
    $pas = [uint32](0x0001 -bor 0x0002 -bor 0x0010)
    foreach ($f in $script:Fenetres) {
        $h = (New-Object System.Windows.Interop.WindowInteropHelper $f).Handle
        if ($h -eq [IntPtr]::Zero) { continue }
        $b = $f.Tag
        # Une fenêtre qui ne couvre plus tout son écran (résolution changée, Windows l'a déplacée) y est remise.
        if ($null -ne $b -and -not [VisionVerrouEcrans.Ecrans]::Couvre($h, $b[0], $b[1], $b[2], $b[3])) { Placer $f }
        else { [void][VisionVerrou.Natif]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, $pas) }
    }
    # Le gestionnaire des tâches, l'écran de sécurité et les demandes d'élévation gardent la main : on ne leur vole pas.
    $premier = [VisionVerrou.Natif]::GetForegroundWindow()
    $pid2 = 0; [void][VisionVerrou.Natif]::GetWindowThreadProcessId($premier, [ref]$pid2)
    if ($pid2 -eq $PID) { return }
    $nom = ''
    try { $nom = (Get-Process -Id $pid2 -ErrorAction Stop).ProcessName.ToLowerInvariant() } catch { }
    if (@('taskmgr', 'logonui', 'consent', 'lockapp', 'credentialuibroker') -contains $nom) { return }
    try { [void]$script:Principale.Activate() } catch { }
}

# 1.106.0 (décision de l'auteur, 21/12) : pendant une fermeture sans heure de réouverture, un bouton ouvre Chrome
# par-dessus l'écran de blocage, avec le filtrage habituel (sites et catégories bloqués le restent). L'écran laisse
# Chrome devant, et revient dès qu'une autre fenêtre passe devant ou que Chrome est fermé.
$script:ChromeDepuis = $null
$script:ChromeVu = $false
$script:ChromeExe = $null
# 1.119.0 : Chrome s'il est là, sinon le navigateur choisi dans Windows, sinon un autre installé.
$script:Navigateurs = [ordered]@{ chrome = 'Chrome'; msedge = 'Edge'; firefox = 'Firefox'; brave = 'Brave'; opera = 'Opera'; vivaldi = 'Vivaldi' }
function NavigateurInstalle([string]$nom) {
    foreach ($racine in 'HKLM:', 'HKCU:') {
        try {
            $v = ([string](Get-ItemProperty -Path "$racine\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$nom.exe" -ErrorAction Stop).'(default)').Trim('"')
            if ($v -and (Test-Path -LiteralPath $v)) { return $v }
        } catch { }
    }
    $suite = @{ chrome = 'Google\Chrome\Application\chrome.exe'; msedge = 'Microsoft\Edge\Application\msedge.exe'; firefox = ('Mozilla' + ' ' + 'Firefox\firefox.exe') }[$nom]
    if ($suite) {
        foreach ($d in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
            if ($d -and (Test-Path -LiteralPath (Join-Path $d $suite))) { return (Join-Path $d $suite) }
        }
    }
    return ''
}
function NavigateurDeWindows {
    try {
        $id = [string](Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction Stop).ProgId
        $cmd = [string](Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\$id\shell\open\command" -ErrorAction Stop).'(default)'
        if ($cmd -match '^"?([^"]+?\.exe)' -and (Test-Path -LiteralPath $Matches[1])) { return $Matches[1] }
    } catch { }
    return ''
}
function CheminChrome {
    if ($null -ne $script:ChromeExe) { return $script:ChromeExe }
    $exe = NavigateurInstalle 'chrome'
    if (-not $exe) {
        $exe = NavigateurDeWindows
        # Seulement un navigateur connu : n'importe quel programme peut se déclarer pour les liens.
        if ($exe -and -not $script:Navigateurs.Contains([IO.Path]::GetFileNameWithoutExtension($exe).ToLowerInvariant())) { $exe = '' }
    }
    foreach ($n in $script:Navigateurs.Keys) { if ($exe) { break }; $exe = NavigateurInstalle $n }
    $script:ChromeExe = [string]$exe
    return $script:ChromeExe
}
function NomNavigateur {
    $exe = CheminChrome
    if (-not $exe) { return 'Chrome' }
    return [string]$script:Navigateurs[[IO.Path]::GetFileNameWithoutExtension($exe).ToLowerInvariant()]
}
function ChromePermis {
    # 1.118.0 : réglé pour la personne (« chrome »), il vaut aussi avec une heure de réouverture. Pas réglé : la règle
    # d'avant, seulement sans heure. Jamais quand une tâche garde le PC fermé.
    if ([bool](Prop $script:Etat 'tache' $false)) { return $false }
    $c = Prop $script:Etat 'chrome' $null
    if ($null -ne $c) { return [bool]$c }
    return ([double](Prop $script:Etat 'reouverture' 0) -le [DateTimeOffset]::Now.ToUnixTimeSeconds())
}
function OuvrirChrome {
    $exe = CheminChrome
    if (-not $exe -or -not (ChromePermis)) { return }
    try { Start-Process -FilePath $exe | Out-Null } catch { return }
    $script:ChromeDepuis = Get-Date; $script:ChromeVu = $false
    # 1.118.0 : l'écran de blocage reste affiché, dessous : il cache le bureau et les jeux, seul Chrome passe devant.
    foreach ($w in $script:Fenetres) { try { $w.Topmost = $false } catch { } }
}
function RevenirDeChrome {
    $script:ChromeDepuis = $null
    foreach ($w in $script:Fenetres) { try { $w.Show(); $w.Topmost = $true } catch { } }
    try { [void]$script:Principale.Activate() } catch { }
}
function TourChrome {
    # Rend $true tant que Chrome garde la main (l'écran reste effacé).
    if ($null -eq $script:ChromeDepuis) { return $false }
    if (-not (ChromePermis)) { RevenirDeChrome; return $false }  # plus permis (heure de fin arrivée, réglage changé)
    $age = ((Get-Date) - $script:ChromeDepuis).TotalSeconds
    $premier = [VisionVerrou.Natif]::GetForegroundWindow()
    # Aucune fenêtre devant : Windows en change.
    if ($premier -eq [IntPtr]::Zero) { return $true }
    $pid2 = 0; [void][VisionVerrou.Natif]::GetWindowThreadProcessId($premier, [ref]$pid2)
    $nom = ''
    try { $nom = (Get-Process -Id $pid2 -ErrorAction Stop).ProcessName.ToLowerInvariant() } catch { }
    if ($script:Navigateurs.Contains($nom)) { $script:ChromeVu = $true; return $true }
    # Chrome démarre : l'écran de blocage est encore devant, on lui laisse 15 s.
    if (-not $script:ChromeVu -and $age -lt 15 -and $pid2 -eq $PID) { return $true }
    if (@('taskmgr', 'logonui', 'consent', 'lockapp', 'credentialuibroker') -contains $nom) { return $true }
    RevenirDeChrome
    return $false
}

# 1.119.0 : pendant un blocage, les applis ouvertes se ferment (réglé par personne, « fermer_applis »). D'abord
# poliment, comme avec la croix ; celles qui restent 15 s plus tard sont arrêtées. Les navigateurs restent, le bouton
# les ouvre. Une appli lancée en administrateur ne peut être arrêtée d'ici : l'agent s'en charge (fermer-*.json).
# 1.132.0 : chaque fermeture constatée est dite à l'agent (fermees-*.json), qui l'écrit à son journal.
$script:ApplisVues = @{}
$script:ApplisDemande = [datetime]::MinValue
$script:ApplisGardees = @('taskmgr', 'logonui', 'consent', 'lockapp', 'credentialuibroker', 'textinputhost', 'shellexperiencehost',
                          'startmenuexperiencehost', 'searchhost', 'searchapp', 'osk', 'narrator', 'magnify')
function FermerApplis {
    if (-not [bool](Prop $script:Etat 'fermer_applis' $false)) { return }
    $maintenant = Get-Date
    $restent = @(); $presents = @{}
    foreach ($w in [VisionVerrouApplis.Fenetres]::Liste()) {
        if ($w.Pid -eq $PID) { continue }
        $p = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
        if ($null -eq $p) { continue }
        $nom = $p.ProcessName.ToLowerInvariant()
        if ($script:ApplisGardees -contains $nom -or $script:Navigateurs.Contains($nom) -or $nom -eq 'iexplore') { continue }
        # De l'explorateur, seulement les dossiers ouverts : jamais le bureau ni la barre des tâches.
        if ($nom -eq 'explorer' -and $w.Classe -ne 'CabinetWClass') { continue }
        $cle = '{0}|{1}' -f $w.Pid, $w.H
        $presents[$cle] = $true
        if (-not $script:ApplisVues.ContainsKey($cle)) {
            # Les fenêtres de Vision (messages, compteur) sont aussi des PowerShell.
            $sienne = $false
            if ($nom -eq 'powershell') {
                $sienne = [string](Get-CimInstance Win32_Process -Filter "ProcessId=$($w.Pid)" -ErrorAction SilentlyContinue).CommandLine -like '*HAParental*'
            }
            # Après les premiers tours, l'appli n'était pas là au blocage : elle a été ouverte depuis (menu Démarrer).
            $script:ApplisVues[$cle] = @{ quand = $maintenant; sienne = $sienne; nom = $p.ProcessName; fin = 'demande'; apres = ($script:Tours -gt 10) }
            if (-not $sienne) { [VisionVerrouApplis.Fenetres]::Fermer($w.H) }
            continue
        }
        $vue = $script:ApplisVues[$cle]
        if ($vue.sienne -or ($maintenant - $vue.quand).TotalSeconds -lt 15) { continue }
        if (@('explorer', 'applicationframehost') -contains $nom) {
            [VisionVerrouApplis.Fenetres]::Fermer($w.H); $vue.quand = $maintenant
            continue
        }
        try { Stop-Process -Id $w.Pid -Force -ErrorAction Stop; $vue.fin = 'arret' } catch { $restent += $w.Pid; $vue.fin = 'agent' }
    }
    $fermees = @()
    foreach ($c in @($script:ApplisVues.Keys)) {
        if ($presents.ContainsKey($c)) { continue }
        $vue = $script:ApplisVues[$c]
        # « agent » : c'est lui qui l'a arrêtée, il l'a déjà écrit.
        if (-not $vue.sienne -and $vue.fin -ne 'agent') { $fermees += @{ nom = [string]$vue.nom; fin = [string]$vue.fin; apres = [bool]$vue.apres } }
        $script:ApplisVues.Remove($c)
    }
    if ($fermees.Count -gt 0) {
        try { Set-Content -Path (Join-Path $Dossier ('fermees-{0}.json' -f [DateTime]::UtcNow.Ticks)) -Value (@{ applis = @($fermees | Select-Object -First 20) } | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8 } catch { }
    }
    if ($restent.Count -gt 0 -and ($maintenant - $script:ApplisDemande).TotalSeconds -ge 10) {
        $script:ApplisDemande = $maintenant
        Set-Content -Path (Join-Path $Dossier ('fermer-{0}.json' -f [DateTime]::UtcNow.Ticks)) -Value (@{ pids = @($restent | Select-Object -Unique) } | ConvertTo-Json -Compress) -Encoding UTF8
    }
}

function Tour {
    if ($script:Sortie) { return }
    $script:Tours++
    $nouveau = LireEtat
    if ($null -ne $script:Etat -and -not [bool](Prop $script:Etat 'actif' $true)) { Sortir; return }
    if ($nouveau) { Textes }
    Rafraichir
    try { QTour } catch { }
    if ($script:Tours -ge 3) { try { FermerApplis } catch { } }
    if (TourChrome) {
        if ($script:Tours % 2 -eq 0) { try { Set-Content -Path $script:VivantChemin -Value ([DateTime]::UtcNow.Ticks) -Encoding ASCII } catch { } }
        return
    }
    AuDessus
    # Le son reste coupé tant que l'écran est là (sauf si Home Assistant ne le veut pas).
    if ([bool](Prop $script:Etat 'couper_son' $true)) {
        $m = [VisionVerrouSon.Volume]::Muet()
        if ($m -eq 0) {
            if (-not (Test-Path $script:SonChemin)) { try { Set-Content -Path $script:SonChemin -Value '0' -Encoding ASCII } catch { } }
            [void][VisionVerrouSon.Volume]::Couper($true)
        }
    }
    if ($script:Tours % 2 -eq 0) { try { Set-Content -Path $script:VivantChemin -Value ([DateTime]::UtcNow.Ticks) -Encoding ASCII } catch { } }
}

# ------------------------------------------------------------------ L'œil de Vision
# 1.102.1 : le vrai logo de Vision, celui de la fenêtre Vision, de la veille et des télés (une amande claire, l'iris
# pourpre et or qui regarde ici et là, la paupière qui cligne vite et se rouvre plus doucement), sur chaque écran.
# Mêmes proportions, mêmes couleurs, même rythme que OeilInstaller de la fenêtre Vision ; un œil par fenêtre, tous
# animés par une seule minuterie.
$script:Yeux = @{}
$script:OeilHasard = New-Object System.Random
$script:OeilChrono = [System.Diagnostics.Stopwatch]::StartNew()
function OeilPoser($w) {
    $toile = $w.FindName('Oeil')
    if ($null -eq $toile) { return }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $conv = New-Object System.Windows.Media.BrushConverter
    $pourpre = $conv.ConvertFromString('#C2577B'); $encre = $conv.ConvertFromString('#1B1418'); $creme = $conv.ConvertFromString('#E9E2D6')
    $or = $conv.ConvertFromString([string]$script:Themes[$script:ThemeNom].Or)
    $toile.Children.Clear()
    $amande = New-Object System.Windows.Shapes.Path; $amande.Fill = $creme
    $iris = New-Object System.Windows.Controls.Canvas; $iris.Width = $toile.Width; $iris.Height = $toile.Height
    $disques = @()
    foreach ($def in @(@(1.0, $pourpre, 1.0), @(0.62, $or, 1.0), @(0.34, $encre, 1.0), @(0.14, [System.Windows.Media.Brushes]::White, 0.78))) {
        $e = New-Object System.Windows.Shapes.Ellipse; $e.Fill = $def[1]; $e.Opacity = $def[2]
        $iris.Children.Add($e) | Out-Null; $disques += , @{ forme = $e; part = [double]$def[0] }
    }
    $haut = New-Object System.Windows.Shapes.Path; $haut.Stroke = $pourpre; $haut.StrokeStartLineCap = 'Round'; $haut.StrokeEndLineCap = 'Round'
    $bas = New-Object System.Windows.Shapes.Path; $bas.Stroke = $pourpre; $bas.Opacity = 0.59; $bas.StrokeStartLineCap = 'Round'; $bas.StrokeEndLineCap = 'Round'
    foreach ($x in @($amande, $iris, $haut, $bas)) { $toile.Children.Add($x) | Out-Null }
    $demiL = ([double]$toile.Width - 6) / 2; $h = $demiL / 0.03
    $haut.StrokeThickness = $h * 0.004; $bas.StrokeThickness = $h * 0.002
    $o = @{
        inv = $inv; amande = $amande; iris = $iris; disques = $disques; haut = $haut; bas = $bas
        cx = [double]$toile.Width / 2; cy = [double]$toile.Height / 2; demiL = $demiL; demiH = $h * 0.017
        clinDebut = -9.0; prochainClin = 0.0; prochainRegard = 0.0; cibleX = 0.0; cibleY = 0.0; rx = 0.0; ry = 0.0; repos = $false
    }
    $script:Yeux[$w.GetHashCode()] = @{ fenetre = $w; oeil = $o }
    OeilDessiner $o 0.0
}
function OeilDessiner($o, [double]$fermeture) {
    $cx = $o.cx; $cy = $o.cy; $dl = $o.demiL; $dh = $o.demiH
    $ouv = $dh * (1 - $fermeture * 0.96); $bas = $dh * 2 * (1 - $fermeture * 0.5)
    $x0 = $cx - $dl; $x1 = $cx + $dl; $yh = $cy - $ouv * 2; $yb = $cy + $bas
    $tout = [string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##} Q {2:0.##},{5:0.##} {0:0.##},{1:0.##} Z', $x0, $cy, $cx, $yh, $x1, $yb)
    $geo = [System.Windows.Media.Geometry]::Parse($tout)
    $o.amande.Data = $geo; $o.iris.Clip = $geo
    $o.haut.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##}', $x0, $cy, $cx, $yh, $x1))
    $o.bas.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##}', $x0, $cy, $cx, $yb, $x1))
    $ri = $dh * 0.95; $ix = $cx + $o.rx * $dl * 0.45; $iy = $cy + $o.ry * $dh * 0.5
    $k = 0
    foreach ($d in $o.disques) {
        $r = $ri * $d.part; $x = $ix; $y = $iy
        if ($k -eq 3) { $x = $ix - $ri * 0.28; $y = $iy - $ri * 0.3 }
        $d.forme.Width = $r * 2; $d.forme.Height = $r * 2
        [System.Windows.Controls.Canvas]::SetLeft($d.forme, $x - $r); [System.Windows.Controls.Canvas]::SetTop($d.forme, $y - $r)
        $k++
    }
}
function OeilAnimer($o, [double]$t) {
    $h = $script:OeilHasard
    if ($t -ge $o.prochainClin) { $o.clinDebut = $t; $o.prochainClin = $t + $(if ($h.NextDouble() -lt 0.18) { 0.4 } else { 2.5 + $h.NextDouble() * 5 }) }
    $tt = $t - $o.clinDebut
    $fermeture = 0.0
    if ($tt -ge 0 -and $tt -lt 0.10) { $fermeture = $tt / 0.10 } elseif ($tt -ge 0.10 -and $tt -lt 0.26) { $fermeture = 1 - ($tt - 0.10) / 0.16 }
    if ($t -ge $o.prochainRegard) { $o.cibleX = ($h.NextDouble() - 0.5) * 1.6; $o.cibleY = ($h.NextDouble() - 0.5) * 0.9; $o.prochainRegard = $t + 1.5 + $h.NextDouble() * 4 }
    $bouge = ([Math]::Abs($o.cibleX - $o.rx) + [Math]::Abs($o.cibleY - $o.ry)) -gt 0.004
    # Rien ne bouge : on ne redessine pas.
    if ($fermeture -eq 0 -and -not $bouge) { if ($o.repos) { return }; $o.repos = $true } else { $o.repos = $false }
    $o.rx += ($o.cibleX - $o.rx) * 0.5; $o.ry += ($o.cibleY - $o.ry) * 0.5
    OeilDessiner $o $fermeture
}
$script:OeilTic = New-Object System.Windows.Threading.DispatcherTimer
$script:OeilTic.Interval = [TimeSpan]::FromMilliseconds(66)
$script:OeilTic.Add_Tick({
    try {
        $t = $script:OeilChrono.Elapsed.TotalSeconds
        foreach ($cle in @($script:Yeux.Keys)) {
            $y = $script:Yeux[$cle]
            # Fenêtre fermée (écran débranché) : son œil s'en va avec elle.
            if ($null -eq $y.fenetre.Tag -and $y.fenetre -ne $script:Principale) { $script:Yeux.Remove($cle); continue }
            if ($y.fenetre.IsVisible) { OeilAnimer $y.oeil $t }
        }
    } catch { }
})
$script:OeilTic.Start()

# ------------------------------------------------------------------ Un écran, une fenêtre
$script:EcransSignature = ''
$script:Demarre = $false
function ListeEcrans {
    $l = @()
    try { $l = @([VisionVerrouEcrans.Ecrans]::Liste()) } catch { }
    if ($l.Count -eq 0) {
        # Repli : la liste de Windows Forms (peut dater du démarrage).
        $l = @([System.Windows.Forms.Screen]::AllScreens | Sort-Object { -[int]$_.Primary } |
            ForEach-Object { , @($_.Bounds.X, $_.Bounds.Y, $_.Bounds.Width, $_.Bounds.Height, [int]$_.Primary) })
    }
    return , $l
}
function Colorer($w) {
    $p = $script:Themes[$script:ThemeNom]
    # .psobject.BaseObject : rangé tel quel, le pinceau sorti d'une fonction PowerShell reste enveloppé (PSObject) ;
    # WPF le lit alors comme du texte (« '#FF120609' n'est pas une valeur valide pour Background ») et l'écran
    # reste blanc. C'était la cause du fond blanc jusqu'à 1.99.0.
    foreach ($k in 'Fond', 'Carte', 'Haute', 'Ligne', 'Or', 'OrSombre', 'Vert', 'Rouge', 'Texte', 'Texte2', 'Texte3') {
        $w.Resources[$k] = (Pinceau ([string]$p[$k])).psobject.BaseObject
    }
    $w.Resources['Voile'] = (Pinceau ([string]$p.Or) 0x22).psobject.BaseObject
    # 1.103.0 : les cartes et widgets, presque opaques, posés sur le décor animé.
    $w.Resources['VerreFond'] = (Pinceau ([string]$p.Carte) 0xE0).psobject.BaseObject
    $w.Background = $w.Resources['Fond']
    try { OeilPoser $w } catch { }
}
function Placer($w) {
    $b = $w.Tag
    if ($null -eq $b) { return }
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $w).Handle
    if ($h -eq [IntPtr]::Zero) { return }
    # SWP_SHOWWINDOW, et SWP_NOACTIVATE pour les autres écrans (le clavier reste sur la fenêtre principale).
    $drapeaux = $(if ($w -eq $script:Principale) { 0x0040 } else { 0x0050 })
    [void][VisionVerrou.Natif]::SetWindowPos($h, [IntPtr](-1), [int]$b[0], [int]$b[1], [int]$b[2], [int]$b[3], [uint32]$drapeaux)
}
function Preparer($w) {
    # Une fenêtre ne se ferme que si l'écran s'en va (Sortir), ou si son écran a été débranché (Tag vide).
    $w.Add_Closing({ param($s, $e) if (-not $script:Sortie -and $null -ne $s.Tag) { $e.Cancel = $true } })
    $w.Add_SourceInitialized({ param($s, $e) Placer $s })
    $w.Add_ContentRendered({ param($s, $e) Effets ($s.FindName('Decor')) $script:Themes[$script:ThemeNom] (EffetDe $script:ThemeNom) $s })
    # Écran changé de taille : le décor est redessiné à la nouvelle taille.
    $w.Add_SizeChanged({ param($s, $e) if ($s.IsLoaded -and [math]::Abs($e.NewSize.Width - $e.PreviousSize.Width) + [math]::Abs($e.NewSize.Height - $e.PreviousSize.Height) -gt 4) { Effets ($s.FindName('Decor')) $script:Themes[$script:ThemeNom] (EffetDe $script:ThemeNom) $s } })
}
function NouvelleAutre {
    $w = [Windows.Markup.XamlReader]::Parse($xamlAutre)
    Colorer $w
    Preparer $w
    $a = $w.FindName('Anneau')
    $sb = New-Object System.Windows.Media.Animation.Storyboard
    $sb.Children.Add((Anim $a '(UIElement.RenderTransform).(ScaleTransform.ScaleX)' 1 1.55 0 2.4))
    $sb.Children.Add((Anim $a '(UIElement.RenderTransform).(ScaleTransform.ScaleY)' 1 1.55 0 2.4))
    $sb.Children.Add((Anim $a 'Opacity' 0.7 0 0 2.4))
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($sb, $script:ImagesParSeconde)
    $w.Add_Loaded({ param($s, $e) $sb.Begin($s, $true) }.GetNewClosure())
    return $w
}
function Synchroniser {
    if (-not $script:Demarre) { return }
    $l = ListeEcrans
    if ($l.Count -eq 0) { return }
    $signature = (@($l | ForEach-Object { $_ -join ',' })) -join ';'
    if ($signature -eq $script:EcransSignature) { return }
    $script:EcransSignature = $signature
    $script:Principale.Tag = $l[0]
    $autres = @($script:Fenetres | Where-Object { $_ -ne $script:Principale })
    $gardees = @($script:Principale)
    for ($j = 1; $j -lt $l.Count; $j++) {
        if ($j - 1 -lt $autres.Count) { $w = $autres[$j - 1] } else { $w = NouvelleAutre }
        $w.Tag = $l[$j]
        $gardees += $w
    }
    # Écrans débranchés : leurs fenêtres s'en vont.
    for ($j = [math]::Max(0, $l.Count - 1); $j -lt $autres.Count; $j++) {
        $w = $autres[$j]; $w.Tag = $null
        try { $w.Close() } catch { }
    }
    $script:Fenetres = $gardees
    foreach ($w in $script:Fenetres) {
        if ($w -ne $script:Principale) { RemplirAutre $w }
        if ($w.IsVisible) { Placer $w } else { $w.Show() }
    }
}

# ------------------------------------------------------------------ Démarrage
[void](LireEtat)
$script:Principale = [Windows.Markup.XamlReader]::Parse($xamlPrincipale)
$script:Fenetres = @($script:Principale)
$script:ThemeNom = ThemeVoulu
Colorer $script:Principale
Preparer $script:Principale
Textes
$f = $script:Principale
$f.FindName('Envoyer').Add_Click({ Envoyer })
$f.FindName('Ouvrir').Add_Click({ OuvrirCode })
$f.FindName('Code').Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { OuvrirCode } })
$f.FindName('Code').Add_PasswordChanged({ param($s, $e) $script:Principale.FindName('CodeIndice').Visibility = $(if ($s.Password) { 'Collapsed' } else { 'Visible' }) })
$f.FindName('MotifDemande').Add_TextChanged({ param($s, $e) $script:Principale.FindName('MotifIndice').Visibility = $(if ($s.Text) { 'Collapsed' } else { 'Visible' }) })
$f.FindName('BoutonTheme').Add_Click({ ListeThemes; $script:Principale.FindName('Themes').Visibility = 'Visible' })
$f.FindName('BoutonChrome').Add_Click({ OuvrirChrome })
$f.FindName('FermerThemes').Add_Click({ $script:Principale.FindName('Themes').Visibility = 'Collapsed' })
$f.FindName('BoutonDemander').Add_Click({ $script:Principale.FindName('Demande').Visibility = 'Visible'; [void]$script:Principale.FindName('MotifDemande').Focus() })
$f.FindName('FermerDemande').Add_Click({ $script:Principale.FindName('Demande').Visibility = 'Collapsed' })
$f.FindName('BoutonQuestions').Add_Click({ QOuvrir })
$f.FindName('BoutonQuestions2').Add_Click({ QOuvrir })
VueBrancher
$f.FindName('FermerQuestions').Add_Click({ QChronoArreter; $script:Principale.FindName('Questions').Visibility = 'Collapsed' })
$f.FindName('QValider').Add_Click({ QValider })
$f.FindName('QReponse').Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { QValider } })
$f.FindName('QReponse').Add_TextChanged({ param($s, $e) $script:Principale.FindName('QIndice').Visibility = $(if ($s.Text) { 'Collapsed' } else { 'Visible' }) })
# L'anneau du cadenas respire.
$anneau = $f.FindName('Anneau')
$sbA = New-Object System.Windows.Media.Animation.Storyboard
$sbA.Children.Add((Anim $anneau '(UIElement.RenderTransform).(ScaleTransform.ScaleX)' 1 1.55 0 2.4))
$sbA.Children.Add((Anim $anneau '(UIElement.RenderTransform).(ScaleTransform.ScaleY)' 1 1.55 0 2.4))
$sbA.Children.Add((Anim $anneau 'Opacity' 0.7 0 0 2.4))

# Une fenêtre par écran branché : la principale sur l'écran principal, une autre sur chacun des autres. Synchroniser
# en ajoute ou en retire quand un écran est branché, débranché ou éteint pendant le blocage (vérifié chaque seconde).
# 1.130.0 : combien de temps l'écran a mis à s'afficher (l'agent le note dans son journal).
$script:Principale.Add_ContentRendered({
    try { Set-Content -Path (Join-Path $Dossier 'verrou-affiche.txt') -Value ('{0} {1}' -f $PID, [int]((Get-Date) - [Diagnostics.Process]::GetCurrentProcess().StartTime).TotalMilliseconds) -Encoding ASCII } catch { }
})
$script:Demarre = $true
Synchroniser
[System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($sbA, $script:ImagesParSeconde)
$sbA.Begin($script:Principale, $true)
[void]$script:Principale.Activate()

$minuterie = New-Object System.Windows.Threading.DispatcherTimer
$minuterie.Interval = [TimeSpan]::FromSeconds(1)
$minuterie.Add_Tick({ try { Tour } catch { } })
$minuterie.Start()
# 1.106.0 : une réponse aux questions attendue est relue toutes les 150 ms (avant : au tour suivant, chaque seconde).
$script:QTic = New-Object System.Windows.Threading.DispatcherTimer
$script:QTic.Interval = [TimeSpan]::FromMilliseconds(150)
$script:QTic.Add_Tick({ if ($null -ne $script:ChromeDepuis) { try { [void](TourChrome) } catch { } } elseif ($script:QAttendu) { try { QTour } catch { } } elseif ($script:QChronoFin) { try { QChronoTour } catch { } } })
$script:QTic.Start()
try { Tour } catch { }
[System.Windows.Threading.Dispatcher]::Run()
'@

# 1.96.0 : le compte à rebours avant une fermeture (Sync-Compteur).
$script:CompteurSource = @'
param([string]$Dossier)
# 1.96.0 : le compte à rebours avant une fermeture, en bas à droite de l'écran (à la place du bonhomme « trop de
# bruit »). Lancé par l'agent dans la session de l'utilisateur ; il lit compteur.json (écrit par l'agent seul) chaque
# seconde et s'en va de lui-même quand l'heure est passée ou que la fermeture n'est plus annoncée. Il ne prend ni le
# clavier ni la souris (les clics passent au travers) et n'apparaît pas dans Alt+Tab.

$verrou = New-Object Threading.Mutex($false, 'Local\VisionCompteur')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -Namespace VisionCompteur -Name Fenetre -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowLong(System.IntPtr h, int i);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int SetWindowLong(System.IntPtr h, int i, int v);
"@

# Les thèmes de Vision, glissés ici par l'agent : le compteur prend celui que l'utilisateur a choisi sur ce PC.
# @@THEMES@@
if (-not (Get-Variable -Scope Script -Name Themes -ErrorAction SilentlyContinue)) { $script:Themes = [ordered]@{} }
$chemin = Join-Path $Dossier 'compteur.json'
function Lire {
    try { return (Get-Content -LiteralPath $chemin -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Pinceau([string]$c, [string]$defaut) {
    if (-not $c) { $c = $defaut }
    try { return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($c)) }
    catch { return New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($defaut)) }
}
$etat = Lire
if ($null -eq $etat -or [double]$etat.fin -le [DateTimeOffset]::Now.ToUnixTimeSeconds()) { exit 0 }

# 1.96.0 : combien de minutes avant une fermeture le compte à rebours paraît, choisi sur ce PC dans les réglages
# de la fenêtre Vision (veille.json, « preavis », 10 par défaut). L'agent l'annonce jusqu'à une heure avant :
# d'ici là, rien ne s'affiche.
function Preavis {
    $m = 10
    try {
        $v = (Get-Content (Join-Path $env:APPDATA 'Vision\veille.json') -Raw -Encoding UTF8 | ConvertFrom-Json).preavis
        if ($null -ne $v -and [int]$v -ge 1) { $m = [math]::Min(60, [int]$v) }
    } catch { }
    return $m
}
$script:Fenetre = 60 * (Preavis)
while ($true) {
    $etat = Lire
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    if ($null -eq $etat -or [double]$etat.fin -le $maintenant) { exit 0 }
    if (([double]$etat.fin - $maintenant) -le $script:Fenetre) { break }
    Start-Sleep -Seconds 2
    $script:Fenetre = 60 * (Preavis)
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False"
        ShowActivated="False" Focusable="False" ResizeMode="NoResize" Width="340" Height="120" FontFamily="Segoe UI">
  <Grid x:Name="Scene" RenderTransformOrigin="0.5,0.5" Opacity="0">
    <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Echelle"/><TranslateTransform x:Name="Monte" Y="40"/></TransformGroup></Grid.RenderTransform>
    <Ellipse x:Name="Halo" Width="150" Height="150" HorizontalAlignment="Left" Margin="-30,-15,0,-15" Opacity="0.5" IsHitTestVisible="False"/>
    <Border x:Name="Bulle" CornerRadius="20" BorderThickness="1" Padding="16,12" Margin="8">
      <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="3" Opacity="0.35"/></Border.Effect>
      <StackPanel Orientation="Horizontal">
        <Grid Width="62" Height="62">
          <Ellipse x:Name="Piste" StrokeThickness="6"/>
          <Path x:Name="Arc" StrokeThickness="6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          <TextBlock x:Name="Icone" FontSize="24" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
        <StackPanel Margin="14,0,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="Titre" FontSize="15"/>
          <TextBlock x:Name="Reste" FontSize="32" FontWeight="SemiBold"/>
          <TextBlock x:Name="Motif" FontSize="13" TextTrimming="CharacterEllipsis" MaxWidth="210"/>
        </StackPanel>
      </StackPanel>
    </Border>
  </Grid>
</Window>
"@
$f = [Windows.Markup.XamlReader]::Parse($xaml)
$c = @{}
try {
    $nom = [string]((Get-Content (Join-Path $env:APPDATA 'Vision\veille.json') -Raw -Encoding UTF8 | ConvertFrom-Json).theme)
    if ($nom -and $script:Themes.Contains($nom)) { $c = $script:Themes[$nom] }
} catch { }
if (-not $c.Count -and $script:Themes.Contains('Vision')) { $c = $script:Themes['Vision'] }
$or = Pinceau ([string]$c.Or) '#FFF2C14E'
$f.FindName('Bulle').Background = Pinceau ([string]$c.Carte) '#FF27111A'
$f.FindName('Bulle').BorderBrush = Pinceau ([string]$c.Ligne) '#FF4C2231'
$f.FindName('Piste').Stroke = Pinceau ([string]$c.Haute) '#FF361724'
$f.FindName('Arc').Stroke = $or
$f.FindName('Reste').Foreground = $or
$f.FindName('Icone').Foreground = $or
$f.FindName('Icone').Text = [char]::ConvertFromUtf32(0x23F3)
$f.FindName('Titre').Foreground = Pinceau ([string]$c.Texte2) '#FFCDA8A6'
$f.FindName('Motif').Foreground = Pinceau ([string]$c.Texte3) '#FF8C666C'
$halo = New-Object System.Windows.Media.RadialGradientBrush
$couleurOr = $or.Color; $transparent = $or.Color; $transparent.A = 0
$halo.GradientStops.Add((New-Object System.Windows.Media.GradientStop($couleurOr, 0))); $halo.GradientStops.Add((New-Object System.Windows.Media.GradientStop($transparent, 1)))
$f.FindName('Halo').Fill = $halo

$zone = [System.Windows.SystemParameters]::WorkArea
$f.Left = $zone.Right - $f.Width - 12; $f.Top = $zone.Bottom - $f.Height - 8
$f.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $f).Handle
    $ex = [VisionCompteur.Fenetre]::GetWindowLong($h, -20)
    [void][VisionCompteur.Fenetre]::SetWindowLong($h, -20, ($ex -bor 0x20 -bor 0x80 -bor 0x08000000))
})

function Anim([string]$nom, [string]$prop, $de, $a, [double]$duree, [bool]$retour = $false, [bool]$toujours = $false) {
    $d = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $de) { $d.From = [double]$de }
    $d.To = [double]$a; $d.Duration = [TimeSpan]::FromSeconds($duree); $d.AutoReverse = $retour
    if ($toujours) { $d.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever }
    $e = New-Object System.Windows.Media.Animation.BackEase; $e.Amplitude = 0.4; $e.EasingMode = 'EaseOut'
    if (-not $retour) { $d.EasingFunction = $e }
    [System.Windows.Media.Animation.Storyboard]::SetTargetName($d, $nom)
    [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($d, (New-Object System.Windows.PropertyPath $prop))
    return $d
}
$entree = New-Object System.Windows.Media.Animation.Storyboard
$entree.Children.Add((Anim 'Scene' 'Opacity' 0 1 0.5)); $entree.Children.Add((Anim 'Monte' 'Y' 40 0 0.6))
$respire = New-Object System.Windows.Media.Animation.Storyboard
$respire.Children.Add((Anim 'Halo' 'Opacity' 0.25 0.75 1.2 $true $true))
$alerte = New-Object System.Windows.Media.Animation.Storyboard
$alerte.Children.Add((Anim 'Echelle' 'ScaleX' 1 1.06 0.5 $true $true)); $alerte.Children.Add((Anim 'Echelle' 'ScaleY' 1 1.06 0.5 $true $true))
$script:Alerte = $false
$script:Total = [math]::Max(60.0, [math]::Max([double]$script:Fenetre, [double]$etat.fin - [DateTimeOffset]::Now.ToUnixTimeSeconds()))

function Dessiner {
    $e = Lire
    $maintenant = [DateTimeOffset]::Now.ToUnixTimeSeconds()
    if ($null -eq $e -or [double]$e.fin -le $maintenant) { $f.Close(); return }
    $reste = [double]$e.fin - $maintenant
    if ($reste -gt $script:Total) { $script:Total = $reste }
    $f.FindName('Titre').Text = [string]$e.titre
    $f.FindName('Motif').Text = [string]$e.motif
    $f.FindName('Motif').Visibility = $(if ([string]$e.motif) { 'Visible' } else { 'Collapsed' })
    $f.FindName('Reste').Text = '{0}:{1:00}' -f [int][math]::Floor($reste / 60), [int]($reste % 60)
    # L'arc : ce qui reste du temps annoncé, dans le sens des aiguilles d'une montre depuis midi.
    $part = [math]::Min(0.9999, [math]::Max(0.0001, $reste / $script:Total))
    $angle = 2 * [math]::PI * $part; $r = 28.0; $cx = 31.0; $cy = 31.0
    $x = $cx + $r * [math]::Sin($angle); $y = $cy - $r * [math]::Cos($angle)
    $grand = $(if ($part -gt 0.5) { 1 } else { 0 })
    $f.FindName('Arc').Data = [System.Windows.Media.Geometry]::Parse(('M {0},{1} A {2},{2} 0 {3} 1 {4},{5}' -f $cx, ($cy - $r), $r, $grand, $x.ToString([Globalization.CultureInfo]::InvariantCulture), $y.ToString([Globalization.CultureInfo]::InvariantCulture)))
    if ($reste -le 60 -and -not $script:Alerte) { $script:Alerte = $true; $alerte.Begin($f, $true) }
}

$f.Add_Loaded({ $entree.Begin($f); $respire.Begin($f, $true); Dessiner })
$minuterie = New-Object System.Windows.Threading.DispatcherTimer
$minuterie.Interval = [TimeSpan]::FromSeconds(1)
$minuterie.Add_Tick({ try { Dessiner } catch { } })
$minuterie.Start()
$f.Add_Closed({ $minuterie.Stop(); [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
$f.Show()
[System.Windows.Threading.Dispatcher]::Run()
'@

# 1.97.0 : le moteur des animations jointes aux messages (animations.py côté Home Assistant). Déposé à côté de
# tray.ps1 ; la fenêtre de Vision le lance quand elle montre un message qui porte une animation.
$script:AnimMsgSource = @'
param([string]$Recette = '', [int]$Volume = 40, [string]$Coin = 'droite')
# 1.97.0 : une animation jointe à un message (pc_parental.envoyer, champ « animation »), lancée par la fenêtre de
# Vision dans la session de l'utilisateur, sous Windows PowerShell 5.1 en STA (WPF). Comme « trop de bruit » : une
# fenêtre transparente dans un coin, au-dessus des autres, qui ne prend ni le clavier ni la souris (les clics
# passent au travers) ; rien n'est fermé ni mis en pause. L'image est une planche PNG 32 bits (images × colonnes,
# cel shading) que l'agent a téléchargée de Home Assistant ; le son est synthétisé ici, aucun fichier.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -Namespace VisionAnimMsg -Name Fenetre -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowLong(System.IntPtr h, int i);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int SetWindowLong(System.IntPtr h, int i, int v);
"@

try { $r = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Recette)) | ConvertFrom-Json } catch { exit }
function Champ([string]$nom, $defaut) { if ($r.PSObject.Properties[$nom] -and $null -ne $r.$nom) { return $r.$nom }; return $defaut }
$fichier = [string](Champ 'fichier' '')
if (-not $fichier -or -not (Test-Path -LiteralPath $fichier)) { exit }
$texte = [string](Champ 'texte' ''); $son = [string](Champ 'son' 'aucun')
$duree = [double][math]::Min(20, [math]::Max(3, [double](Champ 'duree' 6)))
$nb = [int][math]::Max(1, [int](Champ 'images' 16)); $col = [int][math]::Max(1, [int](Champ 'colonnes' 4))
$ips = [double][math]::Min(30, [math]::Max(1, [double](Champ 'ips' 12)))
# « Animations de Windows » coupées (Accessibilité) : la première image seule, sans boucle.
$bouge = [bool][System.Windows.SystemParameters]::ClientAreaAnimation

# La planche, découpée une fois en images (chargée en mémoire : le fichier n'est pas verrouillé).
$bmp = New-Object System.Windows.Media.Imaging.BitmapImage
$bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.UriSource = New-Object System.Uri $fichier; $bmp.EndInit(); $bmp.Freeze()
$cote = [int]($bmp.PixelWidth / $col)
$images = New-Object System.Collections.Generic.List[System.Windows.Media.ImageSource]
for ($k = 0; $k -lt $nb; $k++) {
    $x = ($k % $col) * $cote; $y = [math]::Floor($k / $col) * $cote
    if ($x + $cote -gt $bmp.PixelWidth -or $y + $cote -gt $bmp.PixelHeight) { break }
    $im = New-Object System.Windows.Media.Imaging.CroppedBitmap $bmp, (New-Object System.Windows.Int32Rect $x, $y, $cote, $cote)
    $im.Freeze(); $images.Add($im)
}
if ($images.Count -eq 0) { exit }

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False"
        ShowActivated="False" Focusable="False" ResizeMode="NoResize" Width="500" Height="340" FontFamily="Segoe UI">
  <Grid x:Name="Scene" RenderTransformOrigin="0.8,1">
    <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Echelle" ScaleX="1" ScaleY="1"/><TranslateTransform x:Name="Monte" Y="0"/></TransformGroup></Grid.RenderTransform>
    <Image x:Name="Dessin" Width="250" Height="250" HorizontalAlignment="Right" VerticalAlignment="Bottom" RenderOptions.BitmapScalingMode="HighQuality"/>
    <!-- 1.100.2 : la bulle collée au personnage (en haut à gauche de sa tête, par-dessus le dessin), sa pointe vers lui ;
         elle grandit vers le haut. -->
    <StackPanel x:Name="Bulle" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,220,195" Opacity="0">
      <StackPanel.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="4" Opacity="0.35"/></StackPanel.Effect>
      <Border MaxWidth="250" Background="White" CornerRadius="18" Padding="16,10">
        <TextBlock x:Name="LeTexte" FontSize="19" FontWeight="Bold" Foreground="#1D2233" TextWrapping="Wrap"/>
      </Border>
      <Path x:Name="Pointe" Data="M0,0 L22,0 L40,20 Z" Fill="White" HorizontalAlignment="Right" Margin="0,-1,-22,0" RenderTransformOrigin="0.5,0.5">
        <Path.RenderTransform><ScaleTransform x:Name="PointeSens" ScaleX="1"/></Path.RenderTransform>
      </Path>
    </StackPanel>
  </Grid>
</Window>
"@

$f = [Windows.Markup.XamlReader]::Parse($xaml)
$dessin = $f.FindName('Dessin'); $dessin.Source = $images[0]
$f.FindName('LeTexte').Text = $texte
if (-not $texte) { $f.FindName('Bulle').Visibility = 'Collapsed' }
$zone = [System.Windows.SystemParameters]::WorkArea
$f.Top = $zone.Bottom - $f.Height - 8
if ($Coin -eq 'gauche') {
    # Le message est déjà en bas à droite : la scène se met à gauche, en miroir (bulle à droite du dessin).
    $f.Left = $zone.Left + 16
    $bulle = $f.FindName('Bulle'); $pointe = $f.FindName('Pointe')
    $bulle.HorizontalAlignment = 'Left'; $bulle.Margin = '220,0,0,195'; $dessin.HorizontalAlignment = 'Left'
    $pointe.HorizontalAlignment = 'Left'; $pointe.Margin = '-22,-1,0,0'; $f.FindName('PointeSens').ScaleX = -1
    $f.FindName('Scene').RenderTransformOrigin = '0.2,1'
} else { $f.Left = $zone.Right - $f.Width - 16 }

# Clics au travers, jamais au premier plan du clavier, absent d'Alt+Tab.
$f.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $f).Handle
    $ex = [VisionAnimMsg.Fenetre]::GetWindowLong($h, -20)
    [void][VisionAnimMsg.Fenetre]::SetWindowLong($h, -20, ($ex -bor 0x20 -bor 0x80 -bor 0x08000000))
})

function Anim([string]$nom, [string]$prop, $de, $a, [double]$debut, [double]$duree) {
    $d = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $de) { $d.From = $de }
    $d.To = $a; $d.BeginTime = [TimeSpan]::FromSeconds($debut); $d.Duration = [TimeSpan]::FromSeconds($duree)
    [System.Windows.Media.Animation.Storyboard]::SetTargetName($d, $nom)
    [System.Windows.Media.Animation.Storyboard]::SetTargetProperty($d, (New-Object System.Windows.PropertyPath $prop))
    return $d
}
$sb = New-Object System.Windows.Media.Animation.Storyboard
$facile = New-Object System.Windows.Media.Animation.BackEase; $facile.Amplitude = 0.5; $facile.EasingMode = 'EaseOut'
# Entrée : monte du bas et grossit avec un petit rebond ; la bulle apparaît. Sortie : s'efface et redescend.
foreach ($p in 'ScaleX', 'ScaleY') { $x = Anim 'Echelle' $p 0.6 1.0 0 0.6; $x.EasingFunction = $facile; $sb.Children.Add($x) }
$x = Anim 'Monte' 'Y' 300 0 0 0.6; $x.EasingFunction = $facile; $sb.Children.Add($x)
$sb.Children.Add((Anim 'Bulle' 'Opacity' 0 1 0.45 0.3))
$sb.Children.Add((Anim 'Scene' 'Opacity' 1 0 ($duree - 0.6) 0.6))
$sb.Children.Add((Anim 'Monte' 'Y' 0 30 ($duree - 0.6) 0.6))

function Son-Synth([string]$nom, [int]$Vol) {
    # Des notes et des souffles synthétisés, en WAV 16 bits mono en mémoire : aucun fichier.
    # Une note : fréquence de départ, d'arrivée, début (s), durée (s), sorte (sin ou bruit), décroissance.
    $sons = @{
        fanfare = @(@(523, 523, 0, 0.14, 'sin', 3), @(659, 659, 0.15, 0.14, 'sin', 3), @(784, 784, 0.3, 0.14, 'sin', 3), @(1047, 1047, 0.45, 0.5, 'sin', 4))
        cloche = @(@(880, 880, 0, 1.2, 'sin', 4), @(1320, 1320, 0, 0.8, 'sin', 6))
        carillon = @(@(1568, 1568, 0, 0.5, 'sin', 6), @(1319, 1319, 0.2, 0.5, 'sin', 6), @(1047, 1047, 0.4, 0.8, 'sin', 5))
        pouf = @(, @(0, 0, 0, 0.4, 'bruit', 6))
        sifflet = @(@(900, 2200, 0, 1.0, 'sin', 0), @(0, 0, 1.0, 0.4, 'bruit', 6))
    }
    $tic = New-Object System.Collections.ArrayList
    for ($k = 0; $k -lt 6; $k++) { $fr = $(if ($k % 2) { 1200 } else { 1800 }); [void]$tic.Add(@($fr, $fr, (0.3 * $k), 0.03, 'sin', 60)) }
    $sons['tictac'] = $tic.ToArray()
    $notes = $sons[$nom]
    if ($null -eq $notes -or -not $notes.Count) { return $null }
    $taux = 22050; $fin = 0.0
    foreach ($n in $notes) { $fin = [math]::Max($fin, [double]$n[2] + [double]$n[3]) }
    $total = [int]($taux * $fin) + 1
    $mix = New-Object 'double[]' $total
    $alea = New-Object System.Random 7
    foreach ($n in $notes) {
        $f0 = [double]$n[0]; $f1 = [double]$n[1]; $deb = [int]($taux * [double]$n[2]); $len = [int]($taux * [double]$n[3])
        $phase = 0.0; $bas = 0.0
        for ($i = 0; $i -lt $len -and ($deb + $i) -lt $total; $i++) {
            $t = $i / $taux; $u = $i / [double]$len
            $env = [math]::Min(1.0, $t / 0.01) * [math]::Exp(-[double]$n[5] * $t) * [math]::Min(1.0, (1.0 - $u) / 0.1)
            if ($n[4] -eq 'bruit') { $bas += 0.22 * (($alea.NextDouble() * 2 - 1) - $bas); $v = 2.2 * $bas }
            else { $phase += 2 * [math]::PI * ($f0 + ($f1 - $f0) * $u) / $taux; $v = [math]::Sin($phase) }
            $mix[$deb + $i] += $env * $v
        }
    }
    $a = [math]::Min(1.0, [math]::Max(0.0, $Vol / 100.0)) * 0.6
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $donnees = $total * 2
    $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $donnees)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$taux); $w.Write([int]($taux * 2)); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]$donnees)
    foreach ($s in $mix) { $w.Write([int16]([math]::Max(-1.0, [math]::Min(1.0, $s * $a)) * 32000)) }
    $w.Flush(); $ms.Position = 0
    return $ms
}

$f.Add_Loaded({
    $sb.Begin($f)
    if ($bouge -and $images.Count -gt 1) {
        # La planche en boucle, à son rythme.
        $script:Image = 0
        $script:Pas = New-Object System.Windows.Threading.DispatcherTimer
        $script:Pas.Interval = [TimeSpan]::FromSeconds(1.0 / $ips)
        $script:Pas.Add_Tick({ $script:Image = ($script:Image + 1) % $images.Count; $dessin.Source = $images[$script:Image] })
        $script:Pas.Start()
    }
    if ($son -ne 'aucun' -and $Volume -gt 0) {
        try { $flux = Son-Synth $son $Volume; if ($flux) { $script:Lecteur = New-Object System.Media.SoundPlayer $flux; $script:Lecteur.Play() } } catch { }
    }
    $script:Fin = New-Object System.Windows.Threading.DispatcherTimer
    $script:Fin.Interval = [TimeSpan]::FromSeconds($duree)
    $script:Fin.Add_Tick({ $script:Fin.Stop(); if ($script:Pas) { $script:Pas.Stop() }; $f.Close() })
    $script:Fin.Start()
})
# Show (et non ShowDialog) : la fenêtre ne prend jamais le premier plan.
$f.Add_Closed({ [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
$f.Show()
[System.Windows.Threading.Dispatcher]::Run()
'@

# Script exécuté dans la session de l'utilisateur pour afficher une vraie
# notification Windows. Il doit tourner sous Windows PowerShell 5.1 :
# PowerShell 7 ne sait pas parler à WinRT.
$script:ToastSource = @'
param([string]$Payload)

$json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Payload)) |
    ConvertFrom-Json
$aumid = $json.aumid
$dossier = Split-Path -Parent $PSCommandPath

# Sans identité déclarée, Windows refuse d'afficher la notification ou
# l'attribue à « PowerShell ». On s'enregistre une fois, chez l'utilisateur,
# avec le nom et le logo de Vision.
$cle = "HKCU:\Software\Classes\AppUserModelId\$aumid"
if (-not (Test-Path $cle)) { New-Item -Path $cle -Force | Out-Null }
New-ItemProperty -Path $cle -Name 'DisplayName' -Value $json.appname `
    -PropertyType String -Force | Out-Null
New-ItemProperty -Path $cle -Name 'ShowInSettings' -Value 1 `
    -PropertyType DWord -Force | Out-Null
$logo = [string]$json.logo
if ($logo -and (Test-Path $logo)) {
    New-ItemProperty -Path $cle -Name 'IconUri' -Value $logo -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $cle -Name 'IconBackgroundColor' -Value 'FF120609' -PropertyType String -Force | Out-Null
}

# Le bouton « Demander l'accès » passe par un protocole enregistré chez
# l'utilisateur : un clic lance demande.ps1, qui dépose la demande pour
# l'agent. Cela marche aussi depuis le centre de notifications.
$proto = 'HKCU:\Software\Classes\vision-demande'
$commande = 'powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" "%1"' -f (Join-Path $dossier 'demande.ps1')
if (-not (Test-Path "$proto\shell\open\command")) {
    New-Item -Path "$proto\shell\open\command" -Force | Out-Null
}
Set-ItemProperty -Path $proto -Name '(Default)' -Value 'URL:Vision demande' -Force
New-ItemProperty -Path $proto -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
Set-ItemProperty -Path "$proto\shell\open\command" -Name '(Default)' -Value $commande -Force

[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom, ContentType = WindowsRuntime]

$titre = [Security.SecurityElement]::Escape([string]$json.title)
$texte = [Security.SecurityElement]::Escape([string]$json.text)
$lieu = [Security.SecurityElement]::Escape([string]$json.lieu)

# Un son répété exige une notification de durée longue, sinon Windows le
# coupe au bout de quelques secondes.
$repete = [bool]$json.loop
$son = [string]$json.sound
$duree = if ($repete -or $json.long) { 'long' } else { 'short' }
if ([string]::IsNullOrEmpty($son)) {
    $audio = '<audio silent="true"/>'
} elseif ($repete) {
    $audio = '<audio src="ms-winsoundevent:' + $son + '" loop="true"/>'
} else {
    $audio = '<audio src="ms-winsoundevent:' + $son + '"/>'
}

$image = ''
if ($logo -and (Test-Path $logo)) {
    $image = '<image placement="appLogoOverride" hint-crop="circle" src="file:///' + ($logo -replace '\\', '/') + '"/>'
}

$actions = ''
if ($json.PSObject.Properties['demande'] -and $json.demande) {
    $brut = [Text.Encoding]::UTF8.GetBytes(($json.demande | ConvertTo-Json -Compress))
    $arg = [Convert]::ToBase64String($brut).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $bDemander = [Security.SecurityElement]::Escape([string]$json.bouton_demander)
    $bFermer = [Security.SecurityElement]::Escape([string]$json.bouton_fermer)
    $actions = @"
  <actions>
    <action content="$bDemander" activationType="protocol" arguments="vision-demande:$arg"/>
    <action content="$bFermer" activationType="system" arguments="dismiss"/>
  </actions>
"@
    if ($duree -eq 'short') { $duree = 'long' }
}

$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml(@"
<toast duration="$duree">
  <visual>
    <binding template="ToastGeneric">
      $image
      <text>$titre</text>
      <text>$texte</text>
      <text placement="attribution">Vision · $lieu</text>
    </binding>
  </visual>
  $audio
$actions
</toast>
"@)

$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($aumid).Show($toast)
'@

# Déposé à côté : ce que le clic sur « Demander l'accès » exécute, dans la
# session de l'utilisateur. Il écrit la demande ; l'agent l'envoie.
$script:DemandeSource = @'
param([string]$Uri)
$dossier = Split-Path -Parent $PSCommandPath
$brut = ([string]$Uri) -replace '^vision-demande:', '' -replace '/+$', ''
$b64 = $brut.Replace('-', '+').Replace('_', '/')
switch ($b64.Length % 4) { 2 { $b64 += '==' } 3 { $b64 += '=' } }
try {
    $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
    [void]($json | ConvertFrom-Json)
    $nom = Join-Path $dossier ('demande-{0}.json' -f [DateTime]::UtcNow.Ticks)
    Set-Content -Path $nom -Value $json -Encoding UTF8
} catch { }
'@

# L'icône de Vision en bas à droite, dans la session de l'utilisateur : un
# clic droit pour demander l'accès à un site (avec le lien et un mot
# d'explication) ou un peu de temps. Les demandes sont déposées dans le
# dossier de la sonde ; l'agent les envoie. Rien ne se décide ici.
$script:TraySource = @'
param([string]$Dossier, [string]$Depart = '')
# @@LANGUE@@

# Vision, la fenêtre du PC : WPF, fenêtre sans bordure système, coins arrondis,
# charte Vision. Tourne dans la session de l'utilisateur, sous Windows
# PowerShell 5.1. Elle lit ce que l'agent dépose (etat.json, fermes.json,
# maison.json) et dépose ses demandes et actions ; l'agent fait le reste.

$verrou = New-Object Threading.Mutex($false, 'Local\VisionTray')
try { $tenu = $verrou.WaitOne(0) } catch [Threading.AbandonedMutexException] { $tenu = $true }
if (-not $tenu) { exit 0 }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
# La veille couvre chaque écran au pixel près (1.81.0) : la fenêtre est posée en pixels physiques, après son
# affichage, sans passer par les unités WPF (arrondies, et calées sur l'échelle de l'écran principal seulement).
Add-Type -Namespace Sonde -Name Ecran -MemberDefinition @"
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
"@
# Sa propre identité dans la barre des tâches : l'icône de Vision, pas celle de PowerShell.
try { Add-Type -Namespace VisionShell -Name Identite -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);'; [void][VisionShell.Identite]::SetCurrentProcessExplicitAppUserModelID('Vision.Agent') } catch { }

# ------------------------------------------------------------------ Données
$script:Dossier = $Dossier
function Lire([string]$fichier) {
    $f = Join-Path $script:Dossier $fichier
    if (-not (Test-Path $f)) { return $null }
    try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Deposer($objet) {
    $nom = Join-Path $script:Dossier ('demande-{0}.json' -f [DateTime]::UtcNow.Ticks)
    ($objet | ConvertTo-Json -Compress) | Set-Content -Path $nom -Encoding UTF8
}
function Agir($objet) {
    # Dans le dossier du Décideur, fermé aux autres comptes du PC (l'agent le prépare). Écrit à part puis renommé :
    # l'agent ne lit jamais un fichier à moitié écrit.
    $dossier = $script:Dossier -replace '-session\\?$', '-gestion'
    $nom = Join-Path $dossier ('action-{0}.json' -f [DateTime]::UtcNow.Ticks)
    try {
        [IO.File]::WriteAllText("$nom.tmp", ($objet | ConvertTo-Json -Compress -Depth 4), (New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move("$nom.tmp", $nom)
    } catch { [void][System.Windows.MessageBox]::Show((T 'agent.action_refusee'), 'Vision') }
}
# Le nom du lieu, déposé par l'agent (etat.json, sinon maison.json) : « Maison » tant qu'il n'a rien dit.
function NomLieu() {
    $l = [string](Prop (Lire 'etat.json') 'lieu' '')
    if (-not $l) { $l = [string](Prop (Lire 'maison.json') 'lieu' '') }
    if ($l) { return $l } else { return (T 'lieu_defaut') }
}
# Les modules actifs de Vision (1.82.0), déposés par l'agent (etat.json, sinon maison.json). Absents : tout est
# actif (agent ou Home Assistant plus anciens). Relus au plus toutes les trois secondes : les minuteries s'en servent.
$script:ModListe = $null; $script:ModLu = [datetime]::MinValue
function ModuleActif([string]$m) {
    if (((Get-Date) - $script:ModLu).TotalSeconds -ge 3) {
        $l = $null
        $e = Lire 'etat.json'
        if ($null -ne $e -and $e.PSObject.Properties['modules']) { $l = $e.modules }
        else {
            $mj = Lire 'maison.json'
            if ($null -ne $mj -and $mj.PSObject.Properties['modules']) { $l = $mj.modules }
        }
        $script:ModListe = $null
        if ($null -ne $l) { $script:ModListe = @(@($l) | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
        $script:ModLu = Get-Date
    }
    if ($null -eq $script:ModListe) { return $true }
    return (@($script:ModListe) -contains $m)
}
function Prop($o, [string]$n, $defaut = $null) {
    if ($null -eq $o) { return $defaut }
    $p = $o.PSObject.Properties[$n]
    if ($null -eq $p -or $null -eq $p.Value) { return $defaut }
    return $p.Value
}
# Soutien du projet : ses textes, prêts pour la traduction (langue de l'interface de Windows, l'anglais sinon).
# Soutien : textes du dictionnaire de l'agent (six langues, i18n).
function TexteSoutien([string]$cle) { return (T $cle) }
function Hote($lien) {
    $l = ([string]$lien).Trim()
    if (-not $l) { return '' }
    if ($l -notmatch '^[a-z][a-z0-9+.-]*://') { $l = 'https://' + $l }
    try { return ([Uri]$l).Host.ToLowerInvariant() -replace '^www\.', '' } catch { return '' }
}
function Heure([string]$iso) {
    if (-not $iso) { return '' }
    try { return (Format-Heure ([datetime]$iso)) } catch { return '' }
}
$script:Demandees = @{}
# Un parent a dit non : l'heure à partir de laquelle on peut redemander (« 18h05 »), ou rien.
function RefusJusqua($data, [string]$genre, [string]$nom) {
    $n = ($nom.ToLowerInvariant() -replace '\.exe$', '')
    $maintenant = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    foreach ($x in @(Prop $data 'refus' @())) {
        if ([string](Prop $x 'genre') -ne $genre) { continue }
        $c = ([string](Prop $x 'nom')).ToLowerInvariant() -replace '\.exe$', ''
        $fin = [long](Prop $x 'jusqua' 0)
        if ($fin -gt $maintenant -and ($c -eq $n -or $n.EndsWith('.' + $c))) { return (Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($fin))) }
    }
    return ''
}

# ------------------------------------------------------------------ Réglages de ce PC
# Propres à chaque PC et à chaque session : le thème de couleur, l'écran de veille,
# les tableaux et les cartes montrés. Home Assistant dit seulement ce qui est disponible.
$script:Themes = [ordered]@{
    'Vision'      = @{ Fond = '#FF120609'; Carte = '#FF27111A'; Haute = '#FF361724'; Ligne = '#FF4C2231'; Or = '#FFF2C14E'; OrSombre = '#FF1E1605'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFFBF3EE'; Texte2 = '#FFCDA8A6'; Texte3 = '#FF8C666C'; Horloge = 'defaut' }
    'Sombre'      = @{ Fond = '#FF17121C'; Carte = '#FF251C2D'; Haute = '#FF30253A'; Ligne = '#FF3A2D45'; Or = '#FFE2B24A'; OrSombre = '#FF1E1605'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF4EDE1'; Texte2 = '#FFBDB1C4'; Texte3 = '#FF8E8396'; Horloge = 'sombre' }
    'Bleu nuit'   = @{ Fond = '#FF0F1830'; Carte = '#FF1A2647'; Haute = '#FF223158'; Ligne = '#FF2B3A64'; Or = '#FFE2B24A'; OrSombre = '#FF1E1605'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEAF0FA'; Texte2 = '#FFB6C1D4'; Texte3 = '#FF7F8CA3'; Horloge = 'bleu-nuit' }
    'Beige'       = @{ Fond = '#FFEFE6D6'; Carte = '#FFFBF6EC'; Haute = '#FFE6DBC6'; Ligne = '#FFD9CBB3'; Or = '#FF8F6110'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2A2026'; Texte2 = '#FF6E5A5E'; Texte3 = '#FF8F7D80'; Horloge = 'beige' }
    'Sauge'       = @{ Fond = '#FFDDE5DA'; Carte = '#FFF2F6EF'; Haute = '#FFD0DACB'; Ligne = '#FFC2CEBD'; Or = '#FF7F5C0E'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF1F2A24'; Texte2 = '#FF5E6E64'; Texte3 = '#FF7F8F85'; Horloge = 'sauge' }
    'Salon'       = @{ Fond = '#FFD9D1C5'; Carte = '#FFF4F1EB'; Haute = '#FFCCC3B5'; Ligne = '#FFBDB3A4'; Or = '#FF8A6433'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2A2724'; Texte2 = '#FF6B645C'; Texte3 = '#FF8E867D'; Horloge = 'salon' }
    'Rose poudré' = @{ Fond = '#FFF0DEDD'; Carte = '#FFFBF1F0'; Haute = '#FFE6D0CF'; Ligne = '#FFD9BFBE'; Or = '#FF875A12'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2C1F24'; Texte2 = '#FF7A5A60'; Texte3 = '#FF998287'; Horloge = 'rose-poudre' }
    # Thèmes d'univers : jeux (Tactique, Briques, Corsaire, Royale), passions (Circuit, Cockpit, Bourse, Écrin), dehors (Prairie, Large, Sommet, Sous-bois).
    'Tactique' = @{ Fond = '#FF0F1923'; Carte = '#FF1B2733'; Haute = '#FF2E3843'; Ligne = '#FF2C3A47'; Or = '#FFFF4655'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFECE8E1'; Texte2 = '#FF9AA7B1'; Texte3 = '#FF69757F'; Horloge = 'tactique' }
    'Briques' = @{ Fond = '#FFF2F4F5'; Carte = '#FFFFFFFF'; Haute = '#FFE1E3E4'; Ligne = '#FFD5DADE'; Or = '#FF0A84D6'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF191B1D'; Texte2 = '#FF60666C'; Texte3 = '#FF93989C'; Horloge = 'briques' }
    'Corsaire' = @{ Fond = '#FF0B2A3A'; Carte = '#FF123C50'; Haute = '#FF264C5C'; Ligne = '#FF1F5166'; Or = '#FFF2A93B'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF4EBD0'; Texte2 = '#FFA9C3C9'; Texte3 = '#FF728D97'; Horloge = 'corsaire' }
    'Royale' = @{ Fond = '#FF1B1035'; Carte = '#FF2A1B55'; Haute = '#FF3C2E64'; Ligne = '#FF3D2A78'; Or = '#FFF8D21A'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF5F3FF'; Texte2 = '#FFB9AEE0'; Texte3 = '#FF8277A4'; Horloge = 'royale' }
    'Circuit' = @{ Fond = '#FF121212'; Carte = '#FF1E1E1E'; Haute = '#FF313131'; Ligne = '#FF363636'; Or = '#FFE5281B'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF2F2F2'; Texte2 = '#FFA0A0A0'; Texte3 = '#FF6E6E6E'; Horloge = 'circuit' }
    'Cockpit' = @{ Fond = '#FF0E1A24'; Carte = '#FF16283A'; Haute = '#FF293A4B'; Ligne = '#FF25405A'; Or = '#FFFFB000'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFE8F1F8'; Texte2 = '#FF9DB2C4'; Texte3 = '#FF6B7D8C'; Horloge = 'cockpit' }
    'Bourse' = @{ Fond = '#FF0B0F0E'; Carte = '#FF141B19'; Haute = '#FF272E2C'; Ligne = '#FF24302C'; Or = '#FF21C77A'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFE6F2EC'; Texte2 = '#FF8FA59B'; Texte3 = '#FF61706A'; Horloge = 'bourse' }
    'Écrin' = @{ Fond = '#FF0E0C0A'; Carte = '#FF1A1714'; Haute = '#FF2E2A26'; Ligne = '#FF322B22'; Or = '#FFC9A45C'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF3EBDD'; Texte2 = '#FFB4A68F'; Texte3 = '#FF7A7060'; Horloge = 'ecrin' }
    'Prairie' = @{ Fond = '#FFEEF3E6'; Carte = '#FFFAFCF5'; Haute = '#FFDEE3D6'; Ligne = '#FFCFDBC2'; Or = '#FF4F8A2B'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF22301F'; Texte2 = '#FF5F7058'; Texte3 = '#FF919E8A'; Horloge = 'prairie' }
    'Large' = @{ Fond = '#FFE6F1F5'; Carte = '#FFF7FBFD'; Haute = '#FFD5E2E6'; Ligne = '#FFC3D9E1'; Or = '#FF0F7EA3'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF12303D'; Texte2 = '#FF55737F'; Texte3 = '#FF889FA8'; Horloge = 'large' }
    'Sommet' = @{ Fond = '#FFE9EDF1'; Carte = '#FFF8FAFC'; Haute = '#FFD9DDE2'; Ligne = '#FFCBD3DB'; Or = '#FFC2553A'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF1F2933'; Texte2 = '#FF5C6B7A'; Texte3 = '#FF8D98A4'; Horloge = 'sommet' }
    'Sous-bois' = @{ Fond = '#FF1A2119'; Carte = '#FF252E23'; Haute = '#FF373F33'; Ligne = '#FF36422F'; Or = '#FFC58B3B'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFECE6D6'; Texte2 = '#FFA9B19C'; Texte3 = '#FF777F6E'; Horloge = 'sous-bois' }
    # Thèmes d'histoires : écran (Code, Plume, Galaxie, Rétro 85, Grimoire), contes (Féerie, Banquise, Lagon), créatures (Étincelle)
    'Code' = @{ Fond = '#FF030A05'; Carte = '#FF0A1A10'; Haute = '#FF1C2F23'; Ligne = '#FF13301F'; Or = '#FF2BEA6B'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFD7FFE0'; Texte2 = '#FF6FBF87'; Texte3 = '#FF49805A'; Horloge = 'code'; Fx = 'scene'; Scene = 'code' }
    'Plume' = @{ Fond = '#FFE8F1F7'; Carte = '#FFF8FBFD'; Haute = '#FFE5E9EC'; Ligne = '#FFC9D8E2'; Or = '#FFA8552F'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF23313D'; Texte2 = '#FF5F7482'; Texte3 = '#FF8FA0AB'; Horloge = 'plume' }
    'Galaxie' = @{ Fond = '#FF05060A'; Carte = '#FF10131C'; Haute = '#FF25272E'; Ligne = '#FF23283A'; Or = '#FFFFD426'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF4F1E4'; Texte2 = '#FF9AA0B4'; Texte3 = '#FF666A78'; Horloge = 'galaxie' }
    'Rétro 85' = @{ Fond = '#FF14100E'; Carte = '#FF221B17'; Haute = '#FF352E29'; Ligne = '#FF3A2E27'; Or = '#FFFF7A1A'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF6EDE2'; Texte2 = '#FFB8A698'; Texte3 = '#FF7F7268'; Horloge = 'retro-85' }
    'Grimoire' = @{ Fond = '#FF1C1210'; Carte = '#FF2A1C18'; Haute = '#FF3C2E28'; Ligne = '#FF44302A'; Or = '#FFD4A843'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF1E6CF'; Texte2 = '#FFB9A583'; Texte3 = '#FF82725B'; Horloge = 'grimoire' }
    'Féerie' = @{ Fond = '#FF141A3C'; Carte = '#FF1F2757'; Haute = '#FF323966'; Ligne = '#FF303A78'; Or = '#FFFFD36E'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF6F3FF'; Texte2 = '#FFB4B8E0'; Texte3 = '#FF7C81A7'; Horloge = 'feerie' }
    'Banquise' = @{ Fond = '#FFE9F4FB'; Carte = '#FFF8FCFF'; Haute = '#FFE4EAEE'; Ligne = '#FFC5DDEC'; Or = '#FF2F8FCB'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF173247'; Texte2 = '#FF5C7C92'; Texte3 = '#FF8DA6B7'; Horloge = 'banquise' }
    'Lagon' = @{ Fond = '#FF06343B'; Carte = '#FF0C4750'; Haute = '#FF21565D'; Ligne = '#FF1A5F69'; Or = '#FFFF8A5B'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF3F0DC'; Texte2 = '#FF9CC7C2'; Texte3 = '#FF689493'; Horloge = 'lagon' }
    'Étincelle' = @{ Fond = '#FFFFF4CC'; Carte = '#FFFFFBEA'; Haute = '#FFECE8D7'; Ligne = '#FFEBD98F'; Or = '#FFD93A2B'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2B2416'; Texte2 = '#FF75683F'; Texte3 = '#FFA59970'; Horloge = 'etincelle' }
    # 1.96.0 : thèmes d'applis et de jeux, aux couleurs proches de leur univers (noms à nous). Fx : l'effet de l'écran de blocage.
    'Arene' = @{ Fond = '#FF141416'; Carte = '#FF1F1F23'; Haute = '#FF2C2C31'; Ligne = '#FF3A2A2B'; Or = '#FFDA292A'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF2EFEA'; Texte2 = '#FFB0A9A3'; Texte3 = '#FF77716C'; Horloge = 'arene'; Fx = 'braises' }
    'Cubique' = @{ Fond = '#FF1E2A17'; Carte = '#FF2B3A20'; Haute = '#FF3A4A2B'; Ligne = '#FF4A5E35'; Or = '#FF7CBD3B'; OrSombre = '#FF102008'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF1EFE2'; Texte2 = '#FFB9C2A4'; Texte3 = '#FF828C6E'; Horloge = 'cubique'; Fx = 'pixels' }
    'Archipel' = @{ Fond = '#FF071F3A'; Carte = '#FF0E2F52'; Haute = '#FF173E66'; Ligne = '#FF1F4C7A'; Or = '#FFFFB020'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF2F6FF'; Texte2 = '#FFA8C0DE'; Texte3 = '#FF6F88A6'; Horloge = 'archipel'; Fx = 'bulles' }
    'Tempete' = @{ Fond = '#FF150F3A'; Carte = '#FF21185A'; Haute = '#FF2E2370'; Ligne = '#FF3D2F8C'; Or = '#FF2CC9FF'; OrSombre = '#FF06121A'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF6F3FF'; Texte2 = '#FFB8B0E6'; Texte3 = '#FF8078B0'; Horloge = 'tempete'; Fx = 'pluie' }
    'Turbo' = @{ Fond = '#FF0B1B33'; Carte = '#FF12284A'; Haute = '#FF1A355E'; Ligne = '#FF234372'; Or = '#FFFF8A00'; OrSombre = '#FF1A0E00'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEAF2FF'; Texte2 = '#FF9FB6D8'; Texte3 = '#FF6A80A3'; Horloge = 'turbo'; Fx = 'vitesse' }
    'Equipage' = @{ Fond = '#FF0A0D1C'; Carte = '#FF151A33'; Haute = '#FF1F2647'; Ligne = '#FF2A3358'; Or = '#FFE53935'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF1F4FF'; Texte2 = '#FFA3ACCC'; Texte3 = '#FF6C7494'; Horloge = 'equipage'; Fx = 'etoiles' }
    'Legende' = @{ Fond = '#FF0F2420'; Carte = '#FF17332D'; Haute = '#FF21433B'; Ligne = '#FF2E5248'; Or = '#FFE8C15A'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF3EED9'; Texte2 = '#FFB3C2AE'; Texte3 = '#FF7D8E7A'; Horloge = 'legende'; Fx = 'lucioles' }
    'Dresseur' = @{ Fond = '#FFF4F4F6'; Carte = '#FFFFFFFF'; Haute = '#FFE6E6EA'; Ligne = '#FFD6D6DC'; Or = '#FFE3350D'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF1E1E24'; Texte2 = '#FF5E5E68'; Texte3 = '#FF93939C'; Horloge = 'dresseur'; Fx = 'bulles' }
    'Stade' = @{ Fond = '#FF0B2516'; Carte = '#FF123521'; Haute = '#FF1A452C'; Ligne = '#FF235638'; Or = '#FFE6F24A'; OrSombre = '#FF141A02'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF0F7EF'; Texte2 = '#FFA9C7AE'; Texte3 = '#FF739278'; Horloge = 'stade'; Fx = 'confettis' }
    'Faille' = @{ Fond = '#FF010A13'; Carte = '#FF0A1428'; Haute = '#FF13213A'; Ligne = '#FF1E2D44'; Or = '#FFC8AA6E'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF0E6D2'; Texte2 = '#FFA09B8C'; Texte3 = '#FF6B6759'; Horloge = 'faille'; Fx = 'lucioles' }
    'Heros' = @{ Fond = '#FF1C222C'; Carte = '#FF28303C'; Haute = '#FF343D4B'; Ligne = '#FF41495A'; Or = '#FFF99E1A'; OrSombre = '#FF1A0E00'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF4F6F8'; Texte2 = '#FFAEB6C2'; Texte3 = '#FF78808C'; Horloge = 'heros'; Fx = 'halos' }
    'Bagarre' = @{ Fond = '#FF1A0F3D'; Carte = '#FF2A1A5E'; Haute = '#FF382572'; Ligne = '#FF47308A'; Or = '#FFFFD21F'; OrSombre = '#FF1A1408'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFFFFFFF'; Texte2 = '#FFC6B8F0'; Texte3 = '#FF8E80B8'; Horloge = 'bagarre'; Fx = 'etoiles' }
    'Voyageur' = @{ Fond = '#FFF3EEE4'; Carte = '#FFFFFBF3'; Haute = '#FFE8E0CF'; Ligne = '#FFDCCFB6'; Or = '#FFB0863A'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2D2A3A'; Texte2 = '#FF6A6478'; Texte3 = '#FF99928F'; Horloge = 'voyageur'; Fx = 'lucioles' }
    'Vice' = @{ Fond = '#FF1A0B26'; Carte = '#FF2A1240'; Haute = '#FF381A52'; Ligne = '#FF4A2268'; Or = '#FFFF3EA5'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFFDEFFF'; Texte2 = '#FFD1A8E0'; Texte3 = '#FF9474A6'; Horloge = 'vice'; Fx = 'vitesse' }
    'Rythme' = @{ Fond = '#FF06142B'; Carte = '#FF0B2142'; Haute = '#FF122E58'; Ligne = '#FF1B3D72'; Or = '#FF39FF8A'; OrSombre = '#FF041A0C'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFE9FFF3'; Texte2 = '#FF8FC7B5'; Texte3 = '#FF5A8F80'; Horloge = 'rythme'; Fx = 'pixels' }
    'Bonbon' = @{ Fond = '#FFFDEAF3'; Carte = '#FFFFF8FB'; Haute = '#FFF6DCE8'; Ligne = '#FFF0C6DA'; Or = '#FFE0399A'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF35203A'; Texte2 = '#FF7A5E80'; Texte3 = '#FFA98FAE'; Horloge = 'bonbon'; Fx = 'confettis' }
    'Direct' = @{ Fond = '#FF0E0E10'; Carte = '#FF18181B'; Haute = '#FF26262C'; Ligne = '#FF2F2F35'; Or = '#FF9146FF'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEFEFF1'; Texte2 = '#FFADADB8'; Texte3 = '#FF77777F'; Horloge = 'direct'; Fx = 'halos' }
    'Studio' = @{ Fond = '#FF0F0F0F'; Carte = '#FF1C1C1C'; Haute = '#FF2A2A2A'; Ligne = '#FF333333'; Or = '#FFFF0033'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF1F1F1'; Texte2 = '#FFAAAAAA'; Texte3 = '#FF717171'; Horloge = 'studio'; Fx = 'halos' }
    'Serveur' = @{ Fond = '#FF1E1F22'; Carte = '#FF2B2D31'; Haute = '#FF35373C'; Ligne = '#FF3F4147'; Or = '#FF5865F2'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF2F3F5'; Texte2 = '#FFB5BAC1'; Texte3 = '#FF80848E'; Horloge = 'serveur'; Fx = 'bulles' }
    'Platine' = @{ Fond = '#FF121212'; Carte = '#FF181818'; Haute = '#FF282828'; Ligne = '#FF2A2A2A'; Or = '#FF1ED760'; OrSombre = '#FF04140A'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFFFFFFF'; Texte2 = '#FFB3B3B3'; Texte3 = '#FF7A7A7A'; Horloge = 'platine'; Fx = 'halos' }
    # 1.103.0 : douze thèmes jeux, sports et sciences, chacun avec sa scène animée (Scene, écran de blocage).
    'Jungle' = @{ Fond = '#FF1C140C'; Carte = '#FF2B231B'; Haute = '#FF383027'; Ligne = '#FF433312'; Or = '#FFF5C02E'; OrSombre = '#FF1A1205'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF6EEDC'; Texte2 = '#FFB5AD9E'; Texte3 = '#FF8D8578'; Horloge = 'jungle'; Fx = 'scene'; Scene = 'jungle' }
    'Cavale' = @{ Fond = '#FF11151C'; Carte = '#FF21242A'; Haute = '#FF2E3136'; Ligne = '#FF3A2D22'; Or = '#FFF29A3E'; OrSombre = '#FF1A0E00'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFF3EEE6'; Texte2 = '#FFAFADA9'; Texte3 = '#FF878685'; Horloge = 'cavale'; Fx = 'scene'; Scene = 'cavale' }
    'Parcours' = @{ Fond = '#FF151C27'; Carte = '#FF242B36'; Haute = '#FF313842'; Ligne = '#FF3F272A'; Or = '#FFFF5A36'; OrSombre = '#FF1A0A05'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEEF2F8'; Texte2 = '#FFADB2B9'; Texte3 = '#FF868B94'; Horloge = 'parcours'; Fx = 'scene'; Scene = 'parcours' }
    'Protocole' = @{ Fond = '#FF0B1620'; Carte = '#FF1A252F'; Haute = '#FF27333B'; Ligne = '#FF13393E'; Or = '#FF35D6C6'; OrSombre = '#FF04201C'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFE6F2F2'; Texte2 = '#FFA4B0B3'; Texte3 = '#FF7D888D'; Horloge = 'protocole'; Fx = 'scene'; Scene = 'protocole' }
    'Tribune' = @{ Fond = '#FF0A1830'; Carte = '#FF1A273E'; Haute = '#FF28354A'; Ligne = '#FF193655'; Or = '#FF5BC0FF'; OrSombre = '#FF04121F'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEEF4FB'; Texte2 = '#FFAAB2BE'; Texte3 = '#FF818A9A'; Horloge = 'tribune'; Fx = 'scene'; Scene = 'tribune' }
    'Fairway' = @{ Fond = '#FFE7F0DF'; Carte = '#FFF5F9F2'; Haute = '#FFD9E2D1'; Ligne = '#FFC9D2C2'; Or = '#FF2E6B3A'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF1C2A1E'; Texte2 = '#FF636F62'; Texte3 = '#FF828D7E'; Horloge = 'fairway'; Fx = 'scene'; Scene = 'fairway' }
    'Parquet' = @{ Fond = '#FFE8CFA6'; Carte = '#FFF6ECDB'; Haute = '#FFDBC29B'; Ligne = '#FFCCB48F'; Or = '#FFB5400E'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF2A1A0E'; Texte2 = '#FF6C5943'; Texte3 = '#FF89745A'; Horloge = 'parquet'; Fx = 'scene'; Scene = 'parquet' }
    'Tapis' = @{ Fond = '#FF0E2347'; Carte = '#FF1E3154'; Haute = '#FF2B3E5E'; Ligne = '#FF322445'; Or = '#FFD7263D'; OrSombre = '#FFFFFFFF'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEEF2FA'; Texte2 = '#FFABB4C4'; Texte3 = '#FF828FA4'; Horloge = 'tapis'; Fx = 'scene'; Scene = 'tapis' }
    'Ardoise' = @{ Fond = '#FF1E2B25'; Carte = '#FF2D3933'; Haute = '#FF39453E'; Ligne = '#FF444932'; Or = '#FFF2D16B'; OrSombre = '#FF1A1405'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFEEF0E8'; Texte2 = '#FFB0B5AE'; Texte3 = '#FF8A918A'; Horloge = 'ardoise'; Fx = 'scene'; Scene = 'ardoise' }
    'Quadrille' = @{ Fond = '#FFF4F6FA'; Carte = '#FFFBFBFD'; Haute = '#FFE5E7ED'; Ligne = '#FFD3D6DD'; Or = '#FF1E5BD8'; OrSombre = '#FFFFFFFF'; Vert = '#FF2E7D57'; Rouge = '#FFB3261E'; Texte = '#FF18233A'; Texte2 = '#FF656D7D'; Texte3 = '#FF868C9A'; Horloge = 'quadrille'; Fx = 'scene'; Scene = 'quadrille' }
    'Eprouvette' = @{ Fond = '#FF0A1D23'; Carte = '#FF1A2C31'; Haute = '#FF27393E'; Ligne = '#FF1D4338'; Or = '#FF72EE95'; OrSombre = '#FF05200F'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFE8F6F2'; Texte2 = '#FFA5B5B4'; Texte3 = '#FF7D8E8F'; Horloge = 'eprouvette'; Fx = 'scene'; Scene = 'eprouvette' }
    'Silicium' = @{ Fond = '#FF0A2A1F'; Carte = '#FF1A382D'; Haute = '#FF27443A'; Ligne = '#FF313E27'; Or = '#FFE39B4C'; OrSombre = '#FF1F1203'; Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = '#FFECF3EE'; Texte2 = '#FFA8B7B0'; Texte3 = '#FF80938B'; Horloge = 'silicium'; Fx = 'scene'; Scene = 'silicium' }
}
function NomTheme([string]$nom) {
    $p = $script:Themes[$nom]
    if ($null -eq $p) { return $nom }
    $cle = 'theme.' + ([string]$p.Horloge -replace '-', '_')
    $t = T $cle
    if ($t -eq $cle) { return $nom }
    return $t
}
$script:SvFichier = Join-Path $env:APPDATA 'Vision\veille.json'
$script:SvPurger = $false
function SvReglages() {
    $r = @{ actif = $true; delai = 10; theme = 'Vision'; sombre = 'jamais'; style = 'doux'; fondCartes = $true; contourCartes = $false; animer = $true; masques = @(); cartes = @(); figees = @(); verrou = $false; windows = $null; cameras = 'auto'; preavis = 10; wCaches = @(); wOrdre = @() }
    try {
        if (Test-Path $script:SvFichier) {
            $lu = Get-Content $script:SvFichier -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne (Prop $lu 'actif')) { $r.actif = [bool](Prop $lu 'actif') }
            if (Prop $lu 'delai') { $r.delai = [int](Prop $lu 'delai') }
            if ($script:Themes.Contains([string](Prop $lu 'theme'))) { $r.theme = [string](Prop $lu 'theme') }
            if (@('doux', 'neoretro') -contains [string](Prop $lu 'style')) { $r.style = [string](Prop $lu 'style') }
            if (@('jamais', 'systeme', 'toujours') -contains [string](Prop $lu 'sombre')) { $r.sombre = [string](Prop $lu 'sombre') }
            if ($null -ne (Prop $lu 'fondCartes')) { $r.fondCartes = [bool](Prop $lu 'fondCartes') }
            if ($null -ne (Prop $lu 'contourCartes')) { $r.contourCartes = [bool](Prop $lu 'contourCartes') }
            if ($null -ne (Prop $lu 'animer')) { $r.animer = [bool](Prop $lu 'animer') }
            if ($null -ne (Prop $lu 'verrou')) { $r.verrou = [bool](Prop $lu 'verrou') }
            if ($null -ne (Prop $lu 'windows')) { $r.windows = [bool](Prop $lu 'windows') }
            if (@('auto', 'direct', 'image') -contains [string](Prop $lu 'cameras')) { $r.cameras = [string](Prop $lu 'cameras') }
            # 1.96.0 : combien de minutes avant une fermeture le compte à rebours paraît (compteur.ps1).
            if ([int](Prop $lu 'preavis' 0) -ge 1) { $r.preavis = [math]::Min(60, [int](Prop $lu 'preavis' 10)) }
            # Faille 2.2-1 : le code de gestion ne vit plus sur le PC. Une ancienne empreinte, posée par
            # n'importe qui depuis l'onglet Réglages, ne vaut plus rien : on l'efface du profil.
            if ((Prop $lu 'codeHash' '') -or (Prop $lu 'codeSel' '')) { $script:SvPurger = $true }
            $r.masques = @(@(Prop $lu 'masques' @()) | ForEach-Object { [string]$_ })
            $r.cartes = @(@(Prop $lu 'cartes' @()) | ForEach-Object { [string]$_ })
            $r.figees = @(@(Prop $lu 'figees' @()) | ForEach-Object { [string]$_ })
            # 1.107.0 : les widgets de l'écran de blocage, choisis sur ce PC (masqués, ordre).
            $r.wCaches = @(@(Prop $lu 'wCaches' @()) | ForEach-Object { [string]$_ })
            $r.wOrdre = @(@(Prop $lu 'wOrdre' @()) | ForEach-Object { [string]$_ })
        }
    } catch { }
    if ($script:SvPurger) { $script:SvPurger = $false; SvEcrire $r }
    return $r
}
function SvEcrire($r) {
    try {
        $d = Split-Path $script:SvFichier -Parent
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        (@{ actif = [bool]$r.actif; delai = [int]$r.delai; theme = [string]$r.theme; sombre = [string]$r.sombre; style = [string]$r.style; fondCartes = [bool]$r.fondCartes; contourCartes = [bool]$r.contourCartes; animer = [bool]$r.animer; masques = @($r.masques); cartes = @($r.cartes); figees = @($r.figees); verrou = [bool]$r.verrou; windows = $r.windows; preavis = [int]$r.preavis; wCaches = @($r.wCaches); wOrdre = @($r.wOrdre) } | ConvertTo-Json -Compress) | Set-Content -Path $script:SvFichier -Encoding UTF8
    } catch { }
}
# 1.86.0 (point 14.4) : la variante sombre de chaque thème clair, calculée comme dans l'appli Android :
# fond presque noir teinté de l'accent, encre claire teintée du fond d'origine, accent éclairci.
function CoulMix([string]$a, [string]$b, [double]$t) {
    # Des décimaux partout : [math]::Min(1, $t) prendrait la version entière et ramènerait $t à 0.
    $t = [math]::Max(0.0, [math]::Min(1.0, $t)); $o = '#FF'
    foreach ($i in 3, 5, 7) {
        $x = [Convert]::ToInt32($a.Substring($i, 2), 16); $y = [Convert]::ToInt32($b.Substring($i, 2), 16)
        $o += ([int][math]::Max(0.0, [math]::Min(255.0, [math]::Truncate($x + ($y - $x) * $t)))).ToString('X2')
    }
    return $o
}
function CoulClarte([string]$c) {
    return (0.2126 * [Convert]::ToInt32($c.Substring(3, 2), 16) + 0.7152 * [Convert]::ToInt32($c.Substring(5, 2), 16) + 0.0722 * [Convert]::ToInt32($c.Substring(7, 2), 16)) / 255
}
function PalSombre($p) {
    if ((CoulClarte ([string]$p.Fond)) -lt 0.45) { return $p }
    $fond = CoulMix '#FF141118' ([string]$p.Or) 0.07
    $carte = CoulMix '#FF221D27' ([string]$p.Or) 0.10
    $texte = CoulMix '#FFF5EFE6' ([string]$p.Fond) 0.15
    $or = [string]$p.Or; $n = 0
    while ((CoulClarte $or) -lt 0.55 -and $n -lt 12) { $or = CoulMix $or '#FFFFFFFF' 0.12; $n++ }
    return @{ Fond = $fond; Carte = $carte; Haute = (CoulMix $carte '#FFFFFFFF' 0.06); Ligne = (CoulMix $carte $or 0.22); Or = $or; OrSombre = '#FF1A1408'
              Vert = '#FF4CC38A'; Rouge = '#FFFF6B6B'; Texte = $texte; Texte2 = (CoulMix $texte $fond 0.30); Texte3 = (CoulMix $texte $fond 0.50); Horloge = 'sombre' }
}
# Windows en mode sombre pour les applis (Paramètres > Personnalisation > Couleurs) ?
function WindowsSombre() {
    try { return ((Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) } catch { return $false }
}
function PalEffective($r) {
    $p = $script:Themes[[string]$r.theme]
    if ([string]$r.sombre -eq 'toujours' -or ([string]$r.sombre -eq 'systeme' -and (WindowsSombre))) { return (PalSombre $p) }
    return $p
}
$script:Pal = PalEffective (SvReglages)

# ------------------------------------------------------------------ L'œil de Vision
# Le même que sur la veille et sur les télés : une amande claire, l'iris pourpre et or qui regarde ici et
# là, la paupière qui cligne vite et se rouvre plus doucement. Mêmes proportions, mêmes couleurs, même rythme.
$script:Oeil = $null
$script:OeilHasard = New-Object System.Random
function OeilInstaller($toile) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $conv = New-Object System.Windows.Media.BrushConverter
    $pourpre = $conv.ConvertFromString('#C2577B'); $encre = $conv.ConvertFromString('#1B1418'); $creme = $conv.ConvertFromString('#E9E2D6')
    $or = $conv.ConvertFromString([string]$script:Pal.Or)
    $toile.Children.Clear()
    $amande = New-Object System.Windows.Shapes.Path; $amande.Fill = $creme
    $iris = New-Object System.Windows.Controls.Canvas; $iris.Width = $toile.Width; $iris.Height = $toile.Height
    $disques = @()
    foreach ($def in @(@(1.0, $pourpre, 1.0), @(0.62, $or, 1.0), @(0.34, $encre, 1.0), @(0.14, [System.Windows.Media.Brushes]::White, 0.78))) {
        $e = New-Object System.Windows.Shapes.Ellipse; $e.Fill = $def[1]; $e.Opacity = $def[2]
        $iris.Children.Add($e) | Out-Null; $disques += , @{ forme = $e; part = [double]$def[0] }
    }
    $haut = New-Object System.Windows.Shapes.Path; $haut.Stroke = $pourpre; $haut.StrokeStartLineCap = 'Round'; $haut.StrokeEndLineCap = 'Round'
    $bas = New-Object System.Windows.Shapes.Path; $bas.Stroke = $pourpre; $bas.Opacity = 0.59; $bas.StrokeStartLineCap = 'Round'; $bas.StrokeEndLineCap = 'Round'
    foreach ($x in @($amande, $iris, $haut, $bas)) { $toile.Children.Add($x) | Out-Null }
    $demiL = ([double]$toile.Width - 6) / 2; $h = $demiL / 0.03
    $haut.StrokeThickness = $h * 0.004; $bas.StrokeThickness = $h * 0.002
    $script:Oeil = @{
        inv = $inv; amande = $amande; iris = $iris; disques = $disques; haut = $haut; bas = $bas
        cx = [double]$toile.Width / 2; cy = [double]$toile.Height / 2; demiL = $demiL; demiH = $h * 0.017
        clinDebut = -9.0; prochainClin = 0.0; prochainRegard = 0.0; cibleX = 0.0; cibleY = 0.0; rx = 0.0; ry = 0.0; repos = $false
    }
    OeilDessiner 0.0
}
function OeilDessiner([double]$fermeture) {
    $o = $script:Oeil; if (-not $o) { return }
    $cx = $o.cx; $cy = $o.cy; $dl = $o.demiL; $dh = $o.demiH
    $ouv = $dh * (1 - $fermeture * 0.96); $bas = $dh * 2 * (1 - $fermeture * 0.5)
    $x0 = $cx - $dl; $x1 = $cx + $dl; $yh = $cy - $ouv * 2; $yb = $cy + $bas
    $tout = [string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##} Q {2:0.##},{5:0.##} {0:0.##},{1:0.##} Z', $x0, $cy, $cx, $yh, $x1, $yb)
    $geo = [System.Windows.Media.Geometry]::Parse($tout)
    $o.amande.Data = $geo; $o.iris.Clip = $geo
    $o.haut.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##}', $x0, $cy, $cx, $yh, $x1))
    $o.bas.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($o.inv, 'M {0:0.##},{1:0.##} Q {2:0.##},{3:0.##} {4:0.##},{1:0.##}', $x0, $cy, $cx, $yb, $x1))
    $ri = $dh * 0.95; $ix = $cx + $o.rx * $dl * 0.45; $iy = $cy + $o.ry * $dh * 0.5
    $k = 0
    foreach ($d in $o.disques) {
        $r = $ri * $d.part; $x = $ix; $y = $iy
        if ($k -eq 3) { $x = $ix - $ri * 0.28; $y = $iy - $ri * 0.3 }
        $d.forme.Width = $r * 2; $d.forme.Height = $r * 2
        [System.Windows.Controls.Canvas]::SetLeft($d.forme, $x - $r); [System.Windows.Controls.Canvas]::SetTop($d.forme, $y - $r)
        $k++
    }
}
$script:OeilChrono = [System.Diagnostics.Stopwatch]::StartNew()
$script:OeilTic = New-Object System.Windows.Threading.DispatcherTimer
$script:OeilTic.Interval = [TimeSpan]::FromMilliseconds(33)
$script:OeilTic.Add_Tick({
    try {
        $o = $script:Oeil
        if (-not $o -or -not $script:W -or -not $script:W.IsVisible) { $script:OeilTic.Stop(); return }
        $t = $script:OeilChrono.Elapsed.TotalSeconds; $h = $script:OeilHasard
        if ($t -ge $o.prochainClin) { $o.clinDebut = $t; $o.prochainClin = $t + $(if ($h.NextDouble() -lt 0.18) { 0.4 } else { 2.5 + $h.NextDouble() * 5 }) }
        $tt = $t - $o.clinDebut
        $fermeture = 0.0
        if ($tt -ge 0 -and $tt -lt 0.10) { $fermeture = $tt / 0.10 } elseif ($tt -ge 0.10 -and $tt -lt 0.26) { $fermeture = 1 - ($tt - 0.10) / 0.16 }
        if ($t -ge $o.prochainRegard) { $o.cibleX = ($h.NextDouble() - 0.5) * 1.6; $o.cibleY = ($h.NextDouble() - 0.5) * 0.9; $o.prochainRegard = $t + 1.5 + $h.NextDouble() * 4 }
        $bouge = ([Math]::Abs($o.cibleX - $o.rx) + [Math]::Abs($o.cibleY - $o.ry)) -gt 0.004
        # Rien ne bouge : on ne redessine pas.
        if ($fermeture -eq 0 -and -not $bouge) { if ($o.repos) { return }; $o.repos = $true } else { $o.repos = $false }
        $o.rx += ($o.cibleX - $o.rx) * 0.3; $o.ry += ($o.cibleY - $o.ry) * 0.3
        OeilDessiner $fermeture
    } catch { }
})

# ------------------------------------------------------------------ XAML
function CreerFenetre() {
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Vision" MinWidth="760" MinHeight="560" Width="$([int][math]::Min(940, [System.Windows.SystemParameters]::WorkArea.Width))" Height="$([int][math]::Min(780, [System.Windows.SystemParameters]::WorkArea.Height))" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        Topmost="False" ShowInTaskbar="True" FontFamily="Segoe UI">
  <Window.Resources>
    <SolidColorBrush x:Key="Fond" Color="$($script:Pal.Fond)"/>
    <SolidColorBrush x:Key="Carte" Color="$($script:Pal.Carte)"/>
    <SolidColorBrush x:Key="Haute" Color="$($script:Pal.Haute)"/>
    <SolidColorBrush x:Key="Ligne" Color="$($script:Pal.Ligne)"/>
    <SolidColorBrush x:Key="Or" Color="$($script:Pal.Or)"/>
    <SolidColorBrush x:Key="OrSombre" Color="$($script:Pal.OrSombre)"/>
    <SolidColorBrush x:Key="Vert" Color="$($script:Pal.Vert)"/>
    <SolidColorBrush x:Key="Rouge" Color="$($script:Pal.Rouge)"/>
    <SolidColorBrush x:Key="Texte" Color="$($script:Pal.Texte)"/>
    <SolidColorBrush x:Key="Texte2" Color="$($script:Pal.Texte2)"/>
    <SolidColorBrush x:Key="Texte3" Color="$($script:Pal.Texte3)"/>

    <Style x:Key="Primaire" TargetType="Button">
      <Setter Property="Background" Value="{StaticResource Or}"/>
      <Setter Property="Foreground" Value="{StaticResource OrSombre}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="16,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="12" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#FFF5CC5A"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Secondaire" TargetType="Button" BasedOn="{StaticResource Primaire}">
      <Setter Property="Background" Value="{StaticResource Haute}"/>
      <Setter Property="Foreground" Value="{StaticResource Texte}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{StaticResource Ligne}" BorderThickness="1" CornerRadius="12" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource Ligne}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource Secondaire}">
      <Setter Property="Foreground" Value="{StaticResource Rouge}"/>
    </Style>
    <Style x:Key="Onglet" TargetType="ToggleButton">
      <Setter Property="Foreground" Value="{StaticResource Texte2}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="16,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="b" Background="Transparent" CornerRadius="10" Padding="{TemplateBinding Padding}" Margin="0,0,6,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="{StaticResource Or}"/>
                <Setter Property="Foreground" Value="{StaticResource OrSombre}"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Interrupteur" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Grid Width="46" Height="26">
              <Border x:Name="piste" CornerRadius="13" Background="{StaticResource Ligne}"/>
              <Border x:Name="pouce" Width="20" Height="20" CornerRadius="10" Background="{StaticResource Texte2}" HorizontalAlignment="Left" Margin="3,0,0,0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="piste" Property="Background" Value="#FF8A2B2B"/>
                <Setter TargetName="pouce" Property="Background" Value="{StaticResource Rouge}"/>
                <Setter TargetName="pouce" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="pouce" Property="Margin" Value="0,0,3,0"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Marche" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Grid Width="46" Height="26">
              <Border x:Name="piste" CornerRadius="13" Background="{StaticResource Ligne}"/>
              <Border x:Name="pouce" Width="20" Height="20" CornerRadius="10" Background="{StaticResource Texte2}" HorizontalAlignment="Left" Margin="3,0,3,0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="piste" Property="Background" Value="{StaticResource Vert}"/>
                <Setter TargetName="pouce" Property="Background" Value="{StaticResource Fond}"/>
                <Setter TargetName="pouce" Property="HorizontalAlignment" Value="Right"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Coche" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{StaticResource Texte}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="boite" Width="22" Height="22" CornerRadius="7" Background="{StaticResource Haute}" BorderBrush="{StaticResource Ligne}" BorderThickness="1.5" VerticalAlignment="Center">
                <Path x:Name="trait" Data="M4.5,10 L8.5,14 L15,5.5" Stroke="{StaticResource OrSombre}" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="11,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="boite" Property="Background" Value="{StaticResource Or}"/>
                <Setter TargetName="boite" Property="BorderBrush" Value="{StaticResource Or}"/>
                <Setter TargetName="trait" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="boite" Property="BorderBrush" Value="{StaticResource Or}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Champ" TargetType="TextBox">
      <Setter Property="Background" Value="{StaticResource Haute}"/>
      <Setter Property="Foreground" Value="{StaticResource Texte}"/>
      <Setter Property="CaretBrush" Value="{StaticResource Or}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Ligne}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="12,9"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="12">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter Property="BorderBrush" Value="{StaticResource Or}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb><Thumb><Thumb.Template><ControlTemplate><Border Background="{StaticResource Ligne}" CornerRadius="3" Width="6"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="Cadre" CornerRadius="22" Background="{StaticResource Fond}" BorderBrush="{StaticResource Ligne}" BorderThickness="1" Margin="12">
    <Border.Effect><DropShadowEffect BlurRadius="24" ShadowDepth="0" Opacity="0.55"/></Border.Effect>
    <Grid>
    <DockPanel>
      <!-- En-tête : la poignée pour déplacer la fenêtre -->
      <Grid x:Name="Entete" DockPanel.Dock="Top" Margin="24,20,20,8" Background="Transparent">
        <StackPanel Orientation="Horizontal">
          <Grid Width="52" Height="44" Margin="0,0,12,0">
            <Image x:Name="Logo" Visibility="Collapsed"/>
            <Canvas x:Name="Oeil" Width="52" Height="44"/>
          </Grid>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Vision" FontSize="24" FontWeight="SemiBold" Foreground="{StaticResource Texte}"/>
            <TextBlock x:Name="SousTitre" Text="$([Security.SecurityElement]::Escape((T 'tray.supervision' @{ lieu = (T 'lieu_defaut') })))" FontSize="12" Foreground="{StaticResource Texte2}"/>
          </StackPanel>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
          <Border x:Name="ChipEtat" CornerRadius="10" Background="{StaticResource Haute}" Padding="12,5" Margin="0,4,10,0">
            <TextBlock x:Name="ChipEtatTexte" Text="$([Security.SecurityElement]::Escape((T 'etat.ouvert')))" FontSize="11" FontWeight="Bold" Foreground="{StaticResource Vert}"/>
          </Border>
          <Button x:Name="Plein" Style="{StaticResource Secondaire}" Padding="10,4" Content="⛶" FontSize="12" Margin="0,0,6,0" ToolTip="$([Security.SecurityElement]::Escape((T 'tray.plein_ecran')))"/>
          <Button x:Name="Fermer" Style="{StaticResource Secondaire}" Padding="10,4" Content="✕" FontSize="12"/>
        </StackPanel>
      </Grid>
      <StackPanel x:Name="Onglets" DockPanel.Dock="Top" Orientation="Horizontal" Margin="24,8,24,10"/>
      <ScrollViewer VerticalScrollBarVisibility="Auto" Margin="12,0,6,16" Padding="12,0,10,0">
        <StackPanel x:Name="Contenu" MaxWidth="1100"/>
      </ScrollViewer>
    </DockPanel>
      <!-- Le coin : la fenêtre prend la taille qu'on veut -->
      <Thumb x:Name="Coin" Width="22" Height="22" HorizontalAlignment="Right" VerticalAlignment="Bottom" Cursor="SizeNWSE">
        <Thumb.Template><ControlTemplate TargetType="Thumb"><Grid Background="Transparent"><Path Data="M6,15 L15,6 M11,15 L15,11" Stroke="{StaticResource Texte3}" StrokeThickness="1.5"/></Grid></ControlTemplate></Thumb.Template>
      </Thumb>
    </Grid>
  </Border>
</Window>
"@

$lecteur = New-Object System.Xml.XmlNodeReader $xaml
$script:W = [Windows.Markup.XamlReader]::Load($lecteur)
$W.Add_MouseLeftButtonDown({ param($s, $e) if ($e.ButtonState -eq 'Pressed' -and $script:W.WindowState -eq 'Normal') { try { $script:W.DragMove() } catch { } } })
$W.FindName('Fermer').Add_Click({ $script:Deverrouille = $false; GestionFermer; $script:W.Hide() })
# La gestion ouverte par Windows Hello se prolonge tant qu'on se sert de la fenêtre.
$W.Add_PreviewMouseDown({ GestionActivite }); $W.Add_PreviewKeyDown({ GestionActivite }); $W.Add_PreviewMouseWheel({ GestionActivite })
$script:Contenu = $W.FindName('Contenu')
$script:Onglets = $W.FindName('Onglets')
$script:logoPath = Join-Path $script:Dossier 'vision.png'
if (Test-Path $script:logoPath) {
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.UriSource = New-Object Uri($script:logoPath); $bmp.CacheOption = 'OnLoad'; $bmp.EndInit()
        $W.FindName('Logo').Source = $bmp
        $W.Icon = $bmp
    } catch { }
}
$W.Add_Closing({ param($s, $e) if ($s -ne $script:W) { return }; $e.Cancel = $true; $script:Deverrouille = $false; GestionFermer; $script:W.Hide() })
# Sans cela, une fenêtre WPF ouverte depuis une boucle Windows Forms ne reçoit pas les frappes : impossible d'écrire un mot.
try { Add-Type -AssemblyName WindowsFormsIntegration; [System.Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($W) } catch { }
$W.FindName('Plein').Add_Click({ PleinEcran })
$W.FindName('Entete').Add_MouseLeftButtonDown({ param($s, $e) if ($e.ClickCount -eq 2) { $e.Handled = $true; PleinEcran } })
$W.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'F11' -or ($e.Key -eq 'Escape' -and $script:W.WindowState -eq 'Maximized')) { $e.Handled = $true; PleinEcran } })
# Plein écran : tout l'écran, sans marge, ni ombre, ni coins ronds. Le contenu se refait à la place qu'il a.
$W.Add_StateChanged({ $plein = ($script:W.WindowState -eq 'Maximized'); $c = $script:W.FindName('Cadre')
    if ($null -eq $script:CadreOmbre) { $script:CadreOmbre = $c.Effect }
    $c.Margin = [System.Windows.Thickness]::new($(if ($plein) { 0 } else { 12 })); $c.CornerRadius = [System.Windows.CornerRadius]::new($(if ($plein) { 0 } else { 22 }))
    $c.BorderThickness = [System.Windows.Thickness]::new($(if ($plein) { 0 } else { 1 })); $c.Effect = $(if ($plein) { $null } else { $script:CadreOmbre })
    $script:W.FindName('Coin').Visibility = $(if ($plein) { 'Collapsed' } else { 'Visible' }) })
$W.FindName('Coin').Add_DragDelta({ param($s, $e)
    $script:W.Width = [math]::Max($script:W.MinWidth, $script:W.ActualWidth + $e.HorizontalChange); $script:W.Height = [math]::Max($script:W.MinHeight, $script:W.ActualHeight + $e.VerticalChange) })
$W.Add_SizeChanged({ $script:TailleTic.Stop(); $script:TailleTic.Start() })
try { OeilInstaller $W.FindName('Oeil') } catch { }
$W.Add_IsVisibleChanged({ param($s, $e) if ($s -eq $script:W -and $s.IsVisible) { $script:OeilTic.Start() } })
}
$script:CadreOmbre = $null
function PleinEcran() { $script:W.WindowState = $(if ($script:W.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) }
# Taille changée : les pages qui se calent sur la place libre se refont, une fois le mouvement fini.
$script:TailleTic = New-Object System.Windows.Threading.DispatcherTimer
$script:TailleTic.Interval = [TimeSpan]::FromMilliseconds(120)
$script:TailleTic.Add_Tick({ $script:TailleTic.Stop(); try { if ($script:W.IsVisible -and -not $script:VerrouAffiche -and 'maison', 'tableau' -contains $script:Page -and $null -eq $script:PlanSaisie) { Rafraichir } } catch { } })
function Place() {
    # La place libre pour une page : largeur, hauteur. Avant le premier affichage, celle de la fenêtre moins son cadre.
    $sv = $script:Contenu.Parent; $l = $sv.ActualWidth - 32; $h = $sv.ActualHeight - 6
    if ($l -lt 200 -or $h -lt 200) { $l = $script:W.Width - 24 - 50; $h = $script:W.Height - 24 - 148 }
    return @([double][math]::Max(600, $l), [double][math]::Max(360, $h))
}
CreerFenetre

function Pinceau([string]$cle) { return $script:W.Resources[$cle] }
function Txt([string]$t, [double]$taille = 13, [string]$couleur = 'Texte', [bool]$gras = $false, [string]$marge = '0') {
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $t; $tb.FontSize = $taille; $tb.Foreground = (Pinceau $couleur); $tb.TextWrapping = 'Wrap'
    if ($gras) { $tb.FontWeight = 'SemiBold' }
    $m = @([string]$marge -split ',' | ForEach-Object { [double]$_ })
    if ($m.Count -ge 4) { $tb.Margin = [System.Windows.Thickness]::new($m[0], $m[1], $m[2], $m[3]) } else { $tb.Margin = [System.Windows.Thickness]::new($m[0]) }
    return $tb
}
function Section([string]$t) {
    $tb = Txt $t.ToUpper() 11 'Or' $true '4,14,0,8'
    $tb.FontWeight = 'Bold'
    return $tb
}
function Carte([string]$fond = 'Carte') {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (Pinceau $fond); $b.CornerRadius = [System.Windows.CornerRadius]::new(18)
    $b.Padding = [System.Windows.Thickness]::new(18, 16, 18, 16); $b.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $sp = New-Object System.Windows.Controls.StackPanel
    $b.Child = $sp
    return $b
}
function Bouton([string]$t, [string]$style = 'Secondaire', $action = $null, $tag = $null) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $t; $b.Style = $script:W.Resources[$style]; $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0); $b.Tag = $tag
    if ($action) { $b.Add_Click($action) }
    return $b
}
function Chip([string]$t, [string]$couleur) {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (Pinceau 'Haute'); $b.CornerRadius = [System.Windows.CornerRadius]::new(10); $b.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4)
    $b.VerticalAlignment = 'Top'
    $tb = Txt $t 11 $couleur $true; $tb.FontWeight = 'Bold'; $b.Child = $tb
    return $b
}
function Rangee() { $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'; return $sp }
function Champ([string]$indice) {
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Style = $script:W.Resources['Champ']; $tb.Tag = $indice; $tb.Text = $indice; $tb.Foreground = (Pinceau 'Texte3')
    $tb.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $tb.Add_GotFocus({ param($s, $e) if ($s.Text -eq $s.Tag) { $s.Text = ''; $s.Foreground = (Pinceau 'Texte') } })
    $tb.Add_LostFocus({ param($s, $e) if (-not $s.Text) { $s.Text = $s.Tag; $s.Foreground = (Pinceau 'Texte3') } })
    return $tb
}
function Valeur($tb) { if ($tb.Text -eq $tb.Tag) { return '' } else { return $tb.Text.Trim() } }
function Separateur() {
    $b = New-Object System.Windows.Controls.Border; $b.Height = 1; $b.Background = (Pinceau 'Ligne'); $b.Margin = [System.Windows.Thickness]::new(0, 8, 0, 8); return $b
}
function Deux($gauche, $droite) {
    # Une ligne : contenu à gauche, quelque chose à droite.
    $g = New-Object System.Windows.Controls.Grid
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, 'Star')
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
    [System.Windows.Controls.Grid]::SetColumn($droite, 1)
    $droite.VerticalAlignment = 'Center'; $droite.Margin = [System.Windows.Thickness]::new(12, 0, 0, 0)
    $g.Children.Add($gauche) | Out-Null; $g.Children.Add($droite) | Out-Null
    return $g
}

# ------------------------------------------------------------------ Verrou de la fenêtre
# À l'ouverture, Vision peut demander Windows Hello (empreinte, visage, code Windows). Le verrou se remet dès
# que la fenêtre est fermée. Faille 2.2-1 : plus de code propre à Vision sur le PC. Il se choisissait
# dans l'onglet Réglages, ouvert à tous, et libérait aussi les messages bloquants : un Demandeur posait le sien.
# Le code de gestion se règle désormais dans Home Assistant, qui le vérifie (« Libérer » d'un message).
$script:Deverrouille = $false
$script:VerrouAffiche = $false
function HelloAttendre($operation, [Type]$type) {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $methode = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation*' } | Select-Object -First 1
    $tache = $methode.MakeGenericMethod($type).Invoke($null, @($operation))
    # La fenêtre continue de vivre pendant que Windows pose sa question.
    $fin = (Get-Date).AddSeconds(90)
    while (-not $tache.IsCompleted -and (Get-Date) -lt $fin) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 40 }
    if (-not $tache.IsCompleted -or $tache.IsFaulted) { return $null }
    return $tache.Result
}
function HelloDisponible() {
    if ($null -ne $script:HelloVu) { return $script:HelloVu }
    # Pendant la première vérification, la fenêtre vit encore : tout reste fermé jusqu'à la réponse.
    if ($script:HelloVerif) { return $true }
    $script:HelloVerif = $true; $vu = $false
    try {
        [void][Windows.Security.Credentials.UI.UserConsentVerifier, Windows.Security.Credentials.UI, ContentType = WindowsRuntime]
        $r = HelloAttendre ([Windows.Security.Credentials.UI.UserConsentVerifier]::CheckAvailabilityAsync()) ([Windows.Security.Credentials.UI.UserConsentVerifierAvailability])
        $vu = ([string]$r -eq 'Available')
    } catch { }
    $script:HelloVu = $vu; $script:HelloVerif = $false
    return $vu
}
function HelloDemander([string]$pourquoi = (T 'tray.ouvrir_vision')) {
    if ($script:HelloEnCours) { return $false }
    $script:HelloEnCours = $true
    try {
        $r = HelloAttendre ([Windows.Security.Credentials.UI.UserConsentVerifier]::RequestVerificationAsync($pourquoi)) ([Windows.Security.Credentials.UI.UserConsentVerificationResult])
        return ([string]$r -eq 'Verified')
    } catch { return $false } finally { $script:HelloEnCours = $false }
}
function Deverrouiller() { $script:Deverrouille = $true; $script:VerrouAffiche = $false; GestionProlonger; Rafraichir }

# 1.128.0 : la gestion (Supervision, tout le plan, le tableau de bord) s'ouvre avec Windows Hello et se referme après
# quelques minutes sans activité, ou avec la fenêtre. Ce n'est qu'un rideau devant une session laissée ouverte : les
# droits, eux, sont vérifiés par l'agent et par Home Assistant à chaque geste. Sans Windows Hello sur ce compte : ouverte.
$script:GestionJusqua = [datetime]::MinValue; $script:GestionVue = $false
function GestionReglage() {
    $p = PlanLu
    if ($null -eq $p) { $p = Prop (Lire 'etat.json') 'fenetre' $null }
    return @{ hello = [bool](Prop $p 'hello' $true); minutes = [math]::Max(2, [int](Prop $p 'minutes' 15)) }
}
function GestionOuverte() {
    if ((Get-Date) -lt $script:GestionJusqua) { return $true }
    if (-not (GestionReglage).hello) { return $true }
    return (-not (HelloDisponible))
}
function GestionProlonger() { $script:GestionJusqua = (Get-Date).AddMinutes((GestionReglage).minutes) }
function GestionActivite() { if ((Get-Date) -lt $script:GestionJusqua) { GestionProlonger } }
function GestionFermer() { $script:GestionJusqua = [datetime]::MinValue; $script:GestionVue = $false }
function GestionOuvrir() {
    if (HelloDemander) { GestionProlonger; Rafraichir }
    try { $script:W.Activate() | Out-Null } catch { }
}
function GestionConfirmer() {
    # Accorder du temps ou un accès : Windows Hello est redemandé, même gestion ouverte.
    if (-not (GestionReglage).hello -or -not (HelloDisponible)) { return $true }
    $ok = HelloDemander (T 'gestion.confirmer')
    if ($ok) { GestionProlonger }
    try { $script:W.Activate() | Out-Null } catch { }
    return $ok
}
function GestionCarte() {
    $carte = Carte; $carte.MaxWidth = 460; $carte.Margin = [System.Windows.Thickness]::new(0, 30, 0, 0); $carte.HorizontalAlignment = 'Center'
    $carte.Child.Children.Add((Txt (T 'gestion.titre') 20 'Texte' $true '0,0,0,4')) | Out-Null
    $carte.Child.Children.Add((Txt (T 'gestion.aide' @{ n = (GestionReglage).minutes }) 12 'Texte2' $false '0,0,0,14')) | Out-Null
    $b = Bouton (T 'verrou.bouton_hello') 'Primaire' { GestionOuvrir }
    $b.HorizontalAlignment = 'Left'; $carte.Child.Children.Add($b) | Out-Null
    $Contenu.Children.Add($carte) | Out-Null
}
function SousOnglets($defs, [string]$actif, [string]$variable) {
    # Une rangée de boutons ; à droite, de quoi refermer la gestion quand Windows Hello l'a ouverte.
    $r = New-Object System.Windows.Controls.WrapPanel
    foreach ($d in $defs) {
        $b = Bouton $d[1] $(if ($actif -eq $d[0]) { 'Primaire' } else { 'Secondaire' }) {
            param($s, $e)
            Set-Variable -Name ([string]$s.Tag[0]) -Value ([string]$s.Tag[1]) -Scope Script
            $script:EspaceDit = [string](Prop (Prop $script:Espace 'retour' $null) 't' ''); Rafraichir
        } @($variable, [string]$d[0])
        $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($b) | Out-Null
    }
    $droite = New-Object System.Windows.Controls.StackPanel
    if ($script:GestionVue -and (Get-Date) -lt $script:GestionJusqua) { $droite.Children.Add((Bouton (T 'gestion.fermer') 'Secondaire' { GestionFermer; $script:Vue = $null; Rafraichir })) | Out-Null }
    $l = Deux $r $droite; $l.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $Contenu.Children.Add($l) | Out-Null
    # La hauteur prise, pour les pages qui se calent sur ce qui reste.
    $l.Measure([System.Windows.Size]::new((Place)[0], [double]::PositiveInfinity)); $script:SousOngletsH = $l.DesiredSize.Height
}
$script:SousOngletsH = 0.0
function PageVerrou() {
    $script:VerrouAffiche = $true
    $carte = Carte; $carte.MaxWidth = 460; $carte.Margin = [System.Windows.Thickness]::new(0, 30, 0, 0); $carte.HorizontalAlignment = 'Center'
    $carte.Child.Children.Add((Txt (T 'verrou.titre') 20 'Texte' $true '0,0,0,4')) | Out-Null
    $carte.Child.Children.Add((Txt (T 'verrou.hello') 12 'Texte2' $false '0,0,0,14')) | Out-Null
    $bh = Bouton (T 'verrou.bouton_hello') 'Primaire' { if (HelloDemander) { Deverrouiller } else { try { $script:W.Activate() | Out-Null } catch { } } }
    $bh.HorizontalAlignment = 'Left'; $bh.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    $carte.Child.Children.Add($bh) | Out-Null
    $Contenu.Children.Add($carte) | Out-Null
}

# ------------------------------------------------------------------ Pages
$script:Page = 'maison'
$script:Vue = $null          # une sous-vue ouverte (fermés, planning, catégories) : @{ type; appareil }

function Rafraichir() {
    $etat = Lire 'etat.json'
    $ferme = ($null -ne $etat -and [bool](Prop $etat 'ferme' $false))
    $W.FindName('ChipEtatTexte').Text = $(if ($ferme) { (T 'etat.ferme') } else { (T 'etat.ouvert') })
    $W.FindName('ChipEtatTexte').Foreground = (Pinceau $(if ($ferme) { 'Rouge' } else { 'Vert' }))
    $lieu = NomLieu
    $W.FindName('SousTitre').Text = (T 'tray.supervision' @{ lieu = $lieu })
    # Verrouillée : ni onglets ni contenu tant que Windows Hello n'a pas ouvert.
    $rv = SvReglages
    if ($rv.verrou -and -not $script:Deverrouille -and (HelloDisponible)) {
        if ($script:VerrouAffiche) { return }
        $Onglets.Children.Clear(); $Contenu.Children.Clear(); PageVerrou; return
    }
    $script:VerrouAffiche = $false
    $defsOnglets = @(OngletsFenetre $etat) + , @{ id = 'reglages'; nom = (T 'tray.onglet_reglages'); blocs = @() }
    if (@($defsOnglets | ForEach-Object { $_.id }) -notcontains $script:Page) { $script:Page = [string]$defsOnglets[0].id; $script:Vue = $null }
    $Onglets.Children.Clear()
    foreach ($def in $defsOnglets) {
        $t = New-Object System.Windows.Controls.Primitives.ToggleButton
        $t.Content = $def.nom; $t.Style = $W.Resources['Onglet']; $t.Tag = $def.id; $t.IsChecked = ($script:Page -eq $def.id)
        $t.Add_Click({ param($s, $e) $script:Page = [string]$s.Tag; $script:Vue = $null; Rafraichir })
        $Onglets.Children.Add($t) | Out-Null
    }
    $blocs = @(($defsOnglets | Where-Object { $_.id -eq $script:Page } | Select-Object -First 1).blocs)
    $Contenu.Children.Clear(); $script:GestionVue = $false; $Contenu.MaxWidth = 1100; $script:SousOngletsH = 0.0
    if ('supervision', 'tableau' -contains $script:Page) {
        if (-not (GestionOuverte)) { $script:Vue = $null; GestionCarte; return }
        $script:GestionVue = $true
    }
    if ($script:Vue) { PageSousVue; return }
    switch ($script:Page) {
        'maison' { PageLieu $blocs }
        'supervision' { PageSupervision $blocs }
        'ecole' { PageEcole $blocs }
        'tableau' { PageTableau $blocs }
        'reglages' { PageReglages }
        default { PageMoi $etat $ferme }
    }
}

function OngletsFenetre($etat) {
    <# Les onglets choisis dans Home Assistant (Vision, « Fenêtre Vision des PC »), moins ceux qui n'ont rien à montrer
       ici : la gestion sans maison.json, la pièce ou l'école sans espace.json. Un onglet n'ouvre aucun droit. #>
    $parent = Test-Path (Join-Path $script:Dossier 'maison.json')
    $p = EspaceLu
    $voulus = @(@(Prop (Prop $etat 'fenetre' $null) 'onglets' @()) | Where-Object { $_ })
    if (-not $voulus.Count) {
        # Home Assistant n'a rien dit : l'ordre d'office.
        $voulus = @([pscustomobject]@{ id = 'maison'; nom = (T 'tray.onglet_espace'); blocs = @('piece', 'commande') },
            [pscustomobject]@{ id = 'supervision'; nom = (NomLieu); blocs = @('demandes', 'taches', 'personnes') },
            [pscustomobject]@{ id = 'pc'; nom = (T 'tray.onglet_moi'); blocs = @() },
            [pscustomobject]@{ id = 'ecole'; nom = (T 'espace.ecole'); blocs = @('notes', 'devoirs', 'a_faire') })
    }
    $sortie = @()
    foreach ($o in $voulus) {
        $id = [string]$o.id
        $blocs = @(@(Prop $o 'blocs' @()) | ForEach-Object { [string]$_ })
        if ($id -eq 'maison') {
            $blocs = @($blocs | Where-Object { ($_ -eq 'plan' -and $parent) -or ($_ -ne 'plan' -and $null -ne $p) })
        } elseif ($id -eq 'supervision') { if (-not $parent) { $blocs = @() } }
        elseif ($id -eq 'ecole') {
            if ($null -eq $p) { $blocs = @() }
            if ($null -eq (Prop $p 'notes' $null)) { $blocs = @($blocs | Where-Object { $_ -ne 'notes' }) }
            if ($null -eq (Prop $p 'devoirs' $null)) { $blocs = @($blocs | Where-Object { $_ -ne 'devoirs' }) }
            # Pas de questions réglées pour cette personne : ni entraînement, ni résultats.
            if ($blocs -contains 'resultats' -and $null -eq (Prop $p 'resultats' $null)) { $blocs = @($blocs | Where-Object { 'questions', 'resultats' -notcontains $_ }) }
        } elseif ($id -eq 'tableau') {
            # Un Home Assistant d'avant la 2.5.12.120 ne dit rien de cet onglet : seulement le bouton qui l'ouvre.
            if (-not $blocs.Count) { $blocs = @('lien') }
            if (-not $parent) { $blocs = @() } elseif (-not [string](Prop (PlanLu) 'tableau' '')) { $blocs = @($blocs | Where-Object { $_ -ne 'lien' }) }
        }
        elseif ($id -eq 'pc') { $blocs = @('pc') } else { continue }
        $blocs = @($blocs | Where-Object { $_ })
        if ($blocs.Count) { $sortie += , @{ id = $id; nom = [string]$o.nom; blocs = $blocs } }
    }
    if (-not $sortie.Count) { $sortie += , @{ id = 'pc'; nom = (T 'tray.onglet_moi'); blocs = @('pc') } }
    return $sortie
}

function Retour([string]$titre) {
    $r = Rangee
    $r.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $r.Children.Add((Bouton '←' 'Secondaire' { $script:Vue = $(if ($script:Vue -and $script:Vue.retour) { $script:Vue.retour } else { $null }); Rafraichir })) | Out-Null
    $t = Txt $titre 18 'Texte' $true; $t.VerticalAlignment = 'Center'
    $r.Children.Add($t) | Out-Null
    $Contenu.Children.Add($r) | Out-Null
}

# ---- La maison -------------------------------------------------------------
function ResumeAppareil($a) {
    $d = Prop $a 'derogation'
    if ($d) {
        $fin = [double](Prop $d 'fin' 0)
        $ferme = ([string](Prop $d 'mode') -eq 'locked')
        if ($fin -gt 0) {
            $h = Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds([long]$fin))
            if ($ferme) { return (T 'resume.ferme_gestionnaire_jusqua' @{ heure = $h }) } else { return (T 'resume.ouvert_gestionnaire_jusqua' @{ heure = $h }) }
        }
        if ($ferme) { return (T 'resume.ferme_gestionnaire_creneau') } else { return (T 'resume.ouvert_gestionnaire_creneau') }
    }
    if ([bool](Prop $a 'verrouille' $false)) { $h = Heure ([string](Prop $a 'prochain')); if ($h) { return (T 'resume.reouverture' @{ heure = $h }) } else { return (T 'resume.ferme_planning') } }
    $h = Heure ([string](Prop $a 'prochain_verrou'))
    if ($h) { return (T 'resume.fermeture_prevue' @{ heure = $h }) } else { return (T 'resume.aucune_fermeture') }
}

$script:SuperOnglet = 'suivi'
function PageSupervision($blocs) {
    $maison = Lire 'maison.json'
    if ($null -eq $maison) { $Contenu.Children.Add((Txt (T 'maison.chargement') 13 'Texte2')) | Out-Null; return }
    $suivi = @($blocs | Where-Object { $_ -ne 'resultats' }).Count -gt 0
    $defs = @()
    if ($suivi) { $defs += , @('suivi', (T 'gestion.suivi')) }
    if ($blocs -contains 'resultats' -and $null -ne (Prop $maison 'resultats' $null)) { $defs += , @('resultats', (T 'resultats.titre')) }
    if (@($defs | ForEach-Object { $_[0] }) -notcontains $script:SuperOnglet) { $script:SuperOnglet = $(if ($defs.Count) { $defs[0][0] } else { 'suivi' }) }
    SousOnglets $(if ($defs.Count -gt 1) { $defs } else { @() }) $script:SuperOnglet 'SuperOnglet'
    if ($script:SuperOnglet -eq 'resultats') { SupervisionResultats $maison } elseif ($suivi) { PageMaison $maison $blocs }
}
function SupervisionResultats($maison) {
    $grille = New-Object System.Windows.Controls.Primitives.UniformGrid; $grille.Columns = [math]::Min(3, [math]::Max(2, @((Prop $maison 'resultats' $null).PSObject.Properties).Count)); $grille.VerticalAlignment = 'Top'
    foreach ($x in @((Prop $maison 'resultats' $null).PSObject.Properties)) {
        $c = Carte; $c.Margin = [System.Windows.Thickness]::new(0, 0, 12, 12)
        $c.Child.Children.Add((Txt (PrenomDe $maison ([string]$x.Name)) 17 'Texte' $true)) | Out-Null
        ResultatsDans $c.Child $x.Value 3
        $grille.Children.Add($c) | Out-Null
    }
    if (-not $grille.Children.Count) { $Contenu.Children.Add((Txt (T 'resultats.vide') 13 'Texte2')) | Out-Null }
    $Contenu.Children.Add($grille) | Out-Null
}
# Les réponses d'une personne : aujourd'hui, 30 jours, une barre par jour, puis les matières les plus travaillées.
function ResultatsDans($sp, $r, [int]$matieres = 5) {
    $j = Prop $r 'aujourdhui' $null; $p = Prop $r 'periode' $null
    if ([int](Prop $p 'total' 0) -eq 0) { $sp.Children.Add((Txt (T 'resultats.vide') 13 'Texte2' $false '0,6,0,0')) | Out-Null; return }
    $l = Rangee; $l.Margin = [System.Windows.Thickness]::new(0, 8, 0, 4)
    foreach ($def in @(@((T 'resultats.aujourdhui'), $j), @((T 'resultats.mois'), $p))) {
        $b = New-Object System.Windows.Controls.StackPanel; $b.Margin = [System.Windows.Thickness]::new(0, 0, 28, 0)
        $total = [int](Prop $def[1] 'total' 0)
        $b.Children.Add((Txt $(if ($total) { "$([int](Prop $def[1] 'taux' 0)) %" } else { [string][char]0x2013 }) 22 'Or' $true)) | Out-Null
        $b.Children.Add((Txt $def[0] 12 'Texte')) | Out-Null
        $b.Children.Add((Txt (T 'resultats.score' @{ justes = [int](Prop $def[1] 'justes' 0); total = $total }) 11 'Texte2')) | Out-Null
        $l.Children.Add($b) | Out-Null
    }
    $sp.Children.Add($l) | Out-Null
    $jours = @(@(Prop $r 'courbe' @()) | Where-Object { $_ })
    $max = 1; foreach ($d in $jours) { $max = [math]::Max($max, [int]$d.justes + [int]$d.fausses) }
    $barres = Rangee; $barres.Margin = [System.Windows.Thickness]::new(0, 8, 0, 8)
    foreach ($d in $jours) {
        $col = New-Object System.Windows.Controls.StackPanel; $col.Width = 34; $col.VerticalAlignment = 'Bottom'
        $col.ToolTip = (T 'resultats.score' @{ justes = [int]$d.justes; total = ([int]$d.justes + [int]$d.fausses) })
        foreach ($m in @(@([int]$d.fausses, 'Rouge'), @([int]$d.justes, 'Vert'))) {
            if ($m[0] -le 0) { continue }
            $x = New-Object System.Windows.Controls.Border; $x.Width = 18; $x.Height = [math]::Max(3, 56.0 * $m[0] / $max); $x.Background = (Pinceau $m[1])
            $x.CornerRadius = [System.Windows.CornerRadius]::new(3); $x.Margin = [System.Windows.Thickness]::new(0, 0, 0, 2); $col.Children.Add($x) | Out-Null
        }
        $jour = [datetime]::ParseExact([string]$d.jour, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $n = Txt $jour.ToString('ddd') 10 'Texte2'; $n.TextAlignment = 'Center'; $n.TextWrapping = 'NoWrap'; $col.Children.Add($n) | Out-Null
        $barres.Children.Add($col) | Out-Null
    }
    $sp.Children.Add($barres) | Out-Null
    foreach ($t in @(@(Prop $r 'themes' @()) | Where-Object { $_ } | Select-Object -First $matieres)) {
        $total = [int]$t.justes + [int]$t.fausses
        $nom = Txt ([string]$t.nom) 13 'Texte'
        $l = Deux $nom (Txt (T 'resultats.score' @{ justes = [int]$t.justes; total = $total }) 12 'Texte2'); $l.Margin = [System.Windows.Thickness]::new(0, 6, 0, 3)
        $sp.Children.Add($l) | Out-Null
        $fond = New-Object System.Windows.Controls.Grid; $fond.Height = 6
        foreach ($m in @(@([double]$t.justes, 'Vert'), @([double]$t.fausses, 'Rouge'))) {
            $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = [System.Windows.GridLength]::new($m[0], 'Star'); $fond.ColumnDefinitions.Add($cd)
            $x = New-Object System.Windows.Controls.Border; $x.Background = (Pinceau $m[1]); $x.CornerRadius = [System.Windows.CornerRadius]::new(3); $x.Margin = [System.Windows.Thickness]::new(0, 0, 2, 0)
            [System.Windows.Controls.Grid]::SetColumn($x, $fond.ColumnDefinitions.Count - 1); $fond.Children.Add($x) | Out-Null
        }
        $sp.Children.Add($fond) | Out-Null
    }
}

function PageMaison($maison, $blocs) {
    $demandes = @($(if ($blocs -contains 'demandes') { Prop $maison 'demandes' @() }) | Where-Object { $_ })
    # Module Demandes coupé : la section disparaît (Home Assistant garde ce qui attendait).
    if ($demandes.Count -gt 0 -and (ModuleActif 'demandes')) {
        # Les demandes d'accès, puis les tâches à valider, chacune sous son titre.
        $acces = @($demandes | Where-Object { [string](Prop $_ 'genre') -ne 'tache' })
        $aValider = @($demandes | Where-Object { [string](Prop $_ 'genre') -eq 'tache' })
        $rang = 0
        foreach ($d in @($acces + $aValider)) {
            if ($rang -eq 0 -and $acces.Count -gt 0) { $Contenu.Children.Add((Section (T 'maison.demandes'))) | Out-Null }
            if ($rang -eq $acces.Count) { $Contenu.Children.Add((Section (T 'taches.a_valider'))) | Out-Null }
            $rang++
            $c = Carte 'Haute'; $sp = $c.Child
            # 1.117.0 : une tâche déclarée faite se valide ou se refuse, rien d'autre.
            $tache = ([string](Prop $d 'genre') -eq 'tache')
            $titre = if ($tache) { T 'taches.demande' @{ prenom = [string](Prop $d 'prenom'); tache = [string](Prop $d 'tache') } }
                     else { T 'maison.demande_de' @{ prenom = [string](Prop $d 'prenom'); libelle = [string](Prop $d 'libelle') } }
            $sp.Children.Add((Txt $titre 15 'Texte' $true)) | Out-Null
            $det = @()
            if (Prop $d 'lien') { $det += [string](Prop $d 'lien') }
            if (Prop $d 'motif') { $det += (T 'maison.motif_cite' @{ motif = [string](Prop $d 'motif') }) }
            if (Prop $d 'raison') { $det += (T 'maison.ferme_car' @{ raison = [string](Prop $d 'raison') }) }
            $duree = [string](Prop $d 'duree'); $cats = @(Prop $d 'etiquettes' @())
            switch ($duree) {
                '1h' { $det += (T 'maison.souhait_1h') }
                'toujours' { $det += (T 'maison.souhait_toujours') }
                'categorie' { $det += $(if ($cats.Count) { (T 'maison.souhait_categorie_liste' @{ categories = ($cats -join ', ') }) } else { (T 'maison.souhait_categorie') }) }
            }
            if ($det.Count) { $sp.Children.Add((Txt ($det -join '   ') 12 'Texte2' $false '0,4,0,0')) | Out-Null }
            $r = Rangee; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
            # 1.92.0 (refonte des autorisations, HA 2.5.0) : 15 min, 1 h, Exception, Toujours disponible, (Catégorie), Refuser.
            # (texte, décision, minutes, style, mode)
            $choix = @(
                @((T 'maison.bouton_15'), 'temporaire', 15, 'Secondaire', ''),
                @((T 'maison.bouton_1h'), 'temporaire', 60, $(if ($duree -eq '1h' -or -not $duree) { 'Primaire' } else { 'Secondaire' }), ''),
                @((T 'maison.bouton_exception'), 'accorder', 0, $(if ($duree -eq 'toujours') { 'Primaire' } else { 'Secondaire' }), 'exception'),
                @((T 'maison.bouton_toujours_dispo'), 'accorder', 0, 'Secondaire', 'toujours'))
            if ($cats.Count) { $choix += ,@((T 'maison.bouton_categorie'), 'categorie', 0, $(if ($duree -eq 'categorie') { 'Primaire' } else { 'Secondaire' }), '') }
            if ($tache) { $choix = @(, @((T 'taches.valider'), 'oui', 0, 'Primaire', '')) }
            $choix += ,@((T 'maison.bouton_refuser'), 'non', 0, 'Danger', '')
            if ($tache) {
                $choix[0][0] += (AvecMinutes '+' (Prop $d 'gain' 0))
                $choix[-1][0] += (AvecMinutes ([string][char]0x2212) (Prop $d 'perte' 0))
            }
            foreach ($def in $choix) {
                $r.Children.Add((Bouton $def[0] $def[3] {
                    param($s, $e); $t = $s.Tag
                    if ([string]$t.decision -ne 'non' -and -not (GestionConfirmer)) { return }
                    Agir @{ action = 'acces'; pc = [string]$t.pc; demande = [string]$t.id; decision = [string]$t.decision; minutes = [int]$t.minutes; mode = [string]$t.mode }
                    $s.Parent.IsEnabled = $false
                    # Répondu : la demande quitte l'écran tout de suite, sans attendre le prochain relevé.
                    try { $s.Parent.Parent.Parent.Visibility = 'Collapsed' } catch { }
                } @{ pc = (Prop $d 'pc'); id = (Prop $d 'id'); decision = $def[1]; minutes = $def[2]; mode = $def[4] })) | Out-Null
            }
            $sp.Children.Add($r) | Out-Null
            if (-not $tache) { $sp.Children.Add((Txt (T 'maison.aide_choix') 11 'Texte3' $false '0,8,0,0')) | Out-Null }
            $Contenu.Children.Add($c) | Out-Null
        }
    }
    # 1.117.0 : les tâches de la maison (Home Assistant 2.5.12.91) ; un clic ouvre leur écran.
    $tm = $(if ($blocs -contains 'taches') { Prop $maison 'taches' } else { $null })
    if ($null -ne $tm) {
        $c = Carte; $c.Cursor = [System.Windows.Input.Cursors]::Hand
        $c.Add_MouseLeftButtonUp({ $script:Vue = @{ type = 'taches' }; Rafraichir })
        $gauche = New-Object System.Windows.Controls.StackPanel
        $gauche.Children.Add((Txt (T 'taches.titre') 17 'Texte' $true)) | Out-Null
        # Une tâche déclarée faite attend une validation : elle n'est plus « à faire ».
        $nb = @(@(Prop $tm 'liste' @()) | Where-Object { $_ -and -not [bool](Prop $_ 'attente' $false) }).Count
        $gauche.Children.Add((Txt $(if ($nb) { (Tn 'taches.a_faire' $nb) } else { (T 'taches.aucune') }) 12 'Texte2')) | Out-Null
        $c.Child.Children.Add((Deux $gauche (Txt ([string][char]0x203A) 20 'Texte3'))) | Out-Null
        $Contenu.Children.Add($c) | Out-Null
    }
    if ($blocs -notcontains 'personnes') { return }
    # Les actifs : une carte par personne, tous ses appareils dessus. Un clic ouvre sa fiche. Deux par rangée.
    $Contenu.Children.Add((Section (T 'maison.les_actifs'))) | Out-Null
    $deuxPar = New-Object System.Windows.Controls.Primitives.UniformGrid; $deuxPar.Columns = 2; $deuxPar.VerticalAlignment = 'Top'
    $groupes = @(GroupesMaison $maison)
    if ($groupes.Count -eq 0) { $Contenu.Children.Add((Txt (T 'maison.aucun_inscrit') 13 'Texte2')) | Out-Null }
    foreach ($g in $groupes) {
        $c = Carte; $sp = $c.Child
        $c.Cursor = [System.Windows.Input.Cursors]::Hand; $c.Tag = [string]$g.entite
        $c.Add_MouseLeftButtonUp({ param($s, $e) $script:Vue = @{ type = 'personne'; personne = [string]$s.Tag }; Rafraichir })
        $enLigne = @($g.appareils | Where-Object { [bool](Prop $_ 'en_ligne' $false) })
        $ouverts = @($enLigne | Where-Object { -not [bool](Prop $_ 'verrouille' $false) })
        $etatTxt = (T 'etat.hors_ligne'); $coul = 'Texte3'
        if ($ouverts.Count -gt 0) { $etatTxt = (T 'etat.ouvert'); $coul = 'Vert' } elseif ($enLigne.Count -gt 0) { $etatTxt = (T 'etat.ferme'); $coul = 'Rouge' }
        $gauche = New-Object System.Windows.Controls.StackPanel
        $gauche.Children.Add((Txt ([string]$g.prenom) 17 'Texte' $true)) | Out-Null
        $n = $g.appareils.Count
        $gauche.Children.Add((Txt $(if ($n -eq 0) { (T 'maison.aucun_appareil') } else { (Tn 'maison.appareils' $n) }) 12 'Texte2')) | Out-Null
        $droite = Rangee
        $droite.Children.Add((Chip $etatTxt $coul)) | Out-Null
        $fl = Txt '›' 20 'Texte3'; $fl.Margin = [System.Windows.Thickness]::new(12, -4, 0, 0); $droite.Children.Add($fl) | Out-Null
        $sp.Children.Add((Deux $gauche $droite)) | Out-Null
        foreach ($a in $g.appareils) {
            $et = EtatAppareil $a
            $ligne = (IconeAppareil $a) + [string](Prop $a 'nom') + '  ·  ' + $et[0].ToLower()
            $foc = [string](Prop $a 'focus_libelle'); if (-not $foc) { $foc = [string](Prop $a 'focus') }
            if ([bool](Prop $a 'en_ligne' $false) -and $foc -and -not [bool](Prop $a 'verrouille' $false)) { $ligne += '  ·  ' + $foc }
            $d = Prop $a 'derogation'
            if ($d -and [string](Prop $d 'mode') -eq 'open') { $ligne += '  ·  ' + (ResumeAppareil $a).ToLower() }
            $sp.Children.Add((Txt $ligne 12 'Texte2' $false '0,6,0,0')) | Out-Null
        }
        $c.Margin = [System.Windows.Thickness]::new(0, 0, 12, 12); $deuxPar.Children.Add($c) | Out-Null
    }
    $Contenu.Children.Add($deuxPar) | Out-Null
    $Contenu.Children.Add((Txt (T 'maison.actualise' @{ heure = (Format-Heure (Get-Date) -Locale) }) 11 'Texte3' $false '4,4,0,0')) | Out-Null
}

# ---- Les actifs : personnes et appareils -----------------------------------
function IconeAppareil($a) { if ([bool](Prop $a 'android' $false)) { return '📱 ' } else { return '💻 ' } }
function EtatAppareil($a) {
    if (-not [bool](Prop $a 'en_ligne' $false)) { return @((T 'etat.hors_ligne'), 'Texte3') }
    if ([bool](Prop $a 'verrouille' $false)) { return @((T 'etat.ferme'), 'Rouge') }
    return @((T 'etat.ouvert'), 'Vert')
}
# Les appareils d'une personne : la liste que donne Home Assistant (les siens, puis ceux qu'elle partage).
function AppareilsDe($maison, $p) {
    $tous = @(Prop $maison 'appareils' @())
    $ent = [string](Prop $p 'entite')
    $ids = @(Prop $p 'appareils' @())
    if ($ids.Count -gt 0) {
        $sortie = @()
        foreach ($i in $ids) { foreach ($a in $tous) { if ([string](Prop $a 'id') -eq [string]$i) { $sortie += $a } } }
        return $sortie
    }
    return @($tous | Where-Object { [string](Prop $_ 'personne') -eq $ent })
}
# Une entrée par personne, puis les appareils que personne ne revendique.
function GroupesMaison($maison) {
    $sortie = @(); $pris = @{}
    foreach ($p in @(Prop $maison 'personnes' @())) {
        $siens = @(AppareilsDe $maison $p)
        foreach ($a in $siens) { $pris[[string](Prop $a 'id')] = $true }
        $sortie += , @{ entite = [string](Prop $p 'entite'); prenom = [string](Prop $p 'prenom'); personne = $p; appareils = $siens }
    }
    # Une personne de Home Assistant qui n'a encore aucun appareil : c'est depuis sa fiche qu'on lui en donne un.
    foreach ($m in @(Prop $maison 'maison' @())) {
        $e = [string](Prop $m 'entite')
        if (-not @($sortie | Where-Object { $_.entite -eq $e }).Count) { $sortie += , @{ entite = $e; prenom = [string](Prop $m 'prenom'); personne = $m; appareils = @() } }
    }
    $seuls = @(@(Prop $maison 'appareils' @()) | Where-Object { -not $pris.ContainsKey([string](Prop $_ 'id')) })
    if ($seuls.Count -gt 0) { $sortie += , @{ entite = ''; prenom = (T 'maison.sans_personne'); personne = $null; appareils = $seuls } }
    return $sortie
}
function PrenomDe($maison, [string]$entite) {
    foreach ($m in @(Prop $maison 'maison' @())) { if ([string](Prop $m 'entite') -eq $entite) { return [string](Prop $m 'prenom') } }
    return ($entite -split '\.')[-1]
}
function PartageTexte($maison, $a) {
    if ([bool](Prop $a 'partage_tous' $false)) { return (T 'partage.a_tout_le_monde') }
    $qui = @(Prop $a 'proprietaires' @())
    if ($qui.Count -gt 1) { return (T 'partage.partage_avec' @{ noms = ((@($qui | ForEach-Object { PrenomDe $maison ([string]$_) })) -join ', ') }) }
    return ''
}
function DureeMin([int]$m) {
    if ($m -lt 60) { return (T 'duree.min' @{ m = $m }) }
    $h = [Math]::Floor($m / 60); $r = $m % 60
    if ($r) { return (T 'duree.h_min' @{ h = $h; m = ('{0:00}' -f $r) }) } else { return (T 'duree.h' @{ h = $h }) }
}

# Après un geste, l'agent envoie puis relit la maison : la fiche se redessine d'elle-même quelques secondes plus tard.
$script:ApresGeste = New-Object System.Windows.Threading.DispatcherTimer
$script:ApresGeste.Interval = [TimeSpan]::FromSeconds(4)
$script:ApresGesteReste = 0
$script:ApresGeste.Add_Tick({
    try {
        $script:ApresGesteReste = $script:ApresGesteReste - 1
        if ($script:ApresGesteReste -le 0) { $script:ApresGeste.Stop() }
        if ($script:W.IsVisible -and $script:Vue -and @('personne', 'partage', 'ajout', 'taches') -contains [string]$script:Vue.type -and -not $script:Vue.temps) { Rafraichir }
    } catch { }
})
function RelireBientot() { $script:ApresGesteReste = 3; $script:ApresGeste.Stop(); $script:ApresGeste.Start() }

# Donner du temps : la durée d'abord, l'appareil ensuite. Un seul appareil : pas de seconde question.
function DonnerTemps([int]$minutes, $ids) {
    $ids = @($ids | ForEach-Object { [string]$_ })
    if ($ids.Count -eq 0 -or $minutes -lt 1 -or -not (GestionConfirmer)) { return }
    # Pendant la question de Windows, la fiche a pu être quittée.
    if (-not $script:Vue) { return }
    Agir @{ action = 'temps'; pc = $ids[0]; appareils = $ids; minutes = $minutes }
    $script:Vue.temps = $null
    $script:Vue.dit = (T 'temps.donne' @{ duree = (DureeMin $minutes) })
    Rafraichir; RelireBientot
}
function ChoisirDuree([int]$minutes, [bool]$autre) {
    $maison = Lire 'maison.json'
    $g = @(GroupesMaison $maison) | Where-Object { $_.entite -eq [string]$script:Vue.personne } | Select-Object -First 1
    if (-not $g) { return }
    $siens = @($g.appareils)
    if (-not $autre -and $siens.Count -eq 1) { DonnerTemps $minutes @([string](Prop $siens[0] 'id')); return }
    # Cochés d'avance : ce qui sert en ce moment ; sinon tout.
    $choix = @{}
    if ($script:Vue.temps) { $choix = $script:Vue.temps.choix }
    else {
        $actifs = @($siens | Where-Object { [bool](Prop $_ 'en_ligne' $false) -and [int](Prop $_ 'inactif_s' 0) -le 300 })
        if ($actifs.Count -eq 0) { $actifs = $siens }
        foreach ($a in $actifs) { $choix[[string](Prop $a 'id')] = $true }
    }
    $script:Vue.temps = @{ minutes = $minutes; autre = $autre; choix = $choix }
    $script:Vue.dit = ''
    Rafraichir
}

function VuePersonne() {
    $maison = Lire 'maison.json'
    $g = @(GroupesMaison $maison) | Where-Object { $_.entite -eq [string]$script:Vue.personne } | Select-Object -First 1
    if (-not $g) { $Contenu.Children.Add((Txt (T 'personne.plus_aucun_appareil') 13 'Texte2')) | Out-Null; return }
    $siens = @($g.appareils); $prenom = [string]$g.prenom; $ent = [string]$g.entite
    $ici = @{ type = 'personne'; personne = $ent }

    # --- Ajouter du temps (sans plages ni temps d'écran, il n'y a rien à prolonger)
    if ($siens.Count -gt 0 -and ((ModuleActif 'plages') -or (ModuleActif 'temps'))) {
        $Contenu.Children.Add((Section (T 'personne.ajouter_temps'))) | Out-Null
        $c = Carte; $sp = $c.Child
        $t = $script:Vue.temps
        $r = Rangee
        foreach ($def in @(@((T 'personne.plus_30'), 30), @((T 'personne.plus_1h'), 60))) {
            $style = if ($t -and -not $t.autre -and [int]$t.minutes -eq [int]$def[1]) { 'Primaire' } else { 'Secondaire' }
            $r.Children.Add((Bouton $def[0] $style { param($s, $e) ChoisirDuree ([int]$s.Tag) $false } $def[1])) | Out-Null
        }
        $r.Children.Add((Bouton (T 'personne.autre') $(if ($t -and $t.autre) { 'Primaire' } else { 'Secondaire' }) { ChoisirDuree 0 $true })) | Out-Null
        $sp.Children.Add($r) | Out-Null
        if ($t) {
            $sp.Children.Add((Separateur)) | Out-Null
            $champ = $null
            if ($t.autre) {
                $sp.Children.Add((Txt (T 'personne.combien_minutes') 12 'Texte2' $false '0,4,0,6')) | Out-Null
                $champ = Champ (T 'personne.exemple_45')
                $champ.Width = 180; $champ.HorizontalAlignment = 'Left'
                $sp.Children.Add($champ) | Out-Null
            }
            if ($siens.Count -gt 1) {
                $sp.Children.Add((Txt (T 'personne.quel_appareil') 13 'Texte' $true '0,4,0,2')) | Out-Null
                foreach ($a in $siens) {
                    $id = [string](Prop $a 'id')
                    $lib = (IconeAppareil $a) + [string](Prop $a 'nom')
                    if (-not [bool](Prop $a 'en_ligne' $false)) { $lib += (T 'personne.hors_ligne_suffixe') }
                    $sp.Children.Add((Coche $lib ([bool]$t.choix[$id]) { param($s, $e) $script:Vue.temps.choix[[string]$s.Tag] = [bool]$s.IsChecked } $id)) | Out-Null
                }
            }
            $erreur = Txt '' 12 'Rouge' $false '0,6,0,0'; $erreur.Visibility = 'Collapsed'
            $r2 = Rangee; $r2.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
            $libelle = if ($t.autre) { (T 'personne.donner_ce_temps') } else { (T 'personne.donner_duree' @{ duree = (DureeMin ([int]$t.minutes)) }) }
            $r2.Children.Add((Bouton $libelle 'Primaire' {
                param($s, $e); $x = $s.Tag
                $min = [int]$script:Vue.temps.minutes
                if ($x.champ) {
                    $min = 0; [void][int]::TryParse((Valeur $x.champ), [ref]$min)
                    if ($min -lt 5 -or $min -gt 720) { $x.erreur.Text = (T 'personne.duree_invalide'); $x.erreur.Visibility = 'Visible'; return }
                }
                $ids = @($script:Vue.temps.choix.GetEnumerator() | Where-Object { $_.Value } | ForEach-Object { [string]$_.Key })
                if ($x.seul) { $ids = @($x.seul) }
                if ($ids.Count -eq 0) { $x.erreur.Text = (T 'personne.coche_un_appareil'); $x.erreur.Visibility = 'Visible'; return }
                DonnerTemps $min $ids
            } @{ champ = $champ; erreur = $erreur; seul = $(if ($siens.Count -eq 1) { [string](Prop $siens[0] 'id') } else { $null }) })) | Out-Null
            $r2.Children.Add((Bouton (T 'commun.annuler') 'Secondaire' { $script:Vue.temps = $null; Rafraichir })) | Out-Null
            $sp.Children.Add($r2) | Out-Null
            $sp.Children.Add($erreur) | Out-Null
        }
        if ($script:Vue.dit) { $sp.Children.Add((Txt ([string]$script:Vue.dit) 12 'Vert' $false '0,10,0,0')) | Out-Null }
        # Le temps déjà accordé, qu'on peut reprendre.
        foreach ($a in $siens) {
            $d = Prop $a 'derogation'
            if (-not $d -or [string](Prop $d 'mode') -ne 'open') { continue }
            $sp.Children.Add((Separateur)) | Out-Null
            $ligne = Txt ((IconeAppareil $a) + (T 'commun.nom_valeur' @{ nom = [string](Prop $a 'nom'); valeur = (ResumeAppareil $a).ToLower() })) 12 'Texte2'
            $ligne.VerticalAlignment = 'Center'
            $sp.Children.Add((Deux $ligne (Bouton (T 'commun.retirer') 'Secondaire' {
                param($s, $e)
                Agir @{ action = 'annuler'; pc = [string]$s.Tag; minutes = 0 }
                $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
            } ([string](Prop $a 'id'))))) | Out-Null
        }
        $Contenu.Children.Add($c) | Out-Null
    }

    # --- Ses appareils
    $Contenu.Children.Add((Section $(if ($ent) { (T 'personne.ses_appareils') } else { (T 'personne.appareils_sans_personne') }))) | Out-Null
    if ($siens.Count -eq 0) { $Contenu.Children.Add((Txt (T 'personne.aucun_appareil') 13 'Texte2' $false '4,0,0,10')) | Out-Null }
    foreach ($a in $siens) {
        $c = Carte; $sp = $c.Child
        $et = EtatAppareil $a
        $gauche = New-Object System.Windows.Controls.StackPanel
        $gauche.Children.Add((Txt ((IconeAppareil $a) + [string](Prop $a 'nom')) 15 'Texte' $true)) | Out-Null
        $part = PartageTexte $maison $a
        if ($part) { $gauche.Children.Add((Txt $part 11 'Texte3' $false '0,2,0,0')) | Out-Null }
        $sp.Children.Add((Deux $gauche (Chip $et[0] $et[1]))) | Out-Null
        $l2 = ResumeAppareil $a
        $u = Prop $a 'usage'
        if ($u) { $l2 = $l2 + (T 'personne.ecran_aujourdhui' @{ min = [int](Prop $u 'actif' 0) }) }
        $foc = [string](Prop $a 'focus_libelle'); if (-not $foc) { $foc = [string](Prop $a 'focus') }
        if ([bool](Prop $a 'en_ligne' $false) -and $foc) { $l2 = $l2 + (T 'personne.en_ce_moment' @{ appli = $foc }) }
        $sp.Children.Add((Txt $l2 12 'Texte2' $false '0,10,0,0')) | Out-Null
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
        $gestes = @()
        if (-not [bool](Prop $a 'verrouille' $false)) { $gestes += , @((T 'personne.fermer'), 'fermer', 'Danger') }
        if (Prop $a 'derogation') { $gestes += , @((T 'personne.revenir_planning'), 'annuler', 'Secondaire') }
        foreach ($def in $gestes) {
            $b = Bouton $def[0] $def[2] {
                param($s, $e); $x = $s.Tag
                Agir @{ action = [string]$x.action; pc = [string]$x.pc; minutes = 0 }
                $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
            } @{ action = $def[1]; pc = (Prop $a 'id') }
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $r.Children.Add($b) | Out-Null
        }
        # Le planning est celui de la personne : il s'ouvre plus bas, avec ses règles. Un appareil qui n'est pas
        # le sien (partagé, ou sans personne) garde le sien, ici.
        # La virgule compte : sans elle PowerShell aplatit la liste, et le bouton se découpait en « C » et « f ».
        # Seulement ce que les modules actifs permettent (VueAutorisee) ; « À qui est-il ? » est du socle.
        $toutes = @(, @((T 'personne.vue_fermes'), 'fermes'))
        if ($null -ne (Prop $a 'logiciels')) { $toutes += , @((T 'personne.vue_logiciels'), 'logiciels') }
        if (-not $ent -or [string](Prop $a 'personne') -ne $ent) { $toutes += , @((T 'personne.vue_son_planning'), 'planning') }
        $toutes += , @((T 'personne.vue_mot'), 'mot'); $toutes += , @((T 'personne.vue_partage'), 'partage')
        $vues = @()
        foreach ($def in $toutes) { if (VueAutorisee ([string]$def[1])) { $vues += , $def } }
        foreach ($def in $vues) {
            $b = Bouton $def[0] 'Secondaire' {
                param($s, $e); $x = $s.Tag
                $script:Vue = @{ type = $x.type; appareil = $x.appareil; retour = $x.retour }; Rafraichir
            } @{ type = $def[1]; appareil = $a; retour = $ici }
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $r.Children.Add($b) | Out-Null
        }
        $sp.Children.Add($r) | Out-Null
        $Contenu.Children.Add($c) | Out-Null
    }

    if ($ent) {
        $plus = Bouton (T 'personne.ajouter_appareil') 'Secondaire' {
            param($s, $e); $script:Vue = @{ type = 'ajout'; personne = [string]$s.Tag; retour = @{ type = 'personne'; personne = [string]$s.Tag } }; Rafraichir
        } $ent
        $plus.HorizontalAlignment = 'Left'; $plus.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
        $Contenu.Children.Add($plus) | Out-Null
    }

    # --- Ce qui vaut pour la personne, sur tous ses appareils à elle
    if ($ent) {
        $propre = $null
        $principal = [string](Prop $g.personne 'principal')
        foreach ($a in $siens) { if ($principal -and [string](Prop $a 'id') -eq $principal) { $propre = $a } }
        if (-not $propre) { $propre = $siens | Where-Object { [string](Prop $_ 'personne') -eq $ent } | Select-Object -First 1 }
        $Contenu.Children.Add((Section (T 'personne.regles_de' @{ prenom = $prenom }))) | Out-Null
        $c = Carte; $sp = $c.Child
        # Seulement les règles des modules actifs.
        $regles = @()
        foreach ($def in @(@((T 'personne.regle_planning'), 'planning'), @((T 'personne.regle_categories'), 'categories'), @((T 'personne.regle_autorisations'), 'exceptions'), @((T 'personne.regle_temps'), 'temps'))) { if (VueAutorisee ([string]$def[1])) { $regles += , $def } }
        if ($propre -and $regles.Count -eq 0) {
            $sp.Children.Add((Txt (T 'personne.aucune_regle') 12 'Texte2')) | Out-Null
        } elseif ($propre) {
            $sp.Children.Add((Txt (T 'personne.regles_valent' @{ prenom = $prenom }) 12 'Texte2' $false '0,0,0,10')) | Out-Null
            $r = New-Object System.Windows.Controls.WrapPanel
            foreach ($def in $regles) {
                $b = Bouton $def[0] 'Secondaire' {
                    param($s, $e); $x = $s.Tag
                    $script:Vue = @{ type = $x.type; appareil = $x.appareil; retour = $x.retour }; Rafraichir
                } @{ type = $def[1]; appareil = $propre; retour = $ici }
                $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $r.Children.Add($b) | Out-Null
            }
            $sp.Children.Add($r) | Out-Null
        } else {
            $sp.Children.Add((Txt (T 'personne.pas_en_propre' @{ prenom = $prenom }) 12 'Texte2')) | Out-Null
        }
        $Contenu.Children.Add($c) | Out-Null
    }
    $Contenu.Children.Add((Txt (T 'maison.actualise' @{ heure = (Format-Heure (Get-Date) -Locale) }) 11 'Texte3' $false '4,4,0,0')) | Out-Null
}

# Donner un appareil à une personne : le sien (il suit ses règles et son planning) ou partagé (il garde les siennes).
function VueAjout() {
    $maison = Lire 'maison.json'
    $ent = [string]$script:Vue.personne
    $g = @(GroupesMaison $maison) | Where-Object { $_.entite -eq $ent } | Select-Object -First 1
    if (-not $g) { return }
    $prenom = [string]$g.prenom
    $deja = @{}; foreach ($a in @($g.appareils)) { $deja[[string](Prop $a 'id')] = $true }
    $autres = @(@(Prop $maison 'appareils' @()) | Where-Object { -not $deja.ContainsKey([string](Prop $_ 'id')) })
    $Contenu.Children.Add((Txt (T 'ajout.aide' @{ prenom = $prenom }) 12 'Texte2' $false '0,0,0,10')) | Out-Null
    if ($script:Vue.dit) { $Contenu.Children.Add((Txt ([string]$script:Vue.dit) 12 'Vert' $false '0,0,0,10')) | Out-Null }
    if ($autres.Count -eq 0) {
        $Contenu.Children.Add((Txt (T 'ajout.tous_deja') 13 'Texte2')) | Out-Null
        return
    }
    $c = Carte; $sp = $c.Child; $k = 0
    foreach ($a in $autres) {
        if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
        $gche = New-Object System.Windows.Controls.StackPanel
        $gche.Children.Add((Txt ((IconeAppareil $a) + [string](Prop $a 'nom')) 14 'Texte' $true)) | Out-Null
        $qui = (T 'ajout.aujourdhui_personne')
        if ([bool](Prop $a 'partage_tous' $false)) { $qui = (T 'ajout.aujourdhui_tous') } elseif ([string](Prop $a 'personne')) { $qui = (T 'ajout.aujourdhui_a' @{ prenom = (PrenomDe $maison ([string](Prop $a 'personne'))) }) }
        $gche.Children.Add((Txt $qui 11 'Texte2')) | Out-Null
        $r = Rangee
        foreach ($def in @(@((T 'ajout.le_sien'), 'principal'), @((T 'ajout.partage'), 'partage'))) {
            $r.Children.Add((Bouton $def[0] 'Secondaire' {
                param($s, $e); $x = $s.Tag
                Agir @{ action = 'attribuer'; pc = [string]$x.pc; personne = [string]$x.personne; mode = [string]$x.mode }
                $s.Content = '✓'; $s.Parent.IsEnabled = $false
                $script:Vue.dit = (T 'ajout.demande')
                RelireBientot
            } @{ pc = (Prop $a 'id'); personne = $ent; mode = $def[1] })) | Out-Null
        }
        $sp.Children.Add((Deux $gche $r)) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null
}

# À qui est un appareil : sa personne principale (ses règles s'y appliquent), et ceux qui le partagent.
function VuePartage($a) {
    $maison = Lire 'maison.json'
    $idPc = [string](Prop $a 'id')
    foreach ($x in @(Prop $maison 'appareils' @())) { if ([string](Prop $x 'id') -eq $idPc) { $a = $x } }
    $principale = [string](Prop $a 'personne'); $tous = [bool](Prop $a 'partage_tous' $false)
    $qui = @(Prop $a 'proprietaires' @() | ForEach-Object { [string]$_ })
    $Contenu.Children.Add((Txt (T 'partage.aide') 12 'Texte2' $false '0,0,0,10')) | Out-Null
    $c = Carte; $sp = $c.Child
    $script:VP = @{ pc = $idPc; coches = @(); tous = $null }
    $envoyer = {
        $t = [bool]$script:VP.tous.IsChecked
        $p = @($script:VP.coches | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { [string]$_.Tag })
        if ($t) { $p = @() }
        foreach ($k in $script:VP.coches) { if ([string]$k.Tag -ne $script:VP.principale) { $k.IsEnabled = -not $t } }
        Agir @{ action = 'partage'; pc = [string]$script:VP.pc; personnes = $p; tous = $t }
        RelireBientot
    }
    $script:VP.principale = $principale
    $ct = Coche (T 'partage.tout_le_monde') $tous $envoyer
    $script:VP.tous = $ct
    $sp.Children.Add($ct) | Out-Null
    $sp.Children.Add((Separateur)) | Out-Null
    foreach ($m in @(Prop $maison 'maison' @())) {
        $e = [string](Prop $m 'entite'); $lib = [string](Prop $m 'prenom')
        $estPrincipale = ($e -eq $principale)
        if ($estPrincipale) { $lib += (T 'partage.ses_regles') }
        $k = Coche $lib ($estPrincipale -or (-not $tous -and ($qui -contains $e))) $envoyer $e
        if ($estPrincipale -or $tous) { $k.IsEnabled = $false }
        $script:VP.coches += $k
        $sp.Children.Add($k) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null
}

function EnvoyerMot($a) { $script:Vue = @{ type = 'mot'; appareil = $a }; Rafraichir }

function ChampLong([string]$indice) {
    $tb = Champ $indice
    $tb.AcceptsReturn = $true; $tb.TextWrapping = 'Wrap'; $tb.Height = 72; $tb.VerticalContentAlignment = 'Top'
    return $tb
}

# Tout se passe dans la fenêtre : pas de boîte de dialogue à côté.
function VueMot($a) {
    $prenom = [string](Prop $a 'prenom'); if (-not $prenom) { $prenom = [string](Prop $a 'nom') }
    $c = Carte; $sp = $c.Child
    $sp.Children.Add((Txt (T 'mot.aide' @{ prenom = $prenom }) 12 'Texte2' $false '0,0,0,10')) | Out-Null
    $texte = ChampLong (T 'mot.indice')
    $sp.Children.Add($texte) | Out-Null
    $ok = Bouton (T 'mot.envoyer') 'Primaire' {
        param($s, $e); $t = $s.Tag
        $m = Valeur $t.texte
        if (-not $m) { return }
        Agir @{ action = 'message'; pc = [string](Prop $t.appareil 'id'); texte = [string]$m }
        $s.Content = (T 'mot.envoye'); $s.IsEnabled = $false
    } @{ texte = $texte; appareil = $a }
    $ok.HorizontalAlignment = 'Right'
    $sp.Children.Add($ok) | Out-Null
    $Contenu.Children.Add($c) | Out-Null
}

# La demande d'accès de l'enfant : pour qui, pourquoi, et pour combien de temps.
function VueDemande($item) {
    $c = Carte 'Haute'; $sp = $c.Child
    $sp.Children.Add((Txt ([string]$item.nom) 17 'Texte' $true)) | Out-Null
    $sousTitre = [string]$item.type
    if ($item.raison) { $sousTitre += (T 'demande.ferme_car' @{ raison = [string]$item.raison }) }
    $sp.Children.Add((Txt $sousTitre 12 'Texte2' $false '0,2,0,0')) | Out-Null
    $Contenu.Children.Add($c) | Out-Null

    $c2 = Carte; $sp2 = $c2.Child
    $lien = $null
    if ($item.genre -eq 'sites' -and $item.saisie) {
        $sp2.Children.Add((Txt (T 'demande.le_site') 12 'Texte2' $false '0,0,0,6')) | Out-Null
        $lien = Champ (T 'demande.indice_lien')
        if ($item.lien) { $lien.Text = [string]$item.lien; $lien.Foreground = (Pinceau 'Texte') }
        $sp2.Children.Add($lien) | Out-Null
    }
    $sp2.Children.Add((Txt (T 'demande.pourquoi') 12 'Texte2' $false '0,0,0,6')) | Out-Null
    $motif = ChampLong (T 'demande.indice_motif')
    $sp2.Children.Add($motif) | Out-Null
    $sp2.Children.Add((Txt (T 'demande.combien_temps') 12 'Texte2' $false '0,4,0,6')) | Out-Null
    $script:DureeChoisie = '1h'
    $rd = Rangee
    $boutons = @()
    foreach ($def in @(@('1h', (T 'demande.pour_1h')), @('toujours', (T 'demande.en_permanence')), @('categorie', (T 'demande.toute_categorie')))) {
        $t = New-Object System.Windows.Controls.Primitives.ToggleButton
        $t.Content = $def[1]; $t.Style = $W.Resources['Onglet']; $t.Tag = $def[0]; $t.IsChecked = ($def[0] -eq '1h'); $t.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
        $t.Add_Click({ param($s, $e) $script:DureeChoisie = [string]$s.Tag; foreach ($x in $s.Parent.Children) { $x.IsChecked = ($x.Tag -eq $s.Tag) } })
        $rd.Children.Add($t) | Out-Null
    }
    $sp2.Children.Add($rd) | Out-Null
    $sp2.Children.Add((Txt (T 'demande.aide_duree') 11 'Texte3' $false '0,8,0,12')) | Out-Null
    $ok = Bouton (T 'demande.demander_acces') 'Primaire' {
        param($s, $e); $t = $s.Tag
        $nom = [string]$t.item.nom; $l = ''
        if ($t.lien) {
            $l = Valeur $t.lien; $h = Hote $l
            if (-not $h -or $h -notlike '*.*') { $t.erreur.Text = (T 'demande.lien_invalide'); $t.erreur.Visibility = 'Visible'; return }
            $nom = $h
        }
        Deposer @{ genre = [string]$t.item.genre; nom = $nom; libelle = $nom; lien = $l; motif = (Valeur $t.motif); duree = [string]$script:DureeChoisie }
        $script:Demandees[[string]$t.item.genre + ':' + $nom] = $true
        # La demande part au prochain passage de l'agent : « envoyée » vient de lui, quand Home Assistant l'a reçue.
        $s.Content = (T 'demande.en_route'); $s.IsEnabled = $false
        $t.erreur.Text = (T 'demande.en_route_detail'); $t.erreur.Foreground = (Pinceau 'Vert'); $t.erreur.Visibility = 'Visible'
    } @{ item = $item; motif = $motif; lien = $lien; erreur = $null }
    $erreur = Txt '' 12 'Rouge' $false '0,8,0,0'; $erreur.Visibility = 'Collapsed'
    $ok.Tag.erreur = $erreur
    $ok.HorizontalAlignment = 'Right'
    $sp2.Children.Add($ok) | Out-Null
    $sp2.Children.Add($erreur) | Out-Null
    $Contenu.Children.Add($c2) | Out-Null
}

# Chaque sous-vue et le module qui la porte : coupé, elle disparaît (et une vue déjà ouverte le dit).
function VueAutorisee([string]$type) {
    switch ($type) {
        'planning' { return (ModuleActif 'plages') }
        'plage' { return (ModuleActif 'plages') }
        'temps' { return (ModuleActif 'temps') }
        'fermes' { return ((ModuleActif 'blocage') -or (ModuleActif 'filtrage')) }
        'categories' { return ((ModuleActif 'blocage') -or (ModuleActif 'filtrage')) }
        'exceptions' { return ((ModuleActif 'blocage') -or (ModuleActif 'filtrage')) }
        'logiciels' { return ((ModuleActif 'blocage') -or (ModuleActif 'optimisations')) }
        'mot' { return (ModuleActif 'messages') }
        'demande' { return (ModuleActif 'demandes') }
    }
    return $true
}

function PageSousVue() {
    if (-not (VueAutorisee ([string]$script:Vue.type))) {
        $r = Rangee; $r.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
        $r.Children.Add((Bouton '←' 'Secondaire' { $script:Vue = $(if ($script:Vue -and $script:Vue.retour) { $script:Vue.retour } else { $null }); Rafraichir })) | Out-Null
        $Contenu.Children.Add($r) | Out-Null
        $Contenu.Children.Add((Txt (T 'vue.coupee') 13 'Texte2')) | Out-Null
        return
    }
    $a = $script:Vue.appareil
    $prenom = ''
    if ($a) { $prenom = [string](Prop $a 'prenom'); if (-not $prenom) { $prenom = [string](Prop $a 'nom') } }
    switch ($script:Vue.type) {
        'personne' {
            $titre = (T 'maison.sans_personne')
            $mj = Lire 'maison.json'
            foreach ($x in (@(Prop $mj 'maison' @()) + @(Prop $mj 'personnes' @()))) { if ([string](Prop $x 'entite') -eq [string]$script:Vue.personne) { $titre = [string](Prop $x 'prenom') } }
            Retour $titre; VuePersonne
        }
        'partage' { Retour (T 'vue.titre_partage' @{ nom = [string](Prop $a 'nom') }); VuePartage $a }
        'ajout' {
            $pour = ''
            foreach ($x in @(Prop (Lire 'maison.json') 'maison' @())) { if ([string](Prop $x 'entite') -eq [string]$script:Vue.personne) { $pour = [string](Prop $x 'prenom') } }
            Retour (T 'vue.titre_ajout' @{ prenom = $pour }); VueAjout
        }
        'fermes' { Retour (T 'vue.titre_fermes' @{ prenom = $prenom }); VueFermes $a }
        'planning' { Retour (T 'vue.titre_planning' @{ prenom = $prenom }); VuePlanning $a }
        'plage' { Retour $(if ($script:Vue.plage) { (T 'vue.titre_plage_modifier') } else { (T 'vue.titre_plage_nouvelle') }); VuePlage $a $script:Vue.plage }
        'logiciels' { Retour (T 'vue.titre_logiciels' @{ nom = [string](Prop $a 'nom') }); VueLogiciels $a }
        'categories' { Retour (T 'vue.titre_categories' @{ prenom = $prenom }); VueCategories $a }
        'exceptions' { Retour (T 'vue.titre_exceptions' @{ prenom = $prenom }); VueExceptions $a }
        'temps' { Retour (T 'vue.titre_temps' @{ prenom = $prenom }); VueTemps $a }
        'mot' { Retour (T 'vue.titre_mot' @{ prenom = $prenom }); VueMot $a }
        'demande' { Retour (T 'demande.demander_acces'); VueDemande $script:Vue.item }
        'taches' { Retour (T 'taches.titre'); VueTaches }
        'tache' { Retour $(if ($script:Vue.id) { (T 'taches.modifier_titre') } else { (T 'taches.ajouter') }); VueTache }
    }
}

# ---- Les tâches (1.117.0, Home Assistant 2.5.12.91) --------------------------
# Un geste part à Home Assistant, puis la liste est relue : elle se redessine d'elle-même quelques secondes plus tard.
# 1.124.0 : l'effet d'un bouton, « (+15 min) », vide sans minutes ; et le choix des minutes d'une tâche (de 5 en 5).
function AvecMinutes([string]$signe, $minutes) { if ([int]$minutes -gt 0) { return ' ({0}{1} min)' -f $signe, [int]$minutes }; return '' }
function ChoixMinutes([string]$titre, [string]$cle) {
    $d = New-Object System.Windows.Controls.StackPanel; $d.Orientation = 'Horizontal'
    $moins = Bouton ([string][char]0x2212) 'Secondaire' { param($s, $e) $k = [string]$s.Tag; $script:Vue[$k] = [math]::Max(0, [int]$script:Vue[$k] - 5); Rafraichir } $cle
    $plus = Bouton '+' 'Secondaire' { param($s, $e) $k = [string]$s.Tag; $script:Vue[$k] = [math]::Min(120, [int]$script:Vue[$k] + 5); Rafraichir } $cle
    $val = Txt ('{0} min' -f [int]$script:Vue[$cle]) 14 'Texte' $true
    $val.MinWidth = 64; $val.TextAlignment = 'Center'; $val.VerticalAlignment = 'Center'
    foreach ($x in $moins, $val, $plus) { $d.Children.Add($x) | Out-Null }
    $l = Deux (Txt $titre 13 'Texte') $d
    $l.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
    return $l
}
function TacheAgir($objet, $bouton = $null) {
    $objet.action = 'tache'
    Agir $objet
    if ($bouton) { $bouton.Content = [string][char]0x2713; $bouton.IsEnabled = $false }
    RelireBientot
}
function VueTaches() {
    $t = Prop (Lire 'maison.json') 'taches'
    if ($null -eq $t) { $Contenu.Children.Add((Txt (T 'maison.chargement') 13 'Texte2')) | Out-Null; return }
    if (-not [bool](Prop $t 'pret' $false)) { $Contenu.Children.Add((Txt (T 'taches.pas_de_liste') 13 'Texte2' $false '4,0,0,12')) | Out-Null }
    else {
        $Contenu.Children.Add((Section (T 'taches.raccourcis'))) | Out-Null
        $w = New-Object System.Windows.Controls.WrapPanel; $w.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)
        foreach ($x in @(Prop $t 'raccourcis' @())) {
            $deja = [bool](Prop $x 'ouverte' $false)
            $b = Bouton ($(if ($deja) { [string][char]0x2713 + '  ' } else { '+  ' }) + [string](Prop $x 'texte')) 'Secondaire' {
                param($s, $e) TacheAgir @{ op = 'ajouter'; texte = [string]$s.Tag } $s
            } ([string](Prop $x 'texte'))
            $b.IsEnabled = -not $deja; $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8)
            $w.Children.Add($b) | Out-Null
        }
        $Contenu.Children.Add($w) | Out-Null
        $ajout = Bouton (T 'taches.ajouter') 'Primaire' {
            $script:Vue = @{ type = 'tache'; id = ''; texte = ''; personne = ''; valider = $true; bloquer = $false; gain = 0; perte = 0; retour = @{ type = 'taches' } }; Rafraichir
        }
        $ajout.HorizontalAlignment = 'Left'; $Contenu.Children.Add($ajout) | Out-Null
    }
    $liste = @(Prop $t 'liste' @())
    $Contenu.Children.Add((Section (T 'verrou_ecran.taches'))) | Out-Null
    if (-not $liste.Count) { $Contenu.Children.Add((Txt (T 'taches.aucune') 13 'Texte2' $false '4,0,0,0')) | Out-Null }
    foreach ($x in $liste) {
        $attente = [bool](Prop $x 'attente' $false)
        $c = Carte $(if ($attente) { 'Haute' } else { 'Carte' }); $sp = $c.Child
        $sp.Children.Add((Txt ([string](Prop $x 'texte')) 15 'Texte' $true)) | Out-Null
        $det = @($(if ([string](Prop $x 'personne')) { (T 'taches.pour' @{ prenom = [string](Prop $x 'prenom') }) } else { (T 'taches.pour_tous') }))
        if ([bool](Prop $x 'valider' $true)) { $det += (T 'taches.a_valider') }
        if ([bool](Prop $x 'bloquer' $false)) { $det += (T 'taches.bloque') }
        $minutes = @()
        if ([int](Prop $x 'gain' 0) -gt 0) { $minutes += '+{0} min' -f [int](Prop $x 'gain' 0) }
        if ([int](Prop $x 'perte' 0) -gt 0) { $minutes += '{0}{1} min' -f [char]0x2212, [int](Prop $x 'perte' 0) }
        if ($minutes.Count) { $det += ($minutes -join ' / ') }
        $sp.Children.Add((Txt ($det -join '  ·  ') 12 'Texte2' $false '0,4,0,0')) | Out-Null
        if ($attente) { $sp.Children.Add((Txt (T 'taches.en_attente') 12 'Or' $true '0,4,0,0')) | Out-Null }
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
        $id = [string](Prop $x 'id')
        $r.Children.Add((Bouton ($(if ($attente) { (T 'taches.valider') } else { (T 'taches.faite') }) + (AvecMinutes '+' (Prop $x 'effet_gain' 0))) 'Primaire' {
            param($s, $e) TacheAgir @{ op = 'faite'; tache = [string]$s.Tag } $s
        } $id)) | Out-Null
        $r.Children.Add((Bouton (T 'taches.modifier') 'Secondaire' {
            param($s, $e); $y = $s.Tag
            $script:Vue = @{ type = 'tache'; id = [string](Prop $y 'id'); texte = [string](Prop $y 'texte'); personne = [string](Prop $y 'personne')
                             valider = [bool](Prop $y 'valider' $true); bloquer = [bool](Prop $y 'bloquer' $false)
                             gain = [int](Prop $y 'gain' 0); perte = [int](Prop $y 'perte' 0); retour = @{ type = 'taches' } }; Rafraichir
        } $x)) | Out-Null
        # Supprimer se confirme d'un second clic, sur le même bouton.
        $r.Children.Add((Bouton (T 'taches.supprimer') 'Danger' {
            param($s, $e); $y = $s.Tag
            if (-not $y.sur) { $y.sur = $true; $s.Content = (T 'taches.supprimer_sur'); return }
            TacheAgir @{ op = 'supprimer'; tache = [string]$y.id } $s
        } @{ id = $id; sur = $false })) | Out-Null
        $sp.Children.Add($r) | Out-Null
        $Contenu.Children.Add($c) | Out-Null
    }
    # 1.124.0 : ce que chacun a en réserve, puis les dernières réponses avec leurs minutes.
    $avances = @(@(Prop $t 'personnes' @()) | Where-Object { $_ -and [int](Prop $_ 'avance' 0) -gt 0 })
    if ($avances.Count) {
        $Contenu.Children.Add((Section (T 'taches.reserve'))) | Out-Null
        $c = Carte
        foreach ($p in $avances) { $c.Child.Children.Add((Deux (Txt ([string](Prop $p 'prenom')) 14 'Texte') (Txt ('{0} min' -f [int](Prop $p 'avance' 0)) 14 'Or' $true))) | Out-Null }
        $Contenu.Children.Add($c) | Out-Null
    }
    $passe = @(@(Prop $t 'historique' @()) | Where-Object { $_ })
    if ($passe.Count) {
        $Contenu.Children.Add((Section (T 'taches.historique'))) | Out-Null
        $c = Carte
        foreach ($h in $passe) {
            $g = New-Object System.Windows.Controls.StackPanel; $g.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
            $g.Children.Add((Txt ([string](Prop $h 'tache')) 14 'Texte')) | Out-Null
            $quand = [DateTimeOffset]::FromUnixTimeSeconds([long][math]::Floor([double](Prop $h 'ts' 0))).LocalDateTime.ToString('g')
            $qui = T $(if ([string](Prop $h 'etat') -eq 'validee') { 'taches.h_validee' } else { 'taches.h_refusee' }) @{ qui = [string](Prop $h 'par') }
            $g.Children.Add((Txt ((@([string](Prop $h 'prenom'), $qui, $quand) | Where-Object { $_ }) -join '  ·  ') 12 'Texte2')) | Out-Null
            $m = [int](Prop $h 'minutes' 0)
            $effet = $(if ($m -gt 0) { '+{0} min' -f $m } elseif ($m -lt 0) { '{0}{1} min' -f [char]0x2212, (-$m) } else { '' })
            $c.Child.Children.Add((Deux $g (Txt $effet 14 'Or' $true))) | Out-Null
        }
        $Contenu.Children.Add($c) | Out-Null
    }
}
function VueTache() {
    $v = $script:Vue
    $c = Carte; $sp = $c.Child
    $champ = Champ (T 'taches.quoi'); $champ.MaxLength = 120
    if ($v.texte) { $champ.Text = [string]$v.texte; $champ.Foreground = (Pinceau 'Texte') }
    $champ.Add_TextChanged({ param($s, $e) $script:Vue.texte = (Valeur $s) })
    $sp.Children.Add($champ) | Out-Null
    $sp.Children.Add((Txt (T 'taches.pour_qui') 13 'Texte' $true '0,4,0,6')) | Out-Null
    $w = New-Object System.Windows.Controls.WrapPanel
    $gens = @(, @('', (T 'taches.pour_tous')))
    foreach ($p in @(Prop (Prop (Lire 'maison.json') 'taches') 'personnes' @())) { $gens += , @([string](Prop $p 'entite'), [string](Prop $p 'prenom')) }
    foreach ($g in $gens) {
        $b = Bouton $g[1] $(if ([string]$v.personne -eq $g[0]) { 'Primaire' } else { 'Secondaire' }) {
            param($s, $e) $script:Vue.personne = [string]$s.Tag; if (-not $s.Tag) { $script:Vue.bloquer = $false }; Rafraichir
        } $g[0]
        $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $w.Children.Add($b) | Out-Null
    }
    $sp.Children.Add($w) | Out-Null
    $sp.Children.Add((Coche (T 'taches.case_valider') ([bool]$v.valider) { param($s, $e) $script:Vue.valider = [bool]$s.IsChecked; Rafraichir })) | Out-Null
    $sp.Children.Add((Txt (T 'taches.aide_valider') 12 'Texte2' $false '28,0,0,6')) | Out-Null
    $cb = Coche (T 'taches.case_bloquer') ([bool]$v.bloquer) { param($s, $e) $script:Vue.bloquer = [bool]$s.IsChecked }
    $cb.IsEnabled = [bool]$v.personne
    $sp.Children.Add($cb) | Out-Null
    $sp.Children.Add((Txt $(if ($v.personne) { (T 'taches.aide_bloquer') } else { (T 'taches.aide_bloquer_personne') }) 12 'Texte2' $false '28,0,0,6')) | Out-Null
    # 1.124.0 : les minutes, seulement pour une tâche validée par quelqu'un et si le module « Temps gagné » est là.
    if ([bool]$v.valider -and [bool](Prop (Prop (Lire 'maison.json') 'taches') 'temps' $false)) {
        $sp.Children.Add((ChoixMinutes (T 'taches.minutes_validee') 'gain')) | Out-Null
        $sp.Children.Add((ChoixMinutes (T 'taches.minutes_refusee') 'perte')) | Out-Null
        $sp.Children.Add((Txt (T 'taches.aide_minutes') 12 'Texte2' $false '0,6,0,6')) | Out-Null
    }
    $r = Rangee; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
    $r.Children.Add((Bouton (T 'taches.enregistrer') 'Primaire' {
        $x = $script:Vue
        if (-not $x.texte) { return }
        $o = @{ op = $(if ($x.id) { 'modifier' } else { 'ajouter' }); texte = [string]$x.texte; personne = [string]$x.personne; valider = [bool]$x.valider; bloquer = [bool]$x.bloquer; gain = [int]$x.gain; perte = [int]$x.perte }
        if ($x.id) { $o.tache = [string]$x.id }
        $script:Vue = @{ type = 'taches' }
        TacheAgir $o; Rafraichir
    })) | Out-Null
    $r.Children.Add((Bouton (T 'commun.annuler') 'Secondaire' { $script:Vue = @{ type = 'taches' }; Rafraichir })) | Out-Null
    $sp.Children.Add($r) | Out-Null
    $Contenu.Children.Add($c) | Out-Null
}

function MotifDe($a, [string]$nom) {
    $motifs = @(Prop $a 'motifs' @()); $raisons = Prop $a 'raisons'
    $n = $nom.ToLowerInvariant()
    while ($true) {
        if ($null -ne $raisons -and $raisons.PSObject.Properties[$n]) {
            $i = [int]$raisons.$n
            if ($i -ge 0 -and $i -lt $motifs.Count) { return [string]$motifs[$i] }
            return ''
        }
        if ($n -notlike '*.*') { return '' }
        $n = $n.Substring($n.IndexOf('.') + 1)
    }
}

function VueFermes($a) {
    $titres = [ordered]@{ plage = (T 'fermes.titre_plage'); moyenne = (T 'fermes.titre_moyenne'); regle = (T 'fermes.titre_regle'); age = (T 'fermes.titre_age'); maison = (T 'fermes.titre_maison'); securite = (T 'fermes.titre_securite') }
    $filtre = Champ (T 'fermes.chercher')
    $Contenu.Children.Add($filtre) | Out-Null
    $zone = New-Object System.Windows.Controls.StackPanel
    $Contenu.Children.Add($zone) | Out-Null
    $script:ListeFermes = @()
    foreach ($x in @(Prop $a 'apps' @())) { $script:ListeFermes += @{ genre = 'apps'; nom = [string](Prop $x 'nom'); lib = [string](Prop $x 'libelle'); type = (T 'commun.appli') } }
    foreach ($x in @(Prop $a 'sites' @())) {
        $n = [string](Prop $x 'nom'); if (($n.Split('.')).Count -ne 2) { continue }
        $script:ListeFermes += @{ genre = 'sites'; nom = $n; lib = $n; type = (T 'commun.site') }
    }
    foreach ($e in $script:ListeFermes) {
        $m = MotifDe $a $e.nom
        $e.code = 'regle'; $e.texte = (T 'fermes.coupe_par_vision')
        if ($m) { $e.code = $m.Substring(0, $m.IndexOf('|')); $e.texte = $m.Substring($m.IndexOf('|') + 1) }
    }
    $script:VF = @{ zone = $zone; filtre = $filtre; titres = $titres; a = $a }
    $script:RemplirFermes = {
        $zone = $script:VF.zone; $filtre = $script:VF.filtre; $titres = $script:VF.titres; $a = $script:VF.a
        $zone.Children.Clear()
        $q = (Valeur $filtre).ToLowerInvariant()
        foreach ($code in $titres.Keys) {
            $groupe = @($script:ListeFermes | Where-Object { $_.code -eq $code -and (-not $q -or $_.lib.ToLowerInvariant() -like "*$q*" -or $_.nom -like "*$q*") })
            if ($groupe.Count -eq 0) { continue }
            $zone.Children.Add((Section (T 'commun.titre_compte' @{ titre = $titres[$code]; n = $groupe.Count }))) | Out-Null
            $c = Carte; $sp = $c.Child
            $textes = @($groupe | ForEach-Object { $_.texte } | Select-Object -Unique)
            if ($textes.Count -eq 1) { $sp.Children.Add((Txt $textes[0] 12 'Texte2' $false '0,0,0,6')) | Out-Null }
            if ($code -eq 'securite') {
                $sp.Children.Add((Txt (Tn 'fermes.securite_elements' $groupe.Count) 12 'Texte3')) | Out-Null
                $zone.Children.Add($c) | Out-Null; continue
            }
            $k = 0
            foreach ($e in ($groupe | Sort-Object { $_.type }, { $_.lib.ToLowerInvariant() })) {
                if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
                $g = New-Object System.Windows.Controls.StackPanel
                $g.Children.Add((Txt $e.lib 14 'Texte' $true)) | Out-Null
                $sous = $e.type; if ($textes.Count -gt 1) { $sous = $sous + ' · ' + $e.texte }
                $g.Children.Add((Txt $sous 11 'Texte2')) | Out-Null
                $r = Rangee
                foreach ($def in @(@((T 'maison.bouton_1h'), 'temporaire', 60), @((T 'maison.bouton_autoriser'), 'toujours', 0))) {
                    $r.Children.Add((Bouton $def[0] $(if ($def[1] -eq 'toujours') { 'Primaire' } else { 'Secondaire' }) {
                        param($s, $e2); $t = $s.Tag
                        Agir @{ action = 'autoriser'; pc = [string]$t.pc; genre = $t.genre; nom = $t.nom; decision = $t.decision; minutes = [int]$t.minutes }
                        $s.Content = '✓'; $s.IsEnabled = $false
                    } @{ pc = (Prop $a 'id'); genre = $e.genre; nom = $e.nom; decision = $def[1]; minutes = $def[2] })) | Out-Null
                }
                $sp.Children.Add((Deux $g $r)) | Out-Null
            }
            $zone.Children.Add($c) | Out-Null
        }
    }
    & $script:RemplirFermes
    $filtre.Add_TextChanged({ & $script:RemplirFermes })
}

# Les exceptions d'une personne : ce qui est décidé nom par nom, en plus des catégories. On les voit, on les
# inverse, on les retire, on en ajoute. Elles valent sur tous les appareils de la personne.
function ExAgir([string]$pc, [string]$genre, [string]$nom, [string]$decision) {
    Agir @{ action = 'autoriser'; pc = $pc; genre = $genre; nom = $nom; decision = $decision; minutes = 0 }
}
function VueExceptions($a) {
    # La fiche gardée par l'écran date du clic : on relit celle du moment, pour voir l'effet de ses gestes.
    $maison = Lire 'maison.json'
    $idPc = [string](Prop $a 'id')
    foreach ($x in @(Prop $maison 'appareils' @())) { if ([string](Prop $x 'id') -eq $idPc) { $a = $x } }
    $ex = Prop $a 'exceptions'
    $Contenu.Children.Add((Txt (T 'exceptions.aide') 12 'Texte2' $false '0,0,0,0')) | Out-Null
    if ($null -eq $ex) {
        $Contenu.Children.Add((Txt (T 'exceptions.a_venir') 12 'Texte3')) | Out-Null
        return
    }
    # Toujours disponibles : les applis qui restent ouvertes même quand le planning ferme l'appareil.
    $dispo = @(Prop $ex 'toujours' @())
    $Contenu.Children.Add((Section (T 'commun.titre_compte' @{ titre = (T 'maison.bouton_toujours_dispo'); n = $dispo.Count }))) | Out-Null
    $c = Carte; $sp = $c.Child
    $sp.Children.Add((Txt (T 'exceptions.aide_toujours') 12 'Texte2' $false '0,0,0,6')) | Out-Null
    $k = 0
    foreach ($e in $dispo) {
        if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
        $g = New-Object System.Windows.Controls.StackPanel
        $lib = [string](Prop $e 'libelle'); $nom = [string](Prop $e 'nom')
        $g.Children.Add((Txt $lib 14 'Texte' $true)) | Out-Null
        $deMaison = [bool](Prop $e 'maison' $false)
        $g.Children.Add((Txt $(if ($deMaison) { (T 'exceptions.appli_tous') } else { (T 'commun.appli') }) 11 'Texte2')) | Out-Null
        if ($deMaison) { $sp.Children.Add($g) | Out-Null; continue }
        $r = Rangee
        $r.Children.Add((Bouton (T 'commun.retirer') 'Secondaire' {
            param($s, $e2); $t = $s.Tag
            ExAgir $t.pc 'apps' $t.nom 'indisponible'
            $s.Content = '✓'; $s.IsEnabled = $false
        } @{ pc = $idPc; nom = $nom })) | Out-Null
        $sp.Children.Add((Deux $g $r)) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null
    foreach ($def in @(@('autorises', (T 'exceptions.titre_autorises'), (T 'exceptions.aucune'), (T 'personne.fermer'), 'bloquer'), @('bloques', (T 'exceptions.titre_bloques'), (T 'exceptions.rien_ferme'), (T 'maison.bouton_autoriser'), 'toujours'))) {
        $liste = @(Prop $ex $def[0] @())
        $Contenu.Children.Add((Section (T 'commun.titre_compte' @{ titre = $def[1]; n = $liste.Count }))) | Out-Null
        $c = Carte; $sp = $c.Child
        if ($liste.Count -eq 0) { $sp.Children.Add((Txt $def[2] 12 'Texte3')) | Out-Null }
        $k = 0
        foreach ($e in $liste) {
            if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
            $g = New-Object System.Windows.Controls.StackPanel
            $lib = [string](Prop $e 'libelle'); $nom = [string](Prop $e 'nom'); $genre = [string](Prop $e 'genre')
            $g.Children.Add((Txt $lib 14 'Texte' $true)) | Out-Null
            $sous = $(if ($genre -eq 'apps') { (T 'commun.appli') } else { (T 'commun.site') }); if ($lib -ne $nom) { $sous = $sous + ' · ' + $nom }
            if ([bool](Prop $e 'maison' $false)) { $sous = $sous + (T 'exceptions.interdit_tous') }
            $g.Children.Add((Txt $sous 11 'Texte2')) | Out-Null
            $r = Rangee
            foreach ($b in @(@($def[3], $def[4], 'Secondaire'), @((T 'commun.retirer'), 'oublier', 'Secondaire'))) {
                $r.Children.Add((Bouton $b[0] $b[2] {
                    param($s, $e2); $t = $s.Tag
                    ExAgir $t.pc $t.genre $t.nom $t.decision
                    $s.Content = '✓'; $s.IsEnabled = $false
                } @{ pc = $idPc; genre = $genre; nom = $nom; decision = $b[1] })) | Out-Null
            }
            $sp.Children.Add((Deux $g $r)) | Out-Null
        }
        $Contenu.Children.Add($c) | Out-Null
    }
    # Ajouter : on cherche dans tout ce que Vision connaît (applis et sites classés), ou on écrit l'adresse d'un site.
    $Contenu.Children.Add((Section (T 'exceptions.ajouter'))) | Out-Null
    $c = Carte; $sp = $c.Child
    $champ = Champ (T 'exceptions.indice')
    $sp.Children.Add($champ) | Out-Null
    $zone = New-Object System.Windows.Controls.StackPanel
    $sp.Children.Add($zone) | Out-Null
    $Contenu.Children.Add($c) | Out-Null
    $connus = @{}
    foreach ($cat in @(Prop $maison 'categories' @())) {
        foreach ($x in @(Prop $cat 'apps' @())) { $n = [string](Prop $x 'nom'); if ($n -and -not $connus.ContainsKey('a:' + $n.ToLowerInvariant())) { $connus['a:' + $n.ToLowerInvariant()] = @{ genre = 'apps'; nom = $n; lib = [string](Prop $x 'libelle') } } }
        foreach ($x in @(Prop $cat 'sites' @())) { $n = [string]$x; if ($n -and -not $connus.ContainsKey('s:' + $n.ToLowerInvariant())) { $connus['s:' + $n.ToLowerInvariant()] = @{ genre = 'sites'; nom = $n; lib = $n } } }
    }
    $script:VE = @{ zone = $zone; champ = $champ; connus = @($connus.Values); pc = $idPc }
    $script:RemplirExceptions = {
        $zone = $script:VE.zone; $zone.Children.Clear()
        $q = (Valeur $script:VE.champ).ToLowerInvariant()
        if ($q.Length -lt 2) { $zone.Children.Add((Txt (T 'exceptions.deux_lettres') 12 'Texte3')) | Out-Null; return }
        $trouves = @($script:VE.connus | Where-Object { $_.lib.ToLowerInvariant() -like "*$q*" -or $_.nom.ToLowerInvariant() -like "*$q*" } | Sort-Object { $_.lib.ToLowerInvariant() } | Select-Object -First 8)
        # Une adresse écrite en entier et que Vision ne connaît pas encore : on la propose telle quelle.
        if ($q -match '^[a-z0-9-]+(\.[a-z0-9-]+)+$' -and -not @($trouves | Where-Object { $_.nom.ToLowerInvariant() -eq $q }).Count) { $trouves = @(@{ genre = 'sites'; nom = $q; lib = $q }) + $trouves }
        if ($trouves.Count -eq 0) { $zone.Children.Add((Txt (T 'exceptions.rien_de_ce_nom') 12 'Texte3')) | Out-Null; return }
        $k = 0
        foreach ($e in $trouves) {
            if ($k++ -gt 0) { $zone.Children.Add((Separateur)) | Out-Null }
            $g = New-Object System.Windows.Controls.StackPanel
            $g.Children.Add((Txt $e.lib 14 'Texte' $true)) | Out-Null
            $g.Children.Add((Txt $(if ($e.genre -eq 'apps') { (T 'commun.appli') } else { (T 'commun.site') }) 11 'Texte2')) | Out-Null
            $r = Rangee
            $choix = @(@((T 'maison.bouton_autoriser'), 'toujours', 'Primaire'), @((T 'personne.fermer'), 'bloquer', 'Secondaire'))
            if ($e.genre -eq 'apps') { $choix += , @((T 'maison.bouton_toujours_dispo'), 'disponible', 'Secondaire') }
            foreach ($b in $choix) {
                $r.Children.Add((Bouton $b[0] $b[2] {
                    param($s, $e2); $t = $s.Tag
                    ExAgir $t.pc $t.genre $t.nom $t.decision
                    $s.Content = '✓'; $s.IsEnabled = $false
                } @{ pc = $script:VE.pc; genre = $e.genre; nom = $e.nom; decision = $b[1] })) | Out-Null
            }
            $zone.Children.Add((Deux $g $r)) | Out-Null
        }
    }
    & $script:RemplirExceptions
    $champ.Add_TextChanged({ & $script:RemplirExceptions })
}

# Le temps d'écran d'une personne, tous ses appareils réunis : aujourd'hui heure par heure, les applis et
# logiciels du jour, les sept derniers jours, et le cumul depuis le premier relevé.
function Duree([double]$secondes) {
    $s = [int]$secondes
    if ($s -ge 3600) { return (T 'duree.h_min' @{ h = [int][Math]::Floor($s / 3600); m = ('{0:00}' -f [int][Math]::Floor(($s % 3600) / 60)) }) }
    if ($s -lt 60) { return (T 'duree.moins_minute') }
    return (T 'duree.min' @{ m = [int][Math]::Round($s / 60) })
}
function BarreTemps([string]$nom, [string]$sous, [double]$valeur, [double]$maxi) {
    $g = New-Object System.Windows.Controls.StackPanel; $g.Margin = [System.Windows.Thickness]::new(0, 5, 0, 5)
    $tete = Deux (Txt $nom 13 'Texte' $true) (Txt (Duree $valeur) 12 'Texte2')
    $g.Children.Add($tete) | Out-Null
    if ($sous) { $g.Children.Add((Txt $sous 11 'Texte3')) | Out-Null }
    $piste = New-Object System.Windows.Controls.Grid; $piste.Height = 6; $piste.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
    $part = 0.0; if ($maxi -gt 0) { $part = [Math]::Max(0.01, [Math]::Min(1.0, $valeur / $maxi)) }
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new($part, 'Star')
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::new((1.0 - $part), 'Star')
    $piste.ColumnDefinitions.Add($c1); $piste.ColumnDefinitions.Add($c2)
    $fond = New-Object System.Windows.Controls.Border; $fond.Background = (Pinceau 'Haute'); $fond.CornerRadius = [System.Windows.CornerRadius]::new(3)
    [System.Windows.Controls.Grid]::SetColumnSpan($fond, 2)
    $plein = New-Object System.Windows.Controls.Border; $plein.Background = (Pinceau 'Or'); $plein.CornerRadius = [System.Windows.CornerRadius]::new(3)
    $piste.Children.Add($fond) | Out-Null; $piste.Children.Add($plein) | Out-Null
    $g.Children.Add($piste) | Out-Null
    return $g
}
function VueTemps($a) {
    $a = AppareilFrais $a
    BlocLimites $a
    $maison = Lire 'maison.json'
    $personne = [string](Prop $a 'personne'); $idPc = [string](Prop $a 'id')
    $siens = @(@(Prop $maison 'appareils' @()) | Where-Object { [string](Prop $_ 'id') -eq $idPc -or ($personne -and [string](Prop $_ 'personne') -eq $personne) })
    if ($siens.Count -eq 0) { $siens = @($a) }
    if ($null -eq (Prop $siens[0] 'temps')) {
        $Contenu.Children.Add((Txt (T 'temps.a_venir') 12 'Texte3')) | Out-Null
        return
    }
    $aujourdhui = (Get-Date).ToString('yyyy-MM-dd')
    # --- Aujourd'hui : le total, les heures, les applis.
    $heures = New-Object 'double[]' 24; $applisJour = @{}; $totalJour = 0.0; $parAppareil = @()
    $jours = [ordered]@{}; $cumul = @{}; $depuis = 0
    foreach ($x in $siens) {
        $t = Prop $x 'temps'
        foreach ($j in @(Prop $t 'jours' @())) {
            $cle = [string](Prop $j 'jour'); $actif = [double](Prop $j 'actif' 0)
            if (-not $jours.Contains($cle)) { $jours[$cle] = 0.0 }
            $jours[$cle] = [double]$jours[$cle] + $actif
            if ($cle -ne $aujourdhui) { continue }
            $totalJour += $actif
            if ($actif -ge 60) { $parAppareil += (T 'commun.nom_valeur' @{ nom = [string](Prop $x 'nom'); valeur = (Duree $actif) }) }
            $h = @(Prop $j 'heures' @()); for ($k = 0; $k -lt 24 -and $k -lt $h.Count; $k++) { $heures[$k] += [double]$h[$k] }
            foreach ($ap in @(Prop $j 'apps' @())) { $lib = [string](Prop $ap 'libelle'); if (-not $applisJour.ContainsKey($lib)) { $applisJour[$lib] = 0.0 }; $applisJour[$lib] += [double](Prop $ap 'secondes' 0) }
        }
        foreach ($ap in @(Prop $t 'total' @())) {
            $lib = [string](Prop $ap 'libelle'); if (-not $cumul.ContainsKey($lib)) { $cumul[$lib] = 0.0 }; $cumul[$lib] += [double](Prop $ap 'secondes' 0)
            $d = [long](Prop $ap 'depuis' 0); if ($d -gt 0 -and ($depuis -eq 0 -or $d -lt $depuis)) { $depuis = $d }
        }
    }
    $Contenu.Children.Add((Section (T 'temps.aujourdhui'))) | Out-Null
    $c = Carte; $sp = $c.Child
    $sp.Children.Add((Txt (Duree $totalJour) 26 'Texte' $true)) | Out-Null
    $sp.Children.Add((Txt $(if ($parAppareil.Count) { (T 'temps.ecran_actif') + '   ·   ' + ($parAppareil -join '   ·   ') } else { (T 'temps.ecran_actif') }) 12 'Texte2' $false '0,0,0,12')) | Out-Null
    # Les vingt-quatre heures : une case par heure, d'autant plus pleine que l'heure a été utilisée.
    $bande = New-Object System.Windows.Controls.Primitives.UniformGrid; $bande.Rows = 1; $bande.Columns = 24; $bande.Height = 34
    for ($k = 0; $k -lt 24; $k++) {
        $case = New-Object System.Windows.Controls.Grid; $case.Margin = [System.Windows.Thickness]::new(1, 0, 1, 0)
        $fondCase = New-Object System.Windows.Controls.Border; $fondCase.Background = (Pinceau 'Haute'); $fondCase.CornerRadius = [System.Windows.CornerRadius]::new(3)
        $pleinCase = New-Object System.Windows.Controls.Border; $pleinCase.Background = (Pinceau 'Or'); $pleinCase.CornerRadius = [System.Windows.CornerRadius]::new(3)
        $pleinCase.VerticalAlignment = 'Bottom'; $pleinCase.Height = [Math]::Round(34 * [Math]::Min(1.0, $heures[$k] / 3600.0))
        $case.ToolTip = (T 'temps.heure_info' @{ h = $k; duree = (Duree $heures[$k]) })
        $case.Children.Add($fondCase) | Out-Null; if ($heures[$k] -ge 30) { $case.Children.Add($pleinCase) | Out-Null }
        $bande.Children.Add($case) | Out-Null
    }
    $sp.Children.Add($bande) | Out-Null
    $reperes = New-Object System.Windows.Controls.Primitives.UniformGrid; $reperes.Rows = 1; $reperes.Columns = 4; $reperes.Margin = [System.Windows.Thickness]::new(0, 3, 0, 8)
    foreach ($hr in @(0, 6, 12, 18)) { $reperes.Children.Add((Txt (T 'temps.repere' @{ h = $hr }) 10 'Texte3')) | Out-Null }
    $sp.Children.Add($reperes) | Out-Null
    $triJour = @($applisJour.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 10)
    if ($triJour.Count -eq 0) { $sp.Children.Add((Txt (T 'temps.detail_vide') 12 'Texte3')) | Out-Null }
    else { $maxi = [double]$triJour[0].Value; foreach ($e in $triJour) { $sp.Children.Add((BarreTemps ([string]$e.Key) '' ([double]$e.Value) $maxi)) | Out-Null } }
    $Contenu.Children.Add($c) | Out-Null
    # --- Les sept derniers jours.
    $Contenu.Children.Add((Section (T 'temps.sept_jours'))) | Out-Null
    $c = Carte; $sp = $c.Child
    $maxiJ = 1.0; foreach ($v in $jours.Values) { if ([double]$v -gt $maxiJ) { $maxiJ = [double]$v } }
    # Noms des jours et des mois : ceux de la culture ; l'ordre des morceaux vient du dictionnaire (format_jour).
    $fr = $script:Culture
    foreach ($cle in @($jours.Keys | Sort-Object -Descending | Select-Object -First 7)) {
        $nomJour = $cle; try { $dj = [datetime]::ParseExact($cle, 'yyyy-MM-dd', $null); $nomJour = $dj.ToString((T 'format_jour'), $fr); $nomJour = $nomJour.Substring(0, 1).ToUpper() + $nomJour.Substring(1) } catch { }
        $sp.Children.Add((BarreTemps $nomJour '' ([double]$jours[$cle]) $maxiJ)) | Out-Null
    }
    if ($jours.Count -eq 0) { $sp.Children.Add((Txt (T 'temps.aucun_releve') 12 'Texte3')) | Out-Null }
    $Contenu.Children.Add($c) | Out-Null
    # --- Le cumul.
    $titreCumul = (T 'temps.depuis_debut')
    if ($depuis -gt 0) { try { $titreCumul = (T 'temps.depuis_le' @{ date = ([DateTimeOffset]::FromUnixTimeSeconds($depuis).LocalDateTime.ToString((T 'format_date'), $fr)) }) } catch { } }
    $Contenu.Children.Add((Section $titreCumul)) | Out-Null
    $c = Carte; $sp = $c.Child
    $triCumul = @($cumul.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 15)
    if ($triCumul.Count -eq 0) { $sp.Children.Add((Txt (T 'temps.rien_releve') 12 'Texte3')) | Out-Null }
    else { $maxi = [double]$triCumul[0].Value; foreach ($e in $triCumul) { $sp.Children.Add((BarreTemps ([string]$e.Key) '' ([double]$e.Value) $maxi)) | Out-Null } }
    $Contenu.Children.Add($c) | Out-Null
}

# La fiche gardée par l'écran date du clic : celle du moment, pour voir l'effet de ses gestes.
function AppareilFrais($a) {
    $idPc = [string](Prop $a 'id')
    foreach ($x in @(Prop (Lire 'maison.json') 'appareils' @())) { if ([string](Prop $x 'id') -eq $idPc) { return $x } }
    return $a
}
# Un bouton qui reste enfoncé : jour de la semaine, catégorie, appareil épargné. Son état est dans Tag.on.
function Bascule([string]$texte, [bool]$on, $valeur = $null) {
    $b = Bouton $texte $(if ($on) { 'Primaire' } else { 'Secondaire' }) {
        param($s, $e)
        $s.Tag.on = -not [bool]$s.Tag.on
        $s.Style = $script:W.Resources[$(if ($s.Tag.on) { 'Primaire' } else { 'Secondaire' })]
    } @{ on = $on; valeur = $valeur }
    $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6)
    return $b
}

function VuePlanning($a) {
    $a = AppareilFrais $a
    $Contenu.Children.Add((Txt (T 'planning.aide') 12 'Texte2' $false '0,0,0,10')) | Out-Null
    if ($script:Vue.dit) { $Contenu.Children.Add((Txt ([string]$script:Vue.dit) 12 'Vert' $false '0,0,0,10')) | Out-Null }
    $ici = $script:Vue
    $c = Carte; $sp = $c.Child
    $jours = @((T 'jours_initiales') -split ',')
    $k = 0
    foreach ($p in @(Prop $a 'plages' @())) {
        if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
        $g = New-Object System.Windows.Controls.StackPanel
        $actif = [bool](Prop $p 'actif' $false); $active = [bool](Prop $p 'active' $true)
        $g.Children.Add((Txt (T 'planning.plage_ligne' @{ nom = [string](Prop $p 'nom'); debut = [string](Prop $p 'debut'); fin = [string](Prop $p 'fin') }) 14 $(if (-not $active) { 'Texte3' } elseif ($actif) { 'Or' } else { 'Texte' }) $true)) | Out-Null
        $js = @(Prop $p 'jours' @()); $lettres = @()
        for ($i = 0; $i -lt 7; $i++) { if ($i -lt $js.Count -and [bool]$js[$i]) { $lettres += $jours[$i] } else { $lettres += '·' } }
        $quoi = switch ([string](Prop $p 'portee')) { 'etiquettes' { (T 'planning.coupe' @{ categories = ((@(Prop $p 'etiquettes' @())) -join ', ') }) } 'elements' { (T 'planning.elements') } default { (T 'planning.tout_appareil') } }
        $etat = if ([bool](Prop $p 'epargne' $false)) { (T 'planning.pas_ici') } elseif ($actif) { (T 'planning.en_cours') } elseif (-not $active) { (T 'planning.desactivee') } else { '' }
        $g.Children.Add((Txt ($quoi + '     ' + ($lettres -join ' ') + $etat) 11 'Texte2')) | Out-Null
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
        $b1 = Bouton (T 'planning.modifier') 'Secondaire' {
            param($s, $e); $x = $s.Tag
            $script:Vue = @{ type = 'plage'; appareil = $x.appareil; plage = $x.plage; retour = $x.retour }; Rafraichir
        } @{ appareil = $a; plage = $p; retour = $ici }
        $b2 = Bouton $(if ($active) { (T 'planning.desactiver') } else { (T 'planning.reactiver') }) 'Secondaire' {
            param($s, $e); $x = $s.Tag
            Agir @{ action = 'plage'; op = 'modifier'; pc = [string]$x.pc; regle = [int]$x.id; active = [bool]$x.vers }
            $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
        } @{ pc = (Prop $a 'id'); id = (Prop $p 'id'); vers = (-not $active) }
        # Supprimer demande un second clic : une plage effacée ne se retrouve pas.
        $b3 = Bouton (T 'planning.supprimer') 'Secondaire' {
            param($s, $e); $x = $s.Tag
            if (-not $x.sur) { $x.sur = $true; $s.Content = (T 'planning.supprimer_vraiment'); $s.Style = $script:W.Resources['Danger']; return }
            Agir @{ action = 'plage'; op = 'supprimer'; pc = [string]$x.pc; regle = [int]$x.id }
            $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
        } @{ pc = (Prop $a 'id'); id = (Prop $p 'id'); sur = $false }
        foreach ($b in @($b1, $b2, $b3)) { $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($b) | Out-Null }
        $g.Children.Add($r) | Out-Null
        $sp.Children.Add($g) | Out-Null
    }
    if ($k -eq 0) { $sp.Children.Add((Txt (T 'planning.aucune_plage') 13 'Texte2')) | Out-Null }
    $Contenu.Children.Add($c) | Out-Null
    $plus = Bouton (T 'planning.ajouter_plage') 'Secondaire' {
        param($s, $e); $x = $s.Tag
        $script:Vue = @{ type = 'plage'; appareil = $x.appareil; plage = $null; retour = $x.retour }; Rafraichir
    } @{ appareil = $a; retour = $ici }
    $plus.HorizontalAlignment = 'Left'
    $Contenu.Children.Add($plus) | Out-Null
}

# Une plage du planning : la créer ou la modifier. Les réglages restent dans les contrôles jusqu'à « Enregistrer ».
function VuePlage($a, $p) {
    $a = AppareilFrais $a
    $maison = Lire 'maison.json'
    $neuve = ($null -eq $p)
    if ($script:Vue.dit) { $Contenu.Children.Add((Txt ([string]$script:Vue.dit) 12 'Rouge' $false '0,0,0,10')) | Out-Null }
    $c = Carte; $sp = $c.Child
    $sp.Children.Add((Txt (T 'plage.nom') 12 'Texte2' $false '0,0,0,4')) | Out-Null
    $nom = Champ (T 'plage.exemple_nom')
    if (-not $neuve) { $nom.Text = [string](Prop $p 'nom'); $nom.Foreground = (Pinceau 'Texte') }
    $sp.Children.Add($nom) | Out-Null
    $sp.Children.Add((Txt (T 'plage.heures_aide') 12 'Texte2' $false '0,0,0,4')) | Out-Null
    $heures = Rangee
    $debut = Champ '18:00'; $debut.Width = 110; $debut.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
    $fin = Champ '20:00'; $fin.Width = 110
    if (-not $neuve) { $debut.Text = [string](Prop $p 'debut'); $fin.Text = [string](Prop $p 'fin'); $debut.Foreground = (Pinceau 'Texte'); $fin.Foreground = (Pinceau 'Texte') }
    $heures.Children.Add($debut) | Out-Null; $heures.Children.Add($fin) | Out-Null
    $sp.Children.Add($heures) | Out-Null
    $sp.Children.Add((Txt (T 'plage.les_jours') 12 'Texte2' $false '0,0,0,4')) | Out-Null
    $rj = New-Object System.Windows.Controls.WrapPanel; $boutonsJours = @()
    $js = @(Prop $p 'jours' @()); $noms = @((T 'jours_courts') -split ',')
    for ($i = 0; $i -lt 7; $i++) {
        $on = if ($neuve) { $true } else { ($i -lt $js.Count -and [bool]$js[$i]) }
        $b = Bascule $noms[$i] $on $i; $boutonsJours += $b; $rj.Children.Add($b) | Out-Null
    }
    $sp.Children.Add($rj) | Out-Null
    $Contenu.Children.Add($c) | Out-Null

    $Contenu.Children.Add((Section (T 'plage.ce_qui_ferme'))) | Out-Null
    $c = Carte; $sp = $c.Child
    $portee = if ($neuve) { 'session' } else { [string](Prop $p 'portee' 'session') }
    if ($portee -eq 'elements') {
        $sp.Children.Add((Txt (T 'plage.elements_aide') 12 'Texte2')) | Out-Null
        $tout = $null; $boutonsCats = @()
    } else {
        $tout = Bascule (T 'planning.tout_appareil') ($portee -eq 'session')
        $sp.Children.Add($tout) | Out-Null
        $sp.Children.Add((Txt (T 'plage.ou_categories') 12 'Texte2' $false '0,4,0,6')) | Out-Null
        $rc = New-Object System.Windows.Controls.WrapPanel; $boutonsCats = @()
        $deja = @(Prop $p 'etiquettes' @() | ForEach-Object { ([string]$_).ToLowerInvariant() })
        $vus = @{}
        foreach ($cat in @(Prop $maison 'categories' @())) {
            if ([bool](Prop $cat 'maison' $false) -or [bool](Prop $cat 'securite' $false)) { continue }
            $n = [string](Prop $cat 'nom'); if (-not $n) { continue }
            # Seulement ce qui classe vraiment quelque chose : les autres étiquettes de la maison
            # (Chauffage, Caméras…) ne fermeraient rien, et les proposer ici prête à confusion.
            if ((@(Prop $cat 'apps' @()).Count + @(Prop $cat 'sites' @()).Count) -eq 0 -and -not [bool](Prop $cat 'age' $false) -and $deja -notcontains $n.ToLowerInvariant()) { continue }
            $vus[$n.ToLowerInvariant()] = $true
            $b = Bascule ([string](Prop $cat 'libelle' $n)) ($deja -contains $n.ToLowerInvariant()) $n; $boutonsCats += $b; $rc.Children.Add($b) | Out-Null
        }
        # Une étiquette déjà posée sur la plage et qui n'est pas une catégorie de Vision : on la montre pour pouvoir l'enlever.
        foreach ($n in @(Prop $p 'etiquettes' @())) {
            if ($vus.ContainsKey(([string]$n).ToLowerInvariant())) { continue }
            $b = Bascule ([string]$n) $true ([string]$n); $boutonsCats += $b; $rc.Children.Add($b) | Out-Null
        }
        $sp.Children.Add($rc) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null

    # Les exceptions par appareil : la nuit ferme le téléphone, pas la liseuse.
    $personne = [string](Prop $a 'personne'); $boutonsSauf = @()
    $siens = @(@(Prop $maison 'appareils' @()) | Where-Object { $personne -and [string](Prop $_ 'personne') -eq $personne })
    if ($siens.Count -gt 1) {
        $Contenu.Children.Add((Section (T 'plage.pas_sur'))) | Out-Null
        $c = Carte; $sp = $c.Child
        $sp.Children.Add((Txt (T 'plage.pas_sur_aide') 12 'Texte2' $false '0,0,0,6')) | Out-Null
        $rs = New-Object System.Windows.Controls.WrapPanel
        $epargnes = @{}
        if (-not $neuve) {
            # Chaque appareil de la personne porte la même plage et dit s'il en est épargné.
            foreach ($x in $siens) { foreach ($q in @(Prop $x 'plages' @())) { if ([string](Prop $q 'id') -eq [string](Prop $p 'id') -and [bool](Prop $q 'epargne' $false)) { $epargnes[[string](Prop $x 'id')] = $true } } }
        }
        foreach ($x in $siens) {
            $idx = [string](Prop $x 'id')
            $b = Bascule ([string](Prop $x 'nom')) ($epargnes.ContainsKey($idx)) $idx; $boutonsSauf += $b; $rs.Children.Add($b) | Out-Null
        }
        $sp.Children.Add($rs) | Out-Null
        $Contenu.Children.Add($c) | Out-Null
    }

    $script:PlageEdit = @{ nom = $nom; debut = $debut; fin = $fin; jours = $boutonsJours; tout = $tout; cats = $boutonsCats; sauf = $boutonsSauf
        pc = [string](Prop $a 'id'); id = $(if ($neuve) { 0 } else { [int](Prop $p 'id') }); elements = ($portee -eq 'elements') }
    $r = Rangee
    $r.Children.Add((Bouton $(if ($neuve) { (T 'plage.ajouter') } else { (T 'plage.enregistrer') }) 'Primaire' {
        $x = $script:PlageEdit
        $n = Valeur $x.nom; $d = Valeur $x.debut; $f = Valeur $x.fin
        $motif = '^\s*([01]?\d|2[0-3])\s*[:hH]\s*([0-5]\d)?\s*$'
        $faute = ''
        if (-not $n) { $faute = (T 'plage.faute_nom') }
        elseif ($d -notmatch $motif -or $f -notmatch $motif) { $faute = (T 'plage.faute_heures') }
        $jours = @($x.jours | ForEach-Object { [bool]$_.Tag.on })
        if (-not $faute -and -not ($jours -contains $true)) { $faute = (T 'plage.faute_jour') }
        $corps = @{ action = 'plage'; op = $(if ($x.id) { 'modifier' } else { 'creer' }); pc = $x.pc; regle = $x.id; nom = $n; debut = $d; fin = $f; jours = $jours }
        if (-not $x.elements) {
            $cats = @($x.cats | Where-Object { [bool]$_.Tag.on } | ForEach-Object { [string]$_.Tag.valeur })
            if ([bool]$x.tout.Tag.on) { $corps.portee = 'session'; $corps.etiquettes = @() }
            elseif ($cats.Count -eq 0) { if (-not $faute) { $faute = (T 'plage.faute_portee') } }
            else { $corps.portee = 'etiquettes'; $corps.etiquettes = $cats }
        }
        if (@($x.sauf).Count -gt 0) { $corps.sauf = @($x.sauf | Where-Object { [bool]$_.Tag.on } | ForEach-Object { [string]$_.Tag.valeur }) }
        if ($faute) { $script:Vue.dit = $faute; Rafraichir; return }
        Agir $corps
        $retour = $script:Vue.retour
        if ($retour) { $retour.dit = (T 'plage.enregistree') }
        $script:Vue = $retour; Rafraichir; RelireBientot
    })) | Out-Null
    $r.Children.Add((Bouton (T 'commun.annuler') 'Secondaire' { $script:Vue = $script:Vue.retour; Rafraichir })) | Out-Null
    $Contenu.Children.Add($r) | Out-Null
}

# Les limites de temps par appli : tant de minutes par jour, tous appareils de la personne confondus.
function BlocLimites($a) {
    $limites = @(Prop $a 'limites' @())
    if ($null -eq (Prop $a 'limites')) { return }
    $Contenu.Children.Add((Section (T 'commun.titre_compte' @{ titre = (T 'limites.titre'); n = $limites.Count }))) | Out-Null
    $c = Carte; $sp = $c.Child
    $sp.Children.Add((Txt (T 'limites.aide') 12 'Texte2' $false '0,0,0,6')) | Out-Null
    if ($script:Vue.dit) { $sp.Children.Add((Txt ([string]$script:Vue.dit) 12 'Vert' $false '0,0,0,6')) | Out-Null }
    $idPc = [string](Prop $a 'id'); $k = 0; $deja = @{}
    foreach ($l in $limites) {
        if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
        $nom = [string](Prop $l 'nom'); $deja[$nom] = $true
        $min = [int](Prop $l 'minutes' 0); $passe = [double](Prop $l 'passe' 0)
        $atteint = ($passe -ge $min * 60)
        $g = New-Object System.Windows.Controls.StackPanel
        $g.Children.Add((Txt ([string](Prop $l 'libelle')) 14 'Texte' $true)) | Out-Null
        $g.Children.Add((Txt $(if ($atteint) { (T 'limites.atteinte' @{ passe = (Duree $passe); limite = (DureeMin $min) }) } else { (T 'limites.passe' @{ passe = (Duree $passe); limite = (DureeMin $min) }) }) 11 $(if ($atteint) { 'Rouge' } else { 'Texte2' }))) | Out-Null
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
        foreach ($def in @(@((T 'limites.moins_15'), -15), @((T 'limites.plus_15'), 15), @((T 'commun.retirer'), 0))) {
            $vers = if ($def[1] -eq 0) { 0 } else { [Math]::Max(5, [Math]::Min(1440, $min + [int]$def[1])) }
            if ($def[1] -ne 0 -and $vers -eq $min) { continue }
            $b = Bouton $def[0] 'Secondaire' {
                param($s, $e); $x = $s.Tag
                Agir @{ action = 'limite'; pc = [string]$x.pc; nom = [string]$x.nom; minutes = [int]$x.minutes }
                $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
            } @{ pc = $idPc; nom = $nom; minutes = $vers }
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($b) | Out-Null
        }
        $g.Children.Add($r) | Out-Null
        $sp.Children.Add($g) | Out-Null
    }
    if ($k -eq 0) { $sp.Children.Add((Txt (T 'limites.aucune') 12 'Texte3' $false '0,0,0,4')) | Out-Null }
    # En poser une : l'appli d'abord (les plus utilisées), la durée ensuite.
    $choisie = $script:Vue.limite
    $sp.Children.Add((Separateur)) | Out-Null
    if (-not $choisie) {
        $sp.Children.Add((Txt (T 'limites.limiter') 12 'Texte2' $false '0,0,0,6')) | Out-Null
        $connues = [ordered]@{}
        $personne = [string](Prop $a 'personne')
        $siens = @(@(Prop (Lire 'maison.json') 'appareils' @()) | Where-Object { [string](Prop $_ 'id') -eq $idPc -or ($personne -and [string](Prop $_ 'personne') -eq $personne) })
        $cumul = @{}
        foreach ($x in $siens) { foreach ($ap in @(Prop (Prop $x 'temps') 'total' @())) {
            $n = [string](Prop $ap 'nom'); if (-not $n -or $deja.ContainsKey($n)) { continue }
            if (-not $cumul.ContainsKey($n)) { $cumul[$n] = @{ s = 0.0; libelle = [string](Prop $ap 'libelle') } }
            $cumul[$n].s += [double](Prop $ap 'secondes' 0)
        } }
        $rc = New-Object System.Windows.Controls.WrapPanel
        foreach ($e in @($cumul.GetEnumerator() | Sort-Object { -$_.Value.s } | Select-Object -First 14)) {
            $b = Bouton ([string]$e.Value.libelle) 'Secondaire' {
                param($s, $ev); $script:Vue.limite = $s.Tag; $script:Vue.dit = ''; Rafraichir
            } @{ nom = [string]$e.Key; libelle = [string]$e.Value.libelle }
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $rc.Children.Add($b) | Out-Null
        }
        if ($rc.Children.Count -eq 0) { $sp.Children.Add((Txt (T 'limites.aucune_appli') 12 'Texte3')) | Out-Null }
        $sp.Children.Add($rc) | Out-Null
    } else {
        $sp.Children.Add((Txt (T 'limites.combien' @{ appli = [string]$choisie.libelle }) 13 'Texte' $true '0,0,0,8')) | Out-Null
        $rd = New-Object System.Windows.Controls.WrapPanel
        foreach ($def in @(@((DureeMin 30), 30), @((DureeMin 45), 45), @((DureeMin 60), 60), @((DureeMin 90), 90), @((DureeMin 120), 120), @((DureeMin 180), 180))) {
            $b = Bouton $def[0] 'Secondaire' {
                param($s, $e); $x = $s.Tag
                Agir @{ action = 'limite'; pc = [string]$x.pc; nom = [string]$x.nom; minutes = [int]$x.minutes }
                $script:Vue.limite = $null; $script:Vue.dit = (T 'limites.posee' @{ appli = [string]$x.libelle; duree = (DureeMin ([int]$x.minutes)) })
                Rafraichir; RelireBientot
            } @{ pc = $idPc; nom = [string]$choisie.nom; libelle = [string]$choisie.libelle; minutes = $def[1] }
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $rd.Children.Add($b) | Out-Null
        }
        $ba = Bouton (T 'commun.annuler') 'Secondaire' { $script:Vue.limite = $null; Rafraichir }
        $ba.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $rd.Children.Add($ba) | Out-Null
        $sp.Children.Add($rd) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null
}

# Les logiciels installés sur un appareil : les bloquer pour sa personne, ou les désinstaller.
function VueLogiciels($a) {
    $a = AppareilFrais $a
    $maison = Lire 'maison.json'
    # La désinstallation passe par les consignes « processus » (module Optimisations PC) ; « Bloquer » par le module Blocage.
    $permis = [bool](Prop $maison 'desinstallation' $false) -and (ModuleActif 'optimisations')
    $bloquerPermis = ModuleActif 'blocage'
    $liste = @(Prop $a 'logiciels' @())
    $intro = (T 'logiciels.intro')
    $Contenu.Children.Add((Txt $intro 12 'Texte2' $false '0,0,0,8')) | Out-Null
    if (-not (ModuleActif 'optimisations')) { $Contenu.Children.Add((Txt (T 'logiciels.module_coupe') 12 'Or' $false '0,0,0,8')) | Out-Null }
    elseif (-not $permis) { $Contenu.Children.Add((Txt (T 'logiciels.eteinte') 12 'Or' $false '0,0,0,8')) | Out-Null }
    if ($script:Vue.dit) { $Contenu.Children.Add((Txt ([string]$script:Vue.dit) 12 'Vert' $false '0,0,0,8')) | Out-Null }
    if ($liste.Count -eq 0) {
        $Contenu.Children.Add((Txt (T 'logiciels.liste_a_venir') 12 'Texte3')) | Out-Null
        return
    }
    $filtre = Champ (T 'logiciels.chercher')
    $Contenu.Children.Add($filtre) | Out-Null
    $c = Carte; $sp = $c.Child
    $idPc = [string](Prop $a 'id'); $bloques = @{}
    foreach ($b in @(Prop (Prop $a 'exceptions') 'bloques' @())) { $bloques[([string](Prop $b 'nom')).ToLowerInvariant()] = $true }
    $lignes = @()
    foreach ($l in $liste) {
        $nom = [string](Prop $l 'nom'); $cle = [string](Prop $l 'cle')
        $ligne = New-Object System.Windows.Controls.StackPanel; $ligne.Margin = [System.Windows.Thickness]::new(0, 6, 0, 6); $ligne.Tag = $nom.ToLowerInvariant() + ' ' + ([string](Prop $l 'editeur')).ToLowerInvariant()
        $ligne.Children.Add((Txt $nom 14 'Texte' $true)) | Out-Null
        $sous = @(); if ([string](Prop $l 'editeur')) { $sous += [string](Prop $l 'editeur') }; if ([string](Prop $l 'version')) { $sous += (T 'logiciels.version' @{ version = [string](Prop $l 'version') }) }
        if ($sous.Count) { $ligne.Children.Add((Txt ($sous -join '   ·   ') 11 'Texte2')) | Out-Null }
        $retour = Prop $l 'retour'; $decision = [string](Prop $l 'decision'); $refus = [string](Prop $l 'refus')
        if ($retour) {
            $etat = [string](Prop $retour 'etat'); $detail = [string](Prop $retour 'detail')
            $texte = switch ($etat) { 'fait' { (T 'logiciels.desinstalle') } 'echec' { (T 'logiciels.echec') } default { (T 'logiciels.impossible') } }
            if ($detail) { $texte = (T 'commun.nom_valeur' @{ nom = $texte; valeur = $detail }) }
            $ligne.Children.Add((Txt $texte 12 $(if ($etat -eq 'fait') { 'Vert' } else { 'Or' }) $false '0,4,0,0')) | Out-Null
        } elseif ($decision -eq 'desinstaller') {
            $ligne.Children.Add((Txt (T 'logiciels.demandee') 12 'Or' $false '0,4,0,0')) | Out-Null
        }
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
        $exes = @(Prop $l 'exes' @() | ForEach-Object { [string]$_ } | Where-Object { $_ })
        if ($exes.Count -gt 0 -and $bloquerPermis) {
            $tous = $true; foreach ($x in $exes) { if (-not $bloques.ContainsKey($x.ToLowerInvariant())) { $tous = $false } }
            if ($tous) { $r.Children.Add((Txt (T 'logiciels.bloque') 12 'Rouge' $false '0,6,10,0')) | Out-Null }
            else {
                $bb = Bouton (T 'logiciels.bloquer') 'Secondaire' {
                    param($s, $e); $x = $s.Tag
                    foreach ($n in @($x.exes)) { Agir @{ action = 'autoriser'; pc = [string]$x.pc; genre = 'apps'; nom = [string]$n; decision = 'bloquer' } }
                    $s.Content = (T 'logiciels.bloque_ok'); $s.IsEnabled = $false; RelireBientot
                } @{ pc = $idPc; exes = $exes }
                $bb.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($bb) | Out-Null
            }
        }
        if ($decision -eq 'desinstaller' -and -not $retour) {
            $ba = Bouton (T 'logiciels.annuler_demande') 'Secondaire' {
                param($s, $e); $x = $s.Tag
                Agir @{ action = 'logiciel'; pc = [string]$x.pc; cle = [string]$x.cle; geste = 'annuler' }
                $s.Content = '✓'; $s.IsEnabled = $false; RelireBientot
            } @{ pc = $idPc; cle = $cle }
            $ba.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($ba) | Out-Null
        } elseif ($refus) {
            $r.Children.Add((Txt (T 'logiciels.refus' @{ raison = $refus }) 11 'Texte3' $false '0,6,0,0')) | Out-Null
        } elseif ($permis -and -not ($retour -and [string](Prop $retour 'etat') -eq 'fait')) {
            # Deux temps, toujours : le premier clic pose la question, le second seulement désinstalle.
            $bd = Bouton $(if ($retour) { (T 'logiciels.reessayer') } else { (T 'logiciels.desinstaller') }) 'Secondaire' {
                param($s, $e); $x = $s.Tag
                if (-not $x.sur) {
                    $x.sur = $true; $s.Style = $script:W.Resources['Danger']
                    $s.Content = (T 'logiciels.confirmer' @{ appareil = [string]$x.appareil })
                    return
                }
                Agir @{ action = 'logiciel'; pc = [string]$x.pc; cle = [string]$x.cle; geste = 'desinstaller'; confirmation = $true }
                $s.Content = (T 'logiciels.demande_ok'); $s.IsEnabled = $false; RelireBientot
            } @{ pc = $idPc; cle = $cle; sur = $false; appareil = [string](Prop $a 'nom') }
            $bd.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($bd) | Out-Null
        }
        if ($r.Children.Count -gt 0) { $ligne.Children.Add($r) | Out-Null }
        $ligne.Children.Add((Separateur)) | Out-Null
        $sp.Children.Add($ligne) | Out-Null; $lignes += $ligne
    }
    $script:LignesLogiciels = $lignes
    $filtre.Add_TextChanged({ param($s, $e)
        $q = ''; if ($s.Text -ne $s.Tag) { $q = $s.Text.Trim().ToLowerInvariant() }
        foreach ($l in @($script:LignesLogiciels)) { $l.Visibility = $(if (-not $q -or ([string]$l.Tag).Contains($q)) { 'Visible' } else { 'Collapsed' }) }
    })
    $Contenu.Children.Add($c) | Out-Null
}

function VueCategories($a) {
    $maison = Lire 'maison.json'
    $cats = @(Prop $maison 'categories' @())
    $etats = Prop $a 'etiquettes_etat'
    $Contenu.Children.Add((Txt (T 'categories.aide') 12 'Texte2' $false '0,0,0,6')) | Out-Null
    $groupes = [ordered]@{ age = @(); categories = @(); tous = @() }
    $titresGroupes = @{ age = (T 'categories.groupe_age'); categories = (T 'categories.groupe_categories'); tous = (T 'categories.groupe_tous') }
    foreach ($c in $cats) {
        if ([bool](Prop $c 'maison' $false) -or [bool](Prop $c 'securite' $false)) { $groupes['tous'] += $c }
        elseif ([bool](Prop $c 'age' $false)) { $groupes['age'] += $c } else { $groupes['categories'] += $c }
    }
    foreach ($groupe in $groupes.Keys) {
        $liste = $groupes[$groupe]; if ($liste.Count -eq 0) { continue }
        $Contenu.Children.Add((Section $titresGroupes[$groupe])) | Out-Null
        $card = Carte; $sp = $card.Child; $k = 0
        $verrou = ($groupe -eq 'tous')
        foreach ($c in $liste) {
            if ($k++ -gt 0) { $sp.Children.Add((Separateur)) | Out-Null }
            $nom = [string](Prop $c 'nom')
            $nA = @(Prop $c 'apps' @()).Count; $nS = @(Prop $c 'sites' @()).Count
            $e = Prop $etats $nom
            $choix = 'neutre'; $coupe = $false; $parRegle = $false; $raison = ''
            if ($e -is [string]) { $choix = $e; $coupe = ($e -eq 'bloquer') }
            elseif ($null -ne $e) {
                $choix = [string](Prop $e 'choix' 'neutre'); $coupe = [bool](Prop $e 'coupe' $false)
                $parRegle = ([bool](Prop $e 'verrou' $false)) -and -not $verrou
                $raison = [string](Prop $e 'raison' '')
            }
            $g = New-Object System.Windows.Controls.StackPanel; $g.Cursor = 'Hand'; $g.Tag = $c; $g.Background = [System.Windows.Media.Brushes]::Transparent
            $g.Children.Add((Txt ([string](Prop $c 'libelle' $nom)) 14 $(if ($verrou) { 'Texte2' } else { 'Texte' }) $true)) | Out-Null
            $det = @(); if ($nA) { $det += (Tn 'categories.applis' $nA) }; if ($nS) { $det += (Tn 'categories.sites' $nS) }
            $d = if ($det.Count) { $det -join ', ' } else { (T 'categories.vide') }
            if ($choix -eq 'autoriser') { $d += (T 'categories.autorise_explicitement') }
            $g.Children.Add((Txt $d 11 'Texte2')) | Out-Null
            if ($raison -and ($parRegle -or $verrou)) { $g.Children.Add((Txt $raison 11 $(if ($parRegle) { 'Or' } else { 'Texte3' }))) | Out-Null }
            $detailCat = New-Object System.Windows.Controls.StackPanel; $detailCat.Visibility = 'Collapsed'; $detailCat.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
            foreach ($x in @(Prop $c 'apps' @())) { $detailCat.Children.Add((Txt ('•  ' + [string](Prop $x 'libelle')) 12 'Texte')) | Out-Null }
            foreach ($x in @(Prop $c 'sites' @())) { $detailCat.Children.Add((Txt ('◦  ' + [string]$x) 12 'Texte2')) | Out-Null }
            if ($detailCat.Children.Count -eq 0) { $detailCat.Children.Add((Txt (T 'categories.rien_classe') 12 'Texte3')) | Out-Null }
            $g.Children.Add($detailCat) | Out-Null
            $g.Add_MouseLeftButtonUp({ param($s, $e) $cc = $s.Children[$s.Children.Count - 1]; $cc.Visibility = $(if ($cc.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }); $e.Handled = $true })
            if ($verrou) { $droite = Chip $((NomLieu).ToUpper()) 'Texte3' }
            else {
                $droite = New-Object System.Windows.Controls.Primitives.ToggleButton
                $droite.Style = $W.Resources['Interrupteur']; $droite.IsChecked = $coupe
                if ($parRegle) { $droite.IsEnabled = $false; $droite.ToolTip = $raison }
                $droite.Tag = @{ pc = (Prop $a 'id'); etiquette = $nom }
                $droite.Add_Click({ param($s, $e); $t = $s.Tag
                    Agir @{ action = 'etiquette'; pc = [string]$t.pc; etiquette = [string]$t.etiquette; etat = $(if ($s.IsChecked) { 'bloquer' } else { 'neutre' }) }
                })
            }
            $sp.Children.Add((Deux $g $droite)) | Out-Null
        }
        $Contenu.Children.Add($card) | Out-Null
    }
}

# ---- Mon espace (1.121.0) ---------------------------------------------------
# La pièce de la personne de ce PC, son chauffage dans une marge, ses appareils, l'école et ce qu'elle a à faire.
# L'agent dépose espace.json, que seul ce compte peut lire ; la fenêtre dépose espace-*.json, que l'agent porte à Home
# Assistant. Rien n'est décidé ici : Home Assistant vérifie chaque geste, et ne connaît que la pièce de cette personne.
$script:Espace = $null; $script:EspaceEcrit = [datetime]::MinValue; $script:EspaceOnglet = 'piece'
$script:EspaceVoulu = $null; $script:EspaceVouluA = [datetime]::MinValue; $script:EspaceEnvoye = $true
$script:EspaceLireA = [datetime]::MinValue; $script:EspaceImage = $null; $script:EspaceImageV = ''
$script:EspaceTaches = @{}; $script:EspaceDit = ''
# 1.127.0 : le plan tourne en le faisant glisser ; l'angle choisi reste quand la page se refait.
$script:EspaceAngle = 0; $script:EspaceN = 0; $script:EspaceFond = $null; $script:EspacePoses = @(); $script:EspaceSaisie = $null
# @@TOUR@@
function EspaceLu() {
    # Relu seulement quand le fichier a changé. Illisible un instant (l'agent le refait) : on garde le précédent.
    $f = Join-Path $script:Dossier 'espace.json'
    if (-not [IO.File]::Exists($f)) { $script:Espace = $null; $script:EspaceEcrit = [datetime]::MinValue; return $null }
    $quand = [IO.File]::GetLastWriteTimeUtc($f)
    if ($quand -ne $script:EspaceEcrit) {
        $lu = Lire 'espace.json'
        if ($null -ne $lu) { $script:Espace = $lu; $script:EspaceEcrit = $quand }
    }
    return (Prop $script:Espace 'personne' $null)
}
function EspaceDeposer([string]$geste, [string]$appareil = '', $valeur = $null) {
    $o = @{ t = [string][DateTime]::UtcNow.Ticks; geste = $geste }
    if ($appareil) { $o.appareil = $appareil }
    if ($null -ne $valeur) { $o.valeur = [double]$valeur }
    try { ($o | ConvertTo-Json -Compress) | Set-Content -Path (Join-Path $script:Dossier ('espace-{0}.json' -f $o.t)) -Encoding UTF8 } catch { }
}
function EspaceDegres($n) { return ([double]$n).ToString('0.0', [Globalization.CultureInfo]::CurrentCulture) + ' °C' }
function EspaceJour([string]$iso) {
    $d = [datetime]::ParseExact($iso, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $n = ($d - (Get-Date).Date).Days
    if ($n -eq 0) { return (T 'verrou_ecran.aujourdhui') }
    if ($n -eq 1) { return (T 'verrou_ecran.demain') }
    return $d.ToString('dddd d MMMM')
}
function EspaceVue($vue) {
    # La première image de la vue : c'est sur elle que les appareils sont placés.
    if ($null -eq $vue -or -not [bool](Prop $vue 'prete' $false)) { return $script:EspaceImage }
    $v = [string](Prop $vue 'version' '')
    if ($v -eq $script:EspaceImageV) { return $script:EspaceImage }
    try {
        $o = [Convert]::FromBase64String([IO.File]::ReadAllText((Join-Path $script:Dossier 'vue-00.txt')).Trim())
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object System.IO.MemoryStream(, $o); $bi.EndInit(); $bi.Freeze()
        $script:EspaceImage = $bi; $script:EspaceImageV = $v
        $script:EspaceN = [int](Prop $vue 'images' 0); $script:EspaceAngle = 0; [void](TourLire $vue)
    } catch { }
    return $script:EspaceImage
}
function EspaceConsigne($c) { if ($null -ne $script:EspaceVoulu) { return [double]$script:EspaceVoulu } else { return (Prop $c 'consigne' $null) } }
function EspaceBouger([double]$pas) {
    # Plusieurs appuis de suite ne font qu'un réglage : il part sept dixièmes de seconde après le dernier.
    $c = Prop (EspaceLu) 'chauffage' $null
    if ($null -eq $c -or -not [bool]$c.reglable) { return }
    $de = EspaceConsigne $c; if ($null -eq $de) { $de = $c.prevu }
    $script:EspaceVoulu = [math]::Max([double]$c.min, [math]::Min([double]$c.max, [double]$de + $pas))
    $script:EspaceVouluA = Get-Date; $script:EspaceEnvoye = $false
    Rafraichir
}
function EspaceBascule($a) {
    # Un geste sur le plan ou dans la liste : la télé ouvre sa télécommande, le reste s'allume ou s'éteint.
    if ('tele', 'lecteur' -contains [string]$a.genre) { $script:EspaceOnglet = 'commande'; Rafraichir; return }
    if ([string]$a.genre -eq 'chauffage' -or -not @($a.gestes).Count) { return }
    EspaceDeposer $(if ([bool]$a.allume) { 'eteindre' } else { 'allumer' }) ([string]$a.cle)
}
function EspaceTourner([int]$i) {
    # L'image de cet angle, avec ce qui est allumé, et chaque appareil à sa place sur elle.
    if ($null -ne $script:Tour) { $i = TourBoucle $i $script:EspaceN } else { $i = 0 }
    $image = $(if ($i -gt 0) { TourImage ('vue-{0:00}.txt' -f $i) } else { $script:EspaceImage })
    if ($null -eq $image) { return }
    $script:EspaceAngle = $i
    $script:EspaceFond.ImageSource = TourSource $i @(@(Prop (EspaceLu) 'allumes' @()) | Where-Object { $_ }) $image
    $l = [double]$script:EspaceImage.PixelWidth; $h = [double]$script:EspaceImage.PixelHeight
    foreach ($b in $script:EspacePoses) {
        $place = EspacePlace $b.Tag $i
        if ($null -eq $place) { $b.Visibility = 'Collapsed'; continue }
        # Centré sur l'appareil, sans jamais sortir de l'image.
        $b.Visibility = 'Visible'
        $x = $l * [double]$place[0] / 100.0 - $b.DesiredSize.Width / 2.0; $y = $h * [double]$place[1] / 100.0 - $b.DesiredSize.Height / 2.0
        [System.Windows.Controls.Canvas]::SetLeft($b, [math]::Max([double]8, [math]::Min([double]($l - $b.DesiredSize.Width - 8), [double]$x)))
        [System.Windows.Controls.Canvas]::SetTop($b, [math]::Max([double]8, [math]::Min([double]($h - $b.DesiredSize.Height - 8), [double]$y)))
    }
}
function EspacePlace($a, [int]$i) {
    # Sur une vue qui tourne, la place vient de la vue elle-même ; sinon, du réglage (première image).
    if ($null -eq $script:Tour) { if ($null -eq (Prop $a 'x' $null)) { return $null }; return @([double]$a.x, [double]$a.y) }
    $calque = [string](Prop $a 'calque' ''); if (-not $calque) { return $null }
    $places = Prop $script:Tour.places $calque $null
    if ($null -eq $places -or $null -eq $places[$i]) { return $null }
    return @([double]$places[$i][0], [double]$places[$i][1])
}
function EspacePlan($p) {
    $image = EspaceVue (Prop $p 'vue' $null)
    if ($null -eq $image) { return $null }
    $l = [double]$image.PixelWidth; $h = [double]$image.PixelHeight
    $toile = New-Object System.Windows.Controls.Canvas; $toile.Width = $l; $toile.Height = $h
    $fond = New-Object System.Windows.Media.ImageBrush; $fond.ImageSource = $image; $fond.Stretch = 'Fill'
    $script:EspaceFond = $fond; $script:EspacePoses = @(); $script:EspaceSaisie = $null
    $cadre = New-Object System.Windows.Controls.Border; $cadre.Width = $l; $cadre.Height = $h
    $cadre.CornerRadius = [System.Windows.CornerRadius]::new(28); $cadre.Background = $fond; $cadre.Child = $toile
    foreach ($a in @(@(Prop $p 'appareils' @()) | Where-Object { $_ -and $null -ne (EspacePlace $_ 0) })) {
        $chaud = ([string]$a.genre -eq 'chauffage')
        $c = Prop $p 'chauffage' $null
        $allume = $(if ($chaud) { [bool](Prop $c 'chauffe' $false) } else { [bool]$a.allume })
        $texte = [string]$a.nom
        if ($chaud) { $v = EspaceConsigne $c; $texte = $(if ($null -ne $v) { EspaceDegres $v } else { [string]$a.nom }) }
        $b = New-Object System.Windows.Controls.Button
        $b.Style = $script:W.Resources[$(if ($allume) { 'Primaire' } else { 'Secondaire' })]
        $b.Content = $texte; $b.FontSize = 22; $b.Padding = [System.Windows.Thickness]::new(18, 10, 18, 10); $b.Tag = $a
        $b.ToolTip = $(if ([string]$a.raison) { [string]$a.raison } else { [string]$a.nom })
        $b.Opacity = $(if ([bool]$a.la) { 1.0 } else { 0.6 })
        $b.Add_Click({ param($s, $e) EspaceBascule $s.Tag })
        $b.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
        $toile.Children.Add($b) | Out-Null; $script:EspacePoses += $b
    }
    EspaceTourner $script:EspaceAngle
    if ($null -ne $script:Tour -and $script:EspaceN -gt 1) {
        $aide = Txt (T 'verrou_ecran.tourner') 20 'Texte2'; $aide.Foreground = [System.Windows.Media.SolidColorBrush][System.Windows.Media.Color]::FromArgb(200, 255, 255, 255)
        $aide.IsHitTestVisible = $false; [System.Windows.Controls.Canvas]::SetRight($aide, 22); [System.Windows.Controls.Canvas]::SetBottom($aide, 14)
        $toile.Children.Add($aide) | Out-Null
        $cadre.Cursor = [System.Windows.Input.Cursors]::SizeWE
        $cadre.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $script:EspaceSaisie = @($e.GetPosition($s).X, $script:EspaceAngle); [void]$s.CaptureMouse() })
        $cadre.Add_MouseMove({ param($s, $e)
            if ($null -eq $script:EspaceSaisie) { return }
            $i = TourBoucle ([int][math]::Round($script:EspaceSaisie[1] - ($e.GetPosition($s).X - $script:EspaceSaisie[0]) / 26.0)) $script:EspaceN
            if ($i -ne $script:EspaceAngle) { EspaceTourner $i }
        })
        $cadre.Add_MouseLeftButtonUp({ param($s, $e) $script:EspaceSaisie = $null; $s.ReleaseMouseCapture() })
        $cadre.Add_LostMouseCapture({ $script:EspaceSaisie = $null })
    }
    $vb = New-Object System.Windows.Controls.Viewbox; $vb.Stretch = 'Uniform'; $vb.MaxHeight = 460; $vb.HorizontalAlignment = 'Left'
    $vb.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12); $vb.Child = $cadre
    return $vb
}
function EspaceChauffage($c) {
    if ($null -eq $c) { return }
    if ($null -ne $script:EspaceVoulu -and $script:EspaceEnvoye -and ([double]$script:EspaceVoulu -eq [double]$c.consigne -or
        ((Get-Date) - $script:EspaceVouluA).TotalSeconds -gt 20)) { $script:EspaceVoulu = $null }
    $carte = Carte 'Haute'; $sp = $carte.Child
    $v = EspaceConsigne $c; $ok = [bool]$c.reglable
    $g = New-Object System.Windows.Controls.StackPanel
    $g.Children.Add((Txt (T 'espace.chauffage') 15 'Texte' $true)) | Out-Null
    if ($null -ne $c.mesure) { $g.Children.Add((Txt (T 'espace.mesure' @{ n = (EspaceDegres $c.mesure) }) 12 'Texte2' $false '0,2,0,0')) | Out-Null }
    $r = Rangee
    $moins = Bouton ([string][char]0x2212) 'Secondaire' { EspaceBouger (-0.5) }; $plus = Bouton '+' 'Primaire' { EspaceBouger 0.5 }
    foreach ($b in $moins, $plus) { $b.FontSize = 18; $b.Width = 48; $b.Padding = [System.Windows.Thickness]::new(0, 6, 0, 6) }
    $moins.IsEnabled = $ok -and ($null -eq $v -or [double]$v -gt [double]$c.min)
    $plus.IsEnabled = $ok -and ($null -eq $v -or [double]$v -lt [double]$c.max); $plus.Margin = [System.Windows.Thickness]::new(0)
    $t = Txt $(if ($null -ne $v) { EspaceDegres $v } else { [string][char]0x2013 }) 22 'Or' $true; $t.Width = 96; $t.TextAlignment = 'Center'; $t.VerticalAlignment = 'Center'
    $t.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $r.Children.Add($moins) | Out-Null; $r.Children.Add($t) | Out-Null; $r.Children.Add($plus) | Out-Null
    $sp.Children.Add((Deux $g $r)) | Out-Null
    $aide = $(if ($ok) { (T 'espace.prevu' @{ n = (EspaceDegres $c.prevu); min = (EspaceDegres $c.min); max = (EspaceDegres $c.max) }) + ' ' + (T 'espace.tient') } else { [string]$c.raison })
    $sp.Children.Add((Txt $aide 12 'Texte2' $false '0,10,0,0')) | Out-Null
    $Contenu.Children.Add($carte) | Out-Null
}
function EspacePiece($p) {
    $plan = EspacePlan $p
    if ($null -ne $plan) { $Contenu.Children.Add($plan) | Out-Null }
    EspaceChauffage (Prop $p 'chauffage' $null)
    $liste = @(@(Prop $p 'appareils' @()) | Where-Object { $_ -and [string]$_.genre -ne 'chauffage' })
    if (-not $liste.Count) { return }
    $Contenu.Children.Add((Section (T 'espace.appareils'))) | Out-Null
    $carte = Carte 'Haute'; $k = 0
    foreach ($a in $liste) {
        if ($k++ -gt 0) { $carte.Child.Children.Add((Separateur)) | Out-Null }
        $g = New-Object System.Windows.Controls.StackPanel
        $g.Children.Add((Txt ([string]$a.nom) 14 'Texte' $true)) | Out-Null
        $g.Children.Add((Txt $(if ([string]$a.raison) { [string]$a.raison } elseif ([bool]$a.allume) { T 'espace.allume' } else { T 'espace.eteint' }) 12 'Texte2')) | Out-Null
        $media = 'tele', 'lecteur' -contains [string]$a.genre
        $b = Bouton $(if ($media) { T 'espace.commande' } elseif ([bool]$a.allume) { T 'espace.g_eteindre' } else { T 'espace.g_allumer' }) $(if ([bool]$a.allume) { 'Primaire' } else { 'Secondaire' }) { param($s, $e) EspaceBascule $s.Tag } $a
        $b.IsEnabled = (@($a.gestes).Count -gt 0)
        $carte.Child.Children.Add((Deux $g $b)) | Out-Null
    }
    $Contenu.Children.Add($carte) | Out-Null
}
function EspaceCommande($p) {
    $liste = @(@(Prop $p 'appareils' @()) | Where-Object { $_ -and 'tele', 'lecteur' -contains [string]$_.genre })
    if (-not $liste.Count) { $Contenu.Children.Add((Txt (T 'espace.aucun_appareil') 13 'Texte2' $false '4,8,0,12')) | Out-Null; return }
    $fleches = @{ haut = [char]0x25B2; bas = [char]0x25BC; gauche = [char]0x25C0; droite = [char]0x25B6 }
    foreach ($a in $liste) {
        $carte = Carte 'Haute'; $sp = $carte.Child
        $sp.Children.Add((Txt ([string]$a.nom) 16 'Texte' $true)) | Out-Null
        $etat = @($(if ([string]$a.raison) { [string]$a.raison } elseif ([bool]$a.allume) { T 'espace.allume' } else { T 'espace.eteint' }))
        if ([string](Prop $a 'titre' '')) { $etat += [string]$a.titre }
        if ($null -ne (Prop $a 'volume' $null)) { $etat += (T 'espace.volume' @{ n = [int]$a.volume }) }
        $sp.Children.Add((Txt ($etat -join ' · ') 12 'Texte2' $false '0,2,0,12')) | Out-Null
        # Des rangées centrées, chacune avec les seuls gestes que l'appareil accepte en ce moment.
        foreach ($rangee in @(@('allumer', 'eteindre'), @('haut'), @('gauche', 'ok', 'droite'), @('bas'), @('retour', 'accueil', 'lecture'), @('precedent', 'suivant'), @('moins', 'muet', 'plus'))) {
            $la = @($rangee | Where-Object { @($a.gestes) -contains $_ })
            if (-not $la.Count) { continue }
            $r = Rangee; $r.HorizontalAlignment = 'Center'; $r.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
            foreach ($g in $la) {
                $b = Bouton $(if ($fleches[$g]) { [string]$fleches[$g] } else { T ('espace.g_' + $g) }) $(if ($g -eq 'ok') { 'Primaire' } else { 'Secondaire' }) { param($s, $e) EspaceDeposer ([string]$s.Tag[0]) ([string]$s.Tag[1]) } @($g, [string]$a.cle)
                $b.Margin = [System.Windows.Thickness]::new(4, 0, 4, 0)
                if ($fleches[$g] -or $g -eq 'ok') { $b.Width = 64; $b.Height = 44 } else { $b.MinWidth = 104 }
                $r.Children.Add($b) | Out-Null
            }
            $sp.Children.Add($r) | Out-Null
        }
        $Contenu.Children.Add($carte) | Out-Null
    }
}
function EspaceNotes($p) {
    $notes = Prop $p 'notes' $null
    if ($null -ne $notes) {
        $Contenu.Children.Add((Section (T 'verrou_ecran.onglet_notes'))) | Out-Null
        $carte = Carte 'Haute'; $sp = $carte.Child
        $m = Prop $notes 'moyenne' $null
        if ($null -ne $m) { $nom = Txt (T 'verrou_ecran.moyenne') 14 'Texte' $true; $nom.VerticalAlignment = 'Center'; $sp.Children.Add((Deux $nom (Txt ([double]$m).ToString('0.0', [Globalization.CultureInfo]::CurrentCulture) 24 'Or' $true))) | Out-Null }
        $liste = @(@(Prop $notes 'liste' @()) | Where-Object { $_ } | Select-Object -First 6)
        if (-not $liste.Count) { $sp.Children.Add((Txt (T 'verrou_ecran.notes_vide') 13 'Texte2')) | Out-Null }
        foreach ($n in $liste) {
            $sp.Children.Add((Separateur)) | Out-Null
            $bas = @(EspaceJour ([string]$n.date))
            if ([string]$n.classe) { $bas += (T 'verrou_ecran.classe' @{ n = [string]$n.classe }) }
            if ([string]$n.sujet) { $bas += [string]$n.sujet }
            $g = New-Object System.Windows.Controls.StackPanel
            $g.Children.Add((Txt ([string]$n.matiere) 14 'Texte' $true)) | Out-Null; $g.Children.Add((Txt ($bas -join ' · ') 12 'Texte2')) | Out-Null
            $sp.Children.Add((Deux $g (Txt ([string]$n.note) 16 'Texte' $true))) | Out-Null
        }
        $Contenu.Children.Add($carte) | Out-Null
    }
}
function EspaceDevoirs($p) {
    $Contenu.Children.Add((Section (T 'verrou_ecran.onglet_devoirs'))) | Out-Null
    $carte = Carte 'Haute'; $sp = $carte.Child; $jour = ''
    $liste = @(@($p.devoirs) | Where-Object { $_ })
    if (-not $liste.Count) { $sp.Children.Add((Txt (T 'verrou_ecran.devoirs_vide') 13 'Texte2')) | Out-Null }
    foreach ($d in $liste) {
        if ([string]$d.date -ne $jour) { $sp.Children.Add((Txt (EspaceJour ([string]$d.date)) 12 'Or' $true $(if ($jour) { '0,14,0,0' } else { '0' }))) | Out-Null; $jour = [string]$d.date }
        $fait = [bool](Prop $d 'fait' $false)
        $sp.Children.Add((Txt ([string]$d.matiere + $(if ($fait) { '  ' + [char]0x2713 + ' ' + (T 'verrou_ecran.devoir_fait') } else { '' })) 14 $(if ($fait) { 'Vert' } else { 'Texte' }) $true '0,6,0,0')) | Out-Null
        if ([string]$d.texte) { $sp.Children.Add((Txt ([string]$d.texte) 12 'Texte2')) | Out-Null }
    }
    $Contenu.Children.Add($carte) | Out-Null
}
function EspaceTacheFaite([string]$id) {
    try { (@{ tache = $id } | ConvertTo-Json -Compress) | Set-Content -Path (Join-Path $script:Dossier ('tache-{0}.json' -f [DateTime]::UtcNow.Ticks)) -Encoding UTF8; $script:EspaceTaches[$id] = Get-Date } catch { }
    Rafraichir
}
function EspaceAFaire($p) {
    $liste = @(@(Prop $p 'a_faire' @()) | Where-Object { $_ })
    $carte = Carte 'Haute'; $k = 0
    if (-not $liste.Count) { $carte.Child.Children.Add((Txt (T 'verrou_ecran.taches_vide') 13 'Texte2')) | Out-Null }
    foreach ($t in $liste) {
        if ($k++ -gt 0) { $carte.Child.Children.Add((Separateur)) | Out-Null }
        $id = [string]$t.id
        $envoi = $script:EspaceTaches.ContainsKey($id) -and ((Get-Date) - $script:EspaceTaches[$id]).TotalSeconds -lt 20
        if ([bool](Prop $t 'attente' $false)) { $droite = Txt (T 'verrou_ecran.tache_attente') 12 'Or' $true }
        elseif ($envoi) { $droite = Txt (T 'verrou_ecran.tache_envoi') 12 'Or' $true }
        else { $droite = Bouton (T 'verrou_ecran.tache_faite') 'Secondaire' { param($s, $e) EspaceTacheFaite ([string]$s.Tag) } $id }
        $nom = Txt ([string]$t.texte) 14; $nom.VerticalAlignment = 'Center'
        $carte.Child.Children.Add((Deux $nom $droite)) | Out-Null
    }
    $Contenu.Children.Add($carte) | Out-Null
    if (-not (ModuleActif 'messages')) { return }
    $Contenu.Children.Add((Section (T 'espace.messages'))) | Out-Null
    $carte = Carte 'Haute'; $k = 0
    $liste = @(@(MsgListe) | Where-Object { [string](Prop $_ 'type' '') -ne 'animation' } | Select-Object -First 6)
    if (-not $liste.Count) { $carte.Child.Children.Add((Txt (T 'espace.aucun_message') 13 'Texte2')) | Out-Null }
    foreach ($m in $liste) {
        if ($k++ -gt 0) { $carte.Child.Children.Add((Separateur)) | Out-Null }
        $g = New-Object System.Windows.Controls.StackPanel
        $g.Children.Add((Txt ([string]$m.title) 14 'Or' $true)) | Out-Null
        if ([string]$m.text) { $g.Children.Add((Txt ([string]$m.text) 13)) | Out-Null }
        if ([string]$m.bloquant -eq 'non') {
            $carte.Child.Children.Add((Deux $g (Bouton (T 'message.jai_lu') 'Secondaire' { param($s, $e) MsgAccuser $s.Tag 'lu'; Rafraichir } $m))) | Out-Null
        } else { $carte.Child.Children.Add($g) | Out-Null }
    }
    $Contenu.Children.Add($carte) | Out-Null
}
# ---- L'école (1.128.0) : s'entraîner et ses résultats, les notes, les devoirs, ce qu'il y a à faire --------
$script:EcoleOnglet = 'questions'; $script:QVu = ''; $script:QEnvoi = ''; $script:QEnvoiA = [datetime]::MinValue; $script:QTexte = ''
function EntrainementDeposer([string]$op, [string]$jeton = '', [string]$reponse = '') {
    if ($script:QEnvoi) { return }
    $o = @{ t = [string][DateTime]::UtcNow.Ticks; geste = 'question'; op = $op; jeton = $jeton; reponse = $reponse }
    try { ($o | ConvertTo-Json -Compress) | Set-Content -Path (Join-Path $script:Dossier ('espace-{0}.json' -f $o.t)) -Encoding UTF8 } catch { return }
    $script:QEnvoi = $o.t; $script:QEnvoiA = Get-Date; $script:QTexte = ''
    Rafraichir
}
function PageEcole($blocs) {
    $p = EspaceLu
    $defs = @()
    if (@($blocs | Where-Object { 'questions', 'resultats' -contains $_ }).Count) { $defs += , @('questions', (T 'entrainement.onglet')) }
    if ($blocs -contains 'notes') { $defs += , @('notes', (T 'verrou_ecran.onglet_notes')) }
    if ($blocs -contains 'devoirs') { $defs += , @('devoirs', (T 'verrou_ecran.onglet_devoirs')) }
    $n = @(@(Prop $p 'a_faire' @()) | Where-Object { $_ }).Count
    if ($blocs -contains 'a_faire') { $defs += , @('a_faire', ((T 'espace.a_faire') + $(if ($n) { " · $n" } else { '' }))) }
    if (@($defs | ForEach-Object { $_[0] }) -notcontains $script:EcoleOnglet) { $script:EcoleOnglet = [string]$defs[0][0] }
    SousOnglets $defs $script:EcoleOnglet 'EcoleOnglet'
    EspaceRetour
    switch ($script:EcoleOnglet) {
        'questions' { EcoleQuestions $p $blocs }
        'notes' { EspaceNotes $p }
        'devoirs' { EspaceDevoirs $p }
        default { EspaceAFaire $p }
    }
}
function EcoleQuestions($p, $blocs) {
    $g = New-Object System.Windows.Controls.Grid
    if ($blocs -contains 'questions') {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = [System.Windows.GridLength]::new(3, 'Star'); $g.ColumnDefinitions.Add($cd)
        $c = Carte 'Haute'; $c.VerticalAlignment = 'Top'; $c.Margin = [System.Windows.Thickness]::new(0, 0, 12, 12); EntrainementDans $c.Child; $g.Children.Add($c) | Out-Null
    }
    $r = Prop $p 'resultats' $null
    if ($blocs -contains 'resultats' -and $null -ne $r) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = [System.Windows.GridLength]::new(2, 'Star'); $g.ColumnDefinitions.Add($cd)
        $c = Carte; $c.VerticalAlignment = 'Top'; [System.Windows.Controls.Grid]::SetColumn($c, $g.ColumnDefinitions.Count - 1)
        $c.Child.Children.Add((Txt (T 'resultats.titre') 17 'Texte' $true)) | Out-Null
        ResultatsDans $c.Child $r 5; $g.Children.Add($c) | Out-Null
    }
    $Contenu.Children.Add($g) | Out-Null
}
function EntrainementDans($sp) {
    $e = Prop $script:Espace 'entrainement' $null
    $script:QVu = [string](Prop $e 't' '')
    # Une réponse de Home Assistant, ou vingt secondes de silence : on peut de nouveau envoyer.
    if ($script:QEnvoi -and ($script:QVu -eq $script:QEnvoi -or ((Get-Date) - $script:QEnvoiA).TotalSeconds -gt 20)) { $script:QEnvoi = '' }
    $serie = Prop $e 'serie' $null; $q = Prop $serie 'question' $null
    $sp.Children.Add((Txt (T 'entrainement.titre') 17 'Texte' $true)) | Out-Null
    if ($null -ne $e -and -not [bool]$e.ok) { $sp.Children.Add((Txt ([string]$e.texte) 13 'Rouge' $false '0,6,0,0')) | Out-Null }
    if ($null -eq $q) {
        $sp.Children.Add((Txt (T 'entrainement.aide') 13 'Texte2' $false '0,4,0,14')) | Out-Null
        $b = Bouton $(if ($script:QEnvoi) { T 'verrou_ecran.questions_attente' } else { T 'verrou_ecran.questions_commencer' }) 'Primaire' { EntrainementDeposer 'commencer' }
        $b.HorizontalAlignment = 'Left'; $b.IsEnabled = (-not $script:QEnvoi); $sp.Children.Add($b) | Out-Null
        return
    }
    $sp.Children.Add((Txt (T 'entrainement.score' @{ bonnes = [int](Prop $serie 'bonnes' 0); erreurs = [int](Prop $serie 'erreurs' 0) }) 12 'Texte2' $false '0,2,0,0')) | Out-Null
    if ($null -ne (Prop $e 'juste' $null)) {
        $juste = [bool]$e.juste
        $sp.Children.Add((Txt $(if ($juste) { T 'verrou_ecran.questions_juste' } else { T 'verrou_ecran.questions_faux' @{ reponse = [string]$e.attendu } }) 14 $(if ($juste) { 'Vert' } else { 'Rouge' }) $true '0,10,0,0')) | Out-Null
        if ([string]$e.explication) { $sp.Children.Add((Txt ([string]$e.explication) 12 'Texte2' $false '0,2,0,0')) | Out-Null }
        $sp.Children.Add((Separateur)) | Out-Null
    }
    if ([string](Prop $q 'theme' '')) { $sp.Children.Add((Txt ([string]$q.theme) 11 'Or' $true '0,10,0,0')) | Out-Null }
    $sp.Children.Add((Txt ([string]$q.texte) 19 'Texte' $true '0,4,0,10')) | Out-Null
    foreach ($cle in 'image', 'aide_image') {
        $image = $(if ([string](Prop $q $cle '')) { ImageDe ([string](Prop $q $cle '')) } else { $null })
        if ($null -ne $image) {
            $i = New-Object System.Windows.Controls.Image; $i.Source = $image; $i.MaxHeight = 180; $i.HorizontalAlignment = 'Left'; $i.Stretch = 'Uniform'
            $i.StretchDirection = 'DownOnly'; $i.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10); $sp.Children.Add($i) | Out-Null
        }
    }
    if ([string](Prop $q 'aide' '')) { $sp.Children.Add((Txt ([string]$q.aide) 12 'Texte2' $false '0,0,0,10')) | Out-Null }
    $choix = @(@(Prop $q 'choix' @()) | Where-Object { [string]$_ })
    if ($choix.Count) {
        foreach ($c in $choix) {
            $b = Bouton '' 'Secondaire' { param($s, $e) EntrainementDeposer 'repondre' ([string]$s.Tag[0]) ([string]$s.Tag[1]) } @([string]$q.jeton, [string]$c)
            $b.Content = Txt ([string]$c) 14; $b.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8); $b.HorizontalAlignment = 'Stretch'; $b.IsEnabled = (-not $script:QEnvoi)
            $sp.Children.Add($b) | Out-Null
        }
        return
    }
    $champ = Champ (T 'verrou_ecran.questions_indice'); $champ.IsEnabled = (-not $script:QEnvoi); $champ.Margin = [System.Windows.Thickness]::new(0)
    $script:QChamp = $champ; $script:QJeton = [string]$q.jeton
    if ($script:QTexte) { $champ.Text = $script:QTexte; $champ.Foreground = (Pinceau 'Texte') }
    $champ.Add_TextChanged({ param($s, $e) $script:QTexte = (Valeur $s) })
    $champ.Add_KeyDown({ param($s, $e) if ([string]$e.Key -eq 'Return' -and (Valeur $s)) { $e.Handled = $true; EntrainementDeposer 'repondre' $script:QJeton (Valeur $s) } })
    $ok = Bouton $(if ($script:QEnvoi) { T 'verrou_ecran.questions_attente' } else { T 'verrou_ecran.questions_valider' }) 'Primaire' { if (Valeur $script:QChamp) { EntrainementDeposer 'repondre' $script:QJeton (Valeur $script:QChamp) } }
    $ok.IsEnabled = (-not $script:QEnvoi); $ok.Margin = [System.Windows.Thickness]::new(0)
    $sp.Children.Add((Deux $champ $ok)) | Out-Null
    # Une question après l'autre, au clavier.
    if (-not $script:QEnvoi) { [void]$champ.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Input, [action]{ try { [void]$script:QChamp.Focus() } catch { } }) }
}
function ImageDe([string]$base64) {
    try {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object System.IO.MemoryStream(, [Convert]::FromBase64String($base64.Trim())); $bi.EndInit(); $bi.Freeze()
        return $bi
    } catch { return $null }
}
function EspaceRetour() {
    $retour = Prop $script:Espace 'retour' $null
    if ($null -ne $retour -and [string]$retour.texte -and [string]$retour.t -ne $script:EspaceDit) {
        $Contenu.Children.Add((Txt ([string]$retour.texte) 13 $(if ([bool]$retour.ok) { 'Vert' } else { 'Rouge' }) $false '4,0,0,10')) | Out-Null
    }
}

# ---- Le lieu (1.128.0) : tout le plan pour un {decideur}, sa pièce et sa télécommande pour chacun -----------
$script:LieuVu = $false
function PageLieu($blocs) {
    $p = EspaceLu; $plan = $blocs -contains 'plan'
    $defs = @()
    # Une rangée pour tout : les niveaux du plan, puis sa pièce et sa télécommande.
    $ouverte = ($plan -and (GestionOuverte))
    if ($script:EspaceOnglet -like 'plan:*') {
        $voulu = $script:EspaceOnglet.Substring(5); $script:EspaceOnglet = 'plan'
        if ($voulu -ne $script:PlanNiveau) { $script:PlanNiveau = $voulu; $script:PlanPiece = ''; $script:PlanAngle = 0 }
        $script:PlanCamera = ''
    }
    $niveaux = @($(if ($ouverte) { Prop (PlanLu) 'niveaux' @() }) | Where-Object { $_ })
    if ($niveaux.Count -and @($niveaux | ForEach-Object { [string]$_.id }) -notcontains $script:PlanNiveau) {
        # Première ouverture : le niveau où il y a le plus de pièces, pas forcément le premier de la liste.
        $script:PlanNiveau = [string](@($niveaux | Sort-Object { -@(@($_.pieces) | Where-Object { $_ }).Count })[0].id)
    }
    foreach ($n in $niveaux) { $defs += , @(('plan:' + [string]$n.id), $(if ([string]$n.nom) { [string]$n.nom } else { NomLieu })) }
    if ($plan -and -not $niveaux.Count) { $defs += , @('plan', (T 'plan.titre')) }
    if ($blocs -contains 'piece') { $piece = [string](Prop $p 'piece' ''); $defs += , @('piece', $(if ($piece) { $piece } else { T 'espace.piece' })) }
    if ($blocs -contains 'commande') { $defs += , @('commande', (T 'espace.commande')) }
    # Première ouverture : le plan pour qui l'a, sauf s'il est encore fermé et que sa pièce, elle, ne l'est pas.
    if (-not $script:LieuVu) { $script:LieuVu = $true; $script:EspaceOnglet = $(if ($plan) { 'plan' } else { [string]$defs[0][0] }); if ($plan -and -not $ouverte -and $defs.Count -gt 1) { $script:EspaceOnglet = [string]$defs[1][0] } }
    if (-not ($plan -and $script:EspaceOnglet -eq 'plan') -and @($defs | ForEach-Object { $_[0] }) -notcontains $script:EspaceOnglet) { $script:EspaceOnglet = $(if ($plan) { 'plan' } else { [string]$defs[0][0] }) }
    $script:GestionVue = ($ouverte -and $script:EspaceOnglet -eq 'plan')
    SousOnglets $defs $(if ($script:EspaceOnglet -eq 'plan' -and $niveaux.Count) { 'plan:' + $script:PlanNiveau } else { $script:EspaceOnglet }) 'EspaceOnglet'
    if ($script:EspaceOnglet -eq 'plan') { if ($ouverte) { PlanPage } else { GestionCarte }; return }
    EspaceRetour
    if ($script:EspaceOnglet -eq 'commande') { EspaceCommande $p } else { EspacePiece $p }
}

$script:PlanDossier = $script:Dossier -replace '-session\\?$', '-gestion'
$script:Plan = $null; $script:PlanEcrit = [datetime]::MinValue; $script:PlanLireA = [datetime]::MinValue
$script:PlanNiveau = ''; $script:PlanPiece = ''; $script:PlanAngle = 0; $script:PlanSaisie = $null; $script:PlanDit = ''
$script:PlanCache = @{}; $script:PlanTours = @{}; $script:PlanVoulu = $null; $script:PlanPoses = @(); $script:PlanAttend = @{}; $script:PlanDernier = ''
function PlanLu() {
    # Relu seulement quand le fichier a changé. Le dossier est fermé aux autres comptes du PC.
    $f = Join-Path $script:PlanDossier 'plan.json'
    if (-not [IO.File]::Exists($f)) { $script:Plan = $null; $script:PlanEcrit = [datetime]::MinValue; return $null }
    $quand = [IO.File]::GetLastWriteTimeUtc($f)
    if ($quand -ne $script:PlanEcrit) {
        try { $script:Plan = [IO.File]::ReadAllText($f) | ConvertFrom-Json; $script:PlanEcrit = $quand } catch { }
    }
    return $script:Plan
}
function PlanDeposer([string]$geste, [string]$appareil = '', $valeur = $null, [string]$option = '', [string]$page = '', [string]$vue = '') {
    $o = @{ t = [string][DateTime]::UtcNow.Ticks; geste = $geste; appareil = $appareil; option = $option }
    if ($page) { $o.page = $page; $o.vue = $vue }
    if ($null -ne $valeur) { $o.valeur = [double]$valeur }
    $script:PlanDernier = $o.t; $nom = Join-Path $script:PlanDossier ('geste-{0}.json' -f $o.t)
    try {
        [IO.File]::WriteAllText("$nom.tmp", ($o | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move("$nom.tmp", $nom)
    } catch { }
}
function PlanTic() {
    if ($null -ne $script:PlanVoulu -and -not $script:PlanVoulu.envoye -and ((Get-Date) - $script:PlanVoulu.a).TotalMilliseconds -ge 700) {
        $script:PlanVoulu.envoye = $true; PlanDeposer 'consigne' $script:PlanVoulu.cle $script:PlanVoulu.v
    }
    if ($script:Page -eq 'tableau') { TableauTic; return }
    if ($script:Page -ne 'maison' -or $script:EspaceOnglet -ne 'plan' -or -not $script:GestionVue) { return }
    if (((Get-Date) - $script:PlanLireA).TotalSeconds -ge 20) { $script:PlanLireA = Get-Date; PlanDeposer 'lire' }
    if ($null -ne $script:PlanSaisie -or $null -ne $script:PlanTrajet) { return }
    $avant = $script:PlanEcrit; [void](PlanLu)
    if ($script:PlanEcrit -ne $avant) { $script:PlanAttend = @{}; Rafraichir }
}
function PlanImage($n, [int]$i) {
    # Lue au besoin, gardée tant que la version ne change pas ; au-delà de 90 images, on repart de zéro.
    $cle = '{0}|{1}|{2:00}' -f [string]$n.id, [string]$n.version, $i
    if ($script:PlanCache.ContainsKey($cle)) { return $script:PlanCache[$cle] }
    $image = $null
    try { $image = ImageDe ([IO.File]::ReadAllText((Join-Path $script:PlanDossier ('plan-{0}-{1:00}.txt' -f [string]$n.id, $i)))) } catch { }
    if ($null -eq $image) { return $null }
    if ($script:PlanCache.Count -ge 90) { $script:PlanCache = @{} }
    $script:PlanCache[$cle] = $image
    return $image
}
function PlanTour($n) {
    if (-not [bool](Prop $n 'tour' $false)) { return $null }
    $cle = [string]$n.id + '|' + [string]$n.version
    if (-not $script:PlanTours.ContainsKey($cle)) {
        try { $script:PlanTours[$cle] = [IO.File]::ReadAllText((Join-Path $script:PlanDossier ('plan-{0}-tour.json' -f [string]$n.id))) | ConvertFrom-Json } catch { return $null }
    }
    return $script:PlanTours[$cle]
}
function PlanPlace($piece, [int]$i) {
    # Sur un plan qui tourne, la place de la pièce dépend de l'angle ; sinon, celle du réglage.
    if ($null -eq $script:PlanT) { if ($null -eq (Prop $piece 'x' $null)) { return $null }; return @([double]$piece.x, [double]$piece.y) }
    $places = Prop $script:PlanT ([string]$piece.id) $null
    if ($null -eq $places -or $null -eq $places[$i]) { return $null }
    return @([double]$places[$i][0], [double]$places[$i][1])
}
function PlanNette($n, [int]$i) {
    # La même vue, plus fine, pour l'arrêt. Trois au plus en mémoire : elles sont grandes.
    if (@(@(Prop $n 'nettes' @()) | ForEach-Object { [int]$_ }) -notcontains $i) { return $null }
    $cle = '{0}|{1}|{2}' -f [string]$n.id, [string]$n.version, $i
    if ($script:PlanNettes.ContainsKey($cle)) { return $script:PlanNettes[$cle] }
    $f = Join-Path $script:PlanDossier ('plan-{0}-net-{1}.txt' -f [string]$n.id, $i)
    if (-not [IO.File]::Exists($f)) { return $null }
    $image = $null
    try { $image = ImageDe ([IO.File]::ReadAllText($f)) } catch { }
    if ($null -eq $image) { return $null }
    if ($script:PlanNettes.Count -ge 3) { $script:PlanNettes = @{} }
    $script:PlanNettes[$cle] = $image
    return $image
}
# La scène : un cadre fixe. Le plan y est posé entier, puis agrandi autour de la pièce choisie ; les noms, eux, gardent
# leur taille. PlanVue dit ce qu'on voit : l'agrandissement (z) et le point du plan au milieu du cadre (x, y).
$script:PlanCadre = @(600.0, 500.0); $script:PlanVue = @{ z = 1.0; x = 300.0; y = 250.0 }; $script:PlanLoupe = 1.0
$script:PlanHalos = @(); $script:PlanFeuilleCadre = ''; $script:PlanCamera = ''
$script:PlanTrajet = $null; $script:PlanNettes = @{}; $script:PlanT = $null; $script:PlanN = $null
function PlanPoint($piece, [int]$i) {
    $place = PlanPlace $piece $i
    if ($null -eq $place) { return $null }
    $f = $script:PlanFeuille
    return @([double]($f[0] + $f[2] * $place[0] / 100.0), [double]($f[1] + $f[3] * $place[1] / 100.0))
}
function PlanBut([int]$i) {
    # Ce qu'on doit voir à cet angle : la pièce choisie, de près, ou le plan entier. Jamais au-delà du cadre.
    $l = $script:PlanCadre[0]; $h = $script:PlanCadre[1]; $point = $null
    if ($script:PlanPiece) {
        $piece = @(@($script:PlanN.pieces) | Where-Object { $_ -and [string]$_.id -eq $script:PlanPiece })[0]
        if ($null -ne $piece) { $point = PlanPoint $piece $i }
    }
    $z = $script:PlanLoupe * $(if ($null -ne $point) { 2.1 } else { 1.0 }); $z = [math]::Max(1.0, [math]::Min(4.5, $z))
    if ($null -eq $point) { $point = @([double]($l / 2), [double]($h / 2)) }
    return @{ z = $z; x = [math]::Max($l / 2 / $z, [math]::Min($l - $l / 2 / $z, $point[0])); y = [math]::Max($h / 2 / $z, [math]::Min($h - $h / 2 / $z, $point[1])) }
}
function PlanPoser($vue) {
    $script:PlanVue = $vue; $z = $vue.z; $f = $script:PlanFeuille; $l = $script:PlanCadre[0]; $h = $script:PlanCadre[1]
    $script:PlanSol.RenderTransform = [System.Windows.Media.MatrixTransform]::new($z, 0, 0, $z, $z * $f[0] + $l / 2 - $vue.x * $z - $f[0], $z * $f[1] + $h / 2 - $vue.y * $z - $f[1])
    foreach ($a in $script:PlanHalos) {
        # La lumière d'une pièce : au sol, sous son nom, plus grande de près.
        $point = PlanPoint $a.Tag $script:PlanAngle
        if ($null -eq $point) { $a.Visibility = 'Collapsed'; continue }
        $a.Visibility = 'Visible'; $a.Width = $a.Height = [math]::Min($f[2], $f[3]) * 0.34 * $z
        [System.Windows.Controls.Canvas]::SetLeft($a, ($point[0] - $vue.x) * $z + $l / 2 - $a.Width / 2); [System.Windows.Controls.Canvas]::SetTop($a, ($point[1] - $vue.y) * $z + $h / 2 - $a.Height / 2)
    }
    foreach ($b in $script:PlanPoses) {
        $point = PlanPoint $b.Tag $script:PlanAngle
        if ($null -eq $point) { $b.Visibility = 'Collapsed'; continue }
        $x = ($point[0] - $vue.x) * $z + $l / 2; $y = ($point[1] - $vue.y) * $z + $h / 2
        # De près, une pièce sortie du cadre n'y laisse pas son nom.
        if ($x -lt -2 -or $y -lt -2 -or $x -gt $l + 2 -or $y -gt $h + 2) { $b.Visibility = 'Collapsed'; continue }
        $b.Visibility = 'Visible'; $bl = $b.DesiredSize.Width; $bh = $b.DesiredSize.Height
        [System.Windows.Controls.Canvas]::SetLeft($b, [math]::Max([double]6, [math]::Min([double]($l - $bl - 6), [double]($x - $bl / 2))))
        [System.Windows.Controls.Canvas]::SetTop($b, [math]::Max([double]6, [math]::Min([double]($h - $bh - 6), [double]($y - $bh / 2))))
    }
}
function PlanTourner([int]$i, $vue = $null) {
    $n = $script:PlanN; $i = $(if ($null -ne $script:PlanT) { TourBoucle $i ([int]$n.images) } else { 0 })
    $image = PlanImage $n $i
    if ($null -eq $image) { return }
    $script:PlanAngle = $i; $script:PlanFond.ImageSource = $image
    PlanPoser $(if ($null -ne $vue) { $vue } else { PlanBut $i })
}
function PlanArriver() {
    # Fin du mouvement : la vue voulue, et l'image fine si cet angle en a une.
    $a = $script:PlanAngle; if ($null -ne $script:PlanTrajet) { $a = [int]$script:PlanTrajet.vers; $script:PlanTrajet = $null }
    $script:PlanAnime.Stop(); PlanTourner $a
    $fine = PlanNette $script:PlanN $script:PlanAngle
    if ($null -ne $fine) { $script:PlanFond.ImageSource = $fine }
}
function PlanLancer() {
    # Vers la vue fine la plus proche et la pièce choisie, d'un mouvement.
    $n = $script:PlanN; $pas = 0
    if ($null -ne $script:PlanT) {
        $total = [int]$n.images; $mieux = $total
        foreach ($k in @(@(Prop $n 'nettes' @()) | Where-Object { $null -ne $_ })) {
            $d = TourBoucle ([int]$k - $script:PlanAngle) $total; if ($d -gt $total / 2) { $d -= $total }
            if ([math]::Abs($d) -lt $mieux) { $mieux = [math]::Abs($d); $pas = $d }
        }
    }
    $but = PlanBut ($script:PlanAngle + $pas); $v = $script:PlanVue
    if ($pas -eq 0 -and [math]::Abs($but.z - $v.z) -lt 0.01 -and [math]::Abs($but.x - $v.x) + [math]::Abs($but.y - $v.y) -lt 1) { $script:PlanTrajet = $null; PlanArriver; return }
    $script:PlanTrajet = @{ a = (Get-Date); duree = 380.0; angle = $script:PlanAngle; vers = $script:PlanAngle + $pas; vue = $v }
    $script:PlanAnime.Start()
}
$script:PlanAnime = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Render)
$script:PlanAnime.Interval = [TimeSpan]::FromMilliseconds(16)
$script:PlanAnime.Add_Tick({
    try {
        $t = $script:PlanTrajet
        if ($null -eq $t) { $script:PlanAnime.Stop(); return }
        $e = ((Get-Date) - $t.a).TotalMilliseconds / $t.duree
        if ($e -ge 1 -or -not $script:W.IsVisible) { PlanArriver; return }
        $e = 1 - [math]::Pow(1 - $e, 3); $i = [int][math]::Round($t.angle + ($t.vers - $t.angle) * $e); $but = PlanBut ([int]$t.vers)
        PlanTourner $i @{ z = $t.vue.z + ($but.z - $t.vue.z) * $e; x = $t.vue.x + ($but.x - $t.vue.x) * $e; y = $t.vue.y + ($but.y - $t.vue.y) * $e }
    } catch { $script:PlanTrajet = $null; $script:PlanAnime.Stop() }
})
function PlanNomPiece($piece) {
    $t = [string]$piece.nom
    if ($null -ne (Prop $piece 'temperature' $null)) { $t += '  ' + ([double]$piece.temperature).ToString('0.#', [Globalization.CultureInfo]::CurrentCulture) + '°' }
    # Un point et un nombre : ce qui est allumé dans cette pièce.
    $n = @(PlanAllumes $piece).Count
    if ($n) { $t += '  ' + [char]0x25CF + ' ' + $n } elseif ([int](Prop $piece 'allumees' 0) + [int](Prop $piece 'ecrans' 0) -gt 0) { $t += '  ' + [char]0x25CF }
    return $t
}
function PlanAllumes($piece) {
    # Ce qui est en marche : ni un volet ou une fenêtre (ouverts, pas allumés), ni un radiateur.
    return @(@(Prop $piece 'appareils' @()) | Where-Object { $_ -and [bool]$_.la -and [bool]$_.allume -and 'volet', 'contact', 'chauffage' -notcontains [string]$_.genre })
}
function PlanLueur($piece) {
    # Chaude pour une lampe, bleue pour un écran.
    $lampes = [int](Prop $piece 'allumees' 0); $ecrans = [int](Prop $piece 'ecrans' 0)
    if ($lampes + $ecrans -le 0) { return $null }
    $c = $(if ($lampes) { @(255, 190, 92) } else { @(96, 160, 255) })
    $p = New-Object System.Windows.Media.RadialGradientBrush
    foreach ($x in @(@(185, 0.0), @(90, 0.45), @(0, 1.0))) { $p.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb($x[0], $c[0], $c[1], $c[2]), $x[1])) }
    $e = New-Object System.Windows.Shapes.Ellipse; $e.Fill = $p; $e.IsHitTestVisible = $false; $e.Tag = $piece
    return $e
}
function PlanBoutonPiece($piece) {
    $b = Bouton (PlanNomPiece $piece) $(if ($script:PlanPiece -eq [string]$piece.id) { 'Primaire' } else { 'Secondaire' }) { param($s, $e) $script:PlanPiece = [string]$s.Tag.id; $script:PlanDit = [string](Prop (Prop $script:Plan 'retour' $null) 't' ''); Rafraichir } $piece
    return $b
}
function PlanFondDe($image) {
    # La couleur du coin de l'image, pour que le cadre la prolonge sans bord visible.
    try {
        $c = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap($image, [System.Windows.Media.PixelFormats]::Bgr32, $null, 0)
        $o = New-Object byte[] 4; $c.CopyPixels([System.Windows.Int32Rect]::new(2, 2, 1, 1), $o, 4, 0)
        return [System.Windows.Media.SolidColorBrush][System.Windows.Media.Color]::FromRgb($o[2], $o[1], $o[0])
    } catch { return [System.Windows.Media.Brushes]::Transparent }
}
function PlanDessin($n) {
    # L'image du niveau, ses pièces posées dessus ; $null si elle n'est pas (encore) là.
    if (-not [bool](Prop $n 'prete' $false)) { return $null }
    $autre = ($null -eq $script:PlanN -or [string]$script:PlanN.id -ne [string]$n.id)
    $retaille = ($script:PlanFeuilleCadre -ne "$($script:PlanCadre)"); $script:PlanFeuilleCadre = "$($script:PlanCadre)"
    $script:PlanN = $n; $script:PlanT = PlanTour $n
    if ([bool](Prop $n 'tour' $false) -and $null -eq $script:PlanT) { return $null }
    if ($script:PlanAngle -ge [int]$n.images) { $script:PlanAngle = 0 }
    $image = PlanImage $n $script:PlanAngle
    if ($null -eq $image) { return $null }
    $l = $script:PlanCadre[0]; $h = $script:PlanCadre[1]
    $k = [math]::Min($l / $image.PixelWidth, $h / $image.PixelHeight); $il = $image.PixelWidth * $k; $ih = $image.PixelHeight * $k
    $script:PlanFeuille = @([double](($l - $il) / 2), [double](($h - $ih) / 2), [double]$il, [double]$ih)
    $toile = New-Object System.Windows.Controls.Canvas; $toile.Width = $l; $toile.Height = $h; $toile.Background = (PlanFondDe $image)
    $toile.Clip = [System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new(0, 0, $l, $h), 14, 14)
    $fond = New-Object System.Windows.Media.ImageBrush; $fond.ImageSource = $image; $fond.Stretch = 'Fill'; $script:PlanFond = $fond
    $sol = New-Object System.Windows.Controls.Border; $sol.Width = $il; $sol.Height = $ih; $sol.Background = $fond; $script:PlanSol = $sol
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($sol, 'HighQuality')
    [System.Windows.Controls.Canvas]::SetLeft($sol, $script:PlanFeuille[0]); [System.Windows.Controls.Canvas]::SetTop($sol, $script:PlanFeuille[1]); $toile.Children.Add($sol) | Out-Null
    $script:PlanPoses = @(); $script:PlanHalos = @()
    foreach ($piece in @(@($n.pieces) | Where-Object { $_ })) {
        $lueur = PlanLueur $piece
        if ($null -ne $lueur) { $toile.Children.Add($lueur) | Out-Null; $script:PlanHalos += $lueur }
    }
    foreach ($piece in @(@($n.pieces) | Where-Object { $_ })) {
        $b = PlanBoutonPiece $piece; $b.Margin = [System.Windows.Thickness]::new(0); $b.FontSize = 12; $b.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4)
        $b.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
        $toile.Children.Add($b) | Out-Null; $script:PlanPoses += $b
    }
    if ($script:PlanPiece) {
        $b = Bouton (([string][char]0x2190) + ' ' + (T 'plan.entier')) 'Secondaire' { $script:PlanPiece = ''; $script:PlanLoupe = 1.0; Rafraichir }
        $b.Margin = [System.Windows.Thickness]::new(0); [System.Windows.Controls.Canvas]::SetLeft($b, 10); [System.Windows.Controls.Canvas]::SetTop($b, 10); [System.Windows.Controls.Panel]::SetZIndex($b, 5); $toile.Children.Add($b) | Out-Null
    }
    # Un autre niveau arrive entier ; le même continue d'où il était, vers la pièce choisie.
    if ($autre) { $script:PlanTrajet = $null; $script:PlanLoupe = 1.0; PlanArriver }
    elseif ($retaille) { $script:PlanTrajet = $null; PlanArriver }
    else { PlanTourner $script:PlanAngle $script:PlanVue; if ($null -eq $script:PlanTrajet) { PlanLancer } }
    # La molette rapproche ou éloigne ; un clic à côté des pièces revient au plan entier.
    $toile.Add_MouseWheel({ param($s, $e) $e.Handled = $true
        $script:PlanLoupe = [math]::Max(0.48, [math]::Min(4.5, $script:PlanLoupe * $(if ($e.Delta -gt 0) { 1.2 } else { 1 / 1.2 })))
        if (-not $script:PlanPiece) { $script:PlanLoupe = [math]::Max(1.0, $script:PlanLoupe) }
        $script:PlanTrajet = $null; PlanArriver })
    $toile.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $script:PlanTrajet = $null; $script:PlanAnime.Stop(); $script:PlanSaisie = @($e.GetPosition($s).X, $script:PlanAngle, $false); [void]$s.CaptureMouse() })
    $toile.Add_MouseMove({ param($s, $e)
        if ($null -eq $script:PlanSaisie) { return }
        $dx = $e.GetPosition($s).X - $script:PlanSaisie[0]
        if ([math]::Abs($dx) -gt 4) { $script:PlanSaisie[2] = $true }
        if ($null -eq $script:PlanT -or -not $script:PlanSaisie[2]) { return }
        # La largeur du plan vaut un demi-tour.
        $i = TourBoucle ([int][math]::Round($script:PlanSaisie[1] - $dx * [int]$script:PlanN.images / (2.0 * $s.Width))) ([int]$script:PlanN.images)
        if ($i -ne $script:PlanAngle) { PlanTourner $i }
    })
    $toile.Add_MouseLeftButtonUp({ param($s, $e)
        $tourne = ($null -ne $script:PlanSaisie -and $script:PlanSaisie[2]); $script:PlanSaisie = $null; $s.ReleaseMouseCapture()
        if (-not $tourne -and $script:PlanPiece) { $script:PlanPiece = ''; $script:PlanLoupe = 1.0; Rafraichir } else { PlanLancer }
    })
    $toile.Add_LostMouseCapture({ if ($null -ne $script:PlanSaisie) { $script:PlanSaisie = $null; PlanLancer } })
    if ($null -ne $script:PlanT) {
        $aide = Txt (T 'verrou_ecran.tourner') 11 'Texte2'; $aide.IsHitTestVisible = $false
        [System.Windows.Controls.Canvas]::SetRight($aide, 12); [System.Windows.Controls.Canvas]::SetBottom($aide, 8); $toile.Children.Add($aide) | Out-Null
        $toile.Cursor = [System.Windows.Input.Cursors]::SizeWE
    }
    $vb = New-Object System.Windows.Controls.Viewbox; $vb.Stretch = 'Uniform'; $vb.MaxHeight = $h; $vb.HorizontalAlignment = 'Center'; $vb.VerticalAlignment = 'Top'; $vb.Child = $toile
    return $vb
}
function PlanPage() {
    $plan = PlanLu
    $niveaux = @(@(Prop $plan 'niveaux' @()) | Where-Object { $_ })
    if (-not $niveaux.Count) { $Contenu.Children.Add((Txt (T 'plan.attente') 13 'Texte2')) | Out-Null; return }
    $n = @($niveaux | Where-Object { [string]$_.id -eq $script:PlanNiveau })[0]
    if ($null -eq $n) { $n = $niveaux[0]; $script:PlanNiveau = [string]$n.id }
    $retour = Prop $plan 'retour' $null; $pris = $script:SousOngletsH + 6
    if ($null -ne $retour -and [string]$retour.texte -and [string]$retour.t -ne $script:PlanDit) { $pris += 30; $Contenu.Children.Add((Txt ([string]$retour.texte) 13 $(if ([bool]$retour.ok) { 'Vert' } else { 'Rouge' }) $false '4,0,0,10')) | Out-Null }
    $pieces = @(@($n.pieces) | Where-Object { $_ }); $cameras = @(@(Prop $n 'cameras' @()) | Where-Object { $_ })
    # Toute la place : le plan grandit avec la fenêtre, le panneau de droite garde une largeur qui se lit.
    $Contenu.MaxWidth = [double]::PositiveInfinity
    $place = Place; $l = $place[0]; $h = $place[1] - $pris
    if (@($cameras | Where-Object { [string]$_.cle -eq $script:PlanCamera }).Count) { PlanCameraGrande $cameras $l $h; return }
    $script:PlanCamera = ''
    $choisie = @($pieces | Where-Object { [string]$_.id -eq $script:PlanPiece })[0]
    if (-not $pieces.Count -and -not $cameras.Count) { $Contenu.Children.Add((Txt (T 'plan.vide') 13 'Texte2')) | Out-Null; $h -= 26 }
    $yeux = ($cameras.Count -gt 0 -and $null -eq $choisie)
    # Des caméras : elles prennent plus de la moitié de la place, et toute la place sans plan ni pièce à côté.
    $seules = ($yeux -and -not $pieces.Count -and -not [bool](Prop $n 'prete' $false))
    $cote = $(if ($seules) { $l } elseif ($yeux) { [math]::Max(300, $l * 0.54) } else { [math]::Max(300, [math]::Min(430, $l * 0.28)) })
    $g = New-Object System.Windows.Controls.Grid
    foreach ($w in @([System.Windows.GridLength]::new(1, 'Star'), [System.Windows.GridLength]::new($cote))) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    $gauche = New-Object System.Windows.Controls.StackPanel; $gauche.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0); $gl = [math]::Max(0, $l - $cote - 14)
    # Sans image, ou pour une pièce qui n'y est pas placée : un bouton par pièce, sous le plan.
    $prete = ([bool](Prop $n 'prete' $false)); $tour = $(if ($prete) { PlanTour $n })
    $reste = @($pieces | Where-Object { -not $prete -or ($null -eq $tour -and $null -eq (Prop $_ 'x' $null)) -or ($null -ne $tour -and $null -eq (Prop $tour ([string]$_.id) $null)) })
    $sous = New-Object System.Windows.Controls.WrapPanel; $sous.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0); $sousH = 0
    if ($reste.Count) {
        foreach ($piece in $reste) { $b = PlanBoutonPiece $piece; $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $sous.Children.Add($b) | Out-Null }
        $sous.Measure([System.Windows.Size]::new($gl, [double]::PositiveInfinity)); $sousH = $sous.DesiredSize.Height
    }
    $script:PlanCadre = @([double][math]::Round($gl), [double][math]::Round([math]::Max(240, $h - $sousH)))
    $dessin = $(if (-not $seules) { PlanDessin $n })
    if ($null -ne $dessin) { $gauche.Children.Add($dessin) | Out-Null }
    if ($sousH) { $gauche.Children.Add($sous) | Out-Null }
    $g.Children.Add($gauche) | Out-Null
    $c = Carte 'Haute'; $c.VerticalAlignment = 'Top'; $c.Margin = [System.Windows.Thickness]::new(0); [System.Windows.Controls.Grid]::SetColumn($c, 1)
    if ($null -ne $choisie) { PlanAppareils $c.Child $choisie ($h - 34) } else { PlanResume $c.Child $n $pieces $cameras ($cote - 36) ($h - 34) }
    $g.Children.Add($c) | Out-Null
    $Contenu.Children.Add($g) | Out-Null
    if (-not $yeux) { DirectTaire }
}
function PlanResume($sp, $n, $pieces, $cameras, [double]$l, [double]$h) {
    # Aucune pièce choisie : les caméras du niveau en direct, ce qui est allumé, et les pages de Home Assistant.
    $sp.Children.Add((Txt $(if ([string]$n.nom) { [string]$n.nom } else { NomLieu }) 17 'Texte' $true '0,0,0,6')) | Out-Null
    $reste = $h - 32
    $pages = @(@(Prop $script:Plan 'pages' @()) | Where-Object { $_ })
    if ($pages.Count) { $reste -= 52 }
    if ($cameras.Count) {
        # Le nombre de colonnes qui donne les plus grandes images, toutes entières ; un peu de place reste pour les pièces.
        $iw = 0; $rangs = 1
        for ($col = 1; $col -le $cameras.Count; $col++) {
            $r = [math]::Ceiling($cameras.Count / $col); $w = [math]::Min($l / $col - 8, (($reste - $(if ($pieces.Count) { 90 } else { 10 })) / $r - 34) * 16 / 9)
            if ($w -gt $iw) { $iw = $w; $rangs = $r }
        }
        $iw = [math]::Floor([math]::Max(110, $iw))
        $grille = New-Object System.Windows.Controls.WrapPanel; $grille.Margin = [System.Windows.Thickness]::new(-4, 0, -4, 4)
        DirectVouloir @($cameras | Where-Object { [bool]$_.la } | ForEach-Object { [string]$_.cle })
        foreach ($x in $cameras) { $grille.Children.Add((DirectVignette $x $iw)) | Out-Null }
        $sp.Children.Add($grille) | Out-Null; $reste -= $rangs * ($iw * 9 / 16 + 34)
        DirectEtat $sp
    }
    $pile = New-Object System.Windows.Controls.StackPanel; $k = 0
    foreach ($piece in $pieces) {
        foreach ($a in @(PlanAllumes $piece)) {
            if ($k++) { $s = Separateur; $s.Margin = [System.Windows.Thickness]::new(0, 5, 0, 5); $pile.Children.Add($s) | Out-Null }
            $pile.Children.Add((PlanLigne $a ([string]$piece.nom))) | Out-Null
        }
    }
    if ($pieces.Count) {
        $sp.Children.Add((Txt $(if ($k) { T 'plan.allumes' @{ n = $k } } else { T 'plan.tout_eteint' }) 13 $(if ($k) { 'Or' } else { 'Texte2' }) $true '0,4,0,8')) | Out-Null
        if ($k) {
            $sv = New-Object System.Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.MaxHeight = [math]::Max(90, $reste - 60); $sv.Content = $pile
            $sp.Children.Add($sv) | Out-Null
        }
        $sp.Children.Add((Txt (T 'plan.choisir') 12 'Texte2' $false '0,8,0,0')) | Out-Null
    }
    if ($pages.Count) {
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
        foreach ($x in $pages) {
            $b = Bouton ([string]$x.nom + '  ' + [char]0x2192) 'Secondaire' { param($s, $e) PageOuvrir ([string]$s.Tag); $script:Page = 'tableau'; Rafraichir } ([string]$x.id)
            $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 6); $r.Children.Add($b) | Out-Null
        }
        $sp.Children.Add($r) | Out-Null
    }
}
function PlanConsigne($a, [bool]$serre = $false) {
    # Le réglage d'un chauffage : − 20° +. Sans droit de commander, la température voulue seulement.
    $v = Prop $a 'consigne' $null
    if ($null -ne $script:PlanVoulu -and $script:PlanVoulu.cle -eq [string]$a.cle) {
        if ($script:PlanVoulu.envoye -and ($v -eq $script:PlanVoulu.v -or ((Get-Date) - $script:PlanVoulu.a).TotalSeconds -gt 20)) { $script:PlanVoulu = $null } else { $v = $script:PlanVoulu.v }
    }
    if (-not [bool]$a.la -or $null -eq $v) { return (Txt $(if ([bool]$a.la) { T 'espace.eteint' } else { T 'plan.injoignable' }) 12 'Texte2') }
    if (-not @(@($a.gestes) | Where-Object { $_ }).Count) { return (Txt (EspaceDegres $v) 16 'Or' $true) }
    $r = Rangee; if (-not $serre) { $r.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0) }
    foreach ($d in @(@([string][char]0x2212, -0.5), @('+', 0.5))) {
        $b = Bouton $d[0] 'Secondaire' { param($s, $e) $x = $s.Tag
            $n = [double]$x.v + [double]$x.pas
            if ($null -ne (Prop $x.a 'min' $null)) { $n = [math]::Max([double]$x.a.min, $n) }
            if ($null -ne (Prop $x.a 'max' $null)) { $n = [math]::Min([double]$x.a.max, $n) }
            # Un seul réglage à la fois en attente : celui d'une autre pièce part tout de suite.
            if ($null -ne $script:PlanVoulu -and -not $script:PlanVoulu.envoye -and $script:PlanVoulu.cle -ne [string]$x.a.cle) { PlanDeposer 'consigne' $script:PlanVoulu.cle $script:PlanVoulu.v }
            $script:PlanVoulu = @{ cle = [string]$x.a.cle; v = $n; a = (Get-Date); envoye = $false }; Rafraichir
        } @{ a = $a; v = $v; pas = $d[1] }
        $b.Width = $(if ($serre) { 38 } else { 46 }); $b.FontSize = 17; $b.Padding = [System.Windows.Thickness]::new(0, 4, 0, 4)
        if ($d[1] -gt 0) {
            $t = Txt (EspaceDegres $v) $(if ($serre) { 16 } else { 18 }) 'Or' $true; $t.Width = $(if ($serre) { 58 } else { 84 }); $t.TextAlignment = 'Center'; $t.VerticalAlignment = 'Center'
            $t.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0); $r.Children.Add($t) | Out-Null
            if ($serre) { $b.Margin = [System.Windows.Thickness]::new(0) }
        }
        $r.Children.Add($b) | Out-Null
    }
    return $r
}
function PlanEtat($a) {
    if (-not [bool]$a.la) { return (T 'plan.injoignable') }
    if ('volet', 'contact' -contains [string]$a.genre) { return $(if ([bool]$a.allume) { T 'plan.ouvert' } else { T 'plan.ferme' }) }
    return $(if ([bool]$a.allume) { T 'espace.allume' } else { T 'espace.eteint' })
}
function PlanGeste($a, [string]$g) {
    $b = Bouton $(if ('ouvrir', 'fermer' -contains $g) { T ('plan.g_' + $g) } else { T ('espace.g_' + $g) }) 'Secondaire' { param($s, $e) $s.IsEnabled = $false; $script:PlanAttend[[string]$s.Tag[1] + [string]$s.Tag[0]] = Get-Date; PlanDeposer ([string]$s.Tag[0]) ([string]$s.Tag[1]) } @($g, [string]$a.cle)
    $b.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5); $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6)
    $b.IsEnabled = -not $script:PlanAttend.ContainsKey([string]$a.cle + $g)
    return $b
}
function PlanLigne($a, [string]$piece = '') {
    # Une pastille pleine ou vide, le nom, l'état en toutes lettres ; à droite, le geste qui change cet état.
    $marche = ([bool]$a.la -and [bool]$a.allume); $gestes = @(@($a.gestes) | Where-Object { $_ })
    $g = New-Object System.Windows.Controls.Grid
    foreach ($w in @([System.Windows.GridLength]::new(22), [System.Windows.GridLength]::new(1, 'Star'))) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    $o = New-Object System.Windows.Shapes.Ellipse; $o.Width = 11; $o.Height = 11; $o.HorizontalAlignment = 'Left'; $o.VerticalAlignment = 'Center'; $o.StrokeThickness = 1.5
    $o.Stroke = (Pinceau $(if (-not [bool]$a.la) { 'Rouge' } elseif ($marche) { 'Or' } else { 'Texte3' })); $o.Fill = $(if ($marche) { Pinceau 'Or' } else { [System.Windows.Media.Brushes]::Transparent })
    $t = New-Object System.Windows.Controls.StackPanel; $t.VerticalAlignment = 'Center'; [System.Windows.Controls.Grid]::SetColumn($t, 1)
    $t.Children.Add((Txt ([string]$a.nom) 14 $(if ($marche) { 'Texte' } else { 'Texte2' }) $true)) | Out-Null
    $t.Children.Add((Txt ((@($piece, (PlanEtat $a)) | Where-Object { $_ }) -join ' · ') 12 $(if ($marche) { 'Or' } else { 'Texte2' }))) | Out-Null
    $g.Children.Add($o) | Out-Null; $g.Children.Add($t) | Out-Null
    # Allumé : seul « Éteindre » sert, et l'inverse.
    $utile = $(if ($gestes -contains 'eteindre' -and $marche) { 'eteindre' } elseif ($gestes -contains 'allumer' -and -not $marche) { 'allumer' } elseif ($gestes -contains 'fermer' -and $marche) { 'fermer' } elseif ($gestes -contains 'ouvrir' -and -not $marche) { 'ouvrir' } else { '' })
    if (-not $utile) { return $g }
    $b = PlanGeste $a $utile; return (Deux $g $b)
}
function PlanAppareils($sp, $piece, [double]$h = 500) {
    $sp.Children.Add((Txt ([string]$piece.nom) 17 'Texte' $true)) | Out-Null
    $liste = @(@(Prop $piece 'appareils' @()) | Where-Object { $_ })
    $sur = @($liste | Where-Object { 'volet', 'contact', 'chauffage' -notcontains [string]$_.genre })
    $dit = @($(if ($null -ne (Prop $piece 'temperature' $null)) { T 'espace.mesure' @{ n = (EspaceDegres $piece.temperature) } }),
        $(if ($sur.Count) { $n = @(PlanAllumes $piece).Count; if ($n) { T 'plan.allumes' @{ n = $n } } else { T 'plan.tout_eteint' } })) | Where-Object { $_ }
    if (@($dit).Count) { $sp.Children.Add((Txt ($dit -join ' · ') 12 'Texte2' $false '0,2,0,0')) | Out-Null }
    if (-not $liste.Count) { $sp.Children.Add((Txt (T 'plan.sans_appareil') 12 'Texte2' $false '0,10,0,0')) | Out-Null; return }
    $pile = New-Object System.Windows.Controls.StackPanel
    # Ce qui est en marche d'abord.
    foreach ($a in @($liste | Sort-Object @{ e = { -not ([bool]$_.la -and [bool]$_.allume) } }, @{ e = { [string]$_.genre } }, @{ e = { [string]$_.nom } })) {
        $pile.Children.Add((Separateur)) | Out-Null
        if ([string]$a.genre -eq 'chauffage') {
            $pile.Children.Add((Txt ([string]$a.nom) 14 'Texte' $true)) | Out-Null
            if ([bool]$a.la -and [bool]$a.allume) { $pile.Children.Add((Txt (T 'plan.chauffe') 12 'Or')) | Out-Null }
            $pile.Children.Add((PlanConsigne $a)) | Out-Null
            continue
        }
        $pile.Children.Add((PlanLigne $a)) | Out-Null
        $autres = @(@($a.gestes) | Where-Object { $_ -and 'allumer', 'eteindre' -notcontains $_ })
        # Un volet arrêté à mi-course se dit ouvert : il doit pouvoir s'ouvrir encore.
        if ([string]$a.genre -eq 'volet') { $autres = @($autres | Where-Object { $_ -eq 'ouvrir' -and [bool]$a.allume }) }
        if (-not $autres.Count) { continue }
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(22, 6, 0, 0)
        foreach ($g in $autres) { $r.Children.Add((PlanGeste $a $g)) | Out-Null }
        $pile.Children.Add($r) | Out-Null
    }
    $sv = New-Object System.Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.MaxHeight = [math]::Max(160, $h - 50); $sv.Content = $pile
    $sp.Children.Add($sv) | Out-Null
}

# ---- Les caméras en direct (1.131.0) ------------------------------------------------------------------------
# L'agent obtient de Home Assistant un jeton pour ces caméras (direct.json) ; la fenêtre reçoit les images elle-même et
# n'en garde que la dernière. Quitter le niveau, fermer la fenêtre ou la gestion coupe tout.
$script:Direct = $null; $script:DirectVues = @{}; $script:DirectSuspendu = ''
function DirectType() {
    if ('VisionDirect' -as [type]) { return }
    Add-Type -Language CSharp -TypeDefinition @"
using System; using System.Collections.Generic; using System.IO; using System.Net; using System.Text; using System.Threading;
public class VisionDirect {
    readonly Dictionary<string, byte[]> neuves = new Dictionary<string, byte[]>();
    HttpWebRequest demande; volatile bool fini;
    public volatile int Etat; // 0 : attend, 1 : reçoit, 2 : terminé, 3 : refusé ou coupé
    public VisionDirect(string adresse, string jeton, bool sansControle) {
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        demande = (HttpWebRequest)WebRequest.Create(adresse);
        demande.Headers["X-Vision-Direct"] = jeton; demande.AllowAutoRedirect = false; demande.KeepAlive = false; demande.Timeout = 15000; demande.ReadWriteTimeout = 30000;
        if (sansControle) demande.ServerCertificateValidationCallback = delegate { return true; };
        var f = new Thread(Lire); f.IsBackground = true; f.Start();
    }
    void Lire() {
        try {
            using (var r = (HttpWebResponse)demande.GetResponse()) using (var s = new BufferedStream(r.GetResponseStream(), 65536)) {
                if (r.StatusCode != HttpStatusCode.OK) { Etat = 3; return; }
                while (!fini) {
                    var ligne = new StringBuilder(); int c;
                    while ((c = s.ReadByte()) >= 0 && c != 10) { ligne.Append((char)c); if (ligne.Length > 60) throw new InvalidDataException(); }
                    if (c < 0) { Etat = 2; return; }
                    var p = ligne.ToString().Split(' '); int n = int.Parse(p[1]);
                    if (n < 0 || n > 4000000) throw new InvalidDataException();
                    var o = new byte[n]; int lu = 0;
                    while (lu < n) { int k = s.Read(o, lu, n - lu); if (k <= 0) throw new EndOfStreamException(); lu += k; }
                    lock (neuves) { neuves[p[0]] = o; }
                    Etat = 1;
                }
            }
        } catch { if (!fini) Etat = 3; }
    }
    // La dernière image pas encore montrée ; null : rien de neuf ; vide : la caméra ne répond pas.
    public byte[] Prendre(string cle) { lock (neuves) { byte[] o; if (!neuves.TryGetValue(cle, out o)) return null; neuves.Remove(cle); return o; } }
    public void Arreter() { fini = true; try { demande.Abort(); } catch { } }
}
"@
}
function DirectTaire() {
    if ($null -eq $script:Direct) { return }
    if ($null -ne $script:Direct.flux) { $script:Direct.flux.Arreter() }
    $script:Direct = $null; $script:DirectVues = @{}; $script:DirectTic.Stop()
}
function DirectVouloir([string[]]$cles) {
    # Les mêmes caméras : le direct en cours continue, seules ses images se reposent sur la page refaite.
    $script:DirectVues = @{}; $voulu = (@($cles) -join ',')
    if (-not $voulu) { DirectTaire; return }
    if ($null -ne $script:Direct -and $script:Direct.cles -eq $voulu) { return }
    DirectTaire
    PlanDeposer 'direct' $voulu
    $script:Direct = @{ cles = $voulu; t = $script:PlanDernier; a = (Get-Date); flux = $null; etat = 'attente'; images = @{}; muettes = @{} }
    $script:DirectTic.Start()
}
function DirectPoser([string]$cle) {
    $v = $script:DirectVues[$cle]
    if ($null -eq $v -or $null -eq $script:Direct) { return }
    $image = $script:Direct.images[$cle]; if ($null -ne $image) { $v.image.Source = $image }
    $v.texte.Visibility = $(if ($null -ne $image -and -not $script:Direct.muettes[$cle]) { 'Collapsed' } else { 'Visible' })
    if ($script:Direct.muettes[$cle]) { $v.texte.Text = (T 'plan.injoignable') }
}
function DirectCadre($x, [double]$l) {
    # Le cadre 16/9 d'une caméra : son image, ou ce qu'on attend.
    $g = New-Object System.Windows.Controls.Grid; $g.Width = $l; $g.Height = $l * 9 / 16; $g.Background = [System.Windows.Media.Brushes]::Black
    $g.Clip = [System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new(0, 0, $l, $l * 9 / 16), 10, 10)
    $i = New-Object System.Windows.Controls.Image; $i.Stretch = 'Uniform'; $g.Children.Add($i) | Out-Null
    $t = Txt $(if ([bool]$x.la) { T 'direct.attente' } else { T 'plan.injoignable' }) 12 'Texte2'; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $t.Foreground = [System.Windows.Media.Brushes]::LightGray; $g.Children.Add($t) | Out-Null
    if ([bool]$x.la) { $script:DirectVues[[string]$x.cle] = @{ image = $i; texte = $t }; DirectPoser ([string]$x.cle) }
    return $g
}
function DirectNom($x) { return ([string]$x.nom + $(if ([bool](Prop $x 'vu' $false)) { '  ' + [char]0x25CF + ' ' + (T 'direct.personne') } else { '' })) }
function DirectVignette($x, [double]$l) {
    $pile = New-Object System.Windows.Controls.StackPanel; $pile.Width = $l; $pile.Margin = [System.Windows.Thickness]::new(4, 0, 4, 6); $pile.Background = [System.Windows.Media.Brushes]::Transparent
    $pile.Children.Add((DirectCadre $x $l)) | Out-Null
    $pile.Children.Add((Txt (DirectNom $x) 12 $(if ([bool](Prop $x 'vu' $false)) { 'Or' } else { 'Texte' }) $true '2,4,0,0')) | Out-Null
    $pile.Tag = [string]$x.cle; $pile.Cursor = [System.Windows.Input.Cursors]::Hand; $pile.ToolTip = (T 'direct.agrandir')
    $pile.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
    $pile.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; $script:PlanCamera = [string]$s.Tag; Rafraichir })
    return $pile
}
function DirectEtat($sp) {
    # Terminé au bout de dix minutes, ou coupé : on le dit, et un bouton le relance.
    if ($null -eq $script:Direct -or 'fin', 'echec' -notcontains $script:Direct.etat) { return }
    $b = Bouton (T 'direct.reprendre') 'Secondaire' { DirectTaire; Rafraichir }
    $sp.Children.Add((Deux (Txt $(if ($script:Direct.etat -eq 'fin') { T 'direct.pause' } else { T 'direct.echec' }) 12 'Texte2') $b)) | Out-Null
}
function PlanCameraGrande($cameras, [double]$l, [double]$h) {
    $x = @($cameras | Where-Object { [string]$_.cle -eq $script:PlanCamera })[0]
    DirectVouloir @($(if ([bool]$x.la) { [string]$x.cle }))
    $r = New-Object System.Windows.Controls.WrapPanel
    $b = Bouton (([string][char]0x2190) + ' ' + (T 'plan.entier')) 'Secondaire' { $script:PlanCamera = ''; Rafraichir }; $b.Margin = [System.Windows.Thickness]::new(0, 0, 16, 8); $r.Children.Add($b) | Out-Null
    foreach ($c in $cameras) {
        $b = Bouton (DirectNom $c) $(if ([string]$c.cle -eq $script:PlanCamera) { 'Primaire' } else { 'Secondaire' }) { param($s, $e) $script:PlanCamera = [string]$s.Tag; Rafraichir } ([string]$c.cle)
        $b.Margin = [System.Windows.Thickness]::new(0, 0, 8, 8); $r.Children.Add($b) | Out-Null
    }
    $Contenu.Children.Add($r) | Out-Null
    $r.Measure([System.Windows.Size]::new($l, [double]::PositiveInfinity))
    DirectEtat $Contenu
    $cadre = DirectCadre $x ([math]::Min($l, ($h - $r.DesiredSize.Height - $(if ($null -ne $script:Direct -and 'fin', 'echec' -contains $script:Direct.etat) { 44 } else { 0 })) * 16 / 9))
    $cadre.HorizontalAlignment = 'Center'; $Contenu.Children.Add($cadre) | Out-Null
}
$script:DirectTic = New-Object System.Windows.Threading.DispatcherTimer
$script:DirectTic.Interval = [TimeSpan]::FromMilliseconds(100)
$script:DirectTic.Add_Tick({
    try {
        $d = $script:Direct
        if ($null -eq $d) { $script:DirectTic.Stop(); return }
        if (-not $script:W.IsVisible -or $script:VerrouAffiche -or $script:Page -ne 'maison' -or $script:EspaceOnglet -ne 'plan' -or -not $script:GestionVue -or -not (GestionOuverte)) { DirectTaire; return }
        if ($d.etat -eq 'attente') {
            $f = Join-Path $script:PlanDossier 'direct.json'; $j = $null
            if ([IO.File]::Exists($f)) { try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { } }
            if ($null -ne $j -and [string](Prop $j 't' '') -eq $d.t) {
                if ([bool](Prop $j 'ok' $false)) { DirectType; $d.flux = New-Object VisionDirect ([string]$j.adresse), ([string]$j.jeton), ([bool](Prop $j 'sans_controle' $false)); $d.etat = 'direct' } else { $d.etat = 'echec'; Rafraichir }
            } elseif (((Get-Date) - $d.a).TotalSeconds -gt 25) { $d.etat = 'echec'; Rafraichir }
            return
        }
        if ($d.etat -ne 'direct') { return }
        foreach ($cle in @($d.cles -split ',')) {
            $o = $d.flux.Prendre($cle)
            if ($null -eq $o) { continue }
            $d.muettes[$cle] = ($o.Length -eq 0)
            if ($o.Length) {
                $bi = New-Object System.Windows.Media.Imaging.BitmapImage
                try { $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object System.IO.MemoryStream(, $o); $bi.EndInit(); $bi.Freeze(); $d.images[$cle] = $bi } catch { $d.muettes[$cle] = $true }
            }
            DirectPoser $cle
        }
        if ($d.flux.Etat -ge 2) { $d.etat = $(if ($d.flux.Etat -eq 2) { 'fin' } else { 'echec' }); Rafraichir }
    } catch { }
})

# ---- Le tableau de bord (1.129.0, pages 1.131.0) : Home Assistant dans la fenêtre --------------------------------------------
# Le mode du lieu, le chauffage de chaque pièce, les enregistrements des caméras : lus et commandés par l'agent
# (tableau.json, vign-*.txt, film-*.mp4 dans le dossier de gestion). Ni navigateur, ni compte ; la vidéo s'efface après.
$script:Tableau = $null; $script:TableauEcrit = [datetime]::MinValue; $script:ModeVoulu = $null; $script:TableauImages = @{}; $script:TableauVign = @{}
$script:FilmCamera = ''; $script:FilmPage = 0; $script:Film = $null
function TableauLu() {
    $f = Join-Path $script:PlanDossier 'tableau.json'
    if (-not [IO.File]::Exists($f)) { $script:Tableau = $null; $script:TableauEcrit = [datetime]::MinValue; return $null }
    $quand = [IO.File]::GetLastWriteTimeUtc($f)
    if ($quand -ne $script:TableauEcrit) { try { $script:Tableau = [IO.File]::ReadAllText($f) | ConvertFrom-Json; $script:TableauEcrit = $quand } catch { } }
    return $script:Tableau
}
function TableauTic() {
    if (-not $script:GestionVue) { return }
    $page = ($script:TableauOnglet -like 'page:*')
    if ($null -ne $script:PageVoulu -and -not $script:PageVoulu.envoye -and ((Get-Date) - $script:PageVoulu.a).TotalMilliseconds -ge 900) { PageEnvoyer }
    if ($null -ne $script:PageConfirme -and ((Get-Date) - $script:PageConfirme.a).TotalSeconds -ge 8) { $script:PageConfirme = $null; Rafraichir }
    if (((Get-Date) - $script:PlanLireA).TotalSeconds -ge 20) { if ($page) { PageDemander } else { $script:PlanLireA = Get-Date; PlanDeposer 'lire' '' $null 'tableau' } }
    $avant = $script:TableauEcrit; $avantPage = $script:PageEcrit; [void](TableauLu); if ($page) { [void](PageLue) }
    if ($script:TableauEcrit -ne $avant -or $script:PageEcrit -ne $avantPage) { FilmSuivre; Rafraichir }
    TableauVignettes; FilmTic
}
function PageTableau($blocs) {
    $adresse = [string](Prop (PlanLu) 'tableau' '')
    if (-not @($blocs | Where-Object { $_ -ne 'lien' }).Count) { TableauLien $adresse; return }
    $t = TableauLu; $Contenu.MaxWidth = [double]::PositiveInfinity
    # Les pages de Home Assistant choisies par un administrateur, à côté de l'essentiel.
    $pages = @(@($(if ($blocs -contains 'pages') { $x = Prop $t 'pages' $null; if ($null -eq $x) { $x = Prop $script:Plan 'pages' @() }; $x })) | Where-Object { $_ })
    $defs = @()
    if (@($blocs | Where-Object { 'mode', 'chauffage', 'enregistrements' -contains $_ }).Count) { $defs += , @('essentiel', (T 'page.essentiel')) }
    foreach ($x in $pages) { $defs += , @(('page:' + [string]$x.id), [string]$x.nom) }
    if ($defs.Count -and @($defs | ForEach-Object { $_[0] }) -notcontains $script:TableauOnglet) { $script:TableauOnglet = [string]$defs[0][0] }
    if ($pages.Count) { SousOnglets $defs $script:TableauOnglet 'TableauOnglet' }
    # Autre page qu'à l'instant : l'agent le sait tout de suite.
    $vue = $(if ($script:TableauOnglet -like 'page:*') { $script:TableauOnglet + '|' + [string]$script:Pages[$script:TableauOnglet.Substring(5)] } else { '' })
    if ($vue -ne $script:TableauDemande) { $script:TableauDemande = $vue; PageEnvoyer; if ($vue) { PageDemander } else { $script:PlanLireA = Get-Date; PlanDeposer 'lire' '' $null 'tableau' } }
    if ($script:TableauOnglet -like 'page:*' -and $pages.Count) { if ($null -ne $script:Film) { FilmFermer; return }; PagePage ($script:TableauOnglet.Substring(5)) $adresse; return }
    if ($null -eq $t) { $Contenu.Children.Add((Txt (T 'tableau.attente') 13 'Texte2')) | Out-Null; return }
    $place = Place; $l = $place[0]; $h = $place[1] - $script:SousOngletsH - 6
    $retour = Prop $t 'retour' $null
    if ($null -ne $retour -and [string]$retour.texte -and -not [bool]$retour.ok -and [string]$retour.t -ne $script:PlanDit) { $h -= 30; $Contenu.Children.Add((Txt ([string]$retour.texte) 13 'Rouge' $false '4,0,0,10')) | Out-Null }
    $g = New-Object System.Windows.Controls.Grid
    $films = ($blocs -contains 'enregistrements'); $droite = ($blocs -contains 'mode' -or $blocs -contains 'chauffage' -or $blocs -contains 'lien')
    $cote = $(if ($films) { [math]::Max(320, [math]::Min(420, $l * 0.26)) } else { [math]::Min(520, $l) })
    $largeurs = @($(if ($droite) { [System.Windows.GridLength]::new($cote) }), $(if ($films) { [System.Windows.GridLength]::new(1, 'Star') }))
    foreach ($w in @($largeurs | Where-Object { $null -ne $_ })) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    if ($droite) {
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = [System.Windows.Thickness]::new(0, 0, 14, 0)
        if ($blocs -contains 'mode') { TableauMode $sp (Prop $t 'mode' $null) }
        $lien = $null
        if ($blocs -contains 'lien') {
            $lien = Bouton (T 'tableau.ouvrir') 'Secondaire' { param($s, $e) TableauOuvrir ([string]$s.Tag) } $adresse
            $lien.HorizontalAlignment = 'Left'; $lien.ToolTip = (T 'tableau.aide')
        }
        if ($blocs -contains 'chauffage') {
            $sp.Measure([System.Windows.Size]::new($cote - 14, [double]::PositiveInfinity))
            TableauChauffage $sp @(@(Prop $t 'chauffage' @()) | Where-Object { $_ }) ($h - $sp.DesiredSize.Height - 70 - $(if ($null -ne $lien) { 44 } else { 0 }))
        }
        if ($null -ne $lien) { $sp.Children.Add($lien) | Out-Null }
        $g.Children.Add($sp) | Out-Null
    }
    if ($films) {
        $c = Carte 'Haute'; $c.VerticalAlignment = 'Top'; $c.Margin = [System.Windows.Thickness]::new(0); [System.Windows.Controls.Grid]::SetColumn($c, $g.ColumnDefinitions.Count - 1)
        $fl = $l - 36 - $(if ($droite) { $cote } else { 0 })
        if ($null -ne $script:Film) { FilmPageDans $c.Child ([math]::Min($h - 130, $fl * 9 / 16)) } else { TableauFilms $c.Child (Prop $t 'enregistrements' $null) $fl ($h - 34) }
        $g.Children.Add($c) | Out-Null
    }
    $Contenu.Children.Add($g) | Out-Null
}

# ---- Une page de Home Assistant (1.131.0) : ses titres, ses valeurs, ses réglages, ses courbes ------------------
# Home Assistant a déjà tout résolu (pages_pc.py) : page.json ne dit que quoi écrire et ce qui se règle, par clé.
$script:TableauOnglet = 'essentiel'; $script:Pages = @{}; $script:PageDonnee = $null; $script:PageEcrit = [datetime]::MinValue
$script:TableauDemande = ''; $script:PageVoulu = $null; $script:PageOuverte = ''; $script:PageConfirme = $null
function PageLue() {
    $f = Join-Path $script:PlanDossier 'page.json'
    if (-not [IO.File]::Exists($f)) { return $null }
    $quand = [IO.File]::GetLastWriteTimeUtc($f)
    if ($quand -ne $script:PageEcrit) { try { $script:PageDonnee = [IO.File]::ReadAllText($f) | ConvertFrom-Json; $script:PageEcrit = $quand } catch { } }
    return $script:PageDonnee
}
function PageOuvrir([string]$id, [string]$vue = '') {
    $script:TableauOnglet = 'page:' + $id; if ($vue) { $script:Pages[$id] = $vue }
    $script:PageOuverte = ''; $script:PageConfirme = $null; $Contenu.Parent.ScrollToTop()
}
function PageDemander() {
    if ($script:TableauOnglet -notlike 'page:*') { return }
    $id = $script:TableauOnglet.Substring(5); $script:PlanLireA = Get-Date
    PlanDeposer 'lire' '' $null 'tableau' $id ([string]$script:Pages[$id])
}
function PageEnvoyer() {
    # Le réglage en attente part : on a fini d'appuyer, ou on s'en va.
    $v = $script:PageVoulu
    if ($null -eq $v -or $v.envoye) { return }
    $v.envoye = $true; $v.a = Get-Date; PlanDeposer $v.geste $v.cle $v.n $v.option $v.page $v.vue
}
function PageVouloir($x, [string]$geste, $n, [string]$option = '', [bool]$vite = $true) {
    if ($null -ne $script:PageVoulu -and $script:PageVoulu.cle -ne [string]$x.cle) { PageEnvoyer }
    $script:PageVoulu = @{ cle = [string]$x.cle; geste = $geste; n = $n; option = $option; page = [string]$script:PageDonnee.id; vue = [string]$script:PageDonnee.vue; a = (Get-Date); envoye = $false }
    if ($vite) { PageEnvoyer }
    Rafraichir
}
function PageAttendu($x, $lu, [string]$champ) {
    # Ce qu'on vient de choisir reste affiché jusqu'à ce que Home Assistant le confirme, ou vingt secondes.
    $v = $script:PageVoulu
    if ($null -eq $v -or $v.cle -ne [string]$x.cle) { return $lu }
    $voulu = $(if ($champ -eq 'option') { $v.option } else { $v.n })
    if ($v.envoye -and ("$voulu" -eq "$lu" -or ((Get-Date) - $v.a).TotalSeconds -gt 20)) { $script:PageVoulu = $null; return $lu }
    return $voulu
}
function PagePage([string]$id, [string]$adresse) {
    $d = PageLue; $vue = [string]$script:Pages[$id]
    if ($null -eq $d -or [string](Prop $d 'id' '') -ne $id -or ($vue -and [string](Prop $d 'vue' '') -ne $vue -and -not [bool](Prop $d 'absente' $false))) {
        $Contenu.Children.Add((Txt (T 'tableau.attente') 13 'Texte2' $false '4,8,0,0')) | Out-Null; return
    }
    if ([bool](Prop $d 'absente' $false)) { $Contenu.Children.Add((Txt (T 'page.absente') 13 'Texte2' $false '4,8,0,0')) | Out-Null; return }
    $vues = @(@($d.vues) | Where-Object { $_ })
    if ($vues.Count -gt 1) {
        $r = New-Object System.Windows.Controls.WrapPanel; $r.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
        foreach ($v in $vues) {
            $b = Bouton ([string]$v.nom) 'Secondaire' { param($s, $e) PageOuvrir $s.Tag[0] $s.Tag[1]; Rafraichir } @($id, [string]$v.id)
            if ([string]$v.id -eq [string]$d.vue) { $b.Foreground = (Pinceau 'Or') }
            $b.FontSize = 12; $b.Padding = [System.Windows.Thickness]::new(11, 5, 11, 5); $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $r.Children.Add($b) | Out-Null
        }
        $Contenu.Children.Add($r) | Out-Null
    }
    $retour = Prop $script:Tableau 'retour' $null
    if ($null -ne $retour -and [string]$retour.texte -and -not [bool]$retour.ok -and [string]$retour.t -ne $script:PlanDit) { $Contenu.Children.Add((Txt ([string]$retour.texte) 13 'Rouge' $false '4,0,0,8')) | Out-Null }
    # Autant de colonnes que la fenêtre en tient ; chaque section va dans la plus courte.
    $place = Place; $sections = @(@($d.sections) | Where-Object { $_ })
    $n = [int][math]::Max(1, [math]::Min([math]::Max(1, $sections.Count), [math]::Min(5, [math]::Floor($place[0] / 330)))); $lc = [math]::Min(620, $place[0] / $n)
    $g = New-Object System.Windows.Controls.Grid; $colonnes = @(); $hauteurs = @()
    for ($i = 0; $i -lt $n; $i++) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = [System.Windows.GridLength]::new($lc); $g.ColumnDefinitions.Add($cd)
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0); [System.Windows.Controls.Grid]::SetColumn($sp, $i); $g.Children.Add($sp) | Out-Null; $colonnes += $sp; $hauteurs += 0.0
    }
    foreach ($s in $sections) {
        $c = Carte 'Haute'; if ([string]$s.titre) { $c.Child.Children.Add((Txt ([string]$s.titre) 15 'Texte' $true '0,0,0,6')) | Out-Null }
        foreach ($x in @(@($s.lignes) | Where-Object { $_ })) { $e = PageLigne $x ($lc - 48); if ($null -ne $e) { $c.Child.Children.Add($e) | Out-Null } }
        $k = 0; for ($i = 1; $i -lt $n; $i++) { if ($hauteurs[$i] -lt $hauteurs[$k] - 1) { $k = $i } }
        $c.Measure([System.Windows.Size]::new($lc - 12, [double]::PositiveInfinity)); $hauteurs[$k] += $c.DesiredSize.Height
        $colonnes[$k].Children.Add($c) | Out-Null
    }
    $Contenu.Children.Add($g) | Out-Null
    if (-not $sections.Count) { $Contenu.Children.Add((Txt (T 'page.vide') 13 'Texte2')) | Out-Null }
    if ([int](Prop $d 'autres' 0)) {
        # Ce que la fenêtre ne sait pas dessiner se dit, et s'ouvre dans Home Assistant.
        $r = New-Object System.Windows.Controls.StackPanel; $r.Children.Add((Txt (T 'page.autres' @{ n = [int]$d.autres }) 12 'Texte2')) | Out-Null
        $sv = [regex]::Match($adresse, '^https?://[^/]+').Value
        if ($sv) { $Contenu.Children.Add((Deux $r (Bouton (T 'tableau.ouvrir') 'Secondaire' { param($s, $e) TableauOuvrir ([string]$s.Tag) } "$sv/$id/$([string]$d.vue)"))) | Out-Null } else { $Contenu.Children.Add($r) | Out-Null }
    }
}
function PageNombre([double]$n, $x) {
    $pas = [double](Prop $x 'pas' 1); $dec = 0; while ($dec -lt 3 -and [math]::Abs($pas * [math]::Pow(10, $dec) - [math]::Round($pas * [math]::Pow(10, $dec))) -gt 1e-6) { $dec++ }
    $u = [string](Prop $x 'unite' ''); return ([math]::Round($n, 3).ToString('0.' + ('0' * $dec) + ('#' * (3 - $dec)), [Globalization.CultureInfo]::CurrentCulture) + $(if ($u) { [string][char]0xA0 + $u } else { '' }))
}
function PageNom([string]$t, [string]$couleur = 'Texte') { $n = Txt $t 13 $couleur; $n.VerticalAlignment = 'Center'; return $n }
function PageLigne($x, [double]$l) {
    $genre = [string]$x.genre
    switch ($genre) {
        'note' { return (Txt ([string]$x.texte) 12 'Texte2' $false '0,3,0,5') }
        'titre' { return (Txt ([string]$x.texte) 12 'Or' $true '0,8,0,2') }
        'courbe' { return (PageCourbe $x $l) }
    }
    if (-not [bool](Prop $x 'la' $true) -and $genre -ne 'bouton') { $e = Deux (PageNom ([string]$x.nom)) (Txt (T 'plan.injoignable') 12 'Texte2'); $e.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4); return $e }
    $e = $null
    switch ($genre) {
        { $_ -in 'nombre', 'consigne' } {
            $n = [double](PageAttendu $x ([double]$x.n) 'n'); $r = Rangee
            foreach ($sens in -1, 1) {
                $b = Bouton $(if ($sens -lt 0) { [string][char]0x2212 } else { '+' }) 'Secondaire' { param($s, $e) $a = $s.Tag.x; $pas = [double]$a.pas
                    # Sur la grille des pas, sans jamais sortir de ce que Home Assistant accepte.
                    $v = [math]::Round(($s.Tag.n + $s.Tag.sens * $pas) / $pas) * $pas
                    if ($null -ne (Prop $a 'min' $null)) { $v = [math]::Max([double]$a.min, $v) }; if ($null -ne (Prop $a 'max' $null)) { $v = [math]::Min([double]$a.max, $v) }
                    PageVouloir $a ([string]$a.genre) ([math]::Round($v, 4)) '' $false } @{ x = $x; n = $n; sens = $sens }
                $b.Width = 34; $b.FontSize = 16; $b.Padding = [System.Windows.Thickness]::new(0, 2, 0, 3); $b.Margin = [System.Windows.Thickness]::new(0)
                if ($sens -gt 0) { $t = Txt (PageNombre $n $x) 14 'Or' $true; $t.MinWidth = 64; $t.TextWrapping = 'NoWrap'; $t.TextAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $t.Margin = [System.Windows.Thickness]::new(6, 0, 6, 0); $r.Children.Add($t) | Out-Null }
                $r.Children.Add($b) | Out-Null
            }
            $nom = PageNom ([string]$x.nom)
            if ($null -ne (Prop $x 'mesure' $null)) { $p = New-Object System.Windows.Controls.StackPanel; $p.Children.Add($nom) | Out-Null; $p.Children.Add((Txt (T 'espace.mesure' @{ n = (EspaceDegres $x.mesure) }) 11 'Texte2')) | Out-Null; $nom = $p }
            $e = Deux $nom $r
        }
        'bascule' {
            $b = New-Object System.Windows.Controls.Primitives.ToggleButton; $b.Style = $script:W.Resources['Marche']; $b.Tag = $x
            $b.IsChecked = [bool](PageAttendu $x ([double][int][bool]$x.allume) 'n')
            $b.Add_Click({ param($s, $e) $n = [double][int][bool]$s.IsChecked; if (PageSur $s.Tag) { PageVouloir $s.Tag 'basculer' $n } })
            $e = Deux (PageNom ([string]$x.nom)) $(if (PageConfirmer $x) { PageOui $x 'basculer' ([double][int](-not [bool]$x.allume)) } else { $b })
        }
        'bouton' {
            if (PageConfirmer $x) { $b = PageOui $x 'appuyer' $null } else { $b = Bouton (T 'page.lancer') 'Secondaire' { param($s, $e) if (PageSur $s.Tag) { PageVouloir $s.Tag 'appuyer' $null } } $x }
            $b.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5); $b.IsEnabled = ($null -eq $script:PageVoulu -or $script:PageVoulu.cle -ne [string]$x.cle -or ((Get-Date) - $script:PageVoulu.a).TotalSeconds -gt 5)
            $e = Deux (PageNom ([string]$x.nom)) $b
        }
        'choix' {
            $choisi = [string](PageAttendu $x ([string]$x.choisi) 'option'); $ouvert = ($script:PageOuverte -eq [string]$x.cle)
            $b = Bouton ($choisi + '  ' + [char]$(if ($ouvert) { 0x25B4 } else { 0x25BE })) 'Secondaire' { param($s, $e) $script:PageOuverte = $(if ($script:PageOuverte -eq [string]$s.Tag) { '' } else { [string]$s.Tag }); Rafraichir } ([string]$x.cle)
            $b.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5); $b.Foreground = (Pinceau 'Or'); $ligne = Deux (PageNom ([string]$x.nom)) $b
            if ($ouvert) {
                $e = New-Object System.Windows.Controls.StackPanel; $e.Children.Add($ligne) | Out-Null
                $w = New-Object System.Windows.Controls.WrapPanel; $w.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
                foreach ($o in @(@($x.options) | ForEach-Object { [string]$_ })) {
                    $b = Bouton $o $(if ($o -eq $choisi) { 'Primaire' } else { 'Secondaire' }) { param($s, $e) $script:PageOuverte = ''; PageVouloir $s.Tag[0] 'choisir' $null ([string]$s.Tag[1]) } @($x, $o)
                    $b.FontSize = 12; $b.Padding = [System.Windows.Thickness]::new(10, 5, 10, 5); $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $w.Children.Add($b) | Out-Null
                }
                $e.Children.Add($w) | Out-Null
            } else { $e = $ligne }
        }
        default {
            $v = Txt ([string]$x.valeur) 14 $(if ([bool](Prop $x 'allume' $false)) { 'Or' } else { 'Texte' }) $true
            if (([string]$x.valeur).Length + ([string]$x.nom).Length * 0.9 -gt $l / 8.2) {
                $e = New-Object System.Windows.Controls.StackPanel; if ([string]$x.nom) { $e.Children.Add((Txt ([string]$x.nom) 12 'Texte2')) | Out-Null }; $v.FontSize = 13; $e.Children.Add($v) | Out-Null
            } else { $v.TextWrapping = 'NoWrap'; $e = Deux (PageNom ([string]$x.nom) 'Texte2') $v }
            if ($null -ne (Prop $x 'part' $null)) {
                $p = New-Object System.Windows.Controls.StackPanel; $p.Children.Add($e) | Out-Null
                $f = New-Object System.Windows.Controls.Grid; $f.Height = 6; $f.Margin = [System.Windows.Thickness]::new(0, 5, 0, 0); $lb = $l
                foreach ($m in @(@($lb, 'Ligne'), @([math]::Max(6, $lb * [double]$x.part), 'Or'))) { $b = New-Object System.Windows.Controls.Border; $b.Width = $m[0]; $b.HorizontalAlignment = 'Left'; $b.CornerRadius = [System.Windows.CornerRadius]::new(3); $b.Background = (Pinceau $m[1]); $f.Children.Add($b) | Out-Null }
                $p.Children.Add($f) | Out-Null; $e = $p
            }
        }
    }
    $e.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
    return $e
}
function PageConfirmer($x) { return ($null -ne $script:PageConfirme -and $script:PageConfirme.cle -eq [string]$x.cle -and ((Get-Date) - $script:PageConfirme.a).TotalSeconds -lt 8) }
function PageSur($x) {
    # Une carte qui demande confirmation dans Home Assistant la demande aussi ici.
    if (-not [bool](Prop $x 'confirmer' $false)) { return $true }
    $script:PageConfirme = @{ cle = [string]$x.cle; a = (Get-Date) }; Rafraichir; return $false
}
function PageOui($x, [string]$geste, $n) {
    $b = Bouton (T 'page.confirmer') 'Primaire' { param($s, $e) $script:PageConfirme = $null; PageVouloir $s.Tag.x $s.Tag.geste $s.Tag.n } @{ x = $x; geste = $geste; n = $n }
    $b.Padding = [System.Windows.Thickness]::new(12, 5, 12, 5); return $b
}
$script:PageCouleurs = @('#FF3987E5', '#FFD95926', '#FF199E70', '#FFC98500')
function PageCourbe($x, [double]$l) {
    $pile = New-Object System.Windows.Controls.StackPanel; $pile.Margin = [System.Windows.Thickness]::new(0, 6, 0, 8)
    if ([string]$x.titre) { $pile.Children.Add((Txt ([string]$x.titre) 13 'Texte' $true '0,0,0,2')) | Out-Null }
    $series = @(@(Prop $x 'series' @()) | Where-Object { $_ -and @($_.points).Count })
    if (-not $series.Count) { $pile.Children.Add((Txt (T 'page.sans_courbe') 12 'Texte2')) | Out-Null; return $pile }
    # Une seule échelle par graphique : des unités différentes font des graphiques différents.
    foreach ($u in @($series | ForEach-Object { [string]$_.unite } | Select-Object -Unique)) {
        $siennes = @($series | Where-Object { [string]$_.unite -eq $u }); $barres = ([bool](Prop $x 'barres' $false) -and $siennes.Count -eq 1)
        $t0 = [double]::MaxValue; $t1 = [double]::MinValue; $bas = [double]::MaxValue; $haut = [double]::MinValue
        foreach ($s in $siennes) { foreach ($p in $s.points) { $t0 = [math]::Min($t0, [double]$p[0]); $t1 = [math]::Max($t1, [double]$p[0]); $bas = [math]::Min($bas, [double]$p[1]); $haut = [math]::Max($haut, [double]$p[1]) } }
        if ($barres) { $bas = [math]::Min(0, $bas) }
        if ($haut - $bas -lt 1e-9) { $haut += 1; if (-not $barres) { $bas -= 1 } }
        $t1 = [math]::Max($t0 + 1, $t1); $h = 110.0; $marge = 6.0
        # L'échelle a sa colonne : elle ne couvre ni courbe ni barre.
        $echelle = @((Txt (PageMesure $haut $u) 10 'Texte2'), (Txt (PageMesure $bas $u) 10 'Texte2')); $g = 0.0
        foreach ($m in $echelle) { $m.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); $g = [math]::Max($g, $m.DesiredSize.Width + 8) }
        $utile = $l - $g
        $toile = New-Object System.Windows.Controls.Canvas; $toile.Width = $l; $toile.Height = $h; $toile.Background = [System.Windows.Media.Brushes]::Transparent; $toile.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
        foreach ($k in 0, 0.5, 1) {
            $r = New-Object System.Windows.Shapes.Line; $r.X1 = $g; $r.X2 = $l; $r.Y1 = $r.Y2 = $marge + ($h - 2 * $marge) * $k; $r.Stroke = (Pinceau 'Ligne'); $r.StrokeThickness = 1; $toile.Children.Add($r) | Out-Null
        }
        $i = 0; $legende = New-Object System.Windows.Controls.WrapPanel
        foreach ($s in $siennes) {
            $c = [System.Windows.Media.SolidColorBrush][System.Windows.Media.ColorConverter]::ConvertFromString($script:PageCouleurs[$i % 4]); $i++
            if ($barres) {
                $pas = $utile / [math]::Max(1, @($s.points).Count); $j = 0
                foreach ($p in $s.points) {
                    $b = New-Object System.Windows.Shapes.Rectangle; $b.Width = [math]::Max(1, $pas - 2); $b.Height = [math]::Max(1, ($h - 2 * $marge) * ([double]$p[1] - $bas) / ($haut - $bas)); $b.Fill = $c; $b.RadiusX = $b.RadiusY = 2
                    [System.Windows.Controls.Canvas]::SetLeft($b, $g + $j * $pas + 1); [System.Windows.Controls.Canvas]::SetTop($b, $h - $marge - $b.Height); $toile.Children.Add($b) | Out-Null; $j++
                }
            } else {
                $ligne = New-Object System.Windows.Shapes.Polyline; $ligne.Stroke = $c; $ligne.StrokeThickness = 2; $ligne.StrokeLineJoin = 'Round'
                foreach ($p in $s.points) { $ligne.Points.Add([System.Windows.Point]::new($g + $utile * ([double]$p[0] - $t0) / ($t1 - $t0), $marge + ($h - 2 * $marge) * ($haut - [double]$p[1]) / ($haut - $bas))) }
                $toile.Children.Add($ligne) | Out-Null
            }
            $r = Rangee; $r.Margin = [System.Windows.Thickness]::new(0, 4, 14, 0)
            $o = New-Object System.Windows.Shapes.Ellipse; $o.Width = 9; $o.Height = 9; $o.Fill = $c; $o.VerticalAlignment = 'Center'; $o.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0); $r.Children.Add($o) | Out-Null
            $r.Children.Add((Txt (([string]$s.nom) + ' : ' + (PageMesure ([double]@($s.points)[-1][1]) $u)) 11 'Texte2')) | Out-Null; $legende.Children.Add($r) | Out-Null
        }
        [System.Windows.Controls.Canvas]::SetTop($echelle[0], 0); [System.Windows.Controls.Canvas]::SetTop($echelle[1], $h - 15)
        foreach ($m in $echelle) { $m.IsHitTestVisible = $false; [System.Windows.Controls.Canvas]::SetLeft($m, 0); $toile.Children.Add($m) | Out-Null }
        $dates = Deux (Txt (PageQuand $t0 ($t1 - $t0)) 10 'Texte2') (Txt (PageQuand $t1 ($t1 - $t0)) 10 'Texte2'); $dates.Margin = [System.Windows.Thickness]::new($g, 0, 0, 0)
        # La souris dit l'heure et la valeur du point le plus proche.
        $lu = Txt '' 11 'Texte' $true; $lu.Height = 16
        $toile.Tag = @{ series = $siennes; t0 = $t0; t1 = $t1; unite = $u; lu = $lu; barres = $barres; g = $g }
        $toile.Add_MouseMove({ param($s, $e) $k = $s.Tag; $f = [math]::Max(0, ($e.GetPosition($s).X - $k.g) / ($s.Width - $k.g)); $dit = @(); $quand = 0
            foreach ($z in $k.series) {
                $pts = @($z.points)
                if ($k.barres) { $p = $pts[[int][math]::Max(0, [math]::Min($pts.Count - 1, [math]::Floor($f * $pts.Count)))] }
                else { $but = $k.t0 + ($k.t1 - $k.t0) * $f; $p = $pts[0]; foreach ($q in $pts) { if ([math]::Abs([double]$q[0] - $but) -lt [math]::Abs([double]$p[0] - $but)) { $p = $q } } }
                $quand = [double]$p[0]; $dit += (PageMesure ([double]$p[1]) $k.unite)
            }
            $k.lu.Text = (PageQuand $quand ($k.t1 - $k.t0) $true) + ' · ' + ($dit -join ' · ') })
        $toile.Add_MouseLeave({ param($s, $e) $s.Tag.lu.Text = '' })
        foreach ($e in $toile, $dates, $legende, $lu) { $pile.Children.Add($e) | Out-Null }
    }
    return $pile
}
function PageMesure([double]$n, [string]$u) { return ($n.ToString($(if ([math]::Abs($n) -ge 100) { '0' } elseif ([math]::Abs($n) -ge 10) { '0.#' } else { '0.##' }), [Globalization.CultureInfo]::CurrentCulture) + $(if ($u) { [string][char]0xA0 + $u } else { '' })) }
function PageQuand([double]$t, [double]$duree, [bool]$precis = $false) {
    $d = [DateTimeOffset]::FromUnixTimeSeconds([long]$t).LocalDateTime
    if ($duree -le 90000) { return (Format-Heure $d) }
    return $d.ToString('ddd d MMM') + $(if ($precis -and $duree -lt 1000000) { ' · ' + (Format-Heure $d) } else { '' })
}
function TableauLien([string]$adresse) {
    # Home Assistant dans sa propre fenêtre : la connexion est celle de la personne, gardée par son navigateur.
    $c = Carte 'Haute'; $c.MaxWidth = 560; $c.HorizontalAlignment = 'Left'
    $c.Child.Children.Add((Txt (T 'tableau.titre') 20 'Texte' $true '0,0,0,4')) | Out-Null
    $c.Child.Children.Add((Txt (T 'tableau.aide') 13 'Texte2' $false '0,0,0,14')) | Out-Null
    if ($adresse -like 'http://*') { $c.Child.Children.Add((Txt (T 'tableau.sans_chiffre') 12 'Or' $false '0,0,0,14')) | Out-Null }
    $b = Bouton (T 'tableau.ouvrir') 'Primaire' { param($s, $e) TableauOuvrir ([string]$s.Tag) } $adresse
    $b.HorizontalAlignment = 'Left'; $c.Child.Children.Add($b) | Out-Null
    $Contenu.Children.Add($c) | Out-Null
}
function TableauMode($sp, $mode) {
    if ($null -eq $mode) { return }
    $choisi = [string]$mode.choisi
    if ($null -ne $script:ModeVoulu) { if ($choisi -eq $script:ModeVoulu.option -or ((Get-Date) - $script:ModeVoulu.a).TotalSeconds -gt 12) { $script:ModeVoulu = $null } else { $choisi = $script:ModeVoulu.option } }
    $c = Carte 'Haute'; $c.Child.Children.Add((Txt ([string]$mode.nom) 15 'Texte' $true '0,0,0,10')) | Out-Null
    if (-not [bool]$mode.la) { $c.Child.Children.Add((Txt (T 'plan.injoignable') 12 'Texte2')) | Out-Null; $sp.Children.Add($c) | Out-Null; return }
    $l = New-Object System.Windows.Controls.WrapPanel
    foreach ($o in @(@($mode.options) | ForEach-Object { [string]$_ })) {
        $b = Bouton $o $(if ($o -eq $choisi) { 'Primaire' } else { 'Secondaire' }) { param($s, $e)
            $script:ModeVoulu = @{ option = [string]$s.Tag; a = (Get-Date) }; PlanDeposer 'mode' '' $null ([string]$s.Tag); Rafraichir } $o
        $b.Padding = [System.Windows.Thickness]::new(12, 6, 12, 6); $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $b.IsEnabled = ([bool]$mode.piloter -or $o -eq $choisi); $b.IsHitTestVisible = ($o -ne $choisi)
        $l.Children.Add($b) | Out-Null
    }
    $c.Child.Children.Add($l) | Out-Null; $sp.Children.Add($c) | Out-Null
}
function TableauChauffage($sp, $liste, [double]$h = 350) {
    $c = Carte 'Haute'; $c.Child.Children.Add((Txt (T 'espace.chauffage') 15 'Texte' $true '0,0,0,4')) | Out-Null
    if (-not $liste.Count) { $c.Child.Children.Add((Txt (T 'tableau.sans_chauffage') 12 'Texte2')) | Out-Null }
    $pile = New-Object System.Windows.Controls.StackPanel; $k = 0
    foreach ($a in $liste) {
        if ($k++) { $s = Separateur; $s.Margin = [System.Windows.Thickness]::new(0, 5, 0, 5); $pile.Children.Add($s) | Out-Null }
        $nom = New-Object System.Windows.Controls.StackPanel
        $nom.Children.Add((Txt ([string]$a.piece) 14 'Texte' $true)) | Out-Null
        # Deux chauffages dans une pièce : leur nom les distingue. Doré : il chauffe en ce moment.
        $detail = @($(if ($null -ne (Prop $a 'mesure' $null)) { T 'espace.mesure' @{ n = (EspaceDegres $a.mesure) } }), $(if (@($liste | Where-Object { $_.piece -eq $a.piece }).Count -gt 1) { [string]$a.nom })) | Where-Object { $_ }
        if (@($detail).Count) { $nom.Children.Add((Txt ($detail -join ' · ') 11 $(if ([bool]$a.allume) { 'Or' } else { 'Texte2' }))) | Out-Null }
        $nom.VerticalAlignment = 'Center'
        $pile.Children.Add((Deux $nom (PlanConsigne $a $true))) | Out-Null
    }
    $sv = New-Object System.Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.MaxHeight = [math]::Max(110, $h); $sv.Content = $pile
    $c.Child.Children.Add($sv) | Out-Null; $sp.Children.Add($c) | Out-Null
}
function FilmQuand($debut) {
    $d = [DateTimeOffset]::FromUnixTimeSeconds([long]$debut).LocalDateTime
    if ($d.Date -eq (Get-Date).Date) { return (Format-Heure $d) }
    return ($d.ToString('ddd d') + ' · ' + (Format-Heure $d))
}
function TableauFilms($sp, $e, [double]$l = 520, [double]$h = 560) {
    # Autant de vignettes que la place en tient, sans défiler.
    $col = [int][math]::Max(2, [math]::Floor($l / 176)); $iw = [math]::Floor($l / $col) - 20; $ih = [math]::Round($iw * 9 / 16); $par = [int]($col * [math]::Max(1, [math]::Floor(($h - 84) / ($ih + 58))))
    $tous = @(@(Prop $e 'liste' @()) | Where-Object { $_ })
    $cameras = @($tous | ForEach-Object { [string]$_.camera } | Sort-Object -Unique)
    if ($cameras -notcontains $script:FilmCamera) { $script:FilmCamera = '' }
    $liste = @($tous | Where-Object { -not $script:FilmCamera -or [string]$_.camera -eq $script:FilmCamera })
    $pages = [int][math]::Max(1, [math]::Ceiling($liste.Count / [double]$par)); $script:FilmPage = [math]::Max(0, [math]::Min($pages - 1, $script:FilmPage))
    $tourne = Rangee
    if ($pages -gt 1) {
        foreach ($d in -1, 1) {
            if ($d -gt 0) { $t = Txt "$($script:FilmPage + 1) / $pages" 12 'Texte2'; $t.VerticalAlignment = 'Center'; $t.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0); $tourne.Children.Add($t) | Out-Null }
            $b = Bouton ([string][char]$(if ($d -lt 0) { 0x2039 } else { 0x203A })) 'Secondaire' { param($s, $e) $script:FilmPage += [int]$s.Tag; Rafraichir } $d
            $b.Padding = [System.Windows.Thickness]::new(12, 3, 12, 5); $b.IsEnabled = ($script:FilmPage + $d -ge 0 -and $script:FilmPage + $d -lt $pages); if ($d -gt 0) { $b.Margin = [System.Windows.Thickness]::new(0) }
            $tourne.Children.Add($b) | Out-Null
        }
    }
    $sp.Children.Add((Deux (Txt (T 'tableau.enregistrements') 15 'Texte' $true) $tourne)) | Out-Null
    if ($null -eq $e) { $sp.Children.Add((Txt (T 'tableau.sans_camera') 12 'Texte2' $false '0,8,0,0')) | Out-Null; return }
    if (-not $tous.Count) { $sp.Children.Add((Txt (T 'tableau.sans_film' @{ n = [int]$e.jours }) 12 'Texte2' $false '0,8,0,0')) | Out-Null; return }
    if ($cameras.Count -gt 1) {
        $rang = New-Object System.Windows.Controls.WrapPanel; $rang.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
        foreach ($x in @('') + $cameras) {
            $b = Bouton $(if ($x) { $x } else { T 'tableau.toutes' }) $(if ($x -eq $script:FilmCamera) { 'Primaire' } else { 'Secondaire' }) { param($s, $e) $script:FilmCamera = [string]$s.Tag; $script:FilmPage = 0; Rafraichir } $x
            $b.FontSize = 12; $b.Padding = [System.Windows.Thickness]::new(10, 4, 10, 4); $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6); $rang.Children.Add($b) | Out-Null
        }
        $sp.Children.Add($rang) | Out-Null
    }
    $grille = New-Object System.Windows.Controls.Primitives.UniformGrid; $grille.Columns = $col; $grille.Margin = [System.Windows.Thickness]::new(-4, 4, -4, 0); $script:TableauImages = @{}
    foreach ($x in @($liste | Select-Object -Skip ($script:FilmPage * $par) -First $par)) {
        $pile = New-Object System.Windows.Controls.StackPanel; $pile.Width = $iw
        $cadre = New-Object System.Windows.Controls.Border; $cadre.Height = $ih; $cadre.CornerRadius = [System.Windows.CornerRadius]::new(8); $cadre.Background = (Pinceau 'Ligne'); $pile.Children.Add($cadre) | Out-Null
        $duree = [int]$x.duree
        if ($duree) {
            $d = Txt ('{0}:{1:00}' -f [math]::Floor($duree / 60), ($duree % 60)) 11 'Texte' $true '6,1,6,1'
            $etiq = New-Object System.Windows.Controls.Border; $etiq.Background = [System.Windows.Media.SolidColorBrush][System.Windows.Media.Color]::FromArgb(190, 0, 0, 0); $etiq.CornerRadius = [System.Windows.CornerRadius]::new(6)
            $d.Foreground = [System.Windows.Media.Brushes]::White; $etiq.Child = $d; $etiq.HorizontalAlignment = 'Right'; $etiq.VerticalAlignment = 'Bottom'; $etiq.Margin = [System.Windows.Thickness]::new(0, 0, 5, 5); $cadre.Child = $etiq
        }
        if ([bool]$x.image) { $script:TableauImages[[string]$x.cle] = $cadre }
        $t = Txt (FilmQuand $x.debut) 12 'Texte' $true '1,4,0,0'; $t.TextWrapping = 'NoWrap'; $pile.Children.Add($t) | Out-Null
        $sous = @([string]$x.camera, [string]$x.objets) | Where-Object { $_ }
        $t = Txt ($sous -join ' · ') 11 $(if ([bool]$x.alerte) { 'Or' } else { 'Texte2' }) $false '1,0,0,0'; $t.TextWrapping = 'NoWrap'; $t.TextTrimming = 'CharacterEllipsis'; $t.ToolTip = $t.Text; $pile.Children.Add($t) | Out-Null
        $b = Bouton '' 'Secondaire' { param($s, $e) FilmOuvrir $s.Tag } $x
        $b.Content = $pile; $b.Padding = [System.Windows.Thickness]::new(6); $b.Margin = [System.Windows.Thickness]::new(4); $b.HorizontalContentAlignment = 'Stretch'
        $grille.Children.Add($b) | Out-Null
    }
    $sp.Children.Add($grille) | Out-Null
    TableauVignettes
}
function TableauVignettes() {
    # Les images arrivent après la liste, une à une : chacune se pose sans refaire la page.
    foreach ($cle in @($script:TableauImages.Keys)) {
        $image = $script:TableauVign[$cle]
        if ($null -eq $image) {
            $f = Join-Path $script:PlanDossier "vign-$cle.txt"
            if (-not [IO.File]::Exists($f)) { continue }
            try { $image = ImageDe ([IO.File]::ReadAllText($f)) } catch { }
            if ($null -eq $image) { continue }
            if ($script:TableauVign.Count -ge 80) { $script:TableauVign = @{} }
            $script:TableauVign[$cle] = $image
        }
        $p = New-Object System.Windows.Media.ImageBrush; $p.ImageSource = $image; $p.Stretch = 'UniformToFill'; $script:TableauImages[$cle].Background = $p
        $script:TableauImages.Remove($cle)
    }
}
# ---- Regarder un enregistrement, ici même. S'il ne se lit pas (Windows sans le module HEVC), son aperçu le remplace.
function FilmOuvrir($x, [bool]$leger = $false) {
    FilmTaire
    PlanDeposer $(if ($leger) { 'videoleger' } else { 'video' }) ([string]$x.cle)
    $script:Film = @{ x = $x; t = $script:PlanDernier; leger = $leger; etat = 'attente'; a = (Get-Date); media = $null; carte = $null; barre = $null; temps = $null; bouton = $null; joue = $false }
    Rafraichir
}
function FilmTaire() {
    if ($null -eq $script:Film) { return }
    $m = $script:Film.media; $script:Film = $null
    if ($null -ne $m) { try { $m.Stop(); $m.Close(); $m.Source = $null } catch { } }
}
function FilmFermer() { FilmTaire; PlanDeposer 'videofin'; if ($script:Page -eq 'tableau') { Rafraichir } }
function FilmSuivre() {
    # Ce que l'agent dit de la vidéo demandée : elle est là, ou elle ne viendra pas.
    $f = $script:Film; $d = Prop $script:Tableau 'film' $null
    if ($null -eq $f -or $f.etat -ne 'attente' -or $null -eq $d -or [string]$d.t -ne $f.t) { return }
    if ([bool]$d.ok) { FilmLancer (Join-Path $script:PlanDossier ('film-{0}.mp4' -f $f.t)) } else { FilmRate }
}
function FilmRate() {
    if ($null -eq $script:Film) { return }
    if ($script:Film.leger) { $script:Film.etat = 'echec'; Rafraichir } else { FilmOuvrir $script:Film.x $true }
}
function FilmLancer([string]$fichier) {
    $m = New-Object System.Windows.Controls.MediaElement
    $m.LoadedBehavior = 'Manual'; $m.UnloadedBehavior = 'Manual'; $m.Stretch = 'Uniform'; $m.ScrubbingEnabled = $true; $m.Volume = 0.7
    # Un son sans image : le module vidéo manque.
    $m.Add_MediaOpened({ param($s, $e) if ($null -ne $script:Film -and -not $s.HasVideo) { FilmRate } })
    $m.Add_MediaFailed({ param($s, $e) FilmRate })
    $m.Add_MediaEnded({ param($s, $e) $s.Pause(); $s.Position = [TimeSpan]::Zero; if ($null -ne $script:Film) { $script:Film.joue = $false; FilmTic } })
    $script:Film.media = $m; $script:Film.etat = 'pret'; $script:Film.joue = $true; $m.Source = [Uri]$fichier; $m.Play()
}
function FilmPageDans($sp, [double]$h = 410) {
    $f = $script:Film; $x = $f.x
    $r = Rangee; $b = Bouton ([string][char]0x2190) 'Secondaire' { FilmFermer }; $r.Children.Add($b) | Out-Null
    $t = Txt ([string]$x.camera + ' · ' + (FilmQuand $x.debut)) 15 'Texte' $true; $t.VerticalAlignment = 'Center'; $r.Children.Add($t) | Out-Null
    $o = Txt ([string]$x.objets) 12 $(if ([bool]$x.alerte) { 'Or' } else { 'Texte2' }); $sp.Children.Add((Deux $r $o)) | Out-Null
    if ($f.etat -ne 'pret') { $sp.Children.Add((Txt $(if ($f.etat -eq 'echec') { T 'tableau.film_echec' } else { T 'tableau.film_attente' }) 13 'Texte2' $false '0,14,0,14')) | Out-Null; return }
    if ($null -eq $f.carte) {
        $pile = New-Object System.Windows.Controls.StackPanel; $pile.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
        $cadre = New-Object System.Windows.Controls.Border; $cadre.Height = $h; $cadre.CornerRadius = [System.Windows.CornerRadius]::new(10); $cadre.Background = [System.Windows.Media.Brushes]::Black; $cadre.Child = $f.media; $cadre.Cursor = [System.Windows.Input.Cursors]::Hand
        $cadre.Add_MouseLeftButtonUp({ FilmBasculer }); $pile.Children.Add($cadre) | Out-Null
        $zone = New-Object System.Windows.Controls.Grid; $zone.Background = [System.Windows.Media.Brushes]::Transparent; $zone.Height = 26; $zone.Cursor = [System.Windows.Input.Cursors]::Hand
        foreach ($c in 'Ligne', 'Or') {
            $barre = New-Object System.Windows.Controls.Border; $barre.Height = 6; $barre.CornerRadius = [System.Windows.CornerRadius]::new(3); $barre.Background = (Pinceau $c); $barre.VerticalAlignment = 'Center'; $zone.Children.Add($barre) | Out-Null
        }
        $barre.HorizontalAlignment = 'Left'; $barre.Width = 0
        $zone.Add_MouseLeftButtonDown({ param($s, $e) $m = $script:Film.media
            if ($null -ne $m -and $m.NaturalDuration.HasTimeSpan) { $m.Position = [TimeSpan]::FromSeconds($m.NaturalDuration.TimeSpan.TotalSeconds * $e.GetPosition($s).X / [math]::Max(1, $s.ActualWidth)); FilmTic } })
        $f.bouton = Bouton ([string][char]0x275A + [char]0x275A) 'Secondaire' { FilmBasculer }; $f.bouton.Width = 46; $f.bouton.Padding = [System.Windows.Thickness]::new(0, 5, 0, 5)
        $f.temps = Txt '' 12 'Texte2'; $f.barre = $barre
        $g = New-Object System.Windows.Controls.Grid; $g.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
        foreach ($w in @([System.Windows.GridLength]::Auto, [System.Windows.GridLength]::new(1, 'Star'), [System.Windows.GridLength]::Auto)) { $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
        $f.temps.VerticalAlignment = 'Center'; $f.temps.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
        [System.Windows.Controls.Grid]::SetColumn($zone, 1); [System.Windows.Controls.Grid]::SetColumn($f.temps, 2)
        foreach ($e in $f.bouton, $zone, $f.temps) { $g.Children.Add($e) | Out-Null }
        $pile.Children.Add($g) | Out-Null
        if ($f.leger) { $pile.Children.Add((Txt (T 'tableau.film_leger') 11 'Texte2' $false '0,4,0,0')) | Out-Null }
        $f.carte = $pile
    } elseif ($null -ne $f.carte.Parent) { $f.carte.Parent.Children.Remove($f.carte) }
    $f.carte.Children[0].Height = $h
    # La même vidéo passe d'une page refaite à l'autre : elle ne repart pas du début.
    $sp.Children.Add($f.carte) | Out-Null
    FilmTic
}
function FilmBasculer() {
    $f = $script:Film; if ($null -eq $f -or $null -eq $f.media) { return }
    if ($f.joue) { $f.media.Pause() } else { $f.media.Play() }
    $f.joue = -not $f.joue; FilmTic
}
function FilmTic() {
    $f = $script:Film; if ($null -eq $f) { return }
    if ($f.etat -eq 'attente') { if (((Get-Date) - $f.a).TotalSeconds -gt 90) { $f.leger = $true; FilmRate }; return }
    if ($null -eq $f.barre -or -not $f.media.NaturalDuration.HasTimeSpan) { return }
    $total = $f.media.NaturalDuration.TimeSpan; $ici = $f.media.Position
    $f.barre.Width = $f.barre.Parent.ActualWidth * $(if ($total.TotalSeconds -gt 0) { [math]::Min(1, $ici.TotalSeconds / $total.TotalSeconds) } else { 0 })
    $f.temps.Text = '{0:m\:ss} / {1:m\:ss}' -f $ici, $total
    $f.bouton.Content = $(if ($f.joue) { [string][char]0x275A + [char]0x275A } else { [string][char]0x25B6 })
}
function TableauOuvrir([string]$adresse) {
    if ($adresse -notmatch '^https?://[^\s"]+$') { return }
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    try { if ($edge) { Start-Process -FilePath $edge -ArgumentList "--app=$adresse" } else { Start-Process $adresse } } catch { }
}
# Tant que la fenêtre montre l'espace : l'agent est prévenu (données fraîches, gestes portés aussitôt), le réglage du
# chauffage part après le dernier appui, et la page se refait seulement quand espace.json change.
$script:EspaceTic = New-Object System.Windows.Threading.DispatcherTimer
$script:EspaceTic.Interval = [TimeSpan]::FromMilliseconds(400)
$script:EspaceTic.Add_Tick({
    try {
        if (-not $script:EspaceEnvoye -and ((Get-Date) - $script:EspaceVouluA).TotalMilliseconds -ge 700) {
            $script:EspaceEnvoye = $true; EspaceDeposer 'consigne' '' $script:EspaceVoulu
        }
        # Fenêtre fermée, autre onglet ou gestion refermée : la vidéo s'arrête et son fichier s'efface.
        if ($null -ne $script:Film -and (-not $script:W.IsVisible -or $script:VerrouAffiche -or $script:Page -ne 'tableau' -or -not (GestionOuverte))) { FilmTaire; PlanDeposer 'videofin' }
        if (-not $script:W.IsVisible -or $script:VerrouAffiche -or $script:HelloEnCours) { return }
        # La gestion s'est refermée d'elle-même : ce qu'elle montrait quitte l'écran.
        if ($script:GestionVue -and -not (GestionOuverte)) { $script:Vue = $null; Rafraichir; return }
        PlanTic
        if ('maison', 'ecole' -notcontains $script:Page) { return }
        if (((Get-Date) - $script:EspaceLireA).TotalSeconds -ge 30) { $script:EspaceLireA = Get-Date; EspaceDeposer 'lire' }
        $avant = $script:EspaceEcrit
        [void](EspaceLu)
        if ($script:EspaceEcrit -eq $avant) { return }
        # Une réponse en cours de frappe ne s'efface pas : la page ne se refait que pour une nouvelle question.
        $t = [string](Prop (Prop $script:Espace 'entrainement' $null) 't' '')
        if ($script:Page -eq 'ecole' -and $script:EcoleOnglet -eq 'questions' -and $t -eq $script:QVu) { return }
        Rafraichir
    } catch { }
})
$script:EspaceTic.Start()

# ---- Cet ordinateur --------------------------------------------------------
function PageMoi($etat, [bool]$ferme) {
    $c = Carte 'Haute'; $sp = $c.Child
    $g = New-Object System.Windows.Controls.StackPanel
    $g.Children.Add((Txt $env:USERNAME 17 'Texte' $true)) | Out-Null
    $texte = (T 'etat.acces_ouvert'); if ($etat -and (Prop $etat 'texte')) { $texte = [string](Prop $etat 'texte') }
    $g.Children.Add((Txt $texte 12 'Texte2')) | Out-Null
    $sp.Children.Add((Deux $g (Chip $(if ($ferme) { (T 'etat.ferme') } else { (T 'etat.ouvert') }) $(if ($ferme) { 'Rouge' } else { 'Vert' })))) | Out-Null
    # Modules : demander suppose le module Demandes ; du temps, des plages ou un temps d'écran à prolonger.
    $peutDemander = ModuleActif 'demandes'
    $fermeAppsSites = (ModuleActif 'blocage') -or (ModuleActif 'filtrage')
    if ($ferme -and $peutDemander -and ((ModuleActif 'plages') -or (ModuleActif 'temps'))) {
        $r = Rangee; $r.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
        $r.Children.Add((Txt (T 'moi.demander_temps') 12 'Texte2' $false '0,0,10,0')) | Out-Null
        foreach ($m in 15, 30, 60) {
            $r.Children.Add((Bouton (T 'moi.plus_min' @{ m = $m }) 'Secondaire' { param($s, $e) Deposer @{ genre = 'temps'; minutes = [int]$s.Tag }; $s.Content = (T 'moi.envoye'); $s.IsEnabled = $false } $m)) | Out-Null
        }
        $sp.Children.Add($r) | Out-Null
    }
    $Contenu.Children.Add($c) | Out-Null

    $data = Lire 'fermes.json'

    # HA 2.5.1 (ajout 5 de l'auteur) : « Roblox ne marche pas : 6 sites bloqués » : une seule demande pour le logiciel et ses
    # sites, que le {decideur} accepte en bloc ou élément par élément.
    $groupes = @(Prop $data 'groupes' @() | Where-Object { @(Prop $_ 'sites' @()).Count -gt 0 })
    if ($groupes.Count -gt 0 -and $fermeAppsSites -and $peutDemander) {
        $Contenu.Children.Add((Section (T 'moi.bloque_par_logiciel'))) | Out-Null
        foreach ($gr in ($groupes | Select-Object -First 4)) {
            $app = [string](Prop $gr 'logiciel'); $lib = [string](Prop $gr 'libelle' $app); if (-not $lib) { $lib = $app }
            $sitesG = @(Prop $gr 'sites' @() | ForEach-Object { [string]$_ })
            $cg = Carte 'Haute'; $spg = $cg.Child
            $spg.Children.Add((Txt $lib 14 'Or' $true)) | Out-Null
            $spg.Children.Add((Txt ((Tn 'moi.groupe_sites' $sitesG.Count) + ' ' + ($sitesG -join ', ')) 11 'Texte2' $false '0,2,0,8')) | Out-Null
            $dejaG = $script:Demandees.ContainsKey('apps:' + $app)
            $bg = Bouton $(if ($dejaG) { (T 'moi.demande_ok') } else { (T 'moi.demander_pour' @{ nom = $lib }) }) 'Primaire' {
                param($s, $e); $t = $s.Tag
                Deposer @{ genre = 'apps'; nom = [string]$t.app; libelle = [string]$t.lib; sites = @($t.sites); duree = '' }
                $script:Demandees['apps:' + [string]$t.app] = $true
                $s.Content = (T 'moi.demande_ok'); $s.IsEnabled = $false
            } @{ app = $app; lib = $lib; sites = $sitesG }
            if ($dejaG) { $bg.IsEnabled = $false }
            $bg.HorizontalAlignment = 'Left'
            $spg.Children.Add($bg) | Out-Null
            $Contenu.Children.Add($cg) | Out-Null
        }
    }

    # Ce qui vient d'être bloqué : les derniers refus, pour demander tout de suite. HA 2.5.1 : aussi ceux de ses autres
    # appareils (heure, appareil, logiciel, tentatives), que Home Assistant a vus.
    $recents = @(Prop $data 'recents' @())
    $dejaVus = @{}; foreach ($x in $recents) { $dejaVus[[string](Prop $x 'nom')] = $true }
    foreach ($x in @(Prop $data 'ha_recents' @())) {
        $n = [string](Prop $x 'nom'); if (-not $n -or $dejaVus.ContainsKey($n)) { continue }
        $detail = @((Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds([long][double](Prop $x 'quand' 0)).LocalDateTime) -Locale),
            [string](Prop $x 'appareil_nom'), [string](Prop $x 'logiciel'), (Tn 'moi.tentatives' ([int](Prop $x 'fois' 1)))) | Where-Object { $_ }
        $recents += [pscustomobject]@{ genre = 'sites'; nom = $n; raison = [string](Prop $x 'raison'); quand = ($detail -join ' · ') }
        $dejaVus[$n] = $true
    }
    if ($recents.Count -gt 0 -and $fermeAppsSites) {
        $Contenu.Children.Add((Section (T 'moi.bloque_recemment'))) | Out-Null
        $cr = Carte 'Haute'; $spr = $cr.Child
        $k = 0
        foreach ($x in ($recents | Select-Object -First 8)) {
            if ($k++ -gt 0) { $spr.Children.Add((Separateur)) | Out-Null }
            $genre = [string](Prop $x 'genre' 'apps'); $nom = [string](Prop $x 'nom'); $raison = [string](Prop $x 'raison')
            $type = $(if ($genre -eq 'sites') { (T 'commun.site') } else { (T 'commun.appli') })
            $g = New-Object System.Windows.Controls.StackPanel
            $g.Children.Add((Txt $nom 14 'Or' $true)) | Out-Null
            $g.Children.Add((Txt (([string](Prop $x 'quand')) + ' · ' + $type + $(if ($raison) { ' · ' + $raison } else { '' })) 11 'Texte2')) | Out-Null
            $deja = $script:Demandees.ContainsKey($genre + ':' + $nom)
            $attente = RefusJusqua $data $genre $nom
            if ($attente) { $g.Children.Add((Txt (T 'moi.refusee' @{ heure = $attente }) 11 'Rouge' $false '0,2,0,0')) | Out-Null }
            if (-not $peutDemander) { $spr.Children.Add($g) | Out-Null; continue }
            $b = Bouton $(if ($attente) { (T 'moi.refuse') } elseif ($deja) { (T 'moi.demande_ok') } else { (T 'moi.demander') }) 'Primaire' {
                param($s, $e); $script:Vue = @{ type = 'demande'; item = $s.Tag }; Rafraichir
            } @{ genre = $genre; nom = $nom; raison = $raison; type = $type; saisie = $false }
            if ($deja -or $attente) { $b.IsEnabled = $false }
            $spr.Children.Add((Deux $g $b)) | Out-Null
        }
        $Contenu.Children.Add($cr) | Out-Null
    }

    # Ni blocage d'applis ni filtrage web : rien ne peut être fermé ici, la section disparaît.
    if (-not $fermeAppsSites) { return }
    $Contenu.Children.Add((Section (T 'moi.ferme_ici'))) | Out-Null
    if ($peutDemander) { $Contenu.Children.Add((Txt (T 'moi.ferme_ici_aide') 12 'Texte2' $false '0,0,0,8')) | Out-Null }
    $filtre = Champ (T 'moi.chercher')
    $Contenu.Children.Add($filtre) | Out-Null
    $card = Carte; $sp2 = $card.Child
    $script:VM = @{ sp2 = $sp2; filtre = $filtre; data = $data; demander = $peutDemander }
    $script:RemplirMoi = {
        $sp2 = $script:VM.sp2; $filtre = $script:VM.filtre; $data = $script:VM.data
        $sp2.Children.Clear()
        $q = (Valeur $filtre).ToLowerInvariant()
        $lignes = @()
        foreach ($x in @(Prop $data 'apps' @())) { $lignes += @{ genre = 'apps'; nom = [string](Prop $x 'nom'); raison = [string](Prop $x 'raison'); type = (T 'commun.appli'); recent = [bool](Prop $x 'recent' $false) } }
        foreach ($x in @(Prop $data 'sites' @())) { $lignes += @{ genre = 'sites'; nom = [string](Prop $x 'nom'); raison = [string](Prop $x 'raison'); type = (T 'commun.site'); recent = [bool](Prop $x 'recent' $false) } }
        $lignes = @($lignes | Where-Object { -not $q -or $_.nom.ToLowerInvariant() -like "*$q*" } | Sort-Object { -not $_.recent }, { $_.type }, { $_.nom })
        if ($lignes.Count -eq 0) { $sp2.Children.Add((Txt (T 'moi.rien_ferme') 13 'Texte2')) | Out-Null }
        $k = 0
        foreach ($l in ($lignes | Select-Object -First 120)) {
            if ($k++ -gt 0) { $sp2.Children.Add((Separateur)) | Out-Null }
            $g = New-Object System.Windows.Controls.StackPanel
            $g.Children.Add((Txt $l.nom 14 $(if ($l.recent) { 'Or' } else { 'Texte' }) $true)) | Out-Null
            $g.Children.Add((Txt ($l.type + ' · ' + $l.raison) 11 'Texte2')) | Out-Null
            $deja = $script:Demandees.ContainsKey($l.genre + ':' + $l.nom)
            $attente = RefusJusqua $data $l.genre $l.nom
            if ($attente) { $g.Children.Add((Txt (T 'moi.refusee' @{ heure = $attente }) 11 'Rouge' $false '0,2,0,0')) | Out-Null }
            if (-not $script:VM.demander) { $sp2.Children.Add($g) | Out-Null; continue }
            $b = Bouton $(if ($attente) { (T 'moi.refuse') } elseif ($deja) { (T 'moi.demande_ok') } else { (T 'moi.demander') }) 'Secondaire' {
                param($s, $e); $script:Vue = @{ type = 'demande'; item = $s.Tag }; Rafraichir
            } @{ genre = $l.genre; nom = $l.nom; raison = $l.raison; type = $l.type; saisie = $false }
            if ($deja -or $attente) { $b.IsEnabled = $false }
            $sp2.Children.Add((Deux $g $b)) | Out-Null
        }
    }
    & $script:RemplirMoi
    $filtre.Add_TextChanged({ & $script:RemplirMoi })
    $Contenu.Children.Add($card) | Out-Null

    # Demander un site qui n'est pas dans la liste : modules Demandes et Filtrage web.
    if (-not ($peutDemander -and (ModuleActif 'filtrage'))) { return }
    $Contenu.Children.Add((Section (T 'moi.autre_site'))) | Out-Null
    $c3 = Carte; $sp3 = $c3.Child
    $presse = ''
    try { $pp = [System.Windows.Clipboard]::GetText(); if ($pp -match '^https?://\S+$') { $presse = $pp.Trim() } } catch { }
    $sp3.Children.Add((Txt $(if ($presse) { (T 'moi.lien_presse_papiers' @{ lien = $presse }) } else { (T 'moi.site_hors_liste') }) 12 'Texte2' $false '0,0,0,10')) | Out-Null
    $ok = Bouton (T 'moi.demander_site') 'Secondaire' {
        param($s, $e); $script:Vue = @{ type = 'demande'; item = @{ genre = 'sites'; nom = $(if ($s.Tag) { Hote $s.Tag } else { (T 'moi.autre_site') }); raison = ''; type = (T 'commun.site'); saisie = $true; lien = [string]$s.Tag } }; Rafraichir
    } $presse
    $ok.HorizontalAlignment = 'Right'
    $sp3.Children.Add($ok) | Out-Null
    $Contenu.Children.Add($c3) | Out-Null
}

# ------------------------------------------------------------------ L'icône
Add-Type -AssemblyName Microsoft.VisualBasic
$iconeTray = [System.Drawing.SystemIcons]::Shield
if (Test-Path $logoPath) { try { $iconeTray = [System.Drawing.Icon]::FromHandle(([System.Drawing.Bitmap]::new($logoPath)).GetHicon()) } catch { } }
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $iconeTray; $tray.Text = 'Vision'; $tray.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$ouvrir = $menu.Items.Add((T 'tray.ouvrir_vision')); $ouvrir.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$ouvrir.Add_Click({ Montrer })
$menu.Items.Add('-') | Out-Null
$etatItem = $menu.Items.Add('Vision'); $etatItem.Enabled = $false
$menu.Add_Opening({ $e = Lire 'etat.json'; $etatItem.Text = $(if ($e -and (Prop $e 'texte')) { [string](Prop $e 'texte') } else { (T 'etat.acces_ouvert') }) })
# Soutien : un merci quand Home Assistant le dit actif ; sinon, sur un appareil Décideur seulement, le lien de soutien.
$soutienItem = $menu.Items.Add((TexteSoutien 'soutien.soutenir')); $soutienItem.Enabled = $false
$soutienItem.Add_Click({ param($s, $e) if ($s.Tag) { try { Start-Process 'https://buymeacoffee.com/soprez' } catch { } } })
$menu.Add_Opening({ $e = Lire 'etat.json'; $actif = [bool](Prop $e 'soutien' $false); $soutienItem.Text = (TexteSoutien $(if ($actif) { 'soutien.merci' } else { 'soutien.soutenir' })); $soutienItem.Tag = (-not $actif -and [bool](Prop $e 'decideur' $false)); $soutienItem.Enabled = [bool]$soutienItem.Tag })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Montrer } })

function Montrer() {
    $script:VerrouAffiche = $false
    Rafraichir
    $script:W.Show()
    if ($script:W.WindowState -eq 'Minimized') { $script:W.WindowState = 'Normal' }
    # Elle vient devant quand on l'appelle, puis se comporte comme toute fenêtre : un clic ailleurs la laisse derrière.
    $script:W.Topmost = $true; $script:W.Activate() | Out-Null; $script:W.Topmost = $false
    # Verrouillée : Windows Hello se propose de lui-même.
    if ($script:VerrouAffiche) {
        if (HelloDisponible) { if (HelloDemander) { Deverrouiller }; try { $script:W.Activate() | Out-Null } catch { } }
    }
}

$horloge = New-Object System.Windows.Forms.Timer; $horloge.Interval = 30000
$horloge.Add_Tick({
    $e = Lire 'etat.json'; $txt = 'Vision'
    if ($e -and (Prop $e 'texte')) { $txt = [string](Prop $e 'texte') }
    if ($txt.Length -gt 63) { $txt = $txt.Substring(0, 63) }
    $tray.Text = $txt
    if ($script:W.IsVisible -and $script:Page -eq 'supervision' -and -not $script:HelloEnCours -and (-not $script:Vue -or ([string]$script:Vue.type -eq 'personne' -and -not $script:Vue.temps))) { Rafraichir }
})
$horloge.Start()

# ------------------------------------------------------------------ Ancien écran de veille (retiré en 1.91.0)
# 1.91.0 (retour d'essai) : l'écran de veille des PC est retiré. Dans la session, une fois au démarrage de la fenêtre :
# Windows ne désigne plus Vision.scr comme écran de veille (le choix d'un autre écran de veille est gardé), et les
# restes de la veille (profils Edge de l'ancienne veille web, images des caméras) sont effacés.
try {
    $cleWin = 'HKCU:\Control Panel\Desktop'
    $scr = [string](Get-ItemProperty -Path $cleWin -Name 'SCRNSAVE.EXE' -ErrorAction SilentlyContinue).'SCRNSAVE.EXE'
    if ($scr -and ([System.IO.Path]::GetFileName($scr) -ieq 'Vision.scr')) {
        Remove-ItemProperty -Path $cleWin -Name 'SCRNSAVE.EXE' -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $cleWin -Name 'ScreenSaveActive' -Value '0' -ErrorAction SilentlyContinue
    }
} catch { }
try { Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'Vision') -Directory -Filter 'veille-edge-*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue } catch { }
try { Get-ChildItem -Path $env:TEMP -Filter 'vision-camera*' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }

# ------------------------------------------------------------------ Messages de Home Assistant (1.67.0, docs/messages.md)
# L'agent dépose messages.json (et les médias, dans messages\) ; on les montre aux couleurs de ce PC,
# par-dessus tout, à la position et à la taille demandées, ou en plein écran (et toujours en plein écran
# pendant l'écran de veille). On dépose les accusés (accuse-*.json), que l'agent envoie à Home Assistant.
# Ce qu'on sait de chaque message (affiché à, vu, fini) vit dans le profil : messages-etat.json.
$script:MsgEtatFichier = Join-Path $env:APPDATA 'Vision\messages-etat.json'
$script:MsgCourant = $null; $script:MsgFenetre = $null; $script:MsgLecteur = $null
$script:MsgPlein = $false; $script:MsgPeutFermer = $false; $script:MsgMinuteur = $null
function MsgEtat() {
    $h = @{}
    try {
        if (Test-Path $script:MsgEtatFichier) {
            $o = Get-Content $script:MsgEtatFichier -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $o.PSObject.Properties) { $e = @{}; foreach ($q in $p.Value.PSObject.Properties) { $e[$q.Name] = $q.Value }; $h[$p.Name] = $e }
        }
    } catch { }
    return $h
}
function MsgNote([string]$uid, [string]$cle, $valeur) {
    $h = MsgEtat
    if (-not $h.ContainsKey($uid)) { $h[$uid] = @{} }
    $h[$uid][$cle] = $valeur
    # On n'oublie que les vieux messages finis : 200 au plus.
    if ($h.Count -gt 200) { foreach ($k in @($h.Keys | Select-Object -First ($h.Count - 200))) { $h.Remove($k) } }
    try {
        $d = Split-Path $script:MsgEtatFichier
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        ($h | ConvertTo-Json -Compress -Depth 3) | Set-Content -Path $script:MsgEtatFichier -Encoding UTF8
    } catch { }
}
function MsgVal([string]$uid, [string]$cle) { $h = MsgEtat; if ($h.ContainsKey($uid)) { return $h[$uid][$cle] }; return $null }
function MsgListe() {
    $l = Lire 'messages.json'
    if ($null -eq $l) { return @() }
    # 1.100.1 : une file écrite par Windows PowerShell 5.1 ({"value":[…],"Count":n}) est défaite ; un élément sans
    # uid n'est jamais montré (il ne pourrait pas être marqué lu et reviendrait sans cesse).
    $plats = @(@($l) | ForEach-Object { if ($_ -and -not $_.PSObject.Properties['uid'] -and $_.PSObject.Properties['value']) { @($_.value) } else { $_ } })
    return @($plats | Where-Object { $_ -and [string]$_.uid -and -not (MsgVal ([string]$_.uid) 'fini') })
}
function MsgAccuser($m, [string]$etat, [string]$detail = '') {
    $nom = Join-Path $script:Dossier ('accuse-{0}.json' -f [DateTime]::UtcNow.Ticks)
    try { (@{ uid = [string]$m.uid; message = [int]$m.id; etat = $etat; detail = $detail } | ConvertTo-Json -Compress) | Set-Content -Path $nom -Encoding UTF8 } catch { }
    if ($etat -in @('lu', 'libere_parent', 'libere_auto', 'expire')) { MsgNote ([string]$m.uid) 'fini' $true }
}
function MsgPinceau([string]$cle, [int]$alpha = 255) {
    $c = [System.Windows.Media.ColorConverter]::ConvertFromString([string]$script:Pal[$cle])
    $c = [System.Windows.Media.Color]::FromArgb([byte]$alpha, $c.R, $c.G, $c.B)
    return (New-Object System.Windows.Media.SolidColorBrush $c)
}
function MsgFermerFenetre() {
    try { if ($script:MsgMinuteur) { $script:MsgMinuteur.Stop() } } catch { }
    try { if ($script:MsgLecteur) { $script:MsgLecteur.Stop(); $script:MsgLecteur.Close() } } catch { }
    $script:MsgLecteur = $null; $script:MsgMinuteur = $null; $script:MsgCodeNote = $null; $script:MsgCode = $null
    $script:MsgPeutFermer = $true
    try { if ($script:MsgFenetre) { $script:MsgFenetre.Close() } } catch { }
    $script:MsgFenetre = $null; $script:MsgCourant = $null
}
function MsgFermer($m, [string]$etat) { MsgAccuser $m $etat; MsgFermerFenetre }
function MsgLever($m, [string]$etat, [string]$detail) {
    MsgAccuser $m $etat $detail
    if ($script:MsgCourant -and [string]$script:MsgCourant.uid -eq [string]$m.uid) { MsgFermerFenetre }
}
function MsgBouton([string]$texte, [bool]$principal, [scriptblock]$action) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $texte; $b.Padding = '18,8,18,8'; $b.Margin = '10,0,0,0'; $b.FontSize = 15; $b.Cursor = 'Hand'
    $b.Background = $(if ($principal) { MsgPinceau 'Or' } else { MsgPinceau 'Haute' })
    $b.Foreground = $(if ($principal) { MsgPinceau 'OrSombre' } else { MsgPinceau 'Texte' })
    $b.BorderBrush = MsgPinceau 'Ligne'
    $b.Add_Click($action)
    return $b
}
# Faille 2.2-1 : le code tapé sur un bloquant « parent » part à Home Assistant par l'agent (SYSTEM),
# dans un fichier que l'utilisateur qui l'écrit ne peut ni relire ni rouvrir. Rien n'est vérifié ici : Home
# Assistant lève le message (`libere` dans messages.json) ou dit pourquoi non (`codeRetour`).
$script:MsgCodeNote = $null; $script:MsgCode = $null; $script:MsgCodeEnvoiA = [datetime]::MinValue; $script:MsgCodeVu = ''
function MsgCodeFichier([string]$json) {
    $nom = Join-Path $script:Dossier ('code-{0}.json' -f [DateTime]::UtcNow.Ticks)
    $sec = New-Object System.Security.AccessControl.FileSecurity
    $sec.SetAccessRuleProtection($true, $false)
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'Allow')))
    }
    # « Droits du propriétaire » : l'auteur du fichier n'en garde que la lecture des attributs (ni lecture, ni ACL).
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-3-4')), 'ReadAttributes', 'Allow')))
    $fs = New-Object System.IO.FileStream($nom, [System.IO.FileMode]::CreateNew, [System.Security.AccessControl.FileSystemRights]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]::None, $sec)
    try { $o = [System.Text.Encoding]::UTF8.GetBytes($json); $fs.Write($o, 0, $o.Length) } finally { $fs.Dispose() }
}
function MsgCodeDire([string]$texte, [string]$couleur = 'Texte2') {
    if (-not $script:MsgCodeNote) { return }
    $script:MsgCodeNote.Text = $texte; $script:MsgCodeNote.Foreground = MsgPinceau $couleur
    $script:MsgCodeNote.Visibility = $(if ($texte) { 'Visible' } else { 'Collapsed' })
}
function MsgCodeEnvoyer() {
    $m = $script:MsgCourant; $pb = $script:MsgCode
    if (-not $m -or -not $pb) { return }
    $code = $pb.Password; $pb.Clear()
    if (-not $code) { return }
    if (((Get-Date) - $script:MsgCodeEnvoiA).TotalSeconds -lt 20) { MsgCodeDire (T 'code.en_cours'); return }
    try {
        MsgCodeFichier ((@{ message = [int]$m.id; uid = [string]$m.uid; code = $code } | ConvertTo-Json -Compress))
        $script:MsgCodeEnvoiA = Get-Date
        MsgCodeDire (T 'code.verification')
    } catch { MsgCodeDire (T 'code.envoi_echec') 'Rouge' }
    $code = $null
}
function MsgCodeRetour($m) {
    # La réponse de Home Assistant, déposée par l'agent dans messages.json.
    $r = Prop $m 'codeRetour' $null
    if ($null -eq $r) { return }
    $t = [string](Prop $r 't' '')
    if (-not $t -or $t -eq $script:MsgCodeVu) { return }
    $script:MsgCodeVu = $t; $script:MsgCodeEnvoiA = [datetime]::MinValue
    switch ([string](Prop $r 'etat' '')) {
        'ok' { MsgCodeDire (T 'code.ok') 'Vert' }
        'faux' { MsgCodeDire (T 'code.faux' @{ n = [int](Prop $r 'restants' 0) }) 'Rouge' }
        'trop' { MsgCodeDire (T 'code.trop' @{ min = [int][Math]::Ceiling([int](Prop $r 'attente' 60) / 60) }) 'Rouge' }
        'aucun' { MsgCodeDire (T 'code.aucun') 'Rouge' }
        'inconnu' { MsgCodeDire (T 'code.inconnu') 'Rouge' }
        'verrouille' { MsgCodeDire (T 'code.verrouille') 'Rouge' }
        'ancien' { MsgCodeDire (T 'code.ancien') 'Rouge' }
        default { MsgCodeDire (T 'code.injoignable') 'Rouge' }
    }
}
# 1.97.0 : l'animation jointe au message (une fois par message, au plus une toutes les 30 s), jouée par
# anim-message.ps1 dans un coin, par-dessus tout, sans rien fermer. À gauche si le message est déjà à droite.
$script:MsgAnimA = [datetime]::MinValue
function MsgAnimation($m) {
    try {
        $anim = Prop $m 'animation' $null
        if ($null -eq $anim -or (MsgVal ([string]$m.uid) 'animA')) { return }
        if (((Get-Date) - $script:MsgAnimA).TotalSeconds -lt 30) { return }
        $moteur = Join-Path $script:Dossier 'anim-message.ps1'
        if (-not (Test-Path $moteur)) { return }
        $script:MsgAnimA = Get-Date
        $script:MsgAnimFin = (Get-Date).AddSeconds([double][math]::Min(20, [math]::Max(3, [double](Prop $anim 'duree' 6))) + 1)
        MsgNote ([string]$m.uid) 'animA' ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
        $recette = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($anim | ConvertTo-Json -Compress)))
        $coin = $(if ([string]$m.position -like '*droite*') { 'gauche' } else { 'droite' })
        $son = [string](Prop $m 'sound' '')
        $volume = $(if (-not $son -or $son -match 'Silent|silencieux') { 0 } else { 40 })
        $arg = ('-NoProfile -NonInteractive -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Recette {1} -Volume {2} -Coin {3}') -f $moteur, $recette, $volume, $coin
        Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -WindowStyle Hidden
    } catch { }
}
# 1.100.2 : un message « animation » (Home Assistant 2.5.12.40) n'a pas de bandeau : le personnage seul, en bas à
# droite, par-dessus ce qui est ouvert, avec le texte du message dans sa bulle. Rien n'est fermé ; le message est
# aussitôt « lu ». Si une animation joue encore, il attend la fin (le minuteur repasse toutes les 2 s).
$script:MsgAnimFin = [datetime]::MinValue
function MsgAnimationSeule($m) {
    $uid = [string]$m.uid
    $anim = Prop $m 'animation' $null
    $moteur = Join-Path $script:Dossier 'anim-message.ps1'
    if ($null -ne $anim -and (Test-Path $moteur) -and -not (MsgVal $uid 'animA')) {
        if ((Get-Date) -lt $script:MsgAnimFin) { return }
        try {
            $duree = [double][math]::Min(20, [math]::Max(3, [double](Prop $anim 'duree' 6)))
            $script:MsgAnimFin = (Get-Date).AddSeconds($duree + 1); $script:MsgAnimA = Get-Date
            MsgNote $uid 'animA' ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
            $recette = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($anim | ConvertTo-Json -Compress)))
            $son = [string](Prop $m 'sound' '')
            $volume = $(if (-not $son -or $son -match 'Silent|silencieux') { 0 } else { 40 })
            $arg = ('-NoProfile -NonInteractive -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Recette {1} -Volume {2} -Coin droite') -f $moteur, $recette, $volume
            Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -WindowStyle Hidden
        } catch { }
    }
    $t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if (-not (MsgVal $uid 'afficheA')) { MsgNote $uid 'afficheA' $t; MsgAccuser $m 'affiche' }
    MsgNote $uid 'vuA' $t
    MsgAccuser $m 'lu'
}
function MsgMontrer($m) {
    if ([string](Prop $m 'type' '') -eq 'animation') { MsgAnimationSeule $m; return }
    $uid = [string]$m.uid
    $bloquant = [string]$m.bloquant
    $plein = ([string]$m.position -eq 'plein_ecran' -or $bloquant -ne 'non')
    $script:MsgCourant = $m; $script:MsgPlein = $plein; $script:MsgPeutFermer = ($bloquant -eq 'non')
    $ecranL = [System.Windows.SystemParameters]::PrimaryScreenWidth; $ecranH = [System.Windows.SystemParameters]::PrimaryScreenHeight
    $f = New-Object System.Windows.Window
    $f.WindowStyle = 'None'; $f.AllowsTransparency = $true; $f.Background = [System.Windows.Media.Brushes]::Transparent
    $f.Topmost = $true; $f.ShowInTaskbar = $false; $f.ResizeMode = 'NoResize'; $f.WindowStartupLocation = 'Manual'
    $f.FontFamily = (New-Object System.Windows.Media.FontFamily('Segoe UI'))
    # La carte, aux couleurs de Vision sur ce PC.
    $carte = New-Object System.Windows.Controls.Border
    $carte.Background = MsgPinceau 'Carte'; $carte.BorderBrush = MsgPinceau 'Or'; $carte.BorderThickness = 1
    $carte.CornerRadius = 14; $carte.Padding = '24,20,24,18'
    $pile = New-Object System.Windows.Controls.StackPanel
    $titre = New-Object System.Windows.Controls.TextBlock
    $titre.Text = $(if ([string]$m.title) { [string]$m.title } else { 'Vision' }); $titre.FontSize = $(if ($plein) { 32 } else { 19 })
    $titre.FontWeight = 'Bold'; $titre.Foreground = MsgPinceau 'Or'; $titre.TextWrapping = 'Wrap'
    $pile.Children.Add($titre) | Out-Null
    if ([string]$m.text) {
        $t = New-Object System.Windows.Controls.TextBlock
        $t.Text = [string]$m.text; $t.FontSize = $(if ($plein) { 22 } else { 15 }); $t.Foreground = MsgPinceau 'Texte'
        $t.TextWrapping = 'Wrap'; $t.Margin = '0,8,0,0'
        $pile.Children.Add($t) | Out-Null
    }
    $fichier = [string](Prop $m 'fichier' '')
    $hauteurMedia = $ecranH * $(if ($plein) { 0.55 } else { 0.3 })
    if ([string]$m.type -ne 'texte') {
        if (-not $fichier -or -not (Test-Path $fichier)) {
            MsgAccuser $m 'erreur' 'media'
        } elseif ([string]$m.type -eq 'image') {
            try {
                $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
                $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.UriSource = New-Object Uri($fichier); $bmp.EndInit()
                $img = New-Object System.Windows.Controls.Image
                $img.Source = $bmp; $img.MaxHeight = $hauteurMedia; $img.Margin = '0,12,0,0'; $img.Stretch = 'Uniform'
                $pile.Children.Add($img) | Out-Null
            } catch { MsgAccuser $m 'erreur' 'format' }
        } else {
            # Son et vidéo : le lecteur de WPF (absent des éditions « N » de Windows sans lecteur multimédia).
            try {
                $lect = New-Object System.Windows.Controls.MediaElement
                $lect.LoadedBehavior = 'Manual'; $lect.UnloadedBehavior = 'Stop'; $lect.Source = New-Object Uri($fichier)
                $lect.Margin = '0,12,0,0'
                if ([string]$m.type -eq 'video') { $lect.MaxHeight = $hauteurMedia } else { $lect.Height = 0 }
                $lect.Add_MediaFailed({ param($s, $e) if ($script:MsgCourant) { MsgAccuser $script:MsgCourant 'erreur' 'lecteur' } })
                $pile.Children.Add($lect) | Out-Null
                if ([string]$m.type -eq 'audio') {
                    $note = New-Object System.Windows.Controls.TextBlock
                    $note.Text = (T 'message.sonore'); $note.Foreground = MsgPinceau 'Texte2'; $note.Margin = '0,8,0,0'
                    $pile.Children.Add($note) | Out-Null
                }
                $script:MsgLecteur = $lect
                $f.Add_ContentRendered({ try { if ($script:MsgLecteur) { $script:MsgLecteur.Play() } } catch { } })
            } catch { MsgAccuser $m 'erreur' 'lecteur' }
        }
    }
    # Les boutons : « J'ai lu », ou le code parent pour un bloquant « parent ».
    $boutons = New-Object System.Windows.Controls.StackPanel
    $boutons.Orientation = 'Horizontal'; $boutons.HorizontalAlignment = 'Right'; $boutons.Margin = '0,18,0,0'
    if ($bloquant -eq 'parent') {
        $attente = New-Object System.Windows.Controls.TextBlock
        $attente.Text = (T 'message.en_attente'); $attente.Foreground = MsgPinceau 'Texte2'; $attente.FontSize = 16; $attente.Margin = '0,14,0,0'
        $pile.Children.Add($attente) | Out-Null
        # Faille 2.2-1 : le code de gestion est vérifié par Home Assistant, qui lève le message lui-même.
        $noteCode = New-Object System.Windows.Controls.TextBlock
        $noteCode.Foreground = MsgPinceau 'Texte2'; $noteCode.FontSize = 14; $noteCode.Margin = '0,6,0,0'; $noteCode.TextWrapping = 'Wrap'
        $noteCode.Visibility = 'Collapsed'
        $pile.Children.Add($noteCode) | Out-Null
        $script:MsgCodeNote = $noteCode
        $code = New-Object System.Windows.Controls.PasswordBox
        $code.Width = 160; $code.FontSize = 16; $code.Padding = '6,4,6,4'; $code.VerticalContentAlignment = 'Center'; $code.MaxLength = 32
        $code.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { MsgCodeEnvoyer } })
        $boutons.Children.Add($code) | Out-Null
        $script:MsgCode = $code
        $boutons.Children.Add((MsgBouton (T 'message.liberer') $true { MsgCodeEnvoyer })) | Out-Null
    } elseif ($bloquant -eq 'lu') {
        $boutons.Children.Add((MsgBouton (T 'message.jai_lu') $true { MsgFermer $script:MsgCourant 'lu' })) | Out-Null
    } elseif ([string](Prop $m 'lien' '') -eq 'espace' -and $null -ne (EspaceLu)) {
        # 1.121.0 : « Il y a du nouveau » (Home Assistant, annonces_personne.py) : « Regarder » ouvre la nouveauté.
        $boutons.Children.Add((MsgBouton (T 'message.plus_tard') $false { MsgFermer $script:MsgCourant 'ferme' })) | Out-Null
        $boutons.Children.Add((MsgBouton (T 'message.regarder') $true { MsgFermer $script:MsgCourant 'lu'; $script:Page = 'maison'; $script:Vue = $null; Montrer })) | Out-Null
    } else {
        $boutons.Children.Add((MsgBouton (T 'message.plus_tard') $false { MsgFermer $script:MsgCourant 'ferme' })) | Out-Null
        $boutons.Children.Add((MsgBouton (T 'message.jai_lu') $true { MsgFermer $script:MsgCourant 'lu' })) | Out-Null
    }
    $pile.Children.Add($boutons) | Out-Null
    $carte.Child = $pile
    if ($plein) {
        $fond = New-Object System.Windows.Controls.Grid
        $fond.Background = MsgPinceau 'Fond' 235
        $carte.Width = $ecranL * 0.6; $carte.HorizontalAlignment = 'Center'; $carte.VerticalAlignment = 'Center'
        $fond.Children.Add($carte) | Out-Null
        $f.Content = $fond
        $f.Left = 0; $f.Top = 0; $f.Width = $ecranL; $f.Height = $ecranH
    } else {
        $part = switch ([string]$m.taille) { 'petite' { 0.3 } 'grande' { 0.65 } default { 0.45 } }
        $zone = [System.Windows.SystemParameters]::WorkArea
        $f.Width = [Math]::Max(320, $zone.Width * $part); $f.SizeToContent = 'Height'; $f.Content = $carte
        $position = [string]$m.position
        $f.Add_SizeChanged({ param($s, $e)
            $z = [System.Windows.SystemParameters]::WorkArea; $marge = 18; $p = [string]$script:MsgCourant.position
            $x = $z.Left + ($z.Width - $s.ActualWidth) / 2; $y = $z.Top + ($z.Height - $s.ActualHeight) / 2
            if ($p -like '*gauche*') { $x = $z.Left + $marge } elseif ($p -like '*droite*') { $x = $z.Right - $s.ActualWidth - $marge }
            if ($p -like 'haut*') { $y = $z.Top + $marge } elseif ($p -like 'bas*') { $y = $z.Bottom - $s.ActualHeight - $marge }
            $s.Left = $x; $s.Top = $y })
    }
    $f.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $script:MsgPeutFermer -and $script:MsgCourant) { MsgFermer $script:MsgCourant 'ferme'; $e.Handled = $true } })
    # Un bloquant ne se ferme ni par Alt+F4 ni autrement que par ses boutons.
    $f.Add_Closing({ param($s, $e) if (-not $script:MsgPeutFermer) { $e.Cancel = $true } })
    $script:MsgFenetre = $f
    try { [System.Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($f) } catch { }
    $f.Show(); $f.Activate() | Out-Null
    if (-not (MsgVal $uid 'afficheA')) { MsgNote $uid 'afficheA' ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()); MsgAccuser $m 'affiche' }
    MsgNote $uid 'vuA' ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    MsgAnimation $m
    $son = [string](Prop $m 'sound' '')
    if ([string]$m.type -in @('texte', 'image') -and $son -and $son -notmatch 'Silent|silencieux') { try { [System.Media.SystemSounds]::Asterisk.Play() } catch { } }
    $duree = [int](Prop $m 'duree' 0)
    if ($bloquant -eq 'non' -and $duree -gt 0) {
        $script:MsgMinuteur = New-Object System.Windows.Threading.DispatcherTimer
        $script:MsgMinuteur.Interval = [TimeSpan]::FromSeconds($duree)
        $script:MsgMinuteur.Add_Tick({ if ($script:MsgCourant) { MsgFermer $script:MsgCourant 'ferme' } })
        $script:MsgMinuteur.Start()
    }
}
# Les messages non lus restent dans le menu de l'icône Vision ; un clic rouvre le premier.
$script:MsgItem = $menu.Items.Add((T 'message.menu'))
$script:MsgItem.Visible = $false
$script:MsgItem.Add_Click({
    if (-not (ModuleActif 'messages')) { return }
    $m = @(MsgListe) | Select-Object -First 1
    if ($m -and -not $script:MsgCourant) { $c = $m.PSObject.Copy(); $c.duree = 0; MsgMontrer $c }
})
$script:MsgTic = New-Object System.Windows.Threading.DispatcherTimer
$script:MsgTic.Interval = [TimeSpan]::FromSeconds(2)
$script:MsgTic.Add_Tick({
    try {
        # Module Messages coupé : rien ne s'affiche. Un message à l'écran se ferme sans accusé (ni « lu » ni
        # « fermé ») : il reste dans la file et revient, bloquant compris, si le module est réactivé.
        if (-not (ModuleActif 'messages')) {
            if ($script:MsgCourant -or $script:MsgFenetre) { MsgFermerFenetre }
            $script:MsgItem.Visible = $false
            return
        }
        $maintenant = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        # Faille 2.2-1 : l'agent marque `relance` un bloquant dont Home Assistant a refusé la levée (accusé déposé à la
        # main, limite pas encore passée) : il redevient à afficher, et sa limite repart de maintenant.
        $listeLue = Lire 'messages.json'
        foreach ($r in @(@($listeLue) | Where-Object { $_ -and [string](Prop $_ 'bloquant' '') -eq 'parent' -and (Prop $_ 'relance' '') })) {
            if ([string](MsgVal ([string]$r.uid) 'relanceVue') -ne [string]$r.relance) {
                MsgNote ([string]$r.uid) 'relanceVue' ([string]$r.relance); MsgNote ([string]$r.uid) 'fini' $false
                MsgNote ([string]$r.uid) 'afficheA' ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
            }
        }
        if ($script:MsgCourant) {
            $courant = @(@($listeLue) | Where-Object { $_ -and [string]$_.uid -eq [string]$script:MsgCourant.uid }) | Select-Object -First 1
            if ($courant) { MsgCodeRetour $courant }
        }
        foreach ($m in @(MsgListe)) {
            $aff = [double](MsgVal ([string]$m.uid) 'afficheA')
            if ([string]$m.bloquant -eq 'parent' -and (Prop $m 'libere' $false)) { MsgLever $m 'libere_parent' 'ha' }
            elseif ([string]$m.bloquant -eq 'parent' -and $aff -gt 0 -and ($maintenant - $aff) -gt ([int]$m.limite * 60)) { MsgLever $m 'libere_auto' '' }
            elseif ([string]$m.bloquant -eq 'non' -and $maintenant -gt [double]$m.expire) {
                MsgAccuser $m 'expire'
                if ($script:MsgCourant -and [string]$script:MsgCourant.uid -eq [string]$m.uid) { MsgFermerFenetre }
            }
        }
        $liste = @(MsgListe)
        $script:MsgItem.Visible = ($liste.Count -gt 0)
        $script:MsgItem.Text = (Tn 'message.non_lus' $liste.Count)
        if ($script:MsgCourant) {
            return
        }
        $a = @($liste | Where-Object { -not (MsgVal ([string]$_.uid) 'vuA') -or [string]$_.bloquant -ne 'non' })
        $m = @($a | Where-Object { [string]$_.bloquant -ne 'non' }) | Select-Object -First 1
        if (-not $m) { $m = $a | Select-Object -First 1 }
        if ($m) { MsgMontrer $m }
    } catch { }
})
$script:MsgTic.Start()

# Les réglages de ce PC, dans la fenêtre (onglet Réglages) : thème de la fenêtre et accès.
function Coche([string]$t, [bool]$etat, $action, $tag = $null) {
    $c = New-Object System.Windows.Controls.CheckBox
    $c.Content = $t; $c.IsChecked = $etat; $c.Style = $script:W.Resources['Coche']; $c.Tag = $tag
    $c.Margin = [System.Windows.Thickness]::new(0, 6, 0, 6)
    if ($action) { $c.Add_Click($action) }
    return $c
}

# Changer de thème : les couleurs sont posées à la création de la fenêtre, on la recrée donc
# au même endroit et dans le même état, sans que rien ne se ferme.
function ChangerTheme([string]$nom) {
    $rr = SvReglages; $rr.theme = $nom; SvEcrire $rr
    $script:Pal = PalEffective $rr
    $ancienne = $script:W
    $gauche = $ancienne.Left; $haut = $ancienne.Top; $etatF = $ancienne.WindowState
    CreerFenetre
    $script:W.WindowStartupLocation = 'Manual'; $script:W.Left = $gauche; $script:W.Top = $haut
    Rafraichir
    $script:W.Show(); $script:W.WindowState = $etatF; $script:W.Activate() | Out-Null
    try { $ancienne.Close() } catch { }
}

# 1.107.0 : la liste des widgets de l'écran de blocage dans les réglages. « À faire » (la carte du haut), l'heure,
# puis ceux que Home Assistant a déjà donnés à ce PC (widgets_vus.json, écrit par l'écran de blocage).
function WidgetsReglages($r) {
    $tuiles = @([pscustomobject]@{ id = 'horloge'; titre = (T 'reglages.widget_heure') })
    try {
        $chemin = Join-Path (Split-Path $script:SvFichier -Parent) 'widgets_vus.json'
        if (Test-Path $chemin) {
            foreach ($w in @([IO.File]::ReadAllText($chemin) | ConvertFrom-Json)) {
                if ([string](Prop $w 'id' '')) { $tuiles += [pscustomobject]@{ id = [string]$w.id; titre = [string](Prop $w 'titre' $w.id) } }
            }
        }
    } catch { }
    $i = 0
    $rangs = foreach ($w in $tuiles) { $k = [array]::IndexOf([string[]]@($r.wOrdre), $w.id); if ($k -lt 0) { $k = 1000 + $i }; $i++; [pscustomobject]@{ k = $k; w = $w } }
    return @($rangs | Sort-Object k | ForEach-Object { $_.w })
}
function RemplirWidgetsReglages {
    $r = SvReglages
    $script:ListeW.Children.Clear()
    $voir = {
        param($s, $e)
        $rr = SvReglages
        $id = [string]$s.Tag
        $rr.wCaches = @(@($rr.wCaches) | Where-Object { $_ -ne $id })
        if (-not $s.IsChecked) { $rr.wCaches += $id }
        SvEcrire $rr
    }
    $script:ListeW.Children.Add((Coche (T 'reglages.widget_taches') ($r.wCaches -notcontains 'taches') $voir 'taches')) | Out-Null
    $tuiles = @(WidgetsReglages $r)
    for ($i = 0; $i -lt $tuiles.Count; $i++) {
        $ligne = New-Object System.Windows.Controls.DockPanel
        if ($i -gt 0) {
            $monter = New-Object System.Windows.Controls.Button
            $monter.Content = [string][char]0x2191; $monter.Style = $script:W.Resources['Secondaire']; $monter.Tag = $i
            $monter.ToolTip = (T 'reglages.widget_monter'); $monter.Padding = [System.Windows.Thickness]::new(10, 2, 10, 2)
            $monter.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0); $monter.VerticalAlignment = 'Center'
            [System.Windows.Controls.DockPanel]::SetDock($monter, 'Right')
            $monter.Add_Click({
                param($s, $e)
                $rr = SvReglages
                $ids = @(WidgetsReglages $rr | ForEach-Object { $_.id })
                $k = [int]$s.Tag
                $x = $ids[$k - 1]; $ids[$k - 1] = $ids[$k]; $ids[$k] = $x
                $rr.wOrdre = @($ids); SvEcrire $rr
                RemplirWidgetsReglages
            })
            $ligne.Children.Add($monter) | Out-Null
        }
        $ligne.Children.Add((Coche ([string]$tuiles[$i].titre) ($r.wCaches -notcontains [string]$tuiles[$i].id) $voir ([string]$tuiles[$i].id))) | Out-Null
        $script:ListeW.Children.Add($ligne) | Out-Null
    }
}

function PageReglages() {
    $r = SvReglages
    $Contenu.Children.Add((Section (T 'reglages.theme'))) | Out-Null
    # Vingt-huit thèmes en boutons prenaient la moitié de la page : un menu qui se déroule, fermé par défaut,
    # avec la pastille de chaque thème (son fond, son accent) devant son nom.
    $carteT = Carte
    $pastille = {
        param([string]$nom)
        $pal = $script:Themes[$nom]
        $rond = New-Object System.Windows.Shapes.Ellipse
        $rond.Width = 16; $rond.Height = 16; $rond.StrokeThickness = 4; $rond.VerticalAlignment = 'Center'
        $rond.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString([string]$pal.Or))
        $rond.Stroke = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString([string]$pal.Fond))
        $cadre = New-Object System.Windows.Controls.Border
        $cadre.CornerRadius = [System.Windows.CornerRadius]::new(10); $cadre.BorderThickness = [System.Windows.Thickness]::new(1); $cadre.BorderBrush = (Pinceau 'Ligne')
        $cadre.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0); $cadre.Child = $rond; $cadre.VerticalAlignment = 'Center'
        return $cadre
    }
    $tete = New-Object System.Windows.Controls.Button
    $tete.Style = $W.Resources['Secondaire']; $tete.HorizontalAlignment = 'Left'; $tete.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $lt = Rangee
    $lt.Children.Add((& $pastille ([string]$r.theme))) | Out-Null
    $lt.Children.Add((Txt (NomTheme ([string]$r.theme)) 13 'Texte' $true)) | Out-Null
    $lt.Children.Add((Txt '▾' 13 'Texte2' $false '10,0,0,0')) | Out-Null
    $tete.Content = $lt
    $carteT.Child.Children.Add($tete) | Out-Null
    $script:ListeThemes = New-Object System.Windows.Controls.WrapPanel
    $script:ListeThemes.Visibility = 'Collapsed'; $script:ListeThemes.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $tete.Add_Click({ if ($script:ListeThemes.Visibility -eq 'Visible') { $script:ListeThemes.Visibility = 'Collapsed' } else { $script:ListeThemes.Visibility = 'Visible' } })
    foreach ($nomTheme in $script:Themes.Keys) {
        $bt = New-Object System.Windows.Controls.Button
        $bt.Style = $W.Resources['Secondaire']; $bt.Tag = $nomTheme
        $bt.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6)
        $li = Rangee
        $li.Children.Add((& $pastille ([string]$nomTheme))) | Out-Null
        $li.Children.Add((Txt (NomTheme ([string]$nomTheme)) 13 'Texte' ($r.theme -eq $nomTheme))) | Out-Null
        if ($r.theme -eq $nomTheme) { $li.Children.Add((Txt '✓' 13 'Or' $true '10,0,0,0')) | Out-Null }
        $bt.Content = $li
        $bt.Add_Click({ param($s, $e) if ((SvReglages).theme -eq [string]$s.Tag) { $script:ListeThemes.Visibility = 'Collapsed'; return }; ChangerTheme ([string]$s.Tag) })
        $script:ListeThemes.Children.Add($bt) | Out-Null
    }
    $carteT.Child.Children.Add($script:ListeThemes) | Out-Null
    # 1.86.0 : le mode sombre, la version sombre du thème choisi.
    $carteT.Child.Children.Add((Txt (T 'reglages.mode_sombre') 12 'Texte2' $false '0,4,0,6')) | Out-Null
    $modes = New-Object System.Windows.Controls.WrapPanel
    foreach ($defMode in @(@('jamais', (T 'reglages.sombre_jamais')), @('systeme', (T 'reglages.sombre_windows')), @('toujours', (T 'reglages.sombre_toujours')))) {
        $bm = New-Object System.Windows.Controls.Primitives.ToggleButton
        $bm.Content = $defMode[1]; $bm.Style = $W.Resources['Onglet']; $bm.Tag = $defMode[0]; $bm.IsChecked = ([string]$r.sombre -eq $defMode[0])
        $bm.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6)
        $bm.Add_Click({ param($s, $e) $rr = SvReglages; $rr.sombre = [string]$s.Tag; SvEcrire $rr; ChangerTheme ([string]$rr.theme) })
        $modes.Children.Add($bm) | Out-Null
    }
    $carteT.Child.Children.Add($modes) | Out-Null
    $carteT.Child.Children.Add((Txt (T 'reglages.theme_pour_fenetre') 11 'Texte2')) | Out-Null
    $Contenu.Children.Add($carteT) | Out-Null

    # 1.96.0 : le délai du compte à rebours « Fermeture dans », choisi sur ce PC (JA, 19/12).
    $Contenu.Children.Add((Section (T 'reglages.preavis'))) | Out-Null
    $carteP = Carte
    $delais = New-Object System.Windows.Controls.WrapPanel
    foreach ($m in 1, 2, 5, 10, 15, 30, 60) {
        $bp = New-Object System.Windows.Controls.Primitives.ToggleButton
        $bp.Content = (T 'reglages.preavis_min' @{ n = $m }); $bp.Style = $W.Resources['Onglet']; $bp.Tag = $m
        $bp.IsChecked = ([int]$r.preavis -eq $m); $bp.Margin = [System.Windows.Thickness]::new(0, 0, 6, 6)
        $bp.Add_Click({
            param($s, $e)
            $rr = SvReglages; $rr.preavis = [int]$s.Tag; SvEcrire $rr
            foreach ($b in $s.Parent.Children) { $b.IsChecked = ([int]$b.Tag -eq [int]$s.Tag) }
        })
        $delais.Children.Add($bp) | Out-Null
    }
    $carteP.Child.Children.Add($delais) | Out-Null
    $carteP.Child.Children.Add((Txt (T 'reglages.preavis_aide') 11 'Texte2')) | Out-Null
    $Contenu.Children.Add($carteP) | Out-Null

    # 1.107.0 : les widgets de l'écran de blocage, choisis sur ce PC comme le thème (JA, 21/12).
    $Contenu.Children.Add((Section (T 'reglages.widgets'))) | Out-Null
    $carteW = Carte
    $script:ListeW = New-Object System.Windows.Controls.StackPanel
    $carteW.Child.Children.Add($script:ListeW) | Out-Null
    $carteW.Child.Children.Add((Txt (T 'reglages.widgets_aide') 11 'Texte2')) | Out-Null
    $Contenu.Children.Add($carteW) | Out-Null
    RemplirWidgetsReglages

    $Contenu.Children.Add((Section (T 'reglages.acces'))) | Out-Null
    $carteA = Carte
    $hello = HelloDisponible
    if ($hello) {
        $carteA.Child.Children.Add((Coche (T 'reglages.hello_demander') ([bool]$r.verrou) {
            param($s, $e)
            $rr = SvReglages; $rr.verrou = [bool]$s.IsChecked; SvEcrire $rr; Rafraichir
        })) | Out-Null
        $carteA.Child.Children.Add((Txt (T 'reglages.hello_aide') 11 'Texte2' $false '0,2,0,10')) | Out-Null
    } else {
        $carteA.Child.Children.Add((Txt (T 'reglages.hello_impossible') 11 'Texte2' $false '0,2,0,10')) | Out-Null
    }
    # Le code qui libère un message bloquant ne se choisit plus ici : il se règle dans Home Assistant.
    $carteA.Child.Children.Add((Txt (T 'reglages.code_ha') 11 'Texte2' $false '0,8,0,0')) | Out-Null
    $Contenu.Children.Add($carteA) | Out-Null

}

if ($Depart) { $script:Page = $Depart; Montrer }

[System.Windows.Forms.Application]::Run()
'@
$script:TraySource = $script:TraySource.Replace('# @@LANGUE@@', (Get-LanguePreambule)).Replace('# @@TOUR@@', $script:TourSource)

function Remove-EcranDeVeille {
    <#
        1.91.0 (retour d'essai) : l'écran de veille des PC est retiré. Vision.scr et son
        marqueur quittent Windows (réessayé à chaque tour tant que Windows le
        tient ouvert) ; une fois par démarrage, les données de l'ancienne veille
        (veille.json et veille.log de la sonde) sont effacées.
    #>
    param([string]$Cible = (Join-Path $env:SystemRoot 'System32\Vision.scr'))
    if (-not $script:VeilleRestesFaits) {
        $script:VeilleRestesFaits = $true
        foreach ($nom in @('veille.json', 'veille.log')) {
            Remove-Item -LiteralPath (Join-Path $script:SondeDir $nom) -Force -ErrorAction SilentlyContinue
        }
    }
    $marque = Join-Path (Split-Path $ConfigPath -Parent) 'vision-scr.txt'
    if (-not (Test-Path -LiteralPath $Cible) -and -not (Test-Path -LiteralPath $marque)) { return }
    try {
        if (Test-Path -LiteralPath $Cible) { Remove-Item -LiteralPath $Cible -Force -ErrorAction Stop }
        Remove-Item -LiteralPath $marque -Force -ErrorAction SilentlyContinue
        $script:ScrRetraitDit = $false
        Write-Journal "Ecran de veille Vision retire de Windows (retire des PC en 1.91.0)."
    } catch {
        if (-not $script:ScrRetraitDit) {
            $script:ScrRetraitDit = $true
            Write-Journal "Ecran de veille Vision pas encore retire de Windows : $_" 'WARN'
        }
    }
}

function Write-ToastScript {
    # Dépose (ou rafraîchit) les scripts d'affichage et le logo à côté de la sonde.
    try {
        [void](Write-ScriptProtege -Chemin $script:ToastPath -Source $script:ToastSource)
        [void](Write-ScriptProtege -Chemin $script:DemandePath -Source $script:DemandeSource)
        if ($script:LogoBase64) {
            # Le logo suit l'agent : un ancien dessin resté sur le disque est remplacé.
            $octetsLogo = [Convert]::FromBase64String($script:LogoBase64)
            if ((-not (Test-Path $script:LogoPath)) -or ((Get-Item $script:LogoPath).Length -ne $octetsLogo.Length)) {
                [IO.File]::WriteAllBytes($script:LogoPath, $octetsLogo)
            }
        }
        # L'icone n'est relancee (donc la fenetre fermee) que si le script a vraiment ete reecrit.
        if (Write-ScriptProtege -Chemin $script:TrayPath -Source $script:TraySource) { $script:TrayRenouvelee = $true }
        # 1.97.0 : le moteur des animations des messages (relu à chaque lancement : pas besoin de relancer l'icône).
        [void](Write-ScriptProtege -Chemin $script:AnimMsgPath -Source $script:AnimMsgSource)
        return $true
    } catch {
        Write-Journal "Script de notification non écrit : $_" 'WARN'
        return $false
    }
}

function Test-PasDeJonction {
    <#
        Faille 2.2-1 (relecture) : un dossier où le groupe Utilisateurs écrit ne doit pas être une jonction
        (ou un lien) : SYSTEM y écrirait ou y effacerait ailleurs. Une jonction trouvée est retirée, le lien
        seul (sa cible n'est pas touchée). Rend $true quand le dossier est un vrai dossier, ou absent.
    #>
    param([string]$Chemin)
    if (-not (Test-Path -LiteralPath $Chemin)) { return $true }
    $it = Get-Item -LiteralPath $Chemin -Force
    if (-not ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $true }
    Write-Journal "Jonction trouvée à la place de $Chemin : retirée." 'WARN'
    try { [IO.Directory]::Delete($Chemin, $false) } catch { Write-Journal "Jonction non retirée : $_" 'WARN'; return $false }
    return -not (Test-Path -LiteralPath $Chemin)
}

function Grant-DossierSonde {
    <#
        Crée le dossier de la sonde et y autorise le groupe Utilisateurs.
        Le dossier parent, lui, reste fermé : c'est là qu'est le secret.
        Faille 2.2-1 (relecture) : sur le dossier lui-même, Utilisateurs lit et crée, sans pouvoir le supprimer
        (ni donc le remplacer par une jonction) ; ce qu'il contient reste modifiable comme avant.
    #>
    try {
        if (-not (Test-PasDeJonction $script:SondeDir)) { return $false }
        if (-not (Test-Path $script:SondeDir)) {
            New-Item -ItemType Directory -Path $script:SondeDir -Force | Out-Null
        }
        if (-not (Test-PasDeJonction (Join-Path $script:SondeDir 'messages'))) { return $false }
        $acl = Get-Acl $script:SondeDir
        $utilisateurs = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
        $siens = @($acl.Access | Where-Object {
            -not $_.IsInherited -and $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]) -eq $utilisateurs })
        $surDossier = @($siens | Where-Object { $_.InheritanceFlags -eq 'None' -and $_.AccessControlType -eq 'Allow' -and
            -not ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Delete) -and
            ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::CreateFiles) })
        $surContenu = @($siens | Where-Object { $_.PropagationFlags -eq 'InheritOnly' -and $_.AccessControlType -eq 'Allow' -and
            ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Modify) -eq [Security.AccessControl.FileSystemRights]::Modify })
        if ($siens.Count -ne 2 -or $surDossier.Count -ne 1 -or $surContenu.Count -ne 1) {
            $acl.PurgeAccessRules($utilisateurs)
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                $utilisateurs, 'ReadAndExecute, Write', 'None', 'None', 'Allow')))
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                $utilisateurs, 'Modify', 'ContainerInherit,ObjectInherit', 'InheritOnly', 'Allow')))
            Set-Acl -Path $script:SondeDir -AclObject $acl
            Write-Journal "Dossier de la sonde ouvert au groupe Utilisateurs (sans droit de le supprimer)."
        }
        return $true
    } catch {
        Write-Journal "Droits de la sonde non appliqués : $_" 'WARN'
        return $false
    }
}

function Get-Sondes {
    <#
        Les sondes en vie dans une session, reconnues à leur ligne de
        commande, de la plus ancienne à la plus récente. SYSTEM lit cette
        ligne pour tous les comptes : c'est la seule source qui ne ment pas
        quand le fichier de relevé, lui, est vide ou périmé.
    #>
    param([int]$Session)
    return @(
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object {
                $_.SessionId -eq $Session -and
                $_.CommandLine -like '*HAParental-session*sonde.ps1*'
            } |
            Sort-Object CreationDate
    )
}

function Stop-Sondes {
    param([object[]]$Liste)
    foreach ($s in @($Liste)) {
        try { Stop-Process -Id $s.ProcessId -Force -ErrorAction Stop }
        catch { Write-Journal "Sonde $($s.ProcessId) non arrêtée : $_" 'WARN' }
    }
}

function Start-Sonde {
    <#
        S'assure qu'UNE sonde d'inactivité tourne dans la session en cours.

        Jusqu'à l'agent 1.43.0, le script de la sonde était réécrit à chaque
        tour : Set-Content ajoute un retour à la ligne final que la source
        n'a pas, la comparaison échouait donc toujours. Chaque tour
        « renouvelait » la sonde, arrêtait l'ancienne par le numéro lu dans
        son relevé — et en lançait une autre même quand ce numéro manquait.
        Un relevé illisible un seul instant, et les sondes s'empilaient :
        320 en une journée, 9 Go de mémoire, et un fichier que plus personne
        n'arrivait à écrire tant elles se le disputaient.

        Désormais la comparaison ignore l'enveloppe du fichier, les sondes
        se reconnaissent à leur ligne de commande, et on n'en lance une que
        s'il n'y en a aucune. La sonde tient en plus un verrou nommé : même
        lancée deux fois, elle ne tourne qu'une fois.
    #>
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }

    if (-not (Grant-DossierSonde)) { return }

    # Le script d'abord, la relance ensuite : une sonde d'une ancienne
    # version ne doit pas tourner jusqu'à la fermeture de session.
    $renouvelee = $false
    try {
        $renouvelee = Write-ScriptProtege -Chemin $script:SondePath -Source $script:SondeSource
    } catch {
        Write-Journal "Sonde non écrite : $_" 'WARN'
        return
    }

    # @( ) indispensable : une fonction deroule le tableau qu'elle rend, et
    # sous StrictMode .Count sur un objet seul ou sur $null leve. C'est ce
    # qui a tue l'agent 1.44.0 au premier tour.
    $vivantes = @(Get-Sondes -Session $session.Id)
    if ($renouvelee -and $vivantes.Count -gt 0) {
        # Elles exécutent l'ancien script : toutes dehors.
        Stop-Sondes $vivantes
        Write-Journal "Sonde renouvelée : $($vivantes.Count) ancienne(s) arrêtée(s)."
        $vivantes = @()
    }
    if ($vivantes.Count -gt 1) {
        # On garde la plus récente ; les autres n'ont rien à faire là.
        Stop-Sondes $vivantes[0..($vivantes.Count - 2)]
        Write-Journal "Sondes en double : $($vivantes.Count - 1) arrêtée(s)." 'WARN'
        $vivantes = @($vivantes[-1])
    }
    if ($vivantes.Count -eq 1) {
        # Vivante mais muette depuis deux minutes : bloquée, on la remplace.
        $age = 9999
        if (Test-Path $script:IdlePath) {
            $age = [int]((Get-Date) - (Get-Item $script:IdlePath).LastWriteTime).TotalSeconds
        }
        if ($age -lt 120) { return }
        Stop-Sondes $vivantes
        Write-Journal "Sonde muette depuis $age s : relancée." 'WARN'
    }

    $ligne = ('powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Sortie "{1}"') -f `
              $script:SondePath, $script:IdlePath
    if ([Wts]::RunAsUser($session.Id, $ligne)) {
        Write-Journal "Sonde d'inactivité lancée dans la session $($session.Id)."
    } else {
        Write-Journal "Sonde d'inactivité impossible à lancer." 'WARN'
    }
}

function Get-SondesSon {
    # Les sondes « niveau sonore » en vie dans une session (ligne de commande : son.ps1, pas sonde.ps1).
    param([int]$Session)
    return @(
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.SessionId -eq $Session -and $_.CommandLine -like '*HAParental-session\son.ps1*' } |
            Sort-Object CreationDate
    )
}

function Stop-SondesSon {
    param([object[]]$Liste)
    foreach ($s in @($Liste)) {
        try { Stop-Process -Id $s.ProcessId -Force -ErrorAction Stop }
        catch { Write-Journal "Sonde son $($s.ProcessId) non arrêtée : $_" 'WARN' }
    }
}

function Start-SondeSon {
    <#
        S'assure qu'UNE sonde « niveau sonore » tourne dans la session en cours (mêmes règles que Start-Sonde :
        le script est renouvelé s'il change, une seule sonde par session, relancée si elle se tait deux minutes).
        Une session verrouillée reste « active » pour Windows : la sonde continue de mesurer. Une session
        déconnectée (plage « Verrouiller la session ») garde ses processus, mais une sonde ne peut pas y être lancée.
    #>
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }
    if (-not (Grant-DossierSonde)) { return }
    $renouvelee = $false
    try {
        $renouvelee = Write-ScriptProtege -Chemin $script:SonPath -Source $script:SonSource
        # 1.95.0 : l'animation « trop de bruit », que la sonde lance (pas besoin de relancer la sonde).
        [void](Write-ScriptProtege -Chemin $script:AnimPath -Source $script:AnimSource)
    } catch { Write-Journal "Sonde son non écrite : $_" 'WARN'; return }
    $vivantes = @(Get-SondesSon -Session $session.Id)
    if ($renouvelee -and $vivantes.Count -gt 0) { Stop-SondesSon $vivantes; $vivantes = @() }
    if ($vivantes.Count -gt 1) { Stop-SondesSon $vivantes[0..($vivantes.Count - 2)]; $vivantes = @($vivantes[-1]) }
    if ($vivantes.Count -eq 1) {
        $age = 9999
        if (Test-Path $script:SonSortiePath) { $age = [int]((Get-Date) - (Get-Item $script:SonSortiePath).LastWriteTime).TotalSeconds }
        if ($age -lt 120) { return }
        Stop-SondesSon $vivantes
        Write-Journal "Sonde son muette depuis $age s : relancée." 'WARN'
    }
    $ligne = ('powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Sortie "{1}" -Reglages "{2}"') -f `
              $script:SonPath, $script:SonSortiePath, $script:SonReglagesPath
    if ([Wts]::RunAsUser($session.Id, $ligne)) { Write-Journal "Sonde niveau sonore lancée dans la session $($session.Id)." }
    else { Write-Journal "Sonde niveau sonore impossible à lancer." 'WARN' }
}

function Sync-Son {
    <#
        Le bloc « son » du relevé (Home Assistant 2.5.12.3) : « actif » lance ou arrête la sonde ; les réglages
        (seuil du moment, sensibilité, calibration, plages) lui sont déposés dans un fichier qu'elle relit toutes
        les 10 s. Sans bloc, ou « actif: false » : la sonde est arrêtée et ses fichiers effacés.
    #>
    param($Decision)
    $bloc = $null
    if ($null -ne $Decision -and $Decision.PSObject.Properties['son']) { $bloc = $Decision.son }
    $voulu = ($null -ne $bloc -and [bool](Get-PropOrDefault $bloc 'actif' $false))
    if (-not $voulu) {
        if ($script:SonVoulu) {
            $session = Get-SessionConsole
            if ($null -ne $session) { Stop-SondesSon @(Get-SondesSon -Session $session.Id) }
            Remove-Item -LiteralPath $script:SonReglagesPath, $script:SonSortiePath -Force -ErrorAction SilentlyContinue
            Write-Journal 'Niveau sonore : mesure arrêtée (Home Assistant).'
        }
        $script:SonVoulu = $false; $script:SonReglagesJson = ''
        return
    }
    $plages = @()
    if ($bloc.PSObject.Properties['plages'] -and $null -ne $bloc.plages) {
        $plages = @(@($bloc.plages) | ForEach-Object { @{ debut = [string]$_.debut; fin = [string]$_.fin } })
    }
    # 1.95.0 : l'animation « trop de bruit » (Home Assistant 2.5.12.29), avec ses textes dans la langue de la session.
    $animation = $null
    $a = Get-PropOrDefault $bloc 'animation' $null
    if ($null -ne $a) {
        $animation = @{
            actif   = [bool](Get-PropOrDefault $a 'actif' $false)
            son     = [bool](Get-PropOrDefault $a 'son' $true)
            volume  = [int](Get-PropOrDefault $a 'volume' 40)
            repos_s = [int](Get-PropOrDefault $a 'repos_s' 60)
            titre   = (T 'son.anim_titre')
            texte   = (T 'son.anim_texte')
        }
    }
    $reglages = @{
        seuil_db       = [double](Get-PropOrDefault $bloc 'seuil_db' 75)
        sensibilite_s  = [double](Get-PropOrDefault $bloc 'sensibilite_s' 3)
        calibration_db = [double](Get-PropOrDefault $bloc 'calibration_db' 0)
        micro_fige_s   = [double](Get-PropOrDefault $bloc 'micro_fige_s' 10)
        micro_plancher_dbfs = [double](Get-PropOrDefault $bloc 'micro_plancher_dbfs' -90)
        micros_exclus  = @(@(Get-PropOrDefault $bloc 'micros_exclus' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ })
        plages         = $plages
        animation      = $animation
    } | ConvertTo-Json -Compress -Depth 4
    if ($reglages -ne $script:SonReglagesJson) {
        try {
            if (Grant-DossierSonde) {
                Set-Content -Path "$($script:SonReglagesPath).tmp" -Value $reglages -Encoding UTF8
                Move-Item -LiteralPath "$($script:SonReglagesPath).tmp" -Destination $script:SonReglagesPath -Force
                $script:SonReglagesJson = $reglages
            }
        } catch { Write-Journal "Réglages du niveau sonore non écrits : $_" 'WARN' }
    }
    if (-not $script:SonVoulu) { Write-Journal ("Niveau sonore : mesure demandée par Home Assistant (seuil " + (Get-PropOrDefault $bloc 'seuil_db' 75) + ").") }
    $script:SonVoulu = $true
    Start-SondeSon
}

function Get-ReleveSon {
    # Ce que la sonde « niveau sonore » a écrit (frais de moins de 60 s) : des nombres seulement.
    if (-not (Test-Path $script:SonSortiePath)) { return $null }
    try {
        $age = ((Get-Date) - (Get-Item $script:SonSortiePath).LastWriteTime).TotalSeconds
        if ($age -ge 60) { return $null }
        $lu = Get-Content $script:SonSortiePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $son = @{}
        foreach ($cle in @('niveau', 'maximum', 'pic10', 'instant', 'micros', 'micros_actifs')) {
            if ($lu.PSObject.Properties[$cle] -and $null -ne $lu.$cle) { $son[$cle] = [double]$lu.$cle }
        }
        if ($lu.PSObject.Properties['micros_liste'] -and $null -ne $lu.micros_liste) {
            $son['micros_liste'] = @(@($lu.micros_liste) | ForEach-Object { [string]$_ })
        }
        if ($lu.PSObject.Properties['micros_detail'] -and $null -ne $lu.micros_detail) {
            # 1.93.5 : niveau et etat de chaque micro (des nombres et des noms, rien d'autre).
            $son['micros_detail'] = @(@($lu.micros_detail) | ForEach-Object {
                $d = @{ nom = [string]$_.nom; etat = [string]$_.etat }
                if ($_.PSObject.Properties['niveau'] -and $null -ne $_.niveau) { $d.niveau = [double]$_.niveau }
                $d
            })
        }
        $dep = @()
        if ($lu.PSObject.Properties['depassements'] -and $null -ne $lu.depassements) {
            $dep = @(@($lu.depassements) | ForEach-Object { @{ ts = [long]$_.ts; db = [double]$_.db } })
        }
        $son['depassements'] = $dep
        return $son
    } catch { return $null }
}

function Get-Releve {
    <#
        Ce que la sonde a constaté dans la session de l'utilisateur :
        inactivité, programme au premier plan, programmes ouverts.
        La sonde fait foi ; WTSINFO ne sert que de repli très approximatif.
    #>
    $vide = @{ idle = $null; premier = ''; ouverts = @(); langue = ''; formats = '' }
    if (-not (Test-Path $script:IdlePath)) { return $vide }
    try {
        $age = ((Get-Date) - (Get-Item $script:IdlePath).LastWriteTime).TotalSeconds
        if ($age -ge 60) { return $vide }
        $lu = Get-Content $script:IdlePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $inactif = $null
        if ($null -ne $lu.idle -and $lu.idle -ge 0) {
            $inactif = [int]([double]$lu.idle + $age)
        }
        $premier = ''
        if ($lu.PSObject.Properties['premier']) { $premier = [string]$lu.premier }
        $ouverts = @()
        if ($lu.PSObject.Properties['ouverts']) { $ouverts = @($lu.ouverts) }
        $langue = ''; $formats = ''
        if ($lu.PSObject.Properties['langue']) { $langue = [string]$lu.langue }
        if ($lu.PSObject.Properties['formats']) { $formats = [string]$lu.formats }
        return @{ idle = $inactif; premier = $premier; ouverts = $ouverts; langue = $langue; formats = $formats }
    } catch {
        return $vide
    }
}

function Get-Inactivite {
    # Gardée pour la lisibilité des appels qui ne veulent que l'inactivité.
    return (Get-Releve).idle
}

# Infrastructure au service d'autres sites : elle ne se decide jamais et
# reviendrait indefiniment sous d'autres noms. Home Assistant tient la liste
# de reference (BRUIT_SITES) ; celle-ci evite simplement de la transmettre.
$script:BruitDns = @(
    'in-addr\.arpa', 'ip6\.arpa', '\.local$', '^wpad', '^_', 'mshome\.net$',
    'msftconnecttest', 'msftncsi', 'windowsupdate', 'update\.microsoft',
    '\.windows\.net$', '\.windowsazure\.', 'edge\.microsoft', 'msedge\.net$',
    'telemetry', 'crashpad', 'ocsp\.', 'crl\.', 'pki\.', 'msocsp\.com$',
    'lencr\.org$', 'letsencrypt\.org$', 'digicert\.com$', 'sectigo\.com$',
    'globalsign\.com$', 'usertrust\.com$', 'amazontrust\.com$',
    'akamaiedge', 'akamaized', 'akamai\.net$', 'edgekey\.net$',
    'edgesuite\.net$', 'cloudfront\.net$', 'fastly\.net$', 'fastlylb\.net$',
    'azureedge\.net$', 'azurefd\.net$', 'trafficmanager\.net$',
    'amazonaws\.com$', 'cdn77\.org$', 'llnwd\.net$', 'cachefly\.net$',
    'jsdelivr\.net$', 'unpkg\.com$', 'gvt1\.com$', 'gvt2\.com$',
    'gstatic\.com$', 'googleapis\.com$', 'googleusercontent\.com$',
    'google-analytics\.com$', 'googletagmanager\.com$', 'doubleclick\.net$',
    'scorecardresearch\.com$', 'app-measurement\.com$', 'crashlytics\.com$',
    'exp-tas\.com$', 'omtrdc\.net$', 'demdex\.net$',
    'hcaptcha\.com$', 'recaptcha\.net$', 'arkoselabs\.com$',
    'perimeterx\.net$', 'datadome\.co$',
    'ntp\.', 'time\.windows', 'root-servers\.net$'
) -join '|'

function Get-SitesConsultes {
    <#
        Les domaines que Windows a résolus récemment. C'est la trace la plus
        simple et la moins intrusive de ce qui a été consulté : on obtient
        des **domaines**, jamais des pages.

        Cela suppose que le DNS chiffré des navigateurs reste désactivé —
        c'est déjà ce que fait Disable-DnsChiffre pour que le fichier hosts
        serve à quelque chose. Sans cela, Chrome résout lui-même et Windows
        ne voit rien passer.
    #>
    try {
        # Une entree resolue en 0.0.0.0, c'est **nous** : Windows charge le
        # fichier hosts dans son cache DNS, et nos milliers de blocages en
        # ressortaient comme autant de sites « consultes ». La liste de la
        # maison s'est retrouvee noyee sous des domaines que personne n'a
        # jamais ouverts. On ne garde donc que ce qui a vraiment resolu.
        $noms = Get-DnsClientCache -ErrorAction Stop |
            Where-Object {
                $_.Type -in 1, 5 -and $_.Entry -and
                ([string]$_.Data) -ne '0.0.0.0' -and ([string]$_.Data) -ne '::'
            } |
            ForEach-Object { $_.Entry.ToLowerInvariant().TrimEnd('.') } |
            Where-Object { $_ -like '*.*' -and $_ -notmatch $script:BruitDns } |
            Sort-Object -Unique
        # Pas de troncature ici. Elle etait faite apres un tri alphabetique,
        # donc les memes soixante noms passaient a chaque tour et tout ce qui
        # venait apres « g » etait invisible pour toujours -- y compris pour
        # Sync-Hosts, qui s'en sert pour etendre un blocage aux
        # sous-domaines. Le choix de ce qu'on remonte se fait ailleurs, et
        # il tourne.
        return @($noms | Select-Object -First 400)
    } catch {
        return @()
    }
}

function Select-ARemonter {
    <#
        Ce qu'on envoie a Home Assistant ce tour-ci.

        Le cache peut contenir plus de noms qu'il n'est raisonnable d'envoyer
        toutes les vingt secondes. On choisit donc -- mais on choisit en
        tournant, jamais par ordre alphabetique : ce qu'on n'a jamais remonte
        passe en premier, puis ce qu'on a remonte il y a le plus longtemps.

        Un domaine nouveau part donc au tour suivant, quelle que soit sa
        premiere lettre, et aucun ne reste invisible.
    #>
    param([string[]]$Noms, [int]$Plafond = 120)

    $maintenant = (Get-Date).Ticks
    $classes = foreach ($nom in $Noms) {
        [pscustomobject]@{
            Nom = $nom
            Vu  = if ($script:VusEnvoyes.ContainsKey($nom)) {
                      $script:VusEnvoyes[$nom]
                  } else { 0 }
        }
    }
    $choisis = @($classes | Sort-Object Vu | Select-Object -First $Plafond)
    foreach ($c in $choisis) { $script:VusEnvoyes[$c.Nom] = $maintenant }

    # La memoire ne doit pas enfler indefiniment : on oublie ce qui n'est
    # plus dans le cache, il repartira comme neuf s'il revient.
    $vivants = @{}
    foreach ($nom in $Noms) {
        if ($script:VusEnvoyes.ContainsKey($nom)) {
            $vivants[$nom] = $script:VusEnvoyes[$nom]
        }
    }
    $script:VusEnvoyes = $vivants

    return @($choisis | ForEach-Object { $_.Nom })
}

function Get-Signatures {
    <#
        Qui a signe ce programme, et d'ou il tourne.

        Il n'existe aucune liste telechargeable qui dise si un logiciel est
        de confiance. Ce qui existe, et que Windows porte deja, c'est la
        signature Authenticode : un editeur a engage son certificat sur ce
        fichier, ou personne ne l'a fait. C'est le premier filtre qu'utilise
        n'importe quel antivirus, et il ne coute rien.

        L'emplacement compte autant. Un programme installe vit dans Program
        Files ; un programme telecharge et lance sans installation vit dans
        Telechargements, %TEMP% ou AppData. Le second n'est pas coupable,
        mais c'est exactement la forme de ce qu'on lance sans y penser.

        On ne verifie qu'une fois par programme : lire un certificat coute
        cher, et une signature ne change pas entre deux tours.
    #>
    param([string[]]$Noms)

    $sortie = @{}
    foreach ($nom in ($Noms | Sort-Object -Unique)) {
        if (-not $nom) { continue }
        if ($script:Signatures.ContainsKey($nom)) {
            $sortie[$nom] = $script:Signatures[$nom]
            continue
        }
        $fiche = @{ signataire = ''; statut = 'inconnu'; ou = ''; empreinte = '' }
        try {
            $processus = Get-Process -Name $nom -ErrorAction SilentlyContinue |
                Select-Object -First 1
            $chemin = if ($processus) { $processus.Path } else { '' }
            if ($chemin) {
                $fiche.ou = Get-Emplacement -Chemin $chemin
                $sig = Get-AuthenticodeSignature -FilePath $chemin -ErrorAction Stop
                $fiche.statut = [string]$sig.Status
                if ($sig.SignerCertificate) {
                    # « CN=Valve Corp., O=Valve Corp., L=Bellevue... » : on
                    # ne garde que le nom commun, le reste est du bruit.
                    $sujet = [string]$sig.SignerCertificate.Subject
                    $cn = ($sujet -split ',' | Where-Object { $_.Trim() -like 'CN=*' } |
                        Select-Object -First 1)
                    if ($cn) { $fiche.signataire = ($cn -replace '^\s*CN=', '').Trim('"', ' ') }
                }
                # L'empreinte, pour qui veut demander a VirusTotal. Le
                # fichier lui-meme ne sort jamais de la machine ; et
                # au-dela d'une certaine taille on ne le lit meme pas,
                # lire deux giga-octets bloquerait le disque pour rien.
                $info = Get-Item -LiteralPath $chemin -ErrorAction SilentlyContinue
                if ($info -and $info.Length -lt ($script:EmpreinteMaxMo * 1MB)) {
                    $h = Get-FileHash -LiteralPath $chemin -Algorithm SHA256 `
                        -ErrorAction SilentlyContinue
                    if ($h) { $fiche.empreinte = $h.Hash.ToLowerInvariant() }
                }
            }
        } catch {
            $fiche.statut = 'illisible'
        }
        $script:Signatures[$nom] = $fiche
        $sortie[$nom] = $fiche
    }
    return $sortie
}

function Get-Emplacement {
    <#
        Ou vit ce fichier, dit en un mot. Program Files, Windows, ou l'un
        des endroits d'ou l'on lance sans installer.
    #>
    param([string]$Chemin)
    $bas = $Chemin.ToLowerInvariant()
    foreach ($cas in @(
        @{ Motif = '\\windows\\';        Mot = 'Windows' },
        @{ Motif = '\\program files';    Mot = 'Program Files' },
        @{ Motif = '\\programdata\\';    Mot = 'ProgramData' },
        @{ Motif = '\\downloads\\';      Mot = 'Telechargements' },
        @{ Motif = '\\telechargements\\'; Mot = 'Telechargements' },
        @{ Motif = '\\temp\\';           Mot = 'TEMP' },
        @{ Motif = '\\appdata\\';        Mot = 'AppData' },
        @{ Motif = '\\users\\public\\';  Mot = 'Public' }
    )) {
        if ($bas -match $cas.Motif) { return $cas.Mot }
    }
    return 'ailleurs'
}

function Get-Origines {
    <#
        Quel programme parlait a ce domaine.

        Le cache DNS ne porte aucune trace du demandeur : il dit qu'un nom a
        ete resolu, pas par qui. On croise donc deux vues de la meme
        seconde -- le cache donne nom -> adresse, les connexions TCP
        donnent adresse -> processus.

        Ce que cela ne voit pas, et il faut le savoir : une connexion plus
        courte que l'intervalle entre deux tours, et tout ce qui passe en
        QUIC, ou Windows ne publie pas l'adresse distante. On ne pretend
        donc pas dire l'origine de tout -- on dit celle qu'on a vue.

        Neuf fois sur dix la reponse sera le navigateur, et c'est sans
        interet. La dixieme -- un programme qu'on ne connait pas qui parle
        a un domaine qu'on ne connait pas -- est exactement ce qu'on
        cherchait.
    #>
    $origines = @{}
    try {
        $parIp = @{}
        foreach ($entree in (Get-DnsClientCache -ErrorAction Stop)) {
            if ($entree.Type -ne 1 -and $entree.Type -ne 28) { continue }
            $adresse = [string]$entree.Data
            if (-not $adresse -or $adresse -eq '0.0.0.0' -or $adresse -eq '::') {
                continue
            }
            $nom = ([string]$entree.Entry).ToLowerInvariant().TrimEnd('.')
            if (-not $nom -or $nom -notlike '*.*') { continue }
            if ($nom -match $script:BruitDns) { continue }
            $parIp[$adresse] = $nom
        }
        if ($parIp.Count -eq 0) { return $origines }

        $vus = @{}
        foreach ($lien in (Get-NetTCPConnection -State Established -ErrorAction Stop)) {
            $distante = [string]$lien.RemoteAddress
            if (-not $parIp.ContainsKey($distante)) { continue }
            $identifiant = [int]$lien.OwningProcess
            if (-not $vus.ContainsKey($identifiant)) {
                $processus = Get-Process -Id $identifiant -ErrorAction SilentlyContinue
                $vus[$identifiant] = if ($processus) {
                    $processus.ProcessName.ToLowerInvariant()
                } else { '' }
            }
            $programme = $vus[$identifiant]
            if (-not $programme) { continue }
            $domaine = $parIp[$distante]
            if (-not $origines.ContainsKey($domaine)) { $origines[$domaine] = @() }
            if ($origines[$domaine] -notcontains $programme) {
                $origines[$domaine] += $programme
            }
        }
    } catch {
        Write-Journal "Origines indisponibles : $_" 'WARN'
    }
    return $origines
}

function Test-SessionAdministrateur {
    <#
        Un enfant administrateur peut arrêter la tâche planifiée et se
        libérer : tout le reste ne tient que si le compte est standard.
        On le signale à Home Assistant plutôt que de faire semblant.

        Le nom du groupe est localisé (« Administrateurs », « Administrators »)
        d'où le passage par le SID.
    #>
    $session = Get-SessionConsole
    if ($null -eq $session) { return $null }
    $nom = [string](Get-PropOrDefault $session 'User' '')
    if (-not $nom) { return $null }
    try {
        $groupe = Get-LocalGroup -SID 'S-1-5-32-544' -ErrorAction Stop
        foreach ($membre in Get-LocalGroupMember -Group $groupe.Name -ErrorAction Stop) {
            if ((($membre.Name -split '\\')[-1]) -ieq $nom) { return $true }
        }
        return $false
    } catch {
        return $null
    }
}

function Show-Toast {
    <#
        Affiche une notification Windows dans la session de l'utilisateur.
        Renvoie $false si Windows n'a pas voulu : l'appelant se rabat alors
        sur la boîte de dialogue.
    #>
    param(
        [string]$Texte,
        [string]$Titre,
        [bool]$Long = $false,
        [string]$Son = 'Notification.Default',
        [bool]$Repete = $false,
        $Demande = $null
    )

    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return $false }
    if (-not (Grant-DossierSonde)) { return $false }
    if (-not (Write-ToastScript)) { return $false }

    $charge = @{
        aumid   = $script:Aumid
        appname = 'Vision'
        lieu    = $script:Lieu
        title   = $Titre
        text    = $Texte
        long    = $Long
        sound   = $Son
        loop    = $Repete
        logo    = $script:LogoPath
        bouton_demander = (T 'toast.demander_acces')
        bouton_fermer   = (T 'toast.fermer')
    }
    if ($Demande) { $charge.demande = $Demande }
    $charge = $charge | ConvertTo-Json -Compress -Depth 4
    $encode = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($charge))

    # powershell.exe et non pwsh : seul Windows PowerShell 5.1 sait parler
    # à WinRT, où vivent les notifications.
    $ligne = ('powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Payload {1}') -f $script:ToastPath, $encode

    try {
        return [Wts]::RunAsUser($session.Id, $ligne)
    } catch {
        Write-Journal "Notification impossible : $_" 'WARN'
        return $false
    }
}

function Send-Message {
    <#
        Affiche un message par-dessus ce que fait l'utilisateur. Il se ferme
        de lui-même : personne ne reste bloqué devant une boîte de dialogue.
    #>
    param(
        [string]$Texte,
        [string]$Titre = 'Vision',
        [int]$Secondes = 30,
        [bool]$Urgent = $false,
        [string]$Son = 'Notification.Default',
        [bool]$Repete = $false,
        $Demande = $null
    )

    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) {
        Write-Journal "Message non affiché (aucune session active) : $Texte" 'WARN'
        return $false
    }

    # Par défaut une notification Windows, discrète et conservée dans le
    # centre de notifications. Un message urgent passe par-dessus tout.
    if (-not $Urgent) {
        if (Show-Toast -Texte $Texte -Titre $Titre -Son $Son -Repete $Repete -Demande $Demande) {
            Write-Journal "Notification affichée : $Texte"
            return $true
        }
        Write-Journal "Notification refusée par Windows, repli sur la boîte." 'WARN'
    }

    [Wts]::Message($session.Id, $Titre, $Texte, $Secondes)
    Write-Journal "Message affiché : $Texte"
    return $true
}

function Send-Avertissement {
    param([string]$Texte)
    [void](Send-Message -Texte $Texte -Titre 'Vision')
}

function Stop-LogicielsInterdits {
    param([string[]]$Noms)
    if (-not $Noms -or $Noms.Count -eq 0) { return }
    $cibles = $Noms | ForEach-Object {
        ($_ -replace '\.exe$', '').Trim().ToLowerInvariant()
    } | Where-Object { $_ }
    if (-not $cibles) { return }

    foreach ($processus in (Get-Process -ErrorAction SilentlyContinue)) {
        if ($cibles -contains $processus.ProcessName.ToLowerInvariant()) {
            try {
                Stop-Process -Id $processus.Id -Force -ErrorAction Stop
                Write-Journal "Logiciel interdit fermé : $($processus.ProcessName)."
            } catch {
                Write-Journal "Impossible de fermer $($processus.ProcessName) : $_" 'WARN'
            }
        }
    }
}

function Test-Interdit {
    # Ce nom est-il dans la liste du moment ?
    param([string]$Nom)
    $nom = ($Nom -replace '\.exe$', '').Trim().ToLowerInvariant()
    if (-not $nom) { return $false }
    foreach ($interdit in $script:AppsInterdites) {
        if (($interdit -replace '\.exe$', '').Trim().ToLowerInvariant() -eq $nom) {
            return $true
        }
    }
    return $false
}

function Deny-Lancement {
    <#
        Un logiciel interdit vient de démarrer : on le referme tout de suite
        et on le dit.

        Le dire est la moitié du travail. Une fenêtre qui disparaît sans un
        mot passe pour une panne — l'enfant relance, croit à un bug, appelle
        au secours. Une phrase, et il sait que ce n'est pas cassé : c'est
        fermé. Un blocage compris se discute ; un blocage muet s'use.

        Un même logiciel ouvre souvent quatre processus d'un coup. On ne
        prévient qu'une fois par logiciel et par période : la règle se dit,
        elle ne se martèle pas.
    #>
    param([string]$Nom, [int]$Identifiant)

    if (-not (Test-Interdit -Nom $Nom)) { return }

    $court = ($Nom -replace '\.exe$', '').Trim()
    if ($Identifiant -gt 0) {
        try {
            Stop-Process -Id $Identifiant -Force -ErrorAction Stop
            Write-Journal "Lancement refusé : $court (PID $Identifiant)."
        } catch {
            Write-Journal "Lancement de $court non refusé : $_" 'WARN'
        }
    }
    # Ses compagnons partis en même temps, sous un autre nom de la liste.
    Stop-LogicielsInterdits -Noms $script:AppsInterdites

    $cle = $court.ToLowerInvariant()
    $depuis = $script:AlerteAppRepos + 1
    if ($script:AlerteApp.ContainsKey($cle)) {
        $depuis = ((Get-Date) - $script:AlerteApp[$cle]).TotalSeconds
    }
    if ($depuis -gt $script:AlerteAppRepos) {
        $script:AlerteApp[$cle] = Get-Date
        $joli = $court.Substring(0, 1).ToUpperInvariant() + $court.Substring(1)
        $pourquoi = Get-Raison -Nom $court
        Add-Recent -Genre 'apps' -Nom $joli -Raison $pourquoi
        $phrase = (T 'agent.pas_accessible' @{ nom = $joli })
        if ($pourquoi) { $phrase = (T 'commun.nom_valeur' @{ nom = $joli; valeur = $pourquoi }) }
        # Module Demandes coupé : ni bouton « Demander l'accès » ni invitation à le faire.
        $demande = $null; $suite = ''
        if (Module-Actif 'demandes') {
            $demande = @{ genre = 'apps'; nom = $court; libelle = $joli }
            $suite = (T 'agent.tu_peux_demander')
        }
        [void](Send-Message -Texte "$phrase$suite" `
            -Titre 'Vision' -Secondes 8 -Son '' -Demande $demande)
    }
}

function Start-VeilleApps {
    <#
        Windows annonce chaque démarrage de processus. On écoute cette
        annonce au lieu de faire le tour des processus : le logiciel
        interdit est refermé dans la seconde de son lancement, pas au
        prochain balayage.

        Deux abonnements possibles, essayés dans cet ordre. Le premier,
        Win32_ProcessStartTrace, est immédiat mais exige les droits
        d'administrateur — l'agent les a, un test lancé à la main ne les a
        pas, et c'est la seule raison pour laquelle le second existe :
        __InstanceCreationEvent est ouvert à tous et arrive avec au plus une
        seconde de retard. Mieux vaut une seconde qu'un balayage.

        Si les deux échouent, on le dit et on retombe sur le balayage, qui
        se resserre alors pour compenser.
    #>
    if ($script:VeilleActive) { return }
    $essais = @(
        @{ Forme = 'trace'
           Query = 'SELECT * FROM Win32_ProcessStartTrace' },
        @{ Forme = 'instance'
           Query = ("SELECT * FROM __InstanceCreationEvent WITHIN 1 " +
                    "WHERE TargetInstance ISA 'Win32_Process'") }
    )
    foreach ($essai in $essais) {
        try {
            Register-CimIndicationEvent -Query $essai.Query `
                -SourceIdentifier $script:VeilleApps -ErrorAction Stop | Out-Null
            $script:VeilleActive = $true
            $script:VeilleForme = $essai.Forme
            Write-Journal "Veille des lancements active ($($essai.Forme))."
            return
        } catch {
            Write-Journal "Veille des lancements ($($essai.Forme)) refusée : $_" 'WARN'
        }
    }
    $script:VeilleActive = $false
    Write-Journal "Veille des lancements indisponible : balayage seul." 'WARN'
}

function Read-Lancement {
    # Les deux abonnements ne rangent pas le nom au même endroit.
    param($Annonce)
    $depart = $Annonce.SourceEventArgs.NewEvent
    if ($script:VeilleForme -eq 'instance') {
        $cible = $depart.TargetInstance
        return @{ Nom = [string]$cible.Name; Id = [int]$cible.ProcessId }
    }
    return @{ Nom = [string]$depart.ProcessName; Id = [int]$depart.ProcessID }
}

function Start-Tray {
    <#
        Lance l'icône de zone de notification dans la session de l'utilisateur.
        Le verrou du script garantit une seule instance ; quand le script a
        changé, on arrête l'ancienne pour que la nouvelle prenne la place.
    #>
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }
    if (-not (Grant-DossierSonde)) { return }
    if (-not (Write-ToastScript)) { return }
    # Un confort : quoi qu'il arrive ici, la fenêtre de l'utilisateur doit démarrer.
    if ($script:TrayRenouvelee) {
        $script:TrayRenouvelee = $false
        Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and $_.CommandLine -like '*tray.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    $ligne = ('powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Dossier "{1}"') -f $script:TrayPath, $script:SondeDir
    try { [void][Wts]::RunAsUser($session.Id, $ligne) } catch { }
}

function Write-EtatSonde {
    # Ce que l'icône affiche dans son menu : ouvert ou fermé, et jusqu'à quand.
    param($Decision)
    try {
        $ferme = ($null -ne $Decision -and $Decision.action -eq 'lock')
        $texte = (T 'etat.acces_ouvert')
        if ($ferme) {
            $texte = [string](Get-PropOrDefault $Decision 'message' (T 'etat.acces_ferme'))
        } elseif ($null -ne $Decision -and (Get-PropOrDefault $Decision 'warn' 0) -gt 0) {
            $texte = [string](Get-PropOrDefault $Decision 'message' (T 'etat.acces_ouvert'))
        }
        # « modules » : la fenêtre masque ce qui est coupé ($null = tout actif, comme le serveur ancien).
        # « soutien », « decideur » : le merci ou le lien de soutien dans le menu de l'icône, le clin d'œil de la veille.
        @{ ferme = $ferme; texte = $texte; lieu = $script:Lieu; modules = $script:Modules; soutien = $script:Soutien; decideur = $script:EstParent
           # 1.128.0 : les onglets de la fenêtre, choisis dans Home Assistant.
           fenetre = $script:Fenetre } | ConvertTo-Json -Compress -Depth 6 |
            Set-Content -Path $script:EtatSondePath -Encoding UTF8
    } catch { }
}

function Read-Raisons {
    # Home Assistant dit pourquoi chaque nom est fermé : `motifs` (textes) et
    # `raisons` (nom → index). On garde une table nom → texte.
    param($Decision)
    $table = @{}; $codes = @{}
    try {
        if ($null -ne $Decision -and $Decision.PSObject.Properties['raisons'] -and $Decision.raisons) {
            $motifs = @(Get-PropOrDefault $Decision 'motifs' @())
            foreach ($p in $Decision.raisons.PSObject.Properties) {
                $i = [int]$p.Value
                if ($i -ge 0 -and $i -lt $motifs.Count) {
                    $texte = [string]$motifs[$i]
                    $table[$p.Name.ToLowerInvariant()] = $texte.Substring($texte.IndexOf('|') + 1)
                    if ($texte.IndexOf('|') -gt 0) { $codes[$p.Name.ToLowerInvariant()] = $texte.Substring(0, $texte.IndexOf('|')) }
                }
            }
        }
    } catch { }
    $script:Raisons = $table
    $script:RaisonsCodes = $codes
}

function Get-Raison {
    # Le motif pour un programme ou un domaine (en remontant les sous-domaines).
    param([string]$Nom)
    $n = ([string]$Nom).ToLowerInvariant().Trim()
    $n = $n -replace '\.exe$', ''
    while ($true) {
        if ($script:Raisons.ContainsKey($n)) { return [string]$script:Raisons[$n] }
        if ($n -notlike '*.*') { return '' }
        $n = $n.Substring($n.IndexOf('.') + 1)
    }
}

function Test-RaisonSecurite {
    # Un blocage de sécurité (site dangereux, traçage) : par son code, quelle que soit la langue du texte.
    param([string]$Nom, [string]$Texte)
    $n = ([string]$Nom).ToLowerInvariant().Trim() -replace '\.exe$', ''
    while ($n) {
        if ($script:RaisonsCodes.ContainsKey($n)) { return ([string]$script:RaisonsCodes[$n] -eq 'securite') }
        if ($n -notlike '*.*') { break }
        $n = $n.Substring($n.IndexOf('.') + 1)
    }
    # Home Assistant plus ancien, sans code : son texte français.
    return ($Texte -like 'Bloqué pour ta sécurité*')
}

function Add-Recent {
    <#
        Un refus vient d'avoir lieu (logiciel refermé, site vu bloqué) : on le
        note pour la fenêtre, où l'enfant demande l'accès d'un geste. Un même
        nom n'est noté qu'une fois par dix minutes ; on garde 24 heures, 30 au plus.
    #>
    param([string]$Genre, [string]$Nom, [string]$Raison = '')
    if (-not $Nom) { return }
    $maintenant = Get-Date
    $cle = ($Genre + ':' + $Nom).ToLowerInvariant()
    $garde = @()
    foreach ($r in @($script:Recents)) {
        if ($null -eq $r) { continue }
        if (($maintenant - [datetime]$r.ts).TotalHours -gt 24) { continue }
        if ($r.cle -eq $cle -and ($maintenant - [datetime]$r.ts).TotalSeconds -lt 600) { return }
        if ($r.cle -eq $cle) { continue }
        $garde += $r
    }
    $garde += @{ cle = $cle; genre = $Genre; nom = $Nom; raison = $Raison; ts = $maintenant }
    if ($garde.Count -gt 30) { $garde = @($garde | Select-Object -Last 30) }
    $script:Recents = $garde
}

function Get-Recents {
    $sortie = @()
    foreach ($r in @($script:Recents | Sort-Object { $_.ts } -Descending)) {
        if ($null -eq $r) { continue }
        # Un refus d'un module coupé depuis ne se montre plus (il revient s'il est récent à la réactivation).
        if ($r.genre -eq 'apps' -and -not (Module-Actif 'blocage')) { continue }
        if ($r.genre -eq 'sites' -and -not (Module-Actif 'filtrage')) { continue }
        $sortie += @{ genre = $r.genre; nom = $r.nom; raison = $r.raison; quand = (Format-Heure ([datetime]$r.ts)) }
    }
    return $sortie
}

function Write-Fermes {
    <#
        Ce qui est fermé sur ce PC, avec le motif, pour la fenêtre de l'icône.
        Les blocages de sécurité (sites dangereux, traçage) n'y figurent pas :
        on ne les montre pas, on ne les discute pas.
    #>
    param($Decision)
    try {
        $apps = @(); $sites = @()
        $vus = @{}
        foreach ($n in @($script:DernierVu)) { if ($n) { $vus[[string]$n] = $true } }
        # Modules coupés : rien de fermé à leur titre (le serveur n'envoie déjà plus rien ; ceinture).
        $listeApps = @(); if (Module-Actif 'blocage') { $listeApps = @(Get-PropOrDefault $Decision 'apps' @()) }
        $listeSites = @(); if (Module-Actif 'filtrage') { $listeSites = @(Get-PropOrDefault $Decision 'sites' @()) }
        foreach ($a in $listeApps) {
            $a = [string]$a
            if (-not $a -or $a -like '*.*') { continue }   # paquets Android : pas pour ce PC
            $r = Get-Raison -Nom $a
            if (Test-RaisonSecurite $a $r) { continue }
            $recA = $false
            try { $k = $a.ToLowerInvariant(); if ($script:AlerteApp.ContainsKey($k)) { $recA = (((Get-Date) - $script:AlerteApp[$k]).TotalMinutes -lt 10) } } catch { }
            $apps += @{ nom = $a; raison = $r; recent = [bool]$recA }
        }
        foreach ($s in $listeSites) {
            $s = [string]$s
            if (-not $s) { continue }
            # Un domaine par site : les sous-domaines et CDN n'apportent rien.
            if (($s.Split('.')).Count -gt 2) { continue }
            $r = Get-Raison -Nom $s
            if (-not $r -or (Test-RaisonSecurite $s $r)) { continue }
            if ($vus.ContainsKey($s)) { Add-Recent -Genre 'sites' -Nom $s -Raison $r }
            $sites += @{ nom = $s; raison = $r; recent = [bool]$vus.ContainsKey($s) }
        }
        # HA 2.5.1 : les blocages récents de la personne (tous ses appareils) et les mêmes regroupés par logiciel.
        @{ apps = $apps; sites = $sites; recents = @(Get-Recents); refus = @(Get-PropOrDefault $Decision 'refus' @()); quand = (Format-Heure (Get-Date) -Locale)
           ha_recents = @(Get-PropOrDefault $Decision 'bloques_recents' @()); groupes = @(Get-PropOrDefault $Decision 'groupes' @()) } |
            ConvertTo-Json -Compress -Depth 4 | Set-Content -Path $script:FermesPath -Encoding UTF8
    } catch { }
}

# 1.93.06 (sécurité) : maison.json contient l'état de toute la maison, dont la liste des logiciels de chaque PC. Le
# dossier de la sonde est ouvert au groupe Utilisateurs (la fenêtre de Vision y dépose ses demandes) : un fichier qui y
# hérite ses droits était lisible par tout compte Windows du PC, un enfant compris. Il n'est plus lisible que par
# SYSTEM, les administrateurs et le compte de la session SI celui-ci administre le PC (un administrateur lit déjà tout
# sur ce PC, la configuration de l'agent comprise : rien de nouveau ne lui est ouvert). Un compte ordinaire n'a pas de
# maison.json : la fenêtre reste en mode ordinaire.
$script:AdminsSids    = @()
$script:AdminsSidsVu  = [datetime]::MinValue
$script:LecteurMaison = ''

function Get-SidsAdministrateurs {
    <# Les SID des membres du groupe Administrateurs (S-1-5-32-544), relus au plus toutes les 10 min. Illisible : aucun. #>
    if (((Get-Date) - $script:AdminsSidsVu).TotalMinutes -lt 10) { return $script:AdminsSids }
    $sids = @()
    try { $sids = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { [string]$_.SID }) } catch { $sids = @() }
    $script:AdminsSids = $sids; $script:AdminsSidsVu = Get-Date
    return $sids
}

function Get-LecteurMaison {
    <# Le SID du compte de la session ouverte s'il administre ce PC ; sinon '' (pas de maison.json). #>
    param($Session = (Get-SessionConsole))
    if ($null -eq $Session -or -not [string]$Session.User) { return '' }
    try { $sid = (New-Object Security.Principal.NTAccount([string]$Session.User)).Translate([Security.Principal.SecurityIdentifier]).Value }
    catch { return '' }
    if (@(Get-SidsAdministrateurs) -contains $sid) { return $sid }
    return ''
}

function Write-FichierLecteur {
    <#
        Écrit $Texte (UTF-8) dans $Chemin, lisible seulement par SYSTEM, les administrateurs et le SID $Lecteur ; ni
        héritage du dossier, ni droits d'un fichier posé avant par un utilisateur du PC : l'ancien est retiré, le nouveau
        créé avec ses droits (CreateNew : si quelqu'un en recrée un entre-temps, rien n'est écrit).
    #>
    param([Parameter(Mandatory)][string]$Chemin, [Parameter(Mandatory)][AllowEmptyString()][string]$Texte, [Parameter(Mandatory)][string]$Lecteur)
    if ([System.IO.File]::Exists($Chemin)) { [System.IO.File]::Delete($Chemin) }
    $sec = New-Object System.Security.AccessControl.FileSecurity
    $sec.SetAccessRuleProtection($true, $false)
    foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'Allow')))
    }
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($Lecteur)), 'Read', 'Allow')))
    $fs = New-Object System.IO.FileStream($Chemin, [System.IO.FileMode]::CreateNew, [System.Security.AccessControl.FileSystemRights]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]::None, $sec)
    try {
        $o = [System.Text.Encoding]::UTF8.GetPreamble() + [System.Text.Encoding]::UTF8.GetBytes($Texte)
        $fs.Write($o, 0, $o.Length)
    } finally { $fs.Dispose() }
}

function Initialize-DossierGestion {
    <#
        Le dossier où la fenêtre d'un Décideur dépose ses actions (donner du temps, autoriser…). Le dossier de la sonde
        est ouvert à tous les comptes du PC : une action n'y prouve pas qui l'a déposée. Celui-ci n'est ouvert qu'à
        SYSTEM, aux administrateurs et au compte $Lecteur (celui qui a droit à maison.json).
        Un dossier du même nom créé par un autre compte n'est jamais repris : pas de gestion sur ce PC tant qu'un
        administrateur ne l'a pas retiré. Rend $true quand le dossier est prêt.
    #>
    param([Parameter(Mandatory)][string]$Lecteur)
    try {
        $sec = New-Object Security.AccessControl.DirectorySecurity
        $sec.SetAccessRuleProtection($true, $false)
        foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
            $sec.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
        }
        $compte = New-Object Security.Principal.SecurityIdentifier($Lecteur)
        # Sur le dossier : y créer des fichiers. Sur ses propres fichiers : les écrire et les renommer.
        $sec.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($compte, 'ReadAndExecute, CreateFiles', 'None', 'None', 'Allow')))
        $sec.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($compte, 'Modify', 'ObjectInherit', 'InheritOnly', 'Allow')))
        if (-not (Test-Path -LiteralPath $script:GestionDir)) {
            [void][IO.Directory]::CreateDirectory($script:GestionDir, $sec)
        }
        $avant = @((Get-Item -LiteralPath $script:GestionDir -Force).GetAccessControl().GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
            ForEach-Object { $_.IdentityReference.Value } | Where-Object { $_ -notin @('S-1-5-18', 'S-1-5-32-544') } | Select-Object -Unique)
        # Le compte d'avant (un autre administrateur du PC) y avait droit : c'est l'agent qui le lui avait donné.
        if (-not (Test-FichierProtege -Chemin $script:GestionDir -Tolere $avant)) {
            Write-Journal "Dossier de gestion d'une autre origine ($($script:GestionDir)) : gestion coupée sur ce PC." 'WARN'
            return $false
        }
        if ($avant.Count -ne 1 -or $avant[0] -ne $Lecteur) { [IO.Directory]::SetAccessControl($script:GestionDir, $sec) }
        return $true
    } catch {
        Write-Journal "Dossier de gestion non préparé : $_" 'WARN'
        return $false
    }
}

function Sync-Maison {
    <#
        Sur le PC d'un parent (étiquette « Parents » dans Vision), l'agent va
        chercher l'état des appareils de la maison et le dépose pour la
        fenêtre. Le secret ne quitte jamais le dossier de configuration : la
        fenêtre, qui tourne chez l'utilisateur, ne lit que le résultat.
        1.93.06 : seulement pour un compte qui administre ce PC, dans un fichier qu'il est seul (avec SYSTEM et les
        administrateurs) à pouvoir lire ; sans module qui s'en sert, sans la liste des logiciels.
    #>
    param($Config, [bool]$Force = $false)
    $lecteur = if ($script:EstParent) { Get-LecteurMaison } else { '' }
    # Sans dossier sûr pour ses actions, la fenêtre reste en mode ordinaire.
    if ($lecteur -and ($Force -or $lecteur -ne $script:LecteurMaison) -and -not (Initialize-DossierGestion -Lecteur $lecteur)) { $lecteur = '' }
    if (-not $lecteur) {
        try { if ([System.IO.File]::Exists($script:MaisonPath)) { [System.IO.File]::Delete($script:MaisonPath) } }
        catch { Write-Journal "maison.json non retiré : $_" 'WARN' }
        $script:LecteurMaison = ''
        return
    }
    # Un autre compte a ouvert sa session : le fichier est refait pour lui tout de suite (ou retiré, plus haut).
    if ($lecteur -ne $script:LecteurMaison) { $Force = $true }
    if (-not $Force -and ((Get-Date) - $script:DerniereMaison).TotalSeconds -lt 60) { return }
    try {
        $r = Invoke-Ha -Chemin '/api/pc_parental/parent' -Corps @{ id = $Config.id; secret = $Config.secret } -Config $Config
        if ($null -ne $r -and (Get-PropOrDefault $r 'ok' $false)) {
            if (-not (Module-Actif 'blocage') -and -not (Module-Actif 'optimisations')) {
                foreach ($a in @(Get-PropOrDefault $r 'appareils' @())) {
                    if ($null -ne $a -and $a.PSObject.Properties['logiciels']) { $a.PSObject.Properties.Remove('logiciels') }
                }
            }
            Write-FichierLecteur -Chemin $script:MaisonPath -Texte ($r | ConvertTo-Json -Depth 12 -Compress) -Lecteur $lecteur
            $script:LecteurMaison = $lecteur
            $script:DerniereMaison = Get-Date
        }
    } catch {
        Write-Journal "Espace gestion non rafraîchi : $_" 'WARN'
    }
}

# ------------------------------------------------------------------ Le plan de la fenêtre (1.128.0, docs/fenetre-pc.md)
# Les niveaux, les pièces, leurs appareils et l'adresse du tableau de bord, pour la fenêtre d'un Décideur. Tout est posé
# dans le dossier de gestion, lisible par le seul compte qui gère ce PC ; ses gestes (geste-*.json) en partent aussi.
$script:PlanPath    = Join-Path $script:GestionDir 'plan.json'
$script:PlanNiveaux = $null
$script:PlanPages   = @()
$script:PlanRetour  = $null
$script:PlanLuA     = [datetime]::MinValue
$script:PlanVif     = [datetime]::MinValue    # la fenêtre est ouverte sur le plan
$script:PlanRelire  = [datetime]::MaxValue    # après un geste, une fois le nouvel état connu
$script:PlanSigne   = ''
$script:PlanSuite   = @{}                     # vue → { version ; prochaine image }
$script:PlanFini    = @{}                     # vue → version des images déjà posées
if (-not (Test-Path 'variable:script:Fenetre')) { $script:Fenetre = $null }

function Test-GesteDepose {
    return ($script:EstParent -and [System.IO.Directory]::Exists($script:GestionDir) -and [System.IO.Directory]::GetFiles($script:GestionDir, 'geste-*.json').Length -gt 0)
}
function Get-AdresseTableau {
    <# L'adresse du tableau de bord : une adresse chiffrée si Home Assistant en a une, sinon celle dont l'agent se sert. #>
    param($Config, [string]$Chemin)
    $toutes = @(@([string]$Config.url) + @($script:AdressesHa) | ForEach-Object { ([string]$_).TrimEnd('/') } | Where-Object { $_ -match '^https?://[^\s"/]+$' })
    if (-not $toutes.Count -or $Chemin -notmatch '^/[A-Za-z0-9_\-./]*$') { return '' }
    $sure = @($toutes | Where-Object { $_ -like 'https://*' })
    return ($(if ($sure.Count) { $sure[0] } else { $toutes[0] }) + $Chemin)
}
function Sync-PlanImages {
    <# Les images d'un niveau, une à une, sans jamais tenir un tour plus d'une seconde et demie. #>
    param($Niveau, [string]$Lecteur, $Config, [datetime]$Fin)
    $vue = [string](Get-PropOrDefault $Niveau 'id' ''); $version = [string](Get-PropOrDefault $Niveau 'version' '')
    $n = [math]::Min(180, [int](Get-PropOrDefault $Niveau 'images' 0))
    if (-not $version -or $n -lt 1 -or $vue -notmatch '^[a-z0-9_-]{1,40}$') { return $false }
    $marque = Join-Path $script:GestionDir "plan-$vue.txt"
    $signe = "$Lecteur|$version"
    if (-not $script:PlanFini.ContainsKey($vue)) {
        $script:PlanFini[$vue] = ''
        try { if ([System.IO.File]::Exists($marque)) { $script:PlanFini[$vue] = [System.IO.File]::ReadAllText($marque).Trim() } } catch { }
    }
    if ($script:PlanFini[$vue] -eq $signe) { return $true }
    $corps = @{ id = $Config.id; secret = $Config.secret; vue = $vue }
    if (-not $script:PlanSuite.ContainsKey($vue) -or $script:PlanSuite[$vue].signe -ne $signe) {
        $script:PlanSuite[$vue] = @{ signe = $signe; image = 0; nette = 0; tour = [bool](Get-PropOrDefault $Niveau 'tour' $false) }
    }
    $suite = $script:PlanSuite[$vue]
    if ($suite.tour) {
        $r = Invoke-Ha -Chemin '/api/pc_parental/maison/plan' -Corps ($corps + @{ tour = $true }) -Config $Config
        Write-FichierLecteur -Chemin (Join-Path $script:GestionDir "plan-$vue-tour.json") -Texte ([string]$r.tour) -Lecteur $Lecteur
        $suite.tour = $false
    }
    while ($suite.image -lt $n) {
        if ((Get-Date) -ge $Fin) { return $false }
        $r = Invoke-Ha -Chemin '/api/pc_parental/maison/plan' -Corps ($corps + @{ image = $suite.image }) -Config $Config
        Write-FichierLecteur -Chemin (Join-Path $script:GestionDir ('plan-{0}-{1:00}.txt' -f $vue, $suite.image)) -Texte ([string]$r.image) -Lecteur $Lecteur
        $suite.image++
    }
    # 1.129.0 : les vues fines, montrées à l'arrêt. Le niveau s'affiche sans les attendre.
    $nettes = @(@(Get-PropOrDefault $Niveau 'nettes' @()) | Where-Object { $null -ne $_ } | Select-Object -First 16)
    while ($suite.nette -lt $nettes.Count) {
        if ((Get-Date) -ge $Fin) { return $true }
        $i = [int]$nettes[$suite.nette]
        $r = Invoke-Ha -Chemin '/api/pc_parental/maison/plan' -Corps ($corps + @{ nette = $i }) -Config $Config
        Write-FichierLecteur -Chemin (Join-Path $script:GestionDir "plan-$vue-net-$i.txt") -Texte ([string]$r.image) -Lecteur $Lecteur
        $suite.nette++
    }
    Write-FichierLecteur -Chemin $marque -Texte $signe -Lecteur $Lecteur
    $script:PlanFini[$vue] = $signe
    return $true
}
function Sync-Plan {
    <# plan.json à jour : toutes les dix secondes fenêtre ouverte dessus, toutes les dix minutes sinon. #>
    param($Config)
    $lecteur = $script:LecteurMaison
    if (-not $script:EstParent -or -not $lecteur) {
        if ([System.IO.File]::Exists($script:PlanPath)) { [System.IO.File]::Delete($script:PlanPath) }
        # Ce PC n'est plus celui d'un gestionnaire : ses images partent aussi. Session fermée : elles restent, protégées.
        if (-not $script:EstParent -and [System.IO.Directory]::Exists($script:GestionDir)) {
            foreach ($f in @([System.IO.Directory]::GetFiles($script:GestionDir, 'plan-*')) + @([System.IO.Directory]::GetFiles($script:GestionDir, 'direct.json'))) { [System.IO.File]::Delete($f) }
            $script:PlanFini = @{}; $script:PlanSuite = @{}
        }
        $script:PlanSigne = ''; $script:PlanNiveaux = $null; $script:PlanLuA = [datetime]::MinValue
        return
    }
    $onglets = @(@(Get-PropOrDefault $script:Fenetre 'onglets' @()) | Where-Object { $_ })
    $plan = @($onglets | Where-Object { [string]$_.id -eq 'maison' -and @(Get-PropOrDefault $_ 'blocs' @()) -contains 'plan' }).Count -gt 0
    $tableau = ''
    if (@($onglets | Where-Object { [string]$_.id -eq 'tableau' }).Count) { $tableau = Get-AdresseTableau -Config $Config -Chemin ([string](Get-PropOrDefault $script:Fenetre 'tableau' '/lovelace')) }
    if (-not $plan) { $script:PlanNiveaux = $null }
    else {
        $maintenant = Get-Date
        $age = ($maintenant - $script:PlanLuA).TotalSeconds
        if ($age -ge $(if ($maintenant -lt $script:PlanVif) { 10 } else { 600 }) -or $maintenant -ge $script:PlanRelire) {
            $script:PlanLuA = $maintenant; $script:PlanRelire = [datetime]::MaxValue
            try {
                $r = Invoke-Ha -Chemin '/api/pc_parental/maison/plan' -Corps @{ id = $Config.id; secret = $Config.secret } -Config $Config
                $script:PlanNiveaux = @($r.niveaux | ForEach-Object { $_ }); $script:PlanPages = @(@(Get-PropOrDefault $r 'pages' @()) | Where-Object { $_ })
            }
            catch { if ((Get-CodeHttp $_) -eq 403) { $script:PlanNiveaux = $null } else { throw } }
        }
        $fin = (Get-Date).AddSeconds(1.5)
        foreach ($n in @($script:PlanNiveaux | Where-Object { $_ })) {
            $prete = $false
            try { $prete = [bool](Sync-PlanImages -Niveau $n -Lecteur $lecteur -Config $Config -Fin $fin) } catch { Write-Journal "Images du plan : $_" 'WARN' }
            $n | Add-Member -NotePropertyName prete -NotePropertyValue $prete -Force
        }
    }
    Write-Plan -Lecteur $lecteur -Tableau $tableau
}
function Write-Plan {
    param([string]$Lecteur, [string]$Tableau)
    $texte = [pscustomobject]@{ tableau = $Tableau; hello = [bool](Get-PropOrDefault $script:Fenetre 'hello' $true)
        minutes = [int](Get-PropOrDefault $script:Fenetre 'minutes' 15); niveaux = @($script:PlanNiveaux | Where-Object { $_ }); pages = @($script:PlanPages); retour = $script:PlanRetour } | ConvertTo-Json -Compress -Depth 8
    if ($script:PlanSigne -eq ($Lecteur + $texte) -and [System.IO.File]::Exists($script:PlanPath)) { return }
    Write-FichierLecteur -Chemin $script:PlanPath -Texte $texte -Lecteur $Lecteur
    $script:PlanSigne = $Lecteur + $texte
}
# ------------------------------------------------------------------ Le tableau de bord de la fenêtre (1.129.0)
# Home Assistant dessiné par la fenêtre : mode du lieu, chauffage, enregistrements des caméras. Relu seulement pendant que
# la fenêtre le montre. Même dossier et mêmes lecteurs que le plan. Une vidéo à la fois, effacée dès qu'on la quitte.
$script:TableauPath = Join-Path $script:GestionDir 'tableau.json'
$script:TableauHa = $null; $script:TableauFilm = $null; $script:TableauSigne = ''; $script:TableauVign = @{}
$script:TableauLuA = [datetime]::MinValue; $script:TableauVif = [datetime]::MinValue; $script:TableauRelire = [datetime]::MaxValue

function Remove-FichiersTableau {
    param([string]$Filtre)
    if (-not [System.IO.Directory]::Exists($script:GestionDir)) { return }
    # Une vidéo encore ouverte par la fenêtre ne s'efface pas : elle partira au passage suivant.
    foreach ($f in [System.IO.Directory]::GetFiles($script:GestionDir, $Filtre)) { try { [System.IO.File]::Delete($f) } catch { } }
}
function Sync-Tableau {
    param($Config)
    $lecteur = $script:LecteurMaison
    $montre = $script:EstParent -and $lecteur -and @(@(Get-PropOrDefault $script:Fenetre 'onglets' @()) | Where-Object { $_ -and [string]$_.id -eq 'tableau' -and
        @(@(Get-PropOrDefault $_ 'blocs' @()) | Where-Object { 'mode', 'chauffage', 'enregistrements', 'pages' -contains $_ }).Count }).Count -gt 0
    if (-not $montre) {
        if ($script:TableauSigne -or [System.IO.File]::Exists($script:TableauPath)) { foreach ($f in 'tableau.json', 'page.json', 'vign-*', 'film-*') { Remove-FichiersTableau -Filtre $f } }
        $script:TableauSigne = ''; $script:TableauHa = $null; $script:TableauFilm = $null; $script:TableauVign = @{}; $script:TableauLuA = [datetime]::MinValue; $script:PageDemande = '|'; $script:PageTexte = ''
        return
    }
    $maintenant = Get-Date
    if ($maintenant -ge $script:TableauVif) { $script:TableauFilm = $null; Remove-FichiersTableau -Filtre 'film-*'; return }
    Sync-Page -Config $Config -Lecteur $lecteur
    # Une page ouverte : le reste, qui ne se voit pas, attend.
    if (($maintenant - $script:TableauLuA).TotalSeconds -ge $(if ($script:PageDemande -ne '|') { 60 } else { 10 }) -or $maintenant -ge $script:TableauRelire) {
        $script:TableauLuA = $maintenant; $script:TableauRelire = [datetime]::MaxValue
        try { $script:TableauHa = Invoke-Ha -Chemin '/api/pc_parental/maison/tableau' -Corps @{ id = $Config.id; secret = $Config.secret } -Config $Config }
        catch { if (403, 404 -contains (Get-CodeHttp $_)) { $script:TableauHa = $null } else { throw } }
    }
    if ($null -eq $script:TableauHa) { return }
    Write-Tableau -Lecteur $lecteur
    # Les images de la liste, une à une, sans tenir un tour plus d'une seconde ; celles d'un passage oublié s'en vont.
    $liste = @(@(Get-PropOrDefault (Get-PropOrDefault $script:TableauHa 'enregistrements' $null) 'liste' @()) | Where-Object { $_ -and [string]$_.cle -match '^[0-9a-f]{10}$' })
    $cles = @($liste | ForEach-Object { [string]$_.cle })
    foreach ($f in [System.IO.Directory]::GetFiles($script:GestionDir, 'vign-*.txt')) {
        $cle = [System.IO.Path]::GetFileNameWithoutExtension($f).Substring(5)
        if ($cles -contains $cle) { $script:TableauVign[$cle] = $true } else { [System.IO.File]::Delete($f); $script:TableauVign.Remove($cle) }
    }
    $fin = (Get-Date).AddSeconds(1)
    foreach ($x in $liste) {
        $cle = [string]$x.cle
        if (-not [bool]$x.image -or $script:TableauVign.ContainsKey($cle)) { continue }
        if ((Get-Date) -ge $fin -or (Test-GesteDepose)) { break }
        $script:TableauVign[$cle] = $true
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/maison/tableau' -Corps @{ id = $Config.id; secret = $Config.secret; vignette = $cle } -Config $Config
            Write-FichierLecteur -Chemin (Join-Path $script:GestionDir "vign-$cle.txt") -Texte ([string]$r.image) -Lecteur $lecteur
        } catch { }
    }
}
$script:PagePath = Join-Path $script:GestionDir 'page.json'; $script:DirectPath = Join-Path $script:GestionDir 'direct.json'
$script:PageDemande = '|'; $script:PageLuA = [datetime]::MinValue; $script:PageTexte = ''
function Write-Page {
    param([string]$Texte, [string]$Lecteur)
    if ($script:PageTexte -eq ($Lecteur + $Texte) -and [System.IO.File]::Exists($script:PagePath)) { return }
    Write-FichierLecteur -Chemin $script:PagePath -Texte $Texte -Lecteur $Lecteur
    $script:PageTexte = $Lecteur + $Texte
}
function Sync-Page {
    <# 1.131.0 : la page de Home Assistant que la fenêtre montre, relue toutes les dix secondes, écrite telle quelle. #>
    param($Config, [string]$Lecteur)
    $page, $vue = $script:PageDemande -split '\|', 2
    if (-not $page -or ((Get-Date) - $script:PageLuA).TotalSeconds -lt 10) { return }
    $script:PageLuA = Get-Date
    try { $texte = [string](Invoke-Ha -Chemin '/api/pc_parental/maison/tableau' -Corps @{ id = $Config.id; secret = $Config.secret; page = $page; vue = $vue } -Config $Config).page }
    catch { if (403, 404 -notcontains (Get-CodeHttp $_)) { throw }; $texte = @{ id = $page; vue = $vue; absente = $true } | ConvertTo-Json -Compress }
    if ($texte) { Write-Page -Texte $texte -Lecteur $Lecteur }
}
function Write-Direct {
    <# 1.131.0 : de quoi ouvrir le direct de ces caméras, une fois, dans la minute. La fenêtre n'a jamais le secret du PC. #>
    param($Config, [string[]]$Cles, [string]$T, [string]$Lecteur)
    $o = @{ t = $T; ok = $false }
    try {
        $r = Invoke-Ha -Chemin '/api/pc_parental/maison/plan' -Corps @{ id = $Config.id; secret = $Config.secret; direct = @($Cles) } -Config $Config
        $jeton = [string](Get-PropOrDefault $r 'jeton' ''); $chemin = [string](Get-PropOrDefault $r 'chemin' '')
        if ($jeton -match '^[A-Za-z0-9_\-]{20,100}$' -and $chemin -match '^/api/pc_parental/[a-z/_]{1,60}$') {
            $o = @{ t = $T; ok = $true; jeton = $jeton; adresse = ($Config.url.TrimEnd('/') + $chemin); sans_controle = [bool](Get-PropOrDefault $Config 'insecure' $false) }
        }
    } catch { Write-Journal "Direct des caméras : $_" 'WARN' }
    Write-FichierLecteur -Chemin $script:DirectPath -Texte ($o | ConvertTo-Json -Compress) -Lecteur $Lecteur
}
function Write-Tableau {
    param([string]$Lecteur)
    $h = $script:TableauHa
    $texte = [pscustomobject]@{ mode = (Get-PropOrDefault $h 'mode' $null); chauffage = @(@(Get-PropOrDefault $h 'chauffage' @()) | Where-Object { $_ })
        pages = @(@(Get-PropOrDefault $h 'pages' @()) | Where-Object { $_ }); enregistrements = (Get-PropOrDefault $h 'enregistrements' $null); film = $script:TableauFilm; retour = $script:PlanRetour } | ConvertTo-Json -Compress -Depth 8
    if ($script:TableauSigne -eq ($Lecteur + $texte) -and [System.IO.File]::Exists($script:TableauPath)) { return }
    Write-FichierLecteur -Chemin $script:TableauPath -Texte $texte -Lecteur $Lecteur
    $script:TableauSigne = $Lecteur + $texte
}
function Save-Film {
    <# Un enregistrement, posé pour la fenêtre. Rend $true s'il est arrivé entier. #>
    param($Config, [string]$Cle, [bool]$Leger, [string]$Chemin, [string]$Lecteur)
    $corps = @{ id = $Config.id; secret = $Config.secret; video = $Cle; leger = $Leger } | ConvertTo-Json -Compress
    # Le fichier existe d'abord, avec ses droits ; le téléchargement ne fait que le remplir.
    Write-FichierLecteur -Chemin $Chemin -Texte '' -Lecteur $Lecteur
    $avant = $ProgressPreference
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri ($Config.url.TrimEnd('/') + '/api/pc_parental/maison/tableau') -Method Post -Body $corps -ContentType 'application/json; charset=utf-8' -UseBasicParsing -TimeoutSec 45 -OutFile $Chemin
        return ((New-Object System.IO.FileInfo($Chemin)).Length -gt 1000)
    } catch {
        Write-Journal "Enregistrement non reçu : $_" 'WARN'
        try { [System.IO.File]::Delete($Chemin) } catch { }
        return $false
    } finally { $ProgressPreference = $avant }
}
function Send-Gestes {
    <# Les gestes faits sur le plan. Mêmes règles que Send-Actions : le dossier de gestion, et le compte qui gère ce PC. #>
    param($Config)
    if ($null -eq $Config -or -not (Test-GesteDepose)) { return }
    $lecteur = Get-LecteurMaison
    foreach ($f in @(Get-ChildItem -LiteralPath $script:GestionDir -Filter 'geste-*.json' | Where-Object { $_.Extension -eq '.json' } | Sort-Object Name | Select-Object -First 5)) {
        $a = $null
        $sien = Test-AuteurGestion -Fichier $f -Lecteur $lecteur
        $vieux = ((Get-Date) - $f.LastWriteTime).TotalSeconds -gt 30
        if ($sien) { try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
        else { Write-Journal "Geste d'un compte qui ne gère pas ce PC : écarté ($($f.Name))." 'WARN' }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        if ($null -eq $a) { continue }
        # Un geste resté en attente (Home Assistant redémarrait) ne s'exécute pas après coup ; une demande de lecture, si.
        if ($vieux -and [string](Get-PropOrDefault $a 'geste' '') -ne 'lire') { continue }
        $geste = [string](Get-PropOrDefault $a 'geste' ''); $option = [string](Get-PropOrDefault $a 'option' '')
        # La fenêtre dit ce qu'elle montre : le tableau de bord ou le plan. Un geste vaut pour les deux.
        $page = [string](Get-PropOrDefault $a 'page' ''); $vue = [string](Get-PropOrDefault $a 'vue' '')
        if ($page -and ($page -notmatch '^[a-z0-9][a-z0-9_-]{0,63}$' -or $vue.Length -gt 100)) { continue }
        if ($geste -eq 'lire' -and $option -eq 'tableau') {
            $script:TableauVif = (Get-Date).AddSeconds(45)
            if ("$page|$vue" -ne $script:PageDemande) { $script:PageDemande = "$page|$vue"; $script:PageLuA = [datetime]::MinValue }
            continue
        }
        if ($geste -eq 'lire') { $script:PlanVif = (Get-Date).AddSeconds(45); continue }
        $cle = [string](Get-PropOrDefault $a 'appareil' ''); $t = [string](Get-PropOrDefault $a 't' '')
        if ($geste -eq 'videofin') { $script:TableauFilm = $null; Remove-FichiersTableau -Filtre 'film-*'; continue }
        if ($geste -eq 'direct') { if ($cle -match '^[0-9a-f]{10}(,[0-9a-f]{10}){0,7}$' -and $t -match '^[0-9]{10,20}$') { Write-Direct -Config $Config -Cles @($cle -split ',') -T $t -Lecteur $lecteur }; continue }
        if ($geste -notmatch '^[a-z]{2,12}$' -or ($geste -ne 'mode' -and $cle -notmatch '^[0-9a-f]{10}$')) { continue }
        if ('video', 'videoleger' -contains $geste) {
            if ($t -notmatch '^[0-9]{10,20}$') { continue }
            $script:TableauVif = (Get-Date).AddSeconds(90); Remove-FichiersTableau -Filtre 'film-*'
            $ok = Save-Film -Config $Config -Cle $cle -Leger ($geste -eq 'videoleger') -Chemin (Join-Path $script:GestionDir "film-$t.mp4") -Lecteur $lecteur
            $script:TableauFilm = @{ t = $t; ok = $ok }; Write-Tableau -Lecteur $lecteur
            continue
        }
        $corps = @{ id = $Config.id; secret = $Config.secret; appareil = $cle; geste = $geste
                    langue = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name }) }
        if ($geste -eq 'mode') { if (-not $option -or $option.Length -gt 100) { continue }; $corps.option = $option }
        if ($page) { $corps.page = $page; $corps.vue = $vue; if ($option) { if ($option.Length -gt 100) { continue }; $corps.option = $option } }
        if ('consigne', 'nombre', 'basculer' -contains $geste) { try { $corps.valeur = [double](Get-PropOrDefault $a 'valeur' 0) } catch { continue } }
        $script:EspaceVite = (Get-Date).AddSeconds(15)
        $r = $null; $ok = $false
        try { $r = Invoke-Ha -Chemin '/api/pc_parental/maison/geste' -Corps $corps -Config $Config; $ok = [bool](Get-PropOrDefault $r 'ok' $false) }
        catch { $r = Get-RetourHa $_ }
        $texte = [string](Get-PropOrDefault $r 'retour' '')
        if (-not $ok -and -not $texte) { $texte = T 'verrou_ecran.questions_injoignable' }
        if ($null -ne (Get-PropOrDefault $r 'niveaux' $null)) { $script:PlanNiveaux = @($r.niveaux | ForEach-Object { $_ }) }
        $script:PlanRetour = @{ t = $t; ok = $ok; texte = $texte }
        if ($page) {
            $p = [string](Get-PropOrDefault $r 'page' ''); if ($p) { Write-Page -Texte $p -Lecteur $lecteur }
            # Une seconde lecture : un appareil met parfois un instant à dire son nouvel état.
            $script:PageLuA = (Get-Date).AddSeconds(-8); if ($null -ne $script:TableauHa) { Write-Tableau -Lecteur $lecteur }; continue
        }
        $script:PlanRelire = (Get-Date).AddSeconds(2); $script:TableauRelire = (Get-Date).AddSeconds(1)
    }
}

# ------------------------------------------------------------------ Messages riches (1.67.0, docs/messages.md)
# Home Assistant envoie texte, image, son ou vidéo. L'agent télécharge le média dans le dossier de la
# sonde et dépose messages.json ; la fenêtre de Vision, dans la session de l'utilisateur, les montre et
# dépose ses accusés (accuse-*.json), que l'agent envoie à Home Assistant.
$script:MessagesPath  = Join-Path $script:SondeDir 'messages.json'
$script:MediasDir     = Join-Path $script:SondeDir 'messages'

function Get-FileAplatie {
    <#
        1.100.1 : Windows PowerShell 5.1 rend un tableau JSON lu par ConvertFrom-Json comme UN seul objet. Mis dans
        @(…), il devenait un tableau dans un tableau, et ConvertTo-Json l'écrivait {"value":[…],"Count":n} : la
        fenêtre montrait alors un message vide qu'on ne pouvait jamais marquer lu (pas d'uid), et il revenait sans
        cesse. On énumère toujours les éléments, et on défait les enveloppes déjà écrites.
    #>
    param($Brut)
    $sortie = New-Object System.Collections.ArrayList
    foreach ($e in @($Brut | ForEach-Object { $_ })) {
        if ($null -eq $e) { continue }
        if ($e -is [System.Management.Automation.PSCustomObject] -and -not $e.PSObject.Properties['uid'] -and
            $e.PSObject.Properties['value'] -and $e.PSObject.Properties['Count']) {
            foreach ($x in @(Get-FileAplatie -Brut $e.value)) { [void]$sortie.Add($x) }
        } else {
            [void]$sortie.Add($e)
        }
    }
    return $sortie.ToArray()
}

function Read-MessagesRiches {
    if (-not (Test-Path $script:MessagesPath)) { return @() }
    try { return @(Get-FileAplatie -Brut (Get-Content $script:MessagesPath -Raw -Encoding UTF8 | ConvertFrom-Json)) } catch { return @() }
}

function Write-MessagesRiches {
    param($Liste)
    if (-not (Grant-DossierSonde)) { return }
    (ConvertTo-Json -InputObject @($Liste) -Depth 4 -Compress) | Set-Content -Path $script:MessagesPath -Encoding UTF8
}

function Save-MessagesRiches {
    <# Les messages riches du relevé : média téléchargé, puis file déposée pour la fenêtre. #>
    param($Messages, $Config)
    $liste = @(Read-MessagesRiches)
    $maintenant = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    # Les vieux messages jamais vus (aucune session ouverte) s'en vont un jour après leur expiration.
    $liste = @($liste | Where-Object { $_ -and ([string]$_.bloquant -ne 'non' -or [double]$_.expire + 86400 -gt $maintenant) })
    foreach ($m in @($Messages)) {
        $uid = [string](Get-PropOrDefault $m 'uid' '')
        if (-not $uid -or @($liste | Where-Object { [string]$_.uid -eq $uid }).Count) { continue }
        $copie = [ordered]@{}
        foreach ($p in $m.PSObject.Properties) { if ($p.Name -ne 'media') { $copie[$p.Name] = $p.Value } }
        $media = Get-PropOrDefault $m 'media' $null
        if ($media) {
            $ext = switch ([string]$media.mime) {
                'image/jpeg' { '.jpg' } 'image/png' { '.png' } 'image/webp' { '.webp' } 'image/gif' { '.gif' }
                'audio/mpeg' { '.mp3' } 'audio/mp4' { '.m4a' } 'audio/aac' { '.aac' } 'audio/ogg' { '.ogg' } 'audio/wav' { '.wav' }
                'video/mp4' { '.mp4' } 'video/webm' { '.webm' } default { '.bin' }
            }
            $copie['mime'] = [string]$media.mime
            $copie['fichier'] = ''
            try {
                if (-not (Test-PasDeJonction $script:MediasDir)) { throw 'dossier des médias remplacé par une jonction' }
                if (-not (Test-Path $script:MediasDir)) { New-Item -ItemType Directory -Path $script:MediasDir -Force | Out-Null }
                $cible = Join-Path $script:MediasDir (($uid -replace '[^0-9a-f]', '') + $ext)
                $parametres = @{ Uri = ($Config.url.TrimEnd('/')) + [string]$media.url; OutFile = $cible; UseBasicParsing = $true; TimeoutSec = 600 }
                if (Get-PropOrDefault $Config 'insecure' $false) {
                    if ($PSVersionTable.PSVersion.Major -ge 6) { $parametres['SkipCertificateCheck'] = $true }
                    else { [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true } }
                }
                Invoke-WebRequest @parametres
                $copie['fichier'] = $cible
            } catch {
                Write-Journal "Média d'un message non téléchargé : $_" 'WARN'
            }
        }
        # 1.97.0 : la planche de l'animation jointe, téléchargée une fois (son nom porte la version du dessin).
        $anim = Get-PropOrDefault $m 'animation' $null
        if ($anim -and [string](Get-PropOrDefault $anim 'image' '')) {
            try {
                if (-not (Test-PasDeJonction $script:MediasDir)) { throw 'dossier des médias remplacé par une jonction' }
                if (-not (Test-Path $script:MediasDir)) { New-Item -ItemType Directory -Path $script:MediasDir -Force | Out-Null }
                $nomAnim = ('anim-{0}-{1}.png' -f (([string]$anim.id) -replace '[^a-z0-9_]', ''), (([string]$anim.version) -replace '[^0-9a-f]', ''))
                $cibleAnim = Join-Path $script:MediasDir $nomAnim
                if (-not (Test-Path $cibleAnim)) {
                    $parametres = @{ Uri = ($Config.url.TrimEnd('/')) + [string]$anim.image; OutFile = $cibleAnim; UseBasicParsing = $true; TimeoutSec = 120 }
                    if (Get-PropOrDefault $Config 'insecure' $false) {
                        if ($PSVersionTable.PSVersion.Major -ge 6) { $parametres['SkipCertificateCheck'] = $true }
                        else { [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true } }
                    }
                    Invoke-WebRequest @parametres
                }
                $copieAnim = [ordered]@{}
                foreach ($p in $anim.PSObject.Properties) { $copieAnim[$p.Name] = $p.Value }
                $copieAnim['fichier'] = $cibleAnim
                $copie['animation'] = [pscustomobject]$copieAnim
            } catch {
                Write-Journal "Animation d'un message non téléchargée : $_" 'WARN'
                $copie.Remove('animation')
            }
        }
        $liste += [pscustomobject]$copie
        Write-Journal ("Message « {0} » ({1}) reçu pour la fenêtre." -f [string]$m.title, [string]$m.type)
    }
    Write-MessagesRiches -Liste $liste
}

function Set-MessagesLiberes {
    <# `liberer` du relevé : bloquants « parent » levés depuis Home Assistant. #>
    param($Ids)
    $tous = @($Ids | Where-Object { [string]$_ -eq '*' }).Count -gt 0
    $liste = @(Read-MessagesRiches)
    $change = $false
    foreach ($m in @($liste | Where-Object { $_ })) {
        if ([string](Get-PropOrDefault $m 'bloquant' '') -eq 'parent' -and ($tous -or @($Ids | Where-Object { [string]$_ -eq [string](Get-PropOrDefault $m 'id' '') }).Count)) {
            $m | Add-Member -NotePropertyName 'libere' -NotePropertyValue $true -Force
            $change = $true
        }
    }
    if ($change) { Write-MessagesRiches -Liste $liste }
}

function Set-MessageChamp {
    <# Un champ d'un message de la file (relance, réponse au code), pour la fenêtre. #>
    param([string]$Uid, [string]$Nom, $Valeur, [switch]$SansLibere)
    $liste = @(Read-MessagesRiches)
    $change = $false
    foreach ($m in @($liste | Where-Object { $_ -and [string](Get-PropOrDefault $_ 'uid' '') -eq $Uid })) {
        $m | Add-Member -NotePropertyName $Nom -NotePropertyValue $Valeur -Force; $change = $true
        # Un `libere` que Home Assistant n'a pas confirmé (posé à la main dans messages.json) s'en va.
        if ($SansLibere -and $m.PSObject.Properties['libere']) { $m.PSObject.Properties.Remove('libere') }
    }
    if ($change) { Write-MessagesRiches -Liste $liste }
}

function Send-Codes {
    <#
        Faille 2.2-1 : le code de gestion tapé sur un message bloquant « parent ». Home Assistant le
        vérifie (empreinte gardée chez lui seul), limite les essais faux et lève le message. Le fichier, que
        son auteur ne peut pas relire, est effacé dès qu'il est lu ; le code n'est jamais journalisé.
    #>
    param($Config)
    if ($null -eq $Config -or -not (Test-Path $script:SondeDir)) { return }
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'code-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -First 3)
    foreach ($f in $fichiers) {
        $a = $null
        try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        if ($null -eq $a) { continue }
        $uid = [string](Get-PropOrDefault $a 'uid' '')
        $retour = [ordered]@{ t = [string][DateTime]::UtcNow.Ticks; etat = 'reseau' }
        # 1.96.0 : depuis l'écran de blocage, le code ouvre le PC pour « ouvrir » minutes (Home Assistant 2.5.12.31).
        $ouvrir = [int](Get-PropOrDefault $a 'ouvrir' 0)
        $corps = @{ id = $Config.id; secret = $Config.secret; code = [string](Get-PropOrDefault $a 'code' '') }
        if ($ouvrir -gt 0) { $corps.ouvrir = $ouvrir } else { $corps.message = [int](Get-PropOrDefault $a 'message' 0) }
        $a = $null
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/code' -Corps $corps -Config $Config
            $retour.etat = 'ok'
            if ($ouvrir -gt 0) {
                $script:VerrouCodeRetour = @{ t = $retour.t; ok = $true; texte = (T 'verrou_ecran.ouvert' @{ min = $ouvrir }); quand = Get-Date }
                $script:VerrouRelever = $true
                Write-Journal "Écran de blocage : PC ouvert $ouvrir min par le code de gestion (vérifié par Home Assistant)."
            } else {
                $ids = @(Get-PropOrDefault $r 'liberer' @())
                if ($ids.Count) { Set-MessagesLiberes -Ids $ids }
                Write-Journal 'Message bloquant levé par le code de gestion (vérifié par Home Assistant).'
            }
        } catch {
            $statut = 0
            try { $statut = [int]$_.Exception.Response.StatusCode } catch { }
            $refus = $null
            try { if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $refus = [string]$_.ErrorDetails.Message | ConvertFrom-Json } } catch { }
            $retour.etat = switch ($statut) { 403 { 'faux' } 429 { 'trop' } 423 { 'verrouille' } 409 { 'aucun' } 404 { $(if ($refus) { 'inconnu' } else { 'ancien' }) } default { 'reseau' } }
            if ($refus) {
                $retour['restants'] = [int](Get-PropOrDefault $refus 'essais_restants' 0)
                $retour['attente'] = [int](Get-PropOrDefault $refus 'attente' 0)
            }
            Write-Journal ("Code de gestion refusé par Home Assistant ({0})." -f $retour.etat) 'WARN'
            if ($ouvrir -gt 0) {
                $texte = switch ($retour.etat) {
                    'faux' { T 'code.faux' @{ n = [int]$retour['restants'] } }
                    'trop' { T 'code.trop' @{ min = [int][Math]::Ceiling([int]$retour['attente'] / 60) } }
                    'aucun' { T 'code.aucun' }
                    'verrouille' { T 'code.verrouille' }
                    'ancien' { T 'code.ancien' }
                    'inconnu' { T 'code.ancien' }
                    default { T 'code.injoignable' }
                }
                $script:VerrouCodeRetour = @{ t = $retour.t; ok = $false; texte = $texte; quand = Get-Date }
            }
        }
        $corps = $null
        if ($uid) { Set-MessageChamp -Uid $uid -Nom 'codeRetour' -Valeur ([pscustomobject]$retour) }
    }
}

function Send-Questions {
    <#
        1.102.0 : questions bonus (Home Assistant 2.5.12.43, docs/questions.md). L'écran de blocage dépose
        question-*.json (commencer, ou repondre avec le jeton et la réponse) ; l'agent les porte à Home Assistant, qui
        tire les questions et corrige, et dépose la réponse dans questions-retour.json (écrit par SYSTEM, lu par
        l'écran). Rien n'est décidé ici : la bonne réponse n'arrive qu'après correction.
    #>
    param($Config)
    if ($null -eq $Config -or -not (Test-Path $script:SondeDir)) { return }
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'question-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -First 3)
    foreach ($f in $fichiers) {
        $a = $null
        try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        if ($null -eq $a) { continue }
        $op = [string](Get-PropOrDefault $a 'op' 'etat')
        if (@('etat', 'commencer', 'repondre') -notcontains $op) { continue }
        $corps = @{ id = $Config.id; secret = $Config.secret; op = $op
                    langue = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name }) }
        if ($op -eq 'repondre') {
            $corps.jeton = [string](Get-PropOrDefault $a 'jeton' '')
            $rep = [string](Get-PropOrDefault $a 'reponse' '')
            $corps.reponse = $(if ($rep.Length -gt 300) { $rep.Substring(0, 300) } else { $rep })
        }
        $retour = [ordered]@{ t = [string](Get-PropOrDefault $a 't' ''); reseau = $false; r = $null }
        try {
            $retour.r = Invoke-Ha -Chemin '/api/pc_parental/questions' -Corps $corps -Config $Config
        } catch {
            $corpsErreur = $null
            try { if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $corpsErreur = [string]$_.ErrorDetails.Message | ConvertFrom-Json } } catch { }
            if ($null -ne $corpsErreur) { $retour.r = $corpsErreur } else { $retour.reseau = $true }
        }
        if ([int](Get-PropOrDefault $retour.r 'minutes' 0) -gt 0) {
            # Une série gagnée : le relevé suit tout de suite, l'écran de blocage s'en va si le PC est rouvert.
            $script:VerrouRelever = $true
            Write-Journal ("Questions bonus : {0} min gagnées." -f [int]$retour.r.minutes)
        }
        try { Write-FichierSysteme -Chemin (Join-Path $script:SondeDir 'questions-retour.json') -Texte (([pscustomobject]$retour) | ConvertTo-Json -Compress -Depth 6) } catch { }
    }
}

function Write-ApplisFermees {
    <#
        1.132.0 : les applis que l'écran de blocage a fermées (fermees-*.json), une ligne de journal chacune. Le fichier
        vient de la session de l'utilisateur : les noms sont nettoyés, leur nombre et la taille du fichier bornés.
    #>
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'fermees-*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
    $lignes = 0
    foreach ($f in $fichiers) {
        try {
            if ($f.Length -le 8KB -and $lignes -lt 20) {
                foreach ($a in @((Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).applis)) {
                    if ($lignes -ge 20) { break }
                    $nom = ([string](Get-PropOrDefault $a 'nom' '')) -replace '[^\w .+-]', ''
                    if ($nom.Length -gt 60) { $nom = $nom.Substring(0, 60) }
                    if (-not $nom.Trim()) { continue }
                    $arret = ([string](Get-PropOrDefault $a 'fin' '') -eq 'arret')
                    $apres = [bool](Get-PropOrDefault $a 'apres' $false)
                    Write-Journal ('Appli fermée pour le blocage : {0} ({1}{2}, {3}).' -f $nom,
                        $(if ($arret) { 'arrêtée après 15 s' } else { "fermée d'elle-même à la demande" }),
                        $(if ($apres) { ', ouverte pendant le blocage' } else { '' }), $f.LastWriteTime.ToString('dd/MM HH:mm:ss'))
                    $lignes++
                }
            }
        } catch { }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
    }
}

function Stop-ApplisFond {
    <#
        1.133.0 : les programmes choisis pour la personne (« fermer_fond », des noms) qui restent en arrière-plan sans
        fenêtre, réduits près de l'heure. L'écran ferme d'abord les fenêtres ; ce qui tourne encore après 20 s est arrêté.
        Jamais Windows, Vision ni un navigateur, et seulement dans la session de l'utilisateur.
    #>
    param($Decision)
    $e = Get-PropOrDefault $Decision 'ecran_verrou' $null
    # Écran posé d'avance (1.120.0) : le PC a pu être ouvert entre-temps, on ne touche à rien.
    if ($script:VerrouProvisoire -or -not [bool](Get-PropOrDefault $e 'fermer_applis' $false)) { return }
    $noms = @(@(Get-PropOrDefault $e 'fermer_fond' @()) | ForEach-Object { [string]$_ } |
        Where-Object { $_ -match '^[\w .+-]{1,60}$' -and $script:FondGardes -notcontains $_ } | Select-Object -First 20)
    if ($noms.Count -eq 0) { return }
    $maintenant = Get-Date
    $ecart = ($maintenant - $script:FondPassage).TotalSeconds
    if ($ecart -ge 0 -and $ecart -lt 5) { return }
    # Un autre blocage : les délais repartent de zéro.
    if ($ecart -lt 0 -or $ecart -gt 120) { $script:FondVus = @{} }
    $script:FondPassage = $maintenant
    $session = Get-SessionConsole
    if ($null -eq $session) { return }
    $vus = @{}; $arretes = @{}; $rates = @{}
    foreach ($p in @(Get-Process -Name $noms -ErrorAction SilentlyContinue)) {
        if ($p.SessionId -ne $session.Id) { continue }
        # Sans chemin lisible, on ne sait pas ce que c'est : on n'y touche pas.
        $chemin = ''
        try { $chemin = [string]$p.Path } catch { }
        if (-not $chemin -or (Test-Protege $chemin '' $p.ProcessName 'processus')) { continue }
        $cle = '{0}|{1}' -f $p.Id, $p.ProcessName
        $vus[$cle] = $(if ($script:FondVus.ContainsKey($cle)) { $script:FondVus[$cle] } else { $maintenant })
        if (($maintenant - $vus[$cle]).TotalSeconds -lt 20) { continue }
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; $arretes[$p.ProcessName] = 1 + [int]$arretes[$p.ProcessName] }
        catch {
            # Arrêter un programme emporte souvent ses autres processus : déjà parti n'est pas un échec.
            if (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) { $rates[$p.ProcessName] = [string]$_ }
        }
    }
    $script:FondVus = $vus
    foreach ($n in $arretes.Keys) { Write-Journal ("Programme en arrière-plan arrêté pour le blocage : {0} ({1} processus)." -f $n, $arretes[$n]) }
    foreach ($n in $rates.Keys) { Write-Journal "Programme en arrière-plan non arrêté pour le blocage : $n : $($rates[$n])" 'WARN' }
}
$script:FondVus = @{}
$script:FondPassage = [datetime]::MinValue
$script:FondGardes = @('chrome', 'msedge', 'firefox', 'brave', 'opera', 'vivaldi', 'iexplore', 'taskmgr')

function Stop-ApplisRestantes {
    <#
        1.119.0 : les applis que l'écran de blocage n'a pas pu arrêter (lancées en administrateur). Le fichier vient de
        la session de l'utilisateur : l'agent n'arrête qu'un processus de cette session, jamais Windows ni Vision, et
        seulement si la fermeture des applis est demandée par Home Assistant.
    #>
    param($Decision)
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'fermer-*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
    if ($fichiers.Count -eq 0) { return }
    $pids = @()
    foreach ($f in $fichiers) {
        try { $pids += @((Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).pids | ForEach-Object { [int]$_ }) } catch { }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
    }
    if (-not [bool](Get-PropOrDefault (Get-PropOrDefault $Decision 'ecran_verrou' $null) 'fermer_applis' $false)) { return }
    $session = Get-SessionConsole
    if ($null -eq $session) { return }
    foreach ($n in @($pids | Select-Object -Unique -First 20)) {
        $p = Get-Process -Id $n -ErrorAction SilentlyContinue
        if ($null -eq $p -or $p.SessionId -ne $session.Id) { continue }
        # Sans chemin lisible, on ne sait pas ce que c'est : on n'y touche pas.
        $chemin = ''
        try { $chemin = [string]$p.Path } catch { }
        if (-not $chemin -or (Test-Protege $chemin '' $p.ProcessName 'processus')) { continue }
        try { Stop-Process -Id $n -Force -ErrorAction Stop; Write-Journal "Appli fermée pour le blocage : $($p.ProcessName)." }
        catch { Write-Journal "Appli non fermée pour le blocage : $($p.ProcessName) : $_" 'WARN' }
    }
}

function Send-Taches {
    <#
        1.117.0 : « Tâche faite » (Home Assistant 2.5.12.91, taches_gestion.py). L'écran de blocage dépose tache-*.json
        avec l'identifiant de la tâche ; Home Assistant la coche, ou demande l'accord d'un Décideur. Sa réponse revient
        à l'écran par verrou.json (tache_retour), et le relevé suit tout de suite : le PC peut s'ouvrir.
    #>
    param($Config)
    if ($null -eq $Config -or -not (Test-Path $script:SondeDir)) { return }
    foreach ($f in @(Get-ChildItem -Path $script:SondeDir -Filter 'tache-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -First 3)) {
        $a = $null
        try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        $id = [string](Get-PropOrDefault $a 'tache' '')
        if ($id -notmatch '^[0-9a-f]{12}$') { continue }
        $corps = @{ id = $Config.id; secret = $Config.secret; tache = $id
                    langue = $(if ($script:LangueSession) { $script:LangueSession } else { [string](Get-UICulture).Name }) }
        $ok = $false; $texte = ''
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/demande' -Corps $corps -Config $Config
            $ok = [bool](Get-PropOrDefault $r 'ok' $false); $texte = [string](Get-PropOrDefault $r 'retour' '')
        } catch {
            try { if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $texte = [string](Get-PropOrDefault ([string]$_.ErrorDetails.Message | ConvertFrom-Json) 'retour' '') } } catch { }
            if (-not $texte) { $texte = T 'verrou_ecran.questions_injoignable' }
        }
        $script:TacheRetour = @{ t = $id; ok = $ok; texte = $texte; quand = (Get-Date) }
        $script:VerrouRelever = $true
        Write-Journal "Tâche déclarée faite : $texte"
    }
}

function Send-Accuses {
    <# Les accusés déposés par la fenêtre partent à Home Assistant ; un message fini quitte la file. #>
    param($Config)
    if ($null -eq $Config -or -not (Test-Path $script:SondeDir)) { return }
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'accuse-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -First 20)
    if (-not $fichiers.Count) { return }
    $finis = @()
    $file = @(Read-MessagesRiches)
    foreach ($f in $fichiers) {
        $a = $null
        try { $a = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        if ($null -eq $a) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue; continue }
        # Faille 2.2-1 (relecture) : l'accusé doit nommer un message de la file par son uid ET son numéro.
        $leSien = @($file | Where-Object { $_ -and [string](Get-PropOrDefault $_ 'uid' '') -eq [string](Get-PropOrDefault $a 'uid' '') })
        if (-not $leSien.Count -or [string](Get-PropOrDefault $leSien[0] 'id' '') -ne [string](Get-PropOrDefault $a 'message' '')) {
            Write-Journal 'Accusé sans message correspondant dans la file : ignoré.' 'WARN'
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue; continue
        }
        $corps = @{ id = $Config.id; secret = $Config.secret; message = [int]$a.message; etat = [string]$a.etat; detail = [string](Get-PropOrDefault $a 'detail' '') }
        $refuse = $false
        try {
            [void](Invoke-Ha -Chemin '/api/pc_parental/message' -Corps $corps -Config $Config)
        } catch {
            $code = 0
            try { $code = [int]$_.Exception.Response.StatusCode } catch { }
            # Réseau absent : on réessaiera ; refus de Home Assistant (message inconnu…) : on n'insiste pas.
            if ($code -eq 0 -or $code -ge 500) { break }
            # Faille 2.2-1 : tout refus (409 : Home Assistant n'a pas levé ce bloquant, limite pas encore passée ;
            # 404 : message inconnu…) laisse le message dans la file ; un bloquant revient à l'écran.
            $refuse = $true
        }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        if ($refuse) {
            if ([string](Get-PropOrDefault $leSien[0] 'bloquant' '') -eq 'parent' -and [string]$a.etat -ne 'affiche') {
                Write-Journal ("Accusé « {0} » refusé par Home Assistant : le message bloquant revient." -f [string]$a.etat) 'WARN'
                Set-MessageChamp -Uid ([string]$a.uid) -Nom 'relance' -Valeur ([string][DateTime]::UtcNow.Ticks) -SansLibere
            }
            continue
        }
        if ([string]$a.etat -in @('lu', 'libere_parent', 'libere_auto', 'expire')) { $finis += [string]$a.uid }
    }
    if ($finis.Count) {
        $liste = @(Read-MessagesRiches)
        foreach ($m in @($liste | Where-Object { $_ -and [string](Get-PropOrDefault $_ 'uid' '') -in $finis })) {
            # Faille 2.2-1 (relecture) : messages.json est modifiable par l'utilisateur ; on n'efface qu'un fichier
            # posé directement dans le dossier des médias, au nom que l'agent lui donne, jamais un joker.
            $fichier = [string](Get-PropOrDefault $m 'fichier' '')
            if (-not $fichier) { continue }
            try {
                $plein = [IO.Path]::GetFullPath($fichier)
                if ([IO.Path]::GetDirectoryName($plein) -eq [IO.Path]::GetFullPath($script:MediasDir) -and
                    [IO.Path]::GetFileName($plein) -match '^[0-9a-f]{1,32}\.[a-z0-9]{2,4}$' -and (Test-PasDeJonction $script:MediasDir)) {
                    Remove-Item -LiteralPath $plein -Force -ErrorAction SilentlyContinue
                }
            } catch { }
        }
        Write-MessagesRiches -Liste @($liste | Where-Object { $_ -and [string](Get-PropOrDefault $_ 'uid' '') -notin $finis })
    }
}

function Test-AuteurGestion {
    <# Ce fichier appartient-il au compte qui gère ce PC, session ouverte ? #>
    param($Fichier, [string]$Lecteur)
    $auteur = ''
    try { $auteur = $Fichier.GetAccessControl('Owner').GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { }
    # S-1-5-32-544 : Windows met le groupe Administrateurs comme propriétaire quand la session est élevée.
    return ([bool]$Lecteur -and @($Lecteur, 'S-1-5-32-544') -contains $auteur)
}

function Send-Actions {
    # Les actions du parent déposées par la fenêtre (action-*.json) partent à
    # Home Assistant avec le secret de ce PC ; puis l'espace est rafraîchi.
    # Seulement depuis le dossier de gestion, et seulement si le fichier appartient au compte de la session ouverte
    # et que ce compte administre le PC (la même règle que pour maison.json).
    param($Config)
    if ($null -eq $Config) { return }
    # Les gestes ne se lisent que dans le dossier de gestion ; un reste d'une ancienne fenêtre est retiré.
    foreach ($f in @(Get-ChildItem -Path $script:SondeDir -Filter 'action-*.json' -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        Write-Journal "Action de gestion hors du dossier de gestion : écartée ($($f.Name))." 'WARN'
    }
    if (-not $script:EstParent -or -not (Test-Path -LiteralPath $script:GestionDir)) { return }
    $fichiers = @(Get-ChildItem -LiteralPath $script:GestionDir -Filter 'action-*.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -eq '.json' } | Sort-Object LastWriteTime | Select-Object -First 5)
    if (-not $fichiers.Count) { return }
    $lecteur = Get-LecteurMaison
    $fait = $false
    foreach ($f in $fichiers) {
        $a = $null
        if (-not (Test-AuteurGestion -Fichier $f -Lecteur $lecteur)) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            Write-Journal "Action de gestion d'un compte qui ne gère pas ce PC : écartée ($($f.Name))." 'WARN'
            continue
        }
        try { $a = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
        if ($null -eq $a -or -not (Get-PropOrDefault $a 'action' '')) { continue }
        $corps = @{ id = $Config.id; secret = $Config.secret }
        foreach ($p in $a.PSObject.Properties) { if (@('id', 'secret') -notcontains $p.Name) { $corps[$p.Name] = $p.Value } }
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/parent' -Corps $corps -Config $Config
            $retour = [string](Get-PropOrDefault $r 'retour' '')
            if ($retour) { [void](Send-Message -Texte $retour -Titre 'Vision' -Secondes 6 -Son '') }
            $fait = $true
        } catch {
            Write-Journal "Action de gestion refusée : $_" 'WARN'
            # Home Assistant dit pourquoi (« Écris les heures comme 18:30 ») : on le répète plutôt qu'un refus muet.
            $pourquoi = ''
            try {
                $brut = ''
                if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $brut = [string]$_.ErrorDetails.Message }
                if ($brut) {
                    $refus = $brut | ConvertFrom-Json
                    $pourquoi = [string](Get-PropOrDefault $refus 'retour' '')
                    # 403 {"error":"module"} : la fonction appartient à un module coupé dans Vision.
                    if (-not $pourquoi -and [string](Get-PropOrDefault $refus 'error' '') -eq 'module') { $pourquoi = (T 'agent.fonction_coupee') }
                }
            } catch { }
            if (-not $pourquoi) { $pourquoi = (T 'agent.action_refusee') }
            [void](Send-Message -Texte $pourquoi -Titre 'Vision' -Secondes 8 -Son '')
            $fait = $true
        }
    }
    if ($fait) { Sync-Maison -Config $Config -Force $true }
}

function Send-Demandes {
    <#
        Le clic sur « Demander l'accès » a déposé un fichier dans le dossier
        de la sonde. On l'envoie à Home Assistant, qui prévient les parents,
        et on le dit : la demande ne part pas dans le vide.
    #>
    param($Config)
    if ($null -eq $Config -or -not (Test-Path $script:SondeDir)) { return }
    if (-not (Module-Actif 'demandes')) {
        # Module Demandes coupé : la fenêtre ne propose plus de demander ; ce qui serait resté en
        # route ne part pas (Home Assistant le refuserait), et ne repartira pas des jours plus tard.
        foreach ($f in @(Get-ChildItem -Path $script:SondeDir -Filter 'demande-*.json' -ErrorAction SilentlyContinue)) {
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            Write-Journal "Demande non envoyée (module Demandes coupé) : $($f.Name)."
        }
        return
    }
    $fichiers = @(Get-ChildItem -Path $script:SondeDir -Filter 'demande-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -First 5)
    foreach ($f in $fichiers) {
        $contenu = $null
        try { $contenu = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        if ($null -eq $contenu -or (-not (Get-PropOrDefault $contenu 'nom' '') -and (Get-PropOrDefault $contenu 'genre' '') -ne 'temps')) {
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            continue
        }
        $genre = [string](Get-PropOrDefault $contenu 'genre' 'apps')
        $libelle0 = [string](Get-PropOrDefault $contenu 'libelle' (Get-PropOrDefault $contenu 'nom' ''))
        if (((Get-Date) - $f.LastWriteTime).TotalHours -ge 24) {
            # Restée un jour sans pouvoir partir : on le dit, au lieu de l'envoyer à des parents qui ne l'attendent plus.
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            Write-Journal "Demande d'accès abandonnée après 24 h sans envoi : $libelle0." 'WARN'
            [void](Send-Message -Texte (T 'agent.demande_non_envoyee' @{ nom = $libelle0 }) -Titre 'Vision' -Secondes 8 -Son '')
            continue
        }
        if ($genre -eq 'temps') {
            # Une demande de temps part avec le prochain relevé, comme sur Android.
            $script:DemandeTemps = [int](Get-PropOrDefault $contenu 'minutes' 30)
            $script:DemandeTempsMotif = ([string](Get-PropOrDefault $contenu 'motif' '')).Trim()
            if ($script:DemandeTempsMotif.Length -gt 140) { $script:DemandeTempsMotif = $script:DemandeTempsMotif.Substring(0, 140) }
            # Pendant un blocage, le relevé part tout de suite au lieu d'attendre la fin du tour.
            $script:VerrouRelever = $true
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            Write-Journal "Demande de temps : $($script:DemandeTemps) min."
            [void](Send-Message -Texte (T 'agent.demande_temps_envoyee' @{ min = $script:DemandeTemps }) -Titre 'Vision' -Secondes 8 -Son '')
            continue
        }
        $libelle = [string](Get-PropOrDefault $contenu 'libelle' $contenu.nom)
        try {
            $r = Invoke-Ha -Chemin '/api/pc_parental/demande' -Corps @{
                id      = $Config.id
                secret  = $Config.secret
                genre   = $genre
                nom     = [string]$contenu.nom
                libelle = $libelle
                lien    = [string](Get-PropOrDefault $contenu 'lien' '')
                motif   = [string](Get-PropOrDefault $contenu 'motif' '')
                duree   = [string](Get-PropOrDefault $contenu 'duree' '')
                # HA 2.5.1 : une demande pour un logiciel emporte ses sites bloqués (une seule demande).
                sites   = @(Get-PropOrDefault $contenu 'sites' @() | ForEach-Object { [string]$_ })
            } -Config $Config
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            if ([string](Get-PropOrDefault $r 'error' '') -eq 'refus') {
                # Un parent a dit non il y a peu : la demande n'est pas repartie, et on dit jusqu'à quand.
                $attente = [string](Get-PropOrDefault $r 'retour' '')
                if (-not $attente) { $attente = (T 'agent.pas_redemander' @{ nom = $libelle }) }
                Write-Journal "Demande d'accès en attente après un refus : $libelle."
                [void](Send-Message -Texte $attente -Titre 'Vision' -Secondes 8 -Son '')
                continue
            }
            Write-Journal "Demande d'accès envoyée : $libelle."
            [void](Send-Message -Texte (T 'agent.demande_envoyee' @{ nom = $libelle }) `
                -Titre 'Vision' -Secondes 8 -Son '')
        } catch {
            # Home Assistant injoignable, en train de démarrer (404, 503), surchargé ou en erreur passagère (408, 429,
            # 5xx) : le fichier reste, on réessaiera au prochain passage. Seul un refus définitif (requête invalide,
            # appareil inconnu, module coupé) l'efface, et l'enfant le sait.
            $code = Get-CodeHttp $_
            if ($code -in @(400, 401, 403, 410, 413, 422)) {
                Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
                Write-Journal "Demande d'accès refusée par Home Assistant ($code) : $libelle : $_" 'WARN'
                [void](Send-Message -Texte (T 'agent.demande_non_envoyee' @{ nom = $libelle }) -Titre 'Vision' -Secondes 8 -Son '')
            } else {
                Write-Journal "Demande d'accès pas encore envoyée ($code), nouvel essai au prochain passage : $libelle : $_" 'WARN'
            }
            break
        }
    }
}

# 1.100.3 : réveil du relevé. Entre deux relevés (20 s), l'agent attend ses messages sur /api/pc_parental/attendre :
# Home Assistant garde la requête ouverte sans rien calculer et répond dès qu'un message est mis dans la file de ce
# PC. Le relevé part alors tout de suite. La requête est asynchrone (HttpClient) : l'attente du tour continue
# d'écouter les lancements de logiciels pendant ce temps. Sans réponse valable, on se rabat sur le relevé seul.
$script:AttenteDispo   = $false
$script:AttenteClient  = $null
$script:AttenteTache   = $null
$script:AttenteV       = $null
$script:AttenteEchecs  = 0
$script:AttenteReprise = [datetime]::MinValue

function Start-AttenteMessages {
    param($Config)
    if (-not $script:AttenteDispo -or $null -eq $Config -or -not $Config.id) { return }
    if ($null -ne $script:AttenteTache) { return }
    if ((Get-Date) -lt $script:AttenteReprise) { return }
    # Certificat non vérifié : le rappel de validation tournerait hors du fil de PowerShell. Relevé seul.
    if (Get-PropOrDefault $Config 'insecure' $false) { return }
    try {
        if ($null -eq $script:AttenteClient) {
            Add-Type -AssemblyName System.Net.Http
            $script:AttenteClient = New-Object System.Net.Http.HttpClient
            $script:AttenteClient.Timeout = [TimeSpan]::FromSeconds(70)
        }
        $corps = @{ id = $Config.id; secret = $Config.secret; delai = 25 }
        if ($null -ne $script:AttenteV) { $corps['v'] = $script:AttenteV }
        $contenu = New-Object System.Net.Http.StringContent(($corps | ConvertTo-Json -Compress), [Text.Encoding]::UTF8, 'application/json')
        $url = ($Config.url.TrimEnd('/')) + '/api/pc_parental/attendre'
        $script:AttenteTache = $script:AttenteClient.PostAsync($url, $contenu)
    } catch {
        $script:AttenteTache = $null
        Set-AttenteEchec
    }
}

function Set-AttenteEchec {
    # 5, 10, 20… secondes, jamais plus de 5 min : un Home Assistant ancien (404) ou injoignable n'est pas harcelé.
    $script:AttenteEchecs = [Math]::Min(6, $script:AttenteEchecs + 1)
    $script:AttenteReprise = (Get-Date).AddSeconds([Math]::Min(300, 5 * [Math]::Pow(2, $script:AttenteEchecs - 1)))
    $script:AttenteV = $null
}

function Test-AttenteMessages {
    <# Vrai quand Home Assistant vient de dire qu'un message attend ce PC : le relevé doit partir maintenant. #>
    $tache = $script:AttenteTache
    if ($null -eq $tache -or -not $tache.IsCompleted) { return $false }
    $script:AttenteTache = $null
    try {
        if ($tache.IsFaulted -or $tache.IsCanceled) { Set-AttenteEchec; return $false }
        $reponse = $tache.Result
        $texte = $reponse.Content.ReadAsStringAsync().Result
        $reponse.Dispose()
        if (-not $reponse.IsSuccessStatusCode) { Set-AttenteEchec; return $false }
        $r = $texte | ConvertFrom-Json
        $script:AttenteEchecs = 0
        $script:AttenteV = [int64](Get-PropOrDefault $r 'v' 0)
        return [bool](Get-PropOrDefault $r 'nouveau' $false)
    } catch {
        Set-AttenteEchec
        return $false
    }
}

function Wait-Tour {
    <#
        L'attente entre deux appels à Home Assistant n'est pas du repos.

        On n'y dort pas : on y écoute. Windows annonce chaque lancement de
        processus, et l'attente se réveille sur cette annonce — le logiciel
        interdit est refermé dans la seconde, pas au tour suivant. Deux
        secondes de sursis suffisaient déjà à ouvrir une bibliothèque de
        jeux ; vingt en faisaient une soirée.

        Le balayage complet reste, en filet. Espacé quand la veille écoute,
        resserré quand elle est muette : le filet ne se relâche que si le
        fil tient.
    #>
    param([int]$Secondes)

    $filet = if ($script:VeilleActive) { $script:BalayageApps } else { 2 }
    $fin = (Get-Date).AddSeconds($Secondes)
    $dernierBalayage = Get-Date
    while ((Get-Date) -lt $fin) {
        $restant = [int][Math]::Ceiling(($fin - (Get-Date)).TotalSeconds)
        if ($restant -lt 1) { break }
        # Dépannage ouvert : l'attente ne dure jamais plus de 2 s, pour prendre les commandes sans tarder.
        try { Invoke-EchangeDepannage -Config $script:ConfigCourante } catch { }
        if ($script:DepActif -or $script:DepEnCours.Count -gt 0) { $restant = [Math]::Min(2, $restant) }
        # 1.100.3 : un message attend ce PC, le relevé part sans finir le tour. L'attente regarde chaque seconde.
        if (Test-AttenteMessages) { break }
        Start-AttenteMessages -Config $script:ConfigCourante
        if ($null -ne $script:AttenteTache) { $restant = [Math]::Min(1, $restant) }
        # 1.121.0 : l'espace de la personne. Fenêtre ouverte dessus : un regard par seconde ; juste après un geste (la
        # télécommande), dix, sans jamais retarder l'annonce d'un logiciel lancé.
        try { Sync-Espace -Config $script:ConfigCourante } catch { Write-Journal "Espace : $_" 'WARN' }
        if (Test-GesteDepose) { try { Send-Gestes -Config $script:ConfigCourante } catch { Write-Journal "Plan : $_" 'WARN' } }
        if ((Get-Date) -lt $script:PlanVif) { try { Sync-Plan -Config $script:ConfigCourante } catch { Write-Journal "Plan : $_" 'WARN' } }
        if ((Get-Date) -lt $script:TableauVif) { try { Sync-Tableau -Config $script:ConfigCourante } catch { Write-Journal "Tableau de bord : $_" 'WARN' } }
        if ((Get-Date) -lt $script:EspaceVif -or (Get-Date) -lt $script:PlanVif -or (Get-Date) -lt $script:TableauVif) { $restant = [Math]::Min(1, $restant) }
        $vite = (Get-Date) -lt $script:EspaceVite
        if ($vite) {
            for ($i = 0; $i -lt 10; $i++) {
                if ((Test-EspaceDepose) -or (Test-GesteDepose) -or ($script:VeilleActive -and (Get-Event -SourceIdentifier $script:VeilleApps -ErrorAction SilentlyContinue))) { break }
                Start-Sleep -Milliseconds 100
            }
        }
        if ($script:VeilleActive) {
            $annonce = $(if ($vite) { Get-Event -SourceIdentifier $script:VeilleApps -ErrorAction SilentlyContinue | Select-Object -First 1 }
                         else { Wait-Event -SourceIdentifier $script:VeilleApps -Timeout $restant })
            if ($annonce) {
                $lancement = Read-Lancement -Annonce $annonce
                Remove-Event -EventIdentifier $annonce.EventIdentifier -ErrorAction SilentlyContinue
                Deny-Lancement -Nom $lancement.Nom -Identifiant $lancement.Id
            }
        } elseif (-not $vite) {
            Start-Sleep -Seconds ([Math]::Min(2, $restant))
        }
        if (((Get-Date) - $dernierBalayage).TotalSeconds -ge $filet) {
            $dernierBalayage = Get-Date
            Stop-LogicielsInterdits -Noms $script:AppsInterdites
            try { Send-Demandes -Config $script:ConfigCourante } catch { }
            try { Send-Actions -Config $script:ConfigCourante } catch { }
            try { Send-Codes -Config $script:ConfigCourante } catch { }
            try { Send-Questions -Config $script:ConfigCourante } catch { }
            try { Send-Accuses -Config $script:ConfigCourante } catch { }
        }
    }
}

$script:SafeSearchTable = [ordered]@{
    'google.com' = 'forcesafesearch.google.com'; 'www.google.com' = 'forcesafesearch.google.com'
    'google.fr' = 'forcesafesearch.google.com'; 'www.google.fr' = 'forcesafesearch.google.com'
    'youtube.com' = 'restrict.youtube.com'; 'www.youtube.com' = 'restrict.youtube.com'; 'm.youtube.com' = 'restrict.youtube.com'
    'youtubei.googleapis.com' = 'restrict.youtube.com'; 'youtube.googleapis.com' = 'restrict.youtube.com'
    'www.youtube-nocookie.com' = 'restrict.youtube.com'
    'bing.com' = 'strict.bing.com'; 'www.bing.com' = 'strict.bing.com'
    'duckduckgo.com' = 'safe.duckduckgo.com'; 'www.duckduckgo.com' = 'safe.duckduckgo.com'
}
# Adresses de secours si la résolution échoue (publiées par Google, Microsoft, DuckDuckGo).
$script:SafeSearchSecours = @{
    'forcesafesearch.google.com' = '216.239.38.120'; 'restrict.youtube.com' = '216.239.38.120'
    'strict.bing.com' = '204.79.197.220'; 'safe.duckduckgo.com' = '52.142.124.215'
}
$script:SafeSearchIps = @{}
$script:SafeSearchDepuis = [datetime]::MinValue

function Get-CiblesSafeSearch {
    <# Chaque nom vers l'adresse IPv4 de sa version sûre, résolue au plus une fois par jour. #>
    if (((Get-Date) - $script:SafeSearchDepuis).TotalHours -ge 24 -or $script:SafeSearchIps.Count -eq 0) {
        foreach ($cible in @($script:SafeSearchTable.Values | Sort-Object -Unique)) {
            $ip = $null
            try { $ip = ([System.Net.Dns]::GetHostAddresses($cible) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1).IPAddressToString } catch { }
            if (-not $ip) { $ip = $script:SafeSearchSecours[$cible] }
            $script:SafeSearchIps[$cible] = $ip
        }
        $script:SafeSearchDepuis = Get-Date
    }
    foreach ($nom in $script:SafeSearchTable.Keys) {
        $ip = $script:SafeSearchIps[$script:SafeSearchTable[$nom]]
        if ($ip) { [pscustomobject]@{ Nom = $nom; Ip = $ip } }
    }
}

function Sync-Hosts {
    <#
        Home Assistant décide par **site** — « youtube.com » — parce que
        personne ne veut trancher sur « m.youtube.com » puis sur
        « r3---sn-4g5e6ne7.googlevideo.com ». Le fichier hosts, lui, ne
        connaît pas les jokers : il faut donc nommer chaque sous-domaine.

        On les prend là où ils passent — le cache DNS de la machine — et on
        garde ceux qu'on bloquait déjà, sinon un sous-domaine sorti du cache
        redeviendrait joignable le temps d'une résolution.

        Les adresses épargnées traversent tout cela sans être touchées :
        c'est exactement ce qu'on leur demande.

        1.93.2 (perte d'images par seconde chez un Demandeur) : même entrée, même bloc, mais plus de comparaison de
        chaque site à chaque nom (717 × 7 000 « -like », ~15 s par tour) ni d'ajouts dans un tableau. Les noms
        candidats sont rangés une fois sous chacun de leurs domaines parents : un site retrouve les siens en une
        recherche. L'ordre et le plafond par site restent ceux d'avant (essai/banc_sync_hosts.ps1, hosts_*_essai.ps1).
        -Flush $false : le vidage du cache DNS est laissé à l'appelant, qui le regroupe (Invoke-FlushDnsGroupe).
    #>
    param([string[]]$Sites, [string[]]$Exceptions = @(), [string[]]$Vus = @(),
          [string[]]$Dangereux = @(), [bool]$SafeSearch = $false, [bool]$Flush = $true)

    $epargnees = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($e in $Exceptions) {
        if ($e) { [void]$epargnees.Add($e.Trim().ToLowerInvariant()) }
    }

    # Lecture directe (UTF-8, marque d'ordre retirée comme le faisait Get-Content -Encoding UTF8) : ~15 000 lignes.
    $actuel = [string[]]@()
    if (Test-Path $script:HostsPath) {
        $actuel = [IO.File]::ReadAllLines($script:HostsPath, [Text.Encoding]::UTF8)
    }

    $debut = [array]::IndexOf($actuel, $script:MarqueDebut)
    $fin   = [array]::IndexOf($actuel, $script:MarqueFin)

    # Les candidats : les noms vus ce tour-ci et ce que nous bloquions déjà (notre mémoire des sous-domaines),
    # sans doublon (à la casse près) et dans l'ordre alphabétique de Sort-Object, qui décide lesquels entrent
    # quand un site atteint son plafond.
    $uniques = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $liste = New-Object 'System.Collections.Generic.List[string]'
    foreach ($v in $Vus) { if ($v -and $uniques.Add($v)) { $liste.Add($v) } }
    if ($debut -ge 0 -and $fin -gt ($debut + 1)) {
        for ($i = $debut + 1; $i -lt $fin; $i++) {
            $bouts = $actuel[$i].Split([char[]]@(' ', "`t"), [StringSplitOptions]::RemoveEmptyEntries)
            if ($bouts.Count -ge 2) {
                $n = $bouts[1].ToLowerInvariant()
                if ($uniques.Add($n)) { $liste.Add($n) }
            }
        }
    }
    $candidats = $liste.ToArray()
    [array]::Sort($candidats, [StringComparer]::CurrentCultureIgnoreCase)

    # Chaque candidat sous chacun de ses domaines parents : « a.b.site.com » sous « b.site.com », « site.com »
    # et « com ». C'est exactement ce que « -like "*.$domaine" » reconnaissait, sans tout comparer à tout.
    $parents = New-Object 'System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[string]]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($c in $candidats) {
        $p = $c.IndexOf('.')
        while ($p -ge 0 -and $p -lt $c.Length - 1) {
            $parent = $c.Substring($p + 1)
            $sous = $null
            if (-not $parents.TryGetValue($parent, [ref]$sous)) {
                $sous = New-Object 'System.Collections.Generic.List[string]'
                $parents[$parent] = $sous
            }
            $sous.Add($c)
            $p = $c.IndexOf('.', $p + 1)
        }
    }

    $lignes = New-Object 'System.Collections.Generic.List[string]'
    foreach ($site in $Sites) {
        if (-not $site) { continue }
        $domaine = $site.Trim().ToLowerInvariant() -replace '^https?://', '' -replace '/.*$', ''
        if (-not $domaine) { continue }
        $noms = New-Object System.Collections.Generic.List[string]
        foreach ($n in @($domaine, "www.$domaine")) {
            if (-not $noms.Contains($n)) { $noms.Add($n) }
        }
        $sous = $null
        if ($parents.TryGetValue($domaine, [ref]$sous)) {
            foreach ($c in $sous) {
                if ($noms.Count -ge $script:MaxSousDomaines) { break }
                if (-not $noms.Contains($c)) { $noms.Add($c) }
            }
        }
        foreach ($n in $noms) {
            if ($epargnees.Contains($n)) { continue }
            $lignes.Add("0.0.0.0 $n")
            $lignes.Add(":: $n")
        }
    }

    # Les domaines signales dangereux : pas de sous-domaines a deviner, la
    # liste donne des noms exacts. Une exception les epargne comme le reste :
    # cent cinquante mille domaines signales par des tiers, c'est cent
    # cinquante mille occasions de se tromper, et il faut pouvoir dire
    # « celui-la, je le connais ».
    foreach ($d in $Dangereux) {
        if (-not $d) { continue }
        $nom = $d.Trim().ToLowerInvariant()
        if (-not $nom) { continue }
        if ($epargnees.Contains($nom)) { continue }
        $lignes.Add("0.0.0.0 $nom")
        $lignes.Add(":: $nom")
    }

    # SafeSearch et YouTube restreint (1.79.0), comme l'appli Android : les moteurs de recherche
    # pointent vers leur version sûre. Seulement là où Home Assistant le demande (catégorie Adulte
    # coupée) ; le DNS chiffré des navigateurs étant coupé, le fichier hosts fait foi.
    if ($SafeSearch) {
        # 1.118.1 : un nom déjà fermé le reste. Avec deux lignes pour le même nom, Windows essaie aussi la seconde
        # adresse : YouTube fermé se rouvrait en mode restreint.
        $fermes = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($l in $lignes) { if ($l.StartsWith('0.0.0.0 ')) { [void]$fermes.Add($l.Substring(8)) } }
        foreach ($paire in (Get-CiblesSafeSearch)) {
            if ($epargnees.Contains($paire.Nom) -or $fermes.Contains($paire.Nom)) { continue }
            $lignes.Add(('{0} {1}' -f $paire.Ip, $paire.Nom))
        }
    }

    $voulu = New-Object 'System.Collections.Generic.List[string]'
    if ($debut -ge 0 -and $fin -gt $debut) {
        for ($i = 0; $i -lt $debut; $i++) { $voulu.Add($actuel[$i]) }
        for ($i = $fin + 1; $i -lt $actuel.Count; $i++) { $voulu.Add($actuel[$i]) }
    } else {
        foreach ($l in $actuel) { $voulu.Add($l) }
    }
    if ($lignes.Count -gt 0) {
        $voulu.Add($script:MarqueDebut)
        $voulu.AddRange($lignes)
        $voulu.Add($script:MarqueFin)
    }

    $avant = ($actuel -join "`n")
    $apres = ($voulu.ToArray() -join "`n")
    if ($avant -eq $apres) { return }

    try {
        # 1.118.1 : un autre programme peut tenir le fichier un instant, et une écriture coupée le laisse vide (tout
        # rouvert jusqu'au tour suivant) : on réessaie aussitôt.
        for ($essai = 1; ; $essai++) {
            try { Set-Content -Path $script:HostsPath -Value $voulu.ToArray() -Encoding UTF8 -Force -ErrorAction Stop; break }
            catch { if ($essai -ge 8) { throw }; Start-Sleep -Milliseconds 400 }
        }
        if ($Flush) { ipconfig /flushdns | Out-Null } else { $script:FlushDnsDemande = $true }
        Write-Journal "Fichier hosts mis à jour ($($lignes.Count) entrées)."
    } catch {
        Write-Journal "Écriture du fichier hosts impossible : $_" 'WARN'
    }
}

function Get-EmpreinteHosts {
    <# Ce qui dit, sans le relire, si le fichier hosts a bougé depuis notre dernier passage : date et taille. #>
    try {
        $f = Get-Item -LiteralPath $script:HostsPath -ErrorAction Stop
        return ('{0}|{1}' -f $f.LastWriteTimeUtc.Ticks, $f.Length)
    } catch {
        return ''
    }
}

function Test-SousDomaineNouveau {
    <#
        Un nom vu pour la première fois depuis la dernière reconstruction est-il un sous-domaine d'un site bloqué ?
        Seuls les noms nouveaux sont examinés : en régime établi, une poignée de recherches par tour.
    #>
    param([string[]]$Vus)
    $etat = $script:HostsEtat
    $trouve = $false
    foreach ($v in $Vus) {
        if (-not $v -or -not $etat.Vus.Add($v)) { continue }
        $n = $v.ToLowerInvariant()
        if ($etat.Epargnees.Contains($n)) { continue }
        $p = $n.IndexOf('.')
        while ($p -ge 0 -and $p -lt $n.Length - 1) {
            if ($etat.Sites.Contains($n.Substring($p + 1))) { $trouve = $true; break }
            $p = $n.IndexOf('.', $p + 1)
        }
    }
    return $trouve
}

function Sync-HostsSiNecessaire {
    <#
        1.93.2 (décision du projet) : c'est Home Assistant qui dit quand le fichier hosts doit changer. Chaque réponse au
        relevé porte « hosts_version », l'empreinte de ce que l'agent met dans le bloc (sites, exceptions, version de
        la liste noire, SafeSearch). Tant qu'elle ne bouge pas, l'agent ne reconstruit rien, sauf :
          - un sous-domaine nouveau d'un site bloqué apparaît dans le cache DNS (il doit rejoindre le blocage) ;
          - le fichier hosts a été modifié par quelqu'un d'autre (date ou taille) : on remet notre bloc ;
          - par sécurité, toutes les 10 minutes.
        Sans version (Home Assistant plus ancien, décision gardée hors ligne), l'empreinte est calculée ici sur les
        mêmes entrées : le comportement reste sûr.
    #>
    param([string]$Version = '', [string[]]$Sites, [string[]]$Exceptions = @(), [string[]]$Vus = @(),
          [string[]]$Dangereux = @(), [bool]$SafeSearch = $false, [bool]$Flush = $true)

    $Sites = @($Sites | Where-Object { $_ })
    $Exceptions = @($Exceptions | Where-Object { $_ })
    $Dangereux = @($Dangereux)
    if (-not $Version) {
        $texte = (($Sites -join ',') + '|' + ($Exceptions -join ',') + '|' + ($Dangereux -join ','))
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $Version = 'local-' + [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($texte))).Replace('-', '') }
        finally { $sha.Dispose() }
    }
    # Les tailles en plus de la version : une décision incohérente avec sa version se reconstruit quand même.
    $cle = '{0}|{1}|{2}|{3}|{4}' -f $Version, $Sites.Count, $Exceptions.Count, $Dangereux.Count, $SafeSearch
    $etat = $script:HostsEtat
    if ($etat -and $etat.Cle -eq $cle -and ((Get-Date) - $etat.Depuis).TotalSeconds -lt $script:HostsSecuriteSecondes -and
            $etat.Fichier -eq (Get-EmpreinteHosts)) {
        if (-not (Test-SousDomaineNouveau -Vus $Vus)) { return $false }
    }

    $chrono = [Diagnostics.Stopwatch]::StartNew()
    Sync-Hosts -Sites $Sites -Exceptions $Exceptions -Vus $Vus -Dangereux $Dangereux -SafeSearch $SafeSearch -Flush $Flush
    $chrono.Stop()
    $script:HostsDureeMs = [int]$chrono.Elapsed.TotalMilliseconds

    $sitesConnus = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($s in $Sites) {
        $d = $s.Trim().ToLowerInvariant() -replace '^https?://', '' -replace '/.*$', ''
        if ($d) { [void]$sitesConnus.Add($d) }
    }
    $epargnees = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $Exceptions) { [void]$epargnees.Add($e.Trim().ToLowerInvariant()) }
    $vusConnus = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($v in $Vus) { if ($v) { [void]$vusConnus.Add($v) } }
    $script:HostsEtat = @{
        Cle = $cle; Depuis = (Get-Date); Fichier = (Get-EmpreinteHosts)
        Sites = $sitesConnus; Epargnees = $epargnees; Vus = $vusConnus
    }
    return $true
}

function Get-ChargeAgent {
    <#
        1.93.2 : ce que l'agent coûte à la machine, pour Home Assistant. Processeur en % d'**une** machine entière
        (tous cœurs confondus) depuis le relevé précédent, mémoire de travail en Mo, durée de la dernière
        reconstruction du fichier hosts en ms.
    #>
    try {
        $proc = [Diagnostics.Process]::GetCurrentProcess()
        $proc.Refresh()
        $maintenant = Get-Date
        $cpu = $proc.TotalProcessorTime
        $pct = $null
        if ($script:ChargePrecedente) {
            $mur = ($maintenant - $script:ChargePrecedente.Quand).TotalMilliseconds
            if ($mur -gt 0) {
                $pct = [math]::Round(100.0 * ($cpu - $script:ChargePrecedente.Cpu).TotalMilliseconds / $mur / [Environment]::ProcessorCount, 1)
            }
        }
        $script:ChargePrecedente = @{ Quand = $maintenant; Cpu = $cpu }
        return @{ cpu_pct = $pct; mem_mo = [math]::Round($proc.WorkingSet64 / 1MB, 1); hosts_ms = $script:HostsDureeMs }
    } catch {
        return $null
    }
}

function Invoke-FlushDnsGroupe {
    <# Un seul vidage du cache DNS par tour, même si le filtre DNS et le fichier hosts ont changé tous les deux. #>
    if ($script:FlushDnsDemande) {
        $script:FlushDnsDemande = $false
        ipconfig /flushdns | Out-Null
    }
}

function Disable-DnsChiffre {
    <#
        Sans cela, Chrome, Edge et Firefox résolvent les noms eux-mêmes en
        DNS-over-HTTPS et ignorent le fichier hosts.
    #>
    $politiques = @(
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Google\Chrome';    Nom = 'DnsOverHttpsMode'; Valeur = 'off' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';   Nom = 'DnsOverHttpsMode'; Valeur = 'off' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Enabled'; Valeur = 0 },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Locked';  Valeur = 1 }
    )
    foreach ($p in $politiques) {
        try {
            if (-not (Test-Path $p.Chemin)) {
                New-Item -Path $p.Chemin -Force | Out-Null
            }
            $type = if ($p.Valeur -is [int]) { 'DWord' } else { 'String' }
            New-ItemProperty -Path $p.Chemin -Name $p.Nom -Value $p.Valeur `
                -PropertyType $type -Force | Out-Null
        } catch {
            Write-Journal "Politique DNS « $($p.Nom) » non appliquée : $_" 'WARN'
        }
    }
}

function Enable-DnsChiffre {
    <#
        L'inverse, comme à la désinstallation : les navigateurs reprennent
        leur réglage. Sert quand le module « Filtrage web » est coupé.
    #>
    foreach ($p in @(
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Google\Chrome';  Nom = 'DnsOverHttpsMode' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Nom = 'DnsOverHttpsMode' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Enabled' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Locked' }
    )) {
        Remove-ItemProperty -Path $p.Chemin -Name $p.Nom -ErrorAction SilentlyContinue
    }
}

function Sync-DnsChiffre {
    <# Pose ou retire les politiques DNS des navigateurs selon le module « Filtrage web », une fois par changement. #>
    param([bool]$Actif)
    if ($null -ne $script:DohPose -and [bool]$script:DohPose -eq $Actif) { return }
    if ($Actif) {
        Disable-DnsChiffre
    } else {
        Enable-DnsChiffre
        Write-Journal 'Filtrage web coupé : politiques DNS des navigateurs rendues.'
    }
    $script:DohPose = $Actif
}

# --------------------------------------------------------- Mise à jour

function Invoke-MiseAJour {
    <#
        Home Assistant héberge le client. Quand il annonce une version
        différente de celle qui tourne, on la récupère, on vérifie son
        empreinte, on remplace le script, puis on redémarre la tâche.
    #>
    param($Config, $Maj)

    $version = [string]$Maj.version
    $attendu = ([string]$Maj.sha256).ToLowerInvariant()
    if (-not $version -or -not $attendu) { return }

    $url = ($Config.url.TrimEnd('/')) + [string]$Maj.url
    Write-Journal "Mise à jour proposée : $($script:Version) → $version."

    $temporaire = Join-Path $script:Racine 'agent.nouveau.ps1'
    try {
        # 1.90.1 : sans -UseBasicParsing, Windows PowerShell 5.1 passe par le moteur d'Internet Explorer, absent
        # pour le compte SYSTEM qui fait tourner l'agent : le téléchargement échouait à chaque relevé.
        $parametres = @{
            Uri             = $url
            OutFile         = $temporaire
            TimeoutSec      = 60
            UseBasicParsing = $true
        }
        if (Get-PropOrDefault $Config 'insecure' $false) {
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $parametres['SkipCertificateCheck'] = $true
            } else {
                [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
            }
        }
        Invoke-WebRequest @parametres | Out-Null
    } catch {
        Write-Journal "Téléchargement de la mise à jour impossible : $_" 'WARN'
        return
    }

    $obtenu = (Get-FileHash -Path $temporaire -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($obtenu -ne $attendu) {
        Write-Journal ("Empreinte incorrecte, mise à jour abandonnée " +
            "(attendu $attendu, obtenu $obtenu).") 'WARN'
        Remove-Item $temporaire -Force -ErrorAction SilentlyContinue
        return
    }

    # Un script vide ou tronqué laisserait la machine sans agent.
    $err = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $temporaire, [ref]$null, [ref]$err)
    if ($err -and $err.Count -gt 0) {
        Write-Journal "Le script reçu est invalide, mise à jour abandonnée." 'WARN'
        Remove-Item $temporaire -Force -ErrorAction SilentlyContinue
        return
    }

    try {
        Copy-Item -Path $script:MoiMeme -Destination (
            Join-Path $script:Racine 'agent.precedent.ps1') -Force -ErrorAction SilentlyContinue
        Move-Item -Path $temporaire -Destination $script:MoiMeme -Force
    } catch {
        Write-Journal "Remplacement du script impossible : $_" 'WARN'
        return
    }

    Write-Journal "Mise à jour en $version installée, redémarrage de l'agent."

    # On relance la tâche depuis un processus détaché : celui-ci doit
    # d'abord laisser le temps à l'instance actuelle de se terminer.
    $relance = "Start-Sleep -Seconds 8; Start-ScheduledTask -TaskName '$($script:NomTache)'"
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-Command', $relance
    ) | Out-Null

    exit 0
}

# ------------------------------------------------------------ Mémoire locale

function Read-Etat {
    if (Test-Path $script:EtatPath) {
        try { return (Get-Content $script:EtatPath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
    }
    return $null
}

# 1.112.0 : les autres adresses de Home Assistant (externe, interne, IP locale), reçues à chaque relevé et gardées
# dans etat.json. L'agent n'en connaissait qu'une, celle de l'installation : un portable installé avec l'adresse
# de la maison ne joignait plus rien en voyage.
$script:AdressesHa     = @()
$script:UrlInstallee   = ''
$script:BasculeEssai   = [datetime]::MinValue

function Find-AdresseHa {
    <#
        Home Assistant ne répond plus à l'adresse courante : on essaie les autres (celle de l'installation, puis
        celles que Home Assistant a données). La première qui répond comme Vision (/api/pc_parental/client/version)
        devient l'adresse courante, en mémoire seulement : config.json garde l'adresse de l'installation, qui
        repasse en tête au prochain démarrage. Une tentative par minute au plus.
    #>
    param($Config)
    if (((Get-Date) - $script:BasculeEssai).TotalSeconds -lt 60) { return $false }
    $script:BasculeEssai = Get-Date
    $actuelle = ([string]$Config.url).TrimEnd('/')
    $vues = @{}
    foreach ($a in @(@($script:UrlInstallee) + @($script:AdressesHa))) {
        $a = ([string]$a).TrimEnd('/')
        if (-not $a -or $a -eq $actuelle -or $vues.ContainsKey($a) -or $a -notmatch '^https?://') { continue }
        $vues[$a] = $true
        try {
            $r = Invoke-WebRequest -Uri ($a + '/api/pc_parental/client/version') -Method Get -UseBasicParsing -TimeoutSec 8
            $v = $null
            try { $v = ([Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json) } catch { }
            if ($null -ne $v -and (Get-PropOrDefault $v 'version' '')) {
                $Config.url = $a
                Write-Journal "Home Assistant injoignable à $actuelle : bascule sur $a."
                return $true
            }
        } catch { }
    }
    return $false
}

function Save-Etat {
    param($Decision)
    try {
        # « modules » : la grâce hors ligne applique la dernière décision avec les modules de ce moment-là.
        # « dns_pose » : un filtre DNS posé avant un redémarrage de l'agent se retire même s'il n'est plus voulu.
        # 1.102.1 : « ecran_verrou » aussi. Sans lui, Home Assistant injoignable (redémarrage, mise à jour), la décision
        # gardée passait pour celle d'un Home Assistant ancien : retour à la déconnexion de Windows, et l'enfant qui
        # tapait son code retombait sur l'écran de connexion au lieu de l'écran de blocage de Vision.
        # 1.120.0 : « agenda », les prochaines fermetures (Update-DecisionGardee). Écrit à côté puis déplacé : une
        # coupure de courant ne laisse plus un fichier à moitié écrit, donc un PC sans décision au démarrage.
        $tmp = $script:EtatPath + '.tmp'
        @{
            action     = $Decision.action
            agenda     = (Get-PropOrDefault $Decision 'agenda' $null)
            ecran_verrou = (Get-PropOrDefault $Decision 'ecran_verrou' $null)
            apps       = @($Decision.apps)
            sites      = @($Decision.sites)
            exceptions = @(Get-PropOrDefault $Decision 'exceptions' @())
            modules    = $script:Modules
            dns_pose   = $script:DnsPose
            adresses   = @($script:AdressesHa)
            quand      = (Get-Date).ToString('o')
        } | ConvertTo-Json -Depth 6 | Set-Content -Path $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $script:EtatPath -Force
    } catch { }
}

# -------------------------------------------------------------- Boucle

function Invoke-AutoDesinstallation {
    <#
        Le PC a ete supprime dans Home Assistant : l'agent n'a plus rien a
        faire ici. Il remet la machine dans l'etat ou il l'a trouvee, previent
        Home Assistant que c'est fait, puis s'efface lui-meme.

        L'ordre compte : on rend d'abord la machine libre (hosts, DNS, sonde),
        on confirme ensuite, et on ne supprime la tache et les dossiers qu'en
        dernier — un echec en cours de route laisse donc un PC utilisable et
        un agent qui reessaiera au prochain tour.
    #>
    param($Config)

    Write-Journal "Ce PC a ete retire de Home Assistant : desinstallation."

    try { Sync-Hosts -Sites @() } catch {
        Write-Journal "Nettoyage du fichier hosts : $_" 'WARN'
    }
    try { $script:DnsPose = 'a-remettre'; Set-DnsFiltrant -Serveurs @() } catch {
        Write-Journal "Retrait du filtre DNS : $_" 'WARN'
    }
    foreach ($p in @(
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Google\Chrome';  Nom = 'DnsOverHttpsMode' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Nom = 'DnsOverHttpsMode' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Enabled' },
        @{ Chemin = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'; Nom = 'Locked' }
    )) {
        Remove-ItemProperty -Path $p.Chemin -Name $p.Nom -ErrorAction SilentlyContinue
    }

    # La sonde tourne dans la session de l'utilisateur : elle survivrait.
    try {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like '*HAParental*sonde.ps1*' -or $_.CommandLine -like '*HAParental-session\son.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch { }

    # Confirmation : sans elle, Home Assistant garderait la consigne.
    try {
        $corps = @{
            id          = $Config.id
            secret      = $Config.secret
            host        = $env:COMPUTERNAME
            version     = $script:Version
            uninstalled = $true
        }
        [void](Invoke-Ha -Chemin '/api/pc_parental/poll' -Corps $corps -Config $Config)
    } catch {
        Write-Journal "Confirmation non transmise : $_" 'WARN'
    }

    # Le menage final se fait apres notre sortie : on ne peut pas supprimer
    # le dossier depuis lequel on s'execute, ni la tache qui nous porte.
    $menage = @(
        "Start-Sleep -Seconds 5",
        "Unregister-ScheduledTask -TaskName '$($script:NomTache)' -Confirm:`$false -ErrorAction SilentlyContinue",
        "Remove-Item -LiteralPath '$($script:Racine)' -Recurse -Force -ErrorAction SilentlyContinue",
        "Remove-Item -LiteralPath '$($script:SondeDir)' -Recurse -Force -ErrorAction SilentlyContinue",
        "Remove-Item -LiteralPath '$($script:GestionDir)' -Recurse -Force -ErrorAction SilentlyContinue"
    ) -join '; '
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $menage
    )
    Write-Journal "Desinstallation terminee. L'agent s'arrete."
}

# ------------------------------------------------ Processus et demarrage
#
# Ce qui tourne sur la machine, et ce qui s'y lance tout seul : cles Run et
# dossier Demarrage, taches planifiees et services d'editeurs tiers,
# processus en cours. L'agent le releve toutes les dix minutes ; Home
# Assistant le fait classer, un adulte tranche, et l'agent applique.
#
# Deux regles ne souffrent aucune exception :
#   * rien de ce qui fait Windows n'est touche -- C:\Windows, signature
#     « Microsoft Windows », services signes Microsoft, la liste ci-dessous ;
#   * tout ce qui est change se defait. Le registre de ce qu'on a modifie
#     vit dans processus.json, avec l'etat d'origine, et l'agent restaure
#     tout ce que Home Assistant ne demande plus.

$script:InventaireSecondes = 600
$script:DernierInventaire  = [datetime]::MinValue
$script:SigParChemin       = @{}
$script:ProcessusJournal   = Join-Path $script:Racine 'processus.json'
$script:DernieresConsignes = ''
$script:DerniereSyncProcessus = [datetime]::MinValue
$script:ProcessusProteges  = @(
    'system', 'registry', 'idle', 'smss', 'csrss', 'wininit', 'winlogon',
    'services', 'lsass', 'svchost', 'dwm', 'explorer', 'sihost',
    'taskhostw', 'fontdrvhost', 'conhost', 'ctfmon', 'audiodg', 'spoolsv',
    'msmpeng', 'nissrv', 'securityhealthservice', 'securityhealthsystray',
    'mpdefendercoreservice', 'powershell', 'pwsh'
)
$script:CleRun      = 'Software\Microsoft\Windows\CurrentVersion\Run'
$script:CleRun32    = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
$script:CleApprouve = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

function Get-ValeurRegistre {
    <# Une valeur du registre, ou $null -- sans lever sous StrictMode. #>
    param([string]$Cle, [string]$Nom)
    try {
        $k = Get-Item -LiteralPath $Cle -ErrorAction Stop
        return $k.GetValue($Nom, $null)
    } catch { return $null }
}

function Get-SignatureFichier {
    param([string]$Chemin)
    $vide = @{ signataire = ''; statut = 'inconnu'; editeur = ''; description = '' }
    if (-not $Chemin -or -not (Test-Path -LiteralPath $Chemin -PathType Leaf)) { return $vide }
    if ($script:SigParChemin.ContainsKey($Chemin)) { return $script:SigParChemin[$Chemin] }
    $fiche = @{ signataire = ''; statut = 'inconnu'; editeur = ''; description = '' }
    try {
        $sig = Get-AuthenticodeSignature -FilePath $Chemin -ErrorAction Stop
        $fiche.statut = [string]$sig.Status
        if ($sig.SignerCertificate) {
            $cn = ([string]$sig.SignerCertificate.Subject -split ',' |
                Where-Object { $_.Trim() -like 'CN=*' } | Select-Object -First 1)
            if ($cn) { $fiche.signataire = ($cn -replace '^\s*CN=', '').Trim('"', ' ') }
        }
    } catch { $fiche.statut = 'illisible' }
    try {
        $v = (Get-Item -LiteralPath $Chemin -ErrorAction Stop).VersionInfo
        $fiche.editeur = [string]$v.CompanyName
        $fiche.description = [string]$v.FileDescription
    } catch { }
    $script:SigParChemin[$Chemin] = $fiche
    return $fiche
}

function Test-Protege {
    param([string]$Chemin, [string]$Signataire, [string]$Exe, [string]$Genre)
    if ($script:ProcessusProteges -contains $Exe.ToLowerInvariant()) { return $true }
    $bas = $Chemin.ToLowerInvariant()
    if ($bas.StartsWith(($env:windir + '\').ToLowerInvariant())) { return $true }
    $s = $Signataire.ToLowerInvariant()
    if ($s.StartsWith('microsoft windows')) { return $true }
    if ($Genre -eq 'service' -and $s.StartsWith('microsoft')) { return $true }
    return $false
}

function Get-CheminCommande {
    <# L'executable d'une ligne de commande : « "C:\a b\x.exe" -min », « C:\x.exe /s ». #>
    param([string]$Commande)
    if (-not $Commande) { return '' }
    $c = [Environment]::ExpandEnvironmentVariables($Commande.Trim())
    if ($c.StartsWith('"')) {
        $fin = $c.IndexOf('"', 1)
        if ($fin -gt 1) { return $c.Substring(1, $fin - 1) }
    }
    $m = [regex]::Match($c, '^(.+?\.(exe|com|bat|cmd|lnk))(\s|$)', 'IgnoreCase')
    if ($m.Success) { return $m.Groups[1].Value }
    return ($c -split '\s+')[0]
}

function Get-CibleRaccourci {
    param([string]$Lnk)
    try {
        $shell = New-Object -ComObject WScript.Shell
        return [string]$shell.CreateShortcut($Lnk).TargetPath
    } catch { return '' }
}

function Get-RacinesUtilisateurs {
    <# Les ruches chargees des vrais comptes (S-1-5-21-...), pas celles du systeme. #>
    return @(
        Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^S-1-5-21-[\d-]+$' } |
            ForEach-Object { 'Registry::HKEY_USERS\' + $_.PSChildName }
    )
}

function Get-EmplacementsDemarrage {
    <#
        Chaque endroit d'ou Windows lance quelque chose a l'ouverture de
        session, avec la cle StartupApproved qui dit s'il est active.
        L'identifiant ne porte pas le SID : la meme entree sur quatre PC doit
        etre la meme ligne a Home Assistant.
    #>
    $sortie = @()
    $racines = @(@{ Racine = 'Registry::HKEY_LOCAL_MACHINE'; Portee = 'M' }) +
               @(Get-RacinesUtilisateurs | ForEach-Object { @{ Racine = $_; Portee = 'U' } })
    foreach ($r in $racines) {
        foreach ($variante in @(
            @{ Cle = $script:CleRun;   Approuve = 'Run';   Suffixe = '' },
            @{ Cle = $script:CleRun32; Approuve = 'Run32'; Suffixe = '32' }
        )) {
            $chemin = Join-Path $r.Racine $variante.Cle
            $cle = Get-Item -LiteralPath $chemin -ErrorAction SilentlyContinue
            if ($null -eq $cle) { continue }
            foreach ($nom in @($cle.GetValueNames())) {
                if (-not $nom) { continue }
                $sortie += @{
                    Id       = ('RUN-{0}{1}|{2}' -f $r.Portee, $variante.Suffixe, $nom)
                    Nom      = $nom
                    Commande = [string]$cle.GetValue($nom)
                    Approuve = (Join-Path $r.Racine ($script:CleApprouve + '\' + $variante.Approuve))
                    Valeur   = $nom
                }
            }
        }
    }
    # Dossiers Demarrage : celui de chaque profil, et le commun.
    $dossiers = @(@{ Dossier = (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\StartUp');
                     Portee = 'M'; Racine = 'Registry::HKEY_LOCAL_MACHINE' })
    foreach ($racine in (Get-RacinesUtilisateurs)) {
        $sid = ($racine -split '\\')[-1]
        $profil = [string](Get-ValeurRegistre ("Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid") 'ProfileImagePath')
        if ($profil) {
            $dossiers += @{ Dossier = (Join-Path $profil 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup');
                            Portee = 'U'; Racine = $racine }
        }
    }
    foreach ($d in $dossiers) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d.Dossier -File -ErrorAction SilentlyContinue)) {
            if ($f.Name -ieq 'desktop.ini') { continue }
            $cible = if ($f.Extension -ieq '.lnk') { Get-CibleRaccourci $f.FullName } else { $f.FullName }
            $sortie += @{
                Id       = ('DOSSIER-{0}|{1}' -f $d.Portee, $f.Name)
                Nom      = [IO.Path]::GetFileNameWithoutExtension($f.Name)
                Commande = $cible
                Approuve = (Join-Path $d.Racine ($script:CleApprouve + '\StartupFolder'))
                Valeur   = $f.Name
            }
        }
    }
    return $sortie
}

function Test-DemarrageActif {
    param([string]$Approuve, [string]$Valeur)
    $octets = Get-ValeurRegistre $Approuve $Valeur
    if ($null -eq $octets -or @($octets).Count -eq 0) { return $true }
    # Premier octet pair : active (02, 06) ; impair : desactive (03, 07).
    return ((@($octets)[0] -band 1) -eq 0)
}

function Get-Inventaire {
    $items = @()

    foreach ($e in (Get-EmplacementsDemarrage)) {
        $chemin = Get-CheminCommande $e.Commande
        $sig = Get-SignatureFichier $chemin
        $exe = [IO.Path]::GetFileNameWithoutExtension($chemin).ToLowerInvariant()
        if (Test-Protege $chemin $sig.signataire $exe 'demarrage') { continue }
        $items += @{
            g = 'demarrage'; id = $e.Id; nom = $e.Nom; exe = $exe; chemin = $chemin
            commande = $e.Commande; signataire = $sig.signataire; statut = $sig.statut
            editeur = $sig.editeur; description = $sig.description
            ou = (Get-Emplacement -Chemin $chemin)
            actif = (Test-DemarrageActif $e.Approuve $e.Valeur)
        }
    }

    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue |
            Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.TaskName -ne $script:NomTache })) {
        $action = @($t.Actions | Where-Object { $_.PSObject.Properties['Execute'] -and $_.Execute }) | Select-Object -First 1
        if ($null -eq $action) { continue }
        $chemin = Get-CheminCommande ([string]$action.Execute)
        $sig = Get-SignatureFichier $chemin
        $exe = [IO.Path]::GetFileNameWithoutExtension($chemin).ToLowerInvariant()
        if (Test-Protege $chemin $sig.signataire $exe 'tache') { continue }
        $items += @{
            g = 'tache'; id = ($t.TaskPath + $t.TaskName); nom = $t.TaskName; exe = $exe
            chemin = $chemin; commande = (([string]$action.Execute + ' ' + [string]$action.Arguments).Trim())
            signataire = $sig.signataire; statut = $sig.statut; editeur = $sig.editeur
            description = $sig.description; ou = (Get-Emplacement -Chemin $chemin)
            actif = ([string]$t.State -ne 'Disabled'); mode = [string]$t.State
        }
    }

    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        $chemin = Get-CheminCommande ([string]$s.PathName)
        if (-not $chemin -or $chemin.ToLowerInvariant().StartsWith(($env:windir + '\').ToLowerInvariant())) { continue }
        $sig = Get-SignatureFichier $chemin
        $exe = [IO.Path]::GetFileNameWithoutExtension($chemin).ToLowerInvariant()
        if (Test-Protege $chemin $sig.signataire $exe 'service') { continue }
        $mode = [string]$s.StartMode
        if ($mode -eq 'Auto' -and $s.PSObject.Properties['DelayedAutoStart'] -and $s.DelayedAutoStart) { $mode = 'Auto (différé)' }
        $items += @{
            g = 'service'; id = [string]$s.Name; nom = [string]$s.DisplayName; exe = $exe
            chemin = $chemin; commande = [string]$s.PathName; signataire = $sig.signataire
            statut = $sig.statut; editeur = $sig.editeur; description = [string]$s.Description
            ou = (Get-Emplacement -Chemin $chemin); actif = ([string]$s.State -eq 'Running'); mode = $mode
        }
    }

    $groupes = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Group-Object ProcessName)
    $proc = @()
    foreach ($gr in $groupes) {
        $p0 = $gr.Group[0]
        $chemin = [string]$p0.Path
        $exe = ([string]$gr.Name).ToLowerInvariant()
        $sig = Get-SignatureFichier $chemin
        if (Test-Protege $chemin $sig.signataire $exe 'processus') { continue }
        # 1.113.0 : somme faite a la main. Measure-Object ne rend rien quand aucun processus du groupe n'a de
        # temps CPU lisible (processus protege lu par SYSTEM) : « .Sum » cassait alors tout l'inventaire
        # (StrictMode), relance a chaque tour.
        $ram = 0.0; $cpu = 0.0
        foreach ($p in @($gr.Group)) {
            $ram += [double]$p.WorkingSet64
            if ($p.CPU) { $cpu += [double]$p.CPU }
        }
        $ram = $ram / 1MB
        $proc += @{
            g = 'processus'; id = $exe; nom = $(if ($sig.description) { $sig.description } else { $exe })
            exe = $exe; chemin = $chemin; signataire = $sig.signataire; statut = $sig.statut
            editeur = $sig.editeur; description = $sig.description; ou = (Get-Emplacement -Chemin $chemin)
            actif = $true; ram_mo = [math]::Round($ram, 1); cpu_s = [math]::Round([double]$cpu, 1)
            instances = @($gr.Group).Count
        }
    }
    $items += @($proc | Sort-Object { -$_.ram_mo } | Select-Object -First 150)

    # Les logiciels installés, tels que Windows les liste : c'est ce qu'un parent parcourt pour bloquer ou
    # désinstaller. Chacun avec ses programmes vus en marche (par son dossier), pour pouvoir les bloquer par leur nom.
    try {
        $vus = @{}
        $installes = @(Get-ProduitsInstalles)
        # Un dossier que plusieurs logiciels declarent (toute une suite dans « Adobe ») ne dit pas a qui
        # appartient un programme : on ne rattache alors aucun programme, plutot que de les bloquer tous.
        $parDossier = @{}
        foreach ($p in $installes) {
            if ($p.composant) { continue }
            $d0 = Get-DossierSur $p.dossier
            if ($d0) { if ($parDossier.ContainsKey($d0)) { $parDossier[$d0]++ } else { $parDossier[$d0] = 1 } }
        }
        foreach ($p in $installes) {
            if ($p.composant) { continue }
            $cleNom = ([string]$p.nom).Trim().ToLowerInvariant()
            if (-not $cleNom -or $vus.ContainsKey($cleNom)) { continue }
            $vus[$cleNom] = $true
            $dossier = Get-DossierSur $p.dossier
            $exes = @()
            if ($dossier -and $parDossier[$dossier] -eq 1) {
                foreach ($x in $proc) { if (([string]$x.chemin).ToLowerInvariant().StartsWith($dossier) -and $exes -notcontains $x.exe) { $exes += $x.exe } }
            }
            $items += @{
                g = 'logiciel'; id = $cleNom; nom = ([string]$p.nom).Trim(); editeur = [string]$p.editeur
                chemin = [string]$p.dossier; exes = (@($exes | Select-Object -First 12) -join ','); version = [string]$p.version
                actif = $true
            }
            if ($vus.Count -ge 400) { break }
        }
    } catch { Write-Journal "Liste des logiciels installés impossible : $_" 'WARN' }
    return $items
}

# ----------------------------------------------------------- Appliquer

function Read-JournalProcessus {
    $vide = @{ demarrage = @{}; taches = @{}; services = @{} }
    if (-not (Test-Path $script:ProcessusJournal)) { return $vide }
    try {
        $lu = Get-Content $script:ProcessusJournal -Raw -Encoding UTF8 | ConvertFrom-Json
        $j = @{ demarrage = @{}; taches = @{}; services = @{} }
        foreach ($genre in 'demarrage', 'taches', 'services') {
            $bloc = Get-PropOrDefault $lu $genre $null
            if ($null -eq $bloc) { continue }
            foreach ($p in $bloc.PSObject.Properties) { $j[$genre][$p.Name] = $p.Value }
        }
        return $j
    } catch { return $vide }
}

function Save-JournalProcessus {
    param($Journal)
    $Journal | ConvertTo-Json -Depth 6 -Compress | Set-Content -Path $script:ProcessusJournal -Encoding UTF8
}

function Get-Appliques {
    $j = Read-JournalProcessus
    return @{
        demarrage = @($j.demarrage.Keys)
        taches    = @($j.taches.Keys)
        services  = @($j.services.Keys)
    }
}

function Set-DemarrageActif {
    <#
        Comme le Gestionnaire des taches : on ne supprime rien, on pose la
        marque « desactive » dans StartupApproved. Rend ce qu'il y avait
        avant (base64, ou '' si la valeur n'existait pas) pour le restaurer.
    #>
    param([string]$Approuve, [string]$Valeur, [bool]$Actif, [string]$Avant = $null)
    $precedent = ''
    $lu = Get-ValeurRegistre $Approuve $Valeur
    if ($null -ne $lu) { $precedent = [Convert]::ToBase64String([byte[]]$lu) }
    # -ErrorAction Stop partout : un refus du registre est une erreur, pas un
    # detail. Sans cela l'ecriture echouait en affichant son message, et
    # l'appelant notait quand meme le changement comme fait -- l'agent aurait
    # cru avoir desactive ce qui demarrait toujours.
    if (-not $Actif) {
        if (-not (Test-Path -LiteralPath $Approuve)) {
            New-Item -Path $Approuve -Force -ErrorAction Stop | Out-Null
        }
        $octets = [byte[]](3, 0, 0, 0) + [BitConverter]::GetBytes([DateTime]::Now.ToFileTime())
        Set-ItemProperty -LiteralPath $Approuve -Name $Valeur -Value $octets -Type Binary -ErrorAction Stop
    } elseif ($Avant) {
        Set-ItemProperty -LiteralPath $Approuve -Name $Valeur -Value ([Convert]::FromBase64String($Avant)) -Type Binary -ErrorAction Stop
    } else {
        Remove-ItemProperty -LiteralPath $Approuve -Name $Valeur -ErrorAction SilentlyContinue
    }
    return $precedent
}

function Sync-Processus {
    <#
        Tient les consignes de Home Assistant, et defait ce qu'il ne demande
        plus. Chaque changement est note avant d'etre fait : un agent arrete
        au milieu sait encore quoi restaurer.
    #>
    param($Consignes)
    if ($null -eq $Consignes) { return }
    $voulus = @{
        demarrage = @(Get-PropOrDefault $Consignes 'demarrage' @())
        taches    = @(Get-PropOrDefault $Consignes 'taches' @())
        services  = @(Get-PropOrDefault $Consignes 'services' @())
    }
    $j = Read-JournalProcessus
    $change = $false

    # --- Demarrage
    $emplacements = @(Get-EmplacementsDemarrage)
    foreach ($id in $voulus.demarrage) {
        if ($j.demarrage.ContainsKey($id)) { continue }
        $ici = @($emplacements | Where-Object { $_.Id -eq $id })
        if ($ici.Count -eq 0) { continue }
        $traces = @()
        foreach ($e in $ici) {
            $chemin = Get-CheminCommande $e.Commande
            $sig = Get-SignatureFichier $chemin
            $exe = [IO.Path]::GetFileNameWithoutExtension($chemin).ToLowerInvariant()
            if (Test-Protege $chemin $sig.signataire $exe 'demarrage') { continue }
            try {
                $avant = Set-DemarrageActif $e.Approuve $e.Valeur $false
                $traces += @{ approuve = $e.Approuve; valeur = $e.Valeur; avant = $avant }
            } catch { Write-Journal "Demarrage $id non desactive : $_" 'WARN' }
        }
        if ($traces.Count -gt 0) {
            $j.demarrage[$id] = $traces
            $change = $true
            Save-JournalProcessus $j
            Write-Journal "Retire du demarrage : $id"
        }
    }
    foreach ($id in @($j.demarrage.Keys)) {
        if ($voulus.demarrage -contains $id) { continue }
        foreach ($t in @($j.demarrage[$id])) {
            try { [void](Set-DemarrageActif ([string]$t.approuve) ([string]$t.valeur) $true ([string]$t.avant)) }
            catch { Write-Journal "Demarrage $id non restaure : $_" 'WARN' }
        }
        $j.demarrage.Remove($id)
        $change = $true
        Write-Journal "Rendu au demarrage : $id"
    }

    # --- Taches planifiees
    foreach ($id in $voulus.taches) {
        if ($j.taches.ContainsKey($id)) { continue }
        $pos = $id.LastIndexOf('\')
        $t = Get-ScheduledTask -TaskPath $id.Substring(0, $pos + 1) -TaskName $id.Substring($pos + 1) -ErrorAction SilentlyContinue
        if ($null -eq $t -or $t.TaskPath -like '\Microsoft\*') { continue }
        $etaitActive = ([string]$t.State -ne 'Disabled')
        try {
            if ($etaitActive) { $t | Disable-ScheduledTask -ErrorAction Stop | Out-Null }
            $j.taches[$id] = $etaitActive
            $change = $true
            Save-JournalProcessus $j
            Write-Journal "Tache desactivee : $id"
        } catch { Write-Journal "Tache $id non desactivee : $_" 'WARN' }
    }
    foreach ($id in @($j.taches.Keys)) {
        if ($voulus.taches -contains $id) { continue }
        if ([bool]$j.taches[$id]) {
            $pos = $id.LastIndexOf('\')
            try {
                Enable-ScheduledTask -TaskPath $id.Substring(0, $pos + 1) -TaskName $id.Substring($pos + 1) -ErrorAction Stop | Out-Null
            } catch { Write-Journal "Tache $id non reactivee : $_" 'WARN' }
        }
        $j.taches.Remove($id)
        $change = $true
        Write-Journal "Tache rendue : $id"
    }

    # --- Services : passes en manuel, jamais desactives
    foreach ($id in $voulus.services) {
        if ($j.services.ContainsKey($id)) { continue }
        $s = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f ($id -replace "'", "''")) -ErrorAction SilentlyContinue
        if ($null -eq $s) { continue }
        $chemin = Get-CheminCommande ([string]$s.PathName)
        $sig = Get-SignatureFichier $chemin
        $exe = [IO.Path]::GetFileNameWithoutExtension($chemin).ToLowerInvariant()
        if (Test-Protege $chemin $sig.signataire $exe 'service') { continue }
        $avant = switch ([string]$s.StartMode) {
            'Auto'     { if ($s.PSObject.Properties['DelayedAutoStart'] -and $s.DelayedAutoStart) { 'delayed-auto' } else { 'auto' } }
            'Manual'   { 'demand' }
            'Disabled' { 'disabled' }
            default    { 'demand' }
        }
        if ($avant -in 'demand', 'disabled') { $j.services[$id] = $avant; $change = $true; Save-JournalProcessus $j; continue }
        & sc.exe config "$id" start= demand | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $j.services[$id] = $avant
            $change = $true
            Save-JournalProcessus $j
            Write-Journal "Service en manuel : $id (etait $avant)"
        } else { Write-Journal "Service $id non modifie (sc.exe $LASTEXITCODE)" 'WARN' }
    }
    foreach ($id in @($j.services.Keys)) {
        if ($voulus.services -contains $id) { continue }
        $avant = [string]$j.services[$id]
        if ($avant -in 'auto', 'delayed-auto') {
            & sc.exe config "$id" start= $avant | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-Journal "Service $id non restaure (sc.exe $LASTEXITCODE)" 'WARN' }
        }
        $j.services.Remove($id)
        $change = $true
        Write-Journal "Service rendu : $id ($avant)"
    }

    if ($change) { Save-JournalProcessus $j }
}

function Stop-Nuisibles {
    <#
        Arretes a chaque tour, comme un logiciel interdit, mais sans message :
        ce n'est pas une punition, c'est de l'entretien.
    #>
    param($Consignes)
    if ($null -eq $Consignes) { return }
    foreach ($nom in @(Get-PropOrDefault $Consignes 'arreter' @())) {
        $n = ([string]$nom).ToLowerInvariant()
        if (-not $n -or $script:ProcessusProteges -contains $n) { continue }
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {
            if ($p.Path -and (Test-Protege ([string]$p.Path) '' $n 'processus')) { continue }
            try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; Write-Journal "Processus nuisible arrete : $n ($($p.Id))" }
            catch { }
        }
    }
}

# -------------------------------------------------------- Desinstaller
#
# Le quatrieme verdict. Tout ce qui precede se defait ; ceci, non. D'ou
# les verrous : Home Assistant n'envoie la consigne que si la maison l'a
# permis et qu'un adulte a confirme, logiciel par logiciel ; et l'agent
# refuse de son cote Windows, les pilotes, l'anti-triche et lui-meme.
#
# L'agent ne supprime aucun fichier lui-meme : il lance le desinstalleur
# que le logiciel a declare a Windows, en mode silencieux, et seulement
# quand ce mode est connu (MSI, Inno Setup, NSIS, ou une commande
# silencieuse declaree). Sinon il repond « a retirer a la main ».
#
# Le desinstalleur tourne a part : l'agent continue ses tours, et
# regarde a chaque passage si le logiciel a disparu de la liste de
# Windows. C'est cela, et non le code de sortie, qui dit « fait » : la
# plupart des desinstalleurs se recopient ailleurs et rendent la main
# tout de suite.

$script:DesinstallJournal       = Join-Path $script:Racine 'desinstall.json'
$script:DesinstallMaxSecondes   = 900
$script:DesinstallGraceSecondes = 180
$script:DesinstallOubliJours    = 30
$script:ClesDesinstall = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)
$script:EditeursPilotes = @(
    'nvidia', 'intel', 'advanced micro devices', 'amd ', 'realtek', 'qualcomm',
    'mediatek', 'synaptics', 'elan ', 'broadcom', 'marvell', 'asmedia',
    'killer networking', 'rivet networks'
)
$script:MotsAntiTriche = @(
    'vanguard', 'easyanticheat', 'easy anti-cheat', 'battleye', 'faceit',
    'anticheat', 'anti-cheat', 'punkbuster', 'gameguard', 'xigncode', 'esea'
)

function Get-MaintenantUnix {
    return [int64]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
}

function Read-JournalDesinstall {
    <# jeton -> fiche (table). Vide si le fichier manque ou est abime. #>
    $j = @{}
    if (-not (Test-Path -LiteralPath $script:DesinstallJournal)) { return $j }
    try {
        $lu = Get-Content -LiteralPath $script:DesinstallJournal -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $lu) { return $j }
        foreach ($p in $lu.PSObject.Properties) {
            $fiche = @{}
            foreach ($q in $p.Value.PSObject.Properties) { $fiche[$q.Name] = $q.Value }
            $j[$p.Name] = $fiche
        }
    } catch { }
    return $j
}

function Save-JournalDesinstall {
    param([hashtable]$Journal)
    $Journal | ConvertTo-Json -Depth 5 -Compress |
        Set-Content -LiteralPath $script:DesinstallJournal -Encoding UTF8
}

function Get-ProduitsInstalles {
    <# Ce que Windows liste dans « Applications installees », pour toute la machine. #>
    $produits = @()
    foreach ($racine in $script:ClesDesinstall) {
        if (-not (Test-Path -LiteralPath $racine)) { continue }
        foreach ($k in @(Get-ChildItem -LiteralPath $racine -ErrorAction SilentlyContinue)) {
            try {
                $nom = [string]$k.GetValue('DisplayName', '')
                if (-not $nom) { continue }
                $produits += @{
                    cle        = [string]$k.PSPath
                    code       = [string]$k.PSChildName
                    nom        = $nom
                    editeur    = [string]$k.GetValue('Publisher', '')
                    dossier    = [string]$k.GetValue('InstallLocation', '')
                    commande   = [string]$k.GetValue('UninstallString', '')
                    silencieux = [string]$k.GetValue('QuietUninstallString', '')
                    version    = [string]$k.GetValue('DisplayVersion', '')
                    icone      = [string]$k.GetValue('DisplayIcon', '')
                    composant  = ([string]$k.GetValue('SystemComponent', '0') -eq '1')
                    msi        = ([string]$k.GetValue('WindowsInstaller', '0') -eq '1')
                }
            } catch { }
        }
    }
    return $produits
}

function Get-DossierSur {
    <#
        Un dossier d'installation exploitable : absolu, propre a un logiciel.
        Rend le chemin en minuscules termine par « \ », ou '' si le dossier
        est trop large pour designer un seul logiciel (C:\, Program Files,
        Windows, ProgramData, Users...). Sans ce garde-fou, un logiciel
        mal declare « installe dans C:\Program Files » passerait pour le
        proprietaire de tout ce qui s'y trouve.
    #>
    param([string]$Dossier)
    if (-not $Dossier) { return '' }
    $d = [Environment]::ExpandEnvironmentVariables($Dossier.Trim().Trim('"')).Replace('/', '\').TrimEnd('\').ToLowerInvariant()
    if ($d -notmatch '^[a-z]:\\') { return '' }
    $morceaux = @($d.Split('\') | Where-Object { $_ })
    # D:\Roblox vaut ; C:\Program Files seul, non ; et sous Users il faut
    # etre descendu dans le profil (C:\Users\nom\AppData\Local\Truc).
    if ($morceaux.Count -lt 2) { return '' }
    $communs = @('program files', 'program files (x86)', 'programdata', 'windows', 'users', 'utilisateurs')
    if ($morceaux.Count -lt 3 -and $communs -contains $morceaux[1]) { return '' }
    if (@('users', 'utilisateurs') -contains $morceaux[1]) {
        if ($morceaux.Count -lt 5) { return '' }
        $dans = ($morceaux[3..($morceaux.Count - 1)] -join '\')
        if (@('appdata\local', 'appdata\roaming', 'appdata\locallow', 'appdata\local\programs', 'appdata\local\temp') -contains $dans) { return '' }
    }
    $larges = @()
    foreach ($v in 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'ProgramData', 'windir', 'CommonProgramFiles', 'CommonProgramFiles(x86)', 'PUBLIC') {
        $val = [Environment]::GetEnvironmentVariable($v)
        if ($val) { $larges += $val.TrimEnd('\').ToLowerInvariant() }
    }
    if ($larges -contains $d) { return '' }
    if ($d.StartsWith(($env:windir).TrimEnd('\').ToLowerInvariant() + '\')) { return '' }
    return $d + '\'
}

function Find-ProduitPour {
    <#
        Le logiciel installe auquel appartient ce fichier. On prend le
        dossier d'installation le plus precis qui contient le fichier ; a
        defaut, le dossier du desinstalleur ou de l'icone. $null si rien
        ne correspond sans ambiguite.
    #>
    param([string]$Chemin, $Produits)
    if (-not $Chemin) { return $null }
    $c = $Chemin.Replace('/', '\').ToLowerInvariant()
    $meilleur = $null
    $longueur = 0
    $rivaux = 0
    foreach ($p in @($Produits)) {
        $dossiers = @()
        $d = Get-DossierSur $p.dossier
        if ($d) { $dossiers += $d }
        else {
            foreach ($source in @($p.commande, $p.icone)) {
                if (-not $source) { continue }
                $exe = Get-CheminCommande (([string]$source) -replace ',\s*-?\d+\s*$', '')
                if (-not $exe -or $exe -match 'msiexec') { continue }
                $parent = ''
                try { $parent = [System.IO.Path]::GetDirectoryName($exe) } catch { }
                $d2 = Get-DossierSur $parent
                if ($d2) { $dossiers += $d2 }
            }
        }
        foreach ($d in $dossiers) {
            if ($c.StartsWith($d) -and $d.Length -gt $longueur) {
                $meilleur = $p
                $longueur = $d.Length
                $rivaux = 0
            } elseif ($c.StartsWith($d) -and $d.Length -eq $longueur -and $null -ne $meilleur -and $p.cle -ne $meilleur.cle) {
                if ($meilleur.composant -and -not $p.composant) {
                    # A dossier egal, le produit visible plutot que son composant cache.
                    $meilleur = $p
                    $rivaux = 0
                } elseif (-not $p.composant) {
                    # Deux logiciels declarent le meme dossier (« C:\Program Files\Adobe » pour toute la
                    # suite) : impossible de savoir auquel appartient ce fichier, et se tromper desinstallerait
                    # le mauvais. On ne choisit pas.
                    $rivaux++
                }
            }
        }
    }
    if ($rivaux -gt 0) { return $null }
    return $meilleur
}

function Get-RaisonIntouchable {
    <# Pourquoi l'agent refuse de desinstaller ce logiciel -- '' s'il veut bien. #>
    param($Produit, [string]$Chemin, [string]$Exe)
    $nom = ([string]$Produit.nom).ToLowerInvariant()
    $editeur = ([string]$Produit.editeur).ToLowerInvariant() + ' '
    $dossier = ([string]$Produit.dossier).ToLowerInvariant()
    $sig = Get-SignatureFichier -Chemin $Chemin
    if (Test-Protege $Chemin ([string]$sig.signataire) $Exe 'processus') { return (T 'desinstall.raison_windows') }
    if ($Produit.composant) { return (T 'desinstall.raison_composant') }
    if ($editeur.StartsWith('microsoft') -or $nom.StartsWith('microsoft ') -or ([string]$sig.signataire).ToLowerInvariant().StartsWith('microsoft')) { return (T 'desinstall.raison_microsoft') }
    if ($nom -match 'haparental|ha parental|^vision( |$)' -or $dossier -match '\\haparental') { return (T 'desinstall.raison_agent') }
    $ici = ($script:Racine).ToLowerInvariant()
    if ($Chemin.ToLowerInvariant().StartsWith($ici)) { return (T 'desinstall.raison_agent') }
    foreach ($mot in $script:MotsAntiTriche) {
        if ($nom.Contains($mot) -or $dossier.Contains($mot) -or $Chemin.ToLowerInvariant().Contains($mot)) { return (T 'desinstall.raison_antitriche') }
    }
    foreach ($e in $script:EditeursPilotes) {
        if ($editeur.Contains($e)) { return (T 'desinstall.raison_fabricant') }
    }
    if ($nom -match '\b(drivers?|pilotes?|chipset|firmware|bios)\b') { return (T 'desinstall.raison_pilote') }
    return ''
}

function Test-Nsis {
    <# Un desinstalleur NSIS porte la marque « Nullsoft » dans son en-tete. #>
    param([string]$Fichier)
    try {
        $flux = [System.IO.File]::Open($Fichier, 'Open', 'Read', 'ReadWrite')
        try {
            $taille = [int][Math]::Min($flux.Length, 1048576)
            $tampon = New-Object byte[] $taille
            [void]$flux.Read($tampon, 0, $taille)
        } finally { $flux.Dispose() }
        return ([System.Text.Encoding]::ASCII.GetString($tampon)).Contains('Nullsoft')
    } catch { return $false }
}

function Get-CommandeDesinstallation {
    <#
        La commande silencieuse, ou $null si l'on n'en connait pas. Jamais
        de devinette : un desinstalleur inconnu lance sans option ouvrirait
        une fenetre que personne ne voit, dans la session du systeme.
    #>
    param($Produit)
    $systeme = Join-Path $env:windir 'System32'
    $msiexec = Join-Path $systeme 'msiexec.exe'
    $guid = ''
    if ($Produit.code -match '^\{[0-9A-Fa-f\-]{36}\}$') { $guid = $Produit.code }
    $brut = [string]$Produit.commande
    if ($Produit.silencieux) {
        $s = [Environment]::ExpandEnvironmentVariables(([string]$Produit.silencieux).Trim())
        $f = Get-CheminCommande $s
        if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) {
            $reste = ''
            $i = $s.IndexOf($f, [StringComparison]::OrdinalIgnoreCase)
            if ($i -ge 0) { $reste = $s.Substring($i + $f.Length).TrimStart('"').Trim() }
            return @{ fichier = $f; arguments = $reste; mode = 'declare' }
        }
    }
    if ($Produit.msi -or $brut -match 'msiexec') {
        if (-not $guid) {
            $m = [regex]::Match($brut, '\{[0-9A-Fa-f\-]{36}\}')
            if ($m.Success) { $guid = $m.Value }
        }
        if ($guid) { return @{ fichier = $msiexec; arguments = "/x $guid /qn /norestart"; mode = 'msi' } }
        return $null
    }
    $f = Get-CheminCommande $brut
    if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
    $nom = [System.IO.Path]::GetFileName($f).ToLowerInvariant()
    if ($nom -match '^unins\d{3}\.exe$') {
        return @{ fichier = $f; arguments = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'; mode = 'inno' }
    }
    if (Test-Nsis $f) {
        return @{ fichier = $f; arguments = '/S'; mode = 'nsis' }
    }
    return $null
}

function Start-Desinstallation {
    <# Lance le desinstalleur pour une consigne. Rend la fiche a journaliser. #>
    param($Consigne)
    $fiche = @{
        cle     = [string](Get-PropOrDefault $Consigne 'cle' '')
        jeton   = [string](Get-PropOrDefault $Consigne 'jeton' '')
        etat    = 'impossible'
        detail  = ''
        produit = ''
        registre = ''
        processus = 0
        debut   = (Get-MaintenantUnix)
        date    = (Get-MaintenantUnix)
        sorti   = 0
    }
    $chemin = [string](Get-PropOrDefault $Consigne 'chemin' '')
    $exe = [string](Get-PropOrDefault $Consigne 'exe' '')
    $genre = [string](Get-PropOrDefault $Consigne 'genre' '')
    try {
        $produit = $null
        if ($genre -eq 'logiciel') {
            # Désigné dans la liste des logiciels installés : on le retrouve par son nom exact, pas par un fichier.
            $voulu = ([string](Get-PropOrDefault $Consigne 'id' '')).Trim().ToLowerInvariant()
            foreach ($p in @(Get-ProduitsInstalles)) {
                if (-not $p.composant -and ([string]$p.nom).Trim().ToLowerInvariant() -eq $voulu) { $produit = $p; break }
            }
            $chemin = ''
            if ($null -ne $produit -and $produit.dossier) { $chemin = [string]$produit.dossier }
        } else {
            if (-not $chemin) { $fiche.detail = (T 'desinstall.emplacement_inconnu'); return $fiche }
            $produit = Find-ProduitPour -Chemin $chemin -Produits (Get-ProduitsInstalles)
        }
        if ($null -eq $produit) {
            $fiche.detail = (T 'desinstall.aucun_logiciel')
            return $fiche
        }
        $fiche.produit = [string]$produit.nom
        $fiche.registre = [string]$produit.cle
        $raison = Get-RaisonIntouchable -Produit $produit -Chemin $chemin -Exe $exe
        if ($raison) { $fiche.detail = (T 'desinstall.intouchable' @{ nom = [string]$produit.nom; raison = $raison }); return $fiche }
        $commande = Get-CommandeDesinstallation $produit
        if ($null -eq $commande) {
            $fiche.detail = (T 'desinstall.pas_silencieuse' @{ nom = [string]$produit.nom })
            return $fiche
        }
        Write-Journal "Desinstallation de « $($produit.nom) » ($($commande.mode)) : $($commande.fichier) $($commande.arguments)"
        $lancement = @{ FilePath = $commande.fichier; PassThru = $true; WindowStyle = 'Hidden'; ErrorAction = 'Stop' }
        if ($commande.arguments) { $lancement.ArgumentList = $commande.arguments }
        $p = Start-Process @lancement
        $fiche.processus = [int]$p.Id
        $fiche.etat = 'en_cours'
        $fiche.detail = (T 'desinstall.lance' @{ mode = [string]$commande.mode })
    } catch {
        $fiche.etat = 'echec'
        $fiche.detail = (T 'desinstall.lancement_impossible' @{ erreur = [string]$_.Exception.Message })
        Write-Journal "Desinstallation impossible : $_" 'WARN'
    }
    return $fiche
}

function Update-Desinstallation {
    <# Ou en est une desinstallation lancee ? Modifie la fiche ; rend $true si elle a change. #>
    param([hashtable]$Fiche)
    if ($Fiche.etat -ne 'en_cours') { return $false }
    $maintenant = Get-MaintenantUnix
    $parti = -not ($Fiche.registre -and (Test-Path -LiteralPath ([string]$Fiche.registre)))
    if ($parti) {
        $Fiche.etat = 'fait'
        $Fiche.detail = ''
        $Fiche.date = $maintenant
        Write-Journal "Desinstallation terminee : $($Fiche.produit)"
        # Le prochain inventaire doit le montrer disparu sans attendre.
        $script:DernierInventaire = [datetime]::MinValue
        return $true
    }
    $vivant = $false
    if ([int]$Fiche.processus -gt 0) {
        $vivant = $null -ne (Get-Process -Id ([int]$Fiche.processus) -ErrorAction SilentlyContinue)
    }
    if (-not $vivant -and [int64]$Fiche.sorti -eq 0) {
        # Sorti, mais peut-etre relaye par une copie : on laisse un delai.
        $Fiche.sorti = $maintenant
        return $true
    }
    $trop_long = ($maintenant - [int64]$Fiche.debut) -ge $script:DesinstallMaxSecondes
    $abandonne = (-not $vivant) -and ($maintenant - [int64]$Fiche.sorti) -ge $script:DesinstallGraceSecondes
    if ($trop_long -or $abandonne) {
        if ($vivant) {
            try { Stop-Process -Id ([int]$Fiche.processus) -Force -ErrorAction Stop } catch { }
        }
        $Fiche.etat = 'echec'
        $Fiche.detail = if ($trop_long) { (T 'desinstall.trop_long') }
                        else { (T 'desinstall.abandonne') }
        $Fiche.date = $maintenant
        Write-Journal "Desinstallation en echec : $($Fiche.produit) -- $($Fiche.detail)" 'WARN'
        return $true
    }
    return $false
}

function Invoke-Desinstallations {
    <#
        A chaque tour : suit ce qui est lance, puis prend la consigne
        suivante. Une seule desinstallation a la fois -- deux installeurs
        Windows en meme temps se bloquent l'un l'autre.
    #>
    param($Consignes)
    $demandes = @(Get-PropOrDefault $Consignes 'desinstaller' @())
    $j = Read-JournalDesinstall
    if ($demandes.Count -eq 0 -and $j.Count -eq 0) { return }
    $change = $false
    $voulus = @{}
    foreach ($d in $demandes) {
        $jeton = [string](Get-PropOrDefault $d 'jeton' '')
        if ($jeton) { $voulus[$jeton] = $d }
    }
    $maintenant = Get-MaintenantUnix
    $en_cours = $false
    foreach ($jeton in @($j.Keys)) {
        $fiche = $j[$jeton]
        if (Update-Desinstallation $fiche) { $change = $true }
        if ($fiche.etat -eq 'en_cours') { $en_cours = $true; continue }
        # Garde un mois : c'est ce qui empeche de relancer une consigne
        # deja traitee si Home Assistant la renvoie.
        if (-not $voulus.ContainsKey($jeton) -and ($maintenant - [int64]$fiche.date) -gt ($script:DesinstallOubliJours * 86400)) {
            $j.Remove($jeton); $change = $true
        }
    }
    if (-not $en_cours) {
        foreach ($jeton in @($voulus.Keys | Sort-Object)) {
            if ($j.ContainsKey($jeton)) { continue }
            $fiche = Start-Desinstallation $voulus[$jeton]
            $j[$jeton] = $fiche
            $change = $true
            if ($fiche.etat -eq 'en_cours') { break }
        }
    }
    if ($change) { Save-JournalDesinstall $j }
}

function Get-ComptesRendusDesinstall {
    <#
        Les comptes rendus des deux derniers jours. Repetes a chaque tour :
        c'est court, Home Assistant ignore ce qu'il sait deja, et un compte
        rendu perdu en route finit ainsi toujours par arriver.
    #>
    $sortie = @()
    if (-not (Test-Path -LiteralPath $script:DesinstallJournal)) { return $sortie }
    $j = Read-JournalDesinstall
    $limite = (Get-MaintenantUnix) - 172800
    foreach ($jeton in @($j.Keys)) {
        $f = $j[$jeton]
        if ($f.etat -eq 'en_cours' -or [int64]$f.date -lt $limite) { continue }
        $sortie += @{
            cle = [string]$f.cle; jeton = [string]$jeton; etat = [string]$f.etat
            detail = [string]$f.detail; produit = [string]$f.produit; date = [int64]$f.date
        }
    }
    return $sortie
}

function Invoke-TourProcessus {
    <#
        Appele a chaque tour apres la decision de Home Assistant. Les
        nuisibles a chaque fois ; le reste seulement quand les consignes
        changent, ou toutes les dix minutes pour reprendre ce qu'on aurait
        reactive a la main.
    #>
    param($Decision)
    if (-not (Module-Actif 'optimisations')) {
        # Module « Optimisations PC » coupé : plus rien de nouveau (ni nuisible arrêté, ni démarrage,
        # tâche ou service touché, ni désinstallation lancée). Ce qui avait été changé est rendu par
        # le mécanisme qui existe déjà (processus.json garde l'état d'origine) ; Home Assistant garde
        # les consignes, qui reviennent telles quelles à la réactivation. Une désinstallation déjà
        # lancée ne se défait pas : on suit seulement sa fin pour le compte rendu.
        try { Invoke-Desinstallations ([pscustomobject]@{}) }
        catch { Write-Journal "Désinstallation : $_" 'WARN' }
        $j = Read-JournalProcessus
        if (($j.demarrage.Count + $j.taches.Count + $j.services.Count) -gt 0) {
            Write-Journal 'Optimisations PC coupées : démarrage, tâches et services rendus.'
            Sync-Processus ([pscustomobject]@{ demarrage = @(); taches = @(); services = @() })
        }
        $script:DernieresConsignes = ''
        return
    }
    $consignes = Get-PropOrDefault $Decision 'processus' $null
    if ($null -eq $consignes) { return }
    Stop-Nuisibles $consignes
    try { Invoke-Desinstallations $consignes }
    catch { Write-Journal "Désinstallation : $_" 'WARN' }
    $empreinte = $consignes | ConvertTo-Json -Depth 4 -Compress
    $du = ((Get-Date) - $script:DerniereSyncProcessus).TotalSeconds
    if ($empreinte -ne $script:DernieresConsignes -or $du -ge $script:InventaireSecondes) {
        Sync-Processus $consignes
        $script:DernieresConsignes = $empreinte
        $script:DerniereSyncProcessus = Get-Date
    }
}


# ------------------------------------------------------- Dépannage à distance

function Write-JournalDepannage {
    <# Le journal du dépannage sur ce PC (depannage.log, lisible par SYSTEM et les administrateurs) : chaque
       ouverture, fermeture, commande complète et résultat. #>
    param([string]$Ligne)
    try {
        if ((Test-Path -LiteralPath $script:DepJournal) -and ((Get-Item -LiteralPath $script:DepJournal).Length -gt 5MB)) {
            Move-Item -LiteralPath $script:DepJournal "$($script:DepJournal).1" -Force
        }
        Add-Content -LiteralPath $script:DepJournal -Value ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Ligne) -Encoding UTF8
    } catch { }
}

function Sync-Depannage {
    <#
        Le relevé dit si Home Assistant a ouvert le dépannage pour ce PC. À l'ouverture et à la fermeture, la
        personne devant l'écran est prévenue : une session à distance n'est jamais discrète.
    #>
    param($Decision)
    $d = Get-PropOrDefault $Decision 'depannage' $null
    $actif = ($null -ne $d) -and [bool](Get-PropOrDefault $d 'actif' $false)
    if ($actif) {
        $script:DepJusqua = [int64](Get-PropOrDefault $d 'jusqua' 0)
        $captures = [bool](Get-PropOrDefault $d 'captures' $false)
        $heure = Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($script:DepJusqua))
        if (-not $script:DepActif) {
            $script:DepActif = $true
            $script:DepCapturesPermises = $captures
            Write-Journal "Dépannage à distance ouvert par Home Assistant jusqu'à $heure (captures d'écran : $captures)." 'WARN'
            Write-JournalDepannage "SESSION OPEN until $heure (screenshots: $captures)"
            $cle = $(if ($captures) { 'depannage.ouvert_captures' } else { 'depannage.ouvert' })
            [void](Send-Message -Texte (T $cle @{ heure = $heure }) -Titre (T 'depannage.titre') -Secondes 15)
        } else {
            Set-CapturesPermises $captures
        }
        Sync-TemoinDepannage
    } elseif ($script:DepActif) {
        Stop-Depannage
    }
}

function Set-CapturesPermises([bool]$Captures) {
    <# 1.99.0 : Home Assistant a rouvert la session avec ou sans les captures : on suit, et on le dit. #>
    if ($Captures -eq $script:DepCapturesPermises) { return }
    $script:DepCapturesPermises = $Captures
    Write-JournalDepannage "SCREENSHOTS $(if ($Captures) { 'ALLOWED' } else { 'NO LONGER ALLOWED' })"
    if ($Captures) {
        $heure = Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($script:DepJusqua))
        [void](Send-Message -Texte (T 'depannage.ouvert_captures' @{ heure = $heure }) -Titre (T 'depannage.titre') -Secondes 15)
    } else {
        foreach ($id in @($script:DepCaptures.Keys)) { Stop-CaptureDepannage -Id $id -Etat 'annule' -Erreur '' }
    }
}

function Write-DepEcranScript {
    <# Écrit depannage-ecran.ps1 s'il a changé (ou si quelqu'un y a touché). Rend $true s'il est en place. #>
    try {
        if (-not $script:DepEcranSource) { return $false }   # pas encore reçu de Home Assistant
        $source = $script:DepEcranSource.Replace('# @@THEMES@@', (Get-ThemesSource))
        [void](Write-ScriptProtege -Chemin $script:DepEcranPath -Source $source)
        return $true
    } catch { Write-Journal "Témoin du dépannage non écrit : $_" 'WARN'; return $false }
}

function Sync-TemoinDepannage {
    <#
        1.99.0 : tant que les captures d'écran sont permises, le témoin reste affiché dans la session de
        l'utilisateur ; il reçoit par depannage-ecran.json les captures demandées. Sans captures permises (ou session
        fermée), l'état dit « inactif » et le témoin s'en va de lui-même.
    #>
    if (-not ($script:DepActif -and $script:DepCapturesPermises)) {
        if ($script:DepEcranJson -ne '') {
            try { Write-FichierSysteme -Chemin $script:DepEcranEtatPath -Texte '{"actif":false}' } catch { }
            $script:DepEcranJson = ''
        }
        return
    }
    $heure = Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds($script:DepJusqua))
    $demandes = @(foreach ($k in @($script:DepCaptures.Keys)) { @{ id = $k; ecran = $script:DepCaptures[$k].ecran } })
    $json = @{
        actif = $true; jusqua = $script:DepJusqua; demandes = $demandes
        temoin = (T 'depannage.temoin' @{ heure = $heure }); avant = (T 'depannage.capture_avant'); apres = (T 'depannage.capture_apres')
    } | ConvertTo-Json -Compress -Depth 4
    $aVerifier = ($script:DepCaptures.Count -gt 0 -or ((Get-Date) - $script:DepEcranVerifie).TotalSeconds -ge 10)
    if ($json -eq $script:DepEcranJson -and -not $aVerifier) { return }
    if (-not (Grant-DossierSonde) -or -not (Write-DepEcranScript)) { return }
    if ($json -ne $script:DepEcranJson) { Write-FichierSysteme -Chemin $script:DepEcranEtatPath -Texte $json; $script:DepEcranJson = $json }
    # Le témoin tourne-t-il ? Vérifié toutes les 10 s, ou tout de suite quand une capture attend.
    if (-not $aVerifier) { return }
    $script:DepEcranVerifie = Get-Date
    $session = Get-SessionConsole
    if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { return }
    $vivants = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session.Id -and $_.CommandLine -like '*HAParental-session\depannage-ecran.ps1*' })
    if ($vivants.Count -gt 0) { return }
    $ligne = ('powershell.exe -NoProfile -NonInteractive -Sta -WindowStyle Hidden ' +
              '-ExecutionPolicy Bypass -File "{0}" -Dossier "{1}"') -f $script:DepEcranPath, $script:SondeDir
    if ([Wts]::RunAsUser($session.Id, $ligne)) { Write-Journal "Témoin du dépannage (captures d'écran) affiché." }
    else { Write-Journal "Témoin du dépannage impossible à lancer dans la session $($session.Id)." 'WARN' }
}

function Start-CaptureDepannage {
    <# 1.99.0 : une capture demandée par Home Assistant, faite par le témoin dans la session de l'utilisateur. #>
    param($Ordre)
    $id = [string](Get-PropOrDefault $Ordre 'id' '')
    if ($id -notmatch '^[0-9a-f]{6,32}$' -or $script:DepFaits.ContainsKey($id)) { return }
    $script:DepFaits[$id] = Get-Date
    $ecran = ([string](Get-PropOrDefault $Ordre 'ecran' 'actif')).ToLowerInvariant()
    if ($ecran -notmatch '^(actif|tous|[1-9])$') { $ecran = 'actif' }
    Write-JournalDepannage "SCREENSHOT $id requested (screen: $ecran)"
    foreach ($ext in 'jpg', 'tmp', 'taille', 'err') { Remove-Item -LiteralPath (Join-Path $script:SondeDir "capture-$id.$ext") -Force -ErrorAction SilentlyContinue }
    if (-not $script:DepCapturesPermises) {
        $script:DepResultats[$id] = @{ id = $id; etat = 'erreur'; code = $null; sortie = ''; erreur = 'captures_non_permises'; duree_s = 0 }
        return
    }
    $script:DepCaptures[$id] = @{ debut = Get-Date; ecran = $ecran }
    Sync-TemoinDepannage
}

function Stop-CaptureDepannage {
    param([string]$Id, [string]$Etat, [string]$Erreur, [string]$Image = '', [string]$Taille = '')
    $c = $script:DepCaptures[$Id]
    $script:DepCaptures.Remove($Id)
    if ($null -eq $c) { return }
    $resultat = @{ id = $Id; etat = $Etat; code = $(if ($Etat -eq 'termine') { 0 } else { $null }); sortie = ''; erreur = $Erreur
                   duree_s = [Math]::Round(((Get-Date) - $c.debut).TotalSeconds, 1) }
    if ($Image) {
        $resultat.image = $Image
        if ($Taille -match '^(\d+)x(\d+)$') { $resultat.largeur = [int]$Matches[1]; $resultat.hauteur = [int]$Matches[2] }
    }
    $script:DepResultats[$Id] = $resultat
    Write-JournalDepannage ('SCREENSHOT {0} : {1}, {2} chars of image {3}' -f $Id, $Etat, $Image.Length, $Erreur)
    foreach ($ext in 'jpg', 'tmp', 'taille', 'err') { Remove-Item -LiteralPath (Join-Path $script:SondeDir "capture-$Id.$ext") -Force -ErrorAction SilentlyContinue }
}

function Update-CapturesDepannage {
    <# Ramasse les captures déposées par le témoin (ou son erreur) ; 30 s sans réponse : délai dépassé. #>
    foreach ($id in @($script:DepCaptures.Keys)) {
        $c = $script:DepCaptures[$id]
        $jpg = Join-Path $script:SondeDir "capture-$id.jpg"
        $err = Join-Path $script:SondeDir "capture-$id.err"
        if (Test-Path -LiteralPath $jpg) {
            try {
                $it = Get-Item -LiteralPath $jpg -Force
                # Jamais un lien posé à la place de l'image : l'agent (SYSTEM) lirait un fichier qu'il ne faut pas.
                if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'reparse point' }
                if ($it.Length -le 0 -or $it.Length -gt 4MB) { throw "size $($it.Length)" }
                $octets = [IO.File]::ReadAllBytes($jpg)
                if ($octets[0] -ne 0xFF -or $octets[1] -ne 0xD8 -or $octets[2] -ne 0xFF) { throw 'not a JPEG' }
                $taille = ''
                try { $taille = [string](Get-Content -LiteralPath (Join-Path $script:SondeDir "capture-$id.taille") -Raw -ErrorAction Stop).Trim() } catch { }
                Stop-CaptureDepannage -Id $id -Etat 'termine' -Erreur '' -Image ([Convert]::ToBase64String($octets)) -Taille $taille
            } catch {
                Stop-CaptureDepannage -Id $id -Etat 'erreur' -Erreur "image_refusee: $_"
            }
        } elseif (Test-Path -LiteralPath $err) {
            $texte = ''
            try { $texte = [string](Get-Content -LiteralPath $err -Raw -Encoding UTF8 -ErrorAction Stop) } catch { }
            if ($texte.Length -gt 2000) { $texte = $texte.Substring(0, 2000) }
            Stop-CaptureDepannage -Id $id -Etat 'erreur' -Erreur ('capture_echouee: ' + $texte.Trim())
        } elseif (((Get-Date) - $c.debut).TotalSeconds -gt 30) {
            $session = Get-SessionConsole
            $pourquoi = $(if ($null -eq $session -or $session.Etat -ne $script:WTS_ACTIVE) { 'aucune_session' }
                          else { 'temoin_muet' })
            Stop-CaptureDepannage -Id $id -Etat 'delai_depasse' -Erreur $pourquoi
        }
    }
}

function Stop-Depannage {
    foreach ($id in @($script:DepEnCours.Keys)) { Stop-OrdreDepannage -Id $id -Etat 'annule' }
    foreach ($id in @($script:DepCaptures.Keys)) { Stop-CaptureDepannage -Id $id -Etat 'annule' -Erreur '' }
    $script:DepActif = $false
    $script:DepCapturesPermises = $false
    Sync-TemoinDepannage
    Write-Journal 'Dépannage à distance fermé.' 'WARN'
    Write-JournalDepannage 'SESSION CLOSED'
    [void](Send-Message -Texte (T 'depannage.ferme') -Titre (T 'depannage.titre') -Secondes 10)
}

function Start-OrdreDepannage {
    <#
        Lance un ordre dans un PowerShell à part (compte SYSTEM, comme l'agent), sans attendre : l'agent continue
        son travail, le résultat est ramassé aux tours suivants. Sortie et erreurs vont dans deux fichiers du
        dossier de l'agent, protégé comme lui (SYSTEM et administrateurs).
    #>
    param($Ordre)
    $id = [string](Get-PropOrDefault $Ordre 'id' '')
    if ($id -notmatch '^[0-9a-f]{6,32}$' -or $script:DepFaits.ContainsKey($id)) { return }
    $script:DepFaits[$id] = Get-Date
    $code = [string](Get-PropOrDefault $Ordre 'script' '')
    $delai = [Math]::Max(5, [Math]::Min(900, [int](Get-PropOrDefault $Ordre 'delai' 60)))
    $ps1 = Join-Path $script:DepDossier "$id.ps1"
    $out = Join-Path $script:DepDossier "$id.out"
    $err = Join-Path $script:DepDossier "$id.err"
    Write-JournalDepannage ("COMMAND {0} (timeout {1} s):`r`n{2}" -f $id, $delai, $code)
    try {
        if (-not (Test-Path -LiteralPath $script:DepDossier)) { New-Item -ItemType Directory -Path $script:DepDossier -Force | Out-Null }
        # Les erreurs vont à part (stderr) ; le reste est mis en forme en texte large, en UTF-8.
        $enveloppe = @(
            '$ProgressPreference = ''SilentlyContinue'''
            '[Console]::OutputEncoding = [Text.Encoding]::UTF8'
            '$global:LASTEXITCODE = 0'
            'try {'
            '& {'
            $code
            '} 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { [Console]::Error.WriteLine(($_ | Out-String).TrimEnd()) } else { $_ } } | Out-String -Width 220 -Stream'
            '} catch { [Console]::Error.WriteLine(($_ | Out-String).TrimEnd()); exit 1 }'
            'if ($LASTEXITCODE) { exit $LASTEXITCODE } else { exit 0 }'
        ) -join "`r`n"
        [IO.File]::WriteAllText($ps1, $enveloppe, (New-Object Text.UTF8Encoding($true)))
        $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden `
            -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ps1)) `
            -RedirectStandardOutput $out -RedirectStandardError $err
        $null = $p.Handle   # sans cette lecture, ExitCode reste vide une fois le processus fini
        $script:DepEnCours[$id] = @{ p = $p; debut = Get-Date; delai = $delai; ps1 = $ps1; out = $out; err = $err }
        Write-Journal "Dépannage : commande $id lancée."
    } catch {
        $script:DepResultats[$id] = @{ id = $id; etat = 'erreur'; code = $null; sortie = ''; erreur = [string]$_; duree_s = 0 }
        Write-JournalDepannage "RESULT $id : launch failed: $_"
        Remove-Item -LiteralPath $ps1, $out, $err -Force -ErrorAction SilentlyContinue
    }
}

function Read-SortieDepannage([string]$Chemin) {
    if (-not (Test-Path -LiteralPath $Chemin)) { return '' }
    try { $texte = [IO.File]::ReadAllText($Chemin, [Text.Encoding]::UTF8) } catch { return '' }
    if ($texte.Length -gt 60000) { $texte = $texte.Substring(0, 20000) + "`n[...]`n" + $texte.Substring($texte.Length - 40000) }
    return $texte
}

function Stop-OrdreDepannage {
    <# Ramasse un ordre fini, ou l'arrête (délai dépassé, session fermée) avec tout ce qu'il a lancé. #>
    param([string]$Id, [string]$Etat)
    $o = $script:DepEnCours[$Id]
    $script:DepEnCours.Remove($Id)
    if ($null -eq $o) { return }
    if (-not $o.p.HasExited) {
        try { & taskkill.exe /T /F /PID $o.p.Id 2>&1 | Out-Null } catch { }
        try { $o.p.WaitForExit(3000) | Out-Null } catch { }
    }
    $code = $null
    try { if ($o.p.HasExited) { $code = $o.p.ExitCode } } catch { }
    $resultat = @{
        id = $Id; etat = $Etat; code = $code
        sortie = (Read-SortieDepannage $o.out); erreur = (Read-SortieDepannage $o.err)
        duree_s = [Math]::Round(((Get-Date) - $o.debut).TotalSeconds, 1)
    }
    $script:DepResultats[$Id] = $resultat
    Write-JournalDepannage ('RESULT {0} : {1}, exit code {2}, {3} s, {4} + {5} chars' -f $Id, $Etat, $code, $resultat.duree_s,
        $resultat.sortie.Length, $resultat.erreur.Length)
    Remove-Item -LiteralPath $o.ps1, $o.out, $o.err -Force -ErrorAction SilentlyContinue
}

function Update-OrdresDepannage {
    Update-CapturesDepannage
    foreach ($id in @($script:DepEnCours.Keys)) {
        $o = $script:DepEnCours[$id]
        if ($o.p.HasExited) { Stop-OrdreDepannage -Id $id -Etat 'termine' }
        elseif (((Get-Date) - $o.debut).TotalSeconds -gt $o.delai) { Stop-OrdreDepannage -Id $id -Etat 'delai_depasse' }
    }
    # On oublie après un jour les ordres déjà lancés (HA ne les redonne plus depuis longtemps).
    foreach ($id in @($script:DepFaits.Keys)) {
        if (((Get-Date) - $script:DepFaits[$id]).TotalHours -gt 24) { $script:DepFaits.Remove($id) }
    }
}

function Invoke-EchangeDepannage {
    <#
        Toutes les 2 s tant qu'une session est ouverte (ou qu'un résultat attend) : rendre les résultats, prendre
        les ordres. Rien ne se passe quand le dépannage est fermé : pas un appel de plus vers Home Assistant.
    #>
    param($Config)
    if ($null -eq $Config) { return }
    if (-not $script:DepActif -and $script:DepResultats.Count -eq 0 -and $script:DepEnCours.Count -eq 0 -and $script:DepCaptures.Count -eq 0) { return }
    if ((Get-Date) -lt $script:DepProchain) { return }
    $script:DepProchain = (Get-Date).AddSeconds(2)
    Update-OrdresDepannage
    $corps = @{ id = $Config.id; secret = $Config.secret; resultats = @($script:DepResultats.Values); temoin = $script:DepEcranEmpreinte }
    try {
        $r = Invoke-Ha -Chemin '/api/pc_parental/depannage' -Corps $corps -Config $Config
        $script:DepErreurDite = $false
    } catch {
        if (-not $script:DepErreurDite) { Write-Journal "Dépannage : échange impossible : $_" 'WARN'; $script:DepErreurDite = $true }
        return
    }
    if ($null -eq $r) { return }
    foreach ($a in @(Get-PropOrDefault $r 'acquittes' @())) { $script:DepResultats.Remove([string]$a) }
    if (-not [bool](Get-PropOrDefault $r 'actif' $false)) {
        if ($script:DepActif) { Stop-Depannage }
        return
    }
    $script_ = [string](Get-PropOrDefault $r 'temoin_script' '')
    if ($script_) { $script:DepEcranSource = $script_; $script:DepEcranEmpreinte = [string](Get-PropOrDefault $r 'temoin_empreinte' '') }
    Set-CapturesPermises ([bool](Get-PropOrDefault $r 'captures' $false))
    foreach ($o in @(Get-PropOrDefault $r 'ordres' @())) {
        if ([string](Get-PropOrDefault $o 'type' '') -eq 'capture') { Start-CaptureDepannage -Ordre $o } else { Start-OrdreDepannage -Ordre $o }
    }
    Sync-TemoinDepannage
}


function Write-DureeChargement {
    <# 1.130.0 : où passe le temps du démarrage, de l'ouverture de PowerShell jusqu'ici. #>
    try {
        $debut = [Diagnostics.Process]::GetCurrentProcess().StartTime
        $s = { param($a, $b) ([math]::Round(($b - $a).TotalSeconds, 1)).ToString([Globalization.CultureInfo]::InvariantCulture) }
        Write-Journal "Agent $($script:Version) démarré (chargé en $(& $s $debut (Get-Date)) s)."
        Write-Journal "Chargement : PowerShell et lecture du script $(& $s $debut $script:LectureFinie) s, langues $(& $s $script:LectureFinie $script:LanguesPretes) s, code natif $(& $s $script:LanguesPretes $script:NatifPret) s (déjà compilé : $($script:NatifGarde))."
    } catch { Write-Journal "Agent $($script:Version) démarré." }
}

function Start-Agent {
    Write-DureeChargement
    $config = Read-Config

    if (-not (Get-PropOrDefault $config 'id' '')) {
        while ($true) {
            try { $config = Register-Agent -Config $config; break }
            catch {
                Write-Journal "Inscription impossible : $_" 'WARN'
                Start-Sleep -Seconds 60
                $config = Read-Config
            }
        }
    }

    $script:UrlInstallee = ([string]$config.url).TrimEnd('/')
    # Les modules et le filtre DNS du dernier tour, avant même d'avoir parlé à Home Assistant.
    $garde = Read-Etat
    if ($null -ne $garde) {
        $script:AdressesHa = @(Get-PropOrDefault $garde 'adresses' @() | Where-Object { $_ })
        Read-Modules -Decision $garde
        $script:DnsAncien = [string](Get-PropOrDefault $garde 'dns_pose' '')
        # 1.120.0 : fermé à cette heure-ci d'après ce que Home Assistant avait annoncé : l'écran d'abord, le reste après.
        try {
            $garde = Update-DecisionGardee $garde
            if ([string](Get-PropOrDefault $garde 'action' '') -eq 'lock') {
                Write-Journal "Fermé d'après le dernier état connu : écran de blocage sans attendre Home Assistant."
                Set-VerrouAvance -Decision $garde -Attendre 10
            }
        } catch { Write-Journal "Blocage au démarrage : $_" 'WARN' }
    }
    # 1.93.2 (perte d'images par seconde chez un Demandeur) : l'agent passe après les jeux et les applis. 1.120.0 :
    # une fois l'écran de blocage lancé seulement, pour ne pas le ralentir.
    Set-PrioriteAgent
    Sync-DnsChiffre -Actif (Module-Actif 'filtrage')
    # La liste noire du dernier tour sert tout de suite, avant meme d'avoir
    # parle a Home Assistant : une machine qui redemarre hors ligne reste
    # protegee.
    Read-ListeNoire

    $grace          = [int](Get-PropOrDefault $config 'offlineGraceMinutes' 120)
    $attente        = [int](Get-PropOrDefault $config 'poll' 20)
    $dernierContact = Get-Date
    $avertiPour     = ''
    $renie          = $false
    $demarre        = Get-Date
    # L'inventaire (signatures de tous les programmes) attend que Windows ait fini de démarrer.
    $script:DernierInventaire = (Get-Date).AddSeconds(90 - $script:InventaireSecondes)

    Start-VeilleApps

    $decision = $garde
    while ($true) {
        # 1.134.0 : session ouverte depuis le dernier tour et PC fermé d'après la dernière décision : l'écran d'abord.
        try { Set-EcranSession -Decision (Update-DecisionGardee $decision) } catch { Write-Journal "Écran de blocage : $_" 'WARN' }
        # La sonde est un confort : une erreur chez elle ne doit jamais
        # arreter l'agent, donc le controle parental.
        try { Start-Sonde } catch { Write-Journal "Sonde : $_" 'WARN' }
        try { Start-Tray } catch { Write-Journal "Icône : $_" 'WARN' }
        $script:ConfigCourante = $config
        try { Send-Demandes -Config $config } catch { Write-Journal "Demandes : $_" 'WARN' }
        try { Send-Actions -Config $config } catch { Write-Journal "Actions : $_" 'WARN' }
        try { Send-Codes -Config $config } catch { Write-Journal "Codes : $_" 'WARN' }
        try { Send-Accuses -Config $config } catch { Write-Journal "Accusés : $_" 'WARN' }

        $decision = $null
        $horsLigne = $false
        try {
            # 1.120.0 : au tout premier essai le réseau n'est souvent pas prêt : 5 s, puis on recommence vite.
            $script:DelaiHa = $(if ($script:PremierReleve -and ((Get-Date) - $demarre).TotalSeconds -lt 5) { 5 } else { 15 })
            try { $decision = Get-Decision -Config $config } finally { $script:DelaiHa = 15 }
            $dernierContact = Get-Date
            if ($script:PremierReleve) {
                $script:PremierReleve = $false
                Write-Journal "Synchronisé avec Home Assistant $([int]((Get-Date) - $demarre).TotalSeconds) s après le démarrage de l'agent."
                Set-PrioriteTache
            }
            if ($script:NatifAFaire -and ((Get-Date) - $demarre).TotalSeconds -ge 60) { Update-Natif }
            if ($renie) {
                Write-Journal "Ce PC est de nouveau reconnu par Home Assistant."
                $renie = $false
            }
            if ($decision.PSObject.Properties['poll']) { $attente = [int]$decision.poll }
            $script:AttenteDispo = [bool](Get-PropOrDefault $decision 'attente' $false)
            Read-Modules -Decision $decision
            $adr = @(Get-PropOrDefault $decision 'adresses' @() | Where-Object { $_ })
            if ($adr.Count) { $script:AdressesHa = $adr }
            try { Sync-Depannage -Decision $decision } catch { Write-Journal "Dépannage : $_" 'WARN' }
            Save-Etat -Decision $decision
            # 1.120.0 : l'écran avant le reste du tour (liste noire, fichier hosts…), qui prenait plusieurs secondes.
            Set-VerrouAvance -Decision $decision
            Read-Raisons -Decision $decision
            Write-Fermes -Decision $decision
            $script:EstParent = [bool](Get-PropOrDefault $decision 'parent' $false)
            $script:Lieu = [string](Get-PropOrDefault $decision 'lieu' $script:Lieu)
            $script:Soutien = [bool](Get-PropOrDefault (Get-PropOrDefault $decision 'soutien' $null) 'actif' $false)
            $script:Fenetre = Get-PropOrDefault $decision 'fenetre' $null
            try { Sync-Maison -Config $config } catch { }
            try { Sync-Plan -Config $config } catch { Write-Journal "Plan : $_" 'WARN' }
            try { Sync-Tableau -Config $config } catch { Write-Journal "Tableau de bord : $_" 'WARN' }
            Write-EtatSonde -Decision $decision
            # Niveau sonore (1.93.4) : un confort, jamais au prix de l'agent.
            try { Sync-Son -Decision $decision } catch { Write-Journal "Niveau sonore : $_" 'WARN' }
            if ($decision.PSObject.Properties['liberer'] -and $decision.liberer) {
                try { Set-MessagesLiberes -Ids @($decision.liberer) } catch { Write-Journal "Libération : $_" 'WARN' }
            }
            if ($decision.PSObject.Properties['notify'] -and $decision.notify) {
                $duree = [int](Get-PropOrDefault $decision 'message_seconds' 30)
                # Les messages riches (1.67.0) vont à la fenêtre de Vision ; les autres, comme avant.
                # Module Messages coupé : les riches reçus quand même restent dans la file de la fenêtre, qui ne
                # les montre pas tant qu'il est coupé ; les simples ne s'affichent pas.
                $riches = @(@($decision.notify) | Where-Object { $_.PSObject.Properties['uid'] -and $_.uid })
                if ($riches.Count) { try { Save-MessagesRiches -Messages $riches -Config $config } catch { Write-Journal "Messages : $_" 'WARN' } }
                $simples = @()
                if (Module-Actif 'messages') { $simples = @(@($decision.notify) | Where-Object { -not ($_.PSObject.Properties['uid'] -and $_.uid) }) }
                foreach ($mot in $simples) {
                    $urgent = $false
                    if ($mot.PSObject.Properties['urgent']) {
                        $urgent = [bool]$mot.urgent
                    }
                    $son = 'Notification.Default'
                    if ($mot.PSObject.Properties['sound']) {
                        $son = [string]$mot.sound
                    }
                    $repete = $false
                    if ($mot.PSObject.Properties['loop']) {
                        $repete = [bool]$mot.loop
                    }
                    [void](Send-Message -Texte ([string]$mot.text) `
                        -Titre ([string]$mot.title) -Secondes $duree `
                        -Urgent $urgent -Son $son -Repete $repete)
                }
            }
            if ($decision.action -eq 'uninstall') {
                Invoke-AutoDesinstallation -Config $config
                return
            }
            if ($decision.PSObject.Properties['update'] -and $decision.update) {
                Invoke-MiseAJour -Config $config -Maj $decision.update
            }
        } catch {
            if ((Get-CodeHttp $_) -eq 401) {
                # Le PC a été supprimé côté Home Assistant. On ne se
                # réinscrit pas de force : supprimé veut dire supprimé.
                # Le PC reste utilisable ; relancer install.ps1 pour le
                # remettre sous contrôle, uninstall.ps1 pour en finir.
                if (-not $renie) {
                    Write-Journal ("Ce PC n'est plus connu de Home Assistant " +
                        "(supprimé du tableau de bord). Aucune restriction " +
                        "n'est appliquée. Relance install.ps1 pour le " +
                        "réinscrire, ou uninstall.ps1 pour retirer l'agent.") 'WARN'
                    $renie = $true
                    $script:AppsInterdites = @()
                    $script:HostsEtat = $null
                    # 1.120.0 : l'écran posé au démarrage s'en va, et l'état gardé avec lui.
                    try { Stop-EcranVerrou } catch { }
                    Remove-Item -LiteralPath $script:EtatPath -Force -ErrorAction SilentlyContinue
                    Sync-Hosts -Sites @()
                }
                Start-Sleep -Seconds 300
                continue
            }
            Write-Journal "Home Assistant injoignable : $_" 'WARN'
            # 1.112.0 : hors de la maison, l'adresse locale ne répond plus ; une autre adresse connue peut répondre.
            # Le tour suivant repart aussitôt sur elle, sans attendre ni appliquer la décision gardée.
            if ((Get-CodeHttp $_) -eq 0) {
                $bascule = $false
                try { $bascule = Find-AdresseHa -Config $config } catch { }
                if ($bascule) { continue }
            }
            $minutes = ((Get-Date) - $dernierContact).TotalMinutes
            if ($minutes -le $grace) {
                $decision = Update-DecisionGardee (Read-Etat)
                $horsLigne = $true
            } else {
                Write-Journal "Hors ligne depuis $([int]$minutes) min : PC laissé ouvert." 'WARN'
                $script:AppsInterdites = @()
                $decision = $null
                try { Stop-EcranVerrou } catch { }
                try { Sync-Compteur -Decision $null } catch { }
            }
        }

        # 1.120.0 : pas encore joint depuis le démarrage : on réessaie toutes les 3 s pendant deux minutes.
        $pause = $(if ($script:PremierReleve -and ((Get-Date) - $demarre).TotalSeconds -lt 120) { 3 } else { $attente })

        if ($null -ne $decision) {
            # Hors ligne, la décision gardée porte ses modules : on les reprend avec elle.
            if ($horsLigne) { Read-Modules -Decision $decision }

            # Module « Blocage d'applis » coupé : plus aucun logiciel fermé (ni au relevé, ni au lancement).
            $script:AppsInterdites = @()
            if (Module-Actif 'blocage') { $script:AppsInterdites = @($decision.apps) }
            Stop-LogicielsInterdits -Noms $script:AppsInterdites

            # 1.91.0 (retour d'essai) : l'écran de veille des PC est retiré ; Vision.scr et les restes quittent le PC.
            try { Remove-EcranDeVeille } catch { Write-Journal "Ecran de veille de Windows : $_" 'WARN' }

            Set-EcranSession -Decision $decision
            # Demarrage, taches, services, nuisibles : ce que la maison a
            # valide. Comme la sonde, jamais au prix de l'agent.
            try { Invoke-TourProcessus $decision }
            catch { Write-Journal "Processus : $_" 'WARN' }

            $filtrer = Module-Actif 'filtrage'
            $serveurs = @()
            if ($filtrer) {
                # La liste noire et le filtre DNS d'abord : ce qui est dangereux
                # ne se discute pas et ne doit pas attendre le tour suivant.
                Sync-ListeNoire -Config $config `
                    -Version ([string](Get-PropOrDefault $decision 'liste_noire' ''))
                $serveurs = @(Get-PropOrDefault $decision 'dns' @())
            }
            # Un filtre posé avant un redémarrage de l'agent, que Home Assistant ne veut plus (réponse en ligne
            # seulement : la décision gardée hors ligne ne porte pas le DNS) : on le retire quand même.
            if (-not $horsLigne) {
                if ($serveurs.Count -eq 0 -and -not $script:DnsPose -and $script:DnsAncien) { $script:DnsPose = $script:DnsAncien }
                $script:DnsAncien = ''
            }
            Set-DnsFiltrant -Serveurs $serveurs -Flush $false
            Sync-DnsChiffre -Actif $filtrer

            if ($filtrer) {
                # 1.93.2 (retour d'essai) : Home Assistant envoie la version de ce qui doit être bloqué (hosts_version). Le
                # fichier hosts n'est reconstruit que si elle change, si un sous-domaine d'un site bloqué vient
                # d'apparaître, si quelqu'un a touché au fichier, ou toutes les 10 minutes : sinon rien à faire.
                $script:DerniersBlocages = @($decision.sites)
                [void](Sync-HostsSiNecessaire -Version ([string](Get-PropOrDefault $decision 'hosts_version' '')) `
                           -Sites @($decision.sites) `
                           -Exceptions @(Get-PropOrDefault $decision 'exceptions' @()) `
                           -Vus $script:DernierVu `
                           -Dangereux $script:NoireHosts `
                           -SafeSearch ([bool](Get-PropOrDefault $decision 'safesearch' $false)) `
                           -Flush $false)
            } else {
                # Module « Filtrage web » coupé : le bloc entre les marqueurs quitte le fichier hosts (sites,
                # liste noire, SafeSearch). La liste noire gardée sur le disque reste pour la réactivation.
                $script:DerniersBlocages = @()
                $script:HostsEtat = $null
                Sync-Hosts -Sites @() -Flush $false
            }
            Invoke-FlushDnsGroupe

            # Aucune notification de blocage sur le PC : un site coupe reste
            # simplement injoignable. La tentative remonte a Home Assistant,
            # ou elle est datee et lisible par les parents -- c'est la que
            # l'information sert, pas sur l'ecran de celui qui essaie.

            $avertissement = [string](Get-PropOrDefault $decision 'message' '')
            $prevenir      = [int](Get-PropOrDefault $decision 'warn' 0)

            if ($decision.action -eq 'lock') {
                $avertiPour = ''
                try { Sync-Compteur -Decision $null } catch { }
                # Boucle serrée : si l'écran disparaît (ou la session est rouverte, verrou de Windows), on le remet
                # tout de suite, sans attendre le prochain appel réseau. 1.96.0 : une demande ou un code tapé sur
                # l'écran de blocage part aussitôt, et le relevé suit sans attendre la fin du tour.
                $fin = (Get-Date).AddSeconds($pause)
                $script:VerrouRelever = $false
                while ((Get-Date) -lt $fin -and -not $script:VerrouRelever) {
                    Set-EcranSession -Decision $decision
                    # 1.106.0 : une réponse aux questions passe avant tout le reste du tour (elle attendait derrière
                    # les widgets, le dépannage et les messages : plusieurs secondes entre le clic et la correction).
                    try { Send-Questions -Config $config } catch { }
                    try { Update-WidgetsVerrou -Config $config } catch { }
                    try { Update-PagePersonne -Config $config } catch { }
                    try { Set-EcranVerrou -Decision $decision } catch { Write-Journal "Écran de blocage : $_" 'WARN'; Lock-Poste | Out-Null }
                    try { Stop-ApplisRestantes -Decision $decision } catch { }
                    try { Write-ApplisFermees } catch { }
                    try { Stop-ApplisFond -Decision $decision } catch { }
                    try { Invoke-EchangeDepannage -Config $config } catch { }
                    try { Send-Codes -Config $config } catch { }
                    try { Send-Demandes -Config $config } catch { }
                    try { Send-Questions -Config $config } catch { }
                    try { Send-Taches -Config $config } catch { }
                    try { if (Send-Espace -Config $config) { Write-VerrouEtat -Decision $decision } } catch { }
                    # 1.100.3 : un message (ou un déverrouillage annoncé par un message) n'attend pas la fin du tour.
                    if (Test-AttenteMessages) { $script:VerrouRelever = $true }
                    Start-AttenteMessages -Config $config
                    # 1.102.0 : une série de questions en cours, on repasse chaque demi-seconde. 1.106.0 : une réponse
                    # déposée part tout de suite (toutes les 100 ms), sans attendre la fin de l'attente ni le tour suivant.
                    for ($i = 0; $i -lt 20; $i++) {
                        if (Get-ChildItem -Path $script:SondeDir -Filter 'question-*.json' -ErrorAction SilentlyContinue | Select-Object -First 1) {
                            try { Send-Questions -Config $config } catch { }
                        }
                        if (Test-EspaceDepose) { try { if (Send-Espace -Config $config) { Write-VerrouEtat -Decision $decision } } catch { } }
                        # 1.134.0 : quelqu'un vient d'ouvrir sa session : l'écran sans attendre la fin de cette pause.
                        if ($i % 3 -eq 0) { Set-EcranSession -Decision $decision }
                        Start-Sleep -Milliseconds 100
                    }
                    Stop-LogicielsInterdits -Noms $script:AppsInterdites
                }
                continue
            }
            # Le PC est ouvert : l'écran de blocage s'en va.
            try { Stop-EcranVerrou } catch { Write-Journal "Écran de blocage : $_" 'WARN' }

            # Home Assistant previent avant de fermer, et envoie la phrase
            # toute faite : l'agent ne sait pas ce qui ferme ni pourquoi, il
            # l'affiche. Une fois, pas a chaque tour -- et il oublie ce qui
            # n'est plus annonce, sinon un avertissement vu hier ne se
            # redirait jamais aujourd'hui.
            # Module Messages coupé (« mots, préavis et notifications ») : aucun préavis affiché.
            $annonces = @(Get-PropOrDefault $decision 'avertissements' @())
            if (-not (Module-Actif 'messages')) { $annonces = @(); $prevenir = 0 }
            foreach ($annonce in $annonces) {
                $texte = [string]$annonce
                if ($texte -and ($script:AvertisDits -notcontains $texte)) {
                    [void](Send-Message -Texte $texte -Titre 'Vision' -Secondes 10)
                }
            }
            $script:AvertisDits = @($annonces | ForEach-Object { [string]$_ })

            # 1.85.0 : préavis 10 / 5 / 1 min avant une fermeture (module « Préavis ») ; il remplace
            # l'ancien avertissement unique quand Home Assistant l'envoie. Chaque seuil n'est dit qu'une fois.
            $pre = Get-PropOrDefault $decision 'preavis' $null
            if ($null -ne $pre -and (Module-Actif 'preavis')) {
                $prevenir = 0
                $finPre = [double](Get-PropOrDefault $pre 'fin' 0)
                $reste = ($finPre - [DateTimeOffset]::Now.ToUnixTimeSeconds()) / 60
                foreach ($seuil in @(Get-PropOrDefault $pre 'seuils' @(10, 5, 1))) {
                    $cle = '{0}|{1}' -f [int64]$finPre, [int]$seuil
                    if ($reste -le [int]$seuil -and $reste -gt 0 -and $script:PreavisDits -notcontains $cle) {
                        $heure = Format-Heure ([DateTimeOffset]::FromUnixTimeSeconds([int64]$finPre))
                        $motif = [string](Get-PropOrDefault $pre 'motif' '')
                        $quand = (Tn 'agent.dans_minutes' ([Math]::Max(1, [int]$seuil)))
                        $texte = $(if ($motif) { (T 'agent.preavis_motif' @{ quand = $quand; heure = $heure; motif = $motif.ToLower() }) } else { (T 'agent.preavis' @{ quand = $quand; heure = $heure }) })
                        Send-Avertissement -Texte $texte
                        $script:PreavisDits = @($script:PreavisDits) + $cle
                        break
                    }
                }
            }
            foreach ($app in @(Get-PropOrDefault $decision 'preavis_apps' @())) {
                if (-not (Module-Actif 'preavis')) { break }
                $resteApp = [int](Get-PropOrDefault $app 'reste_s' 0) / 60
                foreach ($seuil in @(10, 5, 1)) {
                    $cle = 'app|{0}|{1}|{2}' -f [string](Get-PropOrDefault $app 'nom' ''), (Get-Date -Format 'yyyy-MM-dd'), $seuil
                    if ($resteApp -le $seuil -and $resteApp -gt 0 -and $script:PreavisDits -notcontains $cle) {
                        [void](Send-Message -Texte (T 'agent.plus_que' @{ appli = [string](Get-PropOrDefault $app 'libelle' ''); reste = (Tn 'agent.minutes' ([Math]::Max(1, [int]$seuil))) }) -Titre 'Vision' -Secondes 8 -Son '')
                        $script:PreavisDits = @($script:PreavisDits) + $cle
                        break
                    }
                }
            }
            if (@($script:PreavisDits).Count -gt 200) { $script:PreavisDits = @($script:PreavisDits | Select-Object -Last 50) }
            # 1.96.0 : le compte à rebours en bas à droite, les dix dernières minutes.
            try { Sync-Compteur -Decision $decision } catch { Write-Journal "Compte à rebours : $_" 'WARN' }

            if ($prevenir -gt 0 -and $avertissement -and $avertiPour -ne $avertissement) {
                Send-Avertissement -Texte (T 'agent.avertissement' @{ message = $avertissement })
                $avertiPour = $avertissement
            } elseif ($prevenir -eq 0) {
                $avertiPour = ''
            }
        }

        Wait-Tour -Secondes $pause
    }
}

try {
    if (-not (Test-Path $script:Racine)) {
        New-Item -ItemType Directory -Path $script:Racine -Force | Out-Null
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Start-Agent
} catch {
    Write-Journal "Arrêt sur erreur : $_" 'ERREUR'
    exit 1
}

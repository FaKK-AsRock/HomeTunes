# Richtet den iTunes-Dienst ein. In einer PowerShell ALS ADMINISTRATOR ausfuehren,
# angemeldet als der Benutzer, unter dem iTunes laeuft.
# Entfernen: .\einrichten.ps1 -Entfernen    Nur neu koppeln: .\einrichten.ps1 -Koppeln
param([int]$Port = 8181, [switch]$Entfernen, [switch]$Koppeln)
$ErrorActionPreference = 'Stop'
$name = 'iTunes-Dienst'
$target = Join-Path $env:ProgramData 'iTunes-Dienst'

# iTunes mit dem Dienst koppeln, damit er die Lautsprecher schalten darf
function Start-Koppeln {
    $url = "http://localhost:$Port/koppeln"
    $code = (Invoke-RestMethod $url -Method Put -Body '' -TimeoutSec 30).code
    Write-Host ''
    Write-Host '--- Lautsprecher koppeln ---'
    Write-Host 'In iTunes erscheint oben links ein kleines Symbol "Remote". Anklicken und diesen Code eingeben:'
    Write-Host ''
    Write-Host "        $code"
    Write-Host ''
    Write-Host 'Ich warte bis zu 5 Minuten ...'
    do {
        Start-Sleep -Seconds 2
        $status = Invoke-RestMethod $url -TimeoutSec 30
    } while ($status.laeuft)
    if (-not $status.gekoppelt) {
        Write-Host 'Nicht gekoppelt. Noch einmal versuchen: einrichten.ps1 -Koppeln'
        return
    }
    Start-Sleep -Seconds 3
    $speakers = (Invoke-RestMethod "http://localhost:$Port/airplay_devices" -TimeoutSec 30).airplay_devices
    if (@($speakers).Count -gt 0) {
        Write-Host 'Gekoppelt. iTunes meldet diese Lautsprecher:'
        $speakers | Format-Table name, selected, sound_volume
    } else {
        Write-Host 'Gekoppelt, aber iTunes meldet keine Lautsprecher. Letzte Zeilen im Protokoll:'
        Get-Content (Join-Path $target 'itunes_dienst.log') -Tail 8
    }
}
if ($Koppeln) { Start-Koppeln; return }

$user = "$env:USERDOMAIN\$env:USERNAME"
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Bitte PowerShell als Administrator starten.' }

if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $name
    Unregister-ScheduledTask -TaskName $name -Confirm:$false
}
Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
netsh http delete urlacl url="http://+:$Port/" | Out-Null
if ($Entfernen) { Write-Host 'Dienst entfernt. Der Ordner bleibt:' $target; return }

New-Item $target -ItemType Directory -Force | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'itunes_dienst.ps1') $target -Force
Unblock-File (Join-Path $target 'itunes_dienst.ps1')
icacls $target /grant "${user}:(OI)(CI)M" | Out-Null

netsh http add urlacl url="http://+:$Port/" user="$user" | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Port konnte nicht freigegeben werden (netsh).' }
# Nur Geraete aus dem eigenen Netz duerfen zugreifen
New-NetFirewallRule -DisplayName $name -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Port -RemoteAddress LocalSubnet | Out-Null

$arg = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Port {1}' -f (Join-Path $target 'itunes_dienst.ps1'), $Port
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
Start-ScheduledTask -TaskName $name
Start-Sleep -Seconds 5

Write-Host 'Eingerichtet. Antwort des Dienstes:'
try { Invoke-RestMethod "http://localhost:$Port/now_playing" -TimeoutSec 30 | Format-List }
catch { Write-Host 'Keine Antwort:' $_; $offen = $true; Write-Host 'Protokoll:' (Join-Path $target 'itunes_dienst.log') }
if (-not $offen) {
    if ((Invoke-RestMethod "http://localhost:$Port/koppeln" -TimeoutSec 30).gekoppelt) { Write-Host 'Lautsprecher sind schon gekoppelt.' }
    else { Start-Koppeln }
}

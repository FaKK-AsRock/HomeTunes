# iTunes-Dienst 1.2.0 fuer Windows PowerShell 5.1
# Bildet die HTTP-Schnittstelle "itunes-api" nach, die die Home-Assistant-Integration
# "itunes" erwartet, und steuert damit iTunes ueber dessen COM-Schnittstelle.
# Muss in derselben Windows-Anmeldung laufen wie iTunes (macht die geplante Aufgabe).
param(
    [int]$Port = 8181,
    [string]$Prefix = '',
    [string]$DataDir = $PSScriptRoot,
    [string]$MockFile = '',
    [int]$ItunesPort = 3689
)
$ErrorActionPreference = 'Stop'
# Sonst verpackt Windows PowerShell 5.1 Listen im JSON als value und Count
Remove-TypeData System.Array -ErrorAction SilentlyContinue
$script:Mock = $null
if ($MockFile) { . $MockFile }

$cacheFile = Join-Path $DataDir 'playlists.json'
$logFile = Join-Path $DataDir 'itunes_dienst.log'
$artFile = Join-Path $DataDir 'cover.tmp'
$PlaylistMaxAge = [TimeSpan]::FromMinutes(10)
$script:Playlists = @()
$script:PlaylistsAt = [DateTime]::MinValue

$pairFile = Join-Path $DataDir 'kopplung.json'
$speakerFile = Join-Path $DataDir 'lautsprecher.json'
$script:Pairing = $null          # laufende Kopplung: Code, Pair, Until, Process
$script:Remote = $null           # gespeicherte Kopplung: guid, hosts
$script:Session = $null          # Host und Sitzungsnummer bei iTunes
$script:RemoteRetryAt = [DateTime]::MinValue
$script:Speakers = @()
$script:LastState = $null

function Write-Log([string]$Text) {
    try {
        if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 500KB) {
            Move-Item $logFile "$logFile.alt" -Force
        }
        Add-Content -Path $logFile -Encoding UTF8 -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Text)
    } catch { }
}

function Test-ItunesRunning {
    if ($script:Mock) { return [bool]$script:Mock.Running }
    return [bool](Get-Process -Name 'iTunes' -ErrorAction SilentlyContinue)
}

# Startet iTunes, falls es nicht laeuft. Nur bei Befehlen benutzen, nie bei Abfragen.
function Get-Itunes {
    if ($script:Mock) { $script:Mock.Running = $true; return $script:Mock.App }
    return New-Object -ComObject iTunes.Application
}

function Clear-Itunes($App) {
    if ($null -ne $App -and -not $script:Mock) {
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($App) } catch { }
    }
    [GC]::Collect()
}

function Get-State($App) {
    $state = [ordered]@{ player_state = 'stopped'; volume = 0; muted = $false; shuffle = 'off' }
    if ($null -eq $App) { return $state }
    $state.volume = [int]$App.SoundVolume
    $state.muted = [bool]$App.Mute
    $playerState = [int]$App.PlayerState
    $track = $App.CurrentTrack
    # iTunes meldet Pause und Stopp beide als 0. Mit gewaehltem Titel ist es eine Pause.
    if ($playerState -ne 0) { $state.player_state = 'playing' }
    elseif ($null -ne $track) { $state.player_state = 'paused' }
    if ($null -ne $track) {
        $state.id = [string]$track.TrackDatabaseID
        $state.name = [string]$track.Name
        $state.artist = [string]$track.Artist
        $state.album = [string]$track.Album
    }
    $list = $App.CurrentPlaylist
    if ($null -ne $list) {
        $state.playlist = ([string]$list.Name).Trim()
        $same = @($script:Playlists | Where-Object { $_.title -ceq $state.playlist })
        if ($same.Count -gt 1) {
            $id = Get-ListId $App $list
            foreach ($entry in $same) { if ($entry.id -eq $id) { $state.playlist = [string]$entry.name } }
        }
        try { if ([bool]$list.Shuffle) { $state.shuffle = 'songs' } } catch { }
    }
    return $state
}

# Dauerhafte Kennung der Playlist (p...), bleibt auch nach einem Neustart von iTunes gleich
function Get-ListId($App, $List) {
    if ($script:Mock) { return [string]$List.Pid }
    $arguments = New-Object 'object[]' 1
    $arguments[0] = $List.PSObject.BaseObject
    $parts = foreach ($part in 'ITObjectPersistentIDHigh', 'ITObjectPersistentIDLow') {
        try { [int][System.__ComObject].InvokeMember($part, [Reflection.BindingFlags]::GetProperty, $null, $App, $arguments) }
        catch { 0 }
    }
    if ($parts[0] -eq 0 -and $parts[1] -eq 0) { return 'r{0}' -f $List.PlaylistID }
    return 'p{0:X8}{1:X8}' -f $parts[0], $parts[1]
}

function Get-FolderPath($List) {
    $path = @()
    $parent = $List.Parent
    while ($null -ne $parent -and $path.Count -lt 10) {
        $path = @(([string]$parent.Name).Trim()) + $path
        $parent = $parent.Parent
    }
    # Tabulator als Trenner, weil er in Namen nicht vorkommt
    return $path -join "`t"
}

function Read-Playlists($App) {
    $found = [Collections.ArrayList]@()
    $counts = @{}
    $all = $App.LibrarySource.Playlists
    for ($i = 1; $i -le [int]$all.Count; $i++) {
        $list = $all.Item($i)
        # 2 = eigene Playlist, SpecialKind 0 = weder Mediathek-Ansicht noch Ordner.
        # Intelligente Playlists mit Unterlisten sind spielbar und bleiben deshalb drin.
        if ([int]$list.Kind -ne 2) { continue }
        $special = [int]$list.SpecialKind
        if ($special -ne 0 -and -not ($special -eq 4 -and [bool]$list.Smart)) { continue }
        $title = ([string]$list.Name).Trim()
        if (-not $title -or $title.StartsWith('TunesLink Playback Queue')) { continue }
        $counts[$title] = 1 + [int]$counts[$title]
        [void]$found.Add([ordered]@{ id = (Get-ListId $App $list); name = $title; title = $title; folder = (Get-FolderPath $list); index = $i })
    }
    # Gleiche Namen in verschiedenen Ordnern unterscheidbar machen
    foreach ($entry in $found) {
        if ($counts[$entry.title] -gt 1 -and $entry.folder) { $entry.name = '{0} [{1}]' -f $entry.title, $entry.folder.Replace("`t", ' / ') }
    }
    return ,$found.ToArray()
}

function Update-Playlists($App) {
    $script:Playlists = Read-Playlists $App
    $script:PlaylistsAt = Get-Date
    try {
        ConvertTo-Json @{ playlists = $script:Playlists } -Depth 5 | Set-Content $cacheFile -Encoding UTF8
    } catch { Write-Log "Zwischenspeicher: $_" }
}

# Kompakte Fassung fuer den Sensor: je Ordner eine Liste aus [Kennung, Titel, eindeutiger Name].
# Der dritte Wert steht nur da, wenn er vom Titel abweicht.
function Get-Folders {
    $folders = [ordered]@{}
    foreach ($entry in $script:Playlists) {
        $key = [string]$entry.folder
        if (-not $folders.Contains($key)) { $folders[$key] = [Collections.ArrayList]@() }
        $row = @($entry.id, $entry.title)
        if ($entry.name -cne $entry.title) { $row += $entry.name }
        [void]$folders[$key].Add($row)
    }
    return $folders
}

function Start-Playlist($App, [string]$Id) {
    $all = $App.LibrarySource.Playlists
    $count = [int]$all.Count
    $known = @($script:Playlists | Where-Object { $_.id -eq $Id })
    # Zuerst dort nachsehen, wo die Playlist zuletzt stand, dann ueberall
    $order = @()
    if ($known.Count -gt 0 -and [int]$known[0].index -le $count) { $order += [int]$known[0].index }
    if ($count -gt 0) { $order += 1..$count }
    foreach ($i in $order) {
        $list = $all.Item($i)
        if ([int]$list.Kind -eq 2 -and (Get-ListId $App $list) -eq $Id) {
            # Die Sortierung der Playlist ist gewollt, also ohne Zufall beginnen
            try { $list.Shuffle = $false } catch { Write-Log "Zufall aus: $_" }
            $list.PlayFirstTrack()
            return $true
        }
    }
    return $false
}

# ---- Lautsprecher ueber das Protokoll der iPhone-App "Remote" (DACP) ----
# iTunes meldet Daten als Folge von: 4 Zeichen Name, 4 Byte Laenge, Inhalt

function Read-Tags([byte[]]$Data, [int]$Start, [int]$End) {
    $tags = [Collections.ArrayList]@()
    $pos = $Start
    while ($pos + 8 -le $End) {
        $name = [Text.Encoding]::ASCII.GetString($Data, $pos, 4)
        $length = ([int]$Data[$pos + 4] -shl 24) -bor ([int]$Data[$pos + 5] -shl 16) -bor ([int]$Data[$pos + 6] -shl 8) -bor [int]$Data[$pos + 7]
        $from = $pos + 8
        if ($length -lt 0 -or $from + $length -gt $End) { break }
        [void]$tags.Add(@{ Name = $name; From = $from; To = $from + $length })
        $pos = $from + $length
    }
    return ,$tags.ToArray()
}

function Read-Hex([byte[]]$Data, $Tag) {
    $text = ''
    for ($i = $Tag.From; $i -lt $Tag.To; $i++) { $text += $Data[$i].ToString('X2') }
    return $text
}

function New-Tag([string]$Name, [byte[]]$Content) {
    $length = $Content.Length
    [byte[]]$head = [Text.Encoding]::ASCII.GetBytes($Name) + [byte[]](
        (($length -shr 24) -band 255), (($length -shr 16) -band 255), (($length -shr 8) -band 255), ($length -band 255))
    return ,([byte[]]($head + $Content))
}

function Invoke-Dacp([string]$ItunesHost, [string]$PathAndQuery) {
    $request = [Net.HttpWebRequest][Net.WebRequest]::Create("http://${ItunesHost}:$ItunesPort$PathAndQuery")
    $request.Proxy = $null
    $request.Timeout = 4000
    $request.ReadWriteTimeout = 4000
    $request.UserAgent = 'Remote/2.0'
    $request.Headers.Add('Viewer-Only-Client', '1')
    $response = $request.GetResponse()
    try {
        $memory = New-Object IO.MemoryStream
        $response.GetResponseStream().CopyTo($memory)
        return ,$memory.ToArray()
    } finally { $response.Close() }
}

function Connect-Remote {
    $lastError = $null
    foreach ($itunesHost in $script:Remote.hosts) {
        try {
            $data = Invoke-Dacp $itunesHost ('/login?pairing-guid=0x{0}' -f $script:Remote.guid)
            $outer = (Read-Tags $data 0 $data.Length)[0]
            foreach ($tag in (Read-Tags $data $outer.From $outer.To)) {
                if ($tag.Name -eq 'mlid') {
                    $script:Session = @{ Host = $itunesHost; Id = [Convert]::ToUInt32((Read-Hex $data $tag), 16) }
                    return
                }
            }
            $lastError = 'Antwort ohne Sitzungsnummer'
        } catch { $lastError = $_ }
    }
    throw "Anmeldung bei iTunes ueber Port $ItunesPort fehlgeschlagen: $lastError"
}

function Send-Dacp([string]$Command, [string]$Query = '') {
    for ($try = 1; ; $try++) {
        if ($null -eq $script:Session) { Connect-Remote }
        try {
            return ,(Invoke-Dacp $script:Session.Host ('/ctrl-int/1/{0}?{1}session-id={2}' -f $Command, $Query, $script:Session.Id))
        } catch {
            # Nach einem Neustart von iTunes gilt die alte Sitzung nicht mehr
            $script:Session = $null
            if ($try -ge 2) { throw }
        }
    }
}

# Alle Lautsprecher. Bekannte, die iTunes gerade nicht sieht, bleiben als ausgeschaltet stehen,
# damit Home Assistant sie nach einem Neustart sofort kennt.
function Update-Speakers {
    $data = Send-Dacp 'getspeakers'
    $outer = (Read-Tags $data 0 $data.Length)[0]
    $found = [Collections.ArrayList]@()
    foreach ($item in (Read-Tags $data $outer.From $outer.To)) {
        if ($item.Name -ne 'mdcl') { continue }
        $speaker = @{ id = '0'; name = ''; selected = $false; volume = 0; present = $true }
        foreach ($tag in (Read-Tags $data $item.From $item.To)) {
            switch -CaseSensitive ($tag.Name) {
                'minm' { $speaker.name = [Text.Encoding]::UTF8.GetString($data, $tag.From, $tag.To - $tag.From) }
                'msma' { $speaker.id = (Read-Hex $data $tag).TrimStart('0'); if (-not $speaker.id) { $speaker.id = '0' } }
                'caia' { $speaker.selected = (Read-Hex $data $tag).Trim('0') -ne '' }
                'cmvo' { $speaker.volume = [Convert]::ToInt32((Read-Hex $data $tag), 16) }
            }
        }
        [void]$found.Add($speaker)
    }
    $ids = @($found | ForEach-Object { $_.id })
    foreach ($old in $script:Speakers) {
        if ($ids -notcontains $old.id) {
            [void]$found.Add(@{ id = $old.id; name = $old.name; selected = $false; volume = $old.volume; present = $false })
        }
    }
    $before = (@($script:Speakers | ForEach-Object { $_.id + $_.name }) | Sort-Object) -join '|'
    $script:Speakers = $found.ToArray()
    $after = (@($script:Speakers | ForEach-Object { $_.id + $_.name }) | Sort-Object) -join '|'
    if ($before -cne $after) {
        ConvertTo-Json @{ speakers = $script:Speakers } -Depth 4 | Set-Content $speakerFile -Encoding UTF8
    }
}

# 0 ist der Rechner selbst. Er wird nicht angezeigt und nur benutzt, wenn sonst nichts gewaehlt ist.
function Get-SpeakerList {
    $list = [Collections.ArrayList]@()
    foreach ($speaker in $script:Speakers) {
        if ($speaker.id -eq '0') { continue }
        [void]$list.Add([ordered]@{
            id = $speaker.id; name = $speaker.name; kind = 'AirPlay'; active = [bool]$speaker.selected
            selected = [bool]$speaker.selected; sound_volume = [int]$speaker.volume
            supports_audio = $true; supports_video = $false
        })
    }
    return ,$list.ToArray()
}

function Set-Speaker([string]$Id, [bool]$On) {
    Update-Speakers
    $ids = @($script:Speakers | Where-Object { $_.selected -and $_.id -ne '0' -and $_.id -ne $Id } | ForEach-Object { $_.id })
    if ($On) { $ids += $Id }
    if ($ids.Count -eq 0) { $ids = @('0') }
    $query = ($ids | ForEach-Object { if ($_ -eq '0') { '0' } else { "0x$_" } }) -join ','
    [void](Send-Dacp 'setspeakers' "speaker-id=$query&")
    Update-Speakers
    # iTunes meldet die Aenderung etwas verzoegert, die naechste Abfrage bringt den echten Stand
    foreach ($speaker in $script:Speakers) { if ($speaker.id -eq $Id) { $speaker.selected = $On } }
}

function Set-SpeakerVolume([string]$Id, [int]$Level) {
    $number = [Convert]::ToUInt64($Id, 16)
    $Level = [Math]::Max(0, [Math]::Min(100, $Level))
    # Anteil an der Gesamtlautstaerke
    [void](Send-Dacp 'setproperty' "dmcp.volume=$Level&speaker-id=$number&")
    Update-Speakers
    foreach ($speaker in $script:Speakers) { if ($speaker.id -eq $Id) { $speaker.volume = $Level } }
}

# ---- Kopplung: Der Dienst meldet sich im Netz wie ein iPhone mit der App "Remote" ----

function Stop-Pairing {
    if ($null -ne $script:Pairing) {
        try { $script:Pairing.Process.Kill() } catch { }
        try { $script:Pairing.Listener.Stop() } catch { }
    }
    $script:Pairing = $null
}

function Test-Pairing {
    if ($null -eq $script:Pairing) { return $false }
    if ((Get-Date) -gt $script:Pairing.Until) { Stop-Pairing; return $false }
    return $true
}

function Start-Pairing {
    Stop-Pairing
    $random = New-Object byte[] 32
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    $generator.GetBytes($random)
    $hex = -join ($random | ForEach-Object { $_.ToString('X2') })
    $pair = $hex.Substring(0, 16)
    $name = $hex.Substring(16, 40)
    $code = '{0:D4}' -f ([BitConverter]::ToUInt16($random, 30) % 10000)
    $tool = (Get-Command 'dns-sd' -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $tool) { throw 'dns-sd fehlt, Bonjour ist nicht installiert' }
    # Eigener einfacher Anschluss, weil Windows Anfragen ohne Host-Zeile sonst selbst ablehnt
    $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any), 0
    $listener.Start()
    $pairPort = $listener.LocalEndpoint.Port
    $list = "-R $name _touch-remote._tcp local $pairPort txtvers=1 DvNm=Home-Assistant RemV=10000 DvTy=iPod RemN=Remote Pair=$pair"
    $options = @{ FilePath = $tool; ArgumentList = $list; PassThru = $true }
    if ($env:OS -eq 'Windows_NT') { $options.WindowStyle = 'Hidden' }
    try { $process = Start-Process @options } catch { $listener.Stop(); throw }
    $script:Pairing = @{ Code = $code; Pair = $pair; Until = (Get-Date).AddMinutes(5); Process = $process; Listener = $listener }
    Write-Log 'Kopplung gestartet'
    return $code
}

# iTunes ruft diesen Anschluss auf, sobald dort der Code eingegeben wurde
function Receive-Pairing {
    if (-not (Test-Pairing) -or -not $script:Pairing.Listener.Pending()) { return }
    $client = $script:Pairing.Listener.AcceptTcpClient()
    try {
        $client.ReceiveTimeout = 3000
        $client.SendTimeout = 3000
        $stream = $client.GetStream()
        $buffer = New-Object byte[] 4096
        $text = ''
        while ($text.Length -lt 8192 -and -not $text.Contains("`r`n`r`n")) {
            $count = $stream.Read($buffer, 0, $buffer.Length)
            if ($count -le 0) { break }
            $text += [Text.Encoding]::ASCII.GetString($buffer, 0, $count)
        }
        $md5 = [Security.Cryptography.MD5]::Create()
        [byte[]]$secret = [Text.Encoding]::ASCII.GetBytes($script:Pairing.Pair) + [Text.Encoding]::Unicode.GetBytes($script:Pairing.Code)
        $expected = -join ($md5.ComputeHash($secret) | ForEach-Object { $_.ToString('X2') })
        $status = '404 Not Found'
        [byte[]]$answer = @()
        if ($text -match '^GET /pair\?\S*pairingcode=([0-9A-Fa-f]{32})' -and $Matches[1] -eq $expected) {
            $guid = New-Object byte[] 8
            [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($guid)
            [byte[]]$content = (New-Tag 'cmpg' $guid) + (New-Tag 'cmnm' ([Text.Encoding]::UTF8.GetBytes('Home-Assistant'))) + (New-Tag 'cmty' ([Text.Encoding]::UTF8.GetBytes('iPod')))
            $answer = New-Tag 'cmpa' $content
            $status = '200 OK'
            $from = $client.Client.RemoteEndPoint.Address.ToString()
            $script:Remote = @{ guid = (-join ($guid | ForEach-Object { $_.ToString('X2') })); hosts = @('127.0.0.1', $from | Select-Object -Unique) }
            ConvertTo-Json $script:Remote | Set-Content $pairFile -Encoding UTF8
            $script:Session = $null
            $script:RemoteRetryAt = [DateTime]::MinValue
        }
        [byte[]]$reply = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Type: application/x-dmap-tagged`r`nContent-Length: $($answer.Length)`r`nConnection: close`r`n`r`n") + $answer
        $stream.Write($reply, 0, $reply.Length)
        $stream.Flush()
        if ($status -eq '200 OK') { Write-Log 'Kopplung abgeschlossen'; $client.Close(); Stop-Pairing }
        else { Write-Log 'Kopplung: falscher Code oder unbekannte Anfrage' }
    } catch { Write-Log "Kopplung: $_" }
    finally { $client.Close() }
}

function Get-Cover($App) {
    $track = $App.CurrentTrack
    if ($null -eq $track -or [int]$track.Artwork.Count -lt 1) { return $null }
    $art = $track.Artwork.Item(1)
    $type = switch ([int]$art.Format) { 1 { 'image/jpeg' } 2 { 'image/png' } 3 { 'image/bmp' } default { 'application/octet-stream' } }
    [void]$art.SaveArtworkToFile($artFile)
    $bytes = [IO.File]::ReadAllBytes($artFile)
    Remove-Item $artFile -Force -ErrorAction SilentlyContinue
    return @{ Bytes = $bytes; Type = $type }
}

function Send-Bytes($Context, [int]$Code, [string]$Type, [byte[]]$Bytes) {
    $response = $Context.Response
    $response.StatusCode = $Code
    $response.ContentType = $Type
    $response.ContentLength64 = $Bytes.Length
    $response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $response.Close()
}

function Send-Json($Context, $Data, [int]$Code = 200) {
    $json = ConvertTo-Json $Data -Depth 5 -Compress
    Send-Bytes $Context $Code 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json))
}

function Read-Form($Request) {
    $form = @{}
    if (-not $Request.HasEntityBody) { return $form }
    if ($Request.ContentLength64 -gt 4096) { return $form }
    $reader = New-Object IO.StreamReader($Request.InputStream, [Text.Encoding]::UTF8)
    $body = $reader.ReadToEnd()
    $reader.Close()
    foreach ($pair in $body.Split('&')) {
        $parts = $pair.Split([char[]]'=', 2)
        if ($parts.Count -eq 2) {
            $form[[Uri]::UnescapeDataString($parts[0])] = [Uri]::UnescapeDataString($parts[1].Replace('+', ' '))
        }
    }
    return $form
}

function Invoke-Request($Context) {
    $request = $Context.Request
    $path = $request.Url.AbsolutePath.TrimEnd('/')
    $app = $null
    try {
        if ($request.HttpMethod -eq 'GET') {
            if ($path -eq '/koppeln') {
                Send-Json $Context @{ laeuft = (Test-Pairing); gekoppelt = ($null -ne $script:Remote) }
                return
            }
            if ($path -eq '/airplay_devices') {
                # Nach einem Fehler kurz warten, damit die Abfragen nicht bremsen
                if ($null -ne $script:Remote -and (Get-Date) -gt $script:RemoteRetryAt -and (Test-ItunesRunning)) {
                    try { Update-Speakers } catch {
                        $script:RemoteRetryAt = (Get-Date).AddSeconds(30)
                        Write-Log "Lautsprecher: $_"
                    }
                }
                Send-Json $Context @{ airplay_devices = (Get-SpeakerList) }
                return
            }
            # Waehrend der Kopplung iTunes nicht ueber COM ansprechen, es wartet dann auf diesen Dienst
            if ($path -eq '/now_playing' -and (Test-Pairing) -and $null -ne $script:LastState) {
                Send-Json $Context $script:LastState
                return
            }
            if (Test-ItunesRunning) { $app = Get-Itunes }
            if ($path -in '/playlists', '/ordner' -and $null -ne $app -and ((Get-Date) - $script:PlaylistsAt) -gt $PlaylistMaxAge) {
                Update-Playlists $app
            }
            switch ($path) {
                '/now_playing' { $script:LastState = Get-State $app; Send-Json $Context $script:LastState; return }
                '/playlists' { Send-Json $Context @{ playlists = @($script:Playlists); running = ($null -ne $app) }; return }
                '/ordner' { Send-Json $Context @{ count = @($script:Playlists).Count; folders = (Get-Folders) }; return }
                '/artwork' {
                    $cover = $null
                    if ($null -ne $app) { $cover = Get-Cover $app }
                    if ($null -eq $cover) { Send-Json $Context @{ error = 'kein Cover' } 404 }
                    else { Send-Bytes $Context 200 $cover.Type $cover.Bytes }
                    return
                }
            }
            Send-Json $Context @{ error = 'unbekannter Pfad' } 404
            return
        }
        if ($request.HttpMethod -ne 'PUT') { Send-Json $Context @{ error = 'nicht erlaubt' } 405; return }

        $form = Read-Form $request
        if ($path -eq '/koppeln') { Send-Json $Context @{ code = (Start-Pairing) }; return }
        if ($path -match '^/airplay_devices/([0-9A-F]+)/(on|off|volume)$') {
            $id = $Matches[1]
            $action = $Matches[2]
            if ($null -eq $script:Remote) { Send-Json $Context @{ error = 'nicht gekoppelt' } 409; return }
            if (-not (Test-ItunesRunning)) {
                if ($action -ne 'on') { Send-Json $Context @{ error = 'iTunes laeuft nicht' } 409; return }
                # Ein Timer darf iTunes starten. Danach braucht es etwas, bis es Anmeldungen annimmt.
                $app = Get-Itunes
                $limit = (Get-Date).AddSeconds(30)
                while ($null -eq $script:Session -and (Get-Date) -lt $limit) {
                    try { Connect-Remote } catch { Start-Sleep -Seconds 1 }
                }
            }
            if ($action -eq 'volume') {
                $level = 0
                if (-not [int]::TryParse([string]$form['level'], [ref]$level)) { Send-Json $Context @{ error = 'level fehlt' } 400; return }
                Set-SpeakerVolume $id $level
            } else { Set-Speaker $id ($action -eq 'on') }
            $script:RemoteRetryAt = [DateTime]::MinValue
            foreach ($speaker in (Get-SpeakerList)) { if ($speaker.id -eq $id) { Send-Json $Context $speaker; return } }
            Send-Json $Context @{ error = 'Lautsprecher unbekannt' } 404
            return
        }
        $starts = ($path -eq '/play') -or ($path -match '^/playlists/[pr][0-9A-F]+/play$')
        if ($starts -or (Test-ItunesRunning)) { $app = Get-Itunes }
        if ($null -eq $app) { Send-Json $Context (Get-State $null); return }

        switch -Regex ($path) {
            '^/play$'     { $app.Play(); break }
            '^/pause$'    { $app.Pause(); break }
            '^/stop$'     { $app.Stop(); break }
            '^/next$'     { $app.NextTrack(); break }
            '^/previous$' { $app.BackTrack(); break }
            '^/volume$'   {
                $level = 0
                if (-not [int]::TryParse([string]$form['level'], [ref]$level)) { Send-Json $Context @{ error = 'level fehlt' } 400; return }
                $app.SoundVolume = [Math]::Max(0, [Math]::Min(100, $level))
                break
            }
            '^/mute$'     { $app.Mute = ([string]$form['muted'] -eq 'true'); break }
            '^/shuffle$'  {
                $list = $app.CurrentPlaylist
                if ($null -ne $list) { $list.Shuffle = ([string]$form['mode'] -ne 'off') }
                break
            }
            '^/playlists/([pr][0-9A-F]+)/play$' {
                if (-not (Start-Playlist $app $Matches[1])) {
                    $script:PlaylistsAt = [DateTime]::MinValue
                    Send-Json $Context @{ error = 'Playlist nicht gefunden' } 404
                    return
                }
                break
            }
            default { Send-Json $Context @{ error = 'unbekannter Pfad' } 404; return }
        }
        Send-Json $Context (Get-State $app)
    } finally { Clear-Itunes $app }
}

if (Test-Path $cacheFile) {
    try { $script:Playlists = @((Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json).playlists) } catch { }
}
if (Test-Path $pairFile) {
    try {
        $saved = Get-Content $pairFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:Remote = @{ guid = [string]$saved.guid; hosts = @($saved.hosts) }
    } catch { Write-Log "Kopplung nicht lesbar: $_" }
}
if (Test-Path $speakerFile) {
    try {
        $script:Speakers = @((Get-Content $speakerFile -Raw -Encoding UTF8 | ConvertFrom-Json).speakers | ForEach-Object {
            @{ id = [string]$_.id; name = [string]$_.name; selected = $false; volume = [int]$_.volume; present = $false }
        })
    } catch { }
}
if (-not $Prefix) { $Prefix = "http://+:$Port/" }
$listener = New-Object Net.HttpListener
$listener.Prefixes.Add($Prefix)
try { $listener.Start() } catch { Write-Log "Start auf $Prefix fehlgeschlagen: $_"; throw }
Write-Log "Dienst laeuft auf $Prefix"
while ($listener.IsListening) {
    $waiting = $listener.GetContextAsync()
    while (-not $waiting.AsyncWaitHandle.WaitOne(250)) { Receive-Pairing }
    $context = $waiting.Result
    try { Invoke-Request $context }
    catch {
        # Haeufigster Grund: In iTunes ist ein Dialogfenster offen.
        Write-Log ('{0} {1}: {2}' -f $context.Request.HttpMethod, $context.Request.Url.AbsolutePath, $_)
        try { Send-Json $context @{ player_state = 'error'; error = [string]$_ } 503 } catch { try { $context.Response.Abort() } catch { } }
    }
}

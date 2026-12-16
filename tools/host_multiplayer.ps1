# NovaHa — one-command LAN multiplayer host for testing on several devices.
#
# Starts:  the room server (headless Godot, ws://<LAN-IP>:7777)
#          a static web server for export/web (http://<LAN-IP>:8800)
# and prints the addresses to open on this laptop and on the other devices.
# Other devices must be on the same Wi-Fi / LAN.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\host_multiplayer.ps1
#   powershell -ExecutionPolicy Bypass -File tools\host_multiplayer.ps1 -Port 7777 -WebPort 8800 -NoWeb
#
# Stop with Ctrl+C (both servers are killed).

param(
	[int]$Port = 7777,
	[int]$WebPort = 8800,
	[switch]$NoWeb,
	[string]$Godot = ""
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

function Find-Godot {
	if ($Godot -ne "") { return $Godot }
	$steam = "C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
	if (Test-Path $steam) { return $steam }
	$cmd = Get-Command godot -ErrorAction SilentlyContinue
	if ($cmd) { return $cmd.Source }
	throw "Godot not found. Pass -Godot <path to godot.exe>."
}

function Get-LanIp {
	$cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
	if ($cfg -and $cfg.IPv4Address) { return $cfg.IPv4Address.IPAddress }
	$iplist = Get-NetIPAddress -AddressFamily IPv4 |
		Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
		Sort-Object InterfaceMetric | Select-Object -First 1
	if ($iplist) { return $iplist.IPAddress }
	return "127.0.0.1"
}

function Test-PortOpen([string]$hostName, [int]$p) {
	try {
		$c = New-Object System.Net.Sockets.TcpClient
		$ar = $c.BeginConnect($hostName, $p, $null, $null)
		$ok = $ar.AsyncWaitHandle.WaitOne(400)
		if ($ok -and $c.Connected) { $c.Close(); return $true }
		$c.Close()
	} catch { }
	return $false
}

$godotExe = Find-Godot
$lanIp = Get-LanIp
$roomUrl = "ws://${lanIp}:$Port"
$localRoomUrl = "ws://127.0.0.1:$Port"
$webExport = Join-Path $root "export\web"

$roomsProc = $null
$webProc = $null

try {
	if (Test-PortOpen "127.0.0.1" $Port) {
		throw "Port $Port is already in use — a room server may already be running. Use -Port <other> or stop it first."
	}
	$roomsLog = Join-Path $env:TEMP "novaha_room_server.log"
	$roomsErr = Join-Path $env:TEMP "novaha_room_server.err"
	$roomsProc = Start-Process -FilePath $godotExe -WindowStyle Hidden -PassThru -RedirectStandardOutput $roomsLog -RedirectStandardError $roomsErr -ArgumentList @(
		"--headless", "--path", "`"$root`"", "res://scenes/net/room_server.tscn", "--", "--port=$Port"
	)
	$deadline = (Get-Date).AddSeconds(20)
	while (-not (Test-PortOpen "127.0.0.1" $Port)) {
		if ((Get-Date) -gt $deadline) { throw "Room server did not start listening on port $Port. See $roomsLog / $roomsErr." }
		Start-Sleep -Milliseconds 250
	}
	Write-Host "Room server:  ws://0.0.0.0:$Port  (port $Port open)" -ForegroundColor Green

	$useWeb = (-not $NoWeb) -and (Test-Path (Join-Path $webExport "index.html"))
	if ($useWeb) {
		if (Test-PortOpen "127.0.0.1" $WebPort) { throw "Port $WebPort is already in use. Use -WebPort <other>." }
		$py = (Get-Command python -ErrorAction SilentlyContinue).Source
		if (-not $py) { throw "python not found on PATH — needed to serve export/web. Use -NoWeb to skip the web build." }
		$webOut = Join-Path $env:TEMP "novaha_web_server.log"
		$webErr = Join-Path $env:TEMP "novaha_web_server.err"
		$webProc = Start-Process -FilePath $py -WindowStyle Hidden -PassThru -RedirectStandardOutput $webOut -RedirectStandardError $webErr -ArgumentList @(
			"-m", "http.server", "$WebPort", "--bind", "0.0.0.0", "--directory", "`"$webExport`""
		)
		$deadline = (Get-Date).AddSeconds(10)
		while (-not (Test-PortOpen "127.0.0.1" $WebPort)) {
			if ((Get-Date) -gt $deadline) { throw "Web server did not start on port $WebPort. See $webOut / $webErr." }
			Start-Sleep -Milliseconds 250
		}
		Write-Host "Web build:    http://0.0.0.0:$WebPort  (serving export/web)" -ForegroundColor Green
	} elseif (-not $NoWeb) {
		Write-Host "No export\web\index.html found — skipping web server (desktop only)." -ForegroundColor Yellow
	}

	Write-Host ""
	Write-Host "========== HOW TO PLAY ON THIS NETWORK ==========" -ForegroundColor Cyan
	Write-Host "1) On EVERY device, pick the matching line:"
	Write-Host ""
	if ($useWeb) {
		Write-Host "   Browser (this laptop):       http://127.0.0.1:$WebPort/?server=$localRoomUrl"
		Write-Host "   Browser (other devices):     http://${lanIp}:$WebPort/?server=$roomUrl" -ForegroundColor Yellow
	}
	Write-Host "   Desktop build (other device): set  `$env:NOVAHA_SERVER=`"$roomUrl`"  then launch the game"
	Write-Host "                                 (or run godot --path <repo> with that env var set)"
	Write-Host "   Desktop build (this laptop):  set  `$env:NOVAHA_SERVER=`"$localRoomUrl`""
	Write-Host ""
	Write-Host "2) In the game: MULTIPLAYER -> one player picks CREATE ROOM (room code) and READY,"
	Write-Host "   everyone else picks JOIN ROOM (pick the room from the list or type the 6-char code), READY, host START."
	Write-Host ""
	Write-Host "3) If another device cannot reach the page: allow ports $Port and $WebPort through"
	Write-Host "   Windows Firewall (or 'Allow an app' prompt for Godot and Python) and check same Wi-Fi."
	Write-Host "   Internet play (any network, GitHub Pages https) — run:"
	Write-Host "     powershell -ExecutionPolicy Bypass -File tools\host_multiplayer_public.ps1"
	Write-Host "   it prints one public link  https://faha0401.github.io/NovaHa/?server=wss://<tunnel-host>  to share."
	Write-Host "================================================="
	Write-Host ""
	Write-Host "Keep this window open while playing. Press Ctrl+C to stop."
	Write-Host ""

	while ($true) {
		Start-Sleep -Seconds 1
		if ($roomsProc -and $roomsProc.HasExited) { throw "Room server exited unexpectedly — see $roomsLog / $roomsErr." }
		if ($webProc -and $webProc.HasExited) { throw "Web server exited unexpectedly." }
	}
} finally {
	if ($webProc -and -not $webProc.HasExited) { Stop-Process -Id $webProc.Id -Force -ErrorAction SilentlyContinue }
	if ($roomsProc -and -not $roomsProc.HasExited) { Stop-Process -Id $roomsProc.Id -Force -ErrorAction SilentlyContinue }
}

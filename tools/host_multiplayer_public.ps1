# NovaHa — one-command INTERNET multiplayer host (public wss:// via Cloudflare Quick Tunnel).
#
# Starts:  the room server (headless Godot, ws://127.0.0.1:7777)
#          a temporary Cloudflare Quick Tunnel -> https://<random>.trycloudflare.com (wss://)
# and prints ONE link you can send to friends on any network:
#          https://faha0401.github.io/NovaHa/?server=wss://<random>.trycloudflare.com
# The host ALSO opens that same link (single-player web build is unchanged).
#
# No account is needed for Quick Tunnels; the URL changes every run. Keep this window
# open while playing — closing it (Ctrl+C) stops the tunnel and the room server.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\host_multiplayer_public.ps1
#   ... -Port 7777 -PageUrl https://faha0401.github.io/NovaHa/
#
# If tools\bin\cloudflared.exe is missing it is downloaded from GitHub Releases once.
# Cloudflare rate-limits Quick Tunnel creation from shared IPs (HTTP 429); the script
# retries a few times before giving up.

param(
	[int]$Port = 7777,
	[string]$Godot = "",
	[string]$Tunnel = "",
	[string]$PageUrl = "https://faha0401.github.io/NovaHa/"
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

function Find-Cloudflared {
	if ($Tunnel -ne "") { return $Tunnel }
	$local = Join-Path $root "tools\bin\cloudflared.exe"
	if (Test-Path $local) { return $local }
	$cmd = Get-Command cloudflared -ErrorAction SilentlyContinue
	if ($cmd) { return $cmd.Source }
	Write-Host "cloudflared not found — downloading it once to tools\bin\cloudflared.exe ..." -ForegroundColor Yellow
	New-Item -ItemType Directory -Force -Path (Join-Path $root "tools\bin") | Out-Null
	$ProgressPreference = "SilentlyContinue"
	Invoke-WebRequest -Uri "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe" -OutFile $local -UseBasicParsing -TimeoutSec 240
	return $local
}

function Read-LogText([string]$path) {
	if (-not (Test-Path $path)) { return "" }
	try { return (Get-Content $path -Raw -ErrorAction SilentlyContinue) } catch { return "" }
}

$godotExe = Find-Godot
$cloudflaredExe = Find-Cloudflared

$roomsProc = $null
$tunnelProc = $null
$startedRooms = $false

try {
	if (Test-PortOpen "127.0.0.1" $Port) {
		Write-Host "Room server already listening on port $Port — reusing it." -ForegroundColor Yellow
	} else {
		$roomsLog = Join-Path $env:TEMP "novaha_room_server.log"
		$roomsErr = Join-Path $env:TEMP "novaha_room_server.err"
		$roomsProc = Start-Process -FilePath $godotExe -WindowStyle Hidden -PassThru -RedirectStandardOutput $roomsLog -RedirectStandardError $roomsErr -ArgumentList @(
			"--headless", "--path", "`"$root`"", "res://scenes/net/room_server.tscn", "--", "--port=$Port"
		)
		$startedRooms = $true
		$deadline = (Get-Date).AddSeconds(20)
		while (-not (Test-PortOpen "127.0.0.1" $Port)) {
			if ((Get-Date) -gt $deadline) { throw "Room server did not start listening on port $Port. See $roomsLog / $roomsErr." }
			Start-Sleep -Milliseconds 250
		}
		Write-Host "Room server:  ws://0.0.0.0:$Port  (local)" -ForegroundColor Green
	}

	$publicHost = ""
	$tunOut = Join-Path $env:TEMP "novaha_tunnel.log"
	$tunErr = Join-Path $env:TEMP "novaha_tunnel.err"
	$attempt = 0
	while ($true) {
		$attempt += 1
		Remove-Item $tunOut, $tunErr -ErrorAction SilentlyContinue
		$tunnelProc = Start-Process -FilePath $cloudflaredExe -WindowStyle Hidden -PassThru -RedirectStandardOutput $tunOut -RedirectStandardError $tunErr -ArgumentList @(
			"tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:$Port"
		)
		Write-Host "Opening Cloudflare Quick Tunnel (attempt $attempt) ..." -ForegroundColor Yellow
		$tunnelReady = $false
		$rateLimited = $false
		$deadline = (Get-Date).AddSeconds(45)
		while ((Get-Date) -lt $deadline) {
			Start-Sleep -Milliseconds 600
			$txt = (Read-LogText $tunErr) + (Read-LogText $tunOut)
			if ($txt -match 'provisioning failed') { $rateLimited = $true; break }
			if ($publicHost -eq "") {
				$m = [regex]::Match($txt, 'https://([a-z0-9-]+\.trycloudflare\.com)')
				if ($m.Success) { $publicHost = $m.Groups[1].Value }
			}
			if ($publicHost -ne "" -and $txt -match 'Registered tunnel connection') { $tunnelReady = $true; break }
			if ($tunnelProc.HasExited) { break }
		}
		if ($tunnelReady) { break }
		if ($tunnelProc -and -not $tunnelProc.HasExited) { Stop-Process -Id $tunnelProc.Id -Force -ErrorAction SilentlyContinue }
		$tunnelProc = $null
		if ($publicHost -eq "" -and -not $rateLimited -and -not $tunnelProc) {
			# no hostname and not a rate limit — probably a transient failure
			$rateLimited = $false
		}
		if ($attempt -ge 3) {
			if ($rateLimited) {
				throw "Cloudflare refused to create a Quick Tunnel (rate-limited, HTTP 429 after $attempt attempts). Wait a minute and run this script again. See $tunErr."
			}
			throw "Cloudflare tunnel did not become ready. See $tunOut / $tunErr."
		}
		Write-Host "  Cloudflare said no (probably rate limit). Retrying in 15 s ..." -ForegroundColor Yellow
		Start-Sleep -Seconds 15
		$publicHost = ""
	}

	# New hostnames need a few seconds before the Cloudflare edge routes them.
	Write-Host "Tunnel registered — publishing route ..." -ForegroundColor Yellow
	Start-Sleep -Seconds 8

	$wssUrl = "wss://$publicHost"
	$publicLink = "${PageUrl}?server=$wssUrl"
	Write-Host "Public tunnel: $wssUrl" -ForegroundColor Green
	Write-Host ""
	Write-Host "========== SEND THIS LINK TO YOUR FRIENDS ==========" -ForegroundColor Cyan
	Write-Host $publicLink -ForegroundColor Yellow
	Write-Host "====================================================" -ForegroundColor Cyan
	Write-Host ""
	Write-Host "1) YOU (host) open the same link in your browser too, then MULTIPLAYER -> CREATE ROOM."
	Write-Host "2) Friends on any network open the link, JOIN ROOM (pick the room or type the 6-char code), READY,"
	Write-Host "   then you press START. Same Wi-Fi also works (no LAN IP needed)."
	Write-Host "3) Quick Tunnels need no account, but the URL changes every run and only works while this window is open."
	if ($startedRooms) {
		Write-Host "   Closing this window (Ctrl+C) stops the tunnel and the room server."
	} else {
		Write-Host "   Closing this window (Ctrl+C) stops the tunnel (your existing room server keeps running)."
	}
	Write-Host ""

	while ($true) {
		Start-Sleep -Seconds 1
		if ($tunnelProc -and $tunnelProc.HasExited) { throw "Cloudflare tunnel exited unexpectedly — see $tunOut / $tunErr." }
		if ($roomsProc -and $roomsProc.HasExited) { throw "Room server exited unexpectedly — see $roomsLog / $roomsErr." }
	}
} finally {
	if ($tunnelProc -and -not $tunnelProc.HasExited) { Stop-Process -Id $tunnelProc.Id -Force -ErrorAction SilentlyContinue }
	if ($startedRooms -and $roomsProc -and -not $roomsProc.HasExited) { Stop-Process -Id $roomsProc.Id -Force -ErrorAction SilentlyContinue }
}

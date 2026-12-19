# NovaHa - PvP / multiplayer probe test gate (one command).
#
# Runs the whole PvP regression suite end to end:
#   net_probe      single process (starts its own in-process room server on 17777)
#   sfx_probe      single process (audio ids / 3D mono / button hook)
#   police_sound_probe  single process (3D siren follows the police car, launch whoop, remote car)
#   ui_settings_probe   single process (sensitivity, key rebinding, custom cursor, pause ESC stack)
#   training_probe single process (title TRAINING button, solo start, offline world damage, 1-7 switch)
#   perf_probe     single process (cold spawns, city counts, cosmetic caps / pooling)
#   desync_probe   host + client
#   pvp_probe      host + client, modes br, brawl, brzone
#   pvp2_probe     host + client
#   lifecycle_probe  host + client, modes spawn, sudden, leave, spectate
#                  (spectate also spawns a second client process)
#   fx_probe       host + client
#   hit_probe      host + client (swept hits, rewind, occlusion, dedupe)
#
# One local room server (scenes/net/room_server.tscn) is started for the
# multi-process probes on a free local port and NOVAHA_SERVER is set for them.
# Every probe runs headless with outputs in a temp dir under %TEMP% (all paths
# are quoted, so spaces / non-ASCII paths work). Hung probe processes are
# killed after -TimeoutSec. Each probe's JSON "checks" array is parsed
# (desync_probe prints stats instead, so its invariants are checked here) and
# a final summary is printed. Exit code 0 = every check passed.
#
# Usage (Windows PowerShell 5.1+ or PowerShell 7):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\run_pvp_checks.ps1
#   pwsh -NoProfile -File tools/run_pvp_checks.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\run_pvp_checks.ps1 -Port 17777
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\run_pvp_checks.ps1 -Godot "C:\path\to\godot.exe"
#   $env:NOVAHA_GODOT = "C:\path\to\godot.exe"    # env override for the Godot exe
#
# Parameters:
#   -Port <int>        Port for the room server used by the multi-process
#                      probes. 0 (default) picks a free local port. 17777 works
#                      too: net_probe (hard-coded 17777) runs first, before the
#                      shared server is started.
#   -Godot <path>      Godot 4.8 executable. Default: $env:NOVAHA_GODOT, then
#                      the Steam install path, then "godot" on PATH.
#   -TimeoutSec <int>  Per-probe timeout in seconds (default 120); hung probe
#                      processes are killed and reported as failures.
#   -KeepTemp          Keep the temp output dir (probe JSON/logs) and print it.
#
# Prerequisites: Windows PowerShell 5.1+ / PowerShell 7, Godot 4.8, ~2-4 min.
# Does not modify any probe script or project file.

param(
	[int]$Port = 0,
	[string]$Godot = "",
	[int]$TimeoutSec = 120,
	[switch]$KeepTemp
)

$ErrorActionPreference = "Stop"
$script:root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path

function Q([string]$s) { return '"' + $s + '"' }

function Find-Godot {
	if ($Godot -ne "") { return $Godot }
	if ($env:NOVAHA_GODOT -and $env:NOVAHA_GODOT.Trim() -ne "") { return $env:NOVAHA_GODOT.Trim() }
	$steam = "C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
	if (Test-Path -LiteralPath $steam) { return $steam }
	$cmd = Get-Command godot -ErrorAction SilentlyContinue
	if ($cmd) { return $cmd.Source }
	throw "Godot 4.8 not found. Pass -Godot <path> or set NOVAHA_GODOT."
}

function Test-PortOpen([int]$p) {
	try {
		$c = New-Object System.Net.Sockets.TcpClient
		$ar = $c.BeginConnect("127.0.0.1", $p, $null, $null)
		$ok = $ar.AsyncWaitHandle.WaitOne(400)
		if ($ok -and $c.Connected) { $c.Close(); return $true }
		$c.Close()
	} catch { }
	return $false
}

function Get-FreePort {
	$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
	$l.Start()
	$p = ([System.Net.IPEndPoint]$l.LocalEndpoint).Port
	$l.Stop()
	return $p
}

function New-Check([string]$name, [bool]$ok, [string]$detail = "") {
	return [pscustomobject]@{ name = $name; ok = $ok; detail = $detail }
}

function Read-JsonFile([string]$path) {
	if (-not (Test-Path -LiteralPath $path)) { return $null }
	try {
		$raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop
		if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
		return ($raw | ConvertFrom-Json)
	} catch { return $null }
}

# Probe checks use compact keys n / ok / d; also accept name / detail.
function Get-Checks($json) {
	$out = @()
	foreach ($c in @($json.checks)) {
		if ($null -eq $c) { continue }
		$n = "?"
		if ($null -ne $c.n) { $n = [string]$c.n }
		elseif ($null -ne $c.name) { $n = [string]$c.name }
		$d = ""
		if ($null -ne $c.d) { $d = [string]$c.d }
		elseif ($null -ne $c.detail) { $d = [string]$c.detail }
		$out += New-Check $n ([bool]$c.ok) $d
	}
	return $out
}

function Get-Dist3($pos, [double]$x, [double]$y, [double]$z) {
	if ($null -eq $pos) { return 1e9 }
	$p = @($pos)
	if ($p.Count -lt 3) { return 1e9 }
	return [math]::Sqrt([math]::Pow([double]$p[0] - $x, 2) + [math]::Pow([double]$p[1] - $y, 2) + [math]::Pow([double]$p[2] - $z, 2))
}

# desync_probe writes stats (no "checks" array); derive the pass/fail checks
# from the values the probe is expected to produce (see docs/multiplayer-plan.md 9).
function Get-DesyncChecks($j, [string]$role) {
	if ($null -eq $j) { return @(New-Check "$role/result" $false "missing or invalid JSON output") }
	if ($null -ne $j.PSObject.Properties["error"]) { return @(New-Check "$role/error" $false ([string]$j.error)) }
	$checks = @()
	$sb = [int]$j.standing_before
	$sa = [int]$j.standing_after
	$checks += New-Check "$role/world_damage_synced" ($sb -gt 0 -and $sa -eq 0) ("standing {0} -> {1}" -f $sb, $sa)
	$hasAvatar = ($null -ne $j.remote_avatar_pos) -and ([int]$j.avatars -ge 1) -and ([int]$j.remote_avatar_id -gt 0)
	$checks += New-Check "$role/remote_avatar_present" $hasAvatar ("avatars={0} remote_id={1}" -f $j.avatars, $j.remote_avatar_id)
	if ($role -eq "host") {
		$d = Get-Dist3 $j.remote_avatar_pos 11.0 0.5 27.0
		$checks += New-Check "host/remote_avatar_position" ($d -le 1.0) ("dist={0:0.00} (want client at 11,0.5,27)" -f $d)
		$checks += New-Check "host/dmg_sent_once" ([int]$j.dmg_sent -eq 1 -and [int]$j.dmg_received -eq 0) ("dmg_sent={0} dmg_received={1}" -f $j.dmg_sent, $j.dmg_received)
		$checks += New-Check "host/no_spurious_reconcile" ([int]$j.reconciles -eq 0) ("reconciles={0}" -f $j.reconciles)
	} else {
		$d = Get-Dist3 $j.remote_avatar_pos 1.0 0.5 18.0
		$checks += New-Check "client/remote_avatar_position" ($d -le 1.0) ("dist={0:0.00} (want host at 1,0.5,18)" -f $d)
		$dm = Get-Dist3 $j.my_pos 11.0 0.5 27.0
		$snap = ([int]$j.reconciles -ge 1) -and ([double]$j.last_error -ge 100.0) -and ($dm -le 1.0)
		$checks += New-Check "client/teleport_snapped" $snap ("reconciles={0} last_error={1:0.00} my_pos_dist={2:0.00}" -f $j.reconciles, [double]$j.last_error, $dm)
		$checks += New-Check "client/dmg_received_once" ([int]$j.dmg_received -eq 1) ("dmg_received={0}" -f $j.dmg_received)
		$checks += New-Check "client/dreq_throttled" ([int]$j.dreq -gt 0 -and [int]$j.dreq -le 30) ("dreq={0} (36-hit storm; unthrottled would be 36)" -f $j.dreq)
	}
	return $checks
}

function Start-GodotProc([string]$argLine, [string]$log, [string]$err) {
	$p = Start-Process -FilePath $script:godotExe -WorkingDirectory $script:root -WindowStyle Hidden -PassThru `
		-RedirectStandardOutput $log -RedirectStandardError $err -ArgumentList $argLine
	try { $null = $p.Handle } catch { }
	$script:runProcs += $p
	return $p
}

function Wait-Procs($procs, [int]$limitSec) {
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	while ($true) {
		$alive = @($procs | Where-Object { $_.HasExited -eq $false })
		if ($alive.Count -eq 0) { break }
		if ($sw.Elapsed.TotalSeconds -ge $limitSec) { break }
		Start-Sleep -Milliseconds 100
	}
	$stuck = @($procs | Where-Object { $_.HasExited -eq $false })
	foreach ($p in $stuck) {
		try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
	}
	$sw.Stop()
	return [pscustomobject]@{ TimedOut = ($stuck.Count -gt 0); Seconds = $sw.Elapsed.TotalSeconds }
}

function Get-ExitText($p) {
	try { if ($p.HasExited) { return [string]$p.ExitCode } } catch { }
	return "?"
}

function Get-LogTail([string]$path, [int]$n) {
	if (-not (Test-Path -LiteralPath $path)) { return "" }
	try {
		$lines = @(Get-Content -LiteralPath $path -ErrorAction Stop | Where-Object { $_.Trim() -ne "" })
		if ($lines.Count -eq 0) { return "" }
		return (($lines | Select-Object -Last $n) -join " | ")
	} catch { return "" }
}

$script:totalPass = 0
$script:totalFail = 0
$script:probePass = 0
$script:probeFail = 0
$script:probeRows = @()

function Write-ProbeResult([string]$name, [double]$secs, $checks, [string[]]$notes = @()) {
	$checks = @($checks)
	$pass = @($checks | Where-Object { $_.ok }).Count
	$fail = @($checks | Where-Object { -not $_.ok }).Count
	$ok = ($fail -eq 0 -and $pass -gt 0)
	$tag = "FAIL"; $color = "Red"
	if ($ok) { $tag = "PASS"; $color = "Green" }
	Write-Host ("[{0}] {1,-18} {2,3}/{3,-3} checks  {4,6:0.0}s" -f $tag, $name, $pass, ($pass + $fail), $secs) -ForegroundColor $color
	foreach ($c in @($checks | Where-Object { -not $_.ok })) {
		$detail = [string]$c.detail
		if ($detail.Length -gt 200) { $detail = $detail.Substring(0, 197) + "..." }
		Write-Host ("         FAIL {0}  {1}" -f $c.name, $detail) -ForegroundColor Red
	}
	foreach ($n in $notes) {
		if ($n -ne "") { Write-Host ("         {0}" -f $n) -ForegroundColor DarkGray }
	}
	$script:totalPass += $pass
	$script:totalFail += $fail
	if ($ok) { $script:probePass++ } else { $script:probeFail++ }
	$script:probeRows += [pscustomobject]@{ name = $name; pass = $pass; fail = $fail; secs = $secs }
}

function Invoke-NetProbe {
	$dir = Join-Path $script:workDir "net_probe"
	New-Item -ItemType Directory -Path $dir -Force | Out-Null
	$log = Join-Path $dir "net_probe.log"
	$err = Join-Path $dir "net_probe.err"
	$argLine = "--headless --path " + (Q $script:root) + " --script tools/net_probe.gd"
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	$p = Start-GodotProc $argLine $log $err
	$w = Wait-Procs @($p) $TimeoutSec
	$sw.Stop()
	$checks = @()
	if (Test-Path -LiteralPath $log) {
		foreach ($line in @(Get-Content -LiteralPath $log -Encoding UTF8 -ErrorAction SilentlyContinue)) {
			if ($line -match '^\[netprobe\] (ok|FAIL)\s+(.*)$') {
				$checks += New-Check ([string]$Matches[2].Trim()) ($Matches[1] -eq "ok") ""
			}
		}
	}
	$allPass = $false
	if (Test-Path -LiteralPath $log) {
		$allPass = [bool](Select-String -LiteralPath $log -Pattern '^\[netprobe\] ALL PASS' -Quiet -ErrorAction SilentlyContinue)
	}
	if (-not $allPass) { $checks += New-Check "netprobe/ALL_PASS" $false "final ALL PASS line missing (exit $($p | Get-ExitText))" }
	if ($w.TimedOut) { $checks += New-Check "netprobe/timeout" $false ("hung process killed after {0}s" -f $TimeoutSec) }
	$notes = @()
	if (-not $allPass) {
		$tail = Get-LogTail $log 3
		if ($tail -ne "") { $notes += ("log: " + $tail) }
	}
	Write-ProbeResult "net_probe" $sw.Elapsed.TotalSeconds $checks $notes
}

function Invoke-SfxProbe {
	$dir = Join-Path $script:workDir "sfx_probe"
	New-Item -ItemType Directory -Path $dir -Force | Out-Null
	$log = Join-Path $dir "sfx_probe.log"
	$err = Join-Path $dir "sfx_probe.err"
	$argLine = "--headless --path " + (Q $script:root) + " --script tools/sfx_probe.gd"
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	$p = Start-GodotProc $argLine $log $err
	$w = Wait-Procs @($p) $TimeoutSec
	$sw.Stop()
	$checks = @()
	if (Test-Path -LiteralPath $log) {
		foreach ($line in @(Get-Content -LiteralPath $log -Encoding UTF8 -ErrorAction SilentlyContinue)) {
			if ($line -match '^\[sfxprobe\] (ok|FAIL)\s+(.*)$') {
				$checks += New-Check ([string]$Matches[2].Trim()) ($Matches[1] -eq "ok") ""
			}
		}
	}
	if ($w.TimedOut) { $checks += New-Check "sfxprobe/timeout" $false ("hung process killed after {0}s" -f $TimeoutSec) }
	if ($checks.Count -eq 0) { $checks += New-Check "sfxprobe/output" $false "no [sfxprobe] lines (exit $($p | Get-ExitText))" }
	$notes = @()
	if (@($checks | Where-Object { -not $_.ok }).Count -gt 0) {
		$tail = Get-LogTail $err 2
		if ($tail -ne "") { $notes += ("stderr: " + $tail) }
	}
	Write-ProbeResult "sfx_probe" $sw.Elapsed.TotalSeconds $checks $notes
}

# Generic single-process probe (police siren, training field, settings/cursor):
# passes when the script exits 0 and prints its final result line.
function Invoke-ScriptProbe {
	param([string]$Name, [string]$Script, [string]$ResultPattern)
	$dir = Join-Path $script:workDir $Name
	New-Item -ItemType Directory -Path $dir -Force | Out-Null
	$log = Join-Path $dir ($Name + ".log")
	$err = Join-Path $dir ($Name + ".err")
	$argLine = "--headless --path " + (Q $script:root) + " --script " + $Script
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	$p = Start-GodotProc $argLine $log $err
	$w = Wait-Procs @($p) $TimeoutSec
	$sw.Stop()
	$checks = @()
	$resultSeen = $false
	if (Test-Path -LiteralPath $log) {
		$resultSeen = [bool](Select-String -LiteralPath $log -Pattern $ResultPattern -Quiet -ErrorAction SilentlyContinue)
	}
	$exitText = Get-ExitText $p
	if ($w.TimedOut) { $checks += New-Check ($Name + "/timeout") $false ("hung process killed after {0}s" -f $TimeoutSec) }
	$checks += New-Check ($Name + "/result") $resultSeen ("result line missing (exit $exitText)") ""
	$checks += New-Check ($Name + "/exit0") ($exitText -eq "0") ("exit $exitText") ""
	Write-ProbeResult $Name $sw.Elapsed.TotalSeconds $checks @()
}

function Invoke-PerfProbe {
	$dir = Join-Path $script:workDir "perf_probe"
	New-Item -ItemType Directory -Path $dir -Force | Out-Null
	$log = Join-Path $dir "perf_probe.log"
	$err = Join-Path $dir "perf_probe.err"
	$json = Join-Path $dir "perf_probe.json"
	$argLine = "--headless --path " + (Q $script:root) + " --script tools/perf_probe.gd -- --out=" + (Q $json)
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	$p = Start-GodotProc $argLine $log $err
	$w = Wait-Procs @($p) $TimeoutSec
	$sw.Stop()
	$checks = @()
	if (Test-Path -LiteralPath $log) {
		foreach ($line in @(Get-Content -LiteralPath $log -Encoding UTF8 -ErrorAction SilentlyContinue)) {
			if ($line -match '^\[perfprobe\] (ok|FAIL)\s+(.*)$') {
				$checks += New-Check ([string]$Matches[2].Trim()) ($Matches[1] -eq "ok") ""
			}
		}
	}
	$resultSeen = $false
	if (Test-Path -LiteralPath $log) {
		$resultSeen = [bool](Select-String -LiteralPath $log -Pattern '^\[perfprobe\] RESULT: ' -Quiet -ErrorAction SilentlyContinue)
	}
	if (-not $resultSeen) { $checks += New-Check "perfprobe/RESULT" $false "RESULT line missing (exit $($p | Get-ExitText))" }
	if ($w.TimedOut) { $checks += New-Check "perfprobe/timeout" $false ("hung process killed after {0}s" -f $TimeoutSec) }
	if ($checks.Count -eq 0) { $checks += New-Check "perfprobe/output" $false "no [perfprobe] lines (exit $($p | Get-ExitText))" }
	$notes = @()
	if (@($checks | Where-Object { -not $_.ok }).Count -gt 0) {
		$tail = Get-LogTail $err 2
		if ($tail -ne "") { $notes += ("stderr: " + $tail) }
	}
	Write-ProbeResult "perf_probe" $sw.Elapsed.TotalSeconds $checks $notes
}

function Start-RoomServer([int]$p) {
	$log = Join-Path $script:workDir "room_server.log"
	$err = Join-Path $script:workDir "room_server.err"
	$argLine = "--headless --path " + (Q $script:root) + " res://scenes/net/room_server.tscn -- --port=$p"
	$proc = Start-GodotProc $argLine $log $err
	$deadline = (Get-Date).AddSeconds(25)
	while (-not (Test-PortOpen $p)) {
		if ($proc.HasExited) { throw ("Room server exited early (exit {0}). See {1}" -f (Get-ExitText $proc), $log) }
		if ((Get-Date) -gt $deadline) { throw ("Room server did not listen on port {0} within 25 s. See {1}" -f $p, $log) }
		Start-Sleep -Milliseconds 200
	}
	Write-Host ("Room server listening on ws://127.0.0.1:{0} (pid {1})" -f $p, $proc.Id)
	Write-Host ""
	return $proc
}

function Invoke-PairProbe {
	param([string]$Name, [string]$Script, [string]$Mode = "", [switch]$Desync)
	$dir = Join-Path $script:workDir ($Name -replace '[^A-Za-z0-9_.-]', '_')
	New-Item -ItemType Directory -Path $dir -Force | Out-Null
	$code = Join-Path $dir "code.txt"
	$hostJson = Join-Path $dir "host.json"
	$clientJson = Join-Path $dir "client.json"
	$hLog = Join-Path $dir "host.log"; $hErr = Join-Path $dir "host.err"
	$cLog = Join-Path $dir "client.log"; $cErr = Join-Path $dir "client.err"
	$modeArgText = ""
	if ($Mode -ne "") {
		$modeArgText = " --mode=" + $Mode
	}
	$base = "--headless --path " + (Q $script:root) + " --script tools/" + $Script + " -- "
	$hArgs = $base + "--role=host" + $modeArgText + " --code=" + (Q $code) + " --out=" + (Q $hostJson)
	$cArgs = $base + "--role=client" + $modeArgText + " --code=" + (Q $code) + " --out=" + (Q $clientJson)
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	$hp = Start-GodotProc $hArgs $hLog $hErr
	$cp = Start-GodotProc $cArgs $cLog $cErr
	$w = Wait-Procs @($hp, $cp) $TimeoutSec
	$sw.Stop()

	$checks = @()
	if ($Desync) {
		$checks += @(Get-DesyncChecks (Read-JsonFile $hostJson) "host")
		$checks += @(Get-DesyncChecks (Read-JsonFile $clientJson) "client")
	} else {
		foreach ($side in @(@("host", $hostJson), @("client", $clientJson))) {
			$role = [string]$side[0]
			$j = Read-JsonFile ([string]$side[1])
			if ($null -eq $j) {
				$checks += New-Check "$role/result" $false "missing or invalid JSON output"
				continue
			}
			$rc = @(Get-Checks $j)
			if ($rc.Count -eq 0) { $checks += New-Check "$role/checks" $false "probe wrote no checks" }
			$checks += $rc
		}
	}
	if ($w.TimedOut) { $checks += New-Check ($Name + "/timeout") $false ("hung process killed after {0}s" -f $TimeoutSec) }

	$notes = @()
	if (@($checks | Where-Object { -not $_.ok }).Count -gt 0) {
		$notes += ("exit codes: host={0} client={1}" -f (Get-ExitText $hp), (Get-ExitText $cp))
		foreach ($side in @(@("host", $hErr, $hLog), @("client", $cErr, $cLog))) {
			$tail = Get-LogTail ([string]$side[1]) 2
			$kind = "stderr"
			if ($tail -eq "") { $tail = Get-LogTail ([string]$side[2]) 3; $kind = "log" }
			if ($tail -ne "") { $notes += ("{0} {1}: {2}" -f $side[0], $kind, $tail) }
		}
	}
	Write-ProbeResult $Name $sw.Elapsed.TotalSeconds $checks $notes
}

# ---------------------------------------------------------------- main ------
$godotExe = Find-Godot
if (Test-Path -LiteralPath $godotExe) {
	$godotExe = (Resolve-Path -LiteralPath $godotExe).Path
} else {
	$resolvedCmd = Get-Command $godotExe -ErrorAction SilentlyContinue
	if ($resolvedCmd) { $godotExe = $resolvedCmd.Source }
	else { throw ("Godot executable not found: {0}. Pass -Godot <path> or set NOVAHA_GODOT." -f $godotExe) }
}
if ($TimeoutSec -lt 5) { throw "-TimeoutSec must be at least 5." }
if ($Port -lt 0 -or $Port -gt 65535) { throw "-Port must be 0 (auto) or 1..65535." }
if ($Port -eq 0) { $Port = Get-FreePort }
if (Test-PortOpen $Port) { throw ("Port {0} is already in use (a room server may be running). Use -Port 0 to auto-pick." -f $Port) }

$script:godotExe = $godotExe
$script:runProcs = @()
$script:serverProc = $null
$tempBase = $env:TEMP
if (-not $tempBase) { $tempBase = [System.IO.Path]::GetTempPath() }
$script:workDir = Join-Path $tempBase ("NovaHa-pvp-checks-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $script:workDir -Force | Out-Null
$hadServerEnv = Test-Path Env:NOVAHA_SERVER
$oldServerEnv = $env:NOVAHA_SERVER
$total = [System.Diagnostics.Stopwatch]::StartNew()
$netProbePort = 17777

Write-Host "NovaHa PvP probe test gate"
Write-Host ("  Godot:    {0}" -f $script:godotExe)
Write-Host ("  Repo:     {0}" -f $script:root)
Write-Host ("  Server:   ws://127.0.0.1:{0} (multi-process probes)" -f $Port)
Write-Host ("  Temp dir: {0}" -f $script:workDir)
Write-Host ("  Timeout:  {0}s per probe" -f $TimeoutSec)
Write-Host ""

$exitCode = 1
try {
	if (Test-PortOpen $netProbePort) {
		Write-Host ("WARNING: port {0} is already in use; net_probe hard-codes ws://127.0.0.1:{0} and may fail." -f $netProbePort) -ForegroundColor Yellow
	}
	Invoke-NetProbe
	Invoke-SfxProbe
	Invoke-ScriptProbe -Name "police_sound_probe" -Script "tools/police_sound_probe.gd" -ResultPattern 'RESULT \d+/\d+'
	Invoke-ScriptProbe -Name "ui_settings_probe" -Script "tools/ui_settings_probe.gd" -ResultPattern '\d+/\d+ checks passed'
	Invoke-ScriptProbe -Name "training_probe" -Script "tools/training_probe.gd" -ResultPattern '\[training\] RESULT \d+/\d+'
	Invoke-PerfProbe
	$script:serverProc = Start-RoomServer $Port
	$env:NOVAHA_SERVER = "ws://127.0.0.1:$Port"
	Invoke-PairProbe -Name "desync_probe" -Script "desync_probe.gd" -Desync
	foreach ($m in @("br", "brawl", "brzone")) {
		Invoke-PairProbe -Name ("pvp_probe/" + $m) -Script "pvp_probe.gd" -Mode $m
	}
	Invoke-PairProbe -Name "pvp2_probe" -Script "pvp2_probe.gd"
	foreach ($m in @("br", "brawl")) {
		Invoke-PairProbe -Name ("health_pack_probe/" + $m) -Script "health_pack_probe.gd" -Mode $m
	}
	foreach ($m in @("spawn", "sudden", "leave", "spectate")) {
		Invoke-PairProbe -Name ("lifecycle_probe/" + $m) -Script "lifecycle_probe.gd" -Mode $m
	}
	Invoke-PairProbe -Name "fx_probe" -Script "fx_probe.gd"
	Invoke-PairProbe -Name "hit_probe" -Script "hit_probe.gd"
	$exitCode = 1
	if ($script:totalFail -eq 0 -and $script:totalPass -gt 0) { $exitCode = 0 }
} catch {
	Write-Host ("ERROR: {0}" -f $_.Exception.Message) -ForegroundColor Red
	$script:probeFail++
	$exitCode = 1
} finally {
	$total.Stop()
	if ($script:serverProc -and -not $script:serverProc.HasExited) {
		try { Stop-Process -Id $script:serverProc.Id -Force -ErrorAction SilentlyContinue } catch { }
	}
	foreach ($p in @($script:runProcs)) {
		try { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { }
	}
	$script:serverProc = $null
	if ($hadServerEnv) { $env:NOVAHA_SERVER = $oldServerEnv }
	else { Remove-Item Env:NOVAHA_SERVER -ErrorAction SilentlyContinue }
}

Write-Host ""
Write-Host "================ SUMMARY ================"
foreach ($r in $script:probeRows) {
	$tag = "FAIL"
	if ($r.fail -eq 0 -and $r.pass -gt 0) { $tag = "PASS" }
	Write-Host ("  {0}  {1,-18} {2,3}/{3,-3}  {4,6:0.0}s" -f $tag, $r.name, $r.pass, ($r.pass + $r.fail), $r.secs)
}
Write-Host ("  Probes: {0} passed, {1} failed   Checks: {2} passed, {3} failed   Total: {4:0.0}s" -f $script:probePass, $script:probeFail, $script:totalPass, $script:totalFail, $total.Elapsed.TotalSeconds)
if ($exitCode -eq 0) {
	Write-Host "  RESULT: PASS" -ForegroundColor Green
} else {
	Write-Host "  RESULT: FAIL" -ForegroundColor Red
}
if ($KeepTemp) {
	Write-Host ("  Temp outputs kept: {0}" -f $script:workDir)
} else {
	try { Remove-Item -LiteralPath $script:workDir -Recurse -Force -ErrorAction Stop } catch { Write-Host ("  Could not remove temp dir: {0}" -f $script:workDir) -ForegroundColor Yellow }
}
exit $exitCode

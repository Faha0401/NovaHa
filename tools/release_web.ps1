<#
.SYNOPSIS
  Publish a new NovaHa Web release to GitHub Pages.

.DESCRIPTION
  One command for "edit locally -> ship a new version":
    1. Reads version / date / changelog from config/release.json and syncs
       project.godot `config/version` (the title screen's "!" patch notes read
       the same release.json at runtime).
    2. Exports the Web build (temporarily disabling the editor-only Godot MCP
       bridge, restoring project.godot afterwards).
    3. Copies export/web into the gh-pages branch (temporary worktree), commits
       it as "Web build: vX.Y.Z ..." and pushes it.
    4. Prints the live URL and the shipped file sizes.

  Before running: edit config/release.json (version, date, sections) + any
  code/content, commit and push `main`, then run this script from a clean
  worktree. Everything the browser receives is in the pushed pck, so the
  version bump + changelog go live together.

.PARAMETER Godot
  Path to the Godot 4.x console/editor executable. Defaults to
  $env:NOVAHA_GODOT, then the Steam install path, then `godot` on PATH.

.PARAMETER SkipExport
  Re-push the existing export/web folder without re-exporting.

.PARAMETER SkipPush
  Export only; do not touch the gh-pages branch.

.PARAMETER AllowDirty
  Allow running with uncommitted changes (not recommended: the Web build is
  then not reproducible from a commit).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\release_web.ps1
#>
param(
	[string]$Godot = "",
	[switch]$SkipExport,
	[switch]$SkipPush,
	[switch]$AllowDirty
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$enc = New-Object System.Text.UTF8Encoding($false)

function Fail([string]$msg) {
	Write-Host "[release] ERROR: $msg" -ForegroundColor Red
	exit 1
}

# --- 1. release metadata + version sync -----------------------------------
$releaseJson = Join-Path $Root "config\release.json"
if (-not (Test-Path -LiteralPath $releaseJson)) { Fail "config/release.json not found" }
try {
	$release = Get-Content -LiteralPath $releaseJson -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
	Fail "config/release.json is not valid JSON: $($_.Exception.Message)"
}
$ver = [string]$release.version
if ($ver -notmatch '^\d+\.\d+(\.\d+)?$') { Fail "release.json version '$ver' is not like 1.1.0" }
$date = [string]$release.date
if ([string]::IsNullOrWhiteSpace($date)) { $date = Get-Date -Format "yyyy-MM-dd" }
Write-Host "[release] version $ver ($date)"

$projPath = Join-Path $Root "project.godot"
$projOrig = [IO.File]::ReadAllText($projPath, $enc)
$projSynced = [regex]::Replace($projOrig, '(?m)^config/version="[^"]*"', ('config/version="' + $ver + '"'))
if ($projSynced -ne $projOrig) {
	[IO.File]::WriteAllText($projPath, $projSynced, $enc)
	Write-Host "[release] project.godot config/version -> $ver"
}

# --- 2. working tree: auto-commit local edits (balance, release notes...) --
# After editing in the F9 panel and pressing SAVE, just run this script: any
# local changes (config/balance.json, config/release.json, synced
# project.godot, ...) are committed and pushed to main automatically.
$statusLines = @(git status --porcelain)
if ($statusLines.Count -gt 0 -and -not $AllowDirty) {
	Write-Host "[release] local changes found — committing them on main:" -ForegroundColor Yellow
	$statusLines | ForEach-Object { Write-Host "  $_" }
	$ErrorActionPreference = "Continue"
	git add -A
	git commit -q -m "Balance/release update v$ver ($date)"
	if ($LASTEXITCODE -ne 0) { Fail "git commit failed — commit your changes manually on main and run again" }
	git push origin main 2>$null | Out-Null
	if ($LASTEXITCODE -ne 0) {
		Write-Host "[release] WARNING: git push origin main failed — local commit kept, publish continues" -ForegroundColor Yellow
	}
}

$mainHash = (git rev-parse --short HEAD 2>$null)
if (-not $mainHash) { $mainHash = "unknown" }

# --- 3. Web export ---------------------------------------------------------
$outDir = Join-Path $Root "export\web"
$indexHtml = Join-Path $outDir "index.html"
$pckPath = Join-Path $outDir "index.pck"

if (-not $SkipExport) {
	if ([string]::IsNullOrWhiteSpace($Godot)) {
		$candidates = @()
		if ($env:NOVAHA_GODOT) { $candidates += $env:NOVAHA_GODOT }
		$candidates += "C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
		$cmd = Get-Command godot -ErrorAction SilentlyContinue
		if ($cmd) { $candidates += $cmd.Source }
		$Godot = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
	}
	if (-not $Godot) { Fail "Godot executable not found — pass -Godot <path> or set NOVAHA_GODOT" }

	# Editor-only helpers break `--export-release` (autoload in excluded addons/*).
	$projExport = [regex]::Replace($projSynced, '(?m)^McpRuntime="[^"]*"\r?\n?', '')
	$projExport = [regex]::Replace($projExport, 'enabled=PackedStringArray\("res://addons/godot-mcp/plugin.cfg"\)', 'enabled=PackedStringArray()')
	New-Item -ItemType Directory -Force -Path $outDir | Out-Null
	$before = $null
	if (Test-Path -LiteralPath $pckPath) { $before = (Get-Item -LiteralPath $pckPath).LastWriteTimeUtc }

	$logOut = Join-Path $env:TEMP ("novaha-export-{0}.out.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
	$logErr = Join-Path $env:TEMP ("novaha-export-{0}.err.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
	try {
		[IO.File]::WriteAllText($projPath, $projExport, $enc)
		Write-Host "[release] exporting Web build..."
		$args = @("--headless", "--path", $Root, "--export-release", "Web", $indexHtml)
		$proc = Start-Process -FilePath $Godot -ArgumentList $args -NoNewWindow -Wait -PassThru `
			-RedirectStandardOutput $logOut -RedirectStandardError $logErr
		$code = $proc.ExitCode
	} finally {
		[IO.File]::WriteAllText($projPath, $projSynced, $enc)
	}
	if (-not (Test-Path -LiteralPath $pckPath)) { Fail "export produced no index.pck (godot exit $code) — see $logOut / $logErr" }
	$pckNow = Get-Item -LiteralPath $pckPath
	if ($before -and $pckNow.LastWriteTimeUtc -le $before) {
		Write-Host "[release] WARNING: index.pck timestamp did not change — export may have failed" -ForegroundColor Yellow
		Write-Host "[release] godot exit $code — log: $logOut" -ForegroundColor Yellow
	}
	if ($code -ne 0) {
		Write-Host "[release] WARNING: godot exited with $code (log: $logOut)" -ForegroundColor Yellow
	}
	Write-Host "[release] exported index.pck = $($pckNow.Length) bytes (log: $logOut)"
} else {
	if (-not (Test-Path -LiteralPath $pckPath)) { Fail "-SkipExport given but export/web/index.pck does not exist" }
}

foreach ($need in @("index.html", "index.js", "index.wasm", "index.pck")) {
	if (-not (Test-Path -LiteralPath (Join-Path $outDir $need))) { Fail "export/web/$need is missing" }
}
$pckSize = (Get-Item -LiteralPath $pckPath).Length

# --- 4. publish to gh-pages -------------------------------------------------
if (-not $SkipPush) {
	# git writes progress/warnings to stderr; Windows PowerShell 5.1 with
	# ErrorActionPreference=Stop turns redirected stderr into a terminating
	# "NativeCommandError" (seen on git fetch). Every step below checks
	# $LASTEXITCODE explicitly, so keep stderr non-fatal here.
	$ErrorActionPreference = "Continue"
	$pagesBranch = "origin/gh-pages"
	git fetch origin gh-pages 2>$null | Out-Null
	if ($LASTEXITCODE -ne 0) {
		Write-Host "[release] WARNING: git fetch origin gh-pages failed — using local refs" -ForegroundColor Yellow
		if (git rev-parse --verify --quiet gh-pages 2>$null) { $pagesBranch = "gh-pages" }
	}
	$tmp = Join-Path $env:TEMP ("novaha-gh-pages-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
	git worktree prune
	git worktree add --detach $tmp $pagesBranch 2>&1 | Out-Null
	if ($LASTEXITCODE -ne 0) { Fail "could not create gh-pages worktree from $pagesBranch" }
	$pushed = $false
	try {
		Get-ChildItem -LiteralPath $tmp -Force | Where-Object { $_.Name -ne ".git" } | ForEach-Object {
			Remove-Item -LiteralPath $_.FullName -Recurse -Force
		}
		Copy-Item -Path (Join-Path $outDir "*") -Destination $tmp -Recurse -Force
		Push-Location $tmp
		try {
			git add -A
			$staged = @(git diff --cached --name-only)
			if ($staged.Count -eq 0) {
				Write-Host "[release] gh-pages content unchanged — nothing to commit"
				$pushed = $true
			} else {
				$msg = "Web build: v$ver ($date) (main $mainHash)"
				git commit -m $msg | Out-Null
				if ($LASTEXITCODE -ne 0) { Fail "gh-pages commit failed" }
				$hash = (git rev-parse --short HEAD)
				Write-Host "[release] gh-pages commit $hash — $msg"
				git push origin HEAD:gh-pages 2>&1 | ForEach-Object { Write-Host "  $_" }
				if ($LASTEXITCODE -ne 0) { Fail "git push origin gh-pages failed" }
				$pushed = $true
			}
		} finally {
			Pop-Location
		}
	} finally {
		git worktree remove --force $tmp 2>$null | Out-Null
		git worktree prune
	}
	if ($pushed) { Write-Host "[release] published -> https://faha0401.github.io/NovaHa/" }
}

Write-Host ""
Write-Host "[release] DONE  v$ver ($date)  main $mainHash  index.pck=$pckSize bytes" -ForegroundColor Green
Write-Host "[release] GitHub Pages needs ~30-60 s to serve the new index.pck."
Write-Host "[release] Reminder: record the release in AGENT_SYNC.md and push main."

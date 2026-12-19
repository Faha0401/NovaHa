@echo off
setlocal
rem NovaHa Web release -> Cloudflare Worker + R2 only (novaha-web).
rem Double-click, or call with args such as -SkipExport / -SkipPush / -AllowDirty.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\release_web.ps1" -Backend cloudflare %*
set "CODE=%ERRORLEVEL%"
if "%~1"=="" pause
exit /b %CODE%

@echo off
setlocal
rem NovaHa Web release wrapper. Double-click, or call from cmd/bash with args
rem such as -SkipExport / -SkipPush / -AllowDirty.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\release_web.ps1" %*
set "CODE=%ERRORLEVEL%"
if "%~1"=="" pause
exit /b %CODE%
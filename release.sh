#!/usr/bin/env bash
# NovaHa Web release wrapper for Git Bash. Usage: bash release.sh [args]
# (forwards to tools/release_web.ps1; edit config/release.json for version+changelog)
set -uo pipefail
cd "$(dirname "$0")"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "tools/release_web.ps1" "$@"
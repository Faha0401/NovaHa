#!/usr/bin/env bash
# NovaHa Web release wrapper for Git Bash. Usage: bash release.sh [args]
# (forwards to tools/release_web.sh — edit config/release.json for version+changelog)
#   bash release.sh --backend cloudflare   # R2 upload + Worker deploy
#   bash release.sh --backend both         # GitHub Pages, then Cloudflare
#   bash release.sh                        # GitHub Pages only (default)
set -uo pipefail
cd "$(dirname "$0")"
exec bash tools/release_web.sh "$@"

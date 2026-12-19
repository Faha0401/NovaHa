#!/usr/bin/env bash
# NovaHa Web release — bash twin of tools/release_web.ps1.
#
#   bash tools/release_web.sh [--backend github|cloudflare|both]
#                             [--skip-export] [--skip-push] [--allow-dirty]
#                             [--godot PATH] [--help]
#
# "edit locally -> ship a new version":
#   1. reads version/date/changelog from config/release.json and syncs
#      project.godot `config/version` (title screen "!" PATCH NOTES read the
#      same release.json at runtime);
#   2. auto-commits & pushes any local changes on main (config/balance.json,
#      config/release.json, ...) unless --allow-dirty;
#   3. exports the Web build (temporarily removing the editor-only Godot MCP
#      autoload/plugin from project.godot, restoring it afterwards);
#   4. publishes: --backend github pushes export/web to the gh-pages branch,
#      --backend cloudflare uploads every file to the R2 bucket `novaha-web`
#      and deploys the `novaha-web` Worker (server/web), --backend both does
#      both (default: github).
#
# Old PowerShell-style flags (-Backend cloudflare, -SkipExport, -SkipPush,
# -AllowDirty, -Godot <path>) are accepted too, so release.sh can forward them.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

BACKEND="github"
SKIP_EXPORT=0
SKIP_PUSH=0
ALLOW_DIRTY=0
GODOT="${NOVAHA_GODOT:-}"
WRANGLER_PKG="wrangler@4.173.1"
R2_BUCKET="novaha-web"
WORKER_URL="https://novaha-web.novaha.workers.dev/"
PAGES_URL="https://faha0401.github.io/NovaHa/"

fail() { echo "[release] ERROR: $*" >&2; exit 1; }
note() { echo "[release] $*"; }

usage() {
	sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
	exit 0
}

while [ $# -gt 0 ]; do
	case "$1" in
		--help|-h|-Help) usage ;;
		--backend|-Backend) BACKEND="${2:-}"; shift 2 ;;
		--backend=*|-Backend=*) BACKEND="${1#*=}"; shift ;;
		--skip-export|-SkipExport) SKIP_EXPORT=1; shift ;;
		--skip-push|-SkipPush) SKIP_PUSH=1; shift ;;
		--allow-dirty|-AllowDirty) ALLOW_DIRTY=1; shift ;;
		--godot|-Godot) GODOT="${2:-}"; shift 2 ;;
		*) fail "unknown argument: $1 (try --help)" ;;
	esac
done
case "$BACKEND" in
	github|cloudflare|both) ;;
	*) fail "--backend must be github|cloudflare|both (got '$BACKEND')" ;;
esac

# --- helpers -----------------------------------------------------------------
# python is used for JSON + project.godot txt edits (works in Git Bash and on
# Linux/macOS; falls back to node if python is not on PATH).
PY=""
for cand in python python3 node; do
	if command -v "$cand" >/dev/null 2>&1; then PY="$cand"; break; fi
done
[ -n "$PY" ] || fail "python or node is required (for reading config/release.json)"

json_get() { # json_get <key>  -> prints the string value
	"$PY" - "$1" <<'PYEOF'
import json, sys
try:
    d = json.load(open("config/release.json", encoding="utf-8"))
except Exception as e:
    sys.stderr.write("release.json: %s\n" % e); sys.exit(1)
v = d.get(sys.argv[1], "")
print("" if v is None else v)
PYEOF
}

# --- 1. release metadata + version sync --------------------------------------
[ -f config/release.json ] || fail "config/release.json not found"
VER="$(json_get version)" || fail "config/release.json is not valid JSON"
DATE="$(json_get date)"
[[ "$VER" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || fail "release.json version '$VER' is not like 1.1.0"
[ -n "$DATE" ] || DATE="$(date +%Y-%m-%d)"
note "version $VER ($DATE)"

# Sync config/version and remember the original bytes (restored after export).
PROJ_BACKUP="$(mktemp)"
cp -f project.godot "$PROJ_BACKUP"
restore_project() {
	if [ -f "$PROJ_BACKUP" ]; then cp -f "$PROJ_BACKUP" project.godot; rm -f "$PROJ_BACKUP"; fi
}
trap restore_project EXIT

"$PY" - "$VER" <<'PYEOF'
import re, sys
p = "project.godot"
s = open(p, encoding="utf-8", newline="").read()
new, n = re.subn(r'(?m)^config/version="[^"]*"', 'config/version="%s"' % sys.argv[1], s)
if n and new != s:
    open(p, "w", encoding="utf-8", newline="").write(new)
    print("[release] project.godot config/version -> %s" % sys.argv[1])
PYEOF

# --- 2. working tree: auto-commit local edits (balance, release notes...) ---
if [ -n "$(git status --porcelain)" ] && [ "$ALLOW_DIRTY" = "0" ]; then
	echo "[release] local changes found — committing them on main:"
	git status --porcelain | sed 's/^/  /'
	git add -A
	if ! git commit -q -m "Balance/release update v$VER ($DATE)"; then
		fail "git commit failed — commit your changes manually on main and run again"
	fi
	if ! git push origin main >/dev/null 2>&1; then
		echo "[release] WARNING: git push origin main failed — local commit kept, publish continues"
	fi
fi
MAIN_HASH="$(git rev-parse --short HEAD 2>/dev/null || true)"
[ -n "$MAIN_HASH" ] || MAIN_HASH="unknown"

# --- 3. Web export ------------------------------------------------------------
OUT_DIR="$ROOT/export/web"
INDEX_HTML="$OUT_DIR/index.html"
PCK="$OUT_DIR/index.pck"

if [ "$SKIP_EXPORT" = "0" ]; then
	if [ -z "$GODOT" ]; then
		for cand in \
			"/c/Program Files (x86)/Steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe" \
			"/c/Program Files/Steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe"; do
			[ -f "$cand" ] && GODOT="$cand" && break
		done
		[ -n "$GODOT" ] || GODOT="$(command -v godot 2>/dev/null || true)"
	fi
	[ -n "$GODOT" ] && [ -f "$GODOT" ] || fail "Godot executable not found — pass --godot <path> or set NOVAHA_GODOT"
	mkdir -p "$OUT_DIR"

	# Editor-only helpers break --export-release (autoload inside excluded addons/*).
	"$PY" - <<'PYEOF'
import re
s = open("project.godot", encoding="utf-8", newline="").read()
s = re.sub(r'(?m)^McpRuntime="[^"]*"\r?\n?', '', s)
s = s.replace('enabled=PackedStringArray("res://addons/godot-mcp/plugin.cfg")', 'enabled=PackedStringArray()')
open("project.godot", "w", encoding="utf-8", newline="").write(s)
PYEOF

	BEFORE=""
	[ -f "$PCK" ] && BEFORE="$(stat -c %Y "$PCK" 2>/dev/null || true)"
	LOG_OUT="$(mktemp -t novaha-export-XXXXXX.out.log)"
	LOG_ERR="$(mktemp -t novaha-export-XXXXXX.err.log)"
	note "exporting Web build..."
	"$GODOT" --headless --path "$ROOT" --export-release "Web" "$INDEX_HTML" >"$LOG_OUT" 2>"$LOG_ERR"
	EXPORT_CODE=$?
	restore_project
	trap - EXIT

	[ -f "$PCK" ] || fail "export produced no index.pck (godot exit $EXPORT_CODE) — see $LOG_OUT / $LOG_ERR"
	AFTER="$(stat -c %Y "$PCK" 2>/dev/null || true)"
	if [ -n "$BEFORE" ] && [ "$AFTER" = "$BEFORE" ]; then
		echo "[release] WARNING: index.pck timestamp did not change — export may have failed (log: $LOG_OUT)"
	fi
	if [ "$EXPORT_CODE" != "0" ]; then
		echo "[release] WARNING: godot exited with $EXPORT_CODE (log: $LOG_OUT)"
	fi
	note "exported index.pck = $(wc -c <"$PCK" | tr -d ' ') bytes (log: $LOG_OUT)"
else
	[ -f "$PCK" ] || fail "--skip-export given but export/web/index.pck does not exist"
fi
restore_project
trap - EXIT

for need in index.html index.js index.wasm index.pck; do
	[ -f "$OUT_DIR/$need" ] || fail "export/web/$need is missing"
done
PCK_SIZE="$(wc -c <"$PCK" | tr -d ' ')"
[ "$SKIP_PUSH" = "1" ] || ALLOW_DIRTY="$ALLOW_DIRTY" # no-op (keeps shellcheck quiet)

# --- 4. publish: GitHub Pages ---------------------------------------------------
if [ "$SKIP_PUSH" = "0" ] && { [ "$BACKEND" = "github" ] || [ "$BACKEND" = "both" ]; }; then
	PAGES_REF="origin/gh-pages"
	if ! git fetch origin gh-pages >/dev/null 2>&1; then
		echo "[release] WARNING: git fetch origin gh-pages failed — using local refs"
		if git rev-parse --verify --quiet gh-pages >/dev/null; then PAGES_REF="gh-pages"; fi
	fi
	TMP="$(mktemp -d -t novaha-gh-pages-XXXXXX)"
	rmdir "$TMP" 2>/dev/null || true
	git worktree prune
	git worktree add --detach "$TMP" "$PAGES_REF" >/dev/null 2>&1 || fail "could not create gh-pages worktree from $PAGES_REF"
	PUSHED=0
	(
		cd "$TMP" || exit 1
		find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
		cp -R "$OUT_DIR"/. .
		git add -A
		if [ -z "$(git diff --cached --name-only)" ]; then
			echo "[release] gh-pages content unchanged — nothing to commit"
			exit 0
		fi
		MSG="Web build: v$VER ($DATE) (main $MAIN_HASH)"
		git commit -q -m "$MSG" || exit 1
		echo "[release] gh-pages commit $(git rev-parse --short HEAD) — $MSG"
		git push origin HEAD:gh-pages || exit 1
	)
	[ $? -eq 0 ] && PUSHED=1
	git worktree remove --force "$TMP" >/dev/null 2>&1 || true
	git worktree prune
	[ "$PUSHED" = "1" ] || fail "gh-pages publish failed"
	note "published -> $PAGES_URL"
fi

# --- 5. publish: Cloudflare Worker + R2 -----------------------------------------
# The build (index.pck ~90 MB, index.wasm ~32 MB) is larger than the 25 MiB
# per-file hard limit of Workers static assets / Pages, so the Worker
# `novaha-web` streams every file from the R2 bucket `novaha-web`
# (see server/web). Uploading + deploying is one command per file + one deploy.
if [ "$SKIP_PUSH" = "0" ] && { [ "$BACKEND" = "cloudflare" ] || [ "$BACKEND" = "both" ]; }; then
	# Prefer the newest fnm-managed Node (wrangler 4 needs >= 22.19; an older
	# node may also be on PATH). Windows Git Bash: $APPDATA is a Windows path.
	NPX=""
	for base in "${APPDATA:-}" "$HOME/AppData/Roaming" "$HOME"; do
		[ -n "$base" ] || continue
		base_unix="$base"
		if command -v cygpath >/dev/null 2>&1; then base_unix="$(cygpath -u "$base")"; fi
		[ -d "$base_unix/fnm/node-versions" ] || continue
		for inst in $(ls -d "$base_unix"/fnm/node-versions/*/installation 2>/dev/null | sort -V -r); do
			if [ -f "$inst/npx" ] || [ -f "$inst/npx.cmd" ]; then
				export PATH="$inst:$PATH"
				NPX="npx"
				break 2
			fi
		done
	done
	if [ -z "$NPX" ] && command -v npx >/dev/null 2>&1; then NPX="npx"; fi
	[ -n "$NPX" ] || fail "npx not found — install Node.js (or put it on PATH) to publish to Cloudflare"
	[ -f server/web/wrangler.toml ] || fail "server/web/wrangler.toml is missing"

	W() { npx --yes "$WRANGLER_PKG" "$@" 2>&1; }

	# One-time: make sure the R2 bucket exists (creates it on the first run).
	LIST_OUT="$(W r2 bucket list)"
	if ! printf '%s' "$LIST_OUT" | grep -q "$R2_BUCKET"; then
		if printf '%s' "$LIST_OUT" | grep -qE "10042|enable R2"; then
			fail "R2 is not enabled on this Cloudflare account — enable R2 in the dashboard (R2 Object Storage -> Enable), then re-run."
		fi
		MK_OUT="$(W r2 bucket create "$R2_BUCKET")"
		if ! printf '%s' "$MK_OUT" | grep -qE "Created bucket|already exists"; then
			printf '%s\n' "$MK_OUT"
			fail "could not create R2 bucket $R2_BUCKET — is R2 enabled on the Cloudflare account?"
		fi
		note "created R2 bucket $R2_BUCKET"
	fi

	# All non-import files in export/web go to the bucket root under the same names.
	for f in "$OUT_DIR"/*; do
		[ -f "$f" ] || continue
		case "$f" in *.import) continue ;; esac
		name="$(basename "$f")"
		size="$(wc -c <"$f" | tr -d ' ')"
		out="$(W r2 object put "$R2_BUCKET/$name" --file "$f" --remote)"
		if ! printf '%s' "$out" | grep -q "Upload complete"; then
			printf '%s\n' "$out"
			fail "R2 upload failed for $name — is R2 enabled in the Cloudflare dashboard and are you logged in (wrangler login)?"
		fi
		note "R2 <- $name ($size bytes)"
	done

	DEP_OUT="$(cd server/web && npx --yes "$WRANGLER_PKG" deploy 2>&1)"
	printf '%s\n' "$DEP_OUT"
	printf '%s' "$DEP_OUT" | grep -q "Deployed" || fail "wrangler deploy failed"
	note "published -> $WORKER_URL"
fi

echo
echo "[release] DONE  v$VER ($DATE)  main $MAIN_HASH  index.pck=$PCK_SIZE bytes  backend=$BACKEND"
if [ "$SKIP_PUSH" = "0" ] && [ "$BACKEND" != "cloudflare" ]; then
	echo "[release] GitHub Pages needs ~30-60 s to serve the new index.pck."
fi
if [ "$SKIP_PUSH" = "0" ] && [ "$BACKEND" != "github" ]; then
	echo "[release] Cloudflare Worker / R2 is updated immediately (cache is no-cache + ETag)."
fi
echo "[release] Reminder: record the release in AGENT_SYNC.md and push main."

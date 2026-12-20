# NovaHa Release Runbook (internal)

Ops notes for the standing **Release** worker (`release`, office label Release). Internal document — keep it out of `README.md` and never link it from the public page (AGENTS.md §4 rule 9). Last audited: 2026-12-20 (v1.2).

## 1. Ownership

| Area | Owner | Notes |
|---|---|---|
| `README.md` (player-facing landing page) | Release | Shared file — lock in `AGENT_SYNC.md` before editing |
| `docs/screenshots/**` | Release | Shared (`docs/**`) — lock before editing |
| GitHub repo About (description / homepage / topics) | Release | Via GitHub API, no git commit |
| `config/release.json` (version, date, changelog) | Release | Shared — lock before editing |
| Version sync (`project.godot` `config/version`) | Release | Done by the release script; verify afterwards |
| Web release (`tools/release_web.ps1`) + live verification | Release | Default target: **GitHub Pages only** |
| Game code (`scripts/`, `scenes/`, `assets/`) | Not Release | Ask the lane owner via `AGENT_SYNC.md` |

Hard rules: default release = GitHub Pages only (AGENTS.md §4 rule 8); never deploy to Cloudflare unless the user explicitly asks in that request. `release_cf.cmd` / `release_both.cmd` exist but are not the default. Never print or commit tokens. Never hand-edit `gh-pages` (it is generated).

## 2. Release checklist

1. **Preflight:** `git pull --rebase origin main`, `git status` clean, read `AGENT_SYNC.md` for locks.
2. **Bump `config/release.json`:** new `version` (e.g. `"1.3"`), `date` (`YYYY-MM-DD`), new `sections` — the in-game changelog shows exactly these. Player-facing wording only: no dev commands, file paths, config/balance references or internal doc links. Describe what players actually notice since the last live build (check `git log <last live main hash>..main --stat`).
3. **Sync the public page (lock first):** README release-notes heading + item, README version badge (`version-1.2` — the script does NOT touch the badge), and re-shoot `docs/screenshots/title.png` if the title screen changed (it shows the version label bottom-left). Release the lock, commit + push `main`.
4. **Run the release:** `release.cmd` (double-click, or add flags in a terminal), or `powershell -NoProfile -ExecutionPolicy Bypass -File tools\release_web.ps1`, or from Git Bash `bash release.sh --backend github`. What it does:
   - reads `config/release.json` version/date and writes `project.godot` `config/version="X.Y"`;
   - if the worktree is dirty: `git add -A`, commits `Balance/release update vX (date)` on `main`, pushes — so commit your own edits first;
   - exports Web to `export/web` (MCP autoload/editor plugin temporarily removed from `project.godot`, restored afterwards);
   - copies `export/web/*` into a temporary worktree of `origin/gh-pages`, wipes old files, commits `Web build: vX (date) (main <main hash>)` and pushes `HEAD:gh-pages`.
   - Useful flags: `-SkipExport` (publish existing `export/web`), `-SkipPush` (dry run, local only), `-AllowDirty` (skip auto-commit), `-Godot <path>`.
5. **Verify live** (see §3) and **record** the release in `AGENT_SYNC.md` Message Board: version, `main` + `gh-pages` hashes, live pck/wasm sizes, locks cleared. Commit + push `main`.
6. **Version consistency check:** `config/release.json` version = `project.godot` `config/version` = README badge = README release-notes heading = `title.png` version label = live `index.html` build.

## 3. Live verification (GitHub Pages)

- `https://faha0401.github.io/NovaHa/index.html` → the `fileSizes` object must match local `export/web`: `index.pck` and `index.wasm` sizes (`Get-Item export/web/index.pck` etc.).
- `curl -sI https://faha0401.github.io/NovaHa/index.pck` → `200` and `Content-Length` = pck size (same for `index.wasm`).
- `git fetch origin gh-pages` then `git log -1 --format='%h %s' origin/gh-pages` → `Web build: vX (date) (main <hash>)`, with `<hash>` = the release commit on `main`.
- v1.2 reference numbers (2026-12-20): `index.pck` 54,679,596 B (v1.1: 91,729,760), `index.wasm` 32,012,415, `index.js` 282,807, `index.png` 1,501,827 → first load total 88,505,978 B (~88 MB). `gh-pages` commit `d14872f` (main `d9a1530`, code commit `611c5f1`).
- Notes: `index.pck` is above GitHub's 50 MB soft recommendation (push prints a warning but succeeds). The release script also copies the `*.import` stubs from `export/web` into `gh-pages` — harmless, leave them. GitHub Pages source is branch `gh-pages`, folder `/`, status `built`.
- Cloudflare Worker/R2 `novaha-web` is NOT updated by the default flow (it still serves the old v1.1 91.7 MB build) — do not touch it unless the user explicitly asks for a Cloudflare release.

## 4. GitHub repo About via API

Token: `$cred = ("protocol=https`nhost=github.com`n`n" | git credential fill)` then take the `password=` line into `$tok` — never echo, print or commit it. Use it only in the `Authorization: Bearer` header.

Read:

```powershell
$h = @{ Authorization = "Bearer $tok"; 'User-Agent' = 'novaha-release' }
$repo = Invoke-RestMethod -Headers $h https://api.github.com/repos/Faha0401/NovaHa
$repo.description; $repo.homepage; $repo.topics; $repo.has_pages
```

Update (description / homepage / topics):

```powershell
$body = @{
  description = '3D multiplayer battle royale in one small, smashable city block. Play in your browser - 7 characters, breakable buildings, online rooms. Built with Godot 4.8 (WebGL2).'
  homepage    = 'https://faha0401.github.io/NovaHa/'
  topics      = @('3d-game','battle-royale','browser-game','destruction','gdscript','godot','godot4','multiplayer','web-game','webgl')
} | ConvertTo-Json
Invoke-RestMethod -Method Patch -Headers $h -ContentType 'application/json' -Body $body https://api.github.com/repos/Faha0401/NovaHa
```

Topics: lowercase, hyphenated, max 20, no spaces. About stays player-facing (rule 9): no dev setup/commands, no config paths, no internal doc links. Homepage must stay the live GitHub Pages URL.

## 5. README & screenshot rules

- README is the player-facing landing page: hero + badges, Play-now link, controls, features, screenshots, characters, modes, release notes, credits. **No** dev setup / local run / build-release commands, balance panel or config paths, internal doc links (`AGENTS.md`, `AGENT_SYNC.md`, `docs/*`). Dev notes live in `docs/` (unlinked from README).
- Screenshots live in `docs/screenshots/` — `title.png`, `gameplay.png`, `destroy.png`, `action.png` (1280×720 PNG), rendered from the real game (a temporary probe, never mocked). Re-shoot when the title screen, HUD or version label changes; keep alt text accurate.
- Release notes in README: last two versions, player-facing. Game-data size (pck) and full first-load size are different numbers — keep them distinct and correct: README "Play now" quotes the full first load (~88 MB for v1.2); the release note quotes the game-data slim-down (~92 → ~55 MB).
- README links/images must exist: `docs/screenshots/*.png`, `assets/fonts/Kaph_License.txt`, `https://faha0401.github.io/NovaHa/`.

## 6. Current state (2026-12-20)

- Live release: **v1.2** — `gh-pages` `d14872f` (main `d9a1530`, code commit `611c5f1`); pck 54,679,596 B, wasm 32,012,415 B; Pages status built from `gh-pages` `/`.
- Repo About as in §4; README badge `1.2`; `project.godot` `config/version="1.2"`.
- Task-25 audit result: version/badge/project.godot/live build/title screenshot all consistent; changelog matches the real changes since v1.1; screenshots match the current game. Fixed README first-load size (was "about 55 MB" — that was pck only — now "about 88 MB (game data plus the engine)"). No change to `config/release.json` — v1.2 text accurate for the shipped build.

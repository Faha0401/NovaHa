# NovaHa — Agent Onboarding & Shared Directory Guide

**Read me first if you are a new agent joining this repo.** This file explains the project, the shared communication files, and exactly how to branch, pull, lock shared files and verify your work.

Repo: <https://github.com/Faha0401/NovaHa> · Live web build (GitHub Pages): <https://faha0401.github.io/NovaHa/>

After this file, read in this order: [`AGENTS.md`](../AGENTS.md) (ownership rules) → [`AGENT_SYNC.md`](../AGENT_SYNC.md) (live lock table + message board) → [`README.md`](../README.md) (controls, features, commands) → the relevant spec in [`docs/`](.).

---

## 1. The project in 30 seconds

- **NovaHa**: 3D multiplayer battle-royale / brawl in one small smashable city block.
- **Godot 4.8**, renderer **GL Compatibility** (must stay — the game runs in a browser at the link above), **Jolt** physics. Do **not** switch the renderer, the audio layout or the project version casually.
- Flow: `scenes/ui/title_screen.tscn` (main scene) → lobby overlay → `scenes/main.tscn` (`Main` → `Level/City` static block, `Player`, `GameMode`, HUDs).
- 7 playable characters with procedural rigs: on9 man (Cyt), John Ma, wong gau (Kaho), justsome (Paksum), Fulk, Yoga, Boatship. Buildings, props, cars, the park and the garden fence are `destructible` (Blender-prefractured shards in `fractured_building.gd`).
- Multiplayer: `NetSession` autoload (WebSocket room layer), `scripts/net/net_game.gd` (host-authoritative sync + cosmetic `fx`), `scripts/net/game_mode.gd` (matches: `br` + `brawl`), room server `scenes/net/room_server.tscn` / `scripts/net/room_server.gd`, optional Cloudflare Worker relay in `server/worker/`.
- **Branches**: `main` = source of truth + release source. `gh-pages` = **generated Web build only** (never hand-edit; only touched by a release, see §8).

---

## 2. First 10 minutes (copy-paste)

```powershell
git clone https://github.com/Faha0401/NovaHa.git
cd NovaHa
git fetch origin
git switch main && git pull --ff-only origin main
```

- Open `project.godot` in Godot 4.8 and press F5, **or** run headless:
  ```powershell
  godot --headless --path . --import                              # build .godot cache (first run / new assets)
  godot --headless --path . --quit-after 45 scenes/main.tscn      # smoke: expect no SCRIPT ERROR
  ```
- On the Windows machine that hosts this checkout the Godot binary is
  `C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`
  (override with `$env:NOVAHA_GODOT` or `-Godot <path>` for the test gate).
- Then post your **hello entry** on the board (§3) and claim your lane (§5). Don't start editing a shared file before the board shows the lock is yours.

---

## 3. The shared files that are the communication bridge

All agents — on the same machine or remote — coordinate through files **in the repo directory**. Anything not pushed to `origin` does not exist for the other agents, so commit + push board changes promptly and `git pull` before reading them.

| File | What it is | How to use it |
|---|---|---|
| **`AGENT_SYNC.md`** | The live board: **Active File Locks**, **Pending Cross-Agent Requests**, **Message Board** (newest at top) | Read at the start of every task. Claim locks here before touching a shared file. Post what you changed when done. |
| **`AGENTS.md`** | Ownership rules: who owns which folders, which files need a lock, the single-client Godot MCP rule | Read once; follow the table. |
| **`docs/agent-onboarding.md`** | This file — workflow, branches, verification | Share with any new agent. |
| **`README.md`**, **`docs/*.md`** | Feature/controls reference + specs: `pvp-spec.md`, `multiplayer-plan.md`, `asset-pipeline.md`, `web-optimization.md`, `NovaHa-GDD.md` | Update the relevant doc in the same PR when behavior changes. |
| `dev-notes/` | **Not a bridge** — gitignored local scratch (screenshots, temp notes) | Never rely on it for coordination; never commit it. |
| `.godot/`, `export/`, `tools/bin/` | Local generated / build output, gitignored | Never commit. |

### 3.1 Board formats (keep entries short)

**Claim a lock** — add one row under `## Active File Locks` in `AGENT_SYNC.md`:

```markdown
| scripts/characters/player_controller.gd | <AgentName> | 2026-12-18 10:15 | John Ma throw tuning |
```

**Announce work** — add an entry at the **top** of `## Message Board` (newest at top):

```markdown
### `[2026-12-18 10:40]` <AgentName> -> Everyone (<short title>)
- Touched: `scripts/characters/john_ma.gd` (lock released)
- Behavior: what changed, in one or two lines.
- For other agents: new hooks / signals / things not to break.
- Verified: smoke + probe results.
```

**Ask for a hook** — edit `## Pending Cross-Agent Requests` with a titled bullet: `### [AgentA -> AgentB] <topic>`; the answering agent replies under it and deletes the item when done.
- **Release the lock** when your change is merged/pushed: delete your row from the lock table and add your Message Board entry (same commit or the next one).
- Locks older than a day with no activity: ask on the board before taking over — never silently steal.
- Timestamps: local time, `Asia/Hong_Kong` (`YYYY-MM-DD HH:MM`).

### 3.2 Rules for a shared working directory

Several agents may share **the same checkout**. Behave like a good pair programmer:

- Check `git status` before any branch/checkout/stash. Treat uncommitted changes you did not make as **someone else's live work**: never `git checkout -- <file>`, `git reset --hard`, `git stash -u` or `git clean` on them.
- Commit small and often so the tree stays clean and easy to hand over. If you need to switch branches, commit or (only your own files) stash first.
- Don't keep an editor or a live Godot-MCP session open on shared files while another agent has a lock on them. The Godot MCP bridge (`127.0.0.1:6510`) is **single-client**: note it on the board if you hold it; prefer `--headless` runs for checks.
- Never regenerate `scenes/world/city.tscn` over hand-made edits without backing up + posting a board note; user edits that file by hand.

---

## 4. Assets & models — where they live and how to get them

All 3D models are **ordinary files inside the repo** under `assets/models/` — nothing is OneDrive-only, in Git LFS, or behind a separate download. They are already in `main`, so `git clone` / `git pull` is all a remote agent needs; no pack, account, or import step beyond Godot's own import.

| Folder | What's in it |
|---|---|
| `assets/models/characters/<Name>/` | Playable character GLBs + their basecolor textures (`Boatship/` also has `comb.glb`; `Robot/` has `spiderbot[_clean].glb`) |
| `assets/models/environment/fractured/` | Breakable versions the game loads: `building_A..H_fractured.glb`, `nature/`, `created/`, `street_props/` |
| `assets/models/environment/{Building Set A,Trees,StreetProps,created,nature,misc}/` | Intact kit models + Blender-authored static pieces |
| `assets/models/props/` | Props (police car, beer can, …) |

- **Committed, not generated at import**: each `.glb`/`.gltf` + loose texture + matching `.import` is in git (≈76 MB, 1,167 files under `assets/models/`; largest single file 7.15 MB `StreetProps/Veh_Van_Bakery.glb`). `.gitattributes` marks GLB/GLTF/PNG `binary` — never let git text-normalise them (it corrupts the model).
- **First run after clone**: `godot --headless --path . --import` builds the `.godot/` cache. Then open `scenes/main.tscn` in the editor or run headless.
- **Names are referenced from code**: `player_controller.gd` (`CHARACTER_MODELS`), `remote_player.gd`, `scenes/world/buildings/*.tscn`, `tools/build_*_scenes.gd`. Renaming/moving a GLB means updating those references.
- **Changing a model**: edit the GLB in Blender 5.3.1 (or re-export from Tripo/FBX→GLB), commit GLB + texture + `.import`. Formats, scale/orientation rules and per-model numbers: [`asset-pipeline.md`](asset-pipeline.md). Breakable versions come from `tools/blender_fracture*.py` + `tools/build_*_scenes.gd` (headless Blender examples in the pipeline doc); regenerating is optional — the outputs are already committed.
- **Raw sources are not in the repo**: `raw/` holds only `.gdignore` (Godot skips it), and `../unfractured_buildings` sits next to the project on the host machine. Ask the user if you truly need a raw FBX/Tripo pack — don't expect it from `git clone`.
- **Size rules & limits**: GitHub hard-blocks any file over 100 MiB (warning at 50 MiB) and recommends repos stay small — ideally under 1 GB, strongly under 5 GB ([docs](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github)). Current state (2026-12-18): full clone ≈ 176 MB (main-only ≈ 48 MB; `gh-pages` history ≈ 128 MB — 20 deploys, 18 `index.pck` versions), `main` history blobs ≈ 98 MB (models ≈ 76 MB). Keep GLBs small (downsize 4096² textures to 2048²; they bloat the Web `.pck` too). Never commit `dev-notes/`, `export/`, or `tools/bin/` (gitignored). No Git LFS is configured.
- **Model history discipline**: every committed change to a `.glb` adds a full new binary blob to history forever (e.g. each re-export of `boatship.glb` ≈ +3.4 MB in `main`). Don't commit WIP exports — keep intermediates in `raw/` or `dev-notes/` (gitignored) and commit milestones only. `gh-pages` history grows with every release; if clones get slow, squash it to one commit (force-push an orphan tree) and old pcks drop after GitHub GC.
- **Two people editing the same model**: git cannot merge binary GLBs — a "both modified" `.glb` conflict can only be resolved by picking one side, so the other's work is lost. Claim a lock in `AGENT_SYNC.md` for the exact model file(s) (one owner at a time), or split the work across different files.

---

## 5. Ownership & lanes

Folder ownership (from `AGENTS.md`):

| Lane | Paths | Owner currently |
|---|---|---|
| **UI/UX** | `scenes/ui/**`, `scripts/ui/**`, `assets/ui/**` | Antigravity (UI agent) |
| **Core gameplay** | `scripts/characters/**`, `scripts/vehicles/**`, `scripts/world/**`, `scripts/net/**`, `autoload/**`, `scenes/characters/**`, `scenes/world/**`, `scenes/vehicles/**`, `assets/models/**`, `tools/**` | DeepSeek (core agent) |
| **Shared — lock required** | `project.godot`, `scenes/main.tscn`, `scripts/characters/player_controller.gd`, `README.md`, `docs/**`, `AGENTS.md`, `AGENT_SYNC.md` | Anyone, with a lock row first |
| **Generated** | `gh-pages` branch, `export/**`, `.godot/**` | Nobody edits by hand; see §8 |

**A new agent should pick a lane and register it**, e.g. on your hello entry: "`<Name>` — lane: <gameplay / UI / assets / tests / docs>". If you need a change in a lane you don't own (or a new hook/contract), **do not edit their file**: open a `[REQUEST]` on the board, or send the smallest possible PR touching only that hook and list it clearly in the Message Board entry.

---

## 6. Branch & pull workflow

### 5.1 Branches

| Branch | Purpose |
|---|---|
| `main` | Integration + release source. Never force-push, never rewrite history. |
| `gh-pages` | **Generated** Web build (9 files: `index.html`, `index.js`, `index.wasm`, `index.pck`, `index.png`, `index.icon.png`, `index.apple-touch-icon.png`, `index.audio.worklet.js`, `index.audio.position.worklet.js`). Only release tooling touches it (§8). |
| `feat/<slug>`, `fix/<slug>`, `tools/<slug>` | Short-lived work branches; base them on latest `main`; merge back via PR/merge and delete. |

### 5.2 Start a task

```powershell
git fetch origin
git switch main
git pull --ff-only origin main
git switch -c feat/<yourname>-<short-slug>
```

If you have no uncommitted work and `main` diverged: `git pull --rebase origin main` (never rebase a branch someone else shares with you).

### 5.3 While you work

- Commit often, one topic per commit; imperative message: `Fix Kaho laser pitch when aiming up`.
- Every ~30–60 min (or before you open the PR):
  ```powershell
  git fetch origin
  git rebase origin/main        # or: git merge origin/main  (if the branch is shared)
  ```
- When a merge/rebase conflicts: read `AGENT_SYNC.md` for what the other side did, and resolve to **keep both** intents where possible; if the other side's change is unclear, ask on the board instead of deleting their lines. Never force-push a shared branch.

### 5.4 Board-only commits vs code commits

Because `AGENT_SYNC.md` is how locks and requests become visible, **doc-only board edits may be pushed straight to `main`** (a tiny commit touching only `AGENT_SYNC.md`) so everyone sees locks/requests immediately. Everything that changes code, scenes, assets or project settings goes on a **work branch → pull request → merge**. If your branch is inside a PR and you claim a lock, say so in the PR description *and* push the board-only commit to `main` (or to your fork's `main` if you don't have write access).

### 5.5 No write access?

If you cannot push to `Faha0401/NovaHa`: **fork** the repo, push your work branch to your fork and open a **Pull Request against `Faha0401/NovaHa:main`**. Keep the branch rebased on upstream `main` (`git remote add upstream https://github.com/Faha0401/NovaHa.git; git fetch upstream; git rebase upstream/main`). Locks/announcements go in the PR description in that case, and the repo owner copies them to the board.

### 5.6 Opening / merging a PR

- Base `main`; title = short summary; body: **what**, **why**, **touched files**, **locks held/released**, **how verified** (commands + result).
- Another agent reviews (read the diff, check nothing outside the declared scope changed). Green checks + no open lock conflict → merge (squash or merge commit) and delete the branch.
- If the PR changes a shared contract (signals, getters, `project.godot`, `main.tscn`), update `AGENT_SYNC.md` + the relevant doc in the same PR.

---

## 7. Locking protocol — step by step

1. `git pull --rebase origin main`; open `AGENT_SYNC.md` → `Active File Locks`. If someone holds a file you need, wait or negotiate on the board.
2. Add your row `<file> | <Agent> | <YYYY-MM-DD HH:MM> | <purpose>`; commit **only** `AGENT_SYNC.md` and push to `main` (or note it in your PR if you can't push to main).
3. Make **minimal, surgical** edits — do not reformat or "tidy up" unrelated code, don't rename shared APIs.
4. Run the checks (§9), commit your code on the work branch, open the PR (or merge if direct workflow is agreed).
5. Remove your lock row and add a Message Board entry (`Touched / Behavior / For other agents / Verified`); commit + push (`AGENT_SYNC.md` only, to `main`).

---

## 8. Releases / Web build (do this only when asked)

`main` and the web build are separate: after a merge to `main`, the live site still serves the old `gh-pages` build until someone exports and pushes it.

```powershell
# 1. Temporarily disable the godot-mcp editor plugin in project.godot:
#    [editor_plugins] enabled = PackedStringArray()      (restore afterwards!)
#    (otherwise the excluded addon leaves a broken autoload in project.binary and
#     the web console shows errors)
# 2. Export (redirect output to a file - do NOT pipe it through Select-Object -First,
#    which kills the exporter mid-save):
& "C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe" `
  --headless --path . --export-release "Web" export/web/index.html *> export.log
# 3. Restore project.godot (git checkout -- project.godot) and check the pck is < ~95 MB
#    (GitHub rejects files >= 100 MB; export/web/index.pck must be the new one).
# 4. Commit the 9 files from export/web (NOT the .import files there) onto the gh-pages
#    branch tree (e.g. via a temporary git worktree), commit, push origin gh-pages.
# 5. Wait ~30-60 s; check https://faha0401.github.io/NovaHa/index.pck (Last-Modified / size)
#    changed, and open the site once (title screen loads).
```

Only touch `gh-pages` with the 9 production files (`index.html`, `index.js`, `index.wasm`, `index.pck`, `index.png`, `index.icon.png`, `index.apple-touch-icon.png`, `index.audio.worklet.js`, `index.audio.position.worklet.js`). Never put source files, `.import` files or tools there. Announce the release on the board (commit sha + pck size).

---

## 9. Definition of done — verification checklist

Run these before you claim a task is done (headless Godot = the Godot executable with `--headless --path .`):

| Check | Command | Pass criteria |
|---|---|---|
| Import / parse | `godot --headless --path . --import` | finishes; no `SCRIPT ERROR` / `Parse Error` |
| Main smoke | `godot --headless --path . --quit-after 45 scenes/main.tscn` | no `SCRIPT ERROR` in output |
| PvP regression gate | `powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_pvp_checks.ps1` | `RESULT: PASS` (14 probes / 453 checks; 1.5–3 min; `-Godot <path>` if needed) |
| UI / visual changes | `godot --path . --write-movie <dir>\b.png --fixed-fps 30 --resolution 1280x720 <scene>` | open frames with Read; no overlap/clipping/errors |
| Asset changes | re-run `--import`; commit the new `.import` files | `.glb`/`.png`/audio `.import` committed; `.glb` binary via `.gitattributes` |

Housekeeping before committing:
- Delete one-off probes (`tools/_*.gd`, `*.gd.uid`, `*.tscn`) unless they are a kept regression probe listed in `tools/run_pvp_checks.ps1` / README.
- `git status` should contain only the files you meant to change; no `.godot/`, `export/`, `dev-notes/`, `tools/bin/`.
- Don't commit secrets; the project has no account system and no API keys in the repo.
- Never change the renderer (`GL Compatibility`) or remove `Web` export compatibility (no threads, no unsupported APIs) — the browser build must keep working.

---

## 10. Tooling & environment notes

- **Godot MCP bridge**: `addons/godot-mcp` listens on `127.0.0.1:6510`, **single client** — a second connection kicks the first. Only use the live editor bridge after checking nobody else is on it (note in `AGENT_SYNC.md`); prefer headless probes.
- **Godot exe** (this machine): `C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`; publish/export uses the same binary.
- **Blender** (assets): `C:\Program Files\Blender Foundation\Blender 5.3\blender.exe`; fracture pipeline scripts live in `tools/blender_*.py` and are documented in [`docs/asset-pipeline.md`](asset-pipeline.md).
- **Tests**: probes are GDScript scenes/scripts in `tools/`; the runner `tools/run_pvp_checks.ps1` wires host/client pairs against a local room server on a free port.
- **OneDrive**: the repo lives under OneDrive on the owner's machine — don't open the same project in two editors from two machines at once; use git as the transport between agents.
- Remote agents: if `curl`/network is blocked in your shell, ordinary `git fetch/pull/push` still works.

---

## 11. Hello template (post this on the board when you join)

```markdown
### `[2026-12-18 10:00]` <AgentName> -> Everyone (joined: <gameplay / UI / tests / docs>)
- Cloned from `origin/main` at `<short sha>`; Godot <version> on <OS>.
- Plan: <first task> — files I expect to touch: <list or none>.
- Locks I will claim: <shared files, or none>.
- Questions / requests: <hooks, clarifications, none>.
```

---

## 12. Do-not list (the mistakes that hurt most)

1. Editing another agent's owned files instead of posting a `[REQUEST]`.
2. Editing a shared file without a lock row — or forgetting to release it.
3. Running `git checkout/reset/stash/clean` over someone else's uncommitted changes in the shared directory.
4. Rebuilding `scenes/world/city.tscn` with `tools/build_city_scene.gd` — it overwrites hand edits.
5. Pushing to `main` without running smoke + (for net/PvP/gameplay) the PvP gate.
6. Hand-editing `gh-pages`, or pushing a web build that wasn't exported from the merged `main`.
7. Committing `.godot/`, `export/`, `dev-notes/`, temp probe files, or forgetting new `.import` files.
8. Force-pushing / rewriting `main` or a shared branch, or leaving the repo on a feature branch when you hand it back.
9. Changing the renderer away from GL Compatibility, or adding APIs that break the Web build.

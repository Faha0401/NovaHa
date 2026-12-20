# NovaHa Multi-Agent Collaboration Rules

Agents work in this repo concurrently:
- **DeepSeek** — core gameplay, physics, character rigs/abilities, world/destruction, networking (`NetSession`, `NetGame`, `GameMode`), and heavy 3D tooling.
- **Antigravity (Gemini)** — lightweight UI/UX (`scenes/ui/`, `scripts/ui/`, `assets/ui/`): HUDs, menus, lobby/character select UI, scoreboard/kill-feed, pause/settings, controls overlay, loading screen, and UI polish.
- **Any additional agent (e.g. a friend's agent)** — read [`docs/agent-onboarding.md`](docs/agent-onboarding.md) first: branch/pull workflow, shared communication files, lock format, verification and release steps. Register your name + lane in `AGENT_SYNC.md` when you join; then follow the same ownership / lock rules below.

## 1. Folder Ownership (Avoid Merge/Edit Conflicts)

| Owner | Paths | Notes |
|---|---|---|
| **Antigravity (UI)** | `scenes/ui/**`, `scripts/ui/**`, `assets/ui/**` | Primary edit zone. Keep UI decoupled via signals/getters or an autoload UI bus. |
| **DeepSeek (Core)** | `scripts/characters/**`, `scripts/vehicles/**`, `scripts/world/**`, `scenes/characters/**`, `scenes/world/**`, `scenes/vehicles/**`, `autoload/**`, `tools/**`, `assets/models/**` | Primary edit zone. Expose clean methods/signals for UI instead of coupling UI logic deep inside gameplay scripts. |
| **Shared (Lock Required)** | `project.godot`, `scenes/main.tscn`, `scripts/characters/player_controller.gd`, `README.md`, `docs/**`, `AGENTS.md` | **Must claim in `AGENT_SYNC.md` before editing**, make minimal surgical edits, and release immediately after. |
| **Board (everyone edits)** | `AGENT_SYNC.md` | The shared message board / lock table itself — update it by design (small doc-only commits; see onboarding §3/§5). |

## 2. Sync & Communication Protocol (`AGENT_SYNC.md`)

Full workflow (branches, pulling, PRs, board formats, verification, releases): [`docs/agent-onboarding.md`](docs/agent-onboarding.md).

1. **Before starting a task**: read `AGENT_SYNC.md` (after `git pull`) to check active locks, recent changes, and any pending requests from the other agent.
2. **Claiming shared files**: add a row under `## Active File Locks` in `AGENT_SYNC.md` before editing any shared file (`project.godot`, `scenes/main.tscn`, `player_controller.gd`, etc.). Remove/clear the lock once saved and verified.
3. **Requesting cross-boundary hooks**: do not directly rewrite the other agent's domain files. Instead, post a `[REQUEST]` in `AGENT_SYNC.md` (e.g., asking DeepSeek to emit a signal or add a getter for HP/kills/lobby state, or asking Antigravity to build a UI screen for a new system).
4. **After finishing work**: append a short entry under `## Message Board` in `AGENT_SYNC.md` listing files touched, behavior added, and anything the other agent needs to know.
5. **Push board changes**: locks/requests/entries only reach remote agents through git — commit + push `AGENT_SYNC.md` (board-only commits may go straight to `main`), and `git pull` before reading it. Remote contributors without write access: fork + PR (see onboarding §5).

## 3. Godot MCP Bridge Rule (`127.0.0.1:6510`)

- `addons/godot-mcp/mcp_bridge.gd` is **single-client**: a new TCP connection kicks off the currently connected MCP client.
- If DeepSeek is actively debugging via Godot MCP on port `6510`, Antigravity should prefer headless Godot verification or wait/coordinate in `AGENT_SYNC.md` before invoking live `godot-mcp` tools (or use a second editor instance with a different `bridge_port`).

## 4. Lead Working Ethic (Manager Protocol)

The root agent is the **manager** of all subagents. This is mandatory, not advisory:

1. **Hire, then manage.** Spawn subagents for independent tasks (task board entry + explicit file scope), but never "hire and forget".
2. **Review every hand-back yourself.** When a subagent reports its work as done, the Lead must read its diff, run the relevant headless probes / smoke tests, and check the claimed behaviour before treating the task as complete. Do not take a "finished" claim at face value.
3. **Merge and verify.** If the work is right, integrate it (commit/push/docs); if it is wrong or partial, rework or reassign it. The task stays open until the Lead has verified the merged result.
4. **No firing on impulse.** Hired subagents keep their context and are never deleted/released unless the user explicitly says so (for example, to free context). Reuse existing agents for follow-up work instead of re-hiring blindly.
5. **Report the merge.** After integrating subagent work, record what was verified and landed in AGENT_SYNC.md (Message Board) so the other agents see the current truth.
6. **Reuse before hire (hard rule).** Only create a new subagent when **no existing agent can do the task**. Check the standing roster below first and send the work to the role owner with `send_message` (a woken agent keeps its context). Never open a second agent for the same role (two UI agents, two audio agents…); a new hire is a last resort and must be stated in the report.
7. **Standing roster (one desk per role, office label = role).** `ui-settings` → **UI** (HUD, menus, settings, loading screen), `audio-fx` → **Audio**, `room-flow` → **GameFlow** (rooms, lobby, match flow, PvP numbers, training ground), `cyt-wall` → **3D** (character rigs, abilities, collision, 3D assets/tools), `release` → **Release** (GitHub project page/README, `config/release.json` version + changelog, repo About metadata, Web release and live verification). Fired on 2026-12-19 and never reused: `test-gate`, `bounds`, `audio-audit`, `hit-b`, `lifecycle-d`, `perf-e`, `skills`, `match`, `netplay`, `training`, `loading`, `hud-mode`.
8. **Default Web release target = GitHub Pages.** When the user says "push the version / ship / release the Web build" without naming a host, publish to GitHub Pages only (`tools/release_web.ps1 -Backend github`, or `bash release.sh --backend github`). Never push to Cloudflare Workers/R2 (or both) unless the user explicitly asks for Cloudflare in that request. The same rule applies when delegating release work to a subagent.
9. **Public page stays player-facing.** `README.md`, the GitHub repo About and the in-game changelog talk to players only: no dev setup, build/release commands, balance/config paths or internal doc links. Developer notes stay in `docs/` (unlinked from README). The owner keeps the dev material to themselves.

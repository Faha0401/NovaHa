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

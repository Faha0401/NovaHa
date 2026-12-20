<div align="center">

<img src="docs/screenshots/title.png" alt="NovaHa title screen" width="860">

# NovaHa

**A 3D multiplayer battle royale in one small, smashable city block — right in your browser.**

[![Play in browser](https://img.shields.io/badge/%E2%96%B6%20PLAY%20IN%20BROWSER-faha0401.github.io%2FNovaHa-2ea44f?style=for-the-badge)](https://faha0401.github.io/NovaHa/)
[![Version](https://img.shields.io/badge/version-1.2-1f6feb?style=flat-square)](#release-notes)
[![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![Made with GDScript](https://img.shields.io/badge/made%20with-GDScript-355570?style=flat-square)]()
[![Platforms](https://img.shields.io/badge/platforms-Web%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-8a8a8a?style=flat-square)]()

*Seven playable characters · eight breakable buildings · every car, crate and streetlight can be smashed*

</div>

---

## Play now

**[▶ faha0401.github.io/NovaHa](https://faha0401.github.io/NovaHa/)** — free, runs in the browser, nothing to install.

Desktop browser with mouse + keyboard recommended (Chrome / Edge). On first load the game downloads about **55 MB** and builds the city — give it a moment. Press **F11** for fullscreen so the browser's `Esc` does not release the mouse pointer.

| | |
|---|---|
| **Move / Sprint / Jump** | `WASD` · `Shift` · `Space` |
| **Look** | Mouse |
| **Attack** | Left click (aimed at the cursor for thrown / targeted attacks) |
| **Special / Ultimate** | `Q` · `R` |
| **Switch character** | `1` – `7` (Training only) |
| **First-person view** | `V` |
| **Scoreboard / Pause** | `Tab` · `Esc` |

**TRAINING** is a solo playground — every character is available with `1`–`7`. **CREATE ROOM / JOIN ROOM** starts an online match: **Battle Royale** (shrinking zone, last one standing) or **Brawl** (first to 15 eliminations). Every match starts at 100 HP; health packs restore +30 HP.

---

## Features

- 💥 **A city block you can actually level.** Buildings A–H are pre-fractured in Blender into cell-fractured shards with solid concrete cut faces and interior floor slabs. Hit a wall and the pieces break loose as debris and the slabs above come tumbling down. Cars, crates, benches, fences, trees, lamps and traffic lights break too — everything with real trimesh colliders, so you walk *through* the holes you make.
- 🎭 **Seven playable characters, each with a special and an ultimate.** From a face-covered domain expansion and a cross shield to spider-bots, a giant comb spin, cola puddles and a Hulk that jumps 13 m into the air.
- 🌐 **Online multiplayer.** Create a room, pick your character, ready up, and the host starts the match. A lightweight WebSocket room relay handles lobbies and host-authoritative netcode; on desktop a local room server starts by itself for LAN play.
- 🕹️ **Built to feel good.** Custom in-game cursor, rebindable keys, mouse sensitivity, volume sliders, fullscreen, third- and first-person cameras, scoreboard, kill feed, hit markers, red damage vignette, automatic pause if the browser steals the pointer, 3 illustrated loading backgrounds with tips, and patch notes built into the title screen.
- 🛠️ **Numbers without touching code.** Every tunable lives in [`config/balance.json`](config/balance.json) (damage, cooldowns, movement, radii, speed, …). Desktop debug builds get an **F9** balance panel that applies edits live and saves straight back to `res://config/balance.json`.
- 🌍 **Runs where you are.** Godot 4.8 with the GL Compatibility (WebGL2) renderer; the same project runs as a native desktop game and a Web export.

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/gameplay.png" alt="Third-person view of the city block" width="88%">
</p>
<p align="center">
  <img src="docs/screenshots/destroy.png" alt="A building breaking apart" width="43.5%">
  <img src="docs/screenshots/action.png" alt="The police car special ramming a building" width="43.5%">
</p>

---

## Characters

| # | Character | Special — `Q` | Ultimate — `R` |
|---|---|---|---|
| 1 | **on9 man** | Calls a police car that drives along the aimed direction | 8 s face-domain dome — a walled arena with a face-covered interior |
| 2 | **John Ma** | Orbiting cross shield that blocks hits and cuts through props | 10 s book / cross / halo pose, flight and free aimed throws |
| 3 | **wong gau** | Sends the newest spider-bot dashing at the cursor to explode | Builds a squad of spider-bots (max 3); left click commands them to fire lasers |
| 4 | **justsome** | Fast ear-dash in the input direction | 10 s **ZONE** — snake-strafe dash with after-images |
| 5 | **Fulk** | Heavy ground slam | 5 s Hulk — turns green, huge jumps, cursor-targeted flying body slam |
| 6 | **Yoga** | Beer throw; drinks for 0.8 s then goes drunk for 5 s | 10 s drunk stagger — left click lobs giant puddles that smash buildings and stun |
| 7 | **Boatship** | Cola spill — brown puddles blind anyone who steps into them | 10 s giant-comb strut — left click spins the comb for a 360° slash |

Each character also has a normal attack tied to left click — the classics: wheel-slam, cross throw, envelope swing, spider-bot laser command, Hulk punch, beer-can hurl and comb throw.

---

## Modes & multiplayer

| Mode | What it is |
|---|---|
| **Training** | Offline solo practice in the same city block. Switch characters freely (`1`–`7`), no score, no pressure. Character select appears only here. |
| **Battle Royale** | Online last-man-standing. After a short grace period a shrinking ring closes in; the zone hurts outside it until one player remains (sudden death close). |
| **Brawl** | Online deathmatch — first to 15 eliminations or highest score at 5:00. Quick respawns with brief protection. |

- **Rooms:** the title screen **PLAY → CREATE ROOM / JOIN ROOM** flow handles the lobby (room code, owner can edit their name, character pick, ready, host-only mode picker). Matches end on a VICTORY / DEFEAT screen with the final standings. If the room owner leaves, everyone returns to the title. Leaving after a match no longer closes the room.
- **Online relay:** the browser connects to the deployed Cloudflare Worker room server at `wss://novaha-room-server.novaha.workers.dev`. Run your own copy from [`server/worker`](server/worker) with `npx wrangler deploy`.
- **Play with friends on one Wi-Fi:** run `powershell -ExecutionPolicy Bypass -File tools\host_multiplayer.ps1` — it starts the room server, serves the Web build and prints a LAN link. Over the internet, `tools\host_multiplayer_public.ps1` adds a Cloudflare Tunnel and prints one shareable link.
- **Desktop / local dev:** on desktop the room server starts embedded in-process the first time you connect to the default `ws://127.0.0.1:7777`, so two editor windows can play together with zero setup. Standalone: `godot --headless --path . res://scenes/net/room_server.tscn -- --port=7777`.

---

## Run it locally

1. Install **Godot 4.8** (standard build, *not* .NET).
2. Open `project.godot` and press **F5**.

The project uses the **GL Compatibility** renderer (WebGL2) and **Jolt Physics** on purpose — the game has to run in a browser, so don't switch renderers. The city is a normal editable scene: [`scenes/world/city.tscn`](scenes/world/city.tscn), instanced under `Main/Level/City` in [`scenes/main.tscn`](scenes/main.tscn).

```powershell
# Full test suite (net, sfx, perf, desync, PvP, lifecycle, world probes) — ~2-4 min
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run_pvp_checks.ps1
```

A complete developer reference — every rig, ability, asset pipeline, SFX hook, physics layer and debug recipe — lives in [`docs/dev-reference.md`](docs/dev-reference.md).

### Dev balance panel (desktop only)

Press **F9** in a desktop debug build (or run with `--dev-balance`). Values apply live; **SAVE TO res://** writes `config/balance.json`. The panel is stripped from Web builds and never shipped. The same numbers can be edited directly in [`config/balance.json`](config/balance.json).

---

## Build & release

```powershell
# Windows: edit config/release.json (version, date, changelog) + your changes, then:
.\release.cmd            # GitHub Pages only (default)
.\release_cf.cmd         # Cloudflare Worker + R2 only
.\release_both.cmd       # both
```

`tools\release_web.ps1` (bash twin: `bash release.sh`) auto-commits and pushes pending changes to `main`, syncs `project.godot`'s `config/version`, runs the Web export, publishes and prints the live URL. **The default target is GitHub Pages only** — Cloudflare is used only when explicitly requested.

The changelog shown under the title screen's **!** button is read at runtime from [`config/release.json`](config/release.json), so every version carries its own patch notes.

### Release notes

**v1.2 — 2026-12-20**
- Web build slimmed from ~92 MB to ~55 MB: the 26 fractured city models share one texture, character textures downscaled to 1024 px.
- Building collision shapes are cached and shared; the title backdrop skips collider construction.
- Faster first load on slow connections — gameplay unchanged.

**v1.1 — 2026-12-19**
- All gameplay numbers in one balance file, with a local F9 balance editor.
- Cyt's ultimate calls **two** police cars and Cyt moves faster inside the domain; Fulk's ultimate slam got a short cooldown.
- Soft red ground markers show the hit area of area attacks.
- Ring damage plays its hurt sound once per hit; title version and patch notes come from the release file.

---

## Project docs

| Document | What's in it |
|---|---|
| [Game design doc](docs/NovaHa-GDD.md) | The original design: world, characters, abilities, modes |
| [PvP specification](docs/pvp-spec.md) | Match rules, damage tables, zones, respawns, HUD |
| [Multiplayer plan](docs/multiplayer-plan.md) | Room layer, host-authoritative sync, protocol, test recipes |
| [Asset pipeline](docs/asset-pipeline.md) | Blender fracture pipelines, character rigs, 3D skill icons, capture studio |
| [Web optimization](docs/web-optimization.md) | Performance measurements, load-time findings, web export gotchas |
| [v1 launch audit](docs/v1-launch-audit.md) | The v1.0 launch audit — critical issues and follow-ups |
| [Developer reference](docs/dev-reference.md) | The deep-dive developer notes (rigs, SFX hooks, layers, folder map) |
| [Agent onboarding](docs/agent-onboarding.md) | How contributors/agents work here: board, locks, verification |

---

## Credits

- **Game, code, characters, sound and music:** Faha0401 — the audio assets were provided by the project owner; source file mapping is in [`assets/audio/CREDITS.md`](assets/audio/CREDITS.md).
- **UI font:** Kaph (see [`assets/fonts/Kaph_License.txt`](assets/fonts/Kaph_License.txt)).
- **Engine:** [Godot Engine 4.8](https://godotengine.org) (MIT). 3D tools: Blender.
- **Built with** GDScript, Blender cell fracture, Jolt Physics and Cloudflare Workers.

No open-source license has been chosen yet — © 2026 Faha0401. Everything in this repository is the author's work unless noted otherwise.

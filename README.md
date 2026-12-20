<div align="center">

<img src="docs/screenshots/gameplay.png" alt="NovaHa gameplay — third-person view down a smashable city street" width="860">

# NovaHa

**A 3D multiplayer battle royale in one small, smashable city block — right in your browser.**

[![Play in browser](https://img.shields.io/badge/%E2%96%B6%20PLAY%20IN%20BROWSER-GitHub%20Pages-2ea44f?style=for-the-badge)](https://faha0401.github.io/NovaHa/)
[![Play on Cloudflare](https://img.shields.io/badge/%E2%96%B6%20PLAY%20ON%20CLOUDFLARE-Workers-f38020?style=for-the-badge)](https://novaha-web.novaha.workers.dev/)
[![Version](https://img.shields.io/badge/version-1.2-1f6feb?style=flat-square)](#release-notes)
[![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![Made with GDScript](https://img.shields.io/badge/made%20with-GDScript-355570?style=flat-square)]()
[![Platforms](https://img.shields.io/badge/platforms-Web%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-8a8a8a?style=flat-square)]()

*Seven playable characters · buildings · every car, crate and streetlight can be smashed*

</div>

---

## Play now

Two mirrors, same current release:

**[▶ GitHub Pages — faha0401.github.io/NovaHa](https://faha0401.github.io/NovaHa/)**

**[▶ Cloudflare — novaha-web.novaha.workers.dev](https://novaha-web.novaha.workers.dev/)**

Free, runs in the browser, nothing to install.

Desktop browser with mouse + keyboard recommended (Chrome / Edge). On first load the game downloads about **88 MB** (game data plus the engine) and builds the city — give it a moment. Press **F11** for fullscreen so the browser's `Esc` does not release the mouse pointer.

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

- 💥 **A city block you can actually level.** Buildings A–H are pre-fractured into chunky shards with solid concrete cut faces and interior floor slabs. Hit a wall and the pieces break loose as debris while the slabs above come tumbling down. Cars, crates, benches, fences, trees, lamps and traffic lights break too — and you can walk *through* the holes you make.
- 🎭 **Seven playable characters, each with a special and an ultimate.** From a face-covered domain expansion and a cross shield to spider-bots, a giant comb spin, cola puddles and a Hulk that jumps 13 m into the air.
- 🌐 **Online multiplayer.** Create a room, pick your character, ready up, and the host starts the match. The same city block also runs natively on desktop with local-room play for two players on one network.
- 🕹️ **Built to feel good.** Custom in-game cursor, rebindable keys, mouse sensitivity, volume sliders, fullscreen, third- and first-person cameras, scoreboard, kill feed, hit markers, red damage vignette, automatic pause if the browser steals the pointer, 3 illustrated loading backgrounds with tips, and patch notes built into the title screen.
- 🌍 **Runs where you are.** Playable in the browser and as a native desktop game (Windows, macOS, Linux).

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/title.png" alt="NovaHa title screen with Play, Settings and Quit" width="88%">
</p>
<p align="center">
  <img src="docs/screenshots/destroy.png" alt="A building breaking apart" width="43.5%">
  <img src="docs/screenshots/action.png" alt="A building collapsing after an attack" width="43.5%">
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
- **Online & LAN:** Create Room / Join Room works over the internet out of the box. On desktop the same city block runs natively with local-room play for two players on one network.

---

## Release notes

**v1.2 — 2026-12-20**
- Web build slimmed from ~92 MB to ~55 MB of game data (full first load is now about 88 MB) — faster first load on slow connections; gameplay unchanged.

**v1.1 — 2026-12-19**
- Cyt's ultimate calls **two** police cars and Cyt moves faster inside the domain; Fulk's ultimate slam got a short cooldown.
- Soft red ground markers show the hit area of area attacks.
- Ring damage plays its hurt sound once per hit.

---

## Credits

- **Game, code, characters, sound and music:** Faha0401.
- **UI font:** Kaph (see `assets/fonts/Kaph_License.txt`).
- **Engine:** Godot Engine 4.8 (MIT). 3D tools: Blender.

Released under the [MIT License](LICENSE) — © 2026 Faha0401.

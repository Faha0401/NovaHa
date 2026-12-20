# NovaHa — developer reference

Detailed developer notes extracted from the README (2026-12-20). The player-facing
overview lives in [README.md](../README.md). Everything below is kept for depth:
debugging recipes, per-character rig/ability internals, asset pipelines, SFX hooks,
release mechanics and the old status list.

---

3D multiplayer battle royale in one small, smashable city block. Godot 4.8, **GL Compatibility renderer** (the project has to run in a browser, so don't switch renderers).

Design doc: [docs/NovaHa-GDD.md](docs/NovaHa-GDD.md). **New agent / new contributor?** Start with [docs/agent-onboarding.md](docs/agent-onboarding.md) (branch & pull workflow, the shared `AGENT_SYNC.md` board, lock protocol, verification and release steps).

## Run it

Open `project.godot` in Godot 4.8 and press F5.

You spawn in a city block — a plaza fountain in the middle, eight breakable
buildings in two compact rows ahead of the spawn (front row z=14: A, C, H, B, D;
back row z=6: E, F, G; 4.2 m spacing), boundary blocks at the map ends, some
crates to jump on. Each building instance is scaled to 1/3 of the 5× scene
(A/B ≈2.6 m, C–G ≈3.8 m, H ≈4.9 m tall). Seven playable characters with abilities;
the lobby room layer (WebSocket room server + `NetSession` autoload) and an **authoritative-host in-game sync prototype** (`NetGame`, host-validated positions + world-damage routing) are wired — see "Multiplayer room layer" below and [docs/multiplayer-plan.md](docs/multiplayer-plan.md) §7–§9. PvP matches (Battle Royale with shrinking zone, or Brawl deathmatch; 100 HP, health packs, respawn) are implemented by `scripts/net/game_mode.gd` — see “PvP match layer” below and [docs/pvp-spec.md](docs/pvp-spec.md).

The block is a regular static scene, `scenes/world/city.tscn` (instanced under
`Main/Level/City`), so buildings and boxes are visible and editable in the Godot
editor. Rebuild it from the layout table in `tools/build_city_scene.gd`
(`godot --headless --path . --script tools/build_city_scene.gd`) — that overwrites
hand edits in `city.tscn`.

**Building the city in the editor:** the in-game view is a third-person camera at
spawn (pitch −12°, spring arm 2.6 m, FOV 70°). `main.tscn` has a `GameViewCamera`
node parked at that exact pose — select it and click the **Preview** eye icon in
the 3D viewport to compose the city with what the game actually shows; then
deselect to go back to the free editor camera.

| Input | Action |
|---|---|
| WASD / arrows | Move (camera-relative) |
| Shift | Sprint |
| Space | Jump |
| Mouse | Look |
| Left click | Attack, aimed at the cursor where the character says so (on9 man: wheel slam; John Ma: cross throw (no root); justsome: envelope swing; wong gau: command every spider-bot to fire a laser beam in 3D toward the cursor; Fulk: punch, or in ult a cursor-targeted body slam; Yoga: throws a beer can with his whole body; Boatship: overhand comb throw while strutting — in ult a 360° spinning comb slash) |
| Q | Special (on9 man: police car toward the cursor; John Ma: 5 s cross shield; justsome: ear-dash in the input direction; wong gau: newest robot dashes at the cursor and explodes — greyed out with no robot; Fulk: ground slam; Yoga: drinks for 0.8 s then 5 s drunk — screen warps, random heading inside a 90° front cone, thrown cans random 4×–6×; Boatship: takes out a McDonald's cup and pours cola for 3 s — walk through the brown puddles to get the heavy brown cola blind) |
| R | Ult (on9 man: 8 s face dome domain; John Ma: 10 s book/cross/halo pose, flight and free aimed throws; justsome: 10 s ZONE snake-strafe; wong gau: spawn a robot, max 3 on a line behind him, 10 s cooldown; Fulk: 5 s Hulk — green, huge jump, airborne cursor slam; Yoga: 10 s yeah-face drunk stagger — still movable with the drunk screen filter; LMB throws up two huge liquid puddles that break buildings and stay 15 s, stunning anyone caught for 5 s; Boatship: 10 s giant-comb strut — about twice his body size, LMB spins it 360° breaking buildings) |
| 1 / 2 / 3 / 4 / 5 / 6 / 7 | Switch character: on9 man / John Ma / wong gau / justsome / Fulk / Yoga / Boatship (current one is highlighted top-right) |
| Ctrl | Fly down while John Ma's ultimate is active (Space flies up) |
| V | Toggle first-person view (camera at eye height, head mesh removed, body/hands kept, crosshair shown) |
| Esc | Open the pause menu (frees the cursor; close it / click to re-capture). SETTINGS → mouse sensitivity slider (0.2–3.0, default 1.0) + CONTROLS tab to rebind the keys; all bindings and the sensitivity persist in `user://settings.cfg` |

**Settings, in-game cursor & loading** — the OS pointer is replaced by an in-game cartoon cursor (`scripts/ui/game_cursor.gd`, semi-3D arrow textures in `assets/ui/cursor/` — cream arrow / gold-tinted hover, hotspot at the arrow's top apex — plus the pixel I-beam) while a menu is up, and hidden while the mouse is captured in play (so pausing never flashes the OS pointer). Player look reads `SettingsStore.get_sensitivity()` (`scripts/ui/settings_store.gd`) and every key check goes through InputMap actions (`move_*`, `jump`, `sprint`, `special`, `ultimate`, `first_person`, `scoreboard`, `pause`, `descend`, `character_1..7`) so rebinding takes effect immediately and survives reloads. The project's main scene is now `scenes/ui/loading_screen.tscn` (one of three illustrated backgrounds in `assets/ui/loading/` picked at random, a simple rounded progress bar, tips kept inside the screen); it paints a few frames, then loads `scenes/ui/title_screen.tscn` synchronously on every platform (the bar jumps to 62% before the blocking call and 90% "BUILDING THE CITY" while the title and its backdrop instantiate), then fades out. The engine boot splash (`assets/ui/boot_splash.png`, painted by `tools/make_boot_splash.py` from `loading_3.jpg` + the NOVAHA title and tagline) uses the same brand art, so the old cartoon splash no longer flashes before the loading screen. Entering a match — title **TRAINING**, a lobby start or the lobby preview — also routes through this loading screen: `LoadingScreenScript.load_scene(tree, "res://scenes/main.tscn")` (`scripts/ui/loading_screen.gd`) stores `next_target` and swaps to `scenes/ui/loading_screen.tscn`, which then loads the match as its target and fades into it. On the Web, if the browser releases pointer lock by itself (Esc), the pause menu opens automatically instead of leaving the game running with a normal mouse pointer. On the title screen, **TRAINING** starts a local offline session (`NetSession.start_solo()`) with the previewed character; CREATE ROOM / JOIN ROOM stay for multiplayer (PLAY opens CREATE ROOM / JOIN ROOM / TRAINING / BACK — the disabled COMING SOON placeholder was removed). The title shows a small bottom-left **V1.0** label (constants in `scripts/ui/info_panel.gd`, version also in `project.godot` `application/config/version`) and a bottom-right row of three icon buttons: a blue **!** that opens `scripts/ui/info_panel.gd` (**PATCH NOTES**: version + build date, *What's new in v1.0*, *Fixes*; BACK or Esc closes), plus white-SVG **GitHub** and **Discord** logo buttons (`assets/ui/icons/`, links in `scripts/ui/social_links.gd`; the Discord button stays visible and shows a "DISCORD LINK COMING SOON" toast until `DISCORD_INVITE_URL` is set). The old standalone **CONTROLS** button was removed — the controls list lives in **SETTINGS > CONTROLS** and the pause menu. The title's background city is loaded two frames after the menu appears (deferred synchronous load — `load_threaded_request()` cannot compile scene scripts on a worker thread and silently dropped the city, so it is not used).

**3D skill icons & capture studio** — the 14 HUD skill icons (`assets/ui/skills/<char>_<q|r>.png`) are 3D model renders: item skills from `tools/skill_icon_render.tscn`, motion skills from the transparent `tools/ability_capture.tscn` studio (`C` captures; see `docs/asset-pipeline.md`).

## Multiplayer room layer (v1)

`autoload/NetSession.gd` + `scripts/net/room_server.gd` drive the title-screen
lobby (create room / join room / ready / character pick / host start) and relay
`send_game(...)` packets inside a started room over WebSocket. Run the room
server (desktop / laptop — not in the browser):

```
godot --headless --path . res://scenes/net/room_server.tscn -- --port=7777
```

The client picks its server from `NOVAHA_SERVER` (desktop) or the page query
`?server=ws(s)://host:port` (web). Web builds default to the deployed Cloudflare
Worker relay `wss://novaha-room-server.novaha.workers.dev` (a hosted https page
needs a `wss://` server; redeploy `server/worker` with `npx wrangler deploy` after
changing the character whitelist — the 2026-12-18 deploy accepts all 7 characters
including `boatship`); desktop defaults to `ws://127.0.0.1:7777`.

**Local multiplayer on one machine (editor play / desktop)** — you do NOT need to
launch the room server by hand: the first time the game connects to the plain
desktop default (`ws://127.0.0.1:7777`, i.e. no `NOVAHA_SERVER`,
`network/server_url` or `?server=` override), `NetSession` starts an embedded
`room_server.tscn` in-process (`_ensure_local_server`). Start a second
editor/desktop instance and it detects the port is already busy (the embedded
copy steps aside) and joins the same server — Create Room in one instance, Join
Room in the other. A standalone `room_server.tscn` on that port is used the same
way. An explicitly chosen server (env, project setting, page query or IP:PORT
target) is never auto-started. Training is offline solo
(`NetSession.start_solo`) and never starts a server.

**In-game sync (desync-prevention prototype, 2026-12-16)** — `scripts/net/net_game.gd`
(node `NetGame` in `scenes/main.tscn`): the room HOST is authoritative. It publishes
a 20 Hz state snapshot, accepts 20 Hz client reports through the targeted `rtc`
relay (out-of-order / impossible jumps rejected), remote avatars render interpolated
(0.10 s delay between snapshots, teleport snap), the local player reconciles only
on real divergence above 1.5 m against the acknowledged report (host echoes never
snap), and destructive hits are routed through `WorldDamage.hit()` — ONE network
message per logical hit (`dreq` throttled to 40 ms per client, host broadcasts
`dmg` only when a shard actually breaks) instead of independently on every peer.
Details, protocol and the two-process test recipe are in
[docs/multiplayer-plan.md](docs/multiplayer-plan.md) §9.

**PvP match layer (2026-12-16)** — `scripts/net/game_mode.gd` (node `GameMode` in
`scenes/main.tscn`), host-authoritative, synced over the room relay (10 Hz state
ticks + immediate events): 3 s countdown (controls locked, look free) → active
→ ended. Two modes picked by the host in the lobby (`NetSession.set_mode` /
`room_mode`; the `mode` field travels through `room_server.gd` and the Cloudflare
Worker): **BR** (last man standing, 15 s grace then shrinking zone, 10 HP/s
outside the ring, dead = spectate/leave) and **Brawl** (deathmatch, 15 kills or
5:00, 3 s respawn with 2 s protection). All players start at 100 HP, no regen;
6 health packs restore +30 HP (20 s respawn). **PvP damage (rebalanced 2026-12-18)**:
every normal attack deals **7** (`john_cross`, `yoga_beer`, `boatship_comb`,
`fulk_punch`, `kaho_laser`, `cyt_slam`); specials/ults: `boatship_comb_spin` 20,
`fulk_slam` 12, `fulk_ult_slam` 40, `kaho_robot_boom` 25, `paksum_envelope` 17,
`police_car` 22. The spider-bot dash no longer deals damage or kicks — only its
explosion does (`kaho_robot_dash` removed). PvE world damage is unchanged. John Ma's
cross shield blocks player hits and loses one cross per blocked attack. Full table in
[docs/pvp-spec.md](docs/pvp-spec.md).
GameMode emits `match_state_changed`, `countdown_changed`, `hp_changed`,
`stun_changed`, `kill_feed_event`, `respawn_changed`, `zone_changed`,
`match_ended`, `leaderboard_changed`, `local_dead_changed`, `local_respawned`,
`local_protection_changed`, `pickup_changed`, `local_hit_confirmed`,
`local_damaged`, `shield_blocked` for the HUD.

**PvP HUD & in-match UX (2026-12-16)** — `scripts/ui/pvp_hud.gd` (CanvasLayer 11,
added by `player_controller.gd`): visible 3-2-1-GO countdown, mode / zone / kill
info line, top-left kill feed (4.5 s), bottom-centre HP bar + status line
(STUNNED / PROTECTED / CROSS SHIELD / RESPAWNING), death overlay, Tab
scoreboard, red damage vignette (base strength scales with missing HP, pulses
below 30%, flashes on hits) and a crosshair hit marker. At match end the Tab
scoreboard is replaced by a **full-screen result screen** (dim backdrop, centre
panel, big `VICTORY` / `DEFEAT` by the local player's placing, mode / winner /
match time, final standings table with the local row highlighted, and a
`RETURN TO TITLE` button; Enter or Esc also returns; the mouse cursor is shown
while it is up).
Each match assigns **distinct spawn points** in the countdown (host sends the
spawn pack in the state tick; clients re-pin their position while the countdown
runs). GameMode also signals `local_hit_confirmed` (attacker marker) and
orbits **every** player's camera around the winner once the match ends. The
lobby overlay (`scripts/ui/lobby_overlay.gd`) gained a host-only **BATTLE
ROYALE / BRAWL** picker (`mode_selected` → `NetSession.set_mode`).

**PvP lifecycle hardening (2026-12-17)** — `scripts/net/game_mode.gd`:
**loading barrier** — after START the host waits until every roster player's
scene reports ready (`rdy` handshake, 15 s timeout) before the 3 s countdown
starts; **match id** travels in every host message (`mid`), clients reset state
and ignore stale packets; **roster sync** — a player who leaves / disconnects
mid-match is removed from the stats, owned puddles / hit-cooldowns and the
spectate target, then the host re-checks the end condition (a BR win or Brawl
end can now be decided by a leave); **BR sudden death** — after the final zone
hold (12 s) the ring keeps closing for 20 s down to zero and the whole map is
out; **spectator** re-picks a living player when the currently spectated one
dies; **host-local cross shield** now expires at its deadline, protection
applies to every damage source (zone included), clients accept match messages
only from the host, the host only accepts combat requests while active, dead
remote avatars are hidden, and the pause menu leaves the room
(`leave_to_title`) before the title screen. Rematch was removed (the end
screen only offers `RETURN TO TITLE`). Probe: `tools/pvp_probe.gd` br / brawl /
brzone + `tools/fx_probe.gd` + `tools/pvp2_probe.gd` ALL PASS.

**Remote actions & projectiles (2026-12-16)** — `scripts/net/net_game.gd` +
`scripts/characters/remote_player.gd`: remote avatars used to mirror only
position / yaw / speed, so other players looked idle while attacking. The acting
player's client now sends a tiny `fx` packet (`{k:"fx", f:<kind>, a:{...}}`
through the started room's game relay; ~20 bytes) and every other peer spawns a
purely **cosmetic** copy: rig clips (`john_throw`, `john_ult`, `paksum_attack`,
`paksum_dash`, `paksum_ult`, `paksum_ult_end`, `fulk_attack`, `fulk_slam`,
`fulk_ult`, `fulk_dash`, `fulk_ult_slam`, `kaho_command`, `yoga_throw`,
`yoga_drink`, `yoga_drunk`, `yoga_vomit_pulse`, `yoga_ult`, Cyt's
`AttackWheel`/`SpecialCall`/`UltDomain` clips) and effect copies (`cross`,
`can`, `laser`, `car`, `boom`, `shield`, `domain`, `puddle`). Remote rigs and
effect scripts have `cosmetic = true` so they never deal damage, kick, stun or
cut shields. Damage/hits still go through the existing host-authoritative
`dreq`/`dmg` path, so the packets only ever add visuals. Cameras: Fulk's slam
shake is broadcast with the action so every client shakes for the slam as well.
Verified with the two-process probe `tools/fx_probe.gd` (`--role=host|client`,
host Cyt / client John; all pass): host receives `act` + `cross`, plays the
remote throw & ult, spawns a cosmetic cross; client receives the host's Cyt clip;
host killing the client ends BR and both show the result screen (`VICTORY` on
host, `DEFEAT` on client, winner / 2 rows).

Two-process regression probe (start a room server on 17777 and run both):

```
NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp_probe.gd -- --role=host --mode=brawl --code=<file> --out=<json>
NOVAHA_SERVER=ws://127.0.0.1:17777 godot --headless --path . --script tools/pvp_probe.gd -- --role=client --mode=brawl --code=<file> --out=<json>
```

Modes `br`, `brawl`, `brzone`; also verified through the live Worker. The
UI/spawn/winner-camera probe is `tools/pvp2_probe.gd` (`--role=host|client`).
Details: [docs/multiplayer-plan.md](docs/multiplayer-plan.md) §10.

### Dev test gate

Run the whole PvP probe suite (net, sfx, perf, desync, `pvp_probe` modes `br`/`brawl`/`brzone`,
`pvp2_probe`, `lifecycle_probe` spawn/sudden/leave/spectate, `fx_probe`, `hit_probe`) with one command from PowerShell:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run_pvp_checks.ps1
```

It starts a local room server (picks a free port unless `-Port 17777` is given), runs
each probe with a timeout, prints per-probe check counts plus any failures, and exits
non-zero unless every check passes. Requires Windows PowerShell 5.1+ (or PowerShell 7)
and Godot 4.8; a full run takes about 1.5-2 minutes (allow 2-4 minutes on slower
machines). Override the Godot executable with `-Godot <path>` or `$env:NOVAHA_GODOT`;
see also `-TimeoutSec` and `-KeepTemp`.

**"Could not connect to server"** when you click CREATE ROOM just means no room
server is running at the default address (`ws://127.0.0.1:7777`) — the web page
is static, it cannot start a server. To play on several devices on the same
Wi-Fi, run the one-command host on this laptop (starts the room server + serves
`export/web`, prints the LAN URL with `?server=...`):

```
powershell -ExecutionPolicy Bypass -File tools\host_multiplayer.ps1
```

Then open the printed `http://<LAN-IP>:8800/?server=ws://<LAN-IP>:7777` on the
other devices (desktop clients: set `NOVAHA_SERVER=ws://<LAN-IP>:7777`).
Details in [docs/multiplayer-plan.md](docs/multiplayer-plan.md) §7.

**Internet play (any network, hosted GitHub Pages page)** — run the public host
on the host machine instead (starts the room server + a Cloudflare Quick Tunnel
and prints ONE shareable link `https://faha0401.github.io/NovaHa/?server=wss://<random>.trycloudflare.com`):

```
powershell -ExecutionPolicy Bypass -File tools\host_multiplayer_public.ps1
```

No account or router port-forwarding is needed; the host also opens the same
link and clicks CREATE ROOM, friends on any network open it and JOIN ROOM. The
Quick Tunnel URL changes each run and only works while the host window is open
(Cloudflare may rate-limit tunnel creation; the script retries). If `tools\bin\cloudflared.exe`
is missing it is downloaded once automatically (binary is gitignored). Details in
[docs/multiplayer-plan.md](docs/multiplayer-plan.md) §7.2.

## Folder map

```
scenes/
  main.tscn            entry point: environment, sun, city (static city.tscn), player
  characters/          one scene per character (player.tscn, ...)
  world/               map pieces, props, buildings
  ui/                  HUD, lobby, character select
scripts/
  characters/          movement, abilities, state machines
  world/               map, destruction, match rules
  ui/                  HUD and menu logic
  editor/              import-time tooling (not shipped with the game)
tools/                 dev-only scenes/scripts, never loaded by the game
assets/
  models/characters/   GLB exports from Tripo/Blender, one per character
  models/props/        street furniture, cars, debris chunks
  models/environment/  buildings, ground, landmark
  textures/            shared atlases and decals
  materials/           shared .tres materials
  audio/music/         one track per match, maybe a menu loop
  audio/sfx/           impacts, slams, breaks, UI clicks
  audio/voice/         character barks, ult lines, taunts
  fonts/
docs/                  design docs
raw/                   scratch for FBX/downloads; Godot ignores it (.gdignore)
```

## Conventions

- **1 unit = 1 metre.** Player capsule is 1.8–2.0 m. If the character looks like a building when imported, the import is wrong, not the map.
- **Characters face +Z**, +Y is up. Godot's convention — a model that faces +Z will moonwalk.
- **Poly budget:** 3–8k triangles per character, 512–1024 px textures. Six characters on screen in a browser is the constraint.
- **One shared humanoid rig** for all characters; characters differ by silhouette props, not skeleton.
- **Crappy on purpose is a style**, so it needs rules: flat shading, one material per character, no smooth normals.
- **Locomotion clips are in place.** Animation must not translate the character; the controller owns movement. See [docs/asset-pipeline.md](docs/asset-pipeline.md#root-motion) for how that is enforced at import.

### Known deviations from the conventions

- Cyt's Tripo export is a **0.98 m chibi**. He is scaled up 1.75× on the player's `Visual` node (`model_scale` in `scripts/characters/player_controller.gd`) so he reads at the ~1.8 m the rest of the project is built around. The real fix is to author him at the right scale in Blender; this is a prototype stopgap, and it lives in one exported number rather than in the import settings.
- He has **only a run cycle** — no idle, walk, jump or death clip yet. Standing still swaps to a stand-in idle that is generated at runtime from the rig's rest pose (upright spine and legs) plus a time-averaged arm pose from the run clip, cross-faded over 0.18 s. It is a placeholder, not an animation: see [scripts/characters/idle_pose.gd](scripts/characters/idle_pose.gd).
- Left mouse throws a **two-handed wheel-swing attack**, baked at runtime by [scripts/characters/attack_wheel.gd](scripts/characters/attack_wheel.gd) from a keyframe table: a 0.9 s wind-up, strike and recovery. There are two baked variants: `generated/AttackWheel` samples the legs from the run cycle (used when moving), and `generated/AttackWheelStand` holds the legs at the standing pose (used when attacking from standing, so the legs do not run in place). Q/R play `generated/SpecialCall` and `generated/UltDomain`, table-driven gesture clips in [scripts/characters/gesture_pose.gd](scripts/characters/gesture_pose.gd). All three are hand-authored stand-ins, not final animation.
- **Q calls the police car** ([scripts/vehicles/police_car.gd](scripts/vehicles/police_car.gd)): it spawns 10 m behind Cyt, drives straight along Cyt's facing (not the camera's) at 34 m/s and deletes itself after 45 m, damaging every breakable within `hit_radius` (1.0 m) along its path. Speed, distance, spawn gap and target length (3.8 m) are exports. The car is a straight-line mesh with no physics body. Cyt's special **roots the character** for the 1.1 s gesture. The ult gesture is short (0.85 s, clipped from 1.6 s) and **does not root**: `_start_action(ULT_CLIP, false)` keeps him free to move and jump while the 8 s domain runs (like John's flight and Fulk's Hulk).
- **Character roster (2026-12-17): on9 man / John Ma / wong gau / justsome / Fulk / Yoga / Boatship, switched live with 1–7.** `scripts/characters/player_controller.gd` keeps a `CHARACTER_MODELS` map (Cyt_Run.glb with its run cycle + generated clips; JohnMa.glb; Kaho.glb; Pakzi.glb; Fulk.glb; Yoga/Untitled #17.glb; Boatship/boatship.glb) and `_load_character()` clears `Visual/Model`, instantiates the new glb at the same 1.75× scale/facing, and re-hooks whatever that model needs. `scripts/ui/character_hud.gd` is a CanvasLayer panel pinned top-right: `1 on9 man / 2 John Ma / 3 wong gau / 4 justsome / 5 Fulk / 6 Yoga / 7 Boatship`, current row gold with `> `. wong gau, Fulk, Yoga and Boatship are procedural-rig characters (below); justsome has a procedural rig + abilities below. (Display names were renamed 2026-12-16; internal ids stay `cyt`, `john`, `kaho`, `paksum`, `fulk`, `yoga`, `boatship`.)
- **Kaho + spider-bots + skill HUD** (`scripts/characters/kaho_rig.gd`, `spiderbot.gd`, `kaho_laser.gd`, `scripts/ui/skill_hud.gd`): Kaho has no skeleton clips — procedural goofy run (legs ±52° swing, knee bend, big opposite IK arm swings; head/neck stay still), stand (arms hang via IK) and a 0.65 s command pose (right arm straight forward, left arm out) used by Q/R. Q = newest alive, non-dashing spider-bot charges along the cursor flat direction (7 m, 15 m/s, damages 80 along path, then explodes: radius 2.6, damage 150, orange boom sphere); robots are removed after exploding. LMB = command every alive robot to fire its laser beam (`kaho_laser.tscn`: 3.2 m long, beam_width 0.09, 21 m/s, 1.15 s, damage 45, hit radius 0.9, kicks the ball); the command has a 0.25 s cooldown (`kaho_attack_cooldown`) so holding the button cannot spam beams. R = spawn a spider-bot, max 3 (`kaho_robot_max`), each on a 10 s cooldown (`kaho_robot_cooldown`). Bots follow Kaho's walked trail in one line: slots 1.35 m apart (`slot = 1.35 + 1.35 * index`), separation guard 1.15 m against the robot in front, face their direction of travel (robot glb faces +Z, yaw = atan2(vx, vz)), and while moving they hop (abs(sin) bob 0.16 m, `hop_rate` 1.5 → one short hop every ~0.33 s); model `scenes/characters/spiderbot.tscn` (glb scaled 0.222 → ~0.90 m tall, half Kaho's visual height). `skill_hud.gd` is a bottom-right CanvasLayer (layer 11): 2 slots (`Q` / `R`) with icons from `assets/ui/skills/<id>_q.png` / `_r.png`; pure cooldown abilities draw a veil + whole-second counter, duration+cooldown abilities draw a duration counter and a thin inner cooldown ring that starts after the duration ends; Kaho Q shows disabled (greyed) when there is no robot. Current numbers (exports in player_controller.gd): cyt Q 2 s, cyt R 20 s + 8 s; john Q 10 s + 5 s, john R 20 s + 10 s; paksum Q 2.5 s, paksum R 20 s + 10 s; kaho Q none, kaho R 10 s; fulk Q none, fulk R 10 s + 5 s; yoga Q 5 s + 5 s, yoga R 20 s + 10 s; boatship Q 5 s + 3 s, boatship R 15 s + 10 s. Verified by headless probe (`tools/_kahotest.gd`, deleted after): 3 robots, 1.349 m spacing, 3 lasers, dashes/explodes down to 2 robots, HUD r_cd 10, second ult blocked, main render 35 frames clean.
- **Fulk** (`scripts/characters/fulk_rig.gd`, Fulk.glb ships a rigged skeleton with no clips: poses built from `pose_builder.gd` deltas + two-bone IK, model 0.98 m / 1.75 scale): stand = most-muscular pose (fists flexed in front of the chest via IK, elbows out, spine hunched slightly), walking = strongman double-biceps (fists near head level, elbows flared, walking legs); LMB = heavy right-handed punch (0.5 s, hit at 0.2 s, damage 110 in radius 1.5 m in front of him, no root); Q = ground slam (arms overhead then smash, 1.0 s, hit at 0.48 s, damage 140 in radius 2.4 m, sphere range); R (10 s cooldown, 5 s duration) = turns green (material overlay) and jump velocity is multiplied ×3.2 (`fulk_ult_jump_mult`); while airborne LMB casts a cursor ray: if the cursor hits no ground/surface the slam is refused, otherwise Fulk dashes 3D toward the target at `fulk_dash_speed` (36 m/s, up to 1.2 s) — arriving or being blocked triggers the big ult slam (sphere radius 4.5 m, damage 230). Ult ends after its 5 s timer; every slam (Q ground slam, ult dash impact) calls `add_camera_shake` on all `playable` players so every camera in the world shakes (Fulk's own included) and can be re-triggered for each jump+attack. Verified with pose renders and probes (jump apex ~13 m, cursor-miss refused, cursor-ground target matched, dash ignores speed cap).
- **John Ma is a rig-controlled T-pose character** (`scripts/characters/john_ma.gd`, no authored clips): skeleton stays at the rest T-pose (walk = glide in T-pose) and the left hand always holds the small wooden cross (0.62 m). Normal attack (left click) = a 0.62 s right-arm-only throw (two-bone IK on arm/forearm/hand only, rest stays T; the controller does not root him for the throw (normal attacks keep the body free to move)) releasing `scenes/characters/throw_cross.tscn` at 0.32 s (1.36 m wooden cross ≈ 80 % of his 1.7 m height, flies 13 m/s for 1.4 s, damages breakables 60 and punts the basketball via group `kickable`). Special (Q) = **cross shield** (`scripts/characters/cross_shield.gd`, 5 s): five crosses ring him at radius 1.15 m, slowly orbit, cut destructibles in reach (damage 40 every 0.22 s within 0.55 m) and punt the basketball. Ultimate (R, 10 s): LEFT hand raised showing the book (0.22×0.29 m, gold cross on the cover), cross in the RIGHT hand in front of the chest, glowing golden halo above the head, **flight** on (Space up / Ctrl down / hover, gravity off) with movement and throwing still available (a throw during the ult does not root him). `player_controller.gd` handles the flight branch in `_physics_process` and the "descend" action (Ctrl) created at startup.
- **Paksum's procedural rig** (`scripts/characters/paksum_rig.gd`, Pakzi.glb has no clips; poses built from `pose_builder.gd` character-space deltas): Pakzi's skeleton-local space is rotated 90° about Y (T-pose arms along ±Z), so every character-space delta and IK target is mapped through `RIG_FIX = Quaternion(UP, -PI/2)` (detected at setup from the rest arm span) — without it the arms twisted/waved. Character-space `_arm_pose(side, arm_deg, roll_deg, elbow_deg)` (roll +74 lowers the arm from T-pose, positive arm swings forward, elbow folds the forearm up; lower-arm sign Left +1 / Right −1) plus two-bone IK `_pose_arm()` for the hands-behind-ears pose. Idle = relaxed arms at the side; moving = procedural run cycle (opposite arm swing). Normal attack (left click, not rooted) = a giant letter — an envelope with a wax seal — swung like a sword (0.55 s, 90 damage in 1.45 m at 0.28 s). Special (Q) = a short fast dash in the input direction (0.28 s, 18 m/s), hands behind the ears, damages 80 along the path. Ultimate (R, 10 s) = **ZONE**: a floating `ZONE` billboard above his head (Label3D, no collision); while it lasts the special becomes the enhanced **snake strafe** — a 0.8 s diagonal weave (forward 11 m/s, lateral 2.4 m over a 0.8 s period, hit radius 1.3, damage 160), hands behind the ears, fast run cycle, blue after-image shadows left in the world every 0.08 s (rig duplicates parented to the world, fading over 1 s). Normal movement and attack stay enabled in the zone; it does not auto-dash.
- **Cyt's ultimate is a domain expansion** (`scripts/characters/domain_expansion.gd`): a 64-segment hemisphere (radius 8 m) with `assets/models/characters/Cyt/cyt_face_tile.png` — a 512×512 square crop of his rendered face tile (UV 8×3 so the face repeats over the dome) — `TRANSPARENCY_ALPHA` at fade 0→0.5→0, `UNSHADED`, cull disabled, no shadows, plus a glowing gold ground rim so the wall is readable. It lasts **8 s** (0.3 s fade in / 0.5 s fade out), clamps every `CharacterBody3D` in group `playable` inside the flat radius (7.55 m) and height, and zeroes outward velocity, so other playable characters cannot leave; the dome frees itself at the end. Verified headless: player teleported to 25 m is pulled back to 7.55 m, zone count 1 → 0 after 8 s; scene with the player as `playable`.
- **Cursor aiming (`player_controller.gd`: `aim_point` / `aim_direction` / `aim_flat_direction`).** Aimed abilities cast a ray from the active camera through the cursor (screen centre while the mouse is captured) into the physics world, hit or 60 m far point, and aim from the origin toward that point. John Ma's cross throw uses the full 3D `aim_direction` (the throw can go up or down) and turns the body toward it; Cyt's Q police car uses the flat `aim_flat_direction` captured at cast time. Verified with a camera-yaw probe: John's cross velocity matched the aim direction (dot 0.99986) and the car's `_direction` matched the flat aim (dot 1.0).
- **Yoga** (`scripts/characters/yoga_rig.gd`, no authored clips; model `assets/models/characters/Yoga/Untitled #17.glb`, skeleton rotated 90° → mapped through `RIG_FIX`, procedural stagger walk): LMB = full-body right-hand throw of a beer can (`scenes/characters/beer_can.tscn`, 60 dmg, 0.62 s, not rooted); Q = drink (0.8 s rooted) then **5 s drunk** — `scripts/ui/drunk_overlay.gd` screen warp/blur for the duration, walking heading re-rolls inside a 90° cone anchored on the camera-relative input wish, and thrown cans roll random scale **4×–6×** (hit radius grows with the can); 5 s cooldown; R = switches to `Yoga_yeah.glb` and also makes him drunk for the 10 s window (same screen filter, same random stagger walk, legs swing on the yeah skeleton) — LMB during the ult is a **throw-up attack**: he lurches and fans two large glossy liquid puddles (`scripts/characters/yoga_vomit.gd`, animated shader) 1.2–4.6 m ahead (radius 0.7–1.15 × `yoga_vomit_radius` 2.4, 0.4 s between attacks); each puddle lives 15 s, breaks destructibles within `radius*0.85` on spawn (`yoga_vomit_damage` 200) and stuns any `playable` caught inside for 5 s (`apply_stun`); 20 s cooldown. Verified headless probe: ult not rooted, headings inside ±45°, attacks fan 2 puddles + 2 destructible hits, stun works, ult end restores base body/overlay.
- **Boatship** (`scripts/characters/boatship_rig.gd`, no authored clips; model `assets/models/characters/Boatship/boatship.glb` — 36-bone Mixamo skeleton, chibi glasses guy — with props `comb.glb` and `mc_cup.gd`; skeleton mapped through `RIG_FIX` detected from the rest T-pose, poses from `pose_builder.gd` + two-bone arm IK): idle relaxed; moving = the "crazy strut" (huge high-knee stride, bent arms pumping wide, torso twisting, hips bouncing). LMB = 0.55 s overhand right-arm comb throw (windup 0.16 / fling 0.28 / release 0.30 s) spawning `scenes/characters/comb_projectile.tscn` (1.305 m wooden comb — 3× the original, 20 m/s, 0.9 s, 40 dmg in 0.70 m, kicks the basketball); not rooted, keeps strutting and aims 3D at the cursor. Q = takes out a McDonald's cup, tilts and pours cola (1.15 s, pour 0.45–0.95 s) and `spilled_cola` fires once at 0.45 s: `player_controller` drops two `scripts/characters/cola_spill.gd` brown puddles (yaw ±14°, 2.0–2.4 m and 2.9–3.5 m ahead, radius 1.15–1.35 / 1.0–1.2 m, flat glossy spheres with animated caramel shader) that live 3 s; any player stepping into one (caster included — he is not blinded while still pouring) gets `apply_blind(2.5)` and `scripts/ui/cola_overlay.gd`: heavy brown sticky full-screen filter (shader-only brown tint + vignette + slosh, no BackBufferCopy; fade in ≈0.3 / out ≈0.6 s); standing at the spill spot is safe, you have to walk into the cola. 3 s duration, 5 s cooldown. R = 10 s giant-comb strut: the comb grows to 11.5× (3.45 m, about twice his 1.75 m body) and floats vertically in his right hand while he keeps strutting; LMB during the ult is a 0.6 s 360° spinning slash (hit at 0.2 s, radius 3.4 m, damage 120, breaks buildings, 0.5 s internal cooldown); 15 s cooldown. PvP: normal comb 7, spinning slash 20 (`GameMode.PVP_DAMAGE`); `comb` / `cola` are mirrored over the net as cosmetic `fx`. Verified headless probe (deleted): 32/32 checks — throw + projectile, 2 puddles + 3 s life + blind 2.5 s + brown overlay, caster safe while pouring and blinded after walking in, ult 10 s + giant comb visible + spin damage 18→3 shards + 0.5 s spin cooldown + ult restore + cooldowns, PvP 5/15.
- **Prop scenes are breakable too.** `scenes/world/props/<name>.tscn` wraps the 13 fractured street props (bench, box_A/B, bush, dumpster, firehydrant, streetlight, trafficlight_A/B/C, trash_A/B, watertower) with the same `fractured_building.gd`; `Model` is scaled 5/3 so a scene at root scale 1 is already the city's net size, `collapse_layers = 0` (only a direct hit breaks them). Small props are cut with few shards (box_A 4, box_B 2, trash_A 4, trash_B 2, bench 4; bush 12, dumpster 12, firehydrant 12, streetlight 7, trafficlight_A 5, trafficlight_B 5, trafficlight_C 4, watertower 8). Generated by `tools/blender_fracture_props.py` + `tools/build_prop_scenes.gd`; see `docs/asset-pipeline.md`. They are not placed in the city yet.
- **Buildings A–H are breakable.** Every building scene under `scenes/world/buildings/` uses a Blender Cell-Fracture model from `assets/models/environment/fractured/` (16–24 shards each: textured outer face + concrete cut face, plus concrete floor slabs at the storey lines: A/B 1 slab, C–G 2 slabs, H 3 slabs). Shards are baked into the GLB as separate mesh objects (`Shard_000…`); there is no live modifier at runtime. Each shard is a `MeshInstance3D` with its own collider on layer 16: **exact trimesh** for normal shards (buildings, props, cars) — convex hull only when the average tris per shard exceeds `convex_hull_avg_tris` (2500, which catches the dense StreetProps truck/van) — so colliders match the visual shape and never bulge into invisible walls; the project runs on **Jolt Physics** (`project.godot` → `[physics] 3d/physics_engine="Jolt Physics"`) so capsule-vs-trimesh walking stays cheap (traffic light 21 ms → 0.46 ms median, streetlight 10 ms → 0.58, building wall 2.9 ms → 0.16); `scripts/world/fractured_building.gd` turns shards hit by the wheel slam (radius 1.8 m) or the police car into loose `RigidBody3D` debris that fades after 3.5 s, with a capped collapse wave (2 layers / 0.15 s delay) knocking out the shard resting above. The base platform is the separate `base.gltf` model, standable via its `BaseSlab` box; the building body has no box collider — collision is the shard meshes, so the intact wall stops the player while a destroyed shard leaves a real hole. Debris has layer 0 / mask 1 so it never blocks the player. Building scenes are baked at their **final small size** (`Model`/`Base` scale 5/3, `BaseSlab` 3.333×0.167×3.333 m; city instances at root scale 1) so drag-and-drop in the editor needs no manual shrinking: footprint ≈3.33 m, A/B ≈2.75 m, C–G ≈3.92 m, H ≈5.08 m tall. Generate pieces with `tools/blender_fracture.py` (headless Blender, `thickness 0.010`, `margin 0`, `floors` per building: A/B 2, C–G 3, H 4 — see `docs/asset-pipeline.md`). The un-fractured originals (with base, no collider — plain GLB for comparison/testing in Blender) are exported outside the project at `NovaHa/unfractured_buildings/building_{A..H}_intact.glb`.
- **Roads are static; parked kit cars are breakable.** Six kit road tiles live in `scenes/world/roads/road_{straight,corner,corner_curved,junction,straight_crossing,tsplit}.tscn` plus the plain grey default tile `road_plain.tscn` (built from the kit's `base.gltf`, no markings) — all 3.333 m square, grid-snapped, root StaticBody3D layer 1, and placed at **y = 0** in the city (scene origin = ground level; the tile's own content carries the height) — and five breakable kit cars in `scenes/vehicles/cars/car_{hatchback,police,sedan,stationwagon,taxi}.tscn` (fractured glb `car_*_fractured.glb` at `assets/models/environment/fractured/`, `fractured_building.gd`, `collapse_layers = 0`, `debris_mass = 12`, 6–12 shards: hatchback 6, police 12, sedan 8, stationwagon 8, taxi 12; every scene origin is ground level, so cars are dropped at y = 0 like buildings/roads and the car scene itself lifts its Model so the tyres rest on the asphalt 0.121667 m above). Both are baked at the 5/3 scale by `tools/blender_fracture_cars.py` (count 8, thickness 0.004) + `tools/build_road_car_scenes.gd`. Kit road colliders top out at the drivable asphalt (0.073 × 5/3 = 0.1217 m) so the player walks on the asphalt; the 0.1667 m kit kerbs and `road_plain`'s full-height top sit flush with the 0.1667 m building base slabs, and the player's `step_height` (0.3 m) steps up/off all of them without jumping. `scenes/world/city.tscn` is hand-edited in the editor now — the coordinates in `tools/build_city_scene.gd` are only the original sample layout (running it overwrites the hand-placed city). Kit `car_police` is unrelated to the Q special's `scenes/vehicles/police_car.tscn`. Road network in the city (`scenes/world/city.tscn`, 73 road nodes, all y = 0): central rounded loop around the building block (`RoadLoopSW/SE/NE/NW` = `road_corner_curved` at corners (−13.333, 19) / (16.667, 19) / (16.667, 9) / (−13.333, 9), yaw 90 / 180 / 270 / 0; legs at x = ±13.333/16.667 and z = 9), main street z = 19 extended west to x = −26.667 and east to x = 13.333 (T-splits at x = −6.667 / 0 / 10, zebra at x = 3.333), a west pair of parallel streets at z = 15.667 / 12.333 running off the plane to the west, an east pair at x = 20 / 23.333 running off to the east, far-north street at z = −4.333 with verticals at x = −6.667 / 10 running off the north edge, and a south cross street at z = 29 with corners plus the branch along x = 0 running off the south edge. Corner tile yaw 0 opens S+E, 90 = E+N, 180 = N+W, 270 = W+S; tsplit 0 = N+S+E, 90 = W+E+N, 270 = W+E+S; straight yaw 0 runs along Z. The visible ground plane is 45.76 × 38.44 m (x −25.3…20.5, z −7.7…30.7).
- **Street props set 2 — 28 breakable scenes (26 props + 2 vehicles), not placed in the city.** `assets/models/environment/StreetProps/` holds 28 glbs from the "new set" pack (1 unit = 1 m, origin on ground, palette texture). `tools/blender_fracture_street_props.py` fractures each to **3–10 shards by explicit grid** (3 for cones/bollards/trash cans/street signs; 4–6 for mid props; 8 for dumpsters/stands/street lamps/tree; the two vehicles 8 and 6 after a 0.10 Decimate) → `assets/models/environment/fractured/street_props/<Name>_fractured.glb`. `tools/build_street_prop_scenes.gd` wraps them in `scenes/world/street_props/<Name>.tscn` (root `fractured_building.gd`, `collapse_layers = 0`, `Model` scaled 1/3 to match the miniature city: bench 0.67 m, street lamp 1.87 m, tree 2.15 m, box truck 2.40 m, `debris_mass = clamp(2·longest², 2, 40)`). 152 shards total; drag them into `city.tscn` yourself.
- **Nature set + rebuilt garden park (2026-12-15).** Old forest scenes (61) and the old kit garden grid (grass/cobblestone/fence/flowers/old fountain) are deleted; the old forest builder scripts are gone too. New pipeline: `tools/blender_convert_nature.py` converts 30 picked Ultimate Nature assets to `assets/models/environment/nature/` (trees 10, rocks 8, plants 12) and extracts 5 Mini Cozy Park pieces + street lamp into `nature/cozy/`; `tools/blender_fracture_nature.py` fractures them low (trees (2,1,2)=4 shards, everything else (2,1,1)=2); `tools/build_nature_scenes.gd` builds 30 breakable `scenes/world/nature/<name>.tscn` (root `fractured_building.gd`, `collapse_layers` 0) + 6 breakable `cozy_<piece>.tscn` (cozy pieces fractured by `tools/blender_fracture_cozy_park.py` → `assets/models/environment/fractured/nature/cozy/<piece>_fractured.glb`: terrain 9 shards via holes_fill + MANIFOLD solver, walking paths 4, shoreline 4, pond water 2, fountain 4 (solidify 0.02 to seal the mesh), street lamp 3; root `fractured_building.gd`, `collapse_layers` 0, debris_mass terrain 40 / paths 20 / shoreline 12 / water 4 / fountain 25 / lamp 5). The garden fence is breakable too: `tools/blender_garden_fence.py` builds the panel/post GLBs (`assets/models/environment/created/garden_fence_{panel,post}.glb`) and fractures them (panel 3 shards, post 2) into `assets/models/environment/fractured/created/`; `tools/build_garden_fence.gd` now writes fracture-script scenes from those GLBs. Verified 2026-12-16: Park probe children=89, destructible=83, 239 shards before → 0 after one damage event, 239 debris; the 6 `ParkingLot*` tiles in Park stay static (ground surface); main render 30 frames clean. The garden at (1.667, 0, 2.333) is rebuilt with the Cozy Park terrain/paths/pond/fountain + 4 lamps, 4 existing `Prop_Bench` instances + new trees, bushes, plants, flowers, grass, rocks, log, stump, lily pads; 18 new trees + bushes/flowers/rocks spread across the city. The ground is filled with 103 `road_plain` `PaveFill_ii_jj` tiles (y = −0.003) on every 3.333 m cell that has no road tile (68 road cells kept), so pavement stays flush with roads and the dark ground never shows; `Ground` albedo raised 0.30 → 0.47. Duplicates `TrashA3`/`TL_SV2`/`LampNew28`/`RoadFarNorth11` removed. Verified: top-down render, main render 35 frames clean, probe destructibles 288, park rays (ParkTerrain 0.167 / PondShoreline 0.168 / PondFountain 0.311), tree 4→0 shards + 4 debris, rock 2→0. Extra scenes: `scenes/world/created/` keeps towers/shops/court/basketball (`commercial_building`, `commercial_modern`, `office_glass`, `hotel`, `warehouse`, `skyscraper_A/B`, `basketball_court`); `parking_lot.tscn` is at `scenes/world/parking_lot.tscn`; street props in `scenes/world/street_props/`, park/foliage in `scenes/world/nature/`.
- **Created set - towers, storefront, commercial buildings, basketball court (breakable) + basketball (kickable, not breakable).** (2026-12-15: the old garden pieces — grass tile, cobblestone path, fence, flower clusters, old fountain — were retired in favour of the Ultimate Nature + Mini Cozy Park sets above.) Fourteen procedural low-poly models: thirteen built by `tools/blender_make_assets.py` (box/cylinder/ring/arc/sphere primitives, per-face flat colours, closed solids; 64-3172 verts / 108-4768 tris each), the stone road built by `tools/blender_stone_path.py` (134 kit-rock cobbles from `assets/models/environment/Trees/Rock_*`, 7688 tris, forest palette texture + dark soil material) -> `assets/models/environment/created/<name>.glb`; fractured by `tools/blender_fracture_created.py` to low shard counts -> `assets/models/environment/fractured/created/<name>_fractured.glb`; wrapped by `tools/build_created_scenes.gd` into `scenes/world/created/<name>.tscn` (root `fractured_building.gd`, Model scale 1, `collapse_layers` 1 on the 3 buildings and 0 elsewhere): `grass_tile` 4 shards, `stone_path` 4 (stone road: 134 kit-rock cobbles on soil), `fence` 3, `flowers_a` / `flowers_b` / `flowers_c` 4 each (blossom-only clusters, no stems: pink/white, yellow/orange, purple/white), `fountain` 8, `skyscraper_a` 12, `skyscraper_b` 12, `commercial_building` 8 (detailed: window frames/sills/shutters, striped awning, flower boxes, cornice, AC), `commercial_modern` 4 (single-storey white glass shop, wood canopy, back service door), `office_glass` 12 (dark glass curtain-wall office, portal + canopy), `hotel` 8 (brick hotel, shutters, balconies, fire escape, roof tank), `warehouse` 4 (grey panel hall, roller doors, high strip windows), `basketball_court` 8. All created buildings share a `road_base` plinth colour sampled from the kit `base.gltf`/road tiles (not white). Placed in `scenes/world/city.tscn`: SkyscraperA/SkyscraperB/CommercialBuilding/CommercialModern in the north-west at x = -22 / -18.2 / -13.6 / -10.25, z = 0.5; CommercialHotel in the north-east at (15, 0, 0.5); CommercialGlassOffice (-21.5, 0, 24.5) and CommercialWarehouse (-17.2, 0, 24.5) south-west facing the main street (yaw 180); a 4x3 garden grid (path + grass + fence + flowers) around the fountain at (0, 0, 2.333) north of the loop; and the court at (12, 0, 14) yaw 90 inside the east loop. The **basketball** is `scenes/world/basketball.tscn` (RigidBody3D from `assets/models/environment/Basketball2.glb`, sphere radius 0.14 m + PhysicsMaterial bounce 0.66 / friction 0.9, layer 1 mask 19, `scripts/world/basketball.gd`, group `kickable`, not `destructible`): walking into it at >= 0.4 m/s or a wheel slam punts it along the movement / facing direction via `kick(dir, strength)`; placed at (12.6, 0.3, 15.4). Verified headless: ball settles at y 0.272, manual kick moves 1.62 m in 20 frames, player walk kick moves 2.99 m; shard totals 12/8/8/4/3, slam on SkyscraperA leaves 4 of 12 standing with 8 debris. See `docs/asset-pipeline.md`.
- **Parking lot tile (static) + city fill.** `parking_lot` (`asset_parking_lot` in `tools/blender_make_assets.py` -> `assets/models/environment/created/parking_lot.glb`, 56 verts / 84 tris; `scenes/world/parking_lot.tscn`, StaticBody3D layer 1, collider top 0.12167) is a 3.3333 m ground tile: asphalt slab, 3 white-lined bays with concrete wheel stops on the north half, open lane on the south edge. Placed at x = -16.667 / -13.333 / -10.0, z = 5.667 in the west block (`ParkingLot1..3`), with 5 parked cars in bays (`CarSedanPark`, `CarHatchbackPark`, `CarTaxiPark`, `CarStationwagonPark`, `CarVanPark`) and parking meters + planters. The city ring was filled in `scenes/world/city.tscn` (text-level edit, 212 new nodes): 22 base buildings in back-to-back rows (SW north/south z 22.333/25.667, SE north/south, NE row z 5.667, inner rows x -3.333 / 3.333 / 6.667), 21 street cars, 22 traffic lights, 36 streetlights, benches/trash cans/hydrants/mailboxes/vending/planters/barriers/cones, 25 trees, 20 bushes, 15 flower clusters and 4 rocks; duplicate `TrafficlightA2` removed, `TrafficlightA` moved to the branch kerb, `Crate03`/`Crate04` moved to (-21.8, 28.6) / (-20.1, 28.6). Verified: top-down render, `destructibles=312 shards=2420 bad=0`, `CarTaxiPark` 12 -> 0 shards, debris cleared after 4.2 s, main render 35 frames clean.
- **Garden fits its block + fence + city polish (2026-12-15).** `ParkTerrain` is scaled X 1.3333 so the park fills the whole 13.333 x 10 m block (x -5..8.333, z -2.667..7.333) flush with the road kerbs; a wooden picket fence was added (`tools/build_garden_fence.gd` -> `scenes/world/created/garden_fence_panel.tscn` + `garden_fence_post.tscn`, 16 panels + 15 posts under the Park container, collision layer 1, gate gap at x 0.92..2.42 for the straight south path) and the park trees/bushes/deco were moved out into the side strips with 3 extra trees, 2 bushes and 5 extra deco pieces (no longer overlapping lamps/benches/path). City cleanup: duplicate `ParkingLot1..3` removed (user copies `ParkingLot`/`4`/`5` kept); second parking row added north (`ParkingLot6..8` at x -16.657/-13.361/-10.012, z 2.333, yaw 180) with 5 more cars (`Car*Park2`); `CarVanPark` y fixed 0.2014 -> 0.1792; `Ground/Veh_Van_Bakery` removed and `CityBush08` moved to (-18.9, 5.4); `BoxA`/`BoxB`/`Bush`/`Prop_Crates` moved out of BuildingH into the alley (x -3.85..-3.35, z 14.55..16.3); NE block filled with 4 more houses (HouseNE2/3 at (13.333/16.667, 2.333/-1.0) yaw 180) and nature `CityTree12`/`CityBush03`/`CityRock01`/`CityFlower05` moved to the east strip + `CityTree18` added. Verified: top-down render clean, fence ray probe (gate passes, fence/posts hit layer 1), main render 35 frames exit 0.

## Physics layers (already named in project settings)

| Layer | Name | Used for |
|---|---|---|
| 1 | World | ground, static city boxes, building base slabs |
| 2 | Players | character bodies |
| 3 | Damageable | players and breakables that take hits |
| 4 | Props | street furniture, cars |
| 5 | Destructible | building shard colliders (bit 16) |

## Audio buses

`Master — Music / SFX / Voice` in `default_bus_layout.tres`. Route everything through these from the start; adding buses later means re-checking every player.

## Audio (SFX)

`autoload/sfx.gd` (autoload `Sfx`) plays `res://assets/audio/sfx/<id>.wav`; a small
`FILES` map redirects ids whose source files keep the owner's original names
(`P2/…`, `T3/…` — see [assets/audio/CREDITS.md](assets/audio/CREDITS.md)). Missing
files warn once and are skipped, so the game runs with or without audio. Calls:

- `Sfx.play_2d(id, volume_db, pitch)` / `Sfx.play_ui(id, ...)` — pooled 2D players (8, `SFX`
  bus, play while paused). Every `BaseButton` in any scene gets `sfx_ui_click` automatically:
  future buttons via `SceneTree.node_added`, and buttons already present when the autoload
  boots (the main scene's title/lobby buttons) via a deferred tree sweep.
- `Sfx.play_at(id, world_pos, volume_db, pitch, unit_size, max_distance)` — one-shot
  `AudioStreamPlayer3D` (inverse distance, the active Camera3D is the listener, so
  panning follows the camera). Use **mono** files for 3D ids.
- `Sfx.play_on(node, id, ...)` — one-shot 3D attached to a node.

Hooked ids:

| id | where |
|---|---|
| `sfx_ui_click` | every `BaseButton` (automatic) |
| `sfx_ui_error` | `lobby_overlay.set_error` (invalid code, network error) |
| `sfx_countdown_tick`, `sfx_countdown_go` | PvP HUD countdown |
| `sfx_hit_marker` | PvP HUD hit confirmed (pitch up on kill) |
| `sfx_hit_flesh` | local player takes damage (single-hit file; 0.25 s throttle for normal hits, 0.60 s for small damage-over-time ticks such as the ring's 2.5/tick) |
| `sfx_shield_block` | cross shield blocks a hit (opponent and blocker side) |
| `sfx_death` | PvP HUD local death |
| `sfx_victory` / `sfx_defeat` | match-end screen: local winner / loser |
| `sfx_pickup_heal` | local player is healed by a health pack (+30) |
| `sfx_cyt_slam_impact` | Cyt ground slam, also mirrored remotely |
| `sfx_fulk_slam_impact` / `sfx_fulk_ult_slam` | Fulk normal slam / Fulk ult slam (separate 48 kHz clips; no alias) |
| `sfx_fulk_transform` | Fulk's Hulk ult starts (overlay turns green) |
| `sfx_fulk_ult_jump` | jumping while Fulk's ult is on (+9 dB; source clip is quiet) |
| `sfx_fulk_punch` | Fulk normal punch swing |
| `sfx_swing_light` | John Ma and Yoga's light throws (shared source) |
| `sfx_boatship_comb_throw` / `sfx_boatship_spin` | Boatship comb throw / ult spin slash |
| `sfx_boatship_cola` / `sfx_boatship_grow` | Boatship cola spill / ult giant comb grows |
| `sfx_cyt_domain_open` / `sfx_cyt_domain_close` | Cyt's domain dome opens (first physics tick, at its placed position) / ends |
| `sfx_kaho_boot` | Kaho spawns a spiderbot (Q / R spawn) |
| `sfx_paksum_zone` | Justsome's ZONE ult starts |
| `sfx_paksum_slap` | Justsome's envelope swing |
| `sfx_paksum_dash` / `sfx_paksum_ult_dash` | Justsome's Q dash / ult-enabled dash |
| `sfx_john_ult_cast` | John Ma ult activation (siren/choir) |
| `sfx_yoga_drink` / `sfx_vomit_splat` | Yoga beer drink / vomit puddle lands |
| `sfx_kaho_laser`, `sfx_kaho_boom` | Spike bot laser / Spiderbot explosion |
| `sfx_police_car_launch` | Cyt's police car spawns — one-shot 1.1 s whoop at the spawn point (3D at the **car**) |
| `sfx_police_siren` | looping 2.4 s hi-lo siren on an `AudioStreamPlayer3D` (`Siren`) child of the police car, so it follows the car in 3D (65 m range, attenuation low-pass, Doppler; fades out over 0.18 s at the finish) |
| `sfx_building_break` | one crash per 220 ms **across all buildings**, at -10 dB, so a multi-wall explosion does not stack; also plays on clients from the host `dmg` broadcast |
| `sfx_wood_break` | wooden destructibles (benches, crates, fences, trees/stumps/logs), classified by source scene; shares the 220 ms building-break throttle so it never overlaps `sfx_building_break` |
| `sfx_jump` / `sfx_land` | local body jump (non-Fulk-ult) / landing after a fall faster than 3 m/s (volume and pitch scale with impact); mirrored to other peers as `act` fx `jump` / `land` |
| `sfx_step_concrete_1..4` / `sfx_step_grass_1..4` | footsteps: distance-based stride (`scripts/characters/footsteps.gd`), concrete unless the floor collider is in group `grass_surface` (park terrain shards); 4 variants, no immediate repeat |
| `sfx_skill_ready` | local player's own Q/R cooldown reaches zero (not while dead or locked) |
| `sfx_stun` / `sfx_cola_blind` | local player gets stunned / steps in cola (once per status application) |
| `sfx_kill_confirm` | local player's hit killed an enemy (host path and `hc` client path) |
| `sfx_zone_warning` | BR ring starts a shrink step / enters sudden death: host plays locally and broadcasts `zn` to clients |
| `sfx_room_join` / `sfx_room_leave` | another peer joins / leaves the lobby room (roster diff in `NetSession`; joining/creating a room yourself is silent) |

The respawn cue was dropped (owner decision); there is no `sfx_respawn` id. Source
files were generated by the user for the earlier batches; the **SFX 02** batch (28 WAVs:
skills, movement, wood, lobby/zone feedback) is in `assets/audio/sfx/` at 48 kHz 16-bit
(mono for 3D ids, stereo for `zone_warning`, `skill_ready`, `kill_confirm`, `stun`,
`cola_blind`, `room_join`, `room_leave`). `tools/sfx_probe.gd` checks formats, mono,
short 0.84 s cola, the dedicated ult slam, the fence-wood-only-once rule, pool/3D playback,
both button-hook paths and the Music autoload (also part of the test gate).

## Audio (Music)

`autoload/music.gd` (autoload `Music`) owns three looping themes on the `Music` bus
(`-7 dB`): `menu` (`assets/audio/music/lobby.ogg`, title screen and lobby), `combat`
(`combat.mp3`, PvP countdown/active), `victory` (`victory.mp3`, end screen for the winner;
losers get silence). API: `Music.play_menu()`, `play_combat()`, `play_victory()`,
`stop_music()`. `GameMode` drives it: `_go_title` → menu, `_host_begin_match` and the
client entering countdown/active → combat, `_apply_match_end` → victory for the local
winner else stop. **John Ma's ult** plays its own ~10.75 s loop
(`assets/audio/sfx/P2/Johnma_Ult.wav`) over the combat theme, which is ducked to
`-15 dB` for the ult duration and restored when it ends (`Music.play_ult_theme("john",
ULT_TIME)` → `stop_ult_theme()`; the timer auto-stops it if the ult is interrupted).
Missing music files warn once and are skipped. `tools/sfx_probe.gd` section 6 covers
the theme switches, ducking and restore.

## Dev balance & releases (v1.1)

- **All tunables in one file**: `config/balance.json` (shipped in the pck via `export_presets.cfg` `include_filter = "config/*.json"`) is read by the `Balance` autoload (`autoload/balance.gd`; `num/integer/string/vec3/bool`, `apply_exports`, `apply_if_default`). Sections: `general.*` / `camera.*` (movement, jump, step, turn, mouse look, camera), `cyt.*` (incl. `ult_speed_mult`, `ult_twin_car_start_scale`, `ult_twin_car_min_angle_deg`, `special_cooldown`, `ult_cooldown`, slam), `john.*`, `kaho.*`, `paksum.*`, `fulk.*` (cooldowns, `ult_duration`, `ult_slam_cooldown`, punch/slam/ult-slam damage+radius), `yoga.*`, `boatship.*`, sub-blocks `cyt.police_car.*` (speed 34, travel 45, target size 3.8, hit radius, PvE damage), `kaho.robot.*`, `kaho.laser.*`, `john.cross.*`, `john.shield.*`, `yoga.beer.*`, `boatship.comb.*`, and the PvP table `pvp.damage.*` (`GameMode.pvp_damage`; every attack damage/radius in `WorldDamage.hit`/`local_sweep_hit` goes through these). Missing keys fall back to the script exports, so the file only needs rows you tune. Rig/projectile sub-blocks are read in their `_init`/`_ready`; controller numbers via `player_controller._apply_balance()` at `_ready`; `police_car.gd` and `spiderbot.gd` via `apply_exports`.
- **Dev panel (desktop debug only)**: `Balance.dev_allowed()` installs `scripts/dev/balance_panel.gd` only when not Web and (debug build or `--dev-balance` CLI arg); the Web export excludes `scripts/dev/*` and `ResourceLoader.exists` guards it, so shipped Web builds have no dev surface. **F9** toggles the table (while it is open the player's controls are blocked through the same `set_input_blocked(true)` switch the pause menu uses and the cursor is freed; the SceneTree is deliberately NOT paused — pausing froze the pointer inside the editor-embedded game window): edit a value → applies live (`Balance.changed`), **SAVE TO res://** writes `res://config/balance.json`; then just run the release one-liner — it commits & pushes any local changes for you.
- **Attack-area ground markers** (`scripts/characters/attack_area_indicator.gd`): every area attack shows a single soft red disc (ShaderMaterial, unshaded, no shadows/fog, tint `(1.0, 0.16, 0.10, 0.42)`, alpha fades from 30 % of the radius to the edge — no ring stroke or outline). The disc is projected onto the ground below (ray cast from the caster/centre down, mask = World + Destructible), so normal-attack rings stay on the ground while the character jumps; `spawn_following` follows the host's XZ and re-snaps every frame, `spawn_at` paints a fixed spot. Fulk's Hulk-ult marker is painted at the **landing point** (`dash target + facing * (0.5 + radius * 0.25)` — the same XZ as `ultimate_slam_effect`'s hit sphere) and travels over the network as the `p` payload of the `fulk_dash` action; without a target (remote fallback) it follows the flying body. Covers Fulk Q / LMB / ult, Cyt LMB, Paksum LMB / ult strafe, Boatship spin and Kaho bot landing; `tools/damage_area_probe.gd` verifies geometry, shader, materials, ground projection, Fulk ult landing spot (`RESULT failures=0 ALL PASS`, run with `--fixed-fps 60`).
- **Release one-liner**: edit `config/release.json` (`version`, `date`, `sections` → title screen **!** PATCH NOTES, `info_panel.gd` reads it at runtime, fallback constants in code) + code/balance; then run `powershell -NoProfile -ExecutionPolicy Bypass -File tools\release_web.ps1` → auto-commits & pushes any local changes on main (`Balance/release update vX.Y.Z`), syncs `project.godot` `config/version`, exports Web (temporarily disabling the editor-only Godot MCP bridge, restoring it after), copies `export/web` into the `gh-pages` worktree, commits `Web build: vX.Y.Z ...` and pushes; prints the live URL and shipped pck/wasm sizes. `-SkipExport` / `-SkipPush` / `-AllowDirty` are available for partial runs. **Bash twin (Git Bash / Linux / macOS)**: `bash tools/release_web.sh` (or the root wrapper `bash release.sh`) does the same with `--backend github|cloudflare|both`, `--skip-export`, `--skip-push`, `--allow-dirty`, `--godot <path>` (`-Backend cloudflare` / `-SkipExport` style flags are accepted too); for Cloudflare it prefers the newest fnm-managed Node (wrangler 4 needs Node >= 22.19). **Default target is GitHub Pages only**: do not publish to Cloudflare (or both) unless the user explicitly asks for Cloudflare. Double-click launchers at the repo root: `release.cmd` (GitHub Pages only), `release_cf.cmd` (Cloudflare Worker + R2 only), `release_both.cmd` (both) — they call the PowerShell script and pause at the end.
- **Hosting backends (`-Backend github|cloudflare|both`, default `github`)**: the Web build (index.pck ~55 MB since the 2026-12-20 texture slimming — was ~92 MB —, index.wasm ~32 MB) is larger than Cloudflare's 25 MiB per-file limit for Workers static assets / Pages, so the Cloudflare path streams every file from an R2 bucket through a tiny Worker (`server/web/`: worker `novaha-web`, bucket `novaha-web`, `wrangler.toml` + `src/index.js` — Range/206, ETag/304 revalidation, `application/wasm`, no-cache + a revision stamp on `/` so a new build goes live immediately, `*_debug.*`/`*.map`/`.import` blocked; live at https://novaha-web.novaha.workers.dev/ — deployed 2026-12-19, Worker version `adf0e60f-3a0e-44f0-a41b-694d0364b2ec`, R2 bucket `novaha-web`, 9 files / index.pck 91,729,760 B + index.wasm 32,012,415 B; live checks: `/` 200, HEAD sizes match, `Range` -> 206 `bytes 0-15/91729760`, `If-None-Match` -> 304, `/nope` and `index_debug.html` -> 404). One-time setup: `wrangler login` + enable R2 on the Cloudflare account (dashboard → R2 Object Storage → Enable; the free 10 GB tier asks for billing info). Then `-Backend cloudflare` uploads every built file to R2 (`r2 object put --remote`) and runs `wrangler deploy`; `-Backend both` does GitHub Pages first, then Cloudflare. Until R2 is enabled the R2 step stops with Cloudflare error 10042.

## Repo hygiene

- `.gitignore` keeps `.godot/` (editor cache and import artefacts, all regenerable) and export output out of the repo. Nothing Godot writes on its own should ever show up in `git status`.
- `.gitattributes` marks `.glb`, textures and audio as `binary`. This matters: the default `* text=auto` makes git treat a `.glb` as text and rewrite its line endings on checkout, which silently corrupts the model. Text formats are pinned to LF.
- `.import` files are **committed on purpose** — they are import *settings* (including the root-motion fix below), not cached artefacts.

## Status

- [x] Project skeleton, layers, buses
- [x] City block (`scenes/world/city.tscn`) + Cyt controller
- [x] Root motion stripped and the run cycle loop-closed, both at import
- [x] Police-car special + action gestures (normal attacks no longer root; Cyt ult gesture short + non-rooting)
- [x] 7-character roster (on9 man / John Ma / wong gau / justsome / Fulk / Yoga / Boatship): top-right roster HUD; 1–7 switch only in solo training (character select is hidden in multiplayer rooms); on9 man domain expansion ult (physical dome wall since 2026-12-19); John Ma T-pose rig (cross-throw attack, 5 s cross-shield special, 10 s flight ult); justsome procedural run/attack/envelope, ear-dash special, 10 s ZONE snake-strafe ult; Fulk ground slam / 5 s Hulk; wong gau laser + spider robot (explosion only, no dash damage); Yoga beer drink / drunken stagger; Boatship comb throw / cola cup / 10 s giant comb
- [x] Building Set imported as breakable scenes (A–H, scenes already at final small size 5/3, city instances root scale 1, layered floor slabs)
- [x] Host-authoritative netcode (WebSocket room relay + host-authoritative `GameMode`/`NetGame`; Web export can't use ENet)
- [x] v1.0 launch audit — critical / potential findings: `docs/v1-launch-audit.md`
- [x] Destructible buildings (pre-fractured in Blender, shattered by slam / police car at runtime)
- [x] Breakable kit cars (5) + StreetProps set 1 (13) + StreetProps set 2 (28) + Ultimate Nature/Park set (30 + 6 breakable cozy pieces + breakable garden fence) + created set (towers/shops/court) — roads stay static for now; old forest scenes removed 2026-12-15

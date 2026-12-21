# NovaHa — Multiplayer Plan (casual 1v1 → 2–4 players, web-friendly, no paid server)

> Note: the test harnesses mentioned below (`tools/...`) live in the private development workspace and are not included in this repository.


Status: **room/lobby layer implemented** (section 7, 2026-12-16). Combat sync / GameMode / match flow still plan only. Written 2026-12-15.

## 0. Goals & constraints

- 2–4 friends (start with **1v1**), fun/troll first, content-friendly — no ranked, no anti-cheat.
- **Zero running cost.** No 24/7 server. One player's device is the authority (host).
- **Web click-to-play** is the target distribution (link on itch.io / Cloudflare Pages), desktop build is the fallback and the easiest test path.
- Cross-country, latency tolerance ~100–200 ms. No lockstep determinism — replicate *events* and *state*, not physics frames.
- Test path: tomorrow 2 laptops on LAN → later cross-internet → finally browser ↔ browser.

## 1. Topology: host-authoritative P2P

One player is the **host (host-authoritative)**. The host runs the real game state:

- player HP, cooldowns, action timers, match/score state
- which destructible shards break, collapse chains, debris seeds
- entities with gameplay effect (Kaho robots / lasers / boom, John crosses / shield, Paksum dash/ZONE, Cyt domain, Fulk cracks, police car, basketball)

Everything else is a view + input:

- Each client drives **its own character's movement locally** (CharacterBody3D, Jolt) and sends transform/velocity/animation at ~20 Hz. Remote copies are simulated proxies interpolated between updates (optional gentle correction if they drift > ~0.5 m). This hides latency for the mover and is plenty for a fun game.
- Clients send **action requests** for combat (`request_attack/special/ult(aim_origin, aim_dir)`), the host validates (cooldown, alive, state) and broadcasts **result events** (attack start with params, hit confirm, damage, spawn entity, break shard, round state). Clients render the same visuals locally from those events.
- Randomness is made network-safe: every break/boom/debris event carries a seed (or event id); `rand_from_seed(seed)` on every peer → same look, no sync traffic.
- No host migration in v1: if the host leaves, the match ends.

## 2. Transport per distribution

| target | transport | needs server? | cost |
|---|---|---|---|
| Desktop, same LAN (tomorrow's test) | `ENetMultiplayerPeer` (UDP), direct IP:7777 | no | 0 |
| Desktop, cross-country | ENet to host IP (port-forward/UPnP) or free UDP tunnel (playit.gg) | no | 0 |
| Desktop + Web mixed / Web all-play easy path | **WebSocket relay** (Godot `WebSocketMultiplayerPeer`; small WS server that routes messages between peers, host = one player) | one tiny WS relay | ~0 on free Cloudflare Worker + Durable Objects (free plan has daily request/GB-second quotas plenty for a few friends); own VM ~$5/mo only if later public |
| Web ↔ Web true P2P | **WebRTC data channels** via Godot `WebRTCPeerConnection` (host browser ↔ client browser); signaling + room code through the same free Worker (SDP/ICE exchange only), STUN = free public Google STUN, TURN only for strict/symmetric NAT (free tiers exist, small quota) | signaling only (not a game server) | ~0 |

Key facts:

- Browsers cannot do raw UDP/ENet. A browser can be a WebRTC peer or a WebSocket client; a browser cannot itself host a WS/ENet server. So:
  - **all-web P2P** = WebRTC directly between two browsers (best click-to-play UX, no relay traffic after connect) — needs signaling + maybe TURN.
  - **cross play desktop↔web / zero-P2P-risk** = WebSocket relay server (host authority still lives in one player's client; the relay just forwards RPCs).
- Recommendation: build against a thin `NetSession` autoload (`host() / join(addr) / send_input() / rpc_*`) with **ENet** for desktop dev, then add a **WebSocket relay** (same protocol, cross-platform, cheapest to reason about), and optionally WebRTC P2P afterward as an optimization.
- Godot 4.8 WebRTC must be verified with a 1-hour spike (WebRTCPeerConnection exists in web export; if `WebRTCMultiplayerPeer` is missing in 4.8, use a thin custom `MultiplayerPeer` over data channels, or just go with the WS relay).

## 3. Code changes needed (what exists today → what multi-player needs)

Current state: single-player only in `scripts/characters/player_controller.gd` (~1400 lines, owns movement, cursor aim, all 6 characters' abilities, cooldown HUD). Damage to the city is a direct local call `get_tree().call_group("destructible", "damage_at", center, radius, damage)`. `fractured_building.gd` breaks shards with local random debris. No HP, death, respawn, match state, or persistence anywhere.

### 3.1 Net-boundary prep (do first, single-player still works)
- `autoload/NetSession.gd`: host/join, peer list, `is_host()`, `my_id()`, input + event send/receive, all RPC entry points.
- `autoload/NetCombat.gd`: the **only** road to damage:
  - `world_damage(center, radius, damage, source_id)` → host applies to destructibles; clients never call `fractured_building.damage_at` directly.
  - `hurt_players(center, radius, damage, knockback, attacker_id)` → host-only.
- `PlayerStats` (on player): `player_id, display_name, hp (max 100), alive, respawn_at, kills, deaths, damage_dealt, character_id`.
- Centralize character abilities: keep the pose/sim logic in the rig scripts, but every "effect" becomes an event (`attack_started`, `hit_sphere`, `spawn_entity`, `damage_tick`) so the host can run it for real and clients can replay it as visuals.
- `fractured_building.gd`: add stable shard index, **seeded** debris velocities (`_spawn_debris(shard, impact, seed)`), and `break_shards(old_standing, new_standing, seed)` applied from events; collapse chain stays host-side.
- `basketball.gd`: host-owned simulation; clients send kick impulses; transforms replicated ~20 Hz with interpolation.

### 3.2 Combat rules
- Hurtbox = existing capsule (r 0.35, h 1.75), plus per-ability shapes on the host:
  - Fulk punch/slam → sphere at impact point (special r≈3.5, ult slam r≈5.5 sphere as already built);
  - Cyt wheel slam → sphere; Cyt domain → trap zone (host clamps everyone inside);
  - John cross throw → projectile capsule/ray; shield → rotating crosses with timed hits;
  - Kaho robots/laser/boom → host moves bots, beams are instant rays, boom sphere;
  - Paksum letter → melee cone/box; dash → sweep; ZONE strafe → periodic sphere ticks + destroys objects;
  - Fulk ult dash → sweep from start to cursor ground point, final sphere.
- Friendly fire: 1v1 always on; for 2v2+ add `team_id` and skip teammates (option `friendly_fire`).
- Death: hp ≤ 0 → `died` event, 3 s respawn (invulnerable 1 s), reset cooldowns, spawn at a point away from other players.
- Destroying the ground/objects killing players: only combat damage counts; falling off the map = death (later).

### 3.3 Win/lose (new `GameMode`)
- States: `Lobby → Countdown → Round → RoundEnd → MatchEnd → Lobby`.
- Modes v1: **Deathmatch** — first to 5 kills or 3-minute timer (most kills wins). Rounds best-of-3 for content-friendly pacing.
- Host owns the state machine; broadcasts state + timers; clients render lobby (6 characters, ready button), countdown, scoreboard, kill feed, winner banner, rematch vote.
- Disconnect: player removed, others get a notice; if host disconnects → match ends.
- Round reset: clear debris/projectiles/active zones, reset balls & crate positions (store initial transforms of movable props), reset cooldown HUDs.

### 3.4 Persistence (no backend in v1)
- `user://settings.cfg` (ConfigFile): volume, mouse sensitivity, key binds.
- `user://profile.json`: player name, last character, stats (wins/losses/kills/deaths per character), match history (host-side only).
- On Web: `user://` maps to IndexedDB → persists in the browser automatically (cleared only if the user wipes site data). No server needed.
- Optional later: free-tier cloud (Cloudflare Worker + D1/KV, Supabase) for global leaderboards — out of scope now.
- Room codes: desktop uses IP:port; web uses a 6-char room code (host creates → code → friend types it → signaling exchanges SDP/ICE).

### 3.5 Web build details
- Install export templates (not on the machine yet): Editor → Manage Export Templates → Download (~1 GB).
- Preset: Web, Compatibility renderer (already used), Thread Support **off** unless hosting on a platform that sends COOP/COEP headers (itch.io does, Cloudflare Pages can via `_headers`; GitHub Pages does not).
- Project total 213.8 MB (assets 60.7 MB) — add `dev-notes/`, `tools/`, unused sources to export exclude filters; show a loading bar on first load.
- CANNOT run from `file://` — use a local HTTP server or itch.io.
- WebRTC needs HTTPS (itch.io/Cloudflare Pages are HTTPS) and a user gesture for audio + mouse lock → "Click to play" button doubles as that.
- Mixed desktop↔web matches need the WS relay (different transports otherwise).

## 4. Work plan (order, rough effort)

**Phase 0 — Prep (before/with last character)**
- 6th character (already planned), then net-prep refactors: `NetSession` + `NetCombat` + `PlayerStats` + `GameMode` state machine + seeded destruction, all still single-player. Verify with existing probes; main scene smoke clean.
- Effort: 1–2 days.

**Phase 1 — LAN prototype (desktop ENet)**
- Autoload NetSession, main menu "Host / Join (IP)" + lobby with character select (existing HUD shows chars 1–6), spawn one player node per peer (`player_<peer_id>`), movement + animation state sync (~20 Hz), remote interpolation.
- Test on 2 laptops on the same Wi-Fi (host firewall allow UDP 7777).
- Effort: 1–2 days.

**Phase 2 — Combat & destruction authority (the big one)**
- Action-request RPCs for all 6 characters; host validates and runs effects; hit detection on players & world; damage/death/respawn; event broadcast (attack start params, hit, break shard, spawn/despawn entity, seeded debris); basketball sync; round-reset cleanup.
- Effort: 2–3 days (do 1 character at a time, starting with Fulk & John melee/throw, then projectiles & zones; add a debug "infinite HP" test mode).

**Phase 3 — Match flow & HUD**
- Lobby ready, rounds, scoreboard, kill feed, winner/rematch, disconnect handling, settings/profile persistence.
- Effort: 1–2 days.

**Phase 4 — Web export + relay/P2P**
- Export templates, web build, local server test; WebRTC spike (1 hour) → decide WebRTC P2P vs WS relay; room code + signaling Worker (free); test browser ↔ browser; test cross-country with friend.
- Effort: 1–2 days + friend testing.

**Phase 5 — Polish**: latency smoothing, rejoin, sounds, emotes, spectator, more modes (2v2, "destroy the city" score, hide & seek etc. — troll-game friendly).

## 5. Risks / unknowns
- WebRTC API support in Godot 4.8 web export — verify early; WS relay is the safe fallback.
- Strict/symmetric NAT (mobile hotspot, some ISPs) breaks direct WebRTC → TURN (free quota) or WS relay.
- Web single-threaded performance: city has many destructibles/shaders; measure FPS in browser early; consider reducing shadow quality / disabling debris counts on Web via quality setting.
- Web first load size (≈30–80 MB); loading screen needed; test on the friend's connection.
- Pointer lock & audio gesture requirements in browsers.
- Host authority correctness: every ability currently calls world damage directly — all must be routed through NetCombat; do it before adding network code so single-player stays testable.

## 6. What we will NOT need
- No dedicated 24/7 game server, no matchmaking service, no database server, no paid hosting, for 1v1–2v2 with a friend.
- Paid cost only appears if we later want: public random matchmaking, hundreds of concurrent players, or 24/7 ranked persistence — then a small VPS (~$5/mo) or Cloudflare paid tier.

## 7. Implemented: room server v1 (WebSocket lobby + relay) — 2026-12-16

Files: `scripts/net/room_server.gd`, `scenes/net/room_server.tscn`, `autoload/NetSession.gd` (registered as autoload in `project.godot`). Headless probe: `tools/_netprobe.gd` (server + 4 clients) and `tools/_uinet.tscn` (title-screen lobby → main scene) — both `ALL PASS`.

Run the room server (desktop / laptop, NOT in the browser):
```
godot --headless --path . res://scenes/net/room_server.tscn -- --port=7777
```
`--bind=` / env `NOVAHA_PORT` also work. It prints `[room_server] listening ws://0.0.0.0:7777 ...`.

Client side (`NetSession` autoload) — server URL resolution order:
1. env `NOVAHA_SERVER` (desktop) or web page query `?server=ws(s)://host:port` (e.g. `https://faha0401.github.io/NovaHa/?server=wss://my-tunnel.example.com`)
2. project setting `network/server_url` (optional)
3. default `ws://127.0.0.1:7777`

What already works end-to-end (no UI files edited — NetSession hooks the existing `title_screen.get_lobby_overlay()` handoff API from Antigravity):
- **CREATE ROOM**: title screen → `create_room_requested` → host room created on server, 6-char code returned, waiting room shows `ROOM: CODE`, HOSTING • n/6 PLAYERS, live player list (`name [HOST] / char / READY|WAIT`), 6-char picker updates the server (`char`).
- **JOIN ROOM**: join panel polls the default server for open rooms (`set_available_rooms`), clicking a room or typing a **6-char code** joins; typing **`IP:port`** connects to that server directly and joins its only open room (no code needed); a full `ws(s)://host:port/CODE` URL also works.
- **READY toggle**, character swap, **LEAVE ROOM**, host-only **START GAME** (server checks all players ready; rejects non-host with a clear error).
- **START**: server broadcasts `{t:"started", room}` → both clients change scene to `scenes/main.tscn`, the lobby-selected character is applied to `Player.select_character(...)`, spawns are spread by roster index (host at the default spot, others ±2.2 m steps along X). **The lobby preview character** (selected via the 6-character picker in the waiting room / the title screen's character) is what spawns — the server only sees the `char` field on create/join/char messages.
- **Host leaving / disconnecting** closes the room and sends the remaining members `{t:"room_closed", reason, name}` — their client shows a **ROOM MASTER LEFT** popup ("Room master <name> just left. The room has been closed.") and returns to the title screen through the loading screen; a guest leaving keeps the room open for the host and the others. When a match ends, the host sends `{t:"ended"}` so the room becomes an ended room (`ended=true`, `started=true`, hidden from the list, new joins rejected); **v1.3**: the host's end-screen **REMATCH** (`request_rematch()`) sends `{t:"rematch"}`, resets everyone to the waiting room (all ready) and relists the room; a guest's **RETURN TO ROOM** (`return_to_room()`) goes through the loading screen to the ended waiting room and waits for the host; **RETURN TO MENU** leaves. **Rejoin (v1.3):** a non-host who disconnects keeps a seat for **30 s** (`REJOIN_WINDOW`); on join the server hands out a reconnect `token`, and the client auto-rejoins with the same peer id / stats inside the window (`rejoin_probe`). Host disconnect/leave still disbands immediately (no migration). Bad code/full/ended/started/not-ready errors surface via `set_error`.
- **In-game packet relay** is ready: `NetSession.send_game({...})` on the host (or any member) forwards `{t:"game", from, d}` to the other room members via signal `game_message(from_id, data)` only after the match has started.

Server protocol (JSON text over WebSocket, 1 object per message):
- client → `{t:"create", name, char}`, `{t:"join", code, name, char}` (empty code = the only open room), `{t:"leave"}`, `{t:"ready", ready}`, `{t:"char", char}`, `{t:"start"}`, `{t:"list"}`, `{t:"game", d}`, `{t:"ping"}`, `{t:"rematch"}` (host), `{t:"rejoin", token}` (v1.3)
- server → `{t:"welcome", id, ver}`, `{t:"room", room}` (members only), `{t:"token", token}` (reconnect token), `{t:"rooms", rooms}` (lobby clients), `{t:"started", room}`, `{t:"left", reason}`, `{t:"error", message}`, `{t:"game", from, d}`
- `room = {code, host, started, ended, max, players:[{id, name, char, host, ready}]}`; 6 players max, 16-char names, chars limited to cyt/john/kaho/paksum/fulk/yoga/boatship. Seats (30 s reconnect window for non-hosts) are persisted in the Worker Durable Object storage; the local `room_server.gd` mirrors the same protocol.

Implemented since 2026-12-16 (supersedes the original "Not yet" list): in-game spawning of remote player copies, position sync, host-authoritative combat (`NetGame`/`GameMode`), HP/death/respawn/scoreboard, public hosted `wss://` room server (Cloudflare Worker). Still open: rejoin, shard state sync for late joiners. Deployment note (unchanged): the web page needs `wss://` — local `ws://127.0.0.1:7777` works only when both the web build and server run on the same machine via http/localhost; for two browsers over the internet put the room server behind a TLS tunnel, e.g. `cloudflared tunnel --url http://127.0.0.1:7777`, and open `...?server=wss://<tunnel-host>`.

Local test recipe (2 bots / 2 tabs):
- Desktop: run server + 2 game instances (`--path .` twice).
- Web build: serve `export/web` (`python -m http.server 8800 -d export/web`), run server, open `http://127.0.0.1:8800/` (and `?server=ws://127.0.0.1:7777` optional) in 2 browser tabs.
- Hosted https page: needs `?server=wss://...` pointing to a TLS-exposed room server.

### 7.1 Testing on several devices (same Wi-Fi) — one command

`"Could not connect to server"` on CREATE ROOM is expected when no room server is
running at the target URL (`ws://127.0.0.1:7777` by default): the GitHub Pages
build is static and cannot host a server. Start the helper on the laptop that
will be the host machine:

```
powershell -ExecutionPolicy Bypass -File tools\host_multiplayer.ps1
```

It starts `room_server.tscn` (binds `0.0.0.0:7777`) and `python -m http.server`
for `export/web` (binds `0.0.0.0:8800`), detects the LAN IPv4 and prints:
- this laptop (browser): `http://127.0.0.1:8800/?server=ws://127.0.0.1:7777`
- other devices (browser, same Wi-Fi): `http://<LAN-IP>:8800/?server=ws://<LAN-IP>:7777`
- desktop clients: `NOVAHA_SERVER=ws://<LAN-IP>:7777` in the environment before launching.
Options: `-Port 7777 -WebPort 8800 -NoWeb -Godot <exe path>`; Ctrl+C stops both servers.
Notes: the room server listens on all interfaces (`--bind=` to restrict); Windows
Firewall may need to allow Godot and Python (private network) on first run; the
page must be loaded over `http://` for LAN `ws://` (an https page blocks plain
`ws://` — use a `wss://` tunnel there). The served page picks the server from
`?server=` (`WebSocket` in the browser), so no rebuild is needed to switch hosts.

### 7.2 Internet play (any network, GitHub Pages page) — Cloudflare Quick Tunnel

`tools\host_multiplayer_public.ps1` is the hosted-page test path (Phase A):
it reuses/starts the same room server on `127.0.0.1:7777`, opens a free
Cloudflare Quick Tunnel to `http://127.0.0.1:7777` (no account, no router
port-forwarding), waits for the tunnel to register, and prints one shareable
link:

```
https://faha0401.github.io/NovaHa/?server=wss://<random>.trycloudflare.com
```

The host opens the same link and picks CREATE ROOM; friends on any network
open it and JOIN ROOM (room list or 6-char code), READY, host START. Same
Wi-Fi also works; no LAN URL needed. Requirements/notes:
- `tools\bin\cloudflared.exe` (downloaded once on first run; gitignored).
  Override with `-Tunnel <path>` or `-Godot <exe>`.
- Quick Tunnel hostnames change every run and the tunnel lives only while the
  host script window is open (Ctrl+C stops tunnel + room server if it started it).
- Cloudflare rate-limits Quick Tunnel creation from shared IPs (HTTP 429);
  the script retries up to 3 times with a 15 s pause, then asks you to wait.
- Verified: probe created a room over `wss://*.trycloudflare.com` through the
  script (`ALL PASS`, 0 stderr).
- Permanent alternative (later): a Cloudflare account + named tunnel or a
  Worker/Durable-Object relay on a custom domain gives a stable `wss://` URL
  without a host machine terminal.

## 8. In-game avatar sync (v1 — landed 2026-12-16)

Scope: when a room starts (`NetSession.game_started`), every client shows the *other*
players as moving, character-swapping avatars. Single-player play is unchanged
(`NetGame` stays idle outside a started room).

- **`scripts/net/net_game.gd`** (node `NetGame` under the `Main` root of
  `scenes/main.tscn`): binds to the `NetSession` autoload.
  - Sends at 15 Hz: `send_game({"k": "p", "p": [x, y, z], "y": yaw, "s": horizontal speed, "c": character_id})`
    from the local `Player` (`_char_id`, `Visual.rotation.y`).
  - Reads incoming `game_message(from_id, data)`: creates the avatar on first packet
    (or from the room roster when `room_updated` arrives) and feeds `apply_state`.
  - Roster sync: avatars spawn at `SPAWN_ORIGIN + ±SPAWN_OFFSET_X * slot` (same
    layout as `NetSession`'s local spawn offsets), are named after the roster,
    are rebuilt when a player switches character, and are removed when a player
    leaves the room or the local client leaves.
  - Signals/getters for UI: `remote_avatar_spawned(peer_id, node)`,
    `remote_avatar_removed(peer_id)`, `get_avatar(peer_id)`, `avatar_count()`,
    `is_running()`.
- **`scripts/characters/remote_player.gd`**: non-playable avatar node. Builds the same
  model pipeline as the local player (glb under `Visual/Model`, scale 1.75, yaw π,
  character rigs `JohnRig/PaksumRig/FulkRig/KahoRig/YogaRig`, or Cyt's
  `AnimationPlayer` with the run clip + generated idle). Position/yaw are smoothed
  with an exponential lerp (`1 - exp(-14*dt)` / `1 - exp(-16*dt)`); rigs get the
  remote speed through `set_speed` when they support it (Cyt animation speed_scale).
- **Landed since 2026-12-16**: host-authoritative combat/health/score sync,
  projectile relay, remote attack/ult animation playback (`NetGame` fx),
  per-client position smoothing (reconciled drequest flow). Still open:
  server-side authority/validation (server still purely relays; the host
  validates client requests — see `docs/v1-launch-audit.md`), tick clock,
  remote name tags.
- **Verification**: headless probe with a local `room_server` + two `NetSession`
  instances and two fake `Main` root scenes — checked room start gating, spawn
  offsets, 15 Hz position/yaw/speed following (0.00 error after settle), mid-game
  character switch, and leave cleanup. Re-run when the protocol changes.

## 9. Desync-prevention prototype (authoritative host) — 2026-12-16

Smoothness (interpolation, prediction, lag compensation) is intentionally absent
in the original prototype; a first smoothness + flood-control pass landed in §9.1.

- **`scripts/net/net_game.gd`** serves as the authority (it adds itself to
  group `net_game`). While a started room is active:
  - **Host → all** (20 Hz, `send_game`):
    `{k:"s", t:tick, p:[{i:id, p:[x,y,z], y:yaw, s:speed, c:char, q:ack, x:rejected}, ...]}`.
    The host copies its own player and each client's last accepted report into
    `_auth` (id → `{p,y,s,c}`), bumps `tick`, and re-applies the authoritative
    state to its own remote avatars. `q` is the client's report seq being
    acknowledged; `x` = 1 marks that report as rejected.
  - **Client → host** (20 Hz, targeted `rtc` relay, monotonic seq):
    `{k:"r", q:seq, p:[x,y,z], y:yaw, s:speed, c:char}`.
  - **World damage is host-authoritative via `WorldDamage`**:
    `scripts/world/world_damage.gd` (`WorldDamage.hit(source, center, radius, damage)`
    / `WorldDamage.apply(tree, center, radius, damage)`). Every damage source
    (beer can, cross shield, Kaho laser, robots, Fulk slam, Paksum swing,
    police car, throw cross, vomit, player slam) calls `WorldDamage.hit()` —
    ONE network message per logical hit instead of `call_group("destructible")`
    on every destructible (the old path sent ~328 `dreq` per frame per
    projectile, which flooded the relay). `NetGame.submit_world_damage` returns
    true when the network owns the hit; host applies once (`apply_damage` on
    every `destructible`) and broadcasts `{k:"dmg", c:[x,y,z], r:radius, d:damage}`
    only when at least one shard broke; clients send `{k:"dreq", c, r, d}`
    throttled to one per `DREQ_INTERVAL_MS` (40 ms) and only apply the host's
    `dmg` broadcast.
  - `fractured_building.damage_at()` is local-only again (probes/tools);
    `apply_damage()` returns the number of shards broken.
  - **Consistency rules**: snapshots with `tick <= last tick` are dropped; reports
    with `seq <= last seq` are dropped; a report that jumps more than
    `MAX_REPORT_STEP` (60 m) from the last accepted position is rejected up to
    `MAX_CONSECUTIVE_REJECTS` (5) times before being accepted as a legitimate
    teleport; remote avatars are rendered at `clock - INTERP_DELAY` (0.10 s)
    between snapshots (`RemotePlayer._interpolate`, 24-snapshot buffer, snaps
    beyond `SNAP_DISTANCE` 4 m); the local player reconciles against the
    position it reported at the acknowledged seq (`ack`), snapping only when the
    host agrees the diverge is real (more than `RECONCILE_DISTANCE` 1.5 m) and
    never on plain host echoes.
  - Diagnostics: `desync_stats() -> {reconciles, last_error, dropped, tick, dreq, dmg_sent, dmg_received}`.
  - Since 2026-12-16: combat/HP/score landed; host applies client hit requests
    (`hreq`) and host-side validation clamps (2026-12-19 v1.0 criticals — see
    `docs/v1-launch-audit.md`). Still open: shard state sync for late joiners,
    ping/clock sync.
- **Relay**: both `scripts/net/room_server.gd` and the Cloudflare Worker
  (`server/worker/src/index.js`) forward `rtc` messages only between two
  connected members of a STARTED room (clients use it for reports/drequests;
  the Worker/room server also powers WebRTC signaling for Plan A later).
- **Two-process probe**: `tools/desync_probe.gd` run once per peer against a
  local room server (`godot --headless --path . res://scenes/net/room_server.tscn`):
  - host: `godot --headless --path . --script tools/desync_probe.gd -- --role=host --out=%TEMP%\ds\host.json --code=%TEMP%\ds\code.txt`
  - client: same with `--role=client` and the same `--code` path.
  - Each process instantiates a real `building_A.tscn` + fake player + NetGame,
    moves, teleports, and (since §9.1) runs a "storm" of 36 `WorldDamage.hit`
    calls (≈1.2 s of simulated projectile fire).
  - Checked: host sees client at the last reported position; client sees host at
    the last snapshot; a 100 m local teleport snaps the client back with
    `reconciles >= 1` (`last_error ≈ 115`); one host hit + one client storm
    leave both replicas equal (18 → 0 shards) with `dreq: 20`, `dmg_sent: 1`,
    `dmg_received: 1` (old code: 36 × 328 ≈ 11,808 requests); zero stderr.
    Re-run after protocol changes.

### 9.1 Smoothness / spawn-lag pass (2026-12-16)

Problem reported in real 1v1 over the Worker relay: "PPT", movement ok but
spawning projectiles freezes both sides; client did not lag when the host left.
Cause: `call_group("destructible", "damage_at", ...)` per projectile per physics
frame -> every one of 328 destructibles called
`NetGame.submit_world_damage` -> client sent hundreds of `dreq` per frame and
the host broadcast hundreds of `dmg` per frame (each broadcast re-iterating all
destructibles on every peer). Also the first snapshot version snapped local
players on every host echo (movement felt rubber-banded).

Fix:
- Single `WorldDamage.hit()` dispatch (one `submit` / one `dreq` / one `dmg`
  per hit), client `dreq` throttled to 40 ms, `dmg` only when something broke.
- `RemotePlayer` snapshot interpolation with render delay + teleport snap.
- `NetGame` ack-based reconciliation (no snap on echoes; only on real
  divergence), `MAX_CONSECUTIVE_REJECTS` flag in snapshot (`x`), history for
  acknowledged positions.
- `fractured_building._spawn_debris`: convex-hull collider replaced by a cheap
  `BoxShape3D` from the shard AABB and debris casts no shadow (spawn cost).
- Probes: `tools/_planA_probe.gd` (routing + interpolation unit checks, ALL
  PASS) and the two-process probe above (storm dreq 20 for 36 hits).

---

## 10. PvP match layer (Phase 2, 2026-12-16)

`scripts/net/game_mode.gd` (node `GameMode` in `main.tscn`, group `game_mode`)
runs host-authoritatively over the existing room relay (`send_game`). Protocol
(`k` field of the game message):

- host → all `gm`: periodic (10 Hz) state `{k:"gm", st, l, md, t, z:[cx,cy,cz,r,shrink_left], p:[[id,hp,alive,kills,deaths,stun_left,prot_left,respawn_left]...], pk:[0/1...]}` (`l` = local sender id, `md` = mode, `t` = match time).
- client → host `hreq` (hit request: center, radius, damage, weapon), `lreq` (laser), `sreq` (stun puddle), `shreq` (shield block report).
- host → all: `kf` (kill feed), `sp` (respawn `{id,pos,prot}`), `sh` (`{id,n}` crosses left), `pk` (pickup taken `{i,by}`), `end` (result).

Modes: `br` (15 s grace, shrink schedule in `ZONE_STEPS`, 10 HP/s outside, one
life, last alive wins) and `brawl` (15 kills or 300 s, 3 s respawn + 2 s
protection; tie-break kills desc, deaths asc). All players start at 100 HP; 6
health packs (+30, 20 s respawn); normal attacks deal 5 PvP damage, specials and
ults use `PVP_DAMAGE` (see `docs/pvp-spec.md`). John shield blocks player hits
and loses one cross (`cross_shield.consume_one`); Fulk slams shake every
player's camera via `add_camera_shake` group call; Paksum ZONE strafe does not
hit players. Countdown locks controls and abilities (not look). Dead local
player hides + spectates the first alive peer via `pvp_camera_follow`; in brawl
the "sp" message respawns at a random safe spawn point.

Room mode: `NetSession.set_mode("br"|"brawl")` (host, before START) sends
`{t:"mode"}`; the room wire carries `mode` (room_server + Worker, both updated
and the Worker redeployed 2026-12-16). `room_mode()` falls back to
`selected_mode` with older relays.

Tests: `tools/pvp_probe.gd` (run two copies with `--role=host|client
--mode=br|brawl|brzone --code=<file> --out=<json>`; start a local room server
`godot --headless --path . res://scenes/net/room_server.tscn -- --port=17777`
and set `NOVAHA_SERVER=ws://127.0.0.1:17777`). All checks pass locally and for
brawl through `wss://novaha-room-server.novaha.workers.dev`.

Known gaps: UI (HP bar, kill feed, timer, zone indicator, death overlay,
scoreboard, match-end screen, lobby mode picker) is Antigravity's to wire from
the GameMode signals; rematch flow not built yet; a disconnected/dead peer is
left dead in BR (no artificial kill credit).

### 10.1 v1.3 match flow & balance pass (2026-12-21)

- **End screen (pvp_hud):** host in a room gets `REMATCH` + `RETURN TO MENU`;
  guests get `RETURN TO ROOM` + `RETURN TO MENU`; solo/TRAINING gets the old
  single `RETURN TO TITLE`. Buttons call `GameMode.request_rematch()` /
  `return_to_room()` / `return_to_menu()` (host rematch also keeps the room
  alive; guest return-to-room resumes the ended lobby and waits for the host).
- **Rejoin:** non-host disconnect keeps the seat 30 s; `NetSession` auto-rejoins
  with the reconnect token + backoff (falls back to the "Connection lost"
  notice after ~28 s); host drop/leave disbands (no host migration).
  Ephemeral traffic (`send_rtc` state/RPC, room-list refresh) is now dropped
  while the socket is closing/rejoining and `_send_when_connected` never
  tears down an in-room/rejoining session for non-create/join messages — this
  was the race that cleared the rejoin token and lost the seat when gameplay
  traffic was sent right after a drop. Server-side, a fast reconnect can take
  over a still-registered old socket (token-proven eviction) in `room_server.gd`
  and the Worker.
- **Health packs:** 40 s respawn (`pvp.pack_respawn`); pack spin + `pk` sync now
  also run in brawl (previously only BR/countdown, so brawl packs never came
  back and clients didn't hide taken packs).
- **Invisible map walls:** `MapBounds` (4 × 60 m wall boxes + a ceiling box on
  layer 1) under `Main/Level` in `scenes/main.tscn`; the host also clamps to
  `WALK_MIN`/`WALK_MAX`.
- **Abilities / energy / speed / domain blocking / yoga vomit globs:** see
  `docs/pvp-spec.md` §11.3 (all driven by `config/balance.json`).
- **Worker:** v1.3 protocol (token / rejoin / rematch / 30 s seats) deployed to
  `wss://novaha-room-server.novaha.workers.dev`; test `tools/worker_live_ws_test.mjs`
  and the local `tools/worker_roomflow_test.mjs` cover it.

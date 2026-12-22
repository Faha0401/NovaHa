# NovaHa PvP — Final spec (from `pvp-design-fill-in.md` answers)

> Note: the test harnesses mentioned below (`tools/...`) live in the private development workspace and are not included in this repository.


This is the working contract for Phase 2/3. Filled answers are from the user's
form reply (2026-12-16). Items marked **[assumed]** are my defaults where the
form left a number open — tell me if you want them changed.

## 1. Modes

### 1.1 Battle Royale — "last man standing" (default mode)
- FFA, 2–6 players, everyone starts with **HP 100**.
- One life: when HP reaches 0 you are **out** (no respawn). Dead players may
  **spectate** a living player or **leave to lobby**.
- Win = last player standing. (Game ends as soon as 1 player is left.)
- **Closing zone** (Apex-style):
  - 15 s grace after the countdown ends — zone does not shrink, no damage.
  - After 15 s the zone starts shrinking slowly (ring center + radius move
    toward a random point inside the playable area).
  - Outside the zone: **10% of max HP per second** (10 HP/s, ticks 4×/s).
  - **[assumed]** shrink schedule: 15 s hold → 30 s shrink to 65% radius →
    10 s hold → 25 s shrink to 38% → 8 s hold → 20 s shrink to 18% → 8 s hold
    → 15 s shrink to 6 m → final ring holds until someone dies. Ring center
    moves to a random point inside the current ring each phase.
  - **[assumed]** zone visuals: visible ring wall (cylinder, transparent) +
    minimap/HUD zone info handled by UI agent.

### 1.2 Brawl — "deathmatch" (second mode)
- FFA, 2–6 players, respawn enabled.
- Keep killing, leaderboard tracks kills (and deaths).
- **[assumed]** match ends at **first to 15 kills** or **5:00** time limit
  (whichever first); the leader wins. Ties: most kills, then fewest deaths.
- Game end menu shows the **top 3** (for BR too if useful).
- Respawn: **3 s delay** with a **grey screen + countdown**; **random spawn
  point**; **respawn protection 2 s with a flashing effect** (cannot take
  damage while flashing). You can still be hit while stunned (independent).
- **[assumed]** the respawn protection is exactly 2 s; flash is a white/grey
  billboard/overlay on the model that the HUD/camera can also show.

### 1.3 Mode selection
- **[assumed]** room setting chosen by the host in the lobby (default Battle
  Royale), editable before READY/START. Sent to room server as `mode`
  ("br" | "brawl") and forwarded with the room to all clients.

## 2. Match flow (both modes)

```
Lobby (waiting, ready flags, mode)
   │  all connected players READY  → auto-start (no host button needed)
   ▼
Loading → main.tscn is loaded on every peer
   ▼
Countdown (3 s [assumed]; every peer loaded)
   - players are locked: no movement, no abilities, no attacks
   - mouse-look is allowed
   - HUD shows the countdown
   ▼
Active
   - everyone can move/act; Kaho (wong gau) spawns with 1 robot right away
   - BR: 15 s grace then zone shrinks; no respawn
   - Brawl: timer/kills running; respawns on
   ▼
Ended
   - winner shown; camera orbits the winner (all cameras spin around them)
   - Brawl: top 3 leaderboard
   - buttons: Back to lobby (Rematch was dropped on 2026-12-17)
```
- **No rounds** for now. Each game start **restores the whole world** (all
  buildings/props/cars back, effects cleared, players respawned). No mid-match
  reset design yet — leave that for later.
- Countdown length: 3 s **[assumed]** (locks removed at 0).
- Auto-start rule: when every player in the room has `ready == true` (and ≥ 2
  players; 1 player = practice? **[assumed]** requires ≥ 2, host can still
  force start in single test if no one else? keep current host START for solo
  testing).
- Leave: host leaves → room closes for everyone; client leaves → match keeps
  running, leaving does not count as a kill. No rejoin, no late join, duplicate
  characters allowed.

## 3. Combat

### 3.1 HP
- HP 100, **no passive regen**.
- **Random pickups** around the map: **[assumed]** health pack, restores
  +30 HP (cap 100), 6 packs at random spots at match start, each respawns 20 s
  after being taken. HUD shows the HP bar updating when picked up.
- HUD: thick, clean HP bar **top-left**.

### 3.2 Damage
- Base numbers first (same as world damage), balance later.
- Ability → player damage (from the filled table):

| # | Ability | PvP damage | Notes |
|---|---|---|---|
| 1 | Fulk punch 110 / slam 140 / ult slam 230 | YES | |
| 2 | John thrown cross 60 | YES | |
| 3 | John cross shield | NO damage | **blocks attacks** (acts as barrier) — [confirm: block enemy movement/projectiles while active] |
| 4 | Kaho robot charge 80 / boom 150 / laser 45 | YES | all three |
| 5 | Paksum envelope 90 | YES | normal attack damages |
|   | Paksum dash 80 | **NO** | dash does not damage players (world only) |
|   | Paksum ult snake strafe 160 | YES **[assumed]** | was in the same row; confirm |
| 6 | Yoga beer can 60 (4×–6× size) | YES | |
| 7 | Yoga vomit puddle | NO damage | stun only |
| 8 | Cyt slam 60 / police car 150 | YES | |
| 9 | Cyt domain | NO damage | traps players (no slow) — see 3.3 |
| 10 | Fulk ult camera shake | done | **scales with distance** from the slam |

### 3.3 Status effects
- **Yoga vomit stun: 3 s** (was 5 s).
- **Cyt domain: traps enemies inside** (cannot leave the dome), **no slow**,
  no damage to players.
- **Fulk camera shake: global, but strength falls off with distance** from the
  slam point.
- **You can be hit while stunned.**
- Invulnerability: **none in BR**. In Brawl: respawn protection 2 s with
  flashing effect **[assumed 2 s]**.
- Stun / trap / protection are **host-authoritative** flags synced to all peers.

## 4. Death, respawn, spectate

- Death when **HP ≤ 0**.
- **Brawl**: 3 s respawn delay with **grey screen + countdown**; random
  respawn point; 2 s flashing protection; kill credited to the last attacker.
  Self/environment kill (zone) = no credit (or credit to nobody).
- **Battle Royale**: no respawn. On death: grey overlay + **"Spectate"** (cycle
  through the living players, default next alive) or **"Leave to lobby"**.
  The death screen shows placement ("You placed #3").
- **Kill credit / feed**: shown **top-left under the health bar**, Apex style:
  newest entry on top, **no duplicate entries** (same killer+victim stack /
  update in place), stack data structure. BR also shows placement/kills.

## 5. Character adjustments
- Movement speed: **same for everyone**; user feels the current movement speed
  is a little too fast → lower base speed slightly **[assumed: walk 3.5→3.2,
  sprint 6.5→6.0]**.
- **Fulk moves faster during his ult** **[assumed: ×1.25 move speed while in
  ult; dash speed unchanged]**.
- John flight allowed in PvP (R only — no free flight outside ult).
- Kaho robots: max 3 total per player; spawns with **1 robot at countdown
  end** (in both modes).
- Cooldowns: keep current numbers.
- Other numbers: base first, balance later.

## 6. Networking (host-authoritative, Worker relay)

Existing (done):
- position/yaw/speed/character @20 Hz client→host, host snapshot host→all,
  interpolation on remote avatars, reconciliation.
- world destruction: `WorldDamage.hit` → host applies + one `dmg` broadcast;
  client throttled `dreq`.
- Fulk camera shake global (client side).
- Cloudflare Worker + Durable Object relay (`wss://novaha-room-server.novaha.workers.dev`),
  web default server; GitHub Pages deploy.

New for Phase 2:
- host owns: HP, hits, stun, death, respawn, protection, kills, pickups, zone,
  match state/timer, mode.
- client → host: hit requests (`hreq`: center, radius, damage, kind), pickup
  requests, leave/spectate notices.
- host → client: `state` (match state + countdown + timer + mode + zone),
  `hp` (id, hp, by, damage), `dead` (id, by), `spawn` (id, pos, protection),
  `stun` (id, seconds), `pickup` (index, taken), `kill` (killer, victim,
  weapon), `zone` (center/radius), `end` (winner, rankings).
- broken-shard snapshot for mid-join: **not needed** (no late join / rejoin).
- basketball: **client local only** (not synced).
- parked ambient cars: keep client-side for performance.
- destruction still host-authoritative; `WorldDamage.hit(...)` will also carry
  the PvP damage request (one call, shared throttle).

## 7. HUD / UI (Antigravity contract targets)

- Top-left: **thick HP bar** (clean, rounded, current value; damage flash;
  shield/heal pulse) + stun icon; under it the **kill feed** (Apex stack).
- Top-centre: **countdown** (3-2-1), **timer + zone info** (BR: ring timer /
  shrink stage; Brawl: kills + time).
- Death overlay: **grey full-screen filter** with respawn countdown (Brawl) or
  spectate/leave buttons (BR).
- Tab: scoreboard (kills / deaths / ping) — brawl leaderboard.
- Match end: winner + top 3, camera orbit around winner, RETURN TO TITLE
  (Rematch was dropped).
- Optional: simple damage numbers.
- Signals GameMode will expose (draft): `match_state_changed(state)`,
  `countdown_changed(seconds)`, `hp_changed(peer_id, hp, max_hp)`,
  `stun_changed(peer_id, seconds)`, `kill_feed_event(killer, victim, weapon)`,
  `respawn_changed(peer_id, seconds_left)`, `zone_changed(center, radius,
  shrink_left)`, `match_ended(result)`, `leaderboard_changed(rows)`.

## 8. Audio / polish
- Implement later (Phase 5). Nothing in v1.

## 9. Answers from the form (2026-12-16) — resolved

User answers (m13636): 1 OK, 2 OK, 3 block attacks — each blocked attack takes
out 1 cross, 4 no (Paksum ult snake strafe does NOT damage players); normal
attacks do 5 damage, 6 yes (3.2 / 6.0 speeds + Fulk ×1.25), 7 all players
READY + host presses START, 8 OK. (5 pickups was left blank — defaults kept:
+30 HP, 6 on map, 20 s respawn.)

## 10. Implementation status (2026-12-16) — Phase 2 done

Implemented in `scripts/net/game_mode.gd` (node `GameMode` under `scenes/main.tscn`),
`autoload/NetSession.gd` (`selected_mode`, `set_mode()`, `room_mode()`),
`scripts/net/room_server.gd` + `server/worker/src/index.js` (`mode` on create /
`mode` change by host before start / in the room wire), and PvP hooks in
`scripts/characters/player_controller.gd` + every attack script via
`scripts/world/world_damage.gd` (`weapon` label). PvP damage table is
`GameMode.PVP_DAMAGE` (rebalanced 2026-12-18: every normal attack 7 — `john_cross`,
`yoga_beer`, `boatship_comb`, `fulk_punch`, `kaho_laser`, `cyt_slam`;
specials/ults — `boatship_comb_spin` 20, `fulk_slam` 12, `fulk_ult_slam` 40,
`kaho_robot_boom` 25, `paksum_envelope` 17, `police_car` 22. `kaho_robot_dash` was
removed: a spider-bot's dash is movement only — only its explosion deals damage).
PvE world damage is unchanged (150 for the robot explosion, 140/230 Fulk slams).
Damage while stunned still applies; respawn protection blocks
it. Spectating: camera follows the first alive other player. HUD signals are
listed in README “PvP match layer” / §7.

Verified with the two-process probe `tools/pvp_probe.gd` (modes br / brawl /
brzone): countdown lock + unlock, normal 5 dmg, special kill, BR end + winner,
brawl respawn (3 s, 100 HP, 2 s protection), shield block + one cross consumed
(both peers see 4), zone damage (100 → 80 HP, ring radius shrinks). Brawl run
also passed through the live Cloudflare Worker. Live Worker redeployed with
`mode` support (Version 64057a5e).

### 10.1 Phase 2b — HUD, spawn spread, countdown, hit feedback (2026-12-16)

- `scripts/ui/pvp_hud.gd` (CanvasLayer 11, created in `player_controller._ready`):
  countdown `3-2-1-GO`, info line (`BATTLE ROYALE | ALIVE n/m | NEXT ZONE Xs` or
  `BRAWL | m:ss | KILLS k | FIRST TO 15`), kill feed, HP bar + status line,
  death/spectate overlay, Tab scoreboard, match-end `WINNER - name` panel, red
  damage vignette (grows as HP drops, pulses below 30%, flashes on hits) and a
  crosshair hit marker.
- Spawns: `GameMode._assign_spawns()` shuffles the 7 road spawn points per match
  (distinct per player) and sends them in the countdown state tick (`s`); clients
  apply their own row and re-pin while the countdown runs (fixes the legacy
  NetSession roster offset overwriting the spawn). No more everyone at the same
  spot.
- New signals: `local_hit_confirmed(victim_id, damage, weapon, killed)`
  (attacker marker, host-local + relayed `hc` packet), `local_damaged(amount,
  hp, max_hp)` (client HP drop), `shield_blocked()`.
- End camera: `_update_spectate` runs for **all** players when `_state ==
  "ended"`, including the local winner (orbit around the winner 5.5 m radius).
- Lobby: `scripts/ui/lobby_overlay.gd` has a host-only `BATTLE ROYALE / BRAWL`
  picker (signal `mode_selected`, `set_room_state(..., mode)`); `NetSession`
  exposes `selected_mode`, `set_mode()`, `room_mode()`.
- Verified: `tools/pvp2_probe.gd` two-process (all pass): countdown label + "3",
  spawn distinct (7.0 m apart) and applied on host & client, hit confirm 5 dmg,
  ended score panel, host winner camera moved 1.73 m, client spectate camera
  moved 1.48 m, client end title `WINNER - Host`. `tools/pvp_probe.gd` br still
  ALL PASS after the changes.

### 10.2 Phase 2c — remote action mirroring & real end screen (2026-12-16)

- **Problem**: other clients only received avatar position / yaw / speed, so an
  attacking player looked idle to everyone else, and projectiles / shields /
  domes / puddles never appeared on other screens.
- **`fx` packets** (`NetGame.broadcast_fx(kind, data)` in `scripts/net/net_game.gd`,
  `{k:"fx", f:<kind>, a:{...}}` via `NetSession.send_game`; only in a started
  room): `act` (rig clip), `cross`, `can`, `laser`, `car`, `boom`, `shield`,
  `domain`, `puddle`. Sent by `player_controller.gd` at every action start and
  by `spiderbot.gd` on robot explosion. The receiving client (`_apply_fx`)
  routes `act` / `shield` through `get_avatar(from_id).play_action()` and
  spawns the effect copies under the main scene root.
- **`RemotePlayer.play_action(a)`** (scripts/characters/remote_player.gd): rigs
  get `start_throw / start_ult / start_attack / start_dash / start_slam /
  start_command / start_drink / set_drunk / vomit_pulse` + `stop_ult`; Cyt now
  builds the full generated library (`AttackWheel`, `AttackWheelStand`,
  `SpecialCall`, `UltDomain`) in addition to Idle/Run and plays a one-shot clip
  for `_action_left = clip.length`.
- **Cosmetic copies**: `cosmetic = true` on `throw_cross`, `beer_can`,
  `kaho_laser`, `police_car`, `cross_shield`, `yoga_vomit`, and remote rigs
  (`john_ma`, `paksum_rig`, `fulk_rig`, `kaho_rig`, `yoga_rig`). Cosmetic
  projectiles skip `WorldDamage.hit`, kickable kicks, `_cut` and stun checks;
  remote rigs skip `WorldDamage` / `_kick_near`. Fulk's slam still shakes every
  camera (the shake is broadcast with the action).
- **Damage authority unchanged**: real hits still flow through the existing
  host-authoritative PvP path (`local_attack_hit` / `local_laser_hit` /
  `local_puddle_stun` → `hreq`/`lreq`/`sreq`), so the mirror never double-hits.
- **Real match-end screen** (`scripts/ui/pvp_hud.gd`): full-screen `EndScreen`
  (dim backdrop + centre panel) shown on `state == "ended"`, replacing the Tab
  scoreboard reuse: `NOVAHA` brand, large `VICTORY` / `DEFEAT` (winner.id ==
  local id), `BATTLE ROYALE|BRAWL | WINNER: name | m:ss`, standings table with
  the local row highlighted, `RETURN TO TITLE` button (`GameMode.leave_to_title`),
  Enter / Esc also return, mouse cursor shown while it is up. During play the
  Tab scoreboard stays as before.
- Verified with **`tools/fx_probe.gd`** (two-process, host Cyt / client John) —
  host: got `act` + `cross`, remote avatar throw playing, cosmetic projectile
  spawned, got `ult` act + remote `in_ult`, end screen visible / `VICTORY` /
  `WINNER: Host` / 2 rows; client: local throw + ult started, got host Cyt
  `act`, remote clip playing, end screen visible / `DEFEAT` / `WINNER: Host` / 2 rows.
  `tools/pvp_probe.gd` modes `br` and `brawl` still ALL PASS after the changes.

## 11. Session lifecycle (2026-12-17)

- **Loading barrier**: `_host_begin_match` sets `_waiting_for_loaders`; the
  host waits until every roster player has sent `{"k":"rdy"}` for the current
  `match_id` (15 s timeout) before the 3 s countdown begins. Clients send `rdy`
  once per match id when they enter the countdown state.
- **Match id**: the host stamps every broadcast with `mid`; a client resets its
  local match state when the countdown tick carries a newer id and ignores
  ticks / events with an older id.
- **Roster sync**: `_on_room_updated` → `_sync_roster_from_room` removes
  players missing from `room.players` (stats, hit cooldowns, owned puddles,
  spectate target), and the host re-checks the end condition. `is_alive()`
  returns false for removed players (their stats row is erased).
- **BR sudden death**: the last zone hold is 12 s, then `_sudden_death` closes
  the ring to radius 0 over 20 s and damages everyone (`zero_zone`).
- **No rematch**: the end-screen `REMATCH` button, `GameMode.host_rematch()`
  and the waiting label were removed on 2026-12-17; the end screen only offers
  `RETURN TO TITLE` (leaves the room). A new match starts from the lobby.
- **Spectator**: `_update_spectate` re-picks a living target when the current
  one dies or leaves.
- **Host-local shield expiry**, protection on every damage source, host-only
  client acceptance of match messages, host active-state gate on combat
  requests, hidden dead remote avatars, pause menu `leave_to_title`.
- Verified: `tools/pvp_probe.gd` br (host 11 / client 12), brawl (host 16 /
  client 12), brzone (host 10 / client 8); `tools/fx_probe.gd` (19 + 15);
  `tools/pvp2_probe.gd` (host 13 / client 10, barrier + end screen);
  `tools/desync_probe.gd` clean; headless main load clean.

### 11.1 Hit detection, spawn barrier, lifecycle & perf caps (2026-12-17, B/D/E)

- **Swept hit detection (B)** — `GameMode.local_sweep_hit(from, to, radius,
  damage, weapon, action_id)` reports segment sweeps (`hsw` packets) so fast
  projectiles cannot tunnel; `local_sweep_end(action_id)` closes the report
  stream. One `action_id` per projectile via `next_action_id()`. The host
  rewinds a target's position up to 0.5 s (RTT) using `_pos_hist` (0.65 s),
  checks an occlusion ray on physics layer 17, and dedupes per
  `target:attacker:action` (3 s expiry). `PIERCING_WEAPONS` list skips the
  first-hit-stop for laser / robot dash / robot boom / police car. Updated:
  `throw_cross.gd`, `beer_can.gd`, `kaho_laser.gd`, `spiderbot.gd`,
  `police_car.gd`; probe `tools/hit_probe.gd` 17/17.
- **Spawn barrier (D)** — the host places itself at its assigned spawn inside
  `_host_begin_match` before broadcasting; clients hide their body
  (`pvp_set_spawn_pending`) and send `{"k":"sync"}` (re-sent every 0.2 s while
  `idle`). `_client_apply_state` accepts the spawn within 0.2 m horizontal;
  the countdown pins a body that NetSession pulled back to the default spawn.
  `pvp_respawn` clears the pending flag. Probe `lifecycle_probe/spawn` 54/54.
- **BR sudden death & roster cleanup (D)** — final hold 12 s then 20 s sudden
  death closes the ring 6 m → 0 (measured 19.85 s); `_sync_roster` in
  `net_game.gd` clears `_auth/_client_seq/_rejects/_client_rejected` for
  players missing from the room, and `_in_room_roster` guards client reports
  and remote state so a departed player can never be re-spawned as a ghost
  avatar. Probe `lifecycle_probe/sudden` 34/34, `leave` 25/25, `spectate`
  65/65.
- **Cosmetic pooling & caps (E)** — `yoga_vomit.gd`: shared ShaderMaterial
  pool + cap (remote mirror 24 desktop / 16 web; local gameplay puddles 80 /
  32), `warm_up()`; `cross_shield.gd`: cached wood material + mesh warm-up;
  `domain_expansion.gd`: material pool + low-poly domes on web (32×12/32×6 vs
  64×24/64×8); `fractured_building.gd`: global debris cap 160 desktop / 96
  web (oldest retired); `net_game.gd`: `FX_CAPS` (cross/can/laser 12, car 6,
  shield 8 with one ring per sender, puddle 8 oldest-retired, domain 1) and
  `warm_up_cosmetics()` called in `_ready()`. Probe `tools/perf_probe.gd`
  39/39 (headless timings; browser draw calls still need a browser run).
- **Full gate**: `tools/run_pvp_checks.ps1` → 14 probes / 453 checks PASS
  (163.7 s); includes `perf_probe`, `hit_probe`, `lifecycle_probe`.

### 11.2 Boatship remote actions + cola blind (2026-12-17)

- `comb` and `cola` `fx` packets mirror Boatship's normal throw (cosmetic
  `comb_projectile`) and Q spill (cosmetic `cola_spill`); `FX_CAPS` adds
  comb 12 / cola 12. `act` names: `boatship_throw` (aim vector in `d`) and
  `boatship_ult` (rig only; the 360° spin slash sends the generic `act` and
  damage through `local_attack_hit` with weapon `boatship_comb_spin`).
- Cola puddles blind every player in radius — the caster included once he
  walks in (puddles spawn 2.0–3.5 m ahead, so he stays clear while pouring).
  Blind is a local `apply_blind(2.5)` effect (`cola_overlay.gd` brown sticky
  filter) driven by the puddle's own 3 s lifetime; puddles deal no direct
  damage, so no host authority is needed beyond mirroring.

### 11.3 v1.3 balance & ability pass (2026-12-21)

All numbers below are edited in `config/balance.json` (dev F9 panel writes it;
the Web build has no dev surface). `GameMode.pvp_damage()` reads
`pvp.damage.<weapon>` with the old constant as fallback, so the PvP table can
be retuned without touching code.

- **PvP damage table (current balance):** `john_cross` **15.6**, `yoga_beer` 7,
  `boatship_comb` 7, `boatship_comb_spin` 21, `fulk_punch` 7, `fulk_ram` **16**
  (v1.5, piercing), `fulk_slam` 15, `fulk_ult_slam` 33, `kaho_laser` 4,
  `kaho_robot_boom` 25, `paksum_envelope` 15, `cyt_slam` 12, `police_car` 30,
  `justsome_clone` **3** (v1.5). `kaho_robot_dash` still deals no damage.
- **John Ma energy:** `john.use_energy` swaps his cooldowns for an energy
  meter — 1–100, starts full, **Q costs 50**, **R costs 100**, regenerates
  **2/s** (v1.3.1: was 7/s); casts are refused when energy is short, do not
  lock actions, and both skills are gated only by energy. His thrown cross is
  **+30%**: `john.cross.damage` 78 (PvE) / PvP 15.6 and `john.cross.speed`
  16.9 m/s. HUD: `skill_hud.update_energy(...)`
  (slim bar above Q/R + cost hints; Q/R dim while unaffordable).
- **Fulk energy (v1.4.5 → v1.5):** `fulk.use_energy` swaps his cooldowns for an
  energy meter too — 1–100, starts full, refills **2/s** (same as John);
  **Q charge ram costs 45**, **R Hulk mode costs 30**; `R` also keeps its
  **10 s** cooldown after the 5 s duration (`fulk.ult_cooldown`); `Q` is a
  cooldown ability again (`fulk.q_cooldown`). Casts are refused when energy is
  short, and the same slimmer bar above Q/R shows his energy. Inside Hulk mode
  the left click punches on the ground (PvE `punch_damage` 150) and only does
  the cursor-targeted flying body slam while airborne; `Q` (charge ram) may be
  used during the ult as well.
- **Ranged characters are slower:** John Ma, Kaho (wong gau) and Yoga get
  `walk_speed_mult` / `sprint_speed_mult` (v1.3: **0.85** → walk 2.72 m/s,
  sprint 5.10 m/s; others 3.2 / 6.0). The multipliers are per-character
  balance keys (`<char>.walk_speed_mult` / `sprint_speed_mult`), so owner
  tuning in `config/balance.json` changes the actual speed; the probe derives
  its expectations from the live file.
- **Yoga ult:** duration is `yoga.ult_duration` (**4 s**) — the rig now ends at
  the controller's timer instead of a hard-coded 10 s; drunk + ult pose stop
  together (`stop_ult()`), and `yoga_ult_end` is mirrored to remote clients.
  **Vomit rework (v1.3.2 — aimed at the cursor):** pressing attack in ult
  fires **2 aimed globs per press** (`yoga_vomit_glob.gd`) along the direction
  to the cursor's world point (`aim_point()` / `_turn_visual_to`); **no random
  spread**. The far glob lands at the cursor (clamped to the max range
  `yoga.vomit_glob_far_distance`, **20 m**), the near glob lands
  `near_distance / far_distance` of the way there (7.2 / 20 → 36% → e.g.
  cursor at 12 m → far 12 m, near 4.3 m). Ballistic flight
  `vomit_glob_flight_time` **1.0 s**, gravity **8**, glob radius **0.6**,
  splash radius **3.0 m** (2.0 s), PvE 200, PvP **one-shot stun 2.5 s**
  (`yoga.vomit_stun`) via `local_splash_stun` (`sreq{once:true}`), no lingering
  puddle. A glob splashes on its first contact with the ground, a wall or a
  character. Numbers in `yoga.vomit_glob_*`; cosmetic splash is a short-lived
  puddle; `FX_CAPS` `glob` = 16. **Cyt's police car** `cyt.police_car.speed`
  is **46 m/s** (was 40).
- **Yoga drunk beer can (v1.3.2):** the thrown can's **PvP damage ×1.5** while
  Yoga is drunk (Q / R) — `yoga.beer_drunk_mult` = **1.5**, applied in
  `_on_yoga_can` → `BeerCan.pvp_damage_multiplier` →
  `GameMode.local_sweep_hit(..., damage_mult)` after the `pvp.damage.yoga_beer`
  lookup (`yoga_beer` 5 → **7.5**); sober cans stay ×1.0. PvE world damage
  (60) and the existing 4–6× can size roll while drunk are unchanged.
- **Cyt domain blocks attacks both ways:** the host hit pipeline
  (`_host_apply_hit` / `_host_apply_sweep` / `_host_apply_laser`) rejects a
  hit when attacker and victim are on opposite sides of an active domain wall
  (`_domain_separates`, 3D sphere test). Hits from inside the dome aimed
  outside are blocked too; the domain owner's own attacks always pass; a
  blocked hit consumes nothing (no hit cooldown); an expired dome no longer
  blocks. The dome's physical `Wall` StaticBody stays on layer 1 and is
  ignored by world raycasts (`_world_blocks`).
- **Health packs** respawn every **40 s** (`pvp.pack_respawn`).
- **Map bounds:** `scenes/world/map_bounds.tscn` (instanced under
  `scenes/main.tscn` → `Level/MapBounds`) is an invisible `StaticBody3D` on
  layer 1 with **4 wall boxes 60 m high + a ceiling box (bottom face at
  y = 60)** following the playable bounds — no more walking / flying /
  Fulk-ult-jumping out of the city; the host also clamps positions to
  `WALK_MIN` / `WALK_MAX`. `tools/map_bounds_probe.gd` checks the boxes,
  grounding faces, blocking at 1.2 / 40 / 59 m and the ceiling (28 checks).
- **Boatship** power numbers were left as tuned in `config/balance.json`
  (owner tunes them manually).
- **Probes:** `tools/v13_abilities_probe.gd` (Yoga ult/globs + drunk beer
  multiplier, John energy, ranged speeds), `tools/domain_block_probe.gd` (36),
  `tools/rejoin_probe.gd` (40), `tools/map_bounds_probe.gd` (28),
  `tools/health_pack_probe.gd` (39 each
  mode); `pvp_probe.gd` / `pvp2_probe.gd` / `hit_probe.gd` now derive their HP
  expectations from `config/balance.json`; `damage_area_probe.gd` reads the
  Fulk radii from the same file. All are wired into
  `tools/run_pvp_checks.ps1`.

### 11.4 v1.5 Fulk charge ram + Justsome clones (2026-12-22)

- **Fulk `Q` — charge ram** (`scripts/characters/fulk_rig.gd`,
  `scripts/characters/fulk_ram_wave.gd`, `player_controller.gd`): crouches
  `fulk.ram_windup` **0.55 s** (rooted, glowing hands, hunched stance) then
  lunges `fulk.ram_speed` **30 m/s** for `fulk.ram_dash_time` **0.42 s**
  (reach 12.6 m). Broad-phase damage: `fulk.ram_damage` **180** PvE along the
  lane (`ram_radius` **3.2**) and piercing PvP **16** (`fulk_ram`,
  `PIERCING_WEAPONS`) via `local_sweep_hit` each frame; the rig yields at the
  end (`ram_impact_now`, world hit + prop kick + shake + impact sfx). PvP
  guard: `act {"n":"fulk_ram","t":windup+dash+0.05}` → host
  `_host_act_fulk_ram` sets `_ram_guard_until[caster]`; `_host_player_damage`
  multiplies incoming damage by `1 - fulk.ram_damage_reduction` (**0.7** → 30%
  taken) while the window is active (zone and self damage excluded). Visual:
  lane air-wave plane + front lip (`fulk_ram_wave`, cyan additive shader,
  fades in during windup, sweeps with the dash, frees afterwards). `Q` is a
  cooldown ability again (`fulk.q_cooldown`), costs **30 energy** (v1.5.2; was
  45); `R` Hulk costs **30 energy** and keeps its **10 s** cooldown. Fulk's normal punch PvE
  `fulk.punch_damage` **150**. Remote: fx `fulk_ram` (d/w/t) + `fulk_ram_end`
  → `remote_player.play_action` → `FulkRig.start_ram/stop_ram`.
- **Justsome `R` — distraction clones** (v1.5; host-authoritative, no ZONE
  buff any more): two copies (`paksum.clone_count` 2) spawn beside the caster
  with `clone_hp` **35**, speed **7.5 m/s**, reach **1.8 m**, attack every
  **0.8 s** for `clone_attack_damage` **3** PvP each (`justsome_clone`
  weapon; counts as the owner's kill credit, shield/tank absorb apply),
  lifetime **10 s** (`clone_duration`), summon cooldown = `paksum.ult_cooldown`
  **20 s** (host checks 0.5 s tolerance, replaces old clones). AI: nearest
  alive enemy player → straight-line rush → attack in reach; no enemy →
  follow the owner at 45% speed. Clones are hittable negative-id targets:
  `_host_apply_hit_clones` / `_host_apply_sweep` / `_host_apply_laser_clones`
  → `_host_clone_damage` → `justsome_clone_die` (no explosion, no world
  damage). Net fx: `justsome_clone_spawn` (c: id/o/p/y/hp/t), `_state` at
  ~12.5 Hz, `_attack`, `_hit`, `_die` (why = hp|expired|owner_down|recalled|ended);
  `net_game.clear_clones()` on end/leave; rejoin `sync` re-sends live spawns.
  Offline/training: `paksum_rig.spawn_offline_clones()` local chase visuals.
  Files: `game_mode.gd`, `net_game.gd`, `remote_player.gd`, `paksum_rig.gd`,
  `player_controller.gd` (`local_paksum_clones` / `_start_paksum_clones_offline`).
- **Probes:** `v14_abilities_probe` **204**, `clone_net_probe` (17),
  `damage_area_probe` (`_test_fulk_q` ram + `_test_fulk_ult`), `cyt_ult_probe`
  (E section), `training_probe` 46, `_fulk_guard_probe` (10/10, temp) all green;
  full `tools/run_pvp_checks.ps1` gate was run before release.

### 11.5 v1.5.2 rebalance, clone rework, homing cap, tank HP, multiplayer tank (2026-12-22)

- **Fulk:** `fulk.energy_max` / `energy_start` **60**, `energy_q` **30**
  (charge ram), `energy_r` **30** (Hulk entry), `ult_slam_energy` **15**,
  `energy_regen` 2.5. HUD `Q` shows 30, `R` shows `30/15` outside Hulk and
  `15` inside (`skill_hud.update_energy(..., r_extra)`).
  `fulk.slam_delay` **0.2** → after a Hulk dash/air slam the impact
  (`_fire_fulk_slam`) fires after a short beat (`_fulk_slam_wait`,
  `_begin_fulk_slam_delay`). Punch PvE `punch_damage` 150 (PvP `fulk_punch`
  12), `fulk_ram` 22 (PvP, piercing); PvE ram 180.
- **Justsome clone:** `clone_count` 1, `clone_speed` 4.5, `clone_hp` 35,
  `clone_attack_damage` 3, `clone_duration` 10, `ult_cooldown` 20. Hits are
  counted only when the target's capsule is really in reach (vertical check
  added; jumping over a clone no longer counts); clone can be killed and
  emits `local_hit_confirmed` (hit marker). No explosion, no world damage.
- **Dustin:** `q_track_time` 0.7 — homing stops 0.7 s after the cast and the
  missiles commit to the last tracked points (`game_mode._host_track_dustin_q`
  checks `_match_time - ct < _dq_track_time`). Tank HP `tank_hp` **150** +
  `tank_hp_per_player` **30** per extra player in the match
  (`game_mode._tank_hp_for_match`; `tank_hp` fx carries `mx`; local/remote
  HUD shows max 150/180/210…).
- **Speeds:** every character now has `walk_speed_mult` and
  `sprint_speed_mult` in `config/balance.json` (base walk 3.2, sprint 6.0):
  cyt 1/1, john .7/.85, kaho .7/.85, paksum 1/1, fulk 1/1, yoga 1/.85,
  boatship 1/1, dustin 1/.7, banana .7/1.
- **Multiplayer Dustin tank:** remote avatar head is lifted to the turret
  cupola and the walking animation stops while riding.
- **Probes:** full gate `tools/run_pvp_checks.ps1` → 31 probes / 668 checks
  PASS (v1.5.2 final).

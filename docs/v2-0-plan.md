# NovaHa v2.0 — Solo Campaign, Upgrade Tree & Accounts — Design + Implementation Plan

Status: **plan only, nothing implemented**. This document is written to be followed directly
(stage by stage) without needing further design questions. Anything marked **LOCKED** is a
decision already made with the owner — do not re-ask.

---

## 1. Goal & scope (v2.0.0)

v2.0 turns NovaHa from "round-based online arena" into a game with a **solo campaign that keeps
people coming back**: a stage map, coins, an upgrade tree that *adds abilities on top of the base
kit*, and an account/save that keeps progress between visits.

**In scope for v2.0.0 (the demo the owner wants to see first):**

1. Account/save (device token + Cloudflare D1, local fallback).
2. A campaign map screen with **4 stages** (chapter 1 "Corner Block").
3. A **Wynncraft-style upgrade tree**: one starting point (root, free) that splits into three
   branches; nodes add **new solo abilities** or **upgrade a previous node**. Purchased with coins.
4. Solo-only modifiers: none of it touches PvP or Training.
5. Coins + stars; stage rewards; repeat farming; star gate on stage 4.
6. Solo ability HUD (F / G keys) + objective/timer/HP HUD + stage end screen.

**In scope for v2.0.1 (right after, separate release):** cosmetics shop (6 skins, coins).

**Parallel track (not blocking v2.0.0):** Windows native export (fixes web lag; same room
worker, cross-plays with web out of the box).

**Out of scope:** co-op campaign (stage runner designed so it can become 2–4 player later),
mobile app / touch controls, "Cat Battle" (a future map/stage idea — not this version),
PvP changes of any kind.

---

## 2. MDA — why this works

### Mechanics (the rules)

- A stage = a short (~1–2 min) single-player objective in the existing city block:
  demolish N buildings | clear N waves | kill a boss | mixed final stage.
- Clear a stage → earn **stars** (1–3, judged by time) and **coins** (big first-clear reward,
  small repeat reward). Stars + coins are saved to the account.
- Spend coins on the **upgrade tree**. The root is free and auto-owned. Three branches of three
  nodes each; each node costs more than the previous one and requires the previous one.
  Branch A and Branch B **grant new active solo abilities** on keys `F` / `G`; Branch C grants
  passive modifiers; tier-2/tier-3 nodes **upgrade the ability/node before them**.
- Stage 4 is gated on total stars (≥ 4 of 9 possible) and tuned to expect 2–3 tree nodes.
- All solo numbers live in `config/campaign.json` (separate from `config/balance.json`), so PvP
  and Training keep using untouched numbers. The campaign layer is only read while
  `Campaign.is_active()` (solo stage running).

### Dynamics (how it plays out)

- **First loop (learn):** stage 1-1 teaches attack → destroy → objective HUD. Stage 1-2 teaches
  that enemies hurt (robots chase and explode). Stage 1-3 is a boss that forces you to keep
  moving / aim. All three are beatable with the base kit — nobody gets stuck before seeing a
  stage win and their first coins.
- **Failure loop:** 1-4 is tuned so the base kit needs skill; the natural response to losing on
  time/HP is "go buy a node, come back, try again" — stage 1-4's failure overlay offers
  **RETRY / UPGRADE TREE / MAP** and shows how many coins you have.
- **Build loop (Wynncraft-style):** the tree is not stat-soup. You pick a *fantasy*: "bomb
  breaker" (A), "unbreakable brawler" (B), or "fast executor" (C), then deepen it. Nodes modify
  previous nodes (bigger blast, cluster bombs, shield bash, second wind, faster cooldowns,
  execute), so upgrades visibly change *how you play*, not just a %.
- **Sustainable loop:** stage repeats pay coins (25–60 each), stars only come once. Fully
  filling 3×3 nodes costs 1440 coins; first clears + max stars give 630; the rest is optional
  repeat grinding + cosmetics + the later endless mode. So "beat the game" is not the end.
- **Return loop:** account save means you come back to your coins/tree/stars on any visit (or
  device via the same token in local storage), and cosmetics make the grind visible to others
  in PvP (skins only — PvP balance untouched).

### Aesthetics (what the player feels)

- **Fantasy** — you are the monster wrecking a city block; the tree is your monster kit.
- **Challenge** — 4 tuned stages; star thresholds make replaying a mastery expression.
- **Discovery** — a new ability (bomb / shield) is a brand-new toy, not a +5%.
- **Progression** — coins → tree → tree growth visible on the tree screen; stars → nodes unlock.
- **Expression** — choose branch, buy cosmetics, hero choice stays open per stage.
- **Sensation** — the existing destruction feedback (shake, explosion, debris) is reused for
  the solo abilities; the tree's "bigger blast" literally makes the screen shake more.
- **Fellowship** — deferred (co-op campaign), but the stage runner is built around a generic
  "players list" so co-op is a net-code job later, not a rewrite.

### Why each choice was made (do not relitigate while implementing)

- **Coins as the single currency for the tree** keeps one number in the HUD; stars are a
  completion/grade signal + gate, never spent. Simplest economy that still has a grind.
- **Ability-granting tree (not stat lines)** — the owner explicitly asked for a Wynncraft-like
  "starting point that splits, upgrades build on top of something, the PvE mode can add an
  ability". Two active keys (F, G) match what a player can hold in a live match and don't
  collide with existing bindings (verified: no `f`/`g` action in `project.godot`).
- **Stage 4 as the "upgrade check" stage** with only 4 stages — enough to teach, test and
  demonstrate "can't brute-force it, go upgrade" without building a large campaign yet.
- **Solo-only modifiers** — never applied outside `Campaign.is_active()`; PvP stays vanilla.
- **Client-authoritative solo save + server blob storage** — campaign is single-player and
  casual; server just stores/validates the JSON blob (caps) to keep the worker tiny; no
  anti-cheat war in v2.0. PvP stats are unaffected (PvP has its own host-authoritative score).
- **Reuse existing code** — city scene, destruction, camera shake, SFX, explosion visuals,
  Dustin's tank helper, Justsome clone rig, Kaho robot visual, title/loading screens, UiStyle
  fonts. New content is mostly `stage_runner` + enemies + 2 abilities + tree/map UI + data JSON.

---

## 3. Data model (config/campaign.json — new file, single source of truth)

```jsonc
{
  "version": 1,
  "chapter": { "id": "c1", "name": "Corner Block" },
  "tree": {
    "root": { "id": "breaker_instinct", "name": "City Breaker", "desc": "PvE world damage +15% (free, always owned)", "cost": 0 },
    "nodes": [
      { "id": "demolition_charge", "name": "Demolition Charge", "desc": "F: throw a bomb at the cursor ...", "cost": 120, "parent": "breaker_instinct", "group": "A", "pos": [1, -1], "ability": "demolition_charge" },
      { "id": "bigger_blast",      "name": "Bigger Blast",      ..., "cost": 160, "parent": "demolition_charge", "group": "A", "pos": [2, -1] },
      { "id": "cluster_bombs",     "name": "Cluster Bombs",     ..., "cost": 200, "parent": "bigger_blast",      "group": "A", "pos": [3, -1] },
      { "id": "aegis_shield",      "name": "Aegis Shield",       ..., "cost": 120, "parent": "breaker_instinct", "group": "B", "pos": [1, 0],  "ability": "aegis_shield" },
      { "id": "shield_bash",       "name": "Shield Bash",        ..., "cost": 160, "parent": "aegis_shield",      "group": "B", "pos": [2, 0] },
      { "id": "second_wind",       "name": "Second Wind",        ..., "cost": 200, "parent": "shield_bash",       "group": "B", "pos": [3, 0] },
      { "id": "adrenaline_rush",   "name": "Adrenaline Rush",    ..., "cost": 120, "parent": "breaker_instinct", "group": "C", "pos": [1, 1] },
      { "id": "quick_cooldowns",   "name": "Quick Cooldowns",    ..., "cost": 160, "parent": "adrenaline_rush",   "group": "C", "pos": [2, 1] },
      { "id": "executioner",       "name": "Executioner",        ..., "cost": 200, "parent": "quick_cooldowns",   "group": "C", "pos": [3, 1] }
    ]
  },
  "stages": [
    { "id": "c1_1", "name": "First Wreck", "desc": "Destroy 2 buildings before the clock runs out.",
      "objective": { "type": "demolish", "count": 2, "time": 60 },
      "enemies": [],
      "stars": { "two": 40, "three": 28 },
      "reward": { "first": 70, "repeat": 25, "star_bonus": 10 },
      "unlock": { "after": "", "stars": 0 } },
    { "id": "c1_2", "name": "Robots Out",
      "objective": { "type": "waves", "time": 120, "waves": [ ["robot"], ["robot","robot"], ["robot","robot","robot"] ] },
      "stars": { "two": 75, "three": 55 },
      "reward": { "first": 110, "repeat": 35, "star_bonus": 10 },
      "unlock": { "after": "c1_1", "stars": 0 } },
    { "id": "c1_3", "name": "Tank Trouble",
      "objective": { "type": "boss", "time": 120, "boss": { "kind": "tank", "hp": 350 } },
      "stars": { "two": 80, "three": 60 },
      "reward": { "first": 140, "repeat": 45, "star_bonus": 10 },
      "unlock": { "after": "c1_2", "stars": 0 } },
    { "id": "c1_4", "name": "Block Breaker",
      "objective": { "type": "demolish", "count": 3, "time": 90,
                     "harass": [ { "kind": "clone", "count": 2 }, { "kind": "robot", "every": 15, "max": 4 } ] },
      "stars": { "two": 75, "three": 60 },
      "reward": { "first": 200, "repeat": 60, "star_bonus": 10 },
      "unlock": { "after": "c1_3", "stars": 4 } }
  ],
  "solo_abilities": { ... numbers in §5 ... },
  "enemies": { ... numbers in §4 ... }
}
```

Star rule: `stars = 1` on clear; `+1` if clear time ≤ `stars.two`; `+1` if ≤ `stars.three`.
Reward on clear: if stage not previously cleared → `reward.first`, else `reward.repeat`;
plus `star_bonus * (stars - 1)` **only on first clear** (so repeats never print stars money).
A stage's stored `best_stars` only increases.

---

## 4. Stages & enemies (exact behaviour)

All stages run in the existing `scenes/main.tscn` city (via the loading screen). The stage runner
places the player at the normal spawn, hides the training character switcher, and drives the
objective. Player HP in campaign is **100** (own bar in the campaign HUD; the PvP HP bar is not
used). The player can choose any of the 9 heroes on the map screen before starting (stored in
the save as `hero`); 1–9 switching is disabled during a stage.

### Stage 1-1 "First Wreck" — demolish
- Objectives: 2 buildings shattered (`fractured_building.gd` `is_shattered()`), time 60 s.
- No enemies. HUD: `BUILDINGS 0/2` + timer.
- Stars: 2★ ≤ 40 s, 3★ ≤ 28 s. Reward: first 70, repeat 25, +10 per star above 1★.
- Completion: a building counts the frame its `shards_standing() == 0` (poll all nodes in group
  `destructible` once per 0.2 s; only ones that were standing at stage start count).

### Stage 1-2 "Robots Out" — waves
- Objectives: 3 waves of **hostile robots**; wave N spawns when wave N-1 is cleared (+1.5 s);
  total time limit 120 s. Wave counts: 1, 2, 3 robots.
- Spawn positions: ring 14–18 m from the player, on ground (ray-cast down), not inside buildings.
- Stars: 2★ ≤ 75 s, 3★ ≤ 55 s. Reward: first 110, repeat 35.

### Stage 1-3 "Tank Trouble" — boss
- Objectives: kill **Hostile Tank** (350 HP); time 120 s.
- Tank AI: keeps distance 8–14 m from the player, moves at 1.8 m/s, body yaw follows the player,
  turret aims at the player; fires a shell every 2.4 s (aimed at the player's feet at fire
  time; shell speed 14 m/s, contact/building/ground → explosion radius 2.6, 30 damage to the
  player; 120 world damage if it hits a building/prop). Crushes props it drives into (same
  logic as Dustin's tank, simplified: `WorldDamage.hit(self, pos, 1.2, 60, "campaign_tank")`).
- On death: explosion radius 5 (world), camera shake, stage clear.
- Stars: 2★ ≤ 80 s, 3★ ≤ 60 s. Reward: first 140, repeat 45.

### Stage 1-4 "Block Breaker" — final (hard)
- Unlock: total stars ≥ 4 (from 1-1..1-3) and 1-3 cleared.
- Objectives: destroy 3 buildings in 90 s **while** 2 hostile clones harass from the start and
  1 robot spawns every 15 s (max 4 alive).
- Stars: 2★ ≤ 75 s, 3★ ≤ 60 s. Reward: first 200, repeat 60.
- Tuning intent: a fresh save (root only) can clear it only with good play; buying **one**
  node makes it comfortable and **two** makes it near-trivial. The failure overlay shows
  "UPGRADE TREE" first.

### Enemies (group `campaign_enemy`, `scripts/campaign/`)

| Enemy | Model | HP | Move | Attack | Notes |
|---|---|---|---|---|---|
| **Robot** | reuse Kaho's spider-bot visual (`spiderbot.gd` mesh builder — extract a small `build_robot_mesh()` helper if needed) | 100 | chase player 4.2 m/s (steer around buildings with a simple raycast sidestep) | arms 0.9 s → explodes: radius 2.6, 28 dmg to player, 120 world dmg; kills itself | Explosion also hurts other enemies (radius 2.6, 50 dmg). Can be destroyed by any player damage. |
| **Clone** | reuse Justsome clone visual (from `paksum_rig` / `remote_player` clone mesh) | 35 | chase player 5.0 m/s | 3 dmg per hit, 0.8 s rhythm, reach 1.8 m | No explosion; vanishes at 0 HP; lifetime unlimited in stage (cleared when stage ends). |
| **Hostile Tank** | `assets/models/characters/Dustice/Tank.glb` via `dustin_tank.gd` visual helpers (body + turret) | 350 | 1.8 m/s, keeps 8–14 m | shell every 2.4 s: 30 dmg r2.6 | Boss for 1-3; not in 1-4. |

Enemy damage to the player goes through one function `StageRunner.hit_player(amount)` which
checks: Aegis invulnerability → 0; Second Wind trigger (once per stage) → HP to 50%, invuln 2 s;
else subtract and update the HUD; at ≤ 0 → stage fail (unless Second Wind triggers).

Player damage to enemies goes through one function `StageRunner.hit_enemies(center, radius,
amount, source_weapon)` which applies Executioner (+30% on enemies below 30% HP) when owned.

**Choke point for player hits:** `scripts/world/world_damage.gd :: hit(source, center, radius,
damage, weapon)` — in campaign solo, every player attack (melee, slam, ram, projectiles, bomb)
already calls `WorldDamage.hit(...)` with `source = player`. Add:
`Campaign.notify_world_hit(source, center, radius, damage, weapon)` at the top of `hit()` so the
runner can call `hit_enemies`. Do not duplicate hit logic in every weapon.

---

## 5. Upgrade tree (LOCKED structure)

Root (free, owned from the start): **City Breaker** — all PvE world damage caused by the player
×1.15 (single choke point: multiply `damage` in `WorldDamage.hit` when `Campaign.is_active()`
and the tree owns the root; this covers every weapon).

| Group | Node (cost) | Parent | Effect (exact numbers) |
|---|---|---|---|
| A | `demolition_charge` (120) | root | **New solo ability (F key).** Throws a bomb to the cursor (`aim_point`, max 14 m). Fuse 0.9 s after landing. Explosion radius **5.0**, world damage **240**, enemy damage **80**. Cooldown **14 s**. Visual: reuse the orange explosion + dust ring + shake; SFX `sfx_fulk_slam_impact` (existing). |
| A | `bigger_blast` (160) | demolition_charge | Bomb radius **5.0 → 7.0**, world **240 → 340**, enemy **80 → 120**, cooldown **14 → 12 s**. |
| A | `cluster_bombs` (200) | bigger_blast | On detonation spawns **2 bomblets** at ±2 m: radius 2.5, world 120, enemy 40, 0.35 s delayed fuse. |
| B | `aegis_shield` (120) | root | **New solo ability (G key).** Translucent bubble around the player for **3.0 s**: all incoming damage = 0; cooldown **20 s**. Bubble visual: unshaded cyan sphere (alpha 0.25, additive-ish), follows the player. |
| B | `shield_bash` (160) | aegis_shield | On shield activation: enemies within **2.5 m** are knocked back **4 m** and stunned **1.5 s** and take **50** damage. |
| B | `second_wind` (200) | shield_bash | Once per stage, a lethal hit is negated: HP set to **50%** max, invulnerability **2 s**, HUD flash "SECOND WIND". Resets every stage. |
| C | `adrenaline_rush` (120) | root | Walk & sprint speed **×1.15**; normal-attack cooldown **×0.90**. |
| C | `quick_cooldowns` (160) | adrenaline_rush | Cooldowns of Q, R, F, G **×0.75** (remaining time after each cast). |
| C | `executioner` (200) | quick_cooldowns | Enemies below **30%** HP take **+30%** damage from all player sources. |

Costs total: 1440 coins. Purchases: one click on an affordable node with owned parent deducts
coins and saves; checks are done locally in one function `Campaign.buy_node(id)` so the probe
can test rules headlessly.

**Solo-only isolation (LOCKED):** `Campaign.is_active()` is true only while a campaign stage
is running (`Campaign.active_stage != ""`). All modifiers (root ×1.15, C branch, F/G, executioner,
second wind, stars/coins) are read only when `is_active()` is true:
- `world_damage.gd`: `if Campaign.is_active() and source is Node: damage *= Campaign.world_mult()`
  and `Campaign.notify_world_hit(...)`.
- `player_controller.gd`: movement speed multiply, normal-attack cooldown multiply, Q/R/F/G
  cooldown multiply (all guarded), F/G input handling, aim/cursor unchanged.
- Nothing in `game_mode.gd` / PvP / Training reads `Campaign`.
- Training mode: unchanged (no tree, no F/G, no stage). Character switch 1–9 remains in training.

### Solo abilities — implementation notes
- New input actions in `project.godot`: `solo_ability_1` = F, `solo_ability_2` = G (keyboard; no
  conflict — verified F and G are unbound today). Only handled when `Campaign.is_active()`.
- `scripts/campaign/solo_abilities.gd` (or functions in `player_controller.gd`): `try_bomb()`,
  `try_shield()`, cooldown tracking (`_f_cd`, `_g_cd`), shield timer & bubble node. Expose
  getters `f_cd_left()`, `g_cd_left()`, `is_shielded()` for the HUD / runner.
- Bomb visual: a small sphere projectile (`scripts/campaign/campaign_bomb.gd`: green-grey
  cylinder using existing missile material or a simple StandardMaterial) attached to the world,
  travelling a Bézier arc from the player's shoulder to the target (reuse the curve pattern from
  `dustin_missile.gd`), blinking, then the explosion via existing `spawn_explosion` helper
  (`net_game.gd` has a static explosion builder — reuse or copy the 20-line version).
- F/G HUD slots: the campaign HUD shows two small square slots labelled `F` and `G` (hidden/empty
  if the ability is not owned) with cooldown digits; placed beside the existing Q/R slots.

---

## 6. Accounts & save (LOCKED: client blob + D1 storage)

- **Token (the "account"):** random UUID created on first launch, stored in `user://campaign.cfg`
  (Godot `user://` → on Web this is the browser's IndexedDB for the site origin, on desktop
  `%APPDATA%/Godot/app_userdata/NovaHa/`). Same browser + same PC = same account, like a browser
  game — no login screen, no password in v2.0.0. Clearing site data / switching browser or PC
  loses the account unless it is later upgraded to a named login (see below).
- **Display name (profile name, required by the owner):** the player has their own name, not a
  generic "Player". Save field `name` (1–16 chars, sanitized by the same `_clean_name` rules as
  the room roster). First launch generates a default like `Player-4821`; the player can edit it
  on the **campaign map screen** (a `PLAYER NAME` editable field in the header) and also in the
  Settings panel (`PLAYER NAME`). When joining/creating a room, the lobby's existing name inputs
  are **prefilled with the profile name** instead of "Player" (`scripts/ui/lobby_overlay.gd`
  `_player_name` initial value, `autoload/NetSession.gd` `_local_name` default, and the
  create/join confirm saves the typed name back to `Campaign.profile_name`); the host can still
  edit their lobby name for that room. Fallback when no name was ever set: "Player".
- **Upgrade path (v2.0.x, only if needed):** bind a username + password (or email/GitHub OAuth)
  to the same token, so the same progress can sign in on another browser/PC. Schema/API keep
  `name` and `token`; adding `login` fields later is additive. Not part of v2.0.0 — the owner's
  choice is "browser-persistent account + own display name first".
- **Save blob** (JSON, stored in D1 and mirrored in `user://campaign.cfg`):
  ```json
  {
    "v": 1,
    "name": "Player-4821",
    "coins": 0,
    "stars": 0,
    "clears": { "c1_1": 3, "c1_2": 2 },
    "nodes": ["breaker_instinct"],
    "hero": "cyt",
    "cosmetics_owned": [],
    "cosmetics_equipped": {},
    "second_wind_used": false
  }
  ```
  `stars` is the SUM of best stars per stage (derived, kept for convenience). `clears` maps
  stage id → best stars (1–3). `nodes` is the owned node ids (root always included). `hero`
  is the last picked hero (validated against CHARACTER_ORDER). `name` is the display name above.
- **Worker routes** (add to `server/worker/src/index.js`, same worker `novaha-room-server`):
  - `GET  /api/campaign/load?token=<uuid>` → `{ ok, save }` or `{ ok, save: null }`.
  - `POST /api/campaign/save` body `{ token, save }` → validates (coins 0..1_000_000, stages
    known, stars 1..3, nodes known ids, hero known, name 0..16 chars) → upsert
    `campaign(token, save, updated_at)` → `{ ok }`.
  - CORS: same-origin for the web build (www `novaha-room-server.novaha.workers.dev` is a
    different origin than `faha0401.github.io`) → add `Access-Control-Allow-Origin: *` and
    `OPTIONS` preflight for these two routes (the room worker already needs to be reachable
    cross-origin via WebSocket; HTTP needs explicit CORS headers).
  - D1 binding: `wrangler.toml` add
    ```toml
    [[d1_databases]]
    binding = "DB"
    database_name = "novaha-db"
    database_id = "<from wrangler d1 create novaha-db>"
    ```
    + `migrations/0001_campaign.sql`: `CREATE TABLE IF NOT EXISTS campaign (token TEXT PRIMARY KEY, save TEXT NOT NULL, updated_at INTEGER NOT NULL);`
    Deploy: `wrangler d1 create novaha-db` (needs the owner's OAuth login, already working),
    `wrangler d1 execute novaha-db --file migrations/0001_campaign.sql --remote`,
    `wrangler deploy`.
- **Client:** new autoload `Campaign` (`autoload/campaign.gd`, added in `project.godot`):
  - Load order: read local file → if online, `GET /api/campaign/load`; if server has a save and
    its stars/coins are ≥ local, use server; else push local **once** (server save absent).
    Offline (HTTP failed): local save only, a "offline" flag shown on the map screen.
  - Autosave: debounce 0.5 s after any change (`save()` → local file + POST when online).
  - API for UI/runner: `is_active()`, `active_stage`, `begin_stage(id)`, `end_stage()`,
    `finish_stage(stars, time)` → returns reward breakdown; `buy_node(id) -> {ok, reason}`;
    `can_play(stage_id)`, `stage_stars(id)`, `total_stars()`, `owned(node_id)`;
    `world_mult()`, `speed_mult()`, `attack_cd_mult()`, `cooldown_mult()`, `start_energy()`,
    `on_lethal()` (second wind), `consume_second_wind_flag(stage)`.
  - Signals: `changed`, `coins_changed`, `tree_changed`.
  - `stage_end`: runner calls `Campaign.finish_stage(...)`, then map/end UI reads the result.
- **Cheating stance:** solo is client-authoritative; the worker only stores the blob with caps.
  No PvP impact possible (campaign modifiers never apply online).

---

## 7. Screens & flow

- **Title → PLAY** currently opens the play menu (CREATE ROOM / JOIN ROOM / TRAINING / BACK).
  Add **CAMPAIGN** as the first entry (solo campaign). Training stays.
- **Map screen** `scenes/ui/campaign_map.tscn` + `scripts/ui/campaign_map.gd`:
  - Same visual language as the title/loading screens (arts from `assets/ui/loading/loading_*.jpg`,
    dark gradient, `UiStyle.FONT_PATH` Kaph font, pill buttons).
  - Header: `CAMPAIGN — CHAPTER 1: CORNER BLOCK`; top-right: coins `● 120` and stars `★ 4/9`.
  - Stage path: 4 node buttons in a simple left-to-right curve (positions fixed in code:
    (0.18,0.58) (0.38,0.42) (0.58,0.55) (0.80,0.38) of the panel); each shows number, name,
    earned stars (★★☆), a lock when not unlocked.
  - Bottom panel (selected stage): objective text, timer, star thresholds, rewards
    (`First clear: 70 ●` / `Repeat: 25 ●`), locked reason if any, a **HERO** selector
    (`‹ on9 man ›` cycles CHARACTER_ORDER, saved), and **START STAGE**.
  - Side buttons: **UPGRADE TREE**, **SHOP** (v2.0.1; hidden until owned), **BACK**.
- **Upgrade tree screen** `scenes/ui/upgrade_tree.tscn` + `scripts/ui/upgrade_tree.gd`:
  - Full-screen panel; drawn with `Control` (nodes as rounded rects, edges as lines, colors:
    owned = green border + bright fill, available = yellow border, locked = grey).
  - Node layout from `campaign.json` `pos` (x = tier 1..3 left→right, y = group A/B/C top→bottom).
  - Each node shows name, cost, one-line effect; click → buy (toast on failure: "NOT ENOUGH
    COINS" / "BUY <parent> FIRST"). Root shown prefilled as owned.
  - Header: coins; BACK returns to map. Tree purchases never start a stage.
- **Campaign HUD** `scenes/ui/campaign_hud.tscn` + `scripts/ui/campaign_hud.gd` (auto-created by the
  runner/level when `Campaign.is_active()`):
  - Top-center: objective (e.g. `DESTROY BUILDINGS 1/2`) + timer bar; top-left: stage name.
  - Player HP bar (reuses the HP-bar look from the PvP HUD) bottom-center; `F`/`G` ability slots
    beside `Q`/`R` (owned only) with cooldown digits.
  - End overlay: `STAGE CLEAR` + stars row + coins earned (`+120`), buttons **RETRY** / **MAP**;
    on fail: `STAGE FAILED` + reason (time / defeated) + **RETRY** / **UPGRADE TREE** / **MAP**.
  - All text English uppercase, matches existing HUD style.
- **Return flow**: MAP button → loads `scenes/ui/campaign_map.tscn` through the loading screen
  (`LoadingScreenScript.load_scene`). RETRY → reload main with the same stage. `Campaign.end_stage()`
  is called on transition (clears active stage & resets per-stage flags like second wind).
- Stage start: `Campaign.begin_stage(id)` then loading screen → `main.tscn`; in `main`'s level
  setup, the runner node (`scripts/campaign/stage_runner.gd`) sees `Campaign.active_stage != ""`
  and takes over: places the chosen hero, hides the training switcher (the `CHARACTER 1..9`
  overlay used training — it is only shown in training), disables 1–9 switching, spawns enemies,
  builds HUD.

---

## 8. Cosmetics shop (v2.0.1 — implement after the campaign release)

- 6 global skins (apply to every hero's material: multiply `albedo_color`/tint of the character
  material, or add an unshaded rim/emission colour): `Gold` (250 ●), `Chrome` (250 ●),
  `Shadow` (200 ●), `Radioactive` (200 ●), `Sunset` (150 ●), `Midnight` (150 ●).
- Save fields already exist (`cosmetics_owned`, `cosmetics_equipped` → `{"skin":"gold"}`).
- Shop screen `scenes/ui/campaign_shop.tscn` — grid of tiles with price, owned/equipped states;
  EQUIP/UNEQUIP buttons; BACK to map. Applied in `player_controller`/`remote_player` at model
  build (local only; PvP visuals show your own skin on your character; no gameplay effect).
- Cosmetic equip never changes stats; zero PvP impact.

---

## 9. Windows native export (parallel track after v2.0.0)

Problem: web is slow on player PCs (browser WebGL + ~70 MB pck download/unpack).
- Add `export_presets.cfg` preset **Windows Desktop** (x86_64, `embed_pck=true`, console off,
  icon `icon.svg`/`assets/ui/icon` if present). Output: `export/windows/NovaHa.exe` (single file).
- `tools/export_windows.ps1`: runs `godot --headless --export-release "Windows Desktop"
  export/windows/NovaHa.exe`, zips the exe (`NovaHa-vX.Y.Z-win64.zip`) in `export/` (gitignored),
  prints path.
- Cross-play: connects to the same `wss://novaha-room-server.novaha.workers.dev` room worker and
  the same `/api/campaign/*` HTTP routes — WebSocket/HTTP work natively in Godot; no code change
  expected (verify in-game create/join + campaign load/save on the exe).
- 60-second smoke: run the exe in a window, create a room, load map screen.
- Out of scope: code signing, installers (Inno Setup later), auto-update.

---

## 10. Implementation order & milestones (each ends with probes + smoke + docs)

| # | Milestone | Deliverables | Done when |
|---|---|---|---|
| M1 | **Campaign data + save core** | `config/campaign.json`, `autoload/campaign.gd` (+project.godot autoload & F/G actions), `scripts/campaign/` skeleton, probe `tools/campaign_probe.gd` (rules only, headless) | Probe: rewards (first/repeat/star bonus), star calc, unlock gate, buy_node (parent+coins), persistence roundtrip local file all pass; `Campaign.is_active()==false` outside a stage. |
| M2 | **Stages 1-1..1-3 playable** | map screen, stage runner, robot/clone/tank enemies, campaign HUD, end overlay, loading-screen transitions | Headless `tools/campaign_stage_probe.gd` simulates each stage's win/fail/time paths; windowed render (`--write-movie`) proves 1-1, 1-2, 1-3 visually; main smoke clean. |
| M3 | **Upgrade tree + F/G abilities** | tree screen, tree modifiers, `solo_abilities`, HUD F/G slots; 1-4 included | Probe: each node's effect (world_mult, speed, cooldown mult, bomb/shield/bash/second wind/executioner), tree screen buy flow; `campaign_stage_probe` 1-4; PvP regression gate PASS (proves isolation). |
| M4 | **v2.0.0 release** | README + release notes (`config/release.json` 2.0.0), docs (`docs/pvp-spec.md` §12 campaign notes optional, this plan kept), AGENT_SYNC entry, full gate, GitHub Pages release, live pck verify | `tools/run_pvp_checks.ps1` PASS + campaign probes PASS + live pck matches + map/tree/HUD renders visibly correct. |
| M5 | **v2.0.1 cosmetics** | shop screen, 6 skins, save fields, render/equip | Probe + windowed render of shop & skinned character; release. |
| M6 | **Windows export** | export preset + script + zip; smoke exe | Exe runs, joins a room & loads campaign save. |

Order note: the map screen and tree screen are UI work — the "ui" desk agent can take M2's map
screen and M3's tree screen while the lead does data/runner/enemies; whichever way, the rules
(`Campaign`) and data (`campaign.json`) land first so both sides agree.

---

## 11. Verification checklist (also the hand-off for any agent)

- **Rules probe** (`tools/campaign_probe.gd`, SceneTree headless): create Campaign in offline mode;
  assert: star formula (times exactly at thresholds), first vs repeat rewards, star bonus only on
  first clear, `best_stars` only increases, unlock rules (after + total stars for 1-4), buy_node
  (no parent → refusal; insufficient coins → refusal; already owned → refusal; success deducts),
  world/speed/attack_cd/cooldown multipliers for each owned node set, second-wind flag semantics.
- **Stage probe** (`tools/campaign_stage_probe.gd`): instantiate a minimal world or the full
  `main.tscn` headless with `Campaign.begin_stage("c1_1")` etc.; call runner helpers directly
  (`_on_building_destroyed`, spawn enemies and kill via `hit_enemies`, tank hp → 0 so it dies,
  time-over → fail). Assert HUD-facing state (objective_text, time_left), end result (stars,
  reward) and that `finish_stage` persists.
- **Isolation probe:** with a fresh save + all nodes owned, verify `Campaign.is_active()==false`
  after `end_stage()`; assert `world_damage` multiplier = 1 when inactive; `game_mode` PvP table
  untouched (`pvp_probe` / gate untouched).
- **UI render checks** (`--write-movie` + `View` images): title → play menu shows CAMPAIGN; map
  screen (locked/available/cleared states, coins in header); tree screen (owned/available/locked
  with edges); HUD in 1-1 (objective + timer + HP) and 1-2 (wave text); end overlay for clear
  and fail; upgrade tree after buying 2 nodes shows coins deducted; map updates.
- **Full regression:** `powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_pvp_checks.ps1`
  (all existing probes) before release; main scene smoke `--quit-after 45`; no new `SCRIPT ERROR`.
- **Web export & release:** `tools/release_web.ps1 -Backend github` (GitHub Pages only), verify
  live `index.pck` size matches the log; bump `config/release.json`, `project.godot` version,
  README notes. Worker deploy via wrangler (D1 create + migrate + deploy) once, before release
  (do it only when the owner's Cloudflare login is active).

## 12. Risks & mitigations

- **Scope creep** → 4 stages only; cosmetics only after v2.0.0; Windows export separate.
- **PvP balance leak** → all reading of `Campaign` guarded by `is_active()`; gate proves it.
- **Enemy AI bugs (stuck/slide)** → keep steering simple (direct chase + raycast sidestep, world
  is a mostly flat street); enemies that fall out of the world get removed; spawn on ground by
  raycast; probes cover spawn/hit/death paths.
- **Save loss across devices** → token + server blob; local fallback; map shows offline badge.
- **Worker/D1 deploy needs the owner's OAuth** → do it in one step when the owner is around; the
  game works offline on local save meanwhile (web keeps local save in the browser too).
- **Performance on air (1-4 many enemies)** → max 4 robots + 2 clones; all reuse existing meshes;
  no new shaders except the simple shield sphere.

## 13. Decisions LOCKED (no questions while implementing)

1. 4 stages in chapter 1, chapter name "Corner Block"; stage 4 requires ≥ 4 total stars.
2. Tree: root + 3 branches × 3 nodes = 9 nodes (+root); costs 120/160/200; A = bomb (F),
   B = shield (G), C = passive. Numbers in §5 are final unless a probe shows a bug.
3. Coin economy: first-clear 70/110/140/200, repeat 25/35/45/60, star bonus +10 per star above 1★
   (first clear only). Coins buy tree nodes (and cosmetics in v2.0.1).
4. Hero choice on the map screen (any of the 9); no 1–9 switch during a stage.
5. PvP & Training completely unaffected; all campaign modifiers only when `Campaign.is_active()`.
6. Save: client-authoritative blob, token UUID in `user://campaign.cfg`, Cloudflare D1 storage
   via `GET /api/campaign/load` + `POST /api/campaign/save` with CORS.
7. All new UI text is English (matches existing UI); no localization.
8. Cosmetics (6 skins) are v2.0.1; Windows native export is a parallel track after v2.0.0.
9. Chosen hero and stage selections persist in the save; failed stage can be retried instantly.
10. Stage rules live in `config/campaign.json` — tuning after playtests is a data-only edit.
11. **Account model (v2.0.0, owner's choice):** browser-/PC-persistent token account (same browser on
    the same PC = same account, like a browser game) **plus** a player-chosen display name —
    not an anonymous "Player". No password/login screen in v2.0.0; an upgrade to a named login
    bound to the token is a v2.0.x option only if the owner asks later.
12. **Default room name = profile name:** the lobby create/join name fields and `NetSession`
    default are prefilled from the saved profile name (fallback "Player"); confirming a room
    create/join with a non-empty name updates the saved profile name. Editing it does not
    change PvP gameplay.

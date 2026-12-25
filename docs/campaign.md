# Campaign (v2.0.0) — implementation notes

Player-facing overview lives in `README.md`; the design rationale and locked decisions are in
`docs/v2-0-plan.md`. This file is the map of the code as shipped.

## Data & rules

- `config/campaign.json` — chapter data: `chapter {id, name:"Corner Block"}`, 4 stages
  (`c1_1`..`c1_4` with `enemies`, `stars`, `reward`, `unlock`), `enemies` tuning, `player` hp,
  `solo_abilities` (bomb / shield / second_wind / passives numbers) and `tree {root, nodes}`
  (root `breaker_instinct` "City Breaker" + 3 branches of 3 nodes each:
  `demolition_charge → bigger_blast → cluster_bombs`, `aegis_shield → shield_bash → second_wind`,
  `adrenaline_rush → quick_cooldowns → executioner`). Stage rules are data-only.
- `autoload/campaign.gd` (`/root/Campaign`) — rules engine: save schema, stars (`stars_for_time`),
  rewards (`finish_stage`), unlock (`can_play`: previous stage cleared + total stars ≥
  `unlock.stars_total`), `buy_node`, modifiers (`world_mult`, `speed_mult`, `attack_cd_mult`,
  `cooldown_mult`, `executioner_threshold`, `executioner_bonus`, `on_lethal`,
  `consume_second_wind_flag`), hero pick (`hero`, `set_hero`), profile name
  (`profile_name`, `set_profile_name`), `add_coins`, `reset_save`.
  - Save: `user://campaign.cfg` (`[profile]` token/name/coins/stars/nodes/hero/clears).
    `save_path`, `offline`, `net_enabled` are probe/test hooks (`set_offline` not present:
    probes set `net_enabled = false` and `save_path` directly).
  - Cloud: `GET https://novaha-room-server.novaha.workers.dev/api/campaign/load?token=` and
    `POST .../api/campaign/save` (worker URL derived from `API_BASE`).
- Stage flow: `Campaign.begin_stage(stage_id)` (checks `can_play`) → `is_active() == true` →
  `finish_stage(stars, time)` → `end_stage()`. `is_active()` is the isolation switch: every
  gameplay hook below is a no-op outside a campaign stage, so PvP is untouched.

## Runtime files

- `scripts/campaign/stage_runner.gd` + node `CampaignRunner` in `scenes/main.tscn` (group
  `campaign_runner`): timer, enemy list, objectives, win/fail, HUD updates. Spawns
  `scripts/campaign/enemy_{robot,clone,tank}.gd` (extend `enemy_base.gd`), `campaign_shell.gd`,
  `campaign_bomb.gd`; child `SoloAbilities` (`solo_abilities.gd`) handles F (bomb at cursor) /
  G (Aegis shield + bash) with ownership + cooldowns.
- `scripts/ui/campaign_hud.gd` — stage name, objective + countdown, HP bar, F/G slots, end overlay
  (RETRY / UPGRADE TREE / MAP; UPGRADE TREE hidden on clear).
- `scripts/ui/campaign_map.gd` + `scenes/ui/campaign_map.tscn` — chapter map (stage buttons,
  stars, coins, name field, hero picker, START STAGE). Entered from Title → PLAY → CAMPAIGN.
- `scripts/ui/upgrade_tree.gd` + `scenes/ui/upgrade_tree.tscn` — tree screen (edges in `_draw`,
  background uses `show_behind_parent` so the edges stay visible).
- Hooks (behind `Campaign.is_active()`):
  - `scripts/world/world_damage.gd` — player world damage × `world_mult()`;
    `runner.on_player_world_hit(...)` lets stages count building destruction.
  - `scripts/characters/player_controller.gd` — `speed_mult`, `attack_cd_mult`, `cooldown_mult`,
    executioner bonus on enemy damage, F/G via `solo_ability_1/2` → runner `SoloAbilities`,
    `_pvp_lock_switching()` true in campaign (character fixed to the chosen hero).
- Worker: `server/worker/src/index.js` routes `/api/campaign/load|save` (CORS + validation, D1
  table `campaign(token PK, save TEXT, updated_at)`; migration
  `server/worker/migrations/0001_campaign.sql`, binding `DB` in `server/worker/wrangler.toml`).

## Tests

- `tools/campaign_probe.gd` — rules only (SceneTree headless, `--fixed-fps 60`): 73 checks.
- `tools/campaign_stage_probe.gd` — headless simulation of all 4 stages incl. win/fail/timeout,
  second wind, executioner, bomb/shield/bash, enemy counters: 53 checks.
- Both are in `tools/run_pvp_checks.ps1` (after `cyt_ult_probe`) so the full gate covers
  campaign + PvP isolation.

## Cosmetics (v2.0.1)

- `config/campaign.json` -> `cosmetics`: six global skins `{id, name, cost, color}` (Gold/Chrome 250,
  Shadow/Radioactive 200, Sunset/Midnight 150). `color` is a multiply tint applied to the albedo of
  every character surface (`Player._apply_skin_tint` / `_tint_meshes`, `player_controller.gd`).
- `Campaign` API: `cosmetics()`, `cosmetic(id)`, `owns_cosmetic(id)`, `equipped_skin()`,
  `skin_tint()`, `buy_cosmetic(id)` (spends coins, returns `{ok, reason, cost, coins}`),
  `equip_skin(id)` ("" unequips; refuses unowned). Save fields `cosmetics_owned` (array of ids) and
  `cosmetics_equipped` (`{"skin": id}`); `_normalize_save` drops unknown ids / unowned equips.
- Shop screen: `scenes/ui/campaign_shop.tscn` + `scripts/ui/campaign_shop.gd`, opened with the
  SKINS button on the campaign map. Purely local visuals: no stats, no PvP effect; other players
  do not see your skin (not synced).
- Tests: `tools/campaign_probe.gd` covers cosmetics (12 checks added -> 84 total) and
  `tools/campaign_stage_probe.gd` covers the stages (53 checks).

## Windows native export (parallel track, added v2.0.0)

- `export_presets.cfg` preset `Windows Desktop` (embed pck, include `config/*.json`, exclude
  tools/addons/dev-notes/export). Build with `powershell -File tools\export_windows.ps1`
  -> `export/windows/NovaHa.exe` + `export/NovaHa-v<version>-win64.zip`.

## v2.0.3 — harder stages, levelled skill tree, self-update

- **Harder / longer stages** (config/campaign.json, rewards unchanged): 1-1 demolish 3 buildings in
  75 s (3★ ≤ 38 s, 2★ ≤ 55 s); 1-2 four robot waves in 150 s (90/115); 1-3 tank with 500 HP in 150 s
  (90/115); 1-4 demolish 4 buildings in 120 s while a Justsome clone and a robot harass you every
  12 s (max 5, 3★ ≤ 80 s, 2★ ≤ 105 s). enemies.robot hp 120 / speed 4.4; enemies.tank hp 500.
- **Skill tree levels**: every node has levels: [{cost, desc, ...values}] (root
  reaker_instinct 3 levels: world ×1.15/1.20/1.28, cost 0/150/300; other nodes 3 levels with
  escalating numbers and cost). Save 
odes is now a dictionary id -> level (root forced ≥ 1);
  _normalize_save still accepts the old array form (→ level 1). Campaign gained
  
ode_level(id), 
ode_max_level(id), 
ode_level_def(id, n), 
ode_value(id, key, fallback),
  
ode_next_cost(id); uy_node returns {ok, reason: unknown|max|parent|coins, cost, coins, level}.
  solo_abilities.gd / campaign_bomb.gd (cluster count) / stage_runner.gd (second wind values,
  executioner) read 
ode_value at use time. Worker alidateSave stores nodes as a dictionary.
- **Skill tree UI** (scripts/ui/upgrade_tree.gd): rounded icon nodes (ssets/ui/skill tree/…,
  Icon set 2/64 px; root star + alarm from Icon set 1/64 px), 3-level label under each node,
  HSR-style right panel (icon, name, level, cost/state, current-level description, next-level
  description, LEVEL UP button). Click a node to select it (shows description); click it again to
  spend coins and level up; panel button does the same.
- **Fresh profile = 0 coins** (only the free root node). The polluted local/cloud save was reset.
- **Windows self-update** (scripts/ui/app_updater.gd, title screen UPDATE button): checks
  https://api.github.com/repos/Faha0401/NovaHa/releases/latest, expects asset
  NovaHa-v<version>-win64.zip, downloads to user://update, extracts to user://update/app,
  writes pply_update.bat (waits for the old process, swaps the exe, restarts, self-deletes),
  launches it and quits. Web/editor are no-ops. Probe 	ools/app_update_probe.gd.

### v2.0.4 UI fix
- `upgrade_tree.gd`: `_p_btn.clip_text = true` + ellipsis, `_p_state.clip_text = true`, locked button text shortened to "LOCKED - PREVIOUS NODE" - a long label no longer widens the PanelContainer past its 376 px column (panel stays 860..1236 on the 1280 canvas).

### v2.0.5 self-update fix
- `app_updater.gd build_apply_script`: CRLF batch, step log in `%TEMP%\novaha_update.log`, retry loops for `move` (up to 30 s) and `copy` (up to 30 s, restores the old exe on failure), launch via full `%SystemRoot%\System32\cmd.exe` path. The v2.0.3/2.0.4 helper tried `move /Y` once right after the process vanished from `tasklist` and silently gave up when Windows still held the exe image for a moment.

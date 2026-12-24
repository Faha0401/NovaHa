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

## Not yet shipped (v2.0.1 / parallel)

- Cosmetics shop (6 skins, coins): add a `cosmetics` list in `config/campaign.json`, shop screen
  from the map, and a character tint/effect hook in `player_controller.gd`.
- Windows native export: add a `Windows Desktop` preset to `export_presets.cfg` +
  `tools/export_windows.ps1` (zip the exe under `export/`); cross-play uses the same room worker
  and `/api/campaign/*` routes.

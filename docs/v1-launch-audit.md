# NovaHa v1.0 Launch Audit (2026-12-19)

Full-office audit requested by the owner before the v1.0 launch: every desk (UI, Audio, GameFlow, 3D) audited
its own lane; the Lead cross-checked the rest (live Web build, docs, solo/training flow, code). Two lists:
**CRITICAL** (launch blockers / high-impact — fixed in this wave unless noted) and **POTENTIAL** (next cycles).
Per-desk raw reports live in `dev-notes/audits/v1-<ui|audio|gameflow|3d>.md` (gitignored working notes).

Base for the audit: main `9890259`, Web release `gh-pages c38459b` (`index.pck` 91,551,656 B, `index.wasm` 32,012,415 B).

## CRITICAL — fixed in this wave

| ID | Lane | Issue | Fix |
|---|---|---|---|
| A1 | Audio | Saved audio bus volumes were only applied when the Settings panel was first built, so title/training/first match ignored saved volumes (`settings_panel.gd` `_load_settings` was the only restore). | Static `SettingsPanelScript.apply_saved_audio()` (`scripts/ui/settings_panel.gd`) called from `Music._ready`, `title_screen._ready`, `pause_menu._ready`. |
| A2 | Audio | `title_screen._ready` never restarted the menu theme: returning to title after a room closes / master leaves kept combat/victory music or silence. | `Music.play_menu()` in `title_screen._ready` (idempotent). |
| C1 | UI | Fresh boot showed the OS cursor on the title until SETTINGS was opened or a match entered (`GameCursorScript.ensure()` was missing on the title). | `GameCursorScript.ensure(get_tree())` in `title_screen._ready`. |
| C2 | UI | Key rebinding had no conflict check: two actions could share a key (e.g. Forward & Back both S = net-zero movement). | `settings_store.rebind` now resolves conflicts (swap) and never leaves duplicate keys; probe extended. |
| C3 | UI | Fullscreen checkbox restored from `settings.cfg` instead of the real window state (Web Esc / refresh drift). | Checkbox reflects the actual window mode; saved value is only a boot-time request. |
| C4 | UI | Hard-coded key hints (HUD, scoreboard, spectate, loading tip, roster keys) ignored rebinding. | Hints built from `SettingsStore.get_key_text(action)`; default text unchanged. |
| C5 | UI / Lead | PLAY menu still had a dead disabled "COMING SOON" button. | Removed `ComingSoon2` from `title_screen.tscn` + its style/onready lines; `MenuStage` shrunk; comment updated. |
| G1 | GameFlow | Unexpected WebSocket close mid-match silently froze the client (NetSession only set idle + error; no signal; recovery required Esc→Main Menu). | NetSession emits `room_left("Connection lost")` on unexpected close; `GameMode._on_room_left` → loading → title; title shows a CONNECTION LOST notice. |
| G2 | GameFlow | Host trusted client messages: `shreq` uncapped shield, `hreq` arbitrary sphere/radius, `lreq` arbitrary origin, `sreq` repeatable stun. | Host-side clamps in `game_mode._on_game_message`: shield count n ≤ 5 (legit cross-shield is 5), dur ≤ 6 s; stun ≤ 3 s; hit centre and laser origin must be within 4.0 m XZ of the sender's host-authoritative position; laser length ≤ 120. Sweep (`hsw`) requests stay unclamped (remote projectiles/vehicles legitimately hit far from the sender) — documented residual. |
| G3 | GameFlow | Ended room stayed listed & joinable while the host sat on the end screen; late joiner stranded. | Worker `_endRoom` + local `room_server._end_match` keep `started = true` and set `ended = true`; ended rooms stay unlisted and joins are rejected ("Room <code> has ended"); host leave still closes the room. Worker redeployed (2026-12-19). |
| D2 | GameFlow / 3D | Client body visible at the default spawn before the host spawn row (pending flag no-op when `_player == null`, cleared unconditionally). | `_spawn_pending` latched in a member var until the first `s` spawn row is applied; lifecycle probe updated. |
| D3 | 3D | Cyt R cast while a dome was already active ate the full 20 s cooldown and spawned nothing. | Cast gated before `_begin_skill` (no cooldown/duration consumed, no second dome); cooldown probe added. |
| D1 | 3D / Lead | Gate flakiness: `fx_probe` (`host_remote_throw_playing -1.0`), `lifecycle_probe` spawn / sudden-ring / spectate checks raced. | `fx_probe` polls until the remote throw player is playing; `lifecycle_probe` latches/pins (host pinned at the current circle centre, roster poll). Probes re-run 2–3×. |

## CRITICAL — verified / documented, no code change needed

- **A3 Web audio (Sample playback)** — verified in a real browser (see Audio desk report): no console audio errors;
  AudioContext running; players advance. Residual risk noted below (positional audio on Web Sample playback).
- **Solo training flow** — label/entry verified (`TRAINING` → `NetSession.start_solo` + combat music + loading → main.tscn).
  Free-roam solo (no zone/HP); the training-only roster switch works (1–7), hidden in rooms.
- **Cyt domain wall** — `domain_wall_probe` ALL PASS (sprint max horizontal 7.417 vs wall 8.0, flight capsule top 7.982,
  expiry 12.13 m, remote fx 7.472 m, one dome). Residual: a first-person camera on the body centreline can sit up to
  ~0.45 m inside the shell; flyers resting on the roof are not pushed off.

## POTENTIAL — next cycles

### UI
- Rebind swap toast / feedback; mouse buttons cannot be rebound; single sensitivity slider (no invert); CONTROLS list scrolls (7.5/19 rows visible); no mobile/touch support; pck 91.5 MB uncompressed; PLAY stage has no Esc back; first-click pointer lock UX; pause layer 30 covers the room-closed popup layer 11.
- Metadata: index.html only has `<title>NovaHa</title>` (no description / og tags).

### Audio
- B1 Music slider default 1.0 vs Music bus −3 dB (first drag jumps +2.55 dB); B2 "Voice" bus slider controls nothing; B3 orphan `assets/audio/sfx/P2/police.wav` (~1.97 MB) + unused `sfx_john_ult_cast` mapping; B4 shared `Johnma_Ult.wav` loop flag mutated by Music; B5 remote gaps (footsteps local-only, kaho_boot no net fx, cross shield, cola); B6 victory double (sfx_victory + victory.mp3); B7 ult-music timer ignores pause; B8 probe teardown noise (ObjectDB leaks); B9 Sfx 3D defaults unit_size 6 / max 30; B10 `stop_music` unused.
- A3 residual: positional audio on Web Sample playback should be listened to on a real device (audio desk verified engine state only).

### GameFlow / networking
- Slow-loader (>15 s) client hits `LOAD_BARRIER_TIMEOUT` and never receives `s` spawn rows; `leave_to_title_keep_room` dead code; connect-failure text loses the URL (`_ws_url` cleared before `_fail`); `_leaving` race reset on room broadcast; room list has no mode; refresh = leave; worker `_sync` single-writer; rejoin unsupported; server-side authority/validation (worker still purely relays; host clamps added in G2); tick clock / interpolation buffer; shard state sync for late joiners.

### 3D / world
- Char switch during a wind-up await (`player_controller.gd` car_spawn_delay / slam_hit_time); camera 7.792 vs dome wall 8.0; headless main load 5.5–12.7 s (per-shard trimesh); Web perf unverified; police car spawn y not ground-snapped; ~36 city instances × 16–24 shard StaticBody3D colliders; `tools/buildings_probe.gd` needed an autoload-safe rewrite; remote animations for ult casts; domain shell is a hemisphere (flyers can sit on top).

### Docs
- GDD originally described a 3-character concept (now marked historical at top); multiplayer-plan "Not yet" sections updated to current truth; README status roster/netcode lines corrected. Keep `dev-notes/audits/*` only as working notes.

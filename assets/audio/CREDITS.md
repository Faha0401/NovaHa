# Audio credits

Sound effects in `assets/audio/sfx/` and the music in `assets/audio/music/` were
provided by the project owner (2026-12-17) and renamed/placed for the game (see
README "Audio (SFX)" and "Audio (Music)"). `assets/audio/voice/` is still empty.

## Tier 1 (base set, `assets/audio/sfx/`)

| Asset id | Source file | Notes |
|---|---|---|
| `sfx_ui_click.wav` | `Menu_Button.wav` | 48 kHz stereo, 0.69 s |
| `sfx_countdown_tick.wav` | `Tick_Sound.wav` | 48 kHz stereo, 0.69 s |
| `sfx_countdown_go.wav` | `Start_Bell_Ring.wav` | 44.1 kHz stereo, 3.25 s |
| `sfx_hit_marker.wav` | `Hit_Sound.wav` | 44.1 kHz mono, 0.70 s |
| `sfx_death.wav` | `Bone_Crack_sound_effect.wav` | 44.1 kHz stereo, 3.62 s |
| `sfx_cyt_slam_impact.wav` | `Cyt_Attack.wav` | 44.1 kHz mono, 0.93 s |
| `sfx_fulk_slam_impact.wav` | `Fulk_Slam.wav` | 44.1 kHz stereo → **downmixed to mono** (3D) |
| `sfx_fulk_ult_jump.wav` | `Faha_Ult_Jump.wav` | 44.1 kHz stereo → **downmixed to mono** (3D), 3.03 s |
| `sfx_kaho_laser.wav` | `WongGauBeam.wav` | 44.1 kHz mono, 0.78 s |
| `sfx_kaho_boom.wav` | `WongGauExplosion.wav` | 44.1 kHz mono, 0.44 s |
| `sfx_building_break.wav` | `Building_Fracture.wav` | 44.1 kHz mono, 1.84 s |

`sfx_fulk_ult_slam` is an alias of `sfx_fulk_slam_impact` (Fulk's normal slam and
ult slam use the same sound, as requested).

## Tier 2 / Tier 3 drops (`assets/audio/sfx/P2/`, `assets/audio/sfx/T3/`)

The `P2/` and `T3/` folders keep the owner's original file names; `autoload/sfx.gd`
maps them to ids through its `FILES` table.

| Asset id | Source file | Notes |
|---|---|---|
| `sfx_swing_light` | `P2/John_yoga_throw_sound.wav` | 44.1 kHz mono, 0.47 s — John Ma & Yoga throw (shared) |
| `sfx_paksum_slap` | `P2/justsome_slap.wav` | 22.05 kHz stereo, 1.35 s |
| `sfx_paksum_dash` | `P2/Dash.wav` | 44.1 kHz stereo, 2.30 s — Justsome's normal Q dash |
| `sfx_paksum_ult_dash` | `P2/Justsome_Ult_Dash.wav` | 44.1 kHz mono, 2.41 s — dash while in ult |
| `sfx_john_ult_cast` | `P2/Johnma_Ult.wav` | 44.1 kHz mono, 10.75 s — **also used as John's looping ult music** (`Music.play_ult_theme("john", …)`) |
| `sfx_yoga_drink` | `P2/yoga_drink.wav` | 44.1 kHz mono, 1.85 s |
| `sfx_vomit_splat` | `P2/vomit.wav` | 44.1 kHz stereo, 1.07 s |
| `sfx_police_car_launch` | `sfx_police_car_launch.wav` (synthesized by `tools/make_police_siren.py`) | 48 kHz mono, 1.10 s — one-shot whoop played at the police car spawn point |
| `sfx_police_siren` | `sfx_police_siren.wav` (synthesized by `tools/make_police_siren.py`) | 48 kHz mono, 2.40 s loop (hi-lo 990/660 Hz) — 3D siren following the car (`police_car.gd` `Siren`, 65 m range) |
| `sfx_pickup_heal` | `P2/minecraft-pickup.wav` | 48 kHz stereo, 0.58 s |
| `sfx_victory` | `P2/Winning.wav` | 44.1 kHz stereo, 2.04 s |
| `sfx_defeat` | `P2/losing_sound.wav` | 48 kHz stereo, 2.11 s |
| `sfx_shield_block` | `T3/block_hit.wav` | 48 kHz stereo, 0.71 s |
| `sfx_fulk_punch` | `T3/punch.wav` | 44.1 kHz stereo, 0.86 s |
| `sfx_hit_flesh` | `sfx_hit_flesh.wav` (first hit of `T3/mc.wav`, trimmed + faded) | 44.1 kHz stereo, 0.39 s — local player takes damage. The source `T3/mc.wav` holds two hit sounds back to back (0.09–0.45 s and 0.96–1.05 s), which played as a doubled hurt cue; the trimmed file keeps only the first hit and the original stays in `T3/` untouched. |
| `sfx_ui_error` | `T3/error.wav` | 48 kHz mono, 0.32 s |

Not hooked (dropped by owner decision): the zone-warning ring cue and the respawn cue.

## Music (`assets/audio/music/`)

| Theme | File | Source | Notes |
|---|---|---|---|
| menu | `lobby.ogg` | `the_unfinished_save_slot.ogg` | title screen + lobby, looped |
| combat | `combat.mp3` | `coffee_cup_combat.mp3` | PvP countdown + match, looped |
| victory | `victory.mp3` | `the_winners_polished_grin.mp3` | match-end screen for the winner, looped |

John Ma's ult theme is `assets/audio/sfx/P2/Johnma_Ult.wav` (same file as
`sfx_john_ult_cast`), looped over a ducked combat theme for the ult duration.

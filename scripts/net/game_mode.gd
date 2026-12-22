extends Node
## PvP phase 2 match controller (host-authoritative), per docs/pvp-spec.md.
##
## The host runs the match: countdown, HP, respawns, zone, health packs, stun
## resolution, kill feed, match end. Clients send hit requests and receive a
## 10 Hz `gm` tick plus one-shot events; the host applies the same state
## locally and emits the same signals so UI code is symmetric on both sides.
##
## UI hookup (read-only contract): connect to the signals below and read getters.
## Signals are emitted on every peer (host and clients) whenever state changes.
## Do not rely on per-frame polling for feed entries — use the signal payloads.

signal match_state_changed(state: String)         # "countdown" | "active" | "ended"
signal countdown_changed(seconds: float)           # during countdown only
signal hp_changed(peer_id: int, hp: float, max_hp: float)
signal stun_changed(peer_id: int, seconds: float)  # 0 when stun ends
signal kill_feed_event(killer: Dictionary, victim: Dictionary, weapon: String)
signal respawn_changed(peer_id: int, seconds_left: float)
signal zone_changed(center: Vector3, radius: float, shrink_left: float)
signal match_ended(result: Dictionary)
signal leaderboard_changed(rows: Array)
signal local_dead_changed(dead: bool)
signal local_respawned()
signal local_protection_changed(seconds_left: float)
signal pickup_changed(active: Array)
## Local (attacker side) confirmation that our attack landed on a player.
signal local_hit_confirmed(victim_id: int, damage: float, weapon: String, killed: bool)
## Local player took damage (victim side): drives screen shake + red flash.
signal local_damaged(amount: float, hp: float, max_hp: float)
## Local player's cross shield absorbed an attack.
signal shield_blocked()
## v1.4 Dustin tank (host): the tank's shield HP changed (hp 0 = tank gone).
signal tank_hp_changed(peer_id: int, hp: float)
## v1.4 Dustin tank (host): the tank was destroyed at `position` (eject + blast).
signal tank_destroyed(peer_id: int, position: Vector3)

const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const BalanceScript := preload("res://autoload/balance.gd")
const TITLE_SCENE := "res://scenes/ui/title_screen.tscn"
const TICK_INTERVAL := 0.1
const HIT_REQUEST_MS := 45
const STUN_REQUEST_MS := 120

const MAX_HP := 100.0
const COUNTDOWN_TIME := 3.0
## Loading barrier: the host waits (up to this long) for every player's scene
## to report ready before starting the 3 s countdown.
const LOAD_BARRIER_TIMEOUT := 15.0
## Sudden death: after the final zone hold the ring closes to zero and the
## whole map becomes the outside zone (nobody can outrun it).
const SUDDEN_DEATH_TIME := 20.0
const BR_GRACE := 15.0
const ZONE_TICK := 0.25
const ZONE_DPS := 10.0
## Playable city footprint in world x/z (see scenes/world/city.tscn): the paved
## block grid (x -25..18.3, z -9.3..30.7 = road, pavement, park and court
## tiles). Two road spurs poke out to x=-28.3 (West A, z 14..17.3) and z=34.0
## (Branch03, x -1.7..1.7); they stay walkable but are outside the ring rect.
const WALK_MIN := Vector2(-25.0, -9.3)
const WALK_MAX := Vector2(18.3, 30.7)
## BR ring: the centre is clamped inside WALK_MIN..WALK_MAX and the radius so
## the whole circle stays in the playable rect (<= distance to the nearest
## edge). Start = rect centre, radius = largest inscribed circle (20 m, half
## the 40 m z extent); the old 36 m ring covered ground far outside the city.
const ZONE_START_RADIUS := 20.0
const ZONE_START_CENTER := Vector3((WALK_MIN.x + WALK_MAX.x) * 0.5, 0.0, (WALK_MIN.y + WALK_MAX.y) * 0.5)
const ZONE_MIN_RADIUS := 6.0
const ZONE_HEIGHT := 24.0

const BRAWL_KILL_LIMIT := 15
const BRAWL_TIME_LIMIT := 300.0
const BRAWL_RESPAWN := 3.0
const PROTECT_TIME := 2.0

const PACK_HEAL := 30.0
const PACK_RESPAWN := 20.0
const PACK_PICK_RADIUS := 1.5

# --- v1.4 abilities (Dustin Q / tank, Banana Man peel / stain / stealth) -----
# Compiled fallbacks; _apply_balance() overrides them from dustin.* / banana.*.
const DUSTIN_Q_RANGE := 20.0
const DUSTIN_Q_CONE_DEG := 25.0
const DUSTIN_Q_COUNT := 3
const DUSTIN_Q_DELAY := 0.8
const DUSTIN_Q_STAGGER := 0.04
## v1.5.2: missiles only track their locked target for this long after the cast
## (0.7 s); after that their landing point is frozen so a moving target can
## dodge the rest of the flight.
const DUSTIN_Q_TRACK_TIME := 0.7
const DUSTIN_Q_RADIUS := 1.7
const DUSTIN_Q_PVP := 9.0
const DUSTIN_TANK_HP := 150.0
const DUSTIN_TANK_EJECT_DAMAGE := 18.0
const DUSTIN_TANK_EJECT_STUN := 1.0
const DUSTIN_TANK_EXPLODE_RADIUS := 3.0
const DUSTIN_TANK_EXPLODE_PVP := 15.0
const DUSTIN_TANK_PVP_MIN := 22.0
const DUSTIN_TANK_PVP_MAX := 35.0
const BANANA_STAIN_MAX := 5
const BANANA_STAIN_PVP := 12.0
const BANANA_STAIN_DECAY := 5.0
const BANANA_PEEL_LIFETIME := 8.0
const BANANA_PEEL_MAX := 2
const BANANA_PEEL_RADIUS := 0.9
const BANANA_PEEL_DAMAGE_PVP := 4.0
const BANANA_PEEL_SLIP := 1.0
const BANANA_ULT_INVIS := 1.5
## v1.5 Fulk charge ram (Q): incoming player damage is scaled by
## (1 - this) while he is winding up / dashing. `_apply_balance()` overrides
## it from `fulk.ram_damage_reduction`.
const FULK_RAM_GUARD_REDUCTION := 0.7

# --- v1.5 Justsome clones (paksum R) -----------------------------------------
# Compiled fallbacks; _apply_balance() overrides them from paksum.clone_*.
const PK_CLONE_COUNT := 1
const PK_CLONE_HP := 35.0
const PK_CLONE_SPEED := 4.5
const PK_CLONE_DURATION := 10.0
const PK_CLONE_ATTACK_DAMAGE := 3.0
const PK_CLONE_ATTACK_CD := 0.8
const PK_CLONE_ATTACK_RANGE := 1.8
const PK_CLONE_RADIUS := 0.5
## v1.5.2: a clone only lands its swing when the target is on the same level
## (|target.y - clone.y| within this); a player jumping/ulting high above is safe.
const PK_CLONE_VERTICAL_REACH := 1.2
## Host: clone position snapshots are broadcast at ~12.5 Hz (8 per second).
const PK_CLONE_STATE_INTERVAL := 0.08

const HIT_COOLDOWN := 0.45

# --- Swept hit validation (backlog §3) ---------------------------------------
## Client -> host sweep reports are throttled per action; the unsent part of
## the path is carried forward, so the host still receives a continuous path.
const SWEEP_REPORT_MS := 30
## Host: one attack action may only score hits this many host sim seconds
## after its first accepted report (stale/replayed reports are dropped).
const ACTION_MAX_AGE := 3.0
## Host lag compensation: rewind = rtt_estimate / 2 + avatar interpolation
## delay, clamped to this many seconds of recorded host-time position history.
const REWIND_INTERP := 0.10
const REWIND_MAX := 0.50
## Host: how much per-player position history to keep (>= REWIND_MAX).
const POS_HISTORY := 0.65
## Static world (layer 1) + intact destructibles (layer 16); players are on
## layer 2 and debris on layer 0, so neither blocks a hit ray.
const WORLD_BLOCK_MASK := 17
## Weapons that hit every eligible target along one action (each target once).
## Cross / beer / the like are single-target: the action ends at the first hit.
const PIERCING_WEAPONS := ["kaho_laser", "kaho_robot_boom", "police_car", "fulk_ram"]
## Longest sweep segment a client may report in one message (metres). A car at
## 34 m/s reports ~1 m per message; this only rejects absurd jumps.
const MAX_SWEEP_LEN := 12.0
## Host-side clamps for client combat requests (hreq / lreq / shreq / sreq):
## the reported hit centre or laser origin must be within this XZ distance of
## the sender's host-authoritative position (melee reach + vertical offset fit
## easily; off-map snipes are rejected). Shield and stun requests are capped at
## the legitimate gameplay maxima (cross_shield.cross_count = 5,
## john_shield_duration = 5.0 s, yoga_vomit_stun = 3.0 s).
const HIT_REQUEST_MAX_DIST := 4.0
## Ranged sphere weapons: the hit centre is an explosion / projectile landing
## spot, legitimately far from the sender. Their client "hreq" may report a
## centre up to this XZ distance from the sender's position (the aim ray is
## cast 60 m from the camera; 70 m leaves room for the camera offset). Any
## weapon not listed keeps the melee reach HIT_REQUEST_MAX_DIST above.
const HIT_REQUEST_RANGED_MAX := {
	"dustin_tank_shot": 70.0,
	"dustin_missile": 70.0,
}
const SHIELD_MAX_CROSSES := 5.0
const SHIELD_MAX_DURATION := 6.0
const STUN_REQUEST_MAX := 3.0

# Zone steps: hold (duration only) or shrink (to => radius factor of `from`,
# or abs => absolute radius). Centers move toward the old center first, then
# toward a random point inside the overlap of the new circle and the old one.
const ZONE_STEPS: Array[Dictionary] = [
	{"kind": "hold", "time": BR_GRACE},
	{"kind": "shrink", "time": 30.0, "to": 0.65},
	{"kind": "hold", "time": 10.0},
	{"kind": "shrink", "time": 25.0, "to": 0.38},
	{"kind": "hold", "time": 8.0},
	{"kind": "shrink", "time": 20.0, "to": 0.18},
	{"kind": "hold", "time": 8.0},
	{"kind": "shrink", "time": 15.0, "abs": ZONE_MIN_RADIUS},
	{"kind": "hold", "time": 12.0},
]

# Fixed spawn points on the road network, inside WALK_MIN..WALK_MAX and clear
# of building footprints, parked cars and props (y is above the road surface
# so the CharacterBody3D drops onto it cleanly). All pairs are >= 7 m apart and
# every point is >= 4 m from the map's default spawn at (0, 1.2, 30).
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(-20.0, 1.2, 15.65),  # West A road (z 14..17.3)
	Vector3(-12.0, 1.2, 19.0),   # main road west loop
	Vector3(12.0, 1.2, 19.0),    # main road east
	Vector3(0.0, 1.2, 9.0),      # north loop road
	Vector3(0.0, 1.2, 26.0),     # south branch road (4 m from the default spawn)
	Vector3(0.0, 1.2, -4.35),    # far-north road
	Vector3(0.0, 1.2, 19.0),     # main road centre
]

# Health pack spots on the road surface, inside the walkable bounds and clear
# of building footprints / parked cars (so every pickup is reachable).
const PACK_POINTS: Array[Vector3] = [
	Vector3(-20.0, 0.62, 12.35), # West B road
	Vector3(16.65, 0.62, 15.65), # east loop road
	Vector3(0.0, 0.62, 22.35),   # branch road north
	Vector3(10.0, 0.62, 22.35),  # south road V2
	Vector3(-6.65, 0.62, 19.0),  # main road west
	Vector3(10.0, 0.62, -4.35),  # far-north road east
]

# PvP damage table per attack script (weapon string -> damage).
# Updated 2026-12-18: every normal attack deals a flat 7 damage to players;
# Boatship's ult spin 20, Fulk's Q ground slam 12, Fulk's R ult 40, Kaho's
# robot explosion 25 (all summoned robots share the "kaho_robot_boom" id),
# Paksum's special melee envelope 17 and Cyt's police car 22.
# Kaho's robot dash deals NO player damage at all (the robot only moves during
# the dash and hurts players only with its explosion), so "kaho_robot_dash" is
# not in this table. Paksum's ult snake strafe still does NOT damage players.
# Weapons not in this table (e.g. "john_shield", "yoga_vomit", "paksum_strafe",
# "kaho_robot_dash") deal no player damage at all.
const PVP_DAMAGE := {
	"john_cross": 7.0,          # normal attack
	"yoga_beer": 7.0,           # normal attack
	"boatship_comb": 7.0,       # normal attack
	"boatship_comb_spin": 20.0, # ultimate spinning slash
	"fulk_punch": 7.0,          # normal attack
	"fulk_slam": 12.0,          # special (Q ground slam - legacy)
	"fulk_ram": 16.0,           # special (Q charge ram, v1.5; piercing)
	"fulk_ult_slam": 40.0,      # ult (R)
	"kaho_laser": 7.0,          # normal attack
	"kaho_robot_boom": 25.0,    # robot explosion (special; all robots share this id)
	"paksum_envelope": 17.0,    # special melee envelope
	"cyt_slam": 7.0,            # normal attack
	"police_car": 22.0,         # special
	"banana_throw": 5.0,        # Banana Man normal attack (each banana)
	"dustin_missile": 12.0,     # Dustin normal attack (sky missile blast)
	"justsome_clone": 3.0,      # Justsome clone melee swing (paksum R, v1.5)
}

## PvP damage for a weapon; 0 means "this weapon never hurts players".
## `PVP_DAMAGE` stays the compiled default table; the balance file
## (pvp.damage.<weapon>) overrides values when present.
static func pvp_damage(weapon: String, fallback: float = 0.0) -> float:
	if weapon == "":
		return fallback
	var base: float = float(PVP_DAMAGE.get(weapon, 0.0))
	return BalanceScript.num("pvp.damage." + weapon, base)

# --- Balance (config/balance.json) -------------------------------------------
# The consts above stay as defaults (tools read PVP_DAMAGE / ZONE_STEPS through
# the script constant map); these runtime copies are what the match logic uses.
var _max_hp: float = MAX_HP
var _countdown_time: float = COUNTDOWN_TIME
var _sudden_death_time: float = SUDDEN_DEATH_TIME
var _zone_tick: float = ZONE_TICK
var _zone_dps: float = ZONE_DPS
var _zone_start_radius: float = ZONE_START_RADIUS
var _zone_min_radius: float = ZONE_MIN_RADIUS
var _brawl_kill_limit: int = BRAWL_KILL_LIMIT
var _brawl_time_limit: float = BRAWL_TIME_LIMIT
var _brawl_respawn: float = BRAWL_RESPAWN
var _protect_time: float = PROTECT_TIME
var _pack_heal: float = PACK_HEAL
var _pack_respawn_time: float = PACK_RESPAWN
var _hit_cooldown: float = HIT_COOLDOWN

# v1.4 ability rules (host-authoritative; read in _apply_balance()).
var _dq_range: float = DUSTIN_Q_RANGE
var _dq_cone_deg: float = DUSTIN_Q_CONE_DEG
var _dq_count: int = DUSTIN_Q_COUNT
var _dq_delay: float = DUSTIN_Q_DELAY
var _dq_stagger: float = DUSTIN_Q_STAGGER
var _dq_radius: float = DUSTIN_Q_RADIUS
var _dq_pvp: float = DUSTIN_Q_PVP
var _dq_track_time: float = DUSTIN_Q_TRACK_TIME
var _dt_tank_hp: float = DUSTIN_TANK_HP
## Extra tank HP per additional player in the match (v1.5.2): full tank HP is
## `dustin.tank_hp + dustin.tank_hp_per_player * (roster size - 1)`.
var _dt_tank_hp_per_player: float = 30.0
var _dt_tank_eject_damage: float = DUSTIN_TANK_EJECT_DAMAGE
var _dt_tank_eject_stun: float = DUSTIN_TANK_EJECT_STUN
var _dt_tank_explode_radius: float = DUSTIN_TANK_EXPLODE_RADIUS
var _dt_tank_explode_pvp: float = DUSTIN_TANK_EXPLODE_PVP
var _dt_tank_pvp_min: float = DUSTIN_TANK_PVP_MIN
var _dt_tank_pvp_max: float = DUSTIN_TANK_PVP_MAX
var _bn_stain_max: int = BANANA_STAIN_MAX
var _bn_stain_pvp: float = BANANA_STAIN_PVP
var _bn_stain_decay: float = BANANA_STAIN_DECAY
var _bn_peel_lifetime: float = BANANA_PEEL_LIFETIME
var _bn_peel_max: int = BANANA_PEEL_MAX
var _bn_peel_radius: float = BANANA_PEEL_RADIUS
var _bn_peel_damage_pvp: float = BANANA_PEEL_DAMAGE_PVP
var _bn_peel_slip: float = BANANA_PEEL_SLIP
var _bn_ult_invis: float = BANANA_ULT_INVIS
# v1.5 Justsome clones (paksum R; read in _apply_balance()).
var _pk_clone_count: int = PK_CLONE_COUNT
var _pk_clone_hp: float = PK_CLONE_HP
var _pk_clone_speed: float = PK_CLONE_SPEED
var _pk_clone_duration: float = PK_CLONE_DURATION
var _pk_clone_dmg: float = PK_CLONE_ATTACK_DAMAGE
var _pk_clone_cd: float = PK_CLONE_ATTACK_CD
var _pk_clone_range: float = PK_CLONE_ATTACK_RANGE
var _pk_clone_radius: float = PK_CLONE_RADIUS
var _pk_clone_summon_cd: float = 20.0

# v1.4 host state: pending Dustin Q missile strikes, active tanks, Banana Man
# stain stacks (keyed by attacker) and peels.
var _dustin_pending: Array = []
var _tank_active := {}
var _tank_hp := {}
## Full tank HP per tank-owning peer (dustin.tank_hp + per-player bonus).
var _tank_max := {}
var _stain_victim := {}
var _stain_stacks := {}
var _stain_last := {}
var _peels: Array = []
# v1.5 host state: active Justsome clones (paksum R). Each clone is a Dictionary
# {id, owner, pos, yaw, hp, expire, target, atk_cd, speed}; positions live on
# the host and are mirrored to every client with "justsome_clone_*" fx.
var _clones: Array = []
var _clone_seq: int = 0
var _clone_summon_t := {}       # owner id -> last accepted summon (_match_time)
var _clone_state_t: float = -1.0
var _clone_last_t: float = -1.0
# v1.5 Fulk charge ram damage guard (per-player, host time): while
# `_match_time < _ram_guard_until[victim]` incoming player damage is reduced.
var _fulk_ram_reduction: float = FULK_RAM_GUARD_REDUCTION
var _ram_guard_until := {}

## Reads the tunable match rules from res://config/balance.json (falling back
## to the constants above). Called once in _ready().
func _apply_balance() -> void:
	_max_hp = maxf(1.0, BalanceScript.num("pvp.max_hp", MAX_HP))
	_countdown_time = clampf(BalanceScript.num("pvp.countdown_time", COUNTDOWN_TIME), 0.0, 30.0)
	_sudden_death_time = maxf(1.0, BalanceScript.num("pvp.sudden_death_time", SUDDEN_DEATH_TIME))
	_zone_tick = clampf(BalanceScript.num("pvp.zone_tick", ZONE_TICK), 0.05, 5.0)
	_zone_dps = maxf(0.0, BalanceScript.num("pvp.zone_dps", ZONE_DPS))
	_zone_start_radius = clampf(BalanceScript.num("pvp.zone_start_radius", ZONE_START_RADIUS), ZONE_MIN_RADIUS, 40.0)
	_zone_min_radius = clampf(BalanceScript.num("pvp.zone_min_radius", ZONE_MIN_RADIUS), 0.5, _zone_start_radius)
	_brawl_kill_limit = maxi(1, BalanceScript.integer("pvp.brawl_kill_limit", BRAWL_KILL_LIMIT))
	_brawl_time_limit = maxf(10.0, BalanceScript.num("pvp.brawl_time_limit", BRAWL_TIME_LIMIT))
	_brawl_respawn = clampf(BalanceScript.num("pvp.brawl_respawn", BRAWL_RESPAWN), 0.1, 30.0)
	_protect_time = clampf(BalanceScript.num("pvp.protect_time", PROTECT_TIME), 0.0, 20.0)
	_pack_heal = maxf(0.0, BalanceScript.num("pvp.pack_heal", PACK_HEAL))
	_pack_respawn_time = maxf(0.0, BalanceScript.num("pvp.pack_respawn", PACK_RESPAWN))
	_hit_cooldown = clampf(BalanceScript.num("pvp.hit_cooldown", HIT_COOLDOWN), 0.0, 5.0)
	# v1.4 abilities (Dustin + Banana Man); defaults match the constants above.
	_dq_range = clampf(BalanceScript.num("dustin.q_range", DUSTIN_Q_RANGE), 1.0, 60.0)
	_dq_cone_deg = clampf(BalanceScript.num("dustin.q_cone_deg", DUSTIN_Q_CONE_DEG), 1.0, 90.0)
	_dq_count = clampi(BalanceScript.integer("dustin.q_count", DUSTIN_Q_COUNT), 1, 12)
	_dq_delay = clampf(BalanceScript.num("dustin.q_delay", DUSTIN_Q_DELAY), 0.0, 5.0)
	_dq_stagger = clampf(BalanceScript.num("dustin.q_stagger", DUSTIN_Q_STAGGER), 0.0, 1.0)
	_dq_radius = clampf(BalanceScript.num("dustin.q_radius", DUSTIN_Q_RADIUS), 0.2, 6.0)
	_dq_pvp = maxf(0.0, BalanceScript.num("dustin.q_pvp", DUSTIN_Q_PVP))
	_dq_track_time = clampf(BalanceScript.num("dustin.q_track_time", DUSTIN_Q_TRACK_TIME), 0.0, 5.0)
	_dt_tank_hp = maxf(1.0, BalanceScript.num("dustin.tank_hp", DUSTIN_TANK_HP))
	_dt_tank_hp_per_player = maxf(0.0, BalanceScript.num("dustin.tank_hp_per_player", 30.0))
	_dt_tank_eject_damage = maxf(0.0, BalanceScript.num("dustin.tank_eject_damage", DUSTIN_TANK_EJECT_DAMAGE))
	_dt_tank_eject_stun = clampf(BalanceScript.num("dustin.tank_eject_stun", DUSTIN_TANK_EJECT_STUN), 0.0, 10.0)
	_dt_tank_explode_radius = clampf(BalanceScript.num("dustin.tank_explode_radius", DUSTIN_TANK_EXPLODE_RADIUS), 0.5, 12.0)
	_dt_tank_explode_pvp = maxf(0.0, BalanceScript.num("dustin.tank_explode_pvp", DUSTIN_TANK_EXPLODE_PVP))
	_dt_tank_pvp_min = maxf(0.0, BalanceScript.num("dustin.tank_pvp_min", DUSTIN_TANK_PVP_MIN))
	_dt_tank_pvp_max = maxf(_dt_tank_pvp_min, BalanceScript.num("dustin.tank_pvp_max", DUSTIN_TANK_PVP_MAX))
	_bn_stain_max = clampi(BalanceScript.integer("banana.stain_max", BANANA_STAIN_MAX), 1, 20)
	_bn_stain_pvp = maxf(0.0, BalanceScript.num("banana.stain_pvp", BANANA_STAIN_PVP))
	_bn_stain_decay = clampf(BalanceScript.num("banana.stain_decay", BANANA_STAIN_DECAY), 0.2, 60.0)
	_bn_peel_lifetime = clampf(BalanceScript.num("banana.peel_lifetime", BANANA_PEEL_LIFETIME), 0.5, 60.0)
	_bn_peel_max = clampi(BalanceScript.integer("banana.peel_max", BANANA_PEEL_MAX), 1, 12)
	_bn_peel_radius = clampf(BalanceScript.num("banana.peel_radius", BANANA_PEEL_RADIUS), 0.2, 5.0)
	_bn_peel_damage_pvp = maxf(0.0, BalanceScript.num("banana.peel_damage_pvp", BANANA_PEEL_DAMAGE_PVP))
	_bn_peel_slip = clampf(BalanceScript.num("banana.peel_slip", BANANA_PEEL_SLIP), 0.0, 10.0)
	_bn_ult_invis = clampf(BalanceScript.num("banana.ult_invis", BANANA_ULT_INVIS), 0.0, 10.0)
	# v1.5 Justsome clones (paksum R); defaults match the constants above.
	_pk_clone_count = clampi(BalanceScript.integer("paksum.clone_count", PK_CLONE_COUNT), 1, 6)
	_pk_clone_hp = maxf(1.0, BalanceScript.num("paksum.clone_hp", PK_CLONE_HP))
	_pk_clone_speed = clampf(BalanceScript.num("paksum.clone_speed", PK_CLONE_SPEED), 0.5, 30.0)
	_pk_clone_duration = clampf(BalanceScript.num("paksum.clone_duration", PK_CLONE_DURATION), 0.5, 60.0)
	_pk_clone_dmg = maxf(0.0, pvp_damage("justsome_clone", BalanceScript.num("paksum.clone_attack_damage", PK_CLONE_ATTACK_DAMAGE)))
	_pk_clone_cd = clampf(BalanceScript.num("paksum.clone_attack_cd", PK_CLONE_ATTACK_CD), 0.1, 10.0)
	_pk_clone_range = clampf(BalanceScript.num("paksum.clone_attack_range", PK_CLONE_ATTACK_RANGE), 0.3, 10.0)
	_pk_clone_radius = clampf(BalanceScript.num("paksum.clone_radius", PK_CLONE_RADIUS), 0.2, 2.0)
	_pk_clone_summon_cd = maxf(0.0, BalanceScript.num("paksum.ult_cooldown", 20.0))
	_fulk_ram_reduction = clampf(BalanceScript.num("fulk.ram_damage_reduction", FULK_RAM_GUARD_REDUCTION), 0.0, 1.0)
	_zone_radius = _zone_start_radius
	_zone_from_radius = _zone_start_radius
	_zone_to_radius = _zone_start_radius


## Dev balance panel edit (live): re-read the tunables between matches only —
## _apply_balance() resets the zone radius, so leave a running match alone.
func _on_balance_changed(_key: String) -> void:
	if _active:
		return
	_apply_balance()


var _active := false
var _mode := "br"
var _state := "idle"
var _local_id := 0
var _host_id := 0
var _is_host := false
var _roster: Array = []
var _names := {}
var _chars := {}

var _state_left := 0.0
var _match_time := 0.0
var _tick_accum := 0.0
var _countdown_last := -1.0

# per-player mirrored state
var _hp := {}
var _alive := {}
var _kills := {}
var _deaths := {}
var _stun_left := {}
var _prot_left := {}
var _respawn_left := {}
var _shield_left := {}

# host-only match state
var _zone_step := 0
var _zone_step_t := 0.0
var _zone_center := ZONE_START_CENTER
var _zone_radius := ZONE_START_RADIUS
var _zone_from_center := ZONE_START_CENTER
var _zone_from_radius := ZONE_START_RADIUS
var _zone_to_center := ZONE_START_CENTER
var _zone_to_radius := ZONE_START_RADIUS
var _zone_tick_accum := 0.0
var _hit_cd := {}
# Swept-hit host state: per-action first host time, per-target dedupe lives in
# _hit_cd ("t<target>:<attacker>:<action>"), single-target actions that already
# hit someone, queued requests waiting for the next host physics tick, and
# per-player position history ([host_t, Vector3]) for lag-compensation rewind.
var _action_start := {}
var _action_hit_done := {}
var _action_prune_t := 0.0
var _hit_queue: Array = []
var _pos_hist := {}
var _stun_seen := {}
var _puddles: Array = []
var _pack_active: Array = []
var _pack_respawn: Array = []
var _death_order: Array = []
var _shield_expire := {}
var _result := {}
var _rng := RandomNumberGenerator.new()

# local helpers
var _player: Node3D = null
var _net_game: Node = null
var _last_hreq_ms := -9999
var _last_sreq_ms := -9999
# Action ids (monotonic per sender) and the client-side sweep report state.
var _action_seq := 0
var _sweep_pending := {}
var _sweep_sent_ms := {}
# Client: newest host match time seen in a "gm" tick and when it arrived
# (local ticks). Echoed in sweep reports so the host can estimate the RTT.
var _last_gm_t := 0.0
var _last_gm_ms := -1
var _local_dead := false
var _local_shield_node: Node = null
var _spectate_id := 0
var _spectate_angle := 0.0
var _zone_mesh: MeshInstance3D = null
var _zone_mesh_radius := -1.0
var _zone_mesh_center := Vector3.INF
var _pack_nodes: Array = []
var _pack_had_active: Array = []
var _last_zone_signal_key := ""
var _zone_left_sync := 0.0   # client: host's zone shrink/ sudden-death clock from the last tick
# Match-start spawn assignment (host picks distinct points, broadcast in the
# countdown ticks: [[id, x, y, z], ...]); clients apply theirs once.
var _spawn_pack: Array = []
var _spawn_done := false
var _client_spawn_target := Vector3.ZERO
# Loading-barrier latch (client): the local body stays hidden from the start of
# the match scene until the host's first spawn row has been applied. Kept here
# (not only on the player) so an unresolved `_player` at _ready, a re-pin or a
# new-match reset can never reveal the scene's default spawn early.
var _spawn_pending := false

# Lifecycle: match id (stale packet filter), loading barrier, sudden death.
var _match_id := 0
var _start_count := 0
var _ready_peers := {}
var _waiting_for_loaders := false
var _barrier_time := 0.0
var _client_rdy_sent := -1
var _sync_retry := 0.0
var _sudden_death := false
var _sd_left := 0.0
var _sd_from_radius := 0.0

func _ready() -> void:
	add_to_group("game_mode")
	_apply_balance()
	var balance: Node = get_node_or_null("/root/Balance")
	if balance != null and balance.has_signal("changed") and not balance.is_connected("changed", _on_balance_changed):
		balance.connect("changed", _on_balance_changed)
	_audit_city_tables()
	_rng.randomize()
	_player = get_parent().get_node_or_null("Player") as Node3D
	_net_game = get_tree().get_first_node_in_group("net_game")
	if not _session_valid():
		return
	var room: Dictionary = NetSession.get_room()
	if not bool(room.get("started", false)):
		return
	_active = true
	_is_host = bool(NetSession.is_host())
	_local_id = int(NetSession.my_id())
	_host_id = int(room.get("host", 0))
	_roster.clear()
	for p in room.get("players", []):
		_roster.append({"id": int(p.get("id", 0)), "name": str(p.get("name", "?")), "char": str(p.get("char", "cyt"))})
	for p in _roster:
		_names[p.id] = p.name
		_chars[p.id] = p.char
	_mode = str(NetSession.call("room_mode")) if NetSession.has_method("room_mode") else "br"
	if _mode != "brawl":
		_mode = "br"
	_connect_session()
	_setup_zone_mesh()
	_setup_pack_nodes()
	if _is_host:
		_host_begin_match()
	else:
		# Loading barrier: lock controls, hold the body hidden (the scene's
		# default spawn must not be shown) and ask the host for an immediate
		# state packet carrying our spawn row — don't wait for the next tick.
		_lock_local(true)
		_set_spawn_pending(true)
		_request_state_sync()

# ---------------------------------------------------------------- public API

func is_active() -> bool:
	return _active


func get_mode() -> String:
	return _mode


func get_state() -> String:
	return _state


func get_player_count() -> int:
	return _roster.size()


func get_roster() -> Array:
	return _roster.duplicate(true)


func get_hp(peer_id: int) -> float:
	return float(_hp.get(peer_id, _max_hp))


func get_max_hp() -> float:
	return _max_hp


func is_alive(peer_id: int) -> bool:
	# A player who left the match has their stats erased: they are not alive.
	# Roster members who have not taken damage yet default to alive.
	if _alive.has(peer_id):
		return bool(_alive[peer_id])
	return _roster_has(peer_id)


func get_kills(peer_id: int) -> int:
	return int(_kills.get(peer_id, 0))


func get_deaths(peer_id: int) -> int:
	return int(_deaths.get(peer_id, 0))


func get_stun_left(peer_id: int) -> float:
	return float(_stun_left.get(peer_id, 0.0))


func get_respawn_left(peer_id: int) -> float:
	return float(_respawn_left.get(peer_id, 0.0))


func get_protection_left(peer_id: int) -> float:
	return float(_prot_left.get(peer_id, 0.0))


func get_zone_center() -> Vector3:
	return _zone_center


func get_zone_radius() -> float:
	return _zone_radius


func get_zone_shrink_left() -> float:
	if not _active or _state != "active" or _mode != "br":
		return 0.0
	if not _is_host:
		# Clients never own the zone step timer: use the host's synced clock
		# (z[4] of the state tick), which is also the 20 s sudden-death clock.
		return maxf(0.0, _zone_left_sync)
	if _sudden_death:
		return maxf(0.0, _sd_left)
	if _zone_step < 0 or _zone_step >= ZONE_STEPS.size():
		return 0.0
	return maxf(0.0, float(ZONE_STEPS[_zone_step].get("time", 0.0)) - _zone_step_t)


func is_local_dead() -> bool:
	return _local_dead


func get_result() -> Dictionary:
	return _result.duplicate(true)


func get_local_id() -> int:
	return _local_id


func is_host() -> bool:
	return _is_host


func get_leaderboard() -> Array:
	return _build_leaderboard()


func get_state_left() -> float:
	return _state_left


func get_match_time() -> float:
	return _match_time


func get_shield_left(peer_id: int) -> float:
	return float(_shield_left.get(peer_id, 0.0))


## Leave the match back to the title screen (also used by the pause menu).
func leave_to_title() -> void:
	if _session_valid():
		NetSession.leave_room()
	_go_title()


func leave_to_title_keep_room() -> void:
	_go_title()


## End-screen API (v1.3): the room persists after the match ends while the
## host stays in it (the room is marked ended: unlisted, closed to joins).
##
## Host: ask the server to reset the room back to the lobby — started=false,
## ended=false, everyone ready=true — and broadcast it. Every client still in
## the room (waiting room, end screen, title lobby) is pulled back into the
## waiting room through the loading screen (see `_on_room_updated`); the host
## then presses START again as usual.
func request_rematch() -> void:
	if _state != "ended" or not _is_host or not _session_valid():
		return
	if NetSession.has_method("request_rematch"):
		NetSession.call("request_rematch")


## Guest on the end screen: go back to the room's waiting room (title screen
## with the lobby overlay open on the room) while the room stays ended; wait
## there for the host to request a rematch. Only works while still in a room.
func return_to_room() -> void:
	if not _session_valid():
		_go_title()
		return
	if _is_host and _state == "ended":
		# The host cannot "wait" for itself: on the end screen this is a rematch.
		request_rematch()
		return
	_go_title()


## Return to the main menu (title screen, no lobby): leave the room first.
## Host calling this dissolves the room (remaining players get the "Room
## master left" popup and then the main menu through the loading screen).
func return_to_menu() -> void:
	if _session_valid():
		NetSession.leave_room()
	_go_title()


# ------------------------------------------------- v1.4 ability actions
# Public contract (ability code calls these; host-authoritative):
#   act({"n": "dustin_q", "p": origin, "d": aim_dir, "a": aim_point})
#   act({"n": "dustin_tank", "on": true | false})
#   act({"n": "banana_peel", "p": land_point})
#   act({"n": "banana_stealth", "t": optional_seconds})
# The host applies the rule locally; clients forward the same payload to the
# host as a "game" message with k = "act".
func act(payload: Dictionary) -> void:
	if not _active or _state != "active":
		return
	var action_name := str(payload.get("n", ""))
	if action_name == "":
		return
	var data: Dictionary = payload.duplicate(true)
	data.erase("k")
	for key in ["p", "d", "a"]:
		if data.has(key) and data[key] is Vector3:
			var v: Vector3 = data[key]
			data[key] = [v.x, v.y, v.z]
	data["n"] = action_name
	if _is_host:
		_host_handle_act(_local_id, data)
		return
	data["k"] = "act"
	NetSession.send_game(data)


func local_action(payload: Dictionary) -> void:
	act(payload)


## Dustin Q: launch up to dustin.q_count missiles at enemies inside the aim
## cone, then the stream fires the rest at the aim point. `origin` is the
## caster's position, `aim_dir` the flat throw direction, `aim_point` the
## landing spot of the stream.
func local_dustin_q(origin: Vector3, aim_dir: Vector3, aim_point: Vector3) -> void:
	act({"n": "dustin_q", "p": origin, "d": aim_dir, "a": aim_point})


## Dustin tank: activate (true) / eject early (false).
func local_dustin_tank(on: bool) -> void:
	act({"n": "dustin_tank", "on": on})


## Banana Man: leave a peel where the tossed banana lands.
func local_banana_peel(land_point: Vector3) -> void:
	act({"n": "banana_peel", "p": land_point})


## Banana Man ult: stealth window broadcast (t < 0 = use banana.ult_invis).
func local_banana_stealth(t: float = -1.0) -> void:
	var data := {"n": "banana_stealth"}
	if t >= 0.0:
		data["t"] = t
	act(data)


## v1.5 Justsome R: ask the host to summon this player's distraction clones.
## Host-only rules (cooldown, HP, AI, damage); clients just send the request.
func local_paksum_clones() -> void:
	if not _active or _state != "active":
		return
	act({"n": "paksum_clones"})


# ------------------------------------------------- hit/stun/shield requests

## v1.4: PvP damage for one weapon. "dustin_tank_shot" is the one weapon whose
## client-sent damage scales with the tank cannon charge; it is clamped to the
## balance min..max. Every other weapon uses the pvp.damage table.
func _v14_damage_for(weapon: String, sent: float) -> float:
	if weapon == "dustin_tank_shot":
		if sent <= 0.0:
			sent = _dt_tank_pvp_min
		return clampf(sent, _dt_tank_pvp_min, _dt_tank_pvp_max)
	return pvp_damage(weapon, sent)


## Called by local attack scripts through WorldDamage (see world_damage.gd).
## `center`/`radius` are the world-space hit sphere, `damage` the PvP damage.
func local_attack_hit(center: Vector3, radius: float, damage: float, weapon: String) -> void:
	if not _active or _state != "active" or not is_alive(_local_id):
		return
	var dmg: float = _v14_damage_for(weapon, damage)
	if dmg <= 0.0:
		return
	if _is_host:
		_host_apply_hit(_local_id, center, radius, dmg, weapon)
		return
	var now := Time.get_ticks_msec()
	if now - _last_hreq_ms < HIT_REQUEST_MS:
		return
	_last_hreq_ms = now
	NetSession.send_game({
		"k": "hreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"d": dmg,
		"w": weapon,
	})


## Kaho robot lasers (3D rays). The robot reports a ray; the host tests the ray
## against every other player's capsule (occluded by static world). Optional
## `action_id` dedupes (attacker, action, target); 0 = one-off action.
func local_laser_hit(origin: Vector3, direction: Vector3, length: float, damage: float, weapon: String, action_id: int = 0) -> void:
	if not _active or _state != "active" or not is_alive(_local_id):
		return
	var dmg: float = _v14_damage_for(weapon, damage)
	if dmg <= 0.0:
		return
	if action_id <= 0:
		action_id = next_action_id()
	if _is_host:
		_host_apply_laser(_local_id, origin, direction, length, dmg, weapon, action_id, 0.0)
		return
	NetSession.send_game({
		"k": "lreq",
		"a": action_id,
		"o": [origin.x, origin.y, origin.z],
		"d": [direction.x, direction.y, direction.z],
		"l": length,
		"dam": dmg,
		"w": weapon,
	})


## Monotonic id for one attack action (one thrown cross, one beer can, one
## laser shot, one robot explosion, one police car). Effect scripts
## take one id when the action starts and pass it to local_sweep_hit() /
## local_sweep_end(). The host keys hit dedupe on (sender, action, target).
func next_action_id() -> int:
	_action_seq += 1
	return _action_seq


## Swept version of local_attack_hit() (backlog §3): the action's hit volume is
## the sphere of `radius` swept from world point `from` to `to` since the last
## report (for one-shot spheres pass from == to). The host tests that segment
## against every target capsule, applies static-world occlusion and lag
## compensation, and accepts at most one hit per (attacker, action, target).
## `action_id` 0 = one-off action with a fresh id. `damage_mult` scales the PvP
## damage after the pvp.damage table lookup (1.5 for Yoga's drunk beer can).
func local_sweep_hit(from: Vector3, to: Vector3, radius: float, damage: float, weapon: String, action_id: int = 0, damage_mult: float = 1.0) -> void:
	if not _active or _state != "active" or not is_alive(_local_id):
		return
	var dmg: float = _v14_damage_for(weapon, damage) * maxf(0.0, damage_mult)
	if dmg <= 0.0:
		return
	if action_id <= 0:
		action_id = next_action_id()
	if _is_host:
		_host_apply_sweep(_local_id, from, to, radius, dmg, weapon, action_id, 0.0)
		return
	# Client: merge the unsent part of this action's path into one pending
	# segment and send at most one report per SWEEP_REPORT_MS. The segment sent
	# always starts where the last sent segment ended, so the host sees the
	# whole continuous path no matter how the client frames are timed.
	var pend = _sweep_pending.get(action_id)
	if pend == null:
		pend = {"f": from, "t": to, "r": radius, "d": dmg, "w": weapon}
		_sweep_pending[action_id] = pend
	else:
		pend["t"] = to
		pend["r"] = radius
		pend["d"] = dmg
		pend["w"] = weapon
	var now := Time.get_ticks_msec()
	if now - int(_sweep_sent_ms.get(action_id, -9999)) < SWEEP_REPORT_MS:
		return
	_sweep_sent_ms[action_id] = now
	_sweep_pending.erase(action_id)
	_send_sweep(action_id, pend)


## Client: flush the last unsent segment of an action (call when the
## projectile / dash / car ends). No-op on the host.
func local_sweep_end(action_id: int) -> void:
	if _is_host or action_id <= 0:
		return
	var pend = _sweep_pending.get(action_id)
	if pend == null:
		return
	_sweep_pending.erase(action_id)
	_sweep_sent_ms.erase(action_id)
	if not _active or _state != "active":
		return
	_send_sweep(action_id, pend)


func _send_sweep(action_id: int, pend: Dictionary) -> void:
	var f: Vector3 = pend["f"]
	var t: Vector3 = pend["t"]
	var ga: float = float(Time.get_ticks_msec() - _last_gm_ms) if _last_gm_ms >= 0 else 0.0
	NetSession.send_game({
		"k": "hsw",
		"a": action_id,
		"f": [f.x, f.y, f.z],
		"t": [t.x, t.y, t.z],
		"r": float(pend["r"]),
		"d": float(pend["d"]),
		"w": str(pend["w"]),
		# Echo of the newest host match time this client received + how many
		# local ms ago: the host derives an RTT estimate (host clock only).
		"gt": _last_gm_t,
		"ga": ga,
	})


## Client (or host locally) tells the match the local cross shield spawned.
func local_shield_started(duration: float, cross_count: int) -> void:
	if not _active:
		return
	_shield_left[_local_id] = cross_count
	if _is_host:
		# Host-local shield also needs an expiry row, otherwise a shield that
		# still has crosses left would never expire.
		_shield_expire[_local_id] = _match_time + duration
		_broadcast({"k": "sh", "i": _local_id, "n": cross_count, "dur": duration})
	else:
		NetSession.send_game({"k": "shreq", "n": cross_count, "dur": duration})


## Yoga vomit puddles call this with the owning client id; host dedupes by uid.
func local_puddle_stun(center: Vector3, radius: float, seconds: float, uid: int) -> void:
	if not _active or _state != "active":
		return
	if _is_host:
		_host_apply_puddle(_local_id, center, radius, seconds, uid)
		return
	var now := Time.get_ticks_msec()
	if now - _last_sreq_ms < STUN_REQUEST_MS:
		return
	_last_sreq_ms = now
	NetSession.send_game({
		"k": "sreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"s": seconds,
		"u": uid,
	})


## Yoga's ultimate throw-up (v1.3): a glob splash stuns everyone in the splash
## once, right now (no lingering puddle). Unlike local_puddle_stun this has no
## throttle: two globs splash nearly at once and each one must count. The host
## dedupes by (owner, uid).
func local_splash_stun(center: Vector3, radius: float, seconds: float, uid: int) -> void:
	if not _active or _state != "active":
		return
	if _is_host:
		_host_apply_splash_stun(_local_id, center, radius, seconds, uid)
		return
	NetSession.send_game({
		"k": "sreq",
		"c": [center.x, center.y, center.z],
		"r": radius,
		"s": seconds,
		"u": uid,
		"once": true,
	})


## Notified when the local cross shield blocks one incoming attack.
func on_local_shield_blocked() -> void:
	if _local_shield_node == null or not is_instance_valid(_local_shield_node):
		_local_shield_node = get_tree().get_first_node_in_group("john_shield")
	if _local_shield_node != null and is_instance_valid(_local_shield_node) and _local_shield_node.has_method("consume_one"):
		_local_shield_node.call("consume_one")
	shield_blocked_emit()


# ---------------------------------------------------------------- session io

func _session_valid() -> bool:
	if not has_node("/root/NetSession"):
		return false
	return bool(NetSession.is_in_room())


func _connect_session() -> void:
	if not _session_valid():
		return
	NetSession.game_message.connect(_on_game_message)
	NetSession.room_left.connect(_on_room_left)
	NetSession.room_updated.connect(_on_room_updated)
	if NetSession.has_signal("room_closed"):
		NetSession.room_closed.connect(_on_room_closed)
	if NetSession.has_signal("rejoined"):
		NetSession.rejoined.connect(_on_rejoined)


## Server/worker room wire no longer carries a mode in older deploys; fall back
## to the host's local selection (tick grants it to everyone anyway).
func _initial_mode() -> String:
	if _session_valid() and NetSession.has_method("room_mode"):
		var m := str(NetSession.call("room_mode"))
		if m == "brawl" or m == "br":
			return m
	return "br"


func _on_room_left(_reason: String) -> void:
	if not _active:
		return
	# Host left / we were disconnected: back to the title screen (no lobby).
	_active = false
	_go_title()


## The room master left and the room was dissolved while we were in the match
## or on the end screen. The PvP HUD shows the "room master left" popup and
## routes back to the main menu through the loading screen; stop the match
## logic here without starting a second scene change.
func _on_room_closed(_reason: String, _host_name: String) -> void:
	_active = false


func _on_room_updated(room: Dictionary) -> void:
	if _active and _state != "idle":
		_sync_roster_from_room(room)
	# Host requested a rematch: the server reset the room back to the lobby
	# (started=false, ended=false). Every client still in the room — on the
	# end screen, on the title, wherever — comes back to the waiting room via
	# the loading screen; the title's lobby overlay opens on the room.
	if _active and _state == "ended" and not bool(room.get("started", false)):
		_active = false
		_go_title()
		return
	var m := str(room.get("mode", ""))
	if _state == "idle" and (m == "brawl" or m == "br"):
		_mode = m


## Non-host auto-rejoin succeeded (30 s window): the connection took over the
## old peer id / seat and the match kept its state. Ask the host for a state
## resync so hp/kills/deaths/respawns are authoritative again (a dead player
## stays dead — nothing is reset).
func _on_rejoined(_room: Dictionary) -> void:
	if not _active or _is_host:
		return
	_request_state_sync()


## Track roster changes during a match: a player who leaves / disconnects is
## removed from the stats, their world entities are dropped, and the host
## re-checks the end condition (a BR win / brawl top score may now be decided).
func _sync_roster_from_room(room: Dictionary) -> void:
	var players: Array = room.get("players", [])
	var incoming := {}
	for p in players:
		incoming[int(p.get("id", 0))] = true
	var removed: Array = []
	for p in _roster:
		if not incoming.has(int(p.id)):
			removed.append(int(p.id))
	if removed.is_empty():
		return
	for id in removed:
		_remove_player(id)
	if _is_host and _state == "active":
		_host_check_end()
		# _host_finish() already broadcast the "end" packet; only keep ticking
		# while the round is still running (brawl after someone left).
		if _state == "active":
			_host_broadcast_tick()
	_update_remote_visibilities()


func _roster_has(id: int) -> bool:
	for p in _roster:
		if int(p.id) == id:
			return true
	return false


func _remove_player(id: int) -> void:
	# A player left mid-match: drop them from the roster, all per-player stats,
	# owned puddles and hit cooldowns; NetGame removes their avatar itself.
	var new_roster: Array = []
	for p in _roster:
		if int(p.id) != id:
			new_roster.append(p)
	_roster = new_roster
	for dict in [_hp, _alive, _kills, _deaths, _stun_left, _prot_left, _respawn_left, _shield_left, _shield_expire, _names, _chars]:
		dict.erase(id)
	_death_order.erase(id)
	var kept_puddles: Array = []
	for pd in _puddles:
		if int(pd.get("owner", 0)) == id:
			continue
		kept_puddles.append(pd)
	_puddles = kept_puddles
	var kept_cd := {}
	for key in _hit_cd.keys():
		var s := str(key)
		if s.begins_with("%d:" % id) or s.contains(":%d:" % id):
			continue
		kept_cd[key] = _hit_cd[key]
	_hit_cd = kept_cd
	# Loading-barrier bookkeeping and the countdown spawn rows are per match;
	# drop the leaver so they cannot hold the barrier or receive a spawn.
	_ready_peers.erase(id)
	var kept_pack: Array = []
	for e in _spawn_pack:
		if int(e[0]) != id:
			kept_pack.append(e)
	_spawn_pack = kept_pack
	var kept_seen := {}
	for key in _stun_seen.keys():
		if not str(key).begins_with("%d:" % id):
			kept_seen[key] = _stun_seen[key]
	_stun_seen = kept_seen
	if _spectate_id == id:
		_spectate_id = 0
	# v1.4 abilities owned by / targeting the leaver.
	var kept_pending: Array = []
	for e in _dustin_pending:
		if int(e.get("owner", 0)) != id:
			kept_pending.append(e)
	_dustin_pending = kept_pending
	_tank_active.erase(id)
	_tank_hp.erase(id)
	_clone_summon_t.erase(id)
	var kept_peels: Array = []
	for pe in _peels:
		if int(pe.get("owner", 0)) == id:
			_v14_fx("peel_remove", {"p": _v14_arr(pe.get("p", Vector3.ZERO)), "id": id})
			continue
		kept_peels.append(pe)
	_peels = kept_peels
	_v14_on_player_killed(id)


func _go_title() -> void:
	_active = false
	Music.play_menu()
	var tree := get_tree()
	if tree.current_scene != null and tree.current_scene.scene_file_path == TITLE_SCENE:
		return
	# Route through the loading screen (same transition as boot and the lobby's
	# "enter room"): a raw change_scene_to_file shows the title half-built
	# (grey background, T-posed character, missing buttons) for a few frames.
	LoadingScreenScript.load_scene(tree, TITLE_SCENE)


# --------------------------------------------------------------- host start

func _host_begin_match() -> void:
	_hp.clear()
	_alive.clear()
	_kills.clear()
	_deaths.clear()
	_stun_left.clear()
	_prot_left.clear()
	_respawn_left.clear()
	_shield_left.clear()
	_shield_expire.clear()
	_death_order.clear()
	_result = {}
	_match_time = 0.0
	_start_count = _roster.size()
	_match_id += 1
	_ready_peers.clear()
	_ready_peers[_local_id] = true
	_waiting_for_loaders = true
	_barrier_time = 0.0
	_sudden_death = false
	_sd_left = 0.0
	_sd_from_radius = 0.0
	_state = "countdown"
	_state_left = 0.0
	_countdown_last = -1.0
	for p in _roster:
		_hp[p.id] = _max_hp
		_alive[p.id] = true
		_kills[p.id] = 0
		_deaths[p.id] = 0
		_stun_left[p.id] = 0.0
		_prot_left[p.id] = 0.0
		_respawn_left[p.id] = 0.0
	_zone_step = 0
	_zone_step_t = 0.0
	_set_zone(ZONE_START_CENTER, _zone_start_radius)
	_zone_from_center = _zone_center
	_zone_from_radius = _zone_radius
	_zone_to_center = _zone_center
	_zone_to_radius = _zone_radius
	_zone_tick_accum = 0.0
	_hit_cd.clear()
	# Swept-hit host state: action bookkeeping, queued requests, history.
	_action_start.clear()
	_action_hit_done.clear()
	_action_prune_t = 0.0
	_hit_queue.clear()
	_pos_hist.clear()
	_stun_seen.clear()
	_puddles.clear()
	# v1.4 ability state is per match.
	_dustin_pending.clear()
	_tank_active.clear()
	_tank_hp.clear()
	_tank_max.clear()
	_stain_victim.clear()
	_stain_stacks.clear()
	_stain_last.clear()
	_peels.clear()
	_ram_guard_until.clear()
	# v1.5 Justsome clones are per match too.
	_clones.clear()
	_clone_seq = 0
	_clone_summon_t.clear()
	_clone_state_t = -1.0
	_clone_last_t = -1.0
	_pack_active.clear()
	_pack_respawn.clear()
	for i in range(PACK_POINTS.size()):
		_pack_active.append(true)
		_pack_respawn.append(0.0)
	_local_dead = false
	_lock_local(true)
	_state = "countdown"
	_assign_spawns()
	_host_place_own_spawn()
	match_state_changed.emit(_state)
	Music.play_combat()
	UpdateHudState()
	_update_remote_visibilities()
	_host_broadcast_tick()


func _all_ids() -> Array:
	var ids: Array = []
	for p in _roster:
		ids.append(int(p.id))
	return ids


func _host_broadcast_tick() -> void:
	if not _is_host or not _active:
		return
	_broadcast(_build_state_packet())


func _build_state_packet() -> Dictionary:
	var rows: Array = []
	for p in _roster:
		var id: int = int(p.id)
		rows.append([
			id,
			float(_hp.get(id, _max_hp)),
			1 if bool(_alive.get(id, true)) else 0,
			int(_kills.get(id, 0)),
			int(_deaths.get(id, 0)),
			float(_stun_left.get(id, 0.0)),
			float(_prot_left.get(id, 0.0)),
			float(_respawn_left.get(id, 0.0)),
		])
	var pack_mask: Array = []
	for i in range(_pack_active.size()):
		pack_mask.append(1 if bool(_pack_active[i]) else 0)
	var pkt := {
		"k": "gm",
		"st": _state,
		"l": _state_left,
		"md": _mode,
		"t": _match_time,
		"z": [_zone_center.x, _zone_center.y, _zone_center.z, _zone_radius, get_zone_shrink_left()],
		"p": rows,
		"pk": pack_mask,
	}
	if _state == "countdown" and _spawn_pack.size() > 0:
		pkt["s"] = _spawn_pack
	return pkt


func _broadcast(data: Dictionary) -> void:
	if not _session_valid():
		return
	if _match_id > 0:
		data["mid"] = _match_id
	NetSession.send_game(data)


# ------------------------------------------------------------ host update

func _physics_process(delta: float) -> void:
	if not _active:
		return
	if _is_host:
		_host_update(delta)
	_update_local_effects()


func _host_update(delta: float) -> void:
	if _state == "countdown":
		if _waiting_for_loaders:
			# Loading barrier: every player's scene must report ready before
			# the 3 s countdown starts (timeout so a stuck client can't block).
			_barrier_time += delta
			var all_ready := true
			for p in _roster:
				if not _ready_peers.has(int(p.id)):
					all_ready = false
					break
			if all_ready or _barrier_time >= LOAD_BARRIER_TIMEOUT:
				_waiting_for_loaders = false
				_state_left = _countdown_time
				_countdown_last = -1.0
				_countdown_push(_countdown_time)
				_host_broadcast_tick()
			else:
				_countdown_push(0.0)
		else:
			_state_left -= delta
			if _state_left <= 0.0:
				_state_left = 0.0
				_state = "active"
				_match_time = 0.0
				_zone_step = 0
				_zone_step_t = 0.0
				_zone_tick_accum = 0.0
				_start_active()
				_countdown_push(0.0)
				match_state_changed.emit("active")
				_state = "active"
				UpdateHudState()
				_host_broadcast_tick()
				_tick_accum = 0.0
			else:
				_countdown_push(_state_left)
	elif _state == "active":
		_match_time += delta
		# Swept hits: record positions for lag-comp rewind, then evaluate the
		# hit requests received since the last tick at this host sim time.
		_host_record_history()
		_host_flush_hits()
		_host_update_zone(delta)
		_host_update_timers(delta)
		_host_update_puddles()
		_host_update_packs(delta)
		_host_update_v14()
		_host_check_end()
	_tick_accum += delta
	if _tick_accum >= TICK_INTERVAL:
		_tick_accum = 0.0
		_host_broadcast_tick()


func _countdown_push(seconds: float) -> void:
	var rounded := snappedf(seconds, 0.1)
	if rounded != _countdown_last:
		_countdown_last = rounded
		countdown_changed.emit(seconds)


func _host_update_timers(delta: float) -> void:
	for id in _all_ids():
		if float(_respawn_left.get(id, 0.0)) > 0.0:
			var left: float = maxf(0.0, float(_respawn_left[id]) - delta)
			_respawn_left[id] = left
			if left <= 0.0:
				_host_respawn(id)
		var stun: float = maxf(0.0, float(_stun_left.get(id, 0.0)) - delta)
		if stun != float(_stun_left.get(id, 0.0)):
			_set_stun(id, stun)
		var prot: float = maxf(0.0, float(_prot_left.get(id, 0.0)) - delta)
		if prot != float(_prot_left.get(id, 0.0)):
			_prot_left[id] = prot
			if id == _local_id:
				local_protection_changed.emit(prot)
		# Shield expiry: drop it at its deadline regardless of how many crosses
		# are left (previously a shield with crosses left never expired).
		if _shield_expire.has(id) and _match_time >= float(_shield_expire[id]):
			_shield_expire.erase(id)
			_shield_left.erase(id)
			_broadcast({"k": "sh", "i": id, "n": 0})


func _start_active() -> void:
	# Host local: unlock + kaho robot for everyone happens via sync_state on clients.
	_lock_local(false)
	if _local_kaho():
		_grant_kaho_robot()


func _local_kaho() -> bool:
	return str(_chars.get(_local_id, "")) == "kaho"


func _grant_kaho_robot() -> void:
	if _player != null and _player.has_method("pvp_grant_kaho_robot"):
		_player.call("pvp_grant_kaho_robot")


# ----------------------------------------------------------------- zone

func _host_update_zone(delta: float) -> void:
	if _mode != "br":
		return
	if _sudden_death:
		# Sudden death: the ring keeps closing to zero, then the whole map is
		# outside the zone so the round always ends. Bounds are re-applied every
		# tick so the ring can never leave the city while it closes.
		_sd_left = maxf(0.0, _sd_left - delta)
		var sd_radius: float = _sd_from_radius * (_sd_left / _sudden_death_time)
		if _sd_left <= 0.0:
			sd_radius = 0.0
		_set_zone(_zone_center, sd_radius)
		_zone_damage(delta)
		return
	if _zone_step >= ZONE_STEPS.size():
		return
	var step: Dictionary = ZONE_STEPS[_zone_step]
	var dur: float = float(step.get("time", 0.0))
	_zone_step_t += delta
	var kind := str(step.get("kind", "hold"))
	if kind == "shrink":
		var u: float = clampf(_zone_step_t / maxf(dur, 0.001), 0.0, 1.0)
		_set_zone(_zone_from_center.lerp(_zone_to_center, u), lerpf(_zone_from_radius, _zone_to_radius, u))
	if _zone_step_t >= dur:
		if _zone_step < ZONE_STEPS.size() - 1:
			_zone_step += 1
			_zone_step_t = 0.0
			_enter_zone_step()
		elif not _sudden_death:
			# End of the final hold: enter sudden death.
			_sudden_death = true
			_sd_left = _sudden_death_time
			_sd_from_radius = _zone_radius
			_zone_from_radius = _zone_radius
			_emit_zone_warning()
	# Outside-zone damage after the grace hold.
	if _match_time > BR_GRACE:
		_zone_damage(delta)


func _zone_damage(delta: float) -> void:
	if _match_time <= BR_GRACE:
		return
	_zone_tick_accum += delta
	if _zone_tick_accum < _zone_tick:
		return
	_zone_tick_accum = 0.0
	var zero_zone: bool = _sudden_death and _zone_radius <= 0.05
	for id in _all_ids():
		if not is_alive(id):
			continue
		var pos = _peer_position(id)
		if pos == null:
			continue
		var p: Vector3 = pos
		var dx: float = p.x - _zone_center.x
		var dz: float = p.z - _zone_center.z
		if zero_zone or dx * dx + dz * dz > _zone_radius * _zone_radius:
			_host_player_damage(id, _zone_dps * _zone_tick, 0, "zone")


func _enter_zone_step() -> void:
	var step: Dictionary = ZONE_STEPS[_zone_step]
	_zone_from_center = _zone_center
	_zone_from_radius = _zone_radius
	_zone_to_center = _zone_center
	_zone_to_radius = _zone_radius
	if str(step.get("kind", "hold")) == "shrink":
		var new_radius: float = _zone_from_radius * float(step.get("to", 1.0))
		if step.has("abs"):
			new_radius = _zone_min_radius
		new_radius = clampf(new_radius, _zone_min_radius, _zone_from_radius)
		_zone_to_radius = new_radius
		# Next center must lie inside both circles (old and new) so the zone
		# never jumps; pick a random point within the overlap, then clamp it
		# into the walkable rect (clamping shrinks the offset, so the centre
		# stays inside the old circle as well).
		var max_off: float = maxf(0.0, _zone_from_radius - new_radius)
		if max_off > 0.01:
			var ang: float = _rng.randf() * TAU
			var dist: float = sqrt(_rng.randf()) * max_off
			_zone_to_center = _zone_from_center + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		var target2 := _clamp_to_walk(_zone_to_center.x, _zone_to_center.z)
		_zone_to_center = Vector3(target2.x, 0.0, target2.y)
		# The whole new circle must stay inside the city: also bound the radius
		# by the distance from the chosen centre to the nearest walkable edge.
		var max_target_r: float = _zone_max_radius(target2.x, target2.y)
		if new_radius > max_target_r:
			new_radius = max_target_r
		if new_radius < _zone_min_radius:
			# Too close to an edge for the minimum ring: stay at the old centre.
			_zone_to_center = Vector3(_zone_from_center.x, 0.0, _zone_from_center.z)
			new_radius = minf(new_radius, _zone_max_radius(_zone_from_center.x, _zone_from_center.z))
		_zone_to_radius = maxf(0.0, new_radius)
	_zone_tick_accum = 0.0
	if str(step.get("kind", "hold")) == "shrink":
		_emit_zone_warning()


## Tell the local player (and every client) that the ring is starting to close.
func _emit_zone_warning() -> void:
	if not _is_host:
		return
	Sfx.play_ui("sfx_zone_warning", -3.0)
	_broadcast({"k": "zn"})


# ------------------------------------------------------------ health packs

func _host_update_packs(delta: float) -> void:
	for i in range(PACK_POINTS.size()):
		if bool(_pack_active[i]):
			for id in _all_ids():
				if not is_alive(id):
					continue
				var pos = _peer_position(id)
				if pos == null:
					continue
				var p: Vector3 = pos
				var pp: Vector3 = _validate_pack_point(PACK_POINTS[i])
				var dx: float = p.x - pp.x
				var dz: float = p.z - pp.z
				var dy: float = p.y - pp.y
				if dx * dx + dz * dz <= PACK_PICK_RADIUS * PACK_PICK_RADIUS and absf(dy) <= 2.2:
					if float(_hp.get(id, _max_hp)) < _max_hp - 0.01:
						_set_hp(id, minf(_max_hp, float(_hp.get(id, _max_hp)) + _pack_heal))
						if id == _local_id:
							Sfx.play_ui("sfx_pickup_heal", -2.0)
						_pack_active[i] = false
						_pack_respawn[i] = _pack_respawn_time
						_broadcast({"k": "pk", "i": i, "a": 0, "n": _pack_respawn_time})
						pickup_changed.emit(_pack_active.duplicate())
						break
		else:
			_pack_respawn[i] = maxf(0.0, float(_pack_respawn[i]) - delta)
			if float(_pack_respawn[i]) <= 0.0:
				_pack_active[i] = true
				_broadcast({"k": "pk", "i": i, "a": 1, "n": 0.0})
				pickup_changed.emit(_pack_active.duplicate())


# --------------------------------------------------------------- damage

func _set_hp(id: int, hp: float) -> void:
	var old: float = float(_hp.get(id, _max_hp))
	_hp[id] = hp
	if _is_host and hp != old:
		hp_changed.emit(id, hp, _max_hp)


func _set_stun(id: int, seconds: float) -> void:
	var old: float = float(_stun_left.get(id, 0.0))
	if seconds == old:
		return
	_stun_left[id] = seconds
	if _is_host:
		stun_changed.emit(id, seconds)


func _host_apply_hit(attacker_id: int, center: Vector3, radius: float, damage: float, weapon: String) -> void:
	if not is_alive(attacker_id):
		return
	if weapon == "police_car":
		# vehicle is moved by the host/holder: use the caller's centre.
		pass
	# Cyt's domain wall blocks hits across it in both directions; the domain
	# owner's own attacks pass. Evaluated BEFORE the hit cooldown so a blocked
	# hit never consumes the attacker's cooldown.
	var domains := _active_domains()
	var d_points: Array = [center]
	if not domains.is_empty():
		var apos = _peer_position(attacker_id)
		if apos != null:
			d_points.append(apos)
	for id in _all_ids():
		if id == attacker_id or not is_alive(id):
			continue
		if not _point_hits_player(id, center, radius):
			continue
		if float(_prot_left.get(id, 0.0)) > 0.0:
			continue
		if not domains.is_empty():
			var vpos = _peer_position(id)
			if vpos != null and _domain_separates(domains, attacker_id, d_points, vpos):
				continue
		if _hit_cd_ready(attacker_id, id, weapon):
			_host_player_damage(id, damage, attacker_id, weapon)
	# v1.5: enemy sphere hits also damage Justsome clones (no explosion, no kill credit).
	_host_apply_hit_clones(attacker_id, center, radius, damage, weapon, domains, d_points)


func _hit_cd_ready(attacker_id: int, target_id: int, weapon: String) -> bool:
	var key := "%d:%d:%s" % [attacker_id, target_id, weapon]
	var last: float = float(_hit_cd.get(key, -999.0))
	if _match_time - last < _hit_cooldown:
		return false
	_hit_cd[key] = _match_time
	return true


func _point_hits_player(id: int, center: Vector3, radius: float) -> bool:
	var pos = _peer_position(id)
	if pos == null:
		return false
	var p: Vector3 = pos
	var lo: float = p.y + 0.25
	var hi: float = p.y + 1.55
	var cy: float = clampf(center.y, lo, hi)
	var dx: float = center.x - p.x
	var dy: float = center.y - cy
	var dz: float = center.z - p.z
	var reach: float = radius + 0.42
	return dx * dx + dy * dy + dz * dz <= reach * reach


func _ray_hit_t(id: int, origin: Vector3, direction: Vector3, length: float, eval_t: float = -1.0) -> float:
	var pos = _peer_position(id) if eval_t < 0.0 else _peer_position_at(id, eval_t)
	if pos == null:
		return length + 1.0
	var p: Vector3 = pos + Vector3(0.0, 0.9, 0.0)
	var oc: Vector3 = origin - p
	var b: float = oc.dot(direction)
	var c: float = oc.dot(oc) - 0.42 * 0.42
	var disc: float = b * b - c
	if disc < 0.0:
		return length + 1.0
	var t: float = -b - sqrt(disc)
	if t < 0.0:
		t = -b + sqrt(disc)
	if t < 0.0 or t > length:
		return length + 1.0
	return t


# ------------------------------------------------- swept hit validation (host)

## Host: record every player's position at host sim time for lag compensation.
## Called once per host physics tick; samples older than POS_HISTORY are
## dropped, so _peer_position_at() only ever rewinds by <= REWIND_MAX.
func _host_record_history() -> void:
	var cutoff: float = _match_time - POS_HISTORY
	for id in _all_ids():
		var pos = _peer_position(id)
		if pos == null:
			continue
		var hist: Array = _pos_hist.get(id, [])
		if not _pos_hist.has(id):
			_pos_hist[id] = hist
		hist.append([_match_time, pos])
		while hist.size() > 2 and float(hist[0][0]) < cutoff:
			hist.pop_front()
	if _match_time - _action_prune_t >= 1.0:
		_action_prune_t = _match_time
		_host_prune_actions()


## Host: drop per-action bookkeeping older than ACTION_MAX_AGE. The per-target
## dedupe keys in _hit_cd are cleared per match (and filtered by
## _remove_player()), like the legacy cooldown keys.
func _host_prune_actions() -> void:
	var keep_start := {}
	for k in _action_start.keys():
		if _match_time - float(_action_start[k]) <= ACTION_MAX_AGE:
			keep_start[k] = _action_start[k]
	_action_start = keep_start
	if not _action_hit_done.is_empty():
		var keep_done := {}
		for k in _action_hit_done.keys():
			if _action_start.has(k):
				keep_done[k] = true
		_action_hit_done = keep_done


## Host: player `pid`'s position at host sim time `t` from the position
## history (latest sample at or before `t`; first/last sample as fallback).
func _peer_position_at(pid: int, t: float) -> Variant:
	var hist = _pos_hist.get(pid)
	if hist == null or (hist as Array).is_empty():
		return _peer_position(pid)
	var arr: Array = hist
	var best = arr[0][1]
	for s in arr:
		if float(s[0]) <= t:
			best = s[1]
		else:
			break
	return best


## Host: queue one hit request for evaluation on the next physics tick.
## Bounded so a flooding client cannot grow the queue without limit.
func _queue_hit(req: Dictionary) -> void:
	if _hit_queue.size() >= 128:
		return
	_hit_queue.append(req)


## Host: evaluate the hit requests received since the last physics tick at
## host simulation time (this tick's _match_time and recorded history).
func _host_flush_hits() -> void:
	if _hit_queue.is_empty():
		return
	var queue: Array = _hit_queue
	_hit_queue = []
	if _state != "active":
		return
	for req in queue:
		var from_id: int = int(req.get("from", 0))
		if not is_alive(from_id):
			continue
		match str(req.get("kind", "")):
			"sweep":
				_host_apply_sweep(from_id, req["f"], req["t"], float(req["r"]), float(req["d"]), str(req["w"]), int(req["a"]), float(req.get("rew", 0.0)))
			"hit":
				# Legacy sphere request (local_attack_hit / WorldDamage.hit):
				# unchanged sphere + 0.45 s per attacker:target:weapon cooldown.
				_host_apply_hit(from_id, req["c"], float(req["r"]), float(req["d"]), str(req["w"]))
			"laser":
				_host_apply_laser(from_id, req["o"], req["dir"], float(req["l"]), float(req["d"]), str(req["w"]), int(req["a"]), float(req.get("rew", 0.0)))


## Host: rewind amount for one client report. The client echoes the newest
## host match time it received ("gt") and how many local ms ago ("ga");
## host_now - gt - ga is the round trip, measured on the host clock only.
## rewind = rtt/2 + avatar interpolation delay, clamped to REWIND_MAX.
func _rewind_for(data: Dictionary) -> float:
	if not data.has("gt"):
		return 0.0
	var gt: float = float(data.get("gt", 0.0))
	var ga: float = clampf(float(data.get("ga", 0.0)), 0.0, 5000.0) / 1000.0
	var rtt: float = clampf(_match_time - gt - ga, 0.0, 1.0)
	return clampf(rtt * 0.5 + REWIND_INTERP, 0.0, REWIND_MAX)


## Host: evaluate one swept report (backlog §3). The hit volume is the sphere
## of `radius` swept from `from` to `to`; a target is hit when the closest
## distance between that segment and the target's capsule segment
## (y+0.25..y+1.55, reach = radius + 0.42) is within reach and no static
## wall/building lies between the two closest points. Targets are evaluated at
## `_match_time - rewind`. Single-target weapons hit the first target along the
## sweep and finish the action; PIERCING_WEAPONS hit each target once.
## Dedupe key: (attacker, action_id, target); `action_id` 0 = one-off action.
func _host_apply_sweep(attacker_id: int, from: Vector3, to: Vector3, radius: float, damage: float, weapon: String, action_id: int, rewind: float = 0.0) -> void:
	if not is_alive(attacker_id) or damage <= 0.0:
		return
	if from.distance_to(to) > MAX_SWEEP_LEN:
		return
	if action_id <= 0:
		action_id = next_action_id()
	var akey := "%d:%d" % [attacker_id, action_id]
	var first: float = float(_action_start.get(akey, -1.0))
	if first < 0.0:
		_action_start[akey] = _match_time
	elif _match_time - first > ACTION_MAX_AGE:
		return
	var piercing: bool = PIERCING_WEAPONS.has(weapon)
	if not piercing and _action_hit_done.has(akey):
		return
	var eval_t: float = _match_time - clampf(rewind, 0.0, REWIND_MAX)
	# Cyt's domain wall blocks hits across it in both directions (owner passes);
	# blocked targets are dropped before any hit/action cooldown is consumed.
	var domains := _active_domains()
	var spoints: Array = [from]
	if not domains.is_empty():
		var sapos = _peer_position_at(attacker_id, eval_t)
		if sapos != null:
			spoints.append(sapos)
	var hits: Array = []
	for id in _all_ids():
		if id == attacker_id or not is_alive(id):
			continue
		if float(_prot_left.get(id, 0.0)) > 0.0:
			continue
		var h: Array = _sweep_hit_info(id, from, to, radius, eval_t)
		if h.is_empty():
			continue
		if not domains.is_empty():
			var vpos = _peer_position_at(id, eval_t)
			if vpos != null and _domain_separates(domains, attacker_id, spoints, vpos):
				continue
		hits.append([float(h[0]), id])
	# v1.5: Justsome clones are sweep targets too. A clone hit carries its clone id
	# as a negative target id so the single-target / piercing paths stay uniform.
	for c in _clones:
		if int(c.owner) == attacker_id:
			continue
		var ch: Array = _sweep_hit_info_at(c.pos, from, to, radius)
		if ch.is_empty():
			continue
		if not domains.is_empty() and _domain_separates(domains, attacker_id, spoints, c.pos):
			continue
		hits.append([float(ch[0]), -int(c.id)])
	if hits.is_empty():
		return
	if not piercing:
		hits.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
		for entry in hits:
			var hid: int = int(entry[1])
			if not _action_hit_ready(attacker_id, action_id, hid):
				continue
			_action_hit_done[akey] = true
			if hid < 0:
				_host_clone_damage(attacker_id, -hid, damage, weapon)
			else:
				_host_player_damage(hid, damage, attacker_id, weapon)
			break
		return
	for entry in hits:
		var pid: int = int(entry[1])
		if not _action_hit_ready(attacker_id, action_id, pid):
			continue
		if pid < 0:
			_host_clone_damage(attacker_id, -pid, damage, weapon)
		else:
			_host_player_damage(pid, damage, attacker_id, weapon)


## Host: per-(target, attacker, action) dedupe for swept actions. The key
## layout "<target>:<attacker>:<action>" matches _remove_player()'s existing
## filter (begins_with covers the target, contains covers the attacker).
func _action_hit_ready(attacker_id: int, action_id: int, target_id: int) -> bool:
	var key := "%d:%d:%d" % [target_id, attacker_id, action_id]
	if _hit_cd.has(key):
		return false
	_hit_cd[key] = _match_time
	return true


## Host: closest approach between the swept segment [from, to] and player
## `id`'s capsule (segment y+0.25..y+1.55, radius 0.42) at host time `eval_t`.
## Returns [] on a miss or [s, distance_sq]: s = position along the sweep
## (0..1) of the closest point. Occlusion: the line between the two closest
## points must not cross the static world.
func _sweep_hit_info(id: int, from: Vector3, to: Vector3, radius: float, eval_t: float) -> Array:
	var pos = _peer_position_at(id, eval_t)
	if pos == null:
		return []
	var p: Vector3 = pos
	var c0: Vector3 = p + Vector3(0.0, 0.25, 0.0)
	var c1: Vector3 = p + Vector3(0.0, 1.55, 0.0)
	var seg: Array = _seg_seg_closest(from, to, c0, c1)
	var reach: float = radius + 0.42
	if float(seg[0]) > reach * reach:
		return []
	var s: float = float(seg[1])
	var t: float = float(seg[2])
	if _world_blocks(from.lerp(to, s), c0.lerp(c1, t)):
		return []
	return [s, float(seg[0])]


## Host: laser sweep (piercing ray) evaluated at `_match_time - rewind`.
func _host_apply_laser(attacker_id: int, origin: Vector3, direction: Vector3, length: float, damage: float, weapon: String, action_id: int, rewind: float = 0.0) -> void:
	if not is_alive(attacker_id) or damage <= 0.0:
		return
	if action_id <= 0:
		action_id = next_action_id()
	var eval_t: float = _match_time - clampf(rewind, 0.0, REWIND_MAX)
	# Cyt's domain wall blocks hits across it in both directions (owner passes);
	# blocked targets are dropped before _action_hit_ready consumes the dedupe.
	var domains := _active_domains()
	var lpoints: Array = [origin]
	if not domains.is_empty():
		var lapos = _peer_position_at(attacker_id, eval_t)
		if lapos != null:
			lpoints.append(lapos)
	for pid in _all_ids():
		if pid == attacker_id or not is_alive(pid):
			continue
		if float(_prot_left.get(pid, 0.0)) > 0.0:
			continue
		var t: float = _ray_hit_t(pid, origin, direction, length, eval_t)
		if t > length:
			continue
		if _world_blocks(origin, origin + direction * t):
			continue
		if not domains.is_empty():
			var vpos = _peer_position_at(pid, eval_t)
			if vpos != null and _domain_separates(domains, attacker_id, lpoints, vpos):
				continue
		if not _action_hit_ready(attacker_id, action_id, pid):
			continue
		_host_player_damage(pid, damage, attacker_id, weapon)
	# v1.5: laser rays also damage Justsome clones.
	_host_apply_laser_clones(attacker_id, origin, direction, length, damage, weapon, action_id, eval_t, domains, lpoints)


## Host: true when the static world (WORLD_BLOCK_MASK) lies between two points.
func _world_blocks(from: Vector3, to: Vector3) -> bool:
	var delta := to - from
	var dist := delta.length()
	if dist < 0.03:
		return false
	var space := _world_space()
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to, WORLD_BLOCK_MASK)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	# Cyt's domain dome is a translucent area, not a piece of the world: its
	# real wall body also sits on layer 1 (the player mask includes it), so it
	# must be excluded here or a projectile / laser overlapping the dome would
	# fizzle on the wall (the domain's own two-way rule handles the wall).
	var excl: Array[RID] = _domain_wall_rids()
	if not excl.is_empty():
		q.exclude = excl
	var res := space.intersect_ray(q)
	if res.is_empty():
		return false
	var hit_pos: Vector3 = res.get("position", to)
	return hit_pos.distance_to(from) < dist - 0.02


func _world_space() -> PhysicsDirectSpaceState3D:
	var vp := get_viewport()
	if vp == null:
		return null
	var world := vp.find_world_3d()
	if world == null:
		return null
	return world.direct_space_state


# ------------------------------------------------- Cyt domain two-way block
#
# Cyt's ultimate (`scripts/characters/domain_expansion.gd`, group
# "domain_zone") is a sphere of radius `radius` centred on the dome node
# (y = 0). While it is up the host hit pipeline treats its surface as a wall:
# a hit is refused when the attacker and the victim are on opposite sides of
# the sphere - both outside->inside (a shot at someone standing in the dome)
# and inside->outside (someone inside the dome attacking out). Attacks that
# start and end on the same side pass, and the domain owner's own attacks
# always pass (the dome belongs to him). A refused hit never consumes the
# attacker's hit cooldown / action dedupe, so it can still land once the
# geometry allows it (or after the dome expires). The physical wall itself is
# static (domain_expansion.gd); this is the equivalent rule for hits.

## Active Cyt domains: array of [center: Vector3, radius: float, owner_id: int].
## `owner_id` comes from the dome's "owner_id" meta (-1 = unknown owner, which
## only blocks non-owners since no attacker id matches).
func _active_domains() -> Array:
	var out: Array = []
	if not is_inside_tree():
		return out
	for node in get_tree().get_nodes_in_group("domain_zone"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var n := node as Node3D
		if n.is_queued_for_deletion() or not n.is_inside_tree():
			continue
		var r: float = float(n.get("radius"))
		if r <= 0.0:
			continue
		out.append([n.global_position, r, int(n.get_meta("owner_id", -1))])
	return out


## True when `attacker_id`'s attack must be blocked by one of `domains`:
## any of the attack's `points` (e.g. hit centre / sweep origin plus the
## attacker's own position) is on the opposite side of a domain's sphere from
## the victim. Domains owned by the attacker never block.
func _domain_separates(domains: Array, attacker_id: int, points: Array, victim_pos: Vector3) -> bool:
	for d in domains:
		var dom: Array = d
		var center: Vector3 = dom[0]
		var r: float = float(dom[1])
		var owner_id: int = int(dom[2])
		if owner_id == attacker_id:
			continue
		var r2: float = r * r
		var v_in: bool = victim_pos.distance_squared_to(center) <= r2
		for pt in points:
			if pt == null:
				continue
			var p: Vector3 = pt
			var p_in: bool = p.distance_squared_to(center) <= r2
			if p_in != v_in:
				return true
	return false


## RIDs of the Cyt domain wall bodies (group "domain_wall", added by
## domain_expansion.gd). Excluded from the "static world" occlusion raycast.
func _domain_wall_rids() -> Array[RID]:
	var out: Array[RID] = []
	if not is_inside_tree():
		return out
	for node in get_tree().get_nodes_in_group("domain_wall"):
		if node is CollisionObject3D and is_instance_valid(node):
			out.append((node as CollisionObject3D).get_rid())
	return out


## Closest points between segments [p1,q1] and [p2,q2]. Returns
## [distance_sq, s, t] with s/t the parameters (0..1) of the closest points on
## each segment. Degenerate (zero-length) segments are handled as points.
static func _seg_seg_closest(p1: Vector3, q1: Vector3, p2: Vector3, q2: Vector3) -> Array:
	var d1 := q1 - p1
	var d2 := q2 - p2
	var r := p1 - p2
	var a := d1.dot(d1)
	var e := d2.dot(d2)
	var f := d2.dot(r)
	var s := 0.0
	var t := 0.0
	if a <= 0.00000001 and e <= 0.00000001:
		return [r.dot(r), 0.0, 0.0]
	if a <= 0.00000001:
		t = clampf(f / e, 0.0, 1.0)
	else:
		var c := d1.dot(r)
		if e <= 0.00000001:
			s = clampf(-c / a, 0.0, 1.0)
		else:
			var b := d1.dot(d2)
			var denom := a * e - b * b
			if denom > 0.00000001:
				s = clampf((b * f - c * e) / denom, 0.0, 1.0)
			t = (b * s + f) / e
			if t < 0.0:
				t = 0.0
				s = clampf(-c / a, 0.0, 1.0)
			elif t > 1.0:
				t = 1.0
				s = clampf((b - c) / a, 0.0, 1.0)
	var diff := (p1 + d1 * s) - (p2 + d2 * t)
	return [diff.dot(diff), s, t]


## Host applies damage to a player. `attacker_id` 0 means environment/zone.
func _host_player_damage(victim: int, damage: float, attacker_id: int, weapon: String) -> void:
	if not is_alive(victim) or damage <= 0.0:
		return
	# Respawn protection applies to every damage source (zone included).
	if float(_prot_left.get(victim, 0.0)) > 0.0:
		return
	# Cross shield blocks attacks from other players and loses one cross.
	if attacker_id != victim and attacker_id != 0 and weapon != "zone":
		if float(_shield_left.get(victim, 0.0)) > 0.0:
			_shield_left[victim] = float(_shield_left[victim]) - 1.0
			_broadcast({"k": "sh", "i": victim, "n": _shield_left[victim]})
			if victim == _local_id:
				# on_local_shield_blocked() already emits shield_blocked once.
				on_local_shield_blocked()
			return
	# v1.4 Dustin tank soaks incoming player damage instead of the pilot's HP
	# (zone and self-inflicted damage still hit HP). The tank's own eject/blast
	# goes through attacker 0 after the tank is already gone.
	if attacker_id != victim and attacker_id != 0 and weapon != "zone" and bool(_tank_active.get(victim, false)):
		_host_tank_absorb(victim, damage)
		return
	# v1.5 Fulk charge ram: damage guard while winding up / dashing.
	if attacker_id != victim and attacker_id != 0 and weapon != "zone":
		if float(_ram_guard_until.get(victim, -1.0)) > _match_time:
			damage *= 1.0 - _fulk_ram_reduction
	var hp: float = maxf(0.0, float(_hp.get(victim, _max_hp)) - damage)
	_set_hp(victim, hp)
	var killed: bool = hp <= 0.0
	if victim == _local_id:
		local_damaged.emit(damage, hp, _max_hp)
	if attacker_id == _local_id:
		local_hit_confirmed.emit(victim, damage, weapon, killed)
		if killed:
			Sfx.play_ui("sfx_kill_confirm", -2.0)
	elif attacker_id != 0:
		_broadcast({"k": "hc", "a": attacker_id, "v": victim, "d": damage, "w": weapon, "kl": 1 if killed else 0})
	if killed:
		_host_kill(victim, attacker_id, weapon)
		_v14_on_player_killed(victim)
	else:
		_v14_on_player_damaged(victim, attacker_id, weapon)


func shield_blocked_emit() -> void:
	shield_blocked.emit()


func _host_kill(victim: int, attacker_id: int, weapon: String) -> void:
	_alive[victim] = false
	_deaths[victim] = int(_deaths.get(victim, 0)) + 1
	_death_order.append(victim)
	var killer_id := 0
	if attacker_id != 0 and attacker_id != victim and _names.has(attacker_id):
		killer_id = attacker_id
		_kills[killer_id] = int(_kills.get(killer_id, 0)) + 1
	var killer_info: Dictionary = _player_info(killer_id) if killer_id != 0 else {}
	var victim_info: Dictionary = _player_info(victim)
	kill_feed_event.emit(killer_info, victim_info, weapon)
	_broadcast({"k": "kf", "kl": killer_id, "v": victim, "w": weapon})
	if _mode == "brawl":
		_respawn_left[victim] = _brawl_respawn
	else:
		_respawn_left[victim] = 0.0
	if victim == _local_id:
		_on_local_killed()
	_update_remote_visibilities()
	# Immediate state so clients see the death without waiting a tick.
	_host_broadcast_tick()
	_host_check_end()


func _host_respawn(id: int) -> void:
	_alive[id] = true
	_v14_on_player_killed(id)
	_hp[id] = _max_hp
	_prot_left[id] = _protect_time
	_respawn_left[id] = 0.0
	_stun_left[id] = 0.0
	var pos: Vector3 = _validate_spawn_point(_pick_spawn(id))
	_broadcast({"k": "sp", "i": id, "p": [pos.x, pos.y, pos.z], "n": _protect_time})
	if id == _local_id:
		_apply_local_respawn(pos)
		local_respawned.emit()
	_update_remote_visibilities()
	_host_broadcast_tick()


## Host: give every player a distinct spawn point at match start. Broadcast in
## the countdown ticks ("s") so clients that load the scene late still get it.
func _assign_spawns() -> void:
	_spawn_pack.clear()
	var order: Array = []
	for i in range(SPAWN_POINTS.size()):
		order.append(i)
	order.shuffle()
	var slot := 0
	for p in _roster:
		var idx: int = int(order[slot % order.size()])
		slot += 1
		var pos: Vector3 = _validate_spawn_point(SPAWN_POINTS[idx])
		_spawn_pack.append([int(p.id), pos.x, pos.y, pos.z])


func _host_place_own_spawn() -> void:
	for e in _spawn_pack:
		if int(e[0]) == _local_id:
			_apply_local_respawn(_validate_spawn_point(Vector3(float(e[1]), float(e[2]), float(e[3]))))
			return


func _pick_spawn(id: int) -> Vector3:
	if _spawn_pack.size() > 0 and _state == "countdown":
		for e in _spawn_pack:
			if int(e[0]) == id:
				return Vector3(float(e[1]), float(e[2]), float(e[3]))
	# Brawl respawn: prefer the point farthest from other living players.
	var best: Vector3 = _validate_spawn_point(SPAWN_POINTS[_rng.randi_range(0, SPAWN_POINTS.size() - 1)])
	if _mode == "brawl":
		var best_score := -1.0
		for cand in SPAWN_POINTS:
			var mn := 9999.0
			for other in _all_ids():
				if other == id or not is_alive(other):
					continue
				var pos = _peer_position(other)
				if pos == null:
					continue
				var d: float = (Vector3(pos) - cand).length()
				mn = minf(mn, d)
			if mn > best_score:
				best_score = mn
				best = _validate_spawn_point(cand)
	return _validate_spawn_point(best)


const PUDDLE_LIFETIME := 14.5

## Yoga puddles stay on the floor for a while: the host keeps each reported
## puddle around and stuns (once per puddle per player) anyone stepping into it.
func _host_apply_puddle(owner_id: int, center: Vector3, radius: float, seconds: float, uid: int) -> void:
	var key := "%d:%d" % [owner_id, uid]
	if _stun_seen.has(key):
		return
	_stun_seen[key] = true
	_puddles.append({
		"owner": owner_id,
		"c": center,
		"r": radius,
		"s": seconds,
		"hit": {},
		"until": _match_time + PUDDLE_LIFETIME,
	})
	_host_update_puddles()


## Host: one-shot splash stun from Yoga's throw-up globs (v1.3). Same reach as
## the puddle check (feet within `radius` in XZ, |dy| <= 1.6) but resolved once
## at the impact position; the thrower is never stunned by his own splash.
func _host_apply_splash_stun(owner_id: int, center: Vector3, radius: float, seconds: float, uid: int) -> void:
	if seconds <= 0.0:
		return
	var key := "%d:%d" % [owner_id, uid]
	if _stun_seen.has(key):
		return
	_stun_seen[key] = true
	for id in _all_ids():
		if id == owner_id or not is_alive(id):
			continue
		var pos = _peer_position(id)
		if pos == null:
			continue
		var p: Vector3 = pos
		var dx: float = p.x - center.x
		var dz: float = p.z - center.z
		if dx * dx + dz * dz <= radius * radius and absf(p.y - center.y) <= 1.6:
			_host_set_stun(id, maxf(float(_stun_left.get(id, 0.0)), seconds))


func _host_update_puddles() -> void:
	if _puddles.is_empty():
		return
	var alive_puddles: Array = []
	for e in _puddles:
		var d: Dictionary = e
		if _match_time > float(d.get("until", 0.0)):
			continue
		alive_puddles.append(d)
		var owner_id: int = int(d.get("owner", 0))
		var center: Vector3 = d.get("c", Vector3.ZERO)
		var radius: float = float(d.get("r", 1.0))
		var seconds: float = float(d.get("s", 1.0))
		var hit_map: Dictionary = d.get("hit", {})
		for id in _all_ids():
			if id == owner_id or not is_alive(id) or hit_map.has(id):
				continue
			var pos = _peer_position(id)
			if pos == null:
				continue
			var p: Vector3 = pos
			var dx: float = p.x - center.x
			var dz: float = p.z - center.z
			if dx * dx + dz * dz <= radius * radius and absf(p.y - center.y) <= 1.6:
				hit_map[id] = true
				_host_set_stun(id, maxf(float(_stun_left.get(id, 0.0)), seconds))
		d["hit"] = hit_map
	_puddles = alive_puddles


func _host_set_stun(id: int, seconds: float) -> void:
	_set_stun(id, maxf(0.0, seconds))


# ---------------------------------------------------- v1.4 host ability rules

## Host: apply one ability action payload from `caster`.
func _host_handle_act(caster: int, data: Dictionary) -> void:
	if not is_alive(caster):
		return
	match str(data.get("n", "")):
		"dustin_q":
			_host_act_dustin_q(caster, data)
		"dustin_tank":
			_host_act_dustin_tank(caster, bool(data.get("on", false)))
		"banana_peel":
			_host_act_banana_peel(caster, data)
		"banana_stealth":
			_host_act_banana_stealth(caster, data)
		"paksum_clones":
			_host_act_paksum_clones(caster, data)
		"fulk_ram":
			_host_act_fulk_ram(caster, data)


## Host (v1.5): Fulk's charge ram casts a damage guard over the wind-up + dash
## (`t` seconds from the caster): incoming player damage is scaled by
## (1 - fulk.ram_damage_reduction) while it lasts.
func _host_act_fulk_ram(caster: int, data: Dictionary) -> void:
	var t: float = clampf(float(data.get("t", 1.0)), 0.0, 3.0)
	if t <= 0.0:
		return
	_ram_guard_until[caster] = _match_time + t


## Vector3 from a Vector3 or [x, y, z] payload field (null when malformed).
func _v14_vec3(v: Variant) -> Variant:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return null


func _v14_arr(v: Variant) -> Array:
	if v is Vector3:
		var p: Vector3 = v
		return [p.x, p.y, p.z]
	return [0.0, 0.0, 0.0]


## Host: broadcast an ability fx to the room and echo it to the host's own
## client the same way a remote client receives it (NetGame._apply_fx).
func _v14_fx(kind: String, data: Dictionary) -> void:
	if not _is_host:
		return
	_broadcast({"k": "fx", "f": kind, "a": data})
	if _net_game != null and is_instance_valid(_net_game) and _net_game.has_method("_apply_fx"):
		_net_game.call("_apply_fx", _local_id, kind, data)


## Host (v1.4.4): Dustin Q homing — while the volley is in flight, move each
## missile's landing point onto its locked target's CURRENT position (spare
## missiles keep their scatter offset around that target). Dead targets keep
## their last known spot. A ~12 Hz "dustin_q_track" fx lets every client bend
## the visible curves the same way; the hit test at landing uses these points.
func _host_track_dustin_q() -> void:
	if _dustin_pending.is_empty():
		return
	for e in _dustin_pending:
		# v1.5.2: tracking ends dustin.q_track_time (0.7 s) after the cast; the
		# landing point then freezes so a moving target can dodge the last 0.1 s.
		if _match_time - float(e.get("ct", -1.0)) >= _dq_track_time:
			continue
		var ids: Array = e.get("ids", [])
		if ids.is_empty():
			continue
		var pts: Array = e.get("pts", [])
		var offs: Array = e.get("offs", [])
		var changed: bool = false
		for i in range(mini(ids.size(), pts.size())):
			var tid: int = int(ids[i])
			if tid <= 0 or not is_alive(tid):
				continue
			var pv: Variant = _peer_position(tid)
			if not (pv is Vector3):
				continue
			var np: Vector3 = pv
			if i < offs.size():
				var off: Vector3 = offs[i]
				if off.length_squared() > 0.0001:
					var cl: Vector2 = _clamp_to_walk(np.x + off.x, np.z + off.z)
					np = Vector3(cl.x, np.y, cl.y)
			if (pts[i] as Vector3).distance_squared_to(np) > 0.0004:
				pts[i] = np
				changed = true
		if changed and _match_time - float(e.get("track_t", -1.0)) >= 0.08:
			e["track_t"] = _match_time
			var ts: Array = []
			for p in pts:
				ts.append(_v14_arr(p))
			_v14_fx("dustin_q_track", {"ts": ts, "id": int(e.get("owner", 0))})


## Host: Dustin Q — pick up to dustin.q_count enemies inside the aim cone (in
## range, nearest first); remaining missiles fall on the aim point (or a ring
## around it). Missiles land dustin.q_delay seconds later.
func _host_act_dustin_q(caster: int, data: Dictionary) -> void:
	var pv: Variant = _v14_vec3(data.get("p", null))
	if not (pv is Vector3):
		return
	var origin: Vector3 = pv
	if not _request_origin_ok(caster, origin):
		return
	var aim_dir := Vector3.ZERO
	var dv: Variant = _v14_vec3(data.get("d", null))
	if dv is Vector3:
		aim_dir = Vector3((dv as Vector3).x, 0.0, (dv as Vector3).z)
	var av: Variant = _v14_vec3(data.get("a", null))
	if aim_dir.length() < 0.001 and av is Vector3:
		aim_dir = Vector3((av as Vector3).x - origin.x, 0.0, (av as Vector3).z - origin.z)
	if aim_dir.length() < 0.001:
		aim_dir = Vector3.FORWARD
	aim_dir = aim_dir.normalized()
	var aim_point := origin + aim_dir * minf(_dq_range * 0.5, 10.0)
	if av is Vector3:
		var ap: Vector3 = av
		var cl: Vector2 = _clamp_to_walk(ap.x, ap.z)
		aim_point = Vector3(cl.x, clampf(ap.y, 0.0, 3.0), cl.y)
	var cos_cone: float = cos(deg_to_rad(_dq_cone_deg))
	var cands: Array = []
	for id in _all_ids():
		if id == caster or not is_alive(id):
			continue
		var posv: Variant = _peer_position(id)
		if not (posv is Vector3):
			continue
		var v: Vector3 = posv
		var flat := Vector3(v.x - origin.x, 0.0, v.z - origin.z)
		var dist: float = flat.length()
		if dist > _dq_range:
			continue
		if dist > 0.05 and flat.normalized().dot(aim_dir) < cos_cone:
			continue
		cands.append({"d": dist, "p": v, "id": id})
	cands.sort_custom(func(x, y): return float(x["d"]) < float(y["d"]))
	var points: Array = []
	var ids: Array = []
	var offs: Array = []
	var take: int = mini(_dq_count, cands.size())
	for i in range(take):
		points.append(cands[i]["p"])
		ids.append(int(cands[i]["id"]))
		offs.append(Vector3.ZERO)
	for k in range(take, _dq_count):
		if take > 0:
			# v1.4.3: fewer enemies than missiles - the spare missiles stay on
			# the last auto-aimed enemy with a small scatter, so a 1v1 volley
			# still lands all three around the target.
			var base_p: Vector3 = cands[take - 1]["p"]
			var ang_b: float = TAU * float(k - take + 1) / float(maxi(1, _dq_count - take)) + 0.6
			var off_b := Vector3(cos(ang_b), 0.0, sin(ang_b)) * 0.45
			var cl_b: Vector2 = _clamp_to_walk(base_p.x + off_b.x, base_p.z + off_b.z)
			points.append(Vector3(cl_b.x, base_p.y, cl_b.y))
			ids.append(int(cands[take - 1]["id"]))
			offs.append(off_b)
		else:
			# No enemies in reach: ring around the cursor aim point (dust on the ground).
			var ang: float = TAU * float(k) / float(maxi(1, _dq_count)) + 0.5
			var off := Vector3(cos(ang), 0.0, sin(ang)) * 0.9
			var cl2: Vector2 = _clamp_to_walk(aim_point.x + off.x, aim_point.z + off.z)
			points.append(Vector3(cl2.x, aim_point.y, cl2.y))
			ids.append(0)
			offs.append(Vector3.ZERO)
	if points.is_empty():
		return
	while _dustin_pending.size() >= 64:
		_dustin_pending.pop_front()
	# v1.4.4: the targets locked at cast are tracked while the volley flies -
	# pts/ids/offs let _host_track_dustin_q move each landing point onto the
	# enemy's CURRENT position so a moving target is actually chased.
	_dustin_pending.append({"owner": caster, "at": _match_time + _dq_delay, "pts": points, "ids": ids, "offs": offs, "radius": _dq_radius, "damage": _dq_pvp, "track_t": _match_time, "ct": _match_time})
	# v1.4.3 Q revamp: the volley really leaves Dustin. Each missile starts at
	# his shoulder (staggered ~0.04 s apart), follows a composite cubic Bezier
	# (launch pop -> banked turn -> steep dive) and lands on its target at
	# q_delay (0.8 s) - the client rebuilds the same curve from from/target/side.
	var ts: Array = []
	var froms: Array = []
	var sides: Array = []
	var flat_aim := Vector3(aim_dir.x, 0.0, aim_dir.z)
	if flat_aim.length() < 0.001:
		flat_aim = Vector3.FORWARD
	flat_aim = flat_aim.normalized()
	var right := Vector3(-flat_aim.z, 0.0, flat_aim.x)
	var count: int = points.size()
	for i in range(count):
		var tg: Vector3 = points[i]
		var side: float = float(i) - float(count - 1) * 0.5
		var from: Vector3 = origin + Vector3(0.0, 1.15, 0.0) + right * (side * 0.28)
		ts.append(_v14_arr(tg))
		froms.append(_v14_arr(from))
		sides.append(side)
	_v14_fx("dustin_q_missiles", {"ts": ts, "froms": froms, "sides": sides, "stagger": _dq_stagger, "dur": _dq_delay, "r": _dq_radius, "id": caster})


## Host: apply the missile strikes that are due this tick.
func _host_q_land(entry: Dictionary) -> void:
	var owner_id: int = int(entry.get("owner", 0))
	var radius: float = float(entry.get("radius", 1.0))
	var damage: float = float(entry.get("damage", 0.0))
	if damage <= 0.0:
		return
	for pt in entry.get("pts", []):
		if _state != "active":
			return
		var p: Vector3 = pt
		for id in _all_ids():
			if id == owner_id or not is_alive(id):
				continue
			if not _point_hits_player(id, p, radius):
				continue
			_host_player_damage(id, damage, owner_id, "dustin_q")


## Host: Dustin tank on/off. Turning the tank on fills its shield HP; turning
## it off is the pilot's early eject (no eject damage, no stun, no blast).
func _host_act_dustin_tank(caster: int, on: bool) -> void:
	if on:
		var hp: float = _tank_hp_for_match()
		_tank_active[caster] = true
		_tank_hp[caster] = hp
		_tank_max[caster] = hp
		_v14_tank_fx(caster, hp, hp)
	else:
		if _tank_active.has(caster) or _tank_hp.has(caster):
			_tank_active.erase(caster)
			_tank_hp.erase(caster)
			_tank_max.erase(caster)
			_v14_tank_fx(caster, 0.0)


## Full tank HP for this match: base `dustin.tank_hp` plus
## `dustin.tank_hp_per_player` for every extra player in the roster.
func _tank_hp_for_match() -> float:
	return _dt_tank_hp + _dt_tank_hp_per_player * float(maxi(0, _roster.size() - 1))


func _v14_tank_fx(id: int, hp: float, max_hp: float = 0.0) -> void:
	var a := {"id": id, "hp": hp}
	if max_hp > 0.0:
		a["mx"] = max_hp
	_v14_fx("tank_hp", a)
	tank_hp_changed.emit(id, hp)


## Host: player damage is absorbed by the victim's active Dustin tank.
func _host_tank_absorb(victim: int, damage: float) -> void:
	var hp: float = maxf(0.0, float(_tank_hp.get(victim, 0.0)) - damage)
	if hp > 0.0:
		_tank_hp[victim] = hp
		_v14_tank_fx(victim, hp, maxf(0.0, float(_tank_max.get(victim, 0.0))))
		return
	_host_destroy_tank(victim)


## Host: the tank breaks — the pilot is ejected (own damage + stun) and the
## explosion hurts the other players around the tank.
func _host_destroy_tank(id: int) -> void:
	_tank_active.erase(id)
	_tank_hp.erase(id)
	_tank_max.erase(id)
	var pos := Vector3.ZERO
	var pv: Variant = _peer_position(id)
	if pv is Vector3:
		pos = pv
	_v14_tank_fx(id, 0.0)
	_v14_fx("tank_destroy", {"id": id, "p": _v14_arr(pos)})
	tank_destroyed.emit(id, pos)
	_host_set_stun(id, maxf(float(_stun_left.get(id, 0.0)), _dt_tank_eject_stun))
	if _dt_tank_eject_damage > 0.0:
		_host_player_damage(id, _dt_tank_eject_damage, 0, "dustin_tank_eject")
	for other in _all_ids():
		if other == id or not is_alive(other):
			continue
		var opv: Variant = _peer_position(other)
		if not (opv is Vector3):
			continue
		var op: Vector3 = opv
		var dx: float = op.x - pos.x
		var dz: float = op.z - pos.z
		if dx * dx + dz * dz <= _dt_tank_explode_radius * _dt_tank_explode_radius and absf(op.y - pos.y) <= 2.0:
			_host_player_damage(other, _dt_tank_explode_pvp, id, "dustin_tank_explode")


## Host: Banana Man peel — up to banana.peel_max per owner (oldest is replaced
## and removed from every client through "peel_remove").
func _host_act_banana_peel(caster: int, data: Dictionary) -> void:
	var pv: Variant = _v14_vec3(data.get("p", null))
	if not (pv is Vector3):
		return
	var p: Vector3 = pv
	if not is_finite(p.x) or not is_finite(p.z):
		return
	var cl: Vector2 = _clamp_to_walk(p.x, p.z)
	var py: float = clampf(p.y, 0.0, 5.0) if is_finite(p.y) else 0.0
	var pos := Vector3(cl.x, py, cl.y)
	# Per-owner cap: drop the owner's oldest peel first.
	var owner_count := 0
	for pe in _peels:
		if int(pe.get("owner", 0)) == caster:
			owner_count += 1
	while owner_count >= _bn_peel_max:
		var first_idx := -1
		for i in range(_peels.size()):
			if int(_peels[i].get("owner", 0)) == caster:
				first_idx = i
				break
		if first_idx < 0:
			break
		var old_peel: Dictionary = _peels[first_idx]
		_peels.remove_at(first_idx)
		owner_count -= 1
		_v14_fx("peel_remove", {"p": _v14_arr(old_peel.get("p", Vector3.ZERO)), "id": caster})
	_peels.append({"p": pos, "owner": caster, "expire": _match_time + _bn_peel_lifetime})
	_v14_fx("peel", {"p": _v14_arr(pos), "id": caster, "t": _bn_peel_lifetime})


## Host: Banana Man stealth — rebroadcast to every client ("invis"; t = 0 ends).
func _host_act_banana_stealth(caster: int, data: Dictionary) -> void:
	var t: float = _bn_ult_invis
	if data.has("t"):
		t = clampf(float(data.get("t", 0.0)), 0.0, 10.0)
	_v14_fx("invis", {"id": caster, "t": t})


## Host: one stain stack on `victim` for `attacker_id` (weapon banana_throw).
## Switching targets clears the previous target's stacks; the max-th stack
## bursts for banana.stain_pvp bonus damage and resets the stacks.
func _v14_on_player_damaged(victim: int, attacker_id: int, weapon: String) -> void:
	if not _is_host or weapon != "banana_throw" or attacker_id == 0 or attacker_id == victim:
		return
	if not is_alive(victim):
		return
	var old_victim: int = int(_stain_victim.get(attacker_id, 0))
	var old_stacks: int = int(_stain_stacks.get(attacker_id, 0))
	if old_victim != victim:
		if old_victim != 0 and old_stacks > 0:
			_v14_fx("banana_stain", {"id": old_victim, "n": 0})
		old_stacks = 0
	var stacks: int = old_stacks + 1
	_stain_victim[attacker_id] = victim
	_stain_stacks[attacker_id] = stacks
	_stain_last[attacker_id] = _match_time
	_v14_fx("banana_stain", {"id": victim, "n": stacks})
	if stacks >= _bn_stain_max:
		# Burst: bonus damage once and reset the stacks.
		_stain_victim.erase(attacker_id)
		_stain_stacks.erase(attacker_id)
		_stain_last.erase(attacker_id)
		if _bn_stain_pvp > 0.0:
			_host_player_damage(victim, _bn_stain_pvp, attacker_id, "banana_stain_burst")
		_v14_fx("banana_stain", {"id": victim, "n": 0})


func _v14_clear_stain_attacker(attacker: int) -> void:
	var v: int = int(_stain_victim.get(attacker, 0))
	var n: int = int(_stain_stacks.get(attacker, 0))
	_stain_victim.erase(attacker)
	_stain_stacks.erase(attacker)
	_stain_last.erase(attacker)
	if n > 0 and v != 0:
		_v14_fx("banana_stain", {"id": v, "n": 0})


## Host: drop every stain stack where `victim` is the victim or the attacker
## (death, respawn, leaving the room).
func _v14_on_player_killed(victim: int) -> void:
	if not _is_host:
		return
	# v1.5: a player's Justsome clones vanish with their owner.
	_host_clear_clones(victim, "owner_down")
	for attacker in _stain_stacks.keys():
		if int(attacker) == victim or int(_stain_victim.get(attacker, 0)) == victim:
			_v14_clear_stain_attacker(int(attacker))


## Host: per-tick v1.4 processing — due Dustin Q missile strikes, stain decay,
## peel slips / peel expiry.
func _host_update_v14() -> void:
	# Dustin Q (v1.4.4): homing — landing points follow moving targets first,
	# then missiles that reached their impact time land now.
	_host_track_dustin_q()
	if not _dustin_pending.is_empty():
		var due: Array = []
		var keep: Array = []
		for e in _dustin_pending:
			if _match_time >= float(e.get("at", 0.0)):
				due.append(e)
			else:
				keep.append(e)
		_dustin_pending = keep
		for e in due:
			if _state != "active":
				break
			_host_q_land(e)
	# Banana stain stacks decay after banana.stain_decay seconds.
	if not _stain_stacks.is_empty():
		for attacker in _stain_stacks.keys():
			if int(_stain_stacks.get(attacker, 0)) <= 0:
				continue
			if _match_time - float(_stain_last.get(attacker, 0.0)) >= _bn_stain_decay:
				_v14_clear_stain_attacker(int(attacker))
	# Banana peels: slip the first non-owner alive player in range, or expire.
	if not _peels.is_empty():
		var alive_peels: Array = []
		for pe in _peels:
			if _state != "active":
				alive_peels.append(pe)
				continue
			var pe_d: Dictionary = pe
			if _match_time > float(pe_d.get("expire", 0.0)):
				continue
			var pos: Vector3 = pe_d.get("p", Vector3.ZERO)
			var owner_id: int = int(pe_d.get("owner", 0))
			var slipped := false
			for id in _all_ids():
				if id == owner_id or not is_alive(id):
					continue
				var pv: Variant = _peer_position(id)
				if not (pv is Vector3):
					continue
				var pp: Vector3 = pv
				var dx: float = pp.x - pos.x
				var dz: float = pp.z - pos.z
				if dx * dx + dz * dz > _bn_peel_radius * _bn_peel_radius or absf(pp.y - pos.y) > 2.0:
					continue
				_host_set_stun(id, maxf(float(_stun_left.get(id, 0.0)), _bn_peel_slip))
				if _bn_peel_damage_pvp > 0.0:
					_host_player_damage(id, _bn_peel_damage_pvp, owner_id, "banana_peel")
				_v14_fx("peel_slip", {"p": _v14_arr(pos), "id": id})
				_host_broadcast_tick()
				slipped = true
				break
			if not slipped:
				alive_peels.append(pe_d)
		_peels = alive_peels
	# v1.5 Justsome clones (paksum R): AI, attacks, expiry, position snapshots.
	_host_update_clones()


# ------------------------------------------------------- Justsome clones (v1.5)

## Host: Justsome R — summon the caster's distraction clones next to them.
## Per-caster cooldown reuses paksum.ult_cooldown (the R skill cooldown).
func _host_act_paksum_clones(caster: int, _data: Dictionary) -> void:
	if _state != "active" or not is_alive(caster):
		return
	if _pk_clone_summon_cd > 0.0 and _clone_summon_t.has(caster):
		if _match_time - float(_clone_summon_t[caster]) < _pk_clone_summon_cd - 0.5:
			return
	var pv: Variant = _peer_position(caster)
	if not (pv is Vector3):
		return
	var origin: Vector3 = pv
	_clone_summon_t[caster] = _match_time
	# A new cast replaces any clones the caster still has up.
	_host_clear_clones(caster, "recalled")
	var spawned: Array = []
	var count: int = maxi(1, _pk_clone_count)
	for i in range(count):
		_clone_seq += 1
		var side: float = float(i) - float(count - 1) * 0.5
		if count == 1:
			# v1.5.2: a lone clone pops out beside the caster (+1.2 m), not on top of him.
			side = 0.5
		var sp: Vector3 = origin + Vector3(side * 2.4, 0.0, 0.0)
		var cl: Vector2 = _clamp_to_walk(sp.x, sp.z)
		sp = Vector3(cl.x, _clone_ground_y(cl.x, cl.y, origin.y), cl.y)
		var c := {
			"id": _clone_seq, "owner": caster, "pos": sp, "yaw": 0.0,
			"hp": _pk_clone_hp, "expire": _match_time + _pk_clone_duration,
			"target": 0, "atk_cd": 0.0, "speed": 0.0,
		}
		_clones.append(c)
		spawned.append(c)
	_clone_last_t = _match_time
	_clone_state_t = -1.0
	_host_broadcast_clone_spawn(spawned)


## Host: "justsome_clone_spawn" fx for a list of clone dictionaries.
func _host_broadcast_clone_spawn(clones: Array) -> void:
	if clones.is_empty():
		return
	var rows: Array = []
	for c in clones:
		rows.append({
			"id": int(c.id), "o": int(c.owner), "p": _v14_arr(c.pos), "y": float(c.yaw),
			"hp": float(c.hp), "t": maxf(0.0, float(c.expire) - _match_time),
		})
	_v14_fx("justsome_clone_spawn", {"c": rows})


## Host: remove every clone owned by `owner_id` and tell clients to vanish them.
func _host_clear_clones(owner_id: int, why: String) -> void:
	if _clones.is_empty():
		return
	var keep: Array = []
	for c in _clones:
		if int(c.owner) == owner_id:
			_v14_fx("justsome_clone_die", {"id": int(c.id), "why": why, "p": _v14_arr(c.pos)})
			continue
		keep.append(c)
	_clones = keep
	if _clones.is_empty():
		_clone_state_t = -1.0


## Host: match end / reset — every live clone vanishes.
func _host_clear_all_clones(why: String) -> void:
	if _clones.is_empty():
		return
	for c in _clones:
		_v14_fx("justsome_clone_die", {"id": int(c.id), "why": why, "p": _v14_arr(c.pos)})
	_clones.clear()
	_clone_state_t = -1.0


## Host: remove one clone (HP reached 0, duration expired, ...).
func _host_remove_clone(cid: int, why: String) -> void:
	var keep: Array = []
	for c in _clones:
		if int(c.id) == cid:
			_v14_fx("justsome_clone_die", {"id": cid, "why": why, "p": _v14_arr(c.pos)})
			continue
		keep.append(c)
	_clones = keep
	if _clones.is_empty():
		_clone_state_t = -1.0


func _clone_alive(cid: int) -> bool:
	for c in _clones:
		if int(c.id) == cid:
			return true
	return false


## Host: damage a clone (enemy attack). HP 0 → vanish, no explosion, no kill credit.
func _host_clone_damage(attacker_id: int, cid: int, damage: float, weapon: String) -> void:
	if damage <= 0.0 or _clones.is_empty():
		return
	for c in _clones:
		if int(c.id) != cid:
			continue
		if int(c.owner) == attacker_id:
			return
		c["hp"] = maxf(0.0, float(c.hp) - damage)
		_v14_fx("justsome_clone_hit", {"id": cid, "hp": float(c.hp), "a": attacker_id, "w": weapon})
		var killed: bool = float(c.hp) <= 0.0
		# v1.5.2: clones are real targets — show the hit marker (cross) to the
		# attacker for a landed hit / kill, exactly like a player hit. The
		# victim id is the (negative) clone id so the HUD treats it as a generic
		# hit and never tries to look up a player for it.
		if attacker_id == _local_id:
			local_hit_confirmed.emit(-cid, damage, weapon, killed)
			if killed:
				Sfx.play_ui("sfx_kill_confirm", -2.0)
		elif attacker_id > 0:
			_broadcast({"k": "hc", "a": attacker_id, "v": -cid, "d": damage, "w": weapon, "kl": 1 if killed else 0})
		if killed:
			_host_remove_clone(cid, "hp")
		return


## Host: per-tick clone AI. Each clone rushes the closest alive enemy player,
## swings (justsome_clone damage) every clone_attack_cd inside clone_attack_range
## and otherwise trails its owner. Positions are broadcast at ~12.5 Hz.
func _host_update_clones() -> void:
	if _clones.is_empty():
		_clone_last_t = _match_time
		return
	var dt: float = clampf(_match_time - _clone_last_t, 0.0, 0.2) if _clone_last_t >= 0.0 else 0.0
	_clone_last_t = _match_time
	var expired: Array = []
	# Iterate a copy: a clone kill can clear the owner's clones mid-loop.
	for c in _clones.duplicate():
		var cid: int = int(c.id)
		if not _clone_alive(cid):
			continue
		if _match_time >= float(c.get("expire", 0.0)):
			expired.append(cid)
			continue
		var cpos: Vector3 = c.pos
		var owner_id: int = int(c.owner)
		# Closest alive enemy player (XZ distance); the owner is never a target.
		var tid: int = 0
		var best_d2: float = 1e20
		var tpos := Vector3.ZERO
		for id in _all_ids():
			if id == owner_id or not is_alive(id):
				continue
			var pv: Variant = _peer_position(id)
			if not (pv is Vector3):
				continue
			var pp: Vector3 = pv
			var dx: float = pp.x - cpos.x
			var dz: float = pp.z - cpos.z
			var d2: float = dx * dx + dz * dz
			if d2 < best_d2:
				best_d2 = d2
				tid = id
				tpos = pp
		c["target"] = tid
		var speed_now: float = 0.0
		if tid != 0:
			var flat := Vector3(tpos.x - cpos.x, 0.0, tpos.z - cpos.z)
			if flat.length() > 0.001:
				c["yaw"] = atan2(-flat.x, -flat.z)
			var dist: float = sqrt(best_d2)
			if dist > _pk_clone_range:
				var step: float = minf(_pk_clone_speed * dt, maxf(0.0, dist - _pk_clone_range * 0.85))
				if step > 0.0 and flat.length() > 0.001:
					var np: Vector3 = cpos + flat.normalized() * step
					var cl: Vector2 = _clamp_to_walk(np.x, np.z)
					var moved: Vector3 = _clone_move_xz(cpos, Vector3(cl.x, cpos.y, cl.y))
					c["pos"] = moved
					if moved.distance_to(cpos) > 0.001:
						speed_now = _pk_clone_speed
			elif _match_time >= float(c.get("atk_cd", 0.0)):
				c["atk_cd"] = _match_time + _pk_clone_cd
				_v14_fx("justsome_clone_attack", {"id": cid, "p": _v14_arr(cpos), "y": float(c.yaw), "t": tid})
				if dist <= _pk_clone_range + 0.4 and absf(tpos.y - cpos.y) <= PK_CLONE_VERTICAL_REACH:
					_host_player_damage(tid, _pk_clone_dmg, owner_id, "justsome_clone")
		else:
			# No enemy player: hover next to the owner.
			var ov: Variant = _peer_position(owner_id)
			if ov is Vector3:
				var op: Vector3 = ov
				var flat2 := Vector3(op.x - cpos.x, 0.0, op.z - cpos.z)
				var d2b: float = flat2.length()
				if d2b > 2.4:
					var dir2: Vector3 = flat2 / d2b
					var step2: float = minf(_pk_clone_speed * 0.6 * dt, d2b - 2.0)
					if step2 > 0.0:
						var np2: Vector3 = cpos + dir2 * step2
						var cl2: Vector2 = _clamp_to_walk(np2.x, np2.z)
						var moved2: Vector3 = _clone_move_xz(cpos, Vector3(cl2.x, cpos.y, cl2.y))
						c["pos"] = moved2
						if moved2.distance_to(cpos) > 0.001:
							c["yaw"] = atan2(-dir2.x, -dir2.z)
							speed_now = _pk_clone_speed * 0.6
		c["speed"] = speed_now
	for eid in expired:
		_host_remove_clone(int(eid), "expired")
	if _clones.is_empty():
		return
	if _match_time - _clone_state_t >= PK_CLONE_STATE_INTERVAL:
		_clone_state_t = _match_time
		var s: Array = []
		for c in _clones:
			var p: Vector3 = c.pos
			s.append([int(c.id), p.x, p.y, p.z, float(c.yaw), float(c.get("speed", 0.0))])
		_v14_fx("justsome_clone_state", {"s": s})


## Host: point-vs-capsule test for a clone (same capsule as players, clone radius).
func _clone_point_hits(c: Dictionary, center: Vector3, radius: float) -> bool:
	var p: Vector3 = c.pos
	var lo: float = p.y + 0.25
	var hi: float = p.y + 1.55
	var cy: float = clampf(center.y, lo, hi)
	var dx: float = center.x - p.x
	var dy: float = center.y - cy
	var dz: float = center.z - p.z
	var reach: float = radius + _pk_clone_radius
	return dx * dx + dy * dy + dz * dz <= reach * reach


## Host: closest approach between a swept segment and a clone capsule at `p`.
func _sweep_hit_info_at(p: Vector3, from: Vector3, to: Vector3, radius: float) -> Array:
	var c0: Vector3 = p + Vector3(0.0, 0.25, 0.0)
	var c1: Vector3 = p + Vector3(0.0, 1.55, 0.0)
	var seg: Array = _seg_seg_closest(from, to, c0, c1)
	var reach: float = radius + _pk_clone_radius
	if float(seg[0]) > reach * reach:
		return []
	var s: float = float(seg[1])
	var t: float = float(seg[2])
	if _world_blocks(from.lerp(to, s), c0.lerp(c1, t)):
		return []
	return [s, float(seg[0])]


## Host: ray-vs-clone-sphere distance (mirrors _ray_hit_t for a clone centre).
func _clone_ray_t(origin: Vector3, direction: Vector3, length: float, p: Vector3) -> float:
	var oc: Vector3 = origin - p
	var b: float = oc.dot(direction)
	var c: float = oc.dot(oc) - _pk_clone_radius * _pk_clone_radius
	var disc: float = b * b - c
	if disc < 0.0:
		return length + 1.0
	var t: float = -b - sqrt(disc)
	if t < 0.0:
		t = -b + sqrt(disc)
	if t < 0.0 or t > length:
		return length + 1.0
	return t


## v1.5: enemy sphere hits (hreq / local_attack_hit) also damage Justsome clones.
func _host_apply_hit_clones(attacker_id: int, center: Vector3, radius: float, damage: float, weapon: String, domains: Array, d_points: Array) -> void:
	if _clones.is_empty() or damage <= 0.0:
		return
	for c in _clones.duplicate():
		var cid: int = int(c.id)
		if int(c.owner) == attacker_id:
			continue
		if not _clone_alive(cid):
			continue
		if not _clone_point_hits(c, center, radius):
			continue
		if not domains.is_empty() and _domain_separates(domains, attacker_id, d_points, c.pos):
			continue
		if _hit_cd_ready(attacker_id, -cid, weapon):
			_host_clone_damage(attacker_id, cid, damage, weapon)


## v1.5: laser rays also damage Justsome clones.
func _host_apply_laser_clones(attacker_id: int, origin: Vector3, direction: Vector3, length: float, damage: float, weapon: String, action_id: int, eval_t: float, domains: Array, lpoints: Array) -> void:
	if _clones.is_empty() or damage <= 0.0:
		return
	for c in _clones.duplicate():
		var cid: int = int(c.id)
		if int(c.owner) == attacker_id:
			continue
		if not _clone_alive(cid):
			continue
		var cp: Vector3 = c.pos + Vector3(0.0, 0.9, 0.0)
		var t: float = _clone_ray_t(origin, direction, length, cp)
		if t > length:
			continue
		if _world_blocks(origin, origin + direction * t):
			continue
		if not domains.is_empty() and _domain_separates(domains, attacker_id, lpoints, c.pos):
			continue
		if not _action_hit_ready(attacker_id, action_id, -cid):
			continue
		_host_clone_damage(attacker_id, cid, damage, weapon)


# --------------------------------------------------------------- match end

func _host_check_end() -> void:
	if _state != "active":
		return
	if _mode == "br":
		var alive_count := 0
		for id in _all_ids():
			if is_alive(id):
				alive_count += 1
		# A player who leaves mid-round also ends the round (roster drops);
		# a match that started with a single player keeps going.
		if alive_count <= 1 and (_roster.size() >= 2 or _start_count >= 2):
			_host_finish()
	elif _mode == "brawl":
		var top: int = 0
		for id in _all_ids():
			top = maxi(top, int(_kills.get(id, 0)))
		if top >= _brawl_kill_limit or _match_time >= _brawl_time_limit:
			_host_finish()


func _host_finish() -> void:
	if _state == "ended":
		return
	_state = "ended"
	_state_left = 0.0
	_result = _build_result()
	# v1.5: a match ending makes every live Justsome clone vanish (no explosion).
	_host_clear_all_clones("ended")
	_broadcast({"k": "end", "res": _result})
	_apply_match_end(_result)
	# Tell the room server the match is over so the room reopens for the lobby:
	# leaving through RETURN TO TITLE then behaves like a normal lobby leave
	# (a guest leaving keeps the room; the room master leaving closes it).
	if _session_valid() and NetSession.has_method("notify_match_ended"):
		NetSession.notify_match_ended()


func _build_leaderboard() -> Array:
	var rows: Array = []
	for p in _roster:
		rows.append({
			"id": int(p.id),
			"name": str(p.name),
			"char": str(p.char),
			"kills": int(_kills.get(p.id, 0)),
			"deaths": int(_deaths.get(p.id, 0)),
			"hp": float(_hp.get(p.id, _max_hp)),
			"alive": is_alive(p.id),
		})
	if _mode == "brawl":
		rows.sort_custom(func(a, b):
			if a.kills != b.kills:
				return a.kills > b.kills
			return a.deaths < b.deaths)
	else:
		rows.sort_custom(func(a, b):
			if a.alive != b.alive:
				return bool(a.alive)
			if a.alive:
				return a.kills > b.kills
			return _death_order.find(a.id) > _death_order.find(b.id))
	var placed: Array = []
	var place := 1
	for r in rows:
		r["place"] = place
		place += 1
		placed.append(r)
	return placed


func _build_result() -> Dictionary:
	var rows: Array = _build_leaderboard()
	var winner: Dictionary = rows[0] if rows.size() > 0 else {}
	return {
		"mode": _mode,
		"duration": _match_time,
		"winner": winner,
		"rows": rows,
	}


func _apply_match_end(result: Dictionary) -> void:
	_result = result.duplicate(true)
	_state = "ended"
	_state_left = 0.0
	_lock_local(true)
	_set_spawn_pending(false)
	# v1.5: the end screen owns the scene now — drop any rendered Justsome clones.
	if _net_game != null and is_instance_valid(_net_game) and _net_game.has_method("clear_clones"):
		_net_game.call("clear_clones")
	var rows: Array = result.get("rows", [])
	leaderboard_changed.emit(rows.duplicate(true))
	match_state_changed.emit("ended")
	match_ended.emit(_result)
	var winner: Dictionary = result.get("winner", {})
	var wid: int = int(winner.get("id", 0))
	# End-screen music: winners get the victory track, everyone else silence.
	if wid != 0 and wid == _local_id:
		Music.play_victory()
	else:
		Music.stop_music()
	if wid != 0:
		_spectate_id = wid
		_spectate_angle = 0.0
		if wid != _local_id:
			_set_local_dead(true)


# ------------------------------------------------------------ local apply

func _on_local_killed() -> void:
	# Dead in both modes: hide the body and spectate the first alive player.
	# (BR: dead for the round; brawl: dead until the 3 s respawn.)
	_set_local_dead(true)
	_spectate_id = _pick_spectate_target()
	_spectate_angle = 0.0


## Spectator target: first alive player that is neither us nor `exclude`.
func _pick_spectate_target(exclude: int = 0) -> int:
	for id in _all_ids():
		if id == _local_id or id == exclude or not is_alive(id):
			continue
		return id
	return 0


func _apply_local_respawn(pos: Vector3) -> void:
	_local_dead = false
	# Note: does NOT clear the loading-barrier latch. The caller that applies
	# the host's spawn row calls _set_spawn_pending(false); a re-pin keeps it.
	if _player != null and _player.has_method("pvp_respawn"):
		_player.call("pvp_respawn", pos)
	if _player != null and _player.has_method("pvp_set_dead"):
		_player.call("pvp_set_dead", false)
	_lock_local(false if _state == "active" else true)
	local_protection_changed.emit(_protect_time)
	_spectate_id = 0
	local_dead_changed.emit(false)


func _set_local_dead(dead: bool) -> void:
	if _local_dead == dead:
		return
	_local_dead = dead
	if _player != null and _player.has_method("pvp_set_dead"):
		_player.call("pvp_set_dead", dead)
	local_dead_changed.emit(dead)


func _lock_local(locked: bool) -> void:
	if _player != null and _player.has_method("pvp_set_controls_locked"):
		_player.call("pvp_set_controls_locked", locked)


## Loading barrier: keep the local body hidden until the host's spawn row has
## been applied (client only; the host places itself inside _host_begin_match).
## The pending flag is latched here and re-pushed whenever the player is
## available, so the default spawn can never be shown before the first `s` row.
func _set_spawn_pending(pending: bool) -> void:
	_spawn_pending = pending
	_push_spawn_pending()


func _push_spawn_pending() -> void:
	if _player != null and is_instance_valid(_player) and _player.has_method("pvp_set_spawn_pending"):
		_player.call("pvp_set_spawn_pending", _spawn_pending)


## Loading barrier: ask the host for an immediate state packet (with the spawn
## rows) instead of waiting up to one 10 Hz tick for it.
func _request_state_sync() -> void:
	if _session_valid() and not _is_host:
		NetSession.send_game({"k": "sync"})


## Horizontal distance between a player and their spawn row (the drop from the
## spawn height onto the road is ignored, only a real x/z displacement counts).
func _spawn_offset_xz(pos: Vector3, target: Vector3) -> float:
	return Vector2(pos.x - target.x, pos.z - target.z).length()


## Remote avatars of dead players are hidden until they respawn (only the
## local body is hidden through player_controller.pvp_set_dead).
func _update_remote_visibilities() -> void:
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng == null or not ng.has_method("get_avatar"):
		return
	for id in _all_ids():
		if id == _local_id:
			continue
		var av: Node3D = ng.call("get_avatar", id)
		if av != null and is_instance_valid(av):
			av.visible = is_alive(id)


func _update_local_effects() -> void:
	if _player == null:
		return
	if _state == "active" and not _local_dead and bool(_alive.get(_local_id, true)) == false and _last_local_alive:
		_on_local_killed()
	_last_local_alive = bool(_alive.get(_local_id, true))
	if _state == "active" and _local_dead == false:
		var stun: float = float(_stun_left.get(_local_id, 0.0))
		if stun > 0.02 and _player.has_method("apply_stun"):
			_player.call("apply_stun", stun)
	var _unused := 0.0

var _last_local_alive := true


# ---------------------------------------------------------- client message

func _on_game_message(from_id: int, data: Dictionary) -> void:
	var kind := str(data.get("k", ""))
	if _is_host:
		# Loading barrier: a client whose scene just loaded asks for the state
		# (and spawn rows) at once, so it doesn't wait for the next tick.
		if kind == "sync":
			# Ended room: a rejoined guest / late client needs the end result,
			# not a running tick (the tick carries no result and would only
			# re-apply the "ended" state).
			if _state == "ended" and not _result.is_empty():
				_broadcast({"k": "end", "res": _result})
			else:
				_host_broadcast_tick()
				# v1.4: re-send tank HP so a (re)loading client has the HUD state.
				for tid in _tank_active.keys():
					if is_alive(int(tid)):
						_v14_fx("tank_hp", {"id": int(tid), "hp": float(_tank_hp.get(tid, 0.0))})
				# v1.5: a (re)loading client also needs the live Justsome clones.
				if not _clones.is_empty():
					_host_broadcast_clone_spawn(_clones)
			return
		# Loading barrier: clients report when their scene is ready. Accepted
		# during the countdown (before "active").
		if kind == "rdy":
			_ready_peers[from_id] = true
			return
		# Only accept combat requests while the round is actually running.
		if _state != "active":
			return
		match kind:
			"hreq":
				# Legacy sphere hit request (local_attack_hit / WorldDamage.hit):
				# queued and evaluated on the next host tick, same rules as before.
				if not is_alive(from_id):
					return
				var c: Array = data.get("c", [])
				if c.size() != 3:
					return
				var center := Vector3(float(c[0]), float(c[1]), float(c[2]))
				var wname := str(data.get("w", ""))
				if not _request_origin_ok(from_id, center, _hit_request_max_dist(wname)):
					return
				var radius: float = clampf(float(data.get("r", 1.0)), 0.1, 8.0)
				var dmg: float = clampf(float(data.get("d", 0.0)), 0.0, 500.0)
				_queue_hit({"kind": "hit", "from": from_id, "c": center, "r": radius, "d": _v14_damage_for(wname, dmg), "w": wname})
			"hsw":
				# Swept hit report (local_sweep_hit): segment f -> t, radius r,
				# action id a (dedupe: attacker, action, target), lag-comp echo
				# gt/ga for the rewind. Evaluated at host sim time in _host_flush_hits().
				if not is_alive(from_id):
					return
				var f: Array = data.get("f", [])
				var t: Array = data.get("t", [])
				if f.size() != 3 or t.size() != 3:
					return
				var from_pt := Vector3(float(f[0]), float(f[1]), float(f[2]))
				var to_pt := Vector3(float(t[0]), float(t[1]), float(t[2]))
				if from_pt.distance_to(to_pt) > MAX_SWEEP_LEN:
					return
				var sradius: float = clampf(float(data.get("r", 1.0)), 0.1, 8.0)
				var sdmg: float = clampf(float(data.get("d", 0.0)), 0.0, 500.0)
				var sw := str(data.get("w", ""))
				var sdmg2: float = _v14_damage_for(sw, sdmg)
				if sdmg2 <= 0.0:
					return
				_queue_hit({"kind": "sweep", "from": from_id, "a": int(data.get("a", 0)), "f": from_pt, "t": to_pt, "r": sradius, "d": sdmg2, "w": sw, "rew": _rewind_for(data)})
			"lreq":
				if not is_alive(from_id):
					return
				var o: Array = data.get("o", [])
				var d: Array = data.get("d", [])
				if o.size() != 3 or d.size() != 3:
					return
				var origin := Vector3(float(o[0]), float(o[1]), float(o[2]))
				if not _request_origin_ok(from_id, origin):
					return
				var dir := Vector3(float(d[0]), float(d[1]), float(d[2])).normalized()
				var length: float = clampf(float(data.get("l", 60.0)), 1.0, 120.0)
				var ldam: float = clampf(float(data.get("dam", 0.0)), 0.0, 500.0)
				var lw := str(data.get("w", "kaho_laser"))
				var ldmg: float = _v14_damage_for(lw, ldam)
				if ldmg <= 0.0:
					return
				_queue_hit({"kind": "laser", "from": from_id, "a": int(data.get("a", 0)), "o": origin, "dir": dir, "l": length, "d": ldmg, "w": lw, "rew": _rewind_for(data)})
			"shreq":
				if not is_alive(from_id):
					return
				_shield_left[from_id] = clampf(float(data.get("n", 0.0)), 0.0, SHIELD_MAX_CROSSES)
				_shield_expire[from_id] = _match_time + clampf(float(data.get("dur", 5.0)), 0.0, SHIELD_MAX_DURATION)
				_broadcast({"k": "sh", "i": from_id, "n": _shield_left[from_id]})
			"sreq":
				if is_alive(from_id):
					var cc: Array = data.get("c", [])
					if cc.size() == 3:
						var sc := Vector3(float(cc[0]), float(cc[1]), float(cc[2]))
						var srad: float = clampf(float(data.get("r", 1.0)), 0.1, 8.0)
						var ssec: float = clampf(float(data.get("s", 1.0)), 0.0, STUN_REQUEST_MAX)
						var suid: int = int(data.get("u", 0))
						if bool(data.get("once", false)):
							# Yoga throw-up glob splash (v1.3): one-shot stun.
							_host_apply_splash_stun(from_id, sc, srad, ssec, suid)
						else:
							_host_apply_puddle(from_id, sc, srad, ssec, suid)
			"act":
				# v1.4 abilities (Dustin Q / tank, Banana Man peel / stealth):
				# validated and applied by the host.
				if is_alive(from_id):
					_host_handle_act(from_id, data)
		return
	# Clients: only the host is authoritative for match state and events.
	if from_id != _host_id:
		return
	# Match id: ignore packets from a previous match; a newer match starts
	# with a countdown state packet.
	var mid := int(data.get("mid", 0))
	if mid != 0:
		var new_match: bool = kind == "gm" and str(data.get("st", "")) == "countdown" and mid > _match_id
		if _match_id == 0 or new_match:
			if mid != _match_id:
				_match_id = mid
				if _state != "idle":
					_reset_client_match_state()
		elif mid != _match_id:
			return
	match kind:
		"gm":
			_client_apply_state(data)
		"kf":
			var ki: int = int(data.get("kl", 0))
			kill_feed_event.emit(_player_info(ki) if ki != 0 else {}, _player_info(int(data.get("v", 0))), str(data.get("w", "")))
		"hc":
			if int(data.get("a", 0)) == _local_id:
				var killed_hit: bool = int(data.get("kl", 0)) == 1
				local_hit_confirmed.emit(int(data.get("v", 0)), float(data.get("d", 0.0)), str(data.get("w", "")), killed_hit)
				if killed_hit:
					Sfx.play_ui("sfx_kill_confirm", -2.0)
		"zn":
			Sfx.play_ui("sfx_zone_warning", -3.0)
		"sp":
			var pid: int = int(data.get("i", 0))
			var p: Array = data.get("p", [])
			if p.size() == 3:
				var pos := Vector3(float(p[0]), float(p[1]), float(p[2]))
				if pid == _local_id:
					_set_spawn_pending(false)
					_apply_local_respawn(pos)
		"sh":
			var sid: int = int(data.get("i", 0))
			var n: float = float(data.get("n", 0.0))
			var old_n: float = float(_shield_left.get(sid, 0.0))
			if n <= 0.0:
				_shield_left.erase(sid)
			else:
				_shield_left[sid] = n
			if sid == _local_id and n < old_n:
				on_local_shield_blocked()
		"pk":
			var idx: int = int(data.get("i", -1))
			if idx >= 0 and idx < _pack_active.size():
				_pack_active[idx] = int(data.get("a", 1)) == 1
				_pack_respawn[idx] = float(data.get("n", 0.0))
				if idx < _pack_nodes.size():
					# Only active matches show packs; _spin_packs re-asserts this
					# every frame (countdown keeps them hidden).
					(_pack_nodes[idx] as Node3D).visible = bool(_pack_active[idx]) and _state == "active"
				pickup_changed.emit(_pack_active.duplicate())
		"end":
			_apply_match_end(data.get("res", {}))


func _client_apply_state(data: Dictionary) -> void:
	var old_state := _state
	_state = str(data.get("st", _state))
	_state_left = float(data.get("l", 0.0))
	var new_mode := str(data.get("md", _mode))
	if new_mode == "brawl" or new_mode == "br":
		_mode = new_mode
	_match_time = float(data.get("t", _match_time))
	# Remember the newest host match time + its arrival (sweep reports echo
	# these so the host can estimate the RTT for lag compensation).
	_last_gm_t = float(data.get("t", _last_gm_t))
	_last_gm_ms = Time.get_ticks_msec()
	var z: Array = data.get("z", [])
	if z.size() >= 5:
		var zc := Vector3(float(z[0]), float(z[1]), float(z[2]))
		var zr: float = float(z[3])
		var zleft: float = float(z[4])
		var key := "%d:%d:%d" % [int(round(zc.x * 10.0)), int(round(zc.z * 10.0)), int(round(zr * 10.0))]
		if key != _last_zone_signal_key:
			_last_zone_signal_key = key
			_zone_center = zc
			_zone_radius = zr
			zone_changed.emit(zc, zr, zleft)
		_zone_center = zc
		_zone_radius = zr
		_zone_left_sync = zleft
	# players
	var rows: Array = data.get("p", [])
	for row in rows:
		if row.size() < 8:
			continue
		var id: int = int(row[0])
		# Roster first: a tick built before the host processed a leave can land
		# after the room update; never re-create stats for someone who is gone.
		if not _roster_has(id):
			continue
		var hp: float = float(row[1])
		var alive: bool = int(row[2]) == 1
		var kills: int = int(row[3])
		var deaths: int = int(row[4])
		var stun: float = float(row[5])
		var prot: float = float(row[6])
		var resp: float = float(row[7])
		if hp != float(_hp.get(id, -1.0)):
			var old_hp: float = float(_hp.get(id, _max_hp))
			_hp[id] = hp
			hp_changed.emit(id, hp, _max_hp)
			if id == _local_id and hp < old_hp:
				local_damaged.emit(old_hp - hp, hp, _max_hp)
			elif id == _local_id and hp > old_hp and old_hp > 0.0:
				# Healed by a health pack (a 0 -> full jump is a respawn).
				Sfx.play_ui("sfx_pickup_heal", -2.0)
		var was_alive: bool = bool(_alive.get(id, true))
		_alive[id] = alive
		_kills[id] = kills
		_deaths[id] = deaths
		if stun != float(_stun_left.get(id, 0.0)):
			_stun_left[id] = stun
			stun_changed.emit(id, stun)
		_prot_left[id] = prot
		if resp != float(_respawn_left.get(id, 0.0)):
			_respawn_left[id] = resp
			respawn_changed.emit(id, resp)
		if id == _local_id:
			if prot != float(_last_local_prot):
				_last_local_prot = prot
				local_protection_changed.emit(prot)
			if was_alive and not alive:
				if _mode == "brawl":
					_lock_local(true)
				_on_local_killed()
			elif not was_alive and alive and _local_dead:
				_lock_local(true if _state != "active" else false)
	# packs
	var pk: Array = data.get("pk", [])
	for i in range(mini(pk.size(), _pack_active.size())):
		var act: bool = int(pk[i]) == 1
		if act != bool(_pack_active[i]):
			_pack_active[i] = act
			if i < _pack_nodes.size():
				(_pack_nodes[i] as Node3D).visible = act and _state == "active"
			pickup_changed.emit(_pack_active.duplicate())
	# state transitions
	if _state != old_state:
		if _state == "countdown":
			_lock_local(true)
			_spawn_done = false
			_client_spawn_target = Vector3.ZERO
			_local_dead = false
			_spectate_id = 0
		elif _state == "active":
			_apply_countdown_end()
		match_state_changed.emit(_state)
		if _state == "countdown" or _state == "active":
			Music.play_combat()
		_last_local_alive = bool(_alive.get(_local_id, true))
	if _state == "countdown":
		_countdown_push(_state_left)
		# Tell the host our scene is loaded (loading barrier) once per match.
		if _client_rdy_sent != _match_id:
			_client_rdy_sent = _match_id
			_broadcast({"k": "rdy"})
		# The host sends one spawn row per player; remember ours so a late
		# NetSession placement (legacy roster offset) cannot pull us back while
		# the countdown is running. _process keeps the body pinned to this spot
		# until the round goes active.
		var spawn_rows: Array = data.get("s", [])
		for e in spawn_rows:
			if e.size() >= 4 and int(e[0]) == _local_id:
				_client_spawn_target = Vector3(float(e[1]), float(e[2]), float(e[3]))
				break
		if not _spawn_done and _client_spawn_target != Vector3.ZERO:
			# First host spawn row applied: loading barrier done (only here).
			_set_spawn_pending(false)
			_apply_local_respawn(_client_spawn_target)
			_spawn_done = true
		elif _spawn_done and _player != null and _client_spawn_target != Vector3.ZERO:
			if _spawn_offset_xz(_player.global_position, _client_spawn_target) > 0.2:
				_apply_local_respawn(_client_spawn_target)
	if _state == "active" and _local_dead and bool(_alive.get(_local_id, true)):
		_lock_local(false)
	_update_remote_visibilities()


var _last_local_prot := -1.0


## Client: clear per-match local state when a new match (new match id) starts.
func _reset_client_match_state() -> void:
	_local_dead = false
	# The loading-barrier latch is cleared only when the first spawn row of the
	# match is applied (see _client_apply_state); resetting here would expose
	# the default spawn for a frame.
	_result = {}
	_spectate_id = 0
	_spawn_done = false
	_client_spawn_target = Vector3.ZERO
	_last_local_alive = true
	_last_local_prot = -1.0
	_zone_left_sync = 0.0
	_puddles.clear()
	_death_order.clear()
	_hit_cd.clear()
	_sweep_pending.clear()
	_sweep_sent_ms.clear()
	_stun_seen.clear()


func _apply_countdown_end() -> void:
	_lock_local(false)
	if _local_kaho():
		_grant_kaho_robot()


# -------------------------------------------------------------- visuals

func _process(delta: float) -> void:
	if not _active:
		return
	if not _is_host:
		# Loading barrier: keep the latch applied even if the player node was
		# not resolved yet at _ready (or was re-created).
		if _spawn_pending:
			_push_spawn_pending()
		if _state == "idle":
			# Loading barrier: our scene is up but the host's first state has
			# not landed yet — retry the sync request (lost packets, host still
			# loading its own scene).
			_sync_retry += delta
			if _sync_retry >= 0.2:
				_sync_retry = 0.0
				_request_state_sync()
		elif _state == "countdown" and _spawn_done and _player != null and _client_spawn_target != Vector3.ZERO:
			# NetSession re-applies the legacy roster-offset default spawn on
			# its first frame after the scene change; pull the body back to the
			# host's spawn row in the same frame (NetSession._process runs
			# before ours) so the default spawn is never rendered.
			if _spawn_offset_xz(_player.global_position, _client_spawn_target) > 0.2:
				_apply_local_respawn(_client_spawn_target)
	if _state == "active" or _state == "countdown":
		if _mode == "br" or _state == "countdown":
			_update_zone_visual()
		# Health packs spin + show their active state in BOTH modes (brawl
		# active used to skip this call, so the pack nodes never became
		# visible for anyone - and the countdown pass had left them hidden).
		_spin_packs(delta)
	if _state == "ended" or _local_dead:
		_update_spectate(delta)


func _update_spectate(delta: float) -> void:
	if not _local_dead and _state != "ended":
		return
	if _player == null:
		return
	# Re-pick when we have no target, the target left the match, or (during
	# the round) the player we were following just died — keep following
	# somebody alive instead of freezing on a corpse.
	if _spectate_id == 0 or not _roster_has(_spectate_id) or (_state == "active" and not is_alive(_spectate_id)):
		var next_id := _pick_spectate_target(_spectate_id)
		if next_id != 0:
			_spectate_id = next_id
			_spectate_angle = 0.0
		elif _state == "active" or _spectate_id == 0:
			return
	if _spectate_id == 0:
		return
	# The orbit camera is used while dead, for spectators, and after the match
	# ends for *everyone* including the local winner (their own character).
	var pos = _peer_position(_spectate_id)
	if pos == null:
		return
	var tp: Vector3 = pos
	_spectate_angle += delta * 0.45
	var eye: Vector3 = tp + Vector3(sin(_spectate_angle) * 5.5, 3.0, cos(_spectate_angle) * 5.5)
	if _player.has_method("pvp_camera_follow"):
		_player.call("pvp_camera_follow", eye, tp + Vector3(0.0, 1.1, 0.0))


func _setup_zone_mesh() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 1.0
	mesh.height = 1.0
	mesh.radial_segments = 48
	mesh.rings = 1
	mesh.cap_top = false
	mesh.cap_bottom = false
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.64, 0.30, 0.95, 0.22)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	_zone_mesh = MeshInstance3D.new()
	_zone_mesh.name = "ZoneRing"
	_zone_mesh.mesh = mesh
	_zone_mesh.material_override = mat
	_zone_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_zone_mesh.visible = false
	add_child(_zone_mesh)


func _update_zone_visual() -> void:
	if _zone_mesh == null:
		return
	if not _active or _mode != "br" or _state == "idle":
		_zone_mesh.visible = false
		return
	_zone_mesh.visible = _state == "active"
	_zone_mesh.global_position = Vector3(_zone_center.x, ZONE_HEIGHT * 0.5, _zone_center.z)
	if _zone_mesh_radius != _zone_radius or _zone_mesh_center != _zone_center:
		_zone_mesh_radius = _zone_radius
		_zone_mesh_center = _zone_center
		_zone_mesh.scale = Vector3(_zone_radius, ZONE_HEIGHT, _zone_radius)


func _setup_pack_nodes() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.30, 0.85, 0.35)
	for i in range(PACK_POINTS.size()):
		var holder := Node3D.new()
		holder.name = "Pack%d" % i
		holder.position = _validate_pack_point(PACK_POINTS[i])
		var a := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.55, 0.18, 0.18)
		a.mesh = box
		a.material_override = mat
		a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var b := MeshInstance3D.new()
		var box2 := BoxMesh.new()
		box2.size = Vector3(0.18, 0.55, 0.18)
		b.mesh = box2
		b.material_override = mat
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(a)
		holder.add_child(b)
		holder.visible = false
		add_child(holder)
		_pack_nodes.append(holder)
		_pack_active.append(false)
		_pack_respawn.append(0.0)


func _spin_packs(delta: float) -> void:
	for i in range(_pack_nodes.size()):
		var n: Node3D = _pack_nodes[i]
		n.rotate_y(delta * 1.6)
		n.visible = bool(_pack_active[i]) and _state == "active"


# ------------------------------------------------------------ city bounds
# Lightweight safety net around the city footprint (WALK_MIN..WALK_MAX): every
# spawn/pack/zone value is clamped into the walkable rect at use time, so a
# stale or bad table value can never drop a player outside the map or push the
# BR ring past the city edge. Host-side data stays authoritative and
# deterministic (same inputs -> same clamped result).

## Clamp a ground position (x, z) into the walkable rectangle.
func _clamp_to_walk(x: float, z: float) -> Vector2:
	return Vector2(clampf(x, WALK_MIN.x, WALK_MAX.x), clampf(z, WALK_MIN.y, WALK_MAX.y))


## World physics space for Justsome-clone grounding/wall checks (null when the
## game mode is not inside a live 3D viewport, e.g. RefCounted unit probes).
func _clone_space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var vp: Viewport = get_viewport()
	if vp == null:
		return null
	var w: World3D = vp.find_world_3d()
	if w == null:
		return null
	return w.direct_space_state


## v1.5.2: every clone capsule body (group "clone_body", world layer 1) must be
## ignored by the clone grounding / wall rays. Without this the ray hit a
## clone's own (or a sibling's) capsule top and the clone was lifted ~1.7 m per
## step — the "clones fly around" bug.
func _clone_body_excludes() -> Array[RID]:
	var ex: Array[RID] = []
	if not is_inside_tree():
		return ex
	for n in get_tree().get_nodes_in_group("clone_body"):
		if n is CollisionObject3D:
			ex.append((n as CollisionObject3D).get_rid())
	return ex


## Ground height below (x, z) on the World layer (1). Falls back to `fallback`
## when there is no 3D world or no floor below.
func _clone_ground_y(x: float, z: float, fallback: float) -> float:
	var space: PhysicsDirectSpaceState3D = _clone_space()
	if space == null:
		return fallback
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, fallback + 2.5, z), Vector3(x, fallback - 8.0, z), 1, _clone_body_excludes())
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return fallback
	return float((hit["position"] as Vector3).y)


## True when the straight chest-height path from `from` to `to` is blocked by
## the world (clones walk on the floor and cannot pass through walls).
func _clone_path_blocked(from: Vector3, to: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = _clone_space()
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(from.x, from.y + 0.9, from.z), Vector3(to.x, to.y + 0.9, to.z), 1, _clone_body_excludes())
	return not space.intersect_ray(q).is_empty()


## Moves a host clone from `from` to `to` (XZ) respecting the world colliders
## (full step, then X-only and Z-only wall slide) and returns the grounded pos.
func _clone_move_xz(from: Vector3, to: Vector3) -> Vector3:
	if not _clone_path_blocked(from, to):
		return Vector3(to.x, _clone_ground_y(to.x, to.z, from.y), to.z)
	if absf(to.x - from.x) > 0.0001:
		var x_only := Vector3(to.x, from.y, from.z)
		if not _clone_path_blocked(from, x_only):
			return Vector3(x_only.x, _clone_ground_y(x_only.x, x_only.z, from.y), x_only.z)
	if absf(to.z - from.z) > 0.0001:
		var z_only := Vector3(from.x, from.y, to.z)
		if not _clone_path_blocked(from, z_only):
			return Vector3(z_only.x, _clone_ground_y(z_only.x, z_only.z, from.y), z_only.z)
	return Vector3(from.x, _clone_ground_y(from.x, from.z, from.y), from.z)


## Largest ring radius whose whole circle stays inside the walkable rect when
## centred at (x, z). Zero if the centre is on the rect boundary.
func _zone_max_radius(x: float, z: float) -> float:
	var c: Vector2 = _clamp_to_walk(x, z)
	return maxf(0.0, minf(minf(c.x - WALK_MIN.x, WALK_MAX.x - c.x), minf(c.y - WALK_MIN.y, WALK_MAX.y - c.y)))


## Validate a ring: centre clamped into the walkable rect, radius non-negative
## and small enough that the circle never leaves the city.
func _validate_zone(center: Vector3, radius: float) -> Dictionary:
	var c: Vector2 = _clamp_to_walk(center.x, center.z)
	return {
		"center": Vector3(c.x, 0.0, c.y),
		"radius": clampf(radius, 0.0, _zone_max_radius(c.x, c.y)),
	}


## Assign the zone through validation (single write point for the host ring).
func _set_zone(center: Vector3, radius: float) -> void:
	var z: Dictionary = _validate_zone(center, radius)
	_zone_center = z["center"]
	_zone_radius = z["radius"]


## Validate a spawn point: ground position inside the walkable rect and a safe
## height above the road surface (spawns are authored at y = 1.2).
func _validate_spawn_point(p: Vector3) -> Vector3:
	var c: Vector2 = _clamp_to_walk(p.x, p.z)
	return Vector3(c.x, clampf(p.y, 1.2, 6.0), c.y)


## Validate a health-pack spot: ground position inside the walkable rect and a
## sane pickup height (packs are authored at y = 0.62, just above the road).
func _validate_pack_point(p: Vector3) -> Vector3:
	var c: Vector2 = _clamp_to_walk(p.x, p.z)
	return Vector3(c.x, clampf(p.y, 0.3, 3.0), c.y)


## Startup sanity check: warn (without failing) when a const table holds a point
## outside the walkable rect or the zone constants exceed the city bounds; the
## runtime clamps above already protect the match.
func _audit_city_tables() -> void:
	for i in range(SPAWN_POINTS.size()):
		if _validate_spawn_point(SPAWN_POINTS[i]) != SPAWN_POINTS[i]:
			push_warning("[GameMode] SPAWN_POINTS[%d] %s is outside the walkable bounds; clamped at use time." % [i, str(SPAWN_POINTS[i])])
	for i in range(PACK_POINTS.size()):
		if _validate_pack_point(PACK_POINTS[i]) != PACK_POINTS[i]:
			push_warning("[GameMode] PACK_POINTS[%d] %s is outside the walkable bounds; clamped at use time." % [i, str(PACK_POINTS[i])])
	var z0: Dictionary = _validate_zone(ZONE_START_CENTER, _zone_start_radius)
	if z0["center"] != ZONE_START_CENTER or not is_equal_approx(float(z0["radius"]), _zone_start_radius):
		push_warning("[GameMode] Zone start constants exceed the city bounds; clamped at use time.")


# --------------------------------------------------------------- helpers

func _peer_position(pid: int) -> Variant:
	if pid == _local_id:
		if _player != null and is_instance_valid(_player):
			return _player.global_position
		return null
	if _net_game != null and is_instance_valid(_net_game):
		if _net_game.has_method("pvp_peer_position"):
			var av = _net_game.call("pvp_peer_position", pid)
			if av != null:
				return av
	return null


## Host-side sanity check for client combat requests: the reported hit centre /
## laser origin must be near the sender's host-authoritative position (the copy
## NetGame keeps, which already applies the teleport guard). XZ distance: the
## ~1 m vertical offset of melee centres does not matter, 4 m covers reach.
## `max_dist` widens the reach for ranged sphere attacks (see
## _hit_request_max_dist): their centre is the landing spot, not the sender.
func _request_origin_ok(from_id: int, point: Vector3, max_dist: float = HIT_REQUEST_MAX_DIST) -> bool:
	var pos: Variant = _peer_position(from_id)
	if pos == null:
		return false
	var p: Vector3 = pos
	return Vector2(point.x - p.x, point.z - p.z).length() <= max_dist


## Max XZ distance allowed between the sender and the reported centre of a
## sphere hit request for `weapon`. Ranged weapons (tank cannon, sky missile)
## land far from the shooter; every other weapon keeps the melee reach.
func _hit_request_max_dist(weapon: String) -> float:
	return maxf(HIT_REQUEST_MAX_DIST, float(HIT_REQUEST_RANGED_MAX.get(weapon, 0.0)))


func _player_info(pid: int) -> Dictionary:
	if pid == 0:
		return {}
	return {
		"id": pid,
		"name": str(_names.get(pid, "?")),
		"char": str(_chars.get(pid, "")),
	}


## Kept for tests / future UI. Called after state changes to allow a hook.
func UpdateHudState() -> void:
	pass


func _force_reset_for_test() -> void:
	_active = false
	_state = "idle"
	_local_dead = false
	_zone_mesh.visible = false if _zone_mesh != null else false

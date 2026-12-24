extends CharacterBody3D
##
## Third-person prototype controller ??build order step 1 of docs/NovaHa-GDD.md §8.
##
## Move, look, jump, run. No abilities, no damage, no networking yet. The job of
## this script is to make "a body you can drive around a greybox" feel right, so
## that everything after it has something to be built against.
##
## Controls
##   WASD / arrows  move (camera-relative)
##   Shift          sprint
##   Space          jump (fly up during John's ultimate)
##   Ctrl           fly down during John's ultimate
##   Mouse          look
##   1..7           switch character: Cyt / John Ma / Kaho / Paksum / Fulk / Yoga / Boatship
##   Esc            free the cursor, click to re-capture
##
## Conventions this script assumes (see README):
##   1 unit = 1 metre, +Y up, characters face -Z.

# --- tuning -----------------------------------------------------------------

@export_group("Character")
## Character selected when the scene starts ("cyt", "john", "kaho", "paksum").
@export var start_character: String = "cyt"

@export_group("Movement")
## Walking / jogging speed, metres per second.
@export var walk_speed: float = 3.2
## Speed while Shift is held.
@export var sprint_speed: float = 6.0
## How hard the body accelerates toward the wish direction on the ground.
@export var ground_acceleration: float = 40.0
## How hard it slows down when there is no input (higher = less slide).
@export var ground_deceleration: float = 50.0
## Less authority in the air, so jumps commit.
@export var air_acceleration: float = 12.0
## Initial upward speed of a jump. With default gravity ~9.8 this is a ~1.3 m hop.
@export var jump_velocity: float = 5.0
## How fast the model swings around to face its movement direction.
@export var turn_speed: float = 12.0
## How tall a ledge the body can climb while walking into it (roads sit a
## 0.12 m lip above the ground: asphalt recessed under the kerbs, building base
## slabs 0.17 m). Only small steps — walls and cover are far taller.
@export var step_height: float = 0.3

@export_group("Camera")
@export var mouse_sensitivity: float = 0.0022
@export var pitch_min_degrees: float = -65.0
@export var pitch_max_degrees: float = 32.0
## Distance the spring arm pulls the camera back from the pivot.
@export var camera_distance: float = 2.6
## Height of the camera pivot, roughly eye level on the model.
@export var camera_height: float = 1.35
## Eye height used when the first-person view is toggled on (V). The chibi
## characters have a huge head and short arms, so the eye sits near the face
## (not at the top of the head) so raised hands stay in view.
@export var first_person_eye_height: float = 1.15
## Pitch limits while in first-person view, in degrees.
@export var first_person_pitch_min_degrees: float = -80.0
@export var first_person_pitch_max_degrees: float = 80.0

@export_group("Presentation")
## The Tripo export is a 0.98 m chibi. Scaled up so he reads at the ~1.8 m
## capsule size the rest of the project is built around. One number to taste.
@export var model_scale: float = 1.75
## Tripo/Mixamo exports face +Z; Godot characters face -Z. Flips the model so
## its face points where the body moves.
@export var model_faces_positive_z: bool = true
## Horizontal speed at which the run cycle plays at 1x. Used only to keep the
## feet roughly in sync; a real character will want walk/idle clips too.
@export var anim_reference_speed: float = 4.0
## Cross-fade length when swapping clips (run <-> generated idle).
@export var clip_blend_seconds: float = 0.18
## Build a stand-in idle from the rig's rest pose. Turn this off the moment a
## real idle animation is imported, and drop the generated one.
@export var use_generated_idle: bool = true

@export_group("Special")
## How far behind Cyt the police car starts, in metres.
@export var car_spawn_distance: float = 10.0
## Delay after the cast before the car appears, so the call gesture reads first.
@export var car_spawn_delay: float = 0.25
## Cyt's domain expansion radius, in metres.
@export var domain_radius: float = 8.0
## How long Cyt's domain traps every playable character, in seconds.
@export var domain_duration: float = 8.0
## Cyt walks/sprints this many times faster while his own ult domain is active.
@export var cyt_ult_speed_mult: float = 1.3
## Cyt's ult: when the special (Q) is cast while the dome is up, a second
## police car is called too. It starts on the dome boundary at this fraction
## of the dome radius (1.0 = the boundary, the maximum) and drives straight
## through the dome centre at a random heading.
@export var cyt_ult_twin_car_start_scale: float = 1.0
## Cyt's ult: minimum angle (degrees) between the aimed police car and the
## random second car, so the two can never drive in the same direction.
@export var cyt_ult_twin_car_min_angle_deg: float = 35.0

@export_group("Combat")
## Radius of the wheel slam's shockwave, metres from the slam point.
@export var slam_radius: float = 1.8
## Damage passed to destructible shards (shards are destroyed outright for now).
@export var slam_damage: float = 60.0
## Seconds into the swing when the slam lands.
@export var slam_hit_time: float = 0.65
## John's flight speed (up/down) while his ultimate lasts.
@export var ult_fly_speed: float = 3.2
## John's cross shield (special) lifetime, radius and damage per cut.
@export var john_shield_duration: float = 5.0
@export var john_shield_radius: float = 1.15
## Paksum's dash: speed and duration.
@export var paksum_dash_speed: float = 18.0
@export var paksum_dash_time: float = 0.28
## Paksum's ultimate "ZONE" (10 s): while it lasts his special becomes the
## enhanced snake strafe - a longer S-shaped dash. Forward speed, lateral weave
## amplitude, weave period, strafe duration, hit radius and damage along path.
@export var paksum_ult_speed: float = 11.0
@export var paksum_ult_side: float = 2.4
@export var paksum_ult_period: float = 0.8
@export var paksum_strafe_time: float = 0.8
@export var paksum_ult_hit_radius: float = 1.3
@export var paksum_ult_damage: float = 160.0
## Fulk's Hulk ultimate: jump velocity multiplier and the super-dash speed
## toward the cursor (only when the cursor ray hits something solid).
@export var fulk_ult_jump_mult: float = 3.2
@export var fulk_dash_speed: float = 36.0
@export var fulk_dash_min_time: float = 0.04
@export var fulk_dash_max_time: float = 1.2
## Minimum seconds between two Fulk Hulk-ult slams (the big dash slam). Only
## used when `fulk.use_energy` is off; in energy mode each slam costs
## `fulk_ult_slam_energy` from the energy bar instead.
@export var fulk_ult_slam_cooldown: float = 1.0
@export var fulk_ult_slam_energy: float = 15.0
## Short beat between the Hulk dash landing and the slam impact (v1.5.2: a
## little delay so the slam reads; damage / shockwave fire after this).
@export var fulk_slam_delay: float = 0.2
## Fulk's charge ram (Q, v1.5): rooted wind-up then a fast straight ram. The
## air-wave lane is 2 x `fulk_ram_radius` wide and
## `fulk_ram_speed * fulk_ram_dash_time` long; incoming player damage is
## reduced by `fulk_ram_damage_reduction` while the ram lasts (wind-up + dash).
@export var fulk_ram_windup: float = 0.55
@export var fulk_ram_dash_time: float = 0.42
@export var fulk_ram_speed: float = 30.0
@export var fulk_ram_radius: float = 3.2
@export var fulk_ram_damage: float = 180.0
@export var fulk_ram_damage_reduction: float = 0.7
## Cooldown (seconds) shown on the Q slot after a charge ram. Fulk keeps real
## cooldowns alongside his energy pool (he does NOT work like John Ma).
@export var fulk_q_cooldown: float = 5.0

@export_group("Skills")
## Cooldowns (seconds) shown on the bottom-right skill HUD. The "duration"
## skills (domain, shield, ZONE, John's aura, Fulk's Hulk) start their cooldown
## after the duration ends.
@export var cyt_special_cooldown: float = 2.0
@export var cyt_ult_cooldown: float = 20.0
@export var john_shield_cooldown: float = 10.0
@export var john_ult_cooldown: float = 20.0
## John Ma energy (v1.3): when `john.use_energy` is on in balance.json his Q / R
## are paid from an energy pool instead of their cooldowns. He starts at
## `john_energy_start`, regenerates `john_energy_regen` per second up to
## `john_energy_max`, Q costs `john_energy_q` and R costs `john_energy_r`.
@export var john_energy_max: float = 100.0
@export var john_energy_start: float = 100.0
@export var john_energy_regen: float = 0.0
@export var john_energy_q: float = 0.0
@export var john_energy_r: float = 0.0
## Fulk energy (v1.5): when `fulk.use_energy` is on in balance.json his Q
## (ground slam) and R (Hulk mode) are paid from an energy pool instead of
## their cooldowns. Same rate as John: starts at `fulk_energy_start`,
## regenerates `fulk_energy_regen` per second up to `fulk_energy_max`, Q costs
## `fulk_energy_q` and R costs `fulk_energy_r` (75 = three quarters of the bar,
## so he can no longer enter and leave Hulk mode back to back).
@export var fulk_energy_max: float = 100.0
@export var fulk_energy_start: float = 100.0
@export var fulk_energy_regen: float = 0.0
@export var fulk_energy_q: float = 0.0
@export var fulk_energy_r: float = 0.0
@export var paksum_dash_cooldown: float = 2.5
@export var paksum_ult_cooldown: float = 20.0
@export var fulk_ult_cooldown: float = 10.0
## Kaho: how many spider-bots he can have out, the spawn cooldown and the
## damage of one robot laser shot.
@export var kaho_robot_cooldown: float = 10.0
@export var kaho_robot_max: int = 3
@export var kaho_laser_damage: float = 45.0
## Minimum gap between two laser volleys so holding the attack button cannot
## flood the scene with beams.
@export var kaho_attack_cooldown: float = 0.25
## Yoga: special drink duration (seconds), its cooldown (starts after the
## duration), ultimate duration/cooldown.
@export var yoga_drink_duration: float = 5.0
@export var yoga_drink_cooldown: float = 5.0
@export var yoga_ult_duration: float = 10.0
@export var yoga_ult_cooldown: float = 20.0
## Yoga's ultimate vomit: puddle radius (the splash fans out two puddles per
## throw-up attack), stun seconds, destructible damage and the minimum time
## between two throw-up attacks while the ultimate is active.
@export var yoga_vomit_radius: float = 2.4
@export var yoga_vomit_stun: float = 3.0
@export var yoga_vomit_damage: float = 200.0
@export var yoga_vomit_attack_cooldown: float = 0.4
## PvP damage multiplier for Yoga's thrown beer can while he is drunk (Q / R):
## the normal PvP damage x1.5 (e.g. 5 -> 7.5). PvE world damage is unchanged.
@export var yoga_beer_drunk_mult: float = 1.5
## Yoga's ultimate throw-up (v1.3): each attack lobs two liquid globs in a
## small fan (a near and a far one) toward the cursor instead of dropping
## lingering puddles. The far glob lands where the cursor points (clamped to
## `far_distance`, the max vomit range); the near one lands `near_distance /
## far_distance` of the way there. The globs fly a ballistic arc for
## `yoga_vomit_glob_flight_time` s under `yoga_vomit_glob_gravity` and splash:
## the splash breaks destructibles in `glob_splash_radius * mult * 0.85` and
## stuns other players for `yoga_vomit_stun` s. The splash liquid visual stays
## `glob_splash_time` s; the glob itself lives at most `glob_lifetime` s.
@export var yoga_vomit_glob_near_distance: float = 1.8
@export var yoga_vomit_glob_far_distance: float = 4.2
@export var yoga_vomit_glob_flight_time: float = 0.65
@export var yoga_vomit_glob_gravity: float = 16.0
@export var yoga_vomit_glob_fan_deg: float = 30.0
@export var yoga_vomit_glob_radius: float = 0.22
@export var yoga_vomit_glob_splash_radius: float = 2.0
@export var yoga_vomit_glob_splash_time: float = 0.75
@export var yoga_vomit_glob_lifetime: float = 3.0
## Boatship: Q spills cola (puddles last `boatship_cola_duration` s, cooldown
## starts after that window), R is the giant-comb ultimate (duration then
## cooldown). The ultimate's attack is a spinning slash with these numbers.
@export var boatship_cola_duration: float = 3.0
@export var boatship_cola_cooldown: float = 5.0
@export var boatship_cola_blind: float = 2.5
@export var boatship_ult_duration: float = 10.0
@export var boatship_ult_cooldown: float = 15.0
@export var boatship_spin_radius: float = 2.6
@export var boatship_spin_damage: float = 70.0
@export var boatship_spin_cooldown: float = 0.55
@export var boatship_comb_damage: float = 40.0
## Dustin v1.4: Q calls a volley of targeted missiles (host picks the targets),
## R turns him into a tank (hp / speed / charge-shot numbers, 40 s cooldown
## starts when he leaves the tank, eject stun when the host destroys it).
@export var dustin_q_cooldown: float = 7.0
@export var dustin_q_range: float = 20.0
@export var dustin_q_count: int = 3
@export var dustin_q_radius: float = 1.7
@export var dustin_q_pve: float = 70.0
## Seconds a Q missile spends flying its Bezier arc before it lands.
@export var dustin_q_delay: float = 0.8
@export var dustin_q_stagger: float = 0.04
@export var dustin_tank_hp: float = 150.0
@export var dustin_tank_speed: float = 1.3
@export var dustin_tank_cooldown: float = 40.0
@export var dustin_tank_radius_min: float = 2.5
@export var dustin_tank_radius_max: float = 4.5
@export var dustin_tank_pve_min: float = 200.0
@export var dustin_tank_pve_max: float = 300.0
@export var dustin_tank_pvp_min: float = 22.0
@export var dustin_tank_pvp_max: float = 35.0
@export var dustin_tank_charge_time: float = 1.5
@export var dustin_tank_shot_cooldown: float = 1.2
@export var dustin_tank_eject_stun: float = 1.0
@export var dustin_tank_scale: float = 2.8
## Banana Man v1.4: Q throws a banana peel (host tracks peels, slips and the
## lifetime), R is the 10 s sassy-stealth ultimate: x1.3 attack speed and a
## slim blue screen filter. Inside the window R can be recast — each recast
## gives `banana_ult_invis` (1.5 s) of invisibility, followed by
## `banana_ult_recast_cd` (1 s) before the next recast.
@export var banana_peel_cooldown: float = 5.0
@export var banana_peel_lifetime: float = 8.0
@export var banana_peel_range: float = 10.0
@export var banana_peel_throw_time: float = 0.45
@export var banana_ult_duration: float = 10.0
@export var banana_ult_cooldown: float = 25.0
@export var banana_ult_invis: float = 1.5
@export var banana_ult_recast_cd: float = 1.0

# --- internals --------------------------------------------------------------

@onready var _visual: Node3D = $Visual
@onready var _model: Node3D = $Visual/Model
@onready var _pivot: Node3D = $CameraPivot
@onready var _spring: SpringArm3D = $CameraPivot/SpringArm3D
@onready var _camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D

var _anim: AnimationPlayer
var _run_clip: String = ""
var _has_idle: bool = false
var _acting: bool = false
## False for action clips that should keep playing while the body is still
## free to move (Cyt's ult gesture, normal attacks).
var _action_rooted: bool = true
var _action_clip: String = ""
# Camera shake (h/v offset, world-wide so every player's camera shakes).
var _shake_left: float = 0.0
var _shake_total: float = 0.0
var _shake_strength: float = 0.0
var _shake_clock: float = 0.0
var _yaw: float = 0.0
var _pitch: float = deg_to_rad(-12.0)
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)

## Height of the head centre above the feet in unscaled character space (the
## same anchor remote_player.gd uses to seat Dustin's head in the tank cupola).
const HEAD_CENTER_LOCAL_Y := 1.58
## Extra lift so Dustin's whole head shows above the tank hatch (v1.4 tune).
const DUSTIN_TANK_HEAD_LIFT := 0.26
## Tank body collider while riding (local to the rotated tank body): the normal
## capsule is swapped for a hull-sized box so the tank physically blocks.
const TANK_COLLIDER_SIZE := Vector3(1.15, 0.80, 1.72)
const TANK_COLLIDER_CENTER := Vector3(0.0, 0.42, 0.0)
## Crush aura: destructibles within this radius of the hull centre shatter
## while the tank is actually driving.
const TANK_CRUSH_RADIUS := 1.45
const TANK_CRUSH_INTERVAL := 0.10
const TANK_CRUSH_MIN_SPEED := 0.25

const IDLE_CLIP := "generated/Idle"
const ATTACK_CLIP := "generated/AttackWheel"
const ATTACK_STAND_CLIP := "generated/AttackWheelStand"
const SPECIAL_CLIP := "generated/SpecialCall"
const ULT_CLIP := "generated/UltDomain"

const CHARACTER_ORDER: Array = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const CHARACTER_MODELS: Dictionary = {
	"cyt": "res://assets/models/characters/Cyt/Animation/Cyt_Run.glb",
	"john": "res://assets/models/characters/JohnMa/JohnMa.glb",
	"kaho": "res://assets/models/characters/Kaho/Kaho.glb",
	"paksum": "res://assets/models/characters/Paksum/Pakzi.glb",
	"fulk": "res://assets/models/characters/Fulk/Fulk.glb",
	"yoga": "res://assets/models/characters/Yoga/Untitled #17.glb",
	"boatship": "res://assets/models/characters/Boatship/boatship.glb",
	"dustin": "res://assets/models/characters/Dustice/dustin.glb",
	"banana": "res://assets/models/characters/Banana Man/Banana Man.glb",
}

# Preloaded rather than referenced by class_name: global class registration
# depends on the editor's scan cache, which a fresh clone will not have yet.
const IdlePoseBuilder := preload("res://scripts/characters/idle_pose.gd")
const AttackWheelBuilder := preload("res://scripts/characters/attack_wheel.gd")
const GesturePoseBuilder := preload("res://scripts/characters/gesture_pose.gd")
const PoliceCarScene := preload("res://scenes/vehicles/police_car.tscn")
const JohnRig := preload("res://scripts/characters/john_ma.gd")
const PaksumRig := preload("res://scripts/characters/paksum_rig.gd")
const FulkRig := preload("res://scripts/characters/fulk_rig.gd")
const CrossShieldScript := preload("res://scripts/characters/cross_shield.gd")
const DomainExpansionScript := preload("res://scripts/characters/domain_expansion.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")
const ThrowCrossScene := preload("res://scenes/characters/throw_cross.tscn")
const CharacterHudScript := preload("res://scripts/ui/character_hud.gd")
const KahoRig := preload("res://scripts/characters/kaho_rig.gd")
const SpiderBotScene := preload("res://scenes/characters/spiderbot.tscn")
const KahoLaserScene := preload("res://scenes/characters/kaho_laser.tscn")
const YogaRig := preload("res://scripts/characters/yoga_rig.gd")
const BeerCanScene := preload("res://scenes/characters/beer_can.tscn")
const YogaVomitGlobScript := preload("res://scripts/characters/yoga_vomit_glob.gd")
const DrunkOverlayScript := preload("res://scripts/ui/drunk_overlay.gd")
const BoatshipRig := preload("res://scripts/characters/boatship_rig.gd")
const DustinRig := preload("res://scripts/characters/dustin_rig.gd")
const DustinMissileScript := preload("res://scripts/characters/dustin_missile.gd")
const DustinTankScript := preload("res://scripts/characters/dustin_tank.gd")
const BananaRig := preload("res://scripts/characters/banana_rig.gd")
const BananaProjectileScript := preload("res://scripts/characters/banana_projectile.gd")
const BananaPeelScript := preload("res://scripts/characters/banana_peel.gd")
const BananaStainScript := preload("res://scripts/characters/banana_stain.gd")
const BananaStealthOverlayScript := preload("res://scripts/ui/banana_stealth_overlay.gd")
const CombProjectileScene := preload("res://scenes/characters/comb_projectile.tscn")
const ColaSpillScript := preload("res://scripts/characters/cola_spill.gd")
const ColaOverlayScript := preload("res://scripts/ui/cola_overlay.gd")
const BalanceScript := preload("res://autoload/balance.gd")
const SkillHudScript := preload("res://scripts/ui/skill_hud.gd")
const PvpHudScript := preload("res://scripts/ui/pvp_hud.gd")
# Shared user settings (mouse sensitivity + remappable keys in user://settings.cfg).
const SettingsStore := preload("res://scripts/ui/settings_store.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

var _char_id: String = "cyt"
var _john: Node3D = null
var _paksum: Node3D = null
var _fulk: Node3D = null
var _kaho: Node3D = null
var _yoga: Node3D = null
var _drunk_overlay: CanvasLayer = null
var _drunk_left: float = 0.0
var _drunk_wander_timer: float = 0.0
var _drunk_angle: float = 0.0
var _yoga_ult_left: float = 0.0
var _yoga_vomit_cd: float = 0.0
## John Ma's energy mode (balance john.use_energy) and current energy.
var _john_use_energy: bool = false
var _john_energy: float = 0.0
## Fulk's energy mode (balance fulk.use_energy) and current energy (v1.5).
var _fulk_use_energy: bool = false
var _fulk_energy: float = 0.0
## Per-character walk / sprint speed multipliers from balance.json (v1.3:
## John Ma / Kaho / Yoga are tuned to 0.85; everyone else defaults to 1.0).
var _char_walk_mult: Dictionary = {}
var _char_sprint_mult: Dictionary = {}
var _boatship: Node3D = null
var _dustin: Node3D = null
## Dustin's tank (a split Tank.glb visual, see dustin_tank.gd) while R is on.
var _dustin_tank: Node3D = null
var _tank_on: bool = false
var _tank_hp: float = 0.0
## Full HP of the current tank (host-scaled by player count; see on_tank_hp).
var _tank_max_hp: float = 0.0
var _tank_charge: float = 0.0
var _tank_charge_held: bool = false
var _tank_shot_cd: float = 0.0
var _tank_body_yaw: float = 0.0
var _tank_col: Node3D = null
var _tank_crush_cd: float = 0.0
var _banana: Node3D = null
var _banana_next_side: String = "Right"
var _banana_ult_left: float = 0.0
var _banana_stealth_left: float = 0.0
## Recast gate for Banana Man's R inside the 10 s ult: starts at 1 s after the
## 1.5 s invisibility window ends (recast = stealth again).
var _banana_recast_left: float = 0.0
var _banana_ghost_on: bool = false
var _banana_ghost_mats: Array = []
var _banana_overlay: CanvasLayer = null
var _stain_node: Node3D = null
var _cola_overlay: CanvasLayer = null
var _boat_ult_left: float = 0.0
var _boat_spin_cd: float = 0.0
var _blind_left: float = 0.0
var _stun_left: float = 0.0
# PvP match state (driven by scripts/net/game_mode.gd).
var _pvp_locked: bool = false
## Full-screen UI block (pause menu / settings / controls). While true the
## local player ignores movement, look, attacks and skills — the world keeps
## running so online matches stay fair.
var _ui_blocked: bool = false
var _pvp_dead: bool = false
# Held hidden between scene load and the host's spawn row (no default-spawn flash).
var _pvp_spawn_pending: bool = false
var _pvp_follow: bool = false
var _pvp_follow_eye: Vector3 = Vector3.ZERO
var _pvp_follow_target: Vector3 = Vector3.ZERO
var _hud: CanvasLayer = null
var _char_select_locked: bool = false
var _skill_hud: CanvasLayer = null
var _pvp_hud: CanvasLayer = null
var _skill_cd: Dictionary = {}
var _skill_total: Dictionary = {}
var _skill_dur: Dictionary = {}
var _skill_dur_total: Dictionary = {}
var _kaho_robots: Array = []
var _kaho_trail: Array[Vector3] = []
var _kaho_attack_cd: float = 0.0
const KAHO_TRAIL_STEP := 0.08
const KAHO_TRAIL_MAX := 240
var _shield: Node3D = null
var _root_seq: int = 0

# Paksum's dash and ultimate are driven here, not by input.
var _dash_dir: Vector3 = Vector3.FORWARD
var _dash_side: Vector3 = Vector3.RIGHT
var _dash_left: float = 0.0
var _dash_strafe: bool = false
var _paksum_ult: bool = false
var _fulk_dash: bool = false
var _fulk_dash_target: Vector3 = Vector3.ZERO
## Seconds left until the pending Hulk slam lands (0 = none pending).
var _fulk_slam_wait: float = 0.0
## Seconds left before Fulk may trigger another Hulk-ult slam.
var _fulk_ult_slam_cd: float = 0.0
## Fulk charge ram (Q, v1.5): 0 = idle, 1 = rooted wind-up, 2 = dashing.
var _fulk_ram_phase: int = 0
var _fulk_ram_left: float = 0.0
var _fulk_ram_dir: Vector3 = Vector3.FORWARD
var _fulk_ram_action_id: int = 0
var _fulk_ram_world_t: float = 0.0
var _ult_time: float = 0.0
## Cyt's own active ult dome (null until the ult spawns it; invalid once freed).
var _domain: Node3D = null
## Red ground disc for Cyt's wheel-slam wind-up (pure visual, see attack_area_indicator.gd).
var _slam_area_indicator = null
# First-person toggle (V): hides the model, pins the camera at the pivot.
var _first_person: bool = false
var _crosshair: Label = null
## Shadow-only proxies that keep the head in the shadow pass while the
## first-person cutout hides it from the camera (live under Visual, not Model).
var _fp_shadow_proxies: Array[MeshInstance3D] = []


var _steps := preload("res://scripts/characters/footsteps.gd").new()


## Dev balance: authored export defaults overridden by config/balance.json.
## Keys missing from the JSON are skipped so the game runs without it.
const BALANCE_MAP := {
	"walk_speed": "general.walk_speed",
	"sprint_speed": "general.sprint_speed",
	"ground_acceleration": "general.ground_acceleration",
	"ground_deceleration": "general.ground_deceleration",
	"air_acceleration": "general.air_acceleration",
	"jump_velocity": "general.jump_velocity",
	"turn_speed": "general.turn_speed",
	"step_height": "general.step_height",
	"mouse_sensitivity": "camera.mouse_sensitivity",
	"camera_distance": "camera.camera_distance",
	"camera_height": "camera.camera_height",
	"first_person_eye_height": "camera.first_person_eye_height",
	"car_spawn_distance": "cyt.car_spawn_distance",
	"car_spawn_delay": "cyt.car_spawn_delay",
	"domain_radius": "cyt.domain_radius",
	"domain_duration": "cyt.domain_duration",
	"cyt_ult_speed_mult": "cyt.ult_speed_mult",
	"cyt_ult_twin_car_start_scale": "cyt.ult_twin_car_start_scale",
	"cyt_ult_twin_car_min_angle_deg": "cyt.ult_twin_car_min_angle_deg",
	"slam_radius": "cyt.slam_radius",
	"slam_damage": "cyt.slam_damage",
	"slam_hit_time": "cyt.slam_hit_time",
	"ult_fly_speed": "john.ult_fly_speed",
	"john_shield_duration": "john.shield_duration",
	"john_shield_radius": "john.shield_radius",
	"paksum_dash_speed": "paksum.dash_speed",
	"paksum_dash_time": "paksum.dash_time",
	"paksum_ult_speed": "paksum.ult_speed",
	"paksum_ult_side": "paksum.ult_side",
	"paksum_ult_period": "paksum.ult_period",
	"paksum_strafe_time": "paksum.strafe_time",
	"paksum_ult_hit_radius": "paksum.ult_hit_radius",
	"paksum_ult_damage": "paksum.ult_damage",
	"fulk_ult_jump_mult": "fulk.ult_jump_mult",
	"fulk_dash_speed": "fulk.dash_speed",
	"fulk_dash_min_time": "fulk.dash_min_time",
	"fulk_dash_max_time": "fulk.dash_max_time",
	"fulk_ult_slam_cooldown": "fulk.ult_slam_cooldown",
	"fulk_ult_slam_energy": "fulk.ult_slam_energy",
	"fulk_slam_delay": "fulk.slam_delay",
	"fulk_ram_windup": "fulk.ram_windup",
	"fulk_ram_dash_time": "fulk.ram_dash_time",
	"fulk_ram_speed": "fulk.ram_speed",
	"fulk_ram_radius": "fulk.ram_radius",
	"fulk_ram_damage": "fulk.ram_damage",
	"fulk_ram_damage_reduction": "fulk.ram_damage_reduction",
	"fulk_q_cooldown": "fulk.q_cooldown",
	"cyt_special_cooldown": "cyt.special_cooldown",
	"cyt_ult_cooldown": "cyt.ult_cooldown",
	"john_shield_cooldown": "john.shield_cooldown",
	"john_ult_cooldown": "john.ult_cooldown",
	"john_energy_max": "john.energy_max",
	"john_energy_start": "john.energy_start",
	"john_energy_regen": "john.energy_regen",
	"john_energy_q": "john.energy_q",
	"john_energy_r": "john.energy_r",
	"fulk_energy_max": "fulk.energy_max",
	"fulk_energy_start": "fulk.energy_start",
	"fulk_energy_regen": "fulk.energy_regen",
	"fulk_energy_q": "fulk.energy_q",
	"fulk_energy_r": "fulk.energy_r",
	"paksum_dash_cooldown": "paksum.dash_cooldown",
	"paksum_ult_cooldown": "paksum.ult_cooldown",
	"fulk_ult_cooldown": "fulk.ult_cooldown",
	"kaho_robot_cooldown": "kaho.robot_cooldown",
	"kaho_laser_damage": "kaho.laser_damage",
	"kaho_attack_cooldown": "kaho.attack_cooldown",
	"yoga_drink_duration": "yoga.drink_duration",
	"yoga_drink_cooldown": "yoga.drink_cooldown",
	"yoga_ult_duration": "yoga.ult_duration",
	"yoga_ult_cooldown": "yoga.ult_cooldown",
	"yoga_vomit_radius": "yoga.vomit_radius",
	"yoga_vomit_stun": "yoga.vomit_stun",
	"yoga_vomit_damage": "yoga.vomit_damage",
	"yoga_vomit_attack_cooldown": "yoga.vomit_attack_cooldown",
	"yoga_beer_drunk_mult": "yoga.beer_drunk_mult",
	"yoga_vomit_glob_near_distance": "yoga.vomit_glob_near_distance",
	"yoga_vomit_glob_far_distance": "yoga.vomit_glob_far_distance",
	"yoga_vomit_glob_flight_time": "yoga.vomit_glob_flight_time",
	"yoga_vomit_glob_gravity": "yoga.vomit_glob_gravity",
	"yoga_vomit_glob_fan_deg": "yoga.vomit_glob_fan_deg",
	"yoga_vomit_glob_radius": "yoga.vomit_glob_radius",
	"yoga_vomit_glob_splash_radius": "yoga.vomit_glob_splash_radius",
	"yoga_vomit_glob_splash_time": "yoga.vomit_glob_splash_time",
	"yoga_vomit_glob_lifetime": "yoga.vomit_glob_lifetime",
	"boatship_cola_duration": "boatship.cola_duration",
	"boatship_cola_cooldown": "boatship.cola_cooldown",
	"boatship_cola_blind": "boatship.cola_blind",
	"boatship_ult_duration": "boatship.ult_duration",
	"boatship_ult_cooldown": "boatship.ult_cooldown",
	"boatship_spin_radius": "boatship.spin_radius",
	"boatship_spin_damage": "boatship.spin_damage",
	"boatship_spin_cooldown": "boatship.spin_cooldown",
	"boatship_comb_damage": "boatship.comb_damage",
	"dustin_q_cooldown": "dustin.q_cooldown",
	"dustin_q_range": "dustin.q_range",
	"dustin_q_radius": "dustin.q_radius",
	"dustin_q_pve": "dustin.q_pve",
	"dustin_q_delay": "dustin.q_delay",
	"dustin_q_stagger": "dustin.q_stagger",
	"dustin_tank_hp": "dustin.tank_hp",
	"dustin_tank_speed": "dustin.tank_speed",
	"dustin_tank_cooldown": "dustin.tank_cooldown",
	"dustin_tank_radius_min": "dustin.tank_radius_min",
	"dustin_tank_radius_max": "dustin.tank_radius_max",
	"dustin_tank_pve_min": "dustin.tank_pve_min",
	"dustin_tank_pve_max": "dustin.tank_pve_max",
	"dustin_tank_pvp_min": "dustin.tank_pvp_min",
	"dustin_tank_pvp_max": "dustin.tank_pvp_max",
	"dustin_tank_charge_time": "dustin.tank_charge_time",
	"dustin_tank_shot_cooldown": "dustin.tank_shot_cooldown",
	"dustin_tank_eject_stun": "dustin.tank_eject_stun",
	"dustin_tank_scale": "dustin.tank_scale",
	"banana_peel_cooldown": "banana.peel_cooldown",
	"banana_peel_lifetime": "banana.peel_lifetime",
	"banana_peel_range": "banana.peel_range",
	"banana_peel_throw_time": "banana.peel_throw_time",
	"banana_ult_duration": "banana.ult_duration",
	"banana_ult_cooldown": "banana.ult_cooldown",
	"banana_ult_invis": "banana.ult_invis",
	"banana_ult_recast_cd": "banana.ult_recast_cd",
}

var _cola_radius_scale: float = 1.0
## Values balance last wrote into our exports: a live dev-panel edit keeps
## following them while the property still holds that value, so a value set by
## a script/probe before add_child is never stomped on.
var _balance_written: Dictionary = {}


func _apply_balance() -> void:
	for prop in BALANCE_MAP:
		var key: String = BALANCE_MAP[prop]
		if not BalanceScript.has_value(key):
			continue
		var want: float = BalanceScript.num(key, float(get(prop)))
		if _balance_written.has(prop):
			if is_equal_approx(float(get(prop)), float(_balance_written[prop])):
				set(prop, want)
			else:
				_balance_written.erase(prop)
		else:
			BalanceScript.apply_if_default(self, prop, key)
		if is_equal_approx(float(get(prop)), want):
			_balance_written[prop] = want
	if BalanceScript.has_value("kaho.robot_max"):
		if kaho_robot_max == 3:
			kaho_robot_max = BalanceScript.integer("kaho.robot_max", kaho_robot_max)
	if BalanceScript.has_value("dustin.q_count"):
		if dustin_q_count == 3:
			dustin_q_count = clampi(BalanceScript.integer("dustin.q_count", dustin_q_count), 1, 6)
	_cola_radius_scale = BalanceScript.num("boatship.cola_radius_scale", 1.0)
	_john_use_energy = BalanceScript.flag("john.use_energy", false)
	_fulk_use_energy = BalanceScript.flag("fulk.use_energy", false)
	_char_walk_mult.clear()
	_char_sprint_mult.clear()
	for cid in CHARACTER_ORDER:
		_char_walk_mult[cid] = BalanceScript.num("%s.walk_speed_mult" % cid, 1.0)
		_char_sprint_mult[cid] = BalanceScript.num("%s.sprint_speed_mult" % cid, 1.0)


## Dev balance panel edit (live): re-read config/balance.json values.
func _on_balance_changed(_key: String) -> void:
	_apply_balance()


func _ready() -> void:
	_apply_balance()
	var balance: Node = get_node_or_null("/root/Balance")
	if balance != null and balance.has_signal("changed") and not balance.is_connected("changed", _on_balance_changed):
		balance.connect("changed", _on_balance_changed)
	add_to_group("playable")
	# Loads user://settings.cfg (key bindings, mouse sensitivity) and installs
	# the in-game cursor overlay. Must run before the HUDs are built so every
	# runtime InputMap action (descend, first_person, pause, scoreboard, ...)
	# exists by the time the HUDs / pause menu poll it.
	SettingsStore.ensure_loaded()
	GameCursorScript.ensure(get_tree())
	_ensure_descend_action()

	_pivot.position.y = camera_height
	_spring.spring_length = camera_distance
	# The invisible map-boundary walls (Level/MapBounds, v1.3) still stop the
	# body, but the third-person camera arm must ignore them: the default
	# spawn at z=30 sits 0.7 m in front of the south wall (z=30.7), so without
	# this the spring arm collapses into the player's head at spawn.
	var main_root := get_parent()
	var bounds: CollisionObject3D = null
	if main_root != null:
		bounds = main_root.get_node_or_null("Level/MapBounds") as CollisionObject3D
	if bounds != null and _spring != null:
		_spring.add_excluded_object(bounds.get_rid())

	_hud = CharacterHudScript.new()
	add_child(_hud)
	_skill_hud = SkillHudScript.new()
	add_child(_skill_hud)
	_pvp_hud = PvpHudScript.new()
	add_child(_pvp_hud)
	_drunk_overlay = DrunkOverlayScript.new()
	add_child(_drunk_overlay)
	_cola_overlay = ColaOverlayScript.new()
	add_child(_cola_overlay)
	_banana_overlay = BananaStealthOverlayScript.new()
	add_child(_banana_overlay)
	_build_crosshair()

	_char_id = start_character if CHARACTER_MODELS.has(start_character) else "cyt"
	_load_character(_char_id)
	_hud.set_current(_char_id)
	_refresh_character_select()
	_skill_hud.set_current(_char_id)
	# The Banana Man recast ring sits just above the R slot: hand the overlay
	# the skill HUD so it can anchor itself to the real R slot rect.
	if _banana_overlay != null and _banana_overlay.has_method("attach_hud"):
		_banana_overlay.call("attach_hud", _skill_hud)
	_update_skill_hud()

	_apply_camera_rotation()
	GameCursorScript.capture(get_tree())


func _ensure_descend_action() -> void:
	if InputMap.has_action("descend"):
		return
	InputMap.add_action("descend")
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_CTRL
	InputMap.action_add_event("descend", ev)


func _process(delta: float) -> void:
	_refresh_character_select()
	_update_camera_shake(delta)
	if _pvp_follow:
		var dir: Vector3 = _pvp_follow_target - _pvp_follow_eye
		if dir.length() < 0.05:
			dir = Vector3(0.0, -0.05, 0.0)
		_camera.look_at_from_position(_pvp_follow_eye, _pvp_follow_eye + dir, Vector3.UP)


## Camera shake requested by world events (e.g. Fulk's ground slam). Every
## player is in the "playable" group, so group calls reach all cameras.
func add_camera_shake(strength: float, seconds: float = 0.45) -> void:
	if strength <= 0.0:
		return
	_shake_strength = maxf(_shake_strength, strength)
	_shake_left = maxf(_shake_left, seconds)
	_shake_total = maxf(_shake_total, seconds)


func _update_camera_shake(delta: float) -> void:
	if _camera == null:
		return
	if _shake_left <= 0.0:
		if _camera.h_offset != 0.0 or _camera.v_offset != 0.0:
			_camera.h_offset = 0.0
			_camera.v_offset = 0.0
		_shake_strength = 0.0
		_shake_total = 0.0
		return
	_shake_left = maxf(0.0, _shake_left - delta)
	_shake_clock += delta
	var k: float = _shake_left / maxf(_shake_total, 0.001)
	var amp: float = _shake_strength * k * k
	_camera.h_offset = sin(_shake_clock * 62.0) * amp
	_camera.v_offset = cos(_shake_clock * 53.0) * amp * 0.8


## Hide the character's head in first person by building a copy of the skinned
## mesh with the head-weighted triangles removed. The arms and body stay
## visible so attacks can be seen. The original mesh is restored on toggle off.
## Every cutout mesh gets a SHADOWS_ONLY proxy (full original mesh, under
## Visual so it is not part of the visible Model) which casts the whole body,
## head included, into the shadow pass; the visible cutout stops casting.
func _apply_fp_cutout() -> void:
	# Idempotent and safe across character switches: restore first, then cut.
	_restore_fp_cutout()
	var skel := _model.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel == null:
		return
	var head_bone: int = -1
	for i in skel.get_bone_count():
		if skel.get_bone_name(i).ends_with("Head"):
			head_bone = i
			break
	if head_bone < 0:
		return
	# Geometry above the neck joint is head, regardless of how the auto-rig
	# weighted it. Tripo-style rigs (Boatship) give parts of the face cheek /
	# jaw vertices to the shoulder bones, so the weight test alone leaves skin
	# polygons around the first-person camera. Rest-pose vertices and the
	# skeleton rest share the model's local space.
	var head_cut_y: float = skel.get_bone_global_rest(head_bone).origin.y - 0.04
	for m in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null or mi.skin == null or mi.has_meta("fp_cutout"):
			continue
		var mesh := mi.mesh as ArrayMesh
		if mesh == null:
			continue
		var skin := mi.skin
		var head_binds: Array = []
		for b in skin.get_bind_count():
			var bname := skin.get_bind_name(b)
			if skin.get_bind_bone(b) == head_bone or (bname != "" and bname.ends_with("Head")):
				head_binds.append(b)
		if head_binds.is_empty():
			continue
		var out := ArrayMesh.new()
		out.blend_shape_mode = mesh.blend_shape_mode
		var removed_any: bool = false
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones_raw = arr[Mesh.ARRAY_BONES]
			var weights_raw = arr[Mesh.ARRAY_WEIGHTS]
			if bones_raw == null or weights_raw == null:
				out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arr)
				out.surface_set_material(s, mesh.surface_get_material(s))
				continue
			var bones: PackedInt32Array = bones_raw
			var weights: PackedFloat32Array = weights_raw
			@warning_ignore("integer_division")
			var per_vert: int = bones.size() / maxi(verts.size(), 1)
			var head: PackedFloat32Array = PackedFloat32Array()
			head.resize(verts.size())
			head.fill(0.0)
			if per_vert > 0:
				for v in verts.size():
					var w: float = 0.0
					for k in per_vert:
						if head_binds.has(bones[v * per_vert + k]):
							w += weights[v * per_vert + k]
					head[v] = w
			var indices_raw = arr[Mesh.ARRAY_INDEX]
			var indices: PackedInt32Array = PackedInt32Array()
			if indices_raw == null:
				indices.resize(verts.size())
				for v in verts.size():
					indices[v] = v
			else:
				indices = indices_raw
			var new_idx := PackedInt32Array()
			for t in range(0, indices.size() - 2, 3):
				var a: int = indices[t]
				var b: int = indices[t + 1]
				var c: int = indices[t + 2]
				# Drop any triangle that is mostly head-weighted or sits above
				# the neck joint in the rest pose.
				var cy: float = (verts[a].y + verts[b].y + verts[c].y) / 3.0
				if head[a] + head[b] + head[c] > 1.0 or cy > head_cut_y:
					continue
				new_idx.append(a)
				new_idx.append(b)
				new_idx.append(c)
			if new_idx.size() < indices.size():
				removed_any = true
			arr[Mesh.ARRAY_INDEX] = new_idx
			out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arr)
			out.surface_set_material(s, mesh.surface_get_material(s))
		if not removed_any:
			continue
		mi.set_meta("fp_cutout", true)
		mi.set_meta("fp_orig_mesh", mesh)
		mi.set_meta("fp_orig_cast_shadow", mi.cast_shadow)
		# The cutout mesh must not cast: the shadow proxy below does it with
		# the full mesh so the head silhouette stays on the ground.
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.mesh = out
		_add_fp_shadow_proxy(mi, mesh, skel)


func _restore_fp_cutout() -> void:
	for m in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi == null or not mi.has_meta("fp_cutout"):
			continue
		var orig = mi.get_meta("fp_orig_mesh")
		if orig != null:
			mi.mesh = orig
		if mi.has_meta("fp_orig_cast_shadow"):
			mi.cast_shadow = int(mi.get_meta("fp_orig_cast_shadow")) as GeometryInstance3D.ShadowCastingSetting
			mi.remove_meta("fp_orig_cast_shadow")
		mi.remove_meta("fp_cutout")
		mi.remove_meta("fp_orig_mesh")
	_clear_fp_shadow_proxies()


## Shadow-only twin of a first-person cutout mesh instance: uses the ORIGINAL
## full mesh and the same skin / skeleton / materials / layers, parented under
## Visual (a sibling of Model) so it is invisible to the camera but still
## casts the full body, head included, into the shadow pass. Rig overlays and
## Paksum's after-image clone iterate Model's meshes, so they never see it.
func _add_fp_shadow_proxy(mi: MeshInstance3D, orig_mesh: Mesh, model_skel: Skeleton3D) -> void:
	var proxy := MeshInstance3D.new()
	proxy.name = String(mi.name) + "_FpShadow"
	proxy.mesh = orig_mesh
	proxy.skin = mi.skin
	proxy.material_override = mi.material_override
	proxy.material_overlay = mi.material_overlay
	proxy.layers = mi.layers
	proxy.visible = mi.visible
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	proxy.set_meta("fp_shadow_proxy", true)
	_visual.add_child(proxy)
	proxy.global_transform = mi.global_transform
	var skel_node: Node = model_skel
	if not String(mi.skeleton).is_empty():
		var bound: Node = mi.get_node_or_null(mi.skeleton)
		if bound is Skeleton3D:
			skel_node = bound
	if skel_node != null and skel_node.is_inside_tree():
		proxy.skeleton = proxy.get_path_to(skel_node)
	else:
		proxy.skeleton = mi.skeleton
	_fp_shadow_proxies.append(proxy)


func _clear_fp_shadow_proxies() -> void:
	for p in _fp_shadow_proxies:
		if p != null and is_instance_valid(p):
			var parent: Node = p.get_parent()
			if parent != null:
				parent.remove_child(p)
			p.queue_free()
	_fp_shadow_proxies.clear()


func _build_crosshair() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(root)
	var label := Label.new()
	label.text = "+"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 26)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.85))
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.6))
	label.add_theme_constant_override("outline_size", 4)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(label)
	label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	label.visible = false
	_crosshair = label


## Toggle the first-person view. In first person the camera sits at the pivot
## (eye height), the character's head triangles are removed from a copy of the
## skinned mesh (arms and body stay visible so attacks can be seen) and a
## crosshair marks the screen centre that aimed abilities use while the cursor
## is captured. V key.
func set_first_person(enabled: bool) -> void:
	if _first_person == enabled:
		return
	_first_person = enabled
	if _first_person:
		_pivot.position.y = first_person_eye_height
		# First person in the tank sits at Dustin's head in the turret: no
		# camera boom (the turret/barrel is hidden for the local view).
		_spring.spring_length = 0.0
		var limits := _pitch_limits()
		_pitch = clampf(_pitch, limits.x, limits.y)
	else:
		_pivot.position.y = camera_height
		_spring.spring_length = camera_distance + (2.0 if _tank_on else 0.0)
	if _model != null:
		# Keep the model visible so the arms and attacks can be seen; the head
		# triangles are removed from the mesh copy in first person.
		_model.visible = true
		if _first_person:
			_apply_fp_cutout()
		else:
			_restore_fp_cutout()
	if _crosshair != null:
		_crosshair.visible = _first_person
	_apply_camera_rotation()
	if _tank_on and _dustin_tank != null and is_instance_valid(_dustin_tank):
		# Toggling V inside the tank: re-seat the first-person pivot at the
		# cupola and show/hide the turret for the new view.
		_tank_tick(0.0)


func _pitch_limits() -> Vector2:
	if _first_person:
		return Vector2(deg_to_rad(first_person_pitch_min_degrees), deg_to_rad(first_person_pitch_max_degrees))
	return Vector2(deg_to_rad(pitch_min_degrees), deg_to_rad(pitch_max_degrees))


## Swaps the visible model (and the rig hooks that depend on it). Clearing the
## old model first keeps AnimationPlayer / Skeleton3D lookups unambiguous.
func _load_character(id: String) -> void:
	_char_id = id
	_acting = false
	_action_rooted = true
	_action_clip = ""
	_anim = null
	_run_clip = ""
	_has_idle = false
	_root_seq += 1
	_dash_left = 0.0
	_paksum_ult = false
	_fulk_dash = false
	_fulk_slam_wait = 0.0
	_fulk_ult_slam_cd = 0.0
	_fulk_ram_phase = 0
	_fulk_ram_left = 0.0
	_domain = null
	_ult_time = 0.0
	_kaho_attack_cd = 0.0
	_drunk_left = 0.0
	_drunk_wander_timer = 0.0
	_yoga_ult_left = 0.0
	_yoga_vomit_cd = 0.0
	_boat_ult_left = 0.0
	_boat_spin_cd = 0.0
	_blind_left = 0.0
	_stun_left = 0.0
	_john_energy = clampf(john_energy_start, 0.0, maxf(0.0, john_energy_max))
	_fulk_energy = clampf(fulk_energy_start, 0.0, maxf(0.0, fulk_energy_max))
	if _drunk_overlay != null:
		_drunk_overlay.call("set_active", false)
	if _cola_overlay != null:
		_cola_overlay.call("set_active", false)
	_clear_kaho_robots()
	if _shield != null:
		_shield.queue_free()
		_shield = null
	if _john != null:
		_john.queue_free()
		_john = null
	if _paksum != null:
		_paksum.queue_free()
		_paksum = null
	if _fulk != null:
		_fulk.queue_free()
		_fulk = null
	if _kaho != null:
		_kaho.queue_free()
		_kaho = null
	if _yoga != null:
		_yoga.queue_free()
		_yoga = null
	if _boatship != null:
		_boatship.queue_free()
		_boatship = null
	if _dustin != null:
		_dustin.queue_free()
		_dustin = null
	if _dustin_tank != null:
		_dustin_tank.queue_free()
		_dustin_tank = null
	_tank_reset()
	if _banana != null:
		_banana.queue_free()
		_banana = null
	_banana_next_side = "Right"
	_banana_ult_left = 0.0
	_banana_stealth_left = 0.0
	_banana_recast_left = 0.0
	if _banana_overlay != null:
		_banana_overlay.call("set_active", false)
		_banana_overlay.call("set_recast", false, 0.0, banana_ult_invis + banana_ult_recast_cd, false)
	if _stain_node != null:
		if is_instance_valid(_stain_node):
			_stain_node.queue_free()
		_stain_node = null
	_banana_ghost_on = false
	_banana_ghost_mats.clear()
	for child in _model.get_children():
		_model.remove_child(child)
		child.queue_free()

	# Model facing/scale live here, not in the scene file, so the inspector
	# values above are the single source of truth.
	_model.rotation.y = PI if model_faces_positive_z else 0.0
	_model.scale = Vector3.ONE * model_scale

	var path: String = CHARACTER_MODELS.get(id, "")
	if path != "" and ResourceLoader.exists(path):
		var packed: PackedScene = load(path)
		if packed != null:
			_model.add_child(packed.instantiate())
	else:
		push_warning("Player: missing character model %s" % path)
	_apply_skin_tint()

	_anim = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim:
		_run_clip = _resolve_clip()
		if _run_clip != "":
			_anim.playback_default_blend_time = clip_blend_seconds
			_anim.play(_run_clip)
			_anim.speed_scale = 0.0
		else:
			push_warning("Player: the model has no animation clips.")
	else:
		# The rig-driven characters (John, Paksum, Fulk, Kaho) ship no clips;
		# their poses come from scripts. Only Cyt needs an AnimationPlayer.
		if id == "cyt":
			push_warning("Player: the model has no AnimationPlayer.")

	if id == "cyt":
		if _anim and _run_clip != "":
			_build_generated_clips()
			_anim.animation_finished.connect(_on_animation_finished)
	elif id == "john":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: John model has no Skeleton3D.")
		else:
			_john = JohnRig.new()
			add_child(_john)
			_john.setup(skeleton, _model, _visual)
			_john.spawned_cross.connect(_on_john_cross)
	elif id == "paksum":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Paksum model has no Skeleton3D.")
		else:
			_paksum = PaksumRig.new()
			add_child(_paksum)
			_paksum.setup(skeleton, _model, _visual)
	elif id == "fulk":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Fulk model has no Skeleton3D.")
		else:
			_fulk = FulkRig.new()
			add_child(_fulk)
			_fulk.setup(skeleton, _model, _visual)
	elif id == "kaho":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Kaho model has no Skeleton3D.")
		else:
			_kaho = KahoRig.new()
			add_child(_kaho)
			_kaho.setup(skeleton, _model, _visual)
	elif id == "yoga":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Yoga model has no Skeleton3D.")
		else:
			_yoga = YogaRig.new()
			add_child(_yoga)
			_yoga.setup(skeleton, _model, _visual)
			_yoga.spawned_can.connect(_on_yoga_can)
	elif id == "boatship":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Boatship model has no Skeleton3D.")
		else:
			_boatship = BoatshipRig.new()
			add_child(_boatship)
			_boatship.setup(skeleton, _model, _visual)
			_boatship.spawned_comb.connect(_on_boatship_comb)
			_boatship.spilled_cola.connect(_on_boatship_cola)
	elif id == "dustin":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Dustin model has no Skeleton3D.")
		else:
			_dustin = DustinRig.new()
			add_child(_dustin)
			_dustin.setup(skeleton, _model, _visual)
			_dustin.spawned_missile.connect(_on_dustin_missile)
	elif id == "banana":
		var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
		if skeleton == null:
			push_warning("Player: Banana Man model has no Skeleton3D.")
		else:
			_banana = BananaRig.new()
			add_child(_banana)
			_banana.setup(skeleton, _model, _visual)
			_banana.spawned_banana.connect(_on_banana_throw)
	if _first_person:
		_apply_fp_cutout()


## v2.0.1 cosmetics: multiplies the albedo of every model surface by the
## equipped skin tint (local view only; no gameplay effect).
func _apply_skin_tint() -> void:
	var camp := get_node_or_null("/root/Campaign")
	if camp == null:
		return
	var tint: Color = camp.call("skin_tint")
	if tint.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)):
		return
	_tint_meshes(_model, tint)

func _tint_meshes(node: Node, tint: Color) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for si in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(si)
				if mat == null:
					mat = mi.mesh.surface_get_material(si)
				if mat is BaseMaterial3D:
					var dup: BaseMaterial3D = (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
					var ac: Color = dup.albedo_color
					dup.albedo_color = Color(ac.r * tint.r, ac.g * tint.g, ac.b * tint.b, ac.a)
					mi.set_surface_override_material(si, dup)
	for ch in node.get_children():
		_tint_meshes(ch, tint)

func select_character(id: String) -> void:
	if not CHARACTER_MODELS.has(id) or id == _char_id:
		return
	_load_character(id)
	if _hud != null:
		_hud.set_current(id)
	if _skill_hud != null:
		_skill_hud.set_current(id)
	_update_skill_hud()


func _on_john_cross(origin: Vector3, facing: Vector3) -> void:
	var cross := ThrowCrossScene.instantiate() as Node3D
	if cross == null:
		return
	get_parent().add_child(cross)
	cross.global_position = origin
	cross.launch(facing)
	_net_fx("cross", {"p": _fx_vec(origin), "d": _fx_vec(facing)})


## Dustin's sky missile: lands on the point he aimed the cast at.
func _on_dustin_missile(target: Vector3) -> void:
	var missile: Node3D = DustinMissileScript.new()
	if missile == null:
		return
	get_parent().add_child(missile)
	missile.global_position = target
	missile.call("launch", target)
	_net_fx("missile", {"p": _fx_vec(target)})


## Dustin's tank (v1.4 R): split Tank.glb under the player, body faces the way
## he drives, turret + Dustin's head aim at the cursor. The full character stays
## visible: only his head peeks out of the cupola hatch.
func _dustin_enter_tank() -> bool:
	if _tank_on or _dustin == null or _dustin_tank != null:
		return false
	var tank: Node3D = DustinTankScript.new()
	if tank == null:
		return false
	add_child(tank)
	tank.call("build", dustin_tank_scale)
	_tank_body_yaw = _visual.rotation.y + PI
	tank.call("set_body_yaw", _tank_body_yaw)
	tank.call("set_turret_yaw", 0.0)
	_dustin_tank = tank
	_tank_on = true
	_tank_max_hp = maxf(1.0, dustin_tank_hp)
	_tank_hp = _tank_max_hp
	_tank_charge = 0.0
	_tank_charge_held = false
	_tank_shot_cd = 0.0
	_tank_crush_cd = 0.0
	velocity = Vector3.ZERO
	# Hull-sized box collider (under the body yaw) so the tank physically
	# blocks; the normal player capsule stays on as well.
	_remove_tank_collider()
	_tank_col = Node3D.new()
	_tank_col.name = "TankCollider"
	_tank_col.rotation.y = _tank_body_yaw
	var tank_shape := CollisionShape3D.new()
	var tank_box := BoxShape3D.new()
	tank_box.size = TANK_COLLIDER_SIZE
	tank_shape.shape = tank_box
	tank_shape.position = TANK_COLLIDER_CENTER
	_tank_col.add_child(tank_shape)
	add_child(_tank_col)
	# Camera: pull the boom out so the third-person view is not stuck inside
	# the hull (first person sits at Dustin's head in the cupola).
	_apply_tank_camera(true)
	_tank_tick(0.0)
	return true


## Leaves the tank. `start_cooldown` starts the 40 s R cooldown (normal exit
## and host-forced destruction both do).
func _dustin_exit_tank(start_cooldown: bool = true) -> void:
	_tank_on = false
	if _dustin_tank != null:
		_dustin_tank.queue_free()
		_dustin_tank = null
	_remove_tank_collider()
	_tank_charge = 0.0
	_tank_charge_held = false
	_tank_shot_cd = 0.0
	_tank_crush_cd = 0.0
	_tank_hp = 0.0
	_visual.position = Vector3.ZERO
	_apply_tank_camera(false)
	_restore_pivot_for_view()
	_visual.visible = not (_pvp_dead or _pvp_spawn_pending)
	if start_cooldown and _char_id == "dustin":
		_begin_skill("r", dustin_tank_cooldown, 0.0)


## Clears any tank state without touching the skill cooldowns (used when the
## character is reloaded/switched).
func _tank_reset() -> void:
	_tank_on = false
	if _dustin_tank != null and is_instance_valid(_dustin_tank):
		_dustin_tank.queue_free()
	_dustin_tank = null
	_remove_tank_collider()
	_tank_charge = 0.0
	_tank_charge_held = false
	_tank_shot_cd = 0.0
	_tank_crush_cd = 0.0
	_tank_hp = 0.0
	_visual.position = Vector3.ZERO
	_apply_tank_camera(false)
	_restore_pivot_for_view()
	_visual.visible = not (_pvp_dead or _pvp_spawn_pending)


func _remove_tank_collider() -> void:
	if _tank_col != null:
		if is_instance_valid(_tank_col):
			_tank_col.queue_free()
		_tank_col = null


## Puts the camera pivot back at the normal eye / third-person height after the
## tank's head-level first-person pivot.
func _restore_pivot_for_view() -> void:
	if _pivot == null:
		return
	_pivot.position = Vector3(0.0, first_person_eye_height if _first_person else camera_height, 0.0)


## Pulls the camera boom out while in the tank so it never sits inside the hull.
## First person sits at Dustin's head in the turret (pivot moved by _tank_tick).
func _apply_tank_camera(boost: bool) -> void:
	if _spring == null:
		return
	if _first_person:
		_spring.spring_length = 0.0
	else:
		_spring.spring_length = camera_distance + (2.0 if boost else 0.0)


func in_tank() -> bool:
	return _tank_on


func tank_charge_ratio() -> float:
	return _tank_charge


func tank_max_hp() -> float:
	return _tank_max_hp if _tank_max_hp > 0.0 else dustin_tank_hp


## Host-authoritative tank HP (fx "tank_hp"); hp <= 0 means the tank is gone.
## `max_hp` is the host-scaled full HP (dustin.tank_hp + per extra player).
func on_tank_hp(hp: float, max_hp: float = 0.0) -> void:
	if _char_id != "dustin" or not _tank_on:
		return
	if max_hp > 0.0:
		_tank_max_hp = max_hp
	_tank_hp = maxf(0.0, hp)
	if _tank_hp <= 0.0:
		_dustin_exit_tank(true)


## The host destroyed the tank (fx "tank_destroy"): eject Dustin, start the R
## cooldown and stun him for `tank_eject_stun` s (the host applies the damage).
func on_tank_destroy() -> void:
	if _char_id != "dustin":
		return
	if _tank_on:
		_dustin_exit_tank(true)
	_stun_left = maxf(_stun_left, dustin_tank_eject_stun)


## The host tracked a peel slip on us (fx "peel_slip"): stun + tiny camera kick.
func on_peel_slip() -> void:
	_stun_left = maxf(_stun_left, BalanceScript.num("banana.peel_slip", 1.0))
	add_camera_shake(0.3, 0.3)


## Banana Man's stain stacks (fx "banana_stain"): 0 clears, 1..5 show that many
## little bananas hovering over the head.
func set_stain(n: int) -> void:
	if n <= 0:
		if _stain_node != null and is_instance_valid(_stain_node):
			_stain_node.call("set_stacks", 0)
		return
	if _stain_node == null or not is_instance_valid(_stain_node):
		_stain_node = BananaStainScript.new()
		if _stain_node == null:
			return
		_visual.add_child(_stain_node)
		_stain_node.position = Vector3(0.0, 2.05, 0.0)
	_stain_node.call("set_stacks", n)


## Per-frame tank logic: turret aim, Dustin's head at the cupola, charge/fire.
func _tank_tick(delta: float) -> void:
	if not _tank_on or _dustin_tank == null or not is_instance_valid(_dustin_tank):
		return
	if _tank_shot_cd > 0.0:
		_tank_shot_cd = maxf(0.0, _tank_shot_cd - delta)
	if _tank_crush_cd > 0.0:
		_tank_crush_cd = maxf(0.0, _tank_crush_cd - delta)
	# Turret (model +Z) and Dustin's head (-Z) both face the cursor point.
	var from: Vector3 = global_position + Vector3(0.0, 1.0, 0.0)
	var aim_dir: Vector3 = aim_point() - from
	aim_dir.y = 0.0
	if aim_dir.length() < 0.05:
		aim_dir = _facing()
	aim_dir = aim_dir.normalized()
	var turret_world_yaw: float = DustinTankScript.yaw_for_dir(aim_dir)
	var body_yaw: float = float(_dustin_tank.call("get_body_yaw"))
	_dustin_tank.call("set_turret_yaw", wrapf(turret_world_yaw - body_yaw, -PI, PI))
	if _tank_col != null and is_instance_valid(_tank_col):
		_tank_col.rotation.y = body_yaw
	_visual.rotation.y = atan2(-aim_dir.x, -aim_dir.z)
	if _dustin != null:
		_dustin.set_speed(0.0)
	# Head pokes fully out of the cupola hatch (head centre is
	# HEAD_CENTER_LOCAL_Y above the feet in character space).
	var cupola_world: Vector3 = _dustin_tank.call("cupola_world")
	var head_world: Vector3 = cupola_world + Vector3(0.0, DUSTIN_TANK_HEAD_LIFT, 0.0)
	var want: Vector3 = head_world - global_position - Vector3(0.0, HEAD_CENTER_LOCAL_Y, 0.0)
	_visual.position = want
	# First person inside the tank starts at Dustin's head; the turret (with
	# its barrel) is hidden for the local view so nothing blocks the screen.
	if _first_person:
		_pivot.position = head_world - global_position
	_dustin_tank.call("set_first_person_view", _first_person)
	# Crush: while the tank is actually rolling, shatter destructibles in reach.
	if delta > 0.0 and _tank_crush_cd <= 0.0 and Vector2(velocity.x, velocity.z).length() > TANK_CRUSH_MIN_SPEED:
		_tank_crush_cd = TANK_CRUSH_INTERVAL
		WorldDamage.hit(self, global_position + Vector3(0.0, 0.5, 0.0), TANK_CRUSH_RADIUS, 40.0, "")
	# Hold attack to charge; the cannon fires automatically the moment the bar
	# reaches full. After a shot the player must RELEASE the button and press
	# it again before the next charge starts (holding does not auto-loop).
	# Letting go before the bar is full just drops it back to 0, no shot.
	var held: bool = (
		Input.is_action_pressed("attack")
		and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		and _stun_left <= 0.0
		and not _ui_blocked
		and not _pvp_locked
		and not _pvp_dead
	)
	if delta > 0.0:
		if not held:
			_tank_charge_held = false
			_tank_charge = 0.0
		elif not _tank_charge_held:
			_tank_charge = minf(1.0, _tank_charge + delta / maxf(0.05, dustin_tank_charge_time))
			if _tank_charge >= 1.0 and tank_fire(1.0):
				_tank_charge = 0.0
				_tank_charge_held = true


## Fires the tank's charge shot at the cursor point. `charge` 0..1 blends
## radius / PvE / PvP damage between the min and max balance values.
func tank_fire(charge: float = -1.0) -> bool:
	if not _tank_on or _tank_shot_cd > 0.0:
		return false
	var t: float = clampf(charge if charge >= 0.0 else _tank_charge, 0.0, 1.0)
	var center: Vector3 = aim_point()
	var radius: float = lerpf(dustin_tank_radius_min, dustin_tank_radius_max, t)
	var pve: float = lerpf(dustin_tank_pve_min, dustin_tank_pve_max, t)
	var pvp: float = lerpf(dustin_tank_pvp_min, dustin_tank_pvp_max, t)
	DustinMissileScript.spawn_explosion(get_parent(), center, radius)
	# Loud cannon boom at the muzzle + the impact blast at the landing point
	# (same loudness family as Fulk's ult slam), a full-map camera shake on
	# every player and a hull recoil kick like a real cannon.
	var muzzle: Vector3 = global_position + Vector3(0.0, 1.0, 0.0) + _facing() * 1.6
	Sfx.play_at("sfx_dustin_tank_shot", muzzle, 4.0, 1.0, 12.0, 60.0)
	Sfx.play_at("sfx_fulk_slam_impact", center, 2.0, 1.0, 9.0, 40.0)
	get_tree().call_group("playable", "add_camera_shake", 0.30, 0.6)
	if _dustin_tank != null and is_instance_valid(_dustin_tank):
		_dustin_tank.call("recoil", 1.0)
	# PvE destructibles: one routed world hit from us (host applies it in PvP).
	WorldDamage.hit(self, center, radius, pve, "")
	# PvP: the host validates and clamps the damage; every client applies.
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_attack_hit") and bool(gm.call("is_active")):
		gm.call("local_attack_hit", center, radius, pvp, "dustin_tank_shot")
	_net_fx("tank_shot", {"p": _fx_vec(center), "r": radius})
	_tank_shot_cd = dustin_tank_shot_cooldown
	return true


## Tells the host / other clients about the tank toggle. Uses the room rules
## (`act dustin_tank`) when a match is running; the host mirrors the result as
## fx "tank_hp" / "tank_destroy" to every client.
func _dustin_tank_act(on: bool) -> void:
	if not is_inside_tree():
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_dustin_tank") and bool(gm.call("is_active")):
		gm.call("local_dustin_tank", on)


## Dustin's Q without a running match (single player / training): three
## curved missiles leave his shoulder on composite Bezier arcs (launch pop ->
## banked turn -> dive), staggered slightly and landing together on the
## cursor point and a small ring around it after `dustin_q_delay`, same PvE
## numbers as the host's online missile volley.
func _dustin_q_offline(aim_pos: Vector3) -> void:
	var count: int = clampi(dustin_q_count, 1, 6)
	var dir: Vector3 = aim_flat_direction(global_position)
	var right := Vector3(-dir.z, 0.0, dir.x)
	for i in range(count):
		var side: float = float(i) - float(count - 1) * 0.5
		var target: Vector3 = aim_pos
		if i > 0:
			var ang: float = TAU * float(i) / float(count) + 0.6
			target = aim_pos + Vector3(cos(ang), 0.0, sin(ang)) * 0.9
		var from: Vector3 = global_position + Vector3(0.0, 1.15, 0.0) + right * (side * 0.28)
		_spawn_dustin_q_missile(target, from, side, dustin_q_delay, dustin_q_stagger * float(i))


func _spawn_dustin_q_missile(target: Vector3, from: Vector3, side: float, flight_time: float, delay: float = 0.0) -> void:
	var missile: Node3D = DustinMissileScript.new()
	if missile == null:
		return
	get_parent().add_child(missile)
	missile.global_position = from
	missile.set("damage", dustin_q_pve)
	missile.set("blast_radius", dustin_q_radius)
	missile.call("launch_composite", from, target, side, flight_time, delay)


## Banana Man's stealth trigger: 1.5 s ghost on our own model + an "act
## banana_stealth" rule request so the host broadcasts fx "invis" to others.
func _banana_stealth_act() -> void:
	_banana_stealth_left = maxf(_banana_stealth_left, banana_ult_invis)
	_set_ghost(true)
	if _banana_overlay != null:
		_banana_overlay.call("set_active", true)
	if not is_inside_tree():
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_banana_stealth") and bool(gm.call("is_active")):
		gm.call("local_banana_stealth")


func _banana_tick(delta: float) -> void:
	var ult_was_on: bool = _banana_ult_left > 0.0 or (_banana != null and bool(_banana.call("is_in_ult")))
	if _banana_ult_left > 0.0:
		_banana_ult_left = maxf(0.0, _banana_ult_left - delta)
		if _banana_ult_left <= 0.0:
			if _banana != null and bool(_banana.call("is_in_ult")):
				_banana.call("stop_ult")
			_banana_recast_left = 0.0
			_net_fx("act", {"n": "banana_ult_end"})
	if _banana_stealth_left > 0.0:
		_banana_stealth_left = maxf(0.0, _banana_stealth_left - delta)
		if _banana_stealth_left <= 0.0:
			_set_ghost(false)
			# 1 s recast cooldown starts once the 1.5 s invisibility ends.
			if ult_was_on and _banana_ult_left > 0.0:
				_banana_recast_left = maxf(_banana_recast_left, banana_ult_recast_cd)
	elif _banana_recast_left > 0.0:
		_banana_recast_left = maxf(0.0, _banana_recast_left - delta)
	# Blue filter only while invisible; middle-of-screen R timer shows the
	# recast wait (invis left + recast cooldown left) and READY when usable.
	if _banana_overlay != null:
		var in_ult: bool = _banana_ult_left > 0.0 or (_banana != null and bool(_banana.call("is_in_ult")))
		_banana_overlay.call("set_active", _banana_stealth_left > 0.0)
		var remain: float = _banana_stealth_left + _banana_recast_left
		_banana_overlay.call("set_recast", in_ult, remain,
			banana_ult_invis + banana_ult_recast_cd, in_ult and remain <= 0.0)


## Semi-transparent "ghost" of our own model while Banana Man is invisible:
## duplicates each surface material as an alpha-blended override and restores
## the originals when the 1.5 s window ends.
const GHOST_ALPHA := 0.28


func _set_ghost(on: bool) -> void:
	if on == _banana_ghost_on:
		return
	_banana_ghost_on = on
	if not on:
		for entry in _banana_ghost_mats:
			if entry is Array and entry.size() >= 2:
				var mi0 = entry[0]
				if is_instance_valid(mi0):
					mi0.set_surface_override_material(int(entry[1]), null)
		_banana_ghost_mats.clear()
		return
	_banana_ghost_mats.clear()
	if _model == null:
		return
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var base: Material = mi.get_active_material(s)
			if base == null:
				continue
			var mat := base.duplicate() as BaseMaterial3D
			if mat == null:
				continue
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.albedo_color = Color(mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b, minf(mat.albedo_color.a, GHOST_ALPHA))
			mi.set_surface_override_material(s, mat)
			_banana_ghost_mats.append([mi, s])


func _local_peer_id() -> int:
	if not is_inside_tree():
		return 0
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng != null:
		# Probes / stubs may sit in the group without the NetGame `_my_id`.
		var id_var: Variant = ng.get("_my_id")
		if id_var != null:
			return int(id_var)
	return 0


## Local peel visual for single player (matches the host's fx "peel" spawn).
func _spawn_peel_visual(pos: Vector3, owner_id: int, lifetime: float) -> Node3D:
	if not is_inside_tree():
		return null
	var peel: Node3D = BananaPeelScript.new()
	if peel == null:
		return null
	get_parent().add_child(peel)
	peel.global_position = pos
	if peel.has_method("place"):
		peel.call("place", owner_id, lifetime)
	return peel


## Banana Man's thrown banana (one per hand, emitted by the rig's release).
func _on_banana_throw(origin: Vector3, direction: Vector3, _side: String) -> void:
	var banana: Node3D = BananaProjectileScript.new()
	if banana == null:
		return
	get_parent().add_child(banana)
	banana.global_position = origin
	banana.call("launch", direction)
	_net_fx("banana", {"p": _fx_vec(origin), "d": _fx_vec(direction)})


## Yoga's thrown beer can. While he is drunk (special) the can's size rolls
## randomly between 4x and 6x, the hit radius grows with it and the PvP damage
## is multiplied by `yoga_beer_drunk_mult` (1.5x by default).
func _on_yoga_can(origin: Vector3, facing: Vector3) -> void:
	var can := BeerCanScene.instantiate() as Node3D
	if can == null:
		return
	var drunk: bool = _yoga != null and bool(_yoga.drunk)
	var size_mult: float = 1.0
	if drunk:
		size_mult = randf_range(4.0, 6.0)
	can.set("pvp_damage_multiplier", yoga_beer_drunk_mult if drunk else 1.0)
	get_parent().add_child(can)
	can.global_position = origin
	can.call("launch", facing, size_mult)
	_net_fx("can", {"p": _fx_vec(origin), "d": _fx_vec(facing), "s": size_mult})


## Yoga's ultimate throw-up attack: lobs two liquid globs aimed at the cursor
## (a near one and a far one along the same line). Each glob flies a ballistic
## arc and splashes where it lands: the splash breaks the destructibles around
## it (buildings shake and break) and stuns any other player caught in it. No
## lingering puddle is left behind (v1.3).
func _yoga_vomit_attack() -> void:
	if _yoga == null or _yoga_vomit_cd > 0.0:
		return
	_yoga_vomit_cd = yoga_vomit_attack_cooldown
	_yoga.vomit_pulse()
	_net_fx("act", {"n": "yoga_vomit_pulse"})
	# Aimed at the cursor: both globs fly along the direction to the cursor's
	# ground point. The far glob lands where the cursor points (clamped to the
	# max range `yoga_vomit_glob_far_distance`); the near glob lands
	# `near_distance / far_distance` of the way there. No random spread.
	var base_dir: Vector3 = aim_flat_direction(global_position)
	base_dir.y = 0.0
	if base_dir.length() < 0.01:
		base_dir = Vector3.FORWARD
	base_dir = base_dir.normalized()
	_turn_visual_to(base_dir)
	var flat_aim: Vector3 = aim_point() - global_position
	flat_aim.y = 0.0
	var aim_dist: float = flat_aim.length()
	var far_cfg: float = maxf(1.0, yoga_vomit_glob_far_distance)
	var far_d: float = clampf(aim_dist, 1.5, far_cfg)
	var near_ratio: float = clampf(yoga_vomit_glob_near_distance / far_cfg, 0.05, 1.0)
	var near_d: float = clampf(far_d * near_ratio, 0.8, far_d)
	var fan: float = deg_to_rad(maxf(0.0, yoga_vomit_glob_fan_deg))
	var flight: float = maxf(0.05, yoga_vomit_glob_flight_time)
	var grav: float = yoga_vomit_glob_gravity
	var origin: Vector3 = global_position + Vector3(0.0, 1.25, 0.0)
	for i in 2:
		var yaw_off: float = -fan if i == 0 else fan
		var dist: float = near_d if i == 0 else far_d
		var dir: Vector3 = base_dir.rotated(Vector3.UP, yaw_off)
		var mult: float = 1.0
		var target: Vector3 = global_position + dir * dist
		target.y = 0.02
		# Ballistic launch that reaches `target` on the ground after `flight` s.
		var vel := Vector3(
			(target.x - origin.x) / flight,
			((target.y - origin.y) + 0.5 * grav * flight * flight) / flight,
			(target.z - origin.z) / flight
		)
		_spawn_yoga_vomit_glob(origin, vel, mult)


## Throws one liquid glob from world `origin` with initial `velocity` (m/s).
## The glob flies a ballistic arc and splashes on the first thing it touches.
func _spawn_yoga_vomit_glob(origin: Vector3, velocity: Vector3, size_mult: float) -> void:
	var glob: Node3D = YogaVomitGlobScript.new()
	if glob == null:
		return
	var glob_radius: float = yoga_vomit_glob_radius * (0.9 + 0.1 * size_mult)
	var splash_radius: float = yoga_vomit_glob_splash_radius * size_mult
	var splash_time: float = yoga_vomit_glob_splash_time
	var grav: float = yoga_vomit_glob_gravity
	var life: float = yoga_vomit_glob_lifetime
	glob.set("radius", glob_radius)
	glob.set("splash_radius", splash_radius)
	glob.set("splash_time", splash_time)
	glob.set("stun_time", yoga_vomit_stun)
	glob.set("break_damage", yoga_vomit_damage)
	glob.set("gravity", grav)
	glob.set("lifetime", life)
	glob.set("caster", self)
	var parent: Node = get_parent()
	if parent is Node3D:
		glob.position = (parent as Node3D).to_local(origin)
	else:
		glob.position = origin
	parent.add_child(glob)
	glob.call("launch", origin, velocity)
	_net_fx("glob", {
		"p": _fx_vec(origin),
		"v": _fx_vec(velocity),
		"r": glob_radius,
		"sr": splash_radius,
		"st": splash_time,
		"g": grav,
		"l": life,
	})


## Boatship's thrown comb: a tumbling wooden comb that damages destructibles
## and PvP targets on its way.
func _on_boatship_comb(origin: Vector3, facing: Vector3) -> void:
	var comb := CombProjectileScene.instantiate() as Node3D
	if comb == null:
		return
	get_parent().add_child(comb)
	comb.global_position = origin
	comb.set("damage", boatship_comb_damage)
	comb.call("launch", facing)
	_net_fx("comb", {"p": _fx_vec(origin), "d": _fx_vec(facing)})


## Boatship's special: the McDonald's cup is empty, the cola lands in front of
## him as two brown puddles. Anyone who steps into one gets the brown filter
## (blind) for `boatship_cola_blind` seconds.
func _on_boatship_cola(origin: Vector3, facing: Vector3) -> void:
	var base_dir: Vector3 = facing
	base_dir.y = 0.0
	if base_dir.length() < 0.01:
		base_dir = Vector3.FORWARD
	base_dir = base_dir.normalized()
	for i in 2:
		# Keep the near edge of the first puddle clear of the spot he stands on
		# (he must actually walk into the cola to get blinded).
		var yaw_off: float = deg_to_rad(randf_range(-14.0, 14.0))
		var reach: float = randf_range(2.0, 2.4) if i == 0 else randf_range(2.9, 3.5)
		var dir: Vector3 = base_dir.rotated(Vector3.UP, yaw_off)
		var radius: float = (randf_range(1.15, 1.35) if i == 0 else randf_range(1.0, 1.2)) * _cola_radius_scale
		var pos: Vector3 = origin + dir * reach
		pos.y = 0.02
		_spawn_cola(pos, radius)


## Drops one cola puddle at world `pos`.
func _spawn_cola(pos: Vector3, radius: float) -> void:
	var puddle: Node3D = ColaSpillScript.new()
	if puddle == null:
		return
	puddle.set("radius", radius)
	puddle.set("lifetime", boatship_cola_duration)
	puddle.set("blind_time", boatship_cola_blind)
	puddle.set("caster", self)
	puddle.position = pos
	# Cola puddles live at world level (like Yoga's vomit) so they stay put
	# when the caster walks away.
	var parent: Node = get_parent()
	if parent is Node3D:
		puddle.position = (parent as Node3D).to_local(pos)
	parent.add_child(puddle)
	_net_fx("cola", {"p": _fx_vec(pos), "r": radius})


## Boatship's ultimate attack: a 360-degree spinning slash with the giant
## comb. `start_spin()` plays the spin; the damage lands at SPIN_HIT seconds.
func _boatship_spin_attack() -> void:
	if _boatship == null or _boat_spin_cd > 0.0:
		return
	if not bool(_boatship.start_spin(boatship_spin_radius)):
		return
	_boat_spin_cd = boatship_spin_cooldown
	_net_fx("act", {"n": "boatship_spin", "r": boatship_spin_radius})
	_boatship_spin_hit()


func _boatship_spin_hit() -> void:
	await get_tree().create_timer(float(BoatshipRig.SPIN_HIT)).timeout
	if not is_inside_tree() or _boatship == null or not bool(_boatship.in_ult):
		return
	if _pvp_dead or _pvp_locked:
		return
	var center: Vector3 = global_position + Vector3(0.0, 1.0, 0.0)
	WorldDamage.hit(self, center, boatship_spin_radius, boatship_spin_damage, "boatship_spin")
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_attack_hit"):
		gm.call("local_attack_hit", center, boatship_spin_radius, boatship_spin_damage, "boatship_comb_spin")


## Stepping into Boatship's spilled cola: the screen turns into a strong brown
## filter for `seconds`.
func apply_blind(seconds: float) -> void:
	if _pvp_dead or seconds <= 0.0:
		return
	if not is_blinded():
		Sfx.play_ui("sfx_cola_blind", -4.0)
	_blind_left = maxf(_blind_left, seconds)
	if _cola_overlay != null:
		_cola_overlay.call("set_active", true)


func is_blinded() -> bool:
	return _blind_left > 0.0


## Stunned by Yoga's vomit (or another player): input and actions are ignored
## until the timer runs out.
func apply_stun(seconds: float) -> void:
	if seconds <= 0.0:
		return
	if not is_stunned() and not _pvp_dead:
		Sfx.play_ui("sfx_stun", -3.0)
	_stun_left = maxf(_stun_left, seconds)


func is_stunned() -> bool:
	return _stun_left > 0.0


## Applies one mouse-look delta to the camera pivot. Mouse sensitivity from
## Settings (user://settings.cfg, default 1.0) multiplies the same yaw/pitch
## delta used by both the first-person and third-person camera, so it applies
## to both views.
func _apply_mouse_look(relative: Vector2) -> void:
	var look_sensitivity: float = mouse_sensitivity * SettingsStore.get_sensitivity()
	_yaw -= relative.x * look_sensitivity
	var limits := _pitch_limits()
	_pitch = clampf(
		_pitch - relative.y * look_sensitivity,
		limits.x,
		limits.y,
	)
	_apply_camera_rotation()


func _unhandled_input(event: InputEvent) -> void:
	if _ui_blocked:
		# Pause menu / settings / controls are open: ignore every game input
		# (look, attacks, skills, character switching, first person, jump keys).
		# The pause menu itself still receives Esc because it handles it in
		# its own _unhandled_input.
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_apply_mouse_look((event as InputEventMouseMotion).relative)
	elif event is InputEventKey and event.pressed and not event.echo:
		# All keys below are remappable InputMap actions (settings_store.gd):
		# first_person = V, pause = Esc, character_1..character_7 = 1..7,
		# special = Q, ultimate = R. Handle them all INSIDE this branch: a
		# catch-all key branch here would swallow Q/R before the action
		# branches below could see them (that broke skill casting).
		if event.is_action_pressed("first_person"):
			set_first_person(not _first_person)
		elif InputMap.has_action("pause") and event.is_action_pressed("pause"):
			GameCursorScript.release()
		elif event.is_action_pressed("special"):
			if _stun_left <= 0.0 and not _pvp_locked and not _pvp_dead:
				play_special()
		elif event.is_action_pressed("ultimate"):
			if _stun_left <= 0.0 and not _pvp_locked and not _pvp_dead:
				play_ult()
		elif InputMap.has_action("solo_ability_1") and event.is_action_pressed("solo_ability_1"):
			_try_campaign_ability(1)
		elif InputMap.has_action("solo_ability_2") and event.is_action_pressed("solo_ability_2"):
			_try_campaign_ability(2)
		elif not _pvp_lock_switching():
			for i in range(CHARACTER_ORDER.size()):
				if event.is_action_pressed("character_%d" % (i + 1)):
					select_character(CHARACTER_ORDER[i])
					break
	elif event.is_action_pressed("attack") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if _stun_left <= 0.0 and not _pvp_locked and not _pvp_dead:
			play_attack()
	elif event is InputEventMouseButton and event.pressed:
		GameCursorScript.capture(get_tree())


func _physics_process(delta: float) -> void:
	_tick_skills(delta)
	# Dustin's tank: turret/head aim + hold-to-charge cannon, every frame.
	if _char_id == "dustin" and _tank_on:
		_tank_tick(delta)
	_campaign_tick(delta)
	# Banana Man's ult window + stealth ghost timer.
	if _char_id == "banana":
		_banana_tick(delta)
	# John Ma's energy (v1.3): regenerates every frame while he is active.
	if _char_id == "john" and _john_use_energy:
		_john_energy = minf(john_energy_max, _john_energy + john_energy_regen * delta)
	# Fulk's energy (v1.5): same rate as John's.
	if _char_id == "fulk" and _fulk_use_energy:
		_fulk_energy = minf(fulk_energy_max, _fulk_energy + fulk_energy_regen * delta)
	if _fulk_ult_slam_cd > 0.0:
		_fulk_ult_slam_cd = maxf(0.0, _fulk_ult_slam_cd - delta)
	_update_kaho_trail()
	if _stun_left > 0.0:
		_stun_left = maxf(0.0, _stun_left - delta)
	# Yoga's ultimate: the timer only tracks the window. The throw-up itself is
	# triggered by attacking (play_attack -> _yoga_vomit_attack) and he stays
	# free to stagger around like when he is drunk.
	if _char_id == "yoga":
		if _yoga_ult_left > 0.0:
			_yoga_ult_left = maxf(0.0, _yoga_ult_left - delta)
			if _yoga_ult_left <= 0.0:
				# The ultimate window ended (yoga.ult_duration): stop the pose
				# and let remote clients end theirs too.
				if _yoga != null and bool(_yoga.in_ult):
					_yoga.stop_ult()
				_net_fx("act", {"n": "yoga_ult_end"})
		if _yoga_vomit_cd > 0.0:
			_yoga_vomit_cd = maxf(0.0, _yoga_vomit_cd - delta)
	# Boatship's ultimate window and the between-spins cooldown.
	if _char_id == "boatship":
		if _boat_spin_cd > 0.0:
			_boat_spin_cd = maxf(0.0, _boat_spin_cd - delta)
		if _boat_ult_left > 0.0:
			_boat_ult_left = maxf(0.0, _boat_ult_left - delta)
			if _boat_ult_left <= 0.0 and _boatship != null and bool(_boatship.in_ult):
				_boatship.stop_ult()
				_net_fx("act", {"n": "boatship_ult_end"})
	# Cola blindness (brown screen filter) fades out when the timer runs out.
	if _blind_left > 0.0:
		_blind_left = maxf(0.0, _blind_left - delta)
		if _blind_left <= 0.0 and _cola_overlay != null:
			_cola_overlay.call("set_active", false)
	# Paksum: R is the two Justsome clones now (no ZONE buff), so only the dash
	# tick runs here.
	if _char_id == "paksum" and _paksum != null:
		if _dash_left > 0.0:
			_physics_paksum_dash(delta)
			return
	if _char_id == "fulk" and _fulk != null and _fulk_dash:
		_physics_fulk_dash(delta)
		return
	if _char_id == "fulk" and _fulk != null and _fulk_slam_wait > 0.0:
		_physics_fulk_slam_wait(delta)
		return
	if _char_id == "fulk" and _fulk != null and _fulk_ram_phase != 0:
		_physics_fulk_ram(delta)
		return
	var flying: bool = _john != null and bool(_john.in_ult)
	if not is_on_floor() and not flying:
		velocity.y -= _gravity * delta

	# A gesture roots the character: no input, no jump, and the deceleration
	# below brings him to a stop within ~0.1 s. Action clips started with
	# root=false keep playing while the body stays free to move.
	var rooted := (_acting and _action_rooted) or _pvp_locked or _pvp_dead or _ui_blocked
	if Input.is_action_just_pressed("jump") and is_on_floor() and not rooted and not flying and _stun_left <= 0.0 and not _tank_on:
		var jump_v: float = jump_velocity
		if _fulk != null and bool(_fulk.in_ult):
			jump_v *= fulk_ult_jump_mult
			Sfx.play_at("sfx_fulk_ult_jump", global_position, 9.0, 1.0, 10.0, 40.0)
			_net_fx("act", {"n": "fulk_ult_jump"})
		else:
			Sfx.play_at("sfx_jump", global_position, -6.0, 1.0, 5.0, 20.0)
			_net_fx("act", {"n": "jump"})
		velocity.y = jump_v
	if flying:
		# John hovers during his ultimate; Space rises, Ctrl descends.
		velocity.y = 0.0
		if Input.is_action_pressed("jump") and not rooted:
			velocity.y = ult_fly_speed
		elif Input.is_action_pressed("descend"):
			velocity.y = -ult_fly_speed
		if global_position.y < 0.0:
			global_position.y = 0.0
			velocity.y = maxf(velocity.y, 0.0)

	# Wish direction in world space, relative to where the camera is looking.
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if rooted or _stun_left > 0.0:
		input_dir = Vector2.ZERO
	var wish := Vector3(input_dir.x, 0.0, input_dir.y).rotated(Vector3.UP, _yaw)
	var sprinting := Input.is_action_pressed("sprint")
	# Per-character walk/sprint multipliers from balance.json (v1.3: John Ma,
	# Kaho and Yoga are tuned -15%: walk 2.72, sprint 5.1).
	var speed: float = (sprint_speed * float(_char_sprint_mult.get(_char_id, 1.0))) if sprinting else (walk_speed * float(_char_walk_mult.get(_char_id, 1.0)))
	# Fulk moves faster while Hulk mode is on (PvP spec: x1.25).
	if _char_id == "fulk" and _fulk != null and bool(_fulk.in_ult):
		speed *= 1.25
	# Cyt walks/sprints faster while his own domain ult is active.
	if _char_id == "cyt" and _domain_active():
		speed *= cyt_ult_speed_mult
	# Dustin's tank drives at a fixed speed (no sprint while riding it).
	if _char_id == "dustin" and _tank_on:
		speed = dustin_tank_speed
	# v2.0 solo campaign: Adrenaline Rush passive (+15% move speed).
	if not (_char_id == "dustin" and _tank_on):
		speed *= _campaign_speed_mult()
	var has_input := wish.length_squared() > 0.01
	# Yoga's special leaves him drunk for a while: when he walks, the direction
	# wanders inside a 90-degree cone in front of where he is facing.
	if _char_id == "yoga" and _drunk_left > 0.0:
		_drunk_left = maxf(0.0, _drunk_left - delta)
		_drunk_wander_timer -= delta
		if _drunk_wander_timer <= 0.0:
			_drunk_wander_timer = randf_range(0.35, 0.6)
			_drunk_angle = randf_range(-PI * 0.25, PI * 0.25)
		if has_input and not rooted and _stun_left <= 0.0:
			# Anchor the 90-degree cone on the direction the player is asking
			# for (camera-relative input), not on his current facing, so the
			# heading never drifts outside the front cone.
			var base_wish := Vector3(wish.x, 0.0, wish.z)
			if base_wish.length() > 0.01:
				wish = base_wish.normalized().rotated(Vector3.UP, _drunk_angle)
		if _drunk_left <= 0.0:
			if _yoga != null:
				_yoga.set_drunk(false)
			if _drunk_overlay != null:
				_drunk_overlay.set_active(false)
			_net_fx("act", {"n": "yoga_drunk", "on": false})
	var target := wish * speed if has_input else Vector3.ZERO

	# Accelerate horizontally; keep vertical velocity from gravity/jump.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	var accel := ground_acceleration if is_on_floor() else air_acceleration
	if not has_input and is_on_floor():
		accel = ground_deceleration
	horizontal = horizontal.move_toward(Vector3(target.x, 0.0, target.z), accel * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	if is_on_floor() and has_input and not rooted:
		# Walk up low lips (road asphalt, building base slabs) by lifting the
		# body, moving forward and dropping back onto the higher floor.
		if _try_step_up(delta):
			_steps.advance(self, delta, not flying)
			_face_movement(wish, delta)
			_drive_animation(horizontal.length())
			_kick_contacts(Vector3(velocity.x, 0.0, velocity.z))
			return
	# move_and_slide zeroes the blocked component of velocity when we hit a
	# rigid body, so remember the walk direction before the slide for the kick.
	var drive := Vector3(velocity.x, 0.0, velocity.z)
	var fall_speed := -velocity.y if not is_on_floor() else 0.0
	move_and_slide()
	_steps.advance(self, delta, is_on_floor() and has_input and not flying)
	if is_on_floor() and fall_speed > 3.0 and not rooted and not flying:
		var force := clampf((fall_speed - 3.0) / 9.0, 0.0, 1.0)
		Sfx.play_at("sfx_land", global_position, -9.0 + 8.0 * force, 1.08 - 0.24 * force, 5.0, 22.0)
		_net_fx("act", {"n": "land", "force": force})
	_kick_contacts(drive)
	_face_movement(wish if has_input else Vector3.ZERO, delta)
	_drive_animation(horizontal.length())


## Paksum's special: a short straight dash in `_dash_dir`, or - while ZONE is
## active - the enhanced snake strafe: a longer dash that weaves side to side
## (wide S-shaped crossover, lateral amplitude `paksum_ult_side`). Keeps gravity
## on the vertical axis, destroys shards along the path and kicks props away.
## Ends when `_dash_left` runs out.
func _physics_paksum_dash(delta: float) -> void:
	_dash_left -= delta
	if _dash_left <= 0.0:
		_dash_left = 0.0
		_dash_strafe = false
		return
	var vy: float = 0.0 if is_on_floor() else velocity.y - _gravity * delta
	if _dash_strafe and _paksum_ult:
		var t: float = maxf(paksum_strafe_time - _dash_left, 0.0)
		var w: float = TAU / maxf(paksum_ult_period, 0.1)
		var lat_vel: float = paksum_ult_side * w * cos(w * t)
		var strafe_vel: Vector3 = _dash_dir * paksum_ult_speed + _dash_side * lat_vel
		velocity = Vector3(strafe_vel.x, 0.0, strafe_vel.z) + Vector3(0.0, vy, 0.0)
		_paksum.face_dir(strafe_vel)
		move_and_slide()
		_damage_and_kick(global_position + Vector3(0.0, 0.9, 0.0), paksum_ult_hit_radius, paksum_ult_damage, strafe_vel, "paksum_strafe")
		_drive_animation(paksum_ult_speed)
		return
	velocity = Vector3(_dash_dir.x, 0.0, _dash_dir.z) * paksum_dash_speed + Vector3(0.0, vy, 0.0)
	_visual.rotation.y = atan2(-_dash_dir.x, -_dash_dir.z)
	move_and_slide()
	_damage_and_kick(global_position + Vector3(0.0, 0.9, 0.0), 1.0, 80.0, _dash_dir, "paksum_dash")
	_drive_animation(paksum_dash_speed)


## Fulk's Hulk-mode super dash toward the cursor (see _start_fulk_dash).
## Shoots him at fulk_dash_speed to the ray's ground/solid hit point; on
## arrival (or when a wall/building blocks him) it triggers ONLY the big
## sphere slam effect - no extra slam attack animation.
func _physics_fulk_dash(delta: float) -> void:
	_dash_left -= delta
	var dir: Vector3 = _dash_dir
	if dir.length() < 0.001:
		dir = _facing()
	dir = dir.normalized()
	var flat_dir: Vector3 = Vector3(dir.x, 0.0, dir.z)
	if flat_dir.length() > 0.01:
		flat_dir = flat_dir.normalized()
		_visual.rotation.y = atan2(-flat_dir.x, -flat_dir.z)
	# Actual 3D distance to the aim point. A flat-only remaining step froze
	# the dash in mid-air when looking straight down, so steer along the full
	# 3D vector toward the target and stop only when he really arrives.
	var to_target: Vector3 = _fulk_dash_target - global_position
	var rem: float = to_target.length()
	if rem > 0.001:
		dir = to_target / rem
		flat_dir = Vector3(dir.x, 0.0, dir.z)
		if flat_dir.length() > 0.01:
			flat_dir = flat_dir.normalized()
			_visual.rotation.y = atan2(-flat_dir.x, -flat_dir.z)
	var step: float = minf(fulk_dash_speed * delta, maxf(rem, 0.0))
	velocity = dir * (step / maxf(delta, 0.0001))
	var before: Vector3 = global_position
	move_and_slide()
	var moved: float = global_position.distance_to(before)
	var blocked: bool = moved < step * 0.55
	var rem_after: float = _fulk_dash_target.distance_to(global_position)
	if _dash_left <= 0.0 or blocked or rem_after <= 0.12:
		_dash_left = 0.0
		_fulk_dash = false
		velocity = Vector3.ZERO
		if _fulk != null:
			_fulk.stop_dash()
			_begin_fulk_slam_delay()
		return
	_drive_animation(fulk_dash_speed)


## Hulk slam beat: after the dash lands, wait `fulk_slam_delay` before the
## impact (WorldDamage + PvP hit + shockwave) fires. `_fulk_slam_wait > 0`
## holds the body still in `_physics_process`.
func _begin_fulk_slam_delay() -> void:
	velocity = Vector3.ZERO
	_fulk_slam_wait = maxf(fulk_slam_delay, 0.0)
	if _fulk_slam_wait <= 0.0:
		_fire_fulk_slam()


func _physics_fulk_slam_wait(delta: float) -> void:
	velocity = Vector3.ZERO
	if _pvp_dead or _stun_left > 0.0:
		_fulk_slam_wait = 0.0
		return
	_fulk_slam_wait -= delta
	if _fulk_slam_wait > 0.0:
		return
	_fire_fulk_slam()


func _fire_fulk_slam() -> void:
	_fulk_slam_wait = 0.0
	velocity = Vector3.ZERO
	if _fulk == null or _pvp_dead:
		return
	_fulk.ultimate_slam_effect()
	_charge_fulk_ult_slam()
	_net_fx("act", {"n": "fulk_ult_slam"})


## Fulk's charge ram (Q, v1.5, K'Sante-W style): rooted wind-up
## (`fulk_ram_windup`) then a straight dash along `_fulk_ram_dir` at
## `fulk_ram_speed` for `fulk_ram_dash_time`. The lane is 2*fulk_ram_radius
## wide; world geometry is smashed continuously via WorldDamage and the PvP hit
## is a piercing sweep ("fulk_ram"). Ends early when a wall stops him (or when
## he leaves the map bounds) and lands the smash right there.
func _physics_fulk_ram(delta: float) -> void:
	if _fulk == null:
		_fulk_ram_phase = 0
		return
	if _fulk_ram_phase == 1:
		# Wind-up: rooted, decelerate to a stop, gravity still applies.
		velocity.x = 0.0
		velocity.z = 0.0
		if not is_on_floor():
			velocity.y -= _gravity * delta
		move_and_slide()
		_drive_animation(0.0)
		_fulk_ram_left -= delta
		if _fulk_ram_left <= 0.0:
			_fulk_ram_phase = 2
			_fulk_ram_left = fulk_ram_dash_time
			_fulk_ram_world_t = 0.0
			_fulk_ram_action_id = 0
			velocity = Vector3(_fulk_ram_dir.x, 0.0, _fulk_ram_dir.z) * fulk_ram_speed
		return
	# Dash forward along the lane (y keeps gravity/floor contact).
	var vy: float = 0.0 if is_on_floor() else velocity.y - _gravity * delta
	velocity = Vector3(_fulk_ram_dir.x, 0.0, _fulk_ram_dir.z) * fulk_ram_speed + Vector3(0.0, vy, 0.0)
	var before: Vector3 = global_position
	move_and_slide()
	var moved: float = global_position.distance_to(before)
	var step: float = fulk_ram_speed * delta
	var blocked: bool = step > 0.0001 and moved < step * 0.55
	# World smash along the lane (throttled to ~15 Hz to keep net traffic low)
	# + piercing PvP sweep with the current segment.
	_fulk_ram_world_t -= delta
	if _fulk_ram_world_t <= 0.0:
		_fulk_ram_world_t = 0.07
		WorldDamage.hit(self, global_position + Vector3(0.0, 0.9, 0.0),
			fulk_ram_radius, fulk_ram_damage, "")
	if _fulk_ram_action_id <= 0:
		var gm := get_tree().get_first_node_in_group("game_mode")
		if gm != null and gm.has_method("next_action_id"):
			_fulk_ram_action_id = int(gm.call("next_action_id"))
	var gm_s := get_tree().get_first_node_in_group("game_mode")
	if gm_s != null and gm_s.has_method("local_sweep_hit"):
		gm_s.call("local_sweep_hit",
			before + Vector3(0.0, 0.9, 0.0),
			global_position + Vector3(0.0, 0.9, 0.0),
			fulk_ram_radius, fulk_ram_damage, "fulk_ram", _fulk_ram_action_id)
	_drive_animation(fulk_ram_speed)
	_fulk_ram_left -= delta
	if _fulk_ram_left <= 0.0 or blocked:
		_end_fulk_ram(blocked)


## Ends the charge ram: flush the PvP sweep, land the smash (immediately when he
## was blocked, at the natural end when the dash ran its full length) and
## release the body. `blocked` makes the rig smash right now (the rig ends on
## its own timer otherwise and calls the same _ram_hit once).
func _end_fulk_ram(blocked: bool) -> void:
	_fulk_ram_phase = 0
	_fulk_ram_left = 0.0
	if _fulk_ram_action_id > 0:
		var gm := get_tree().get_first_node_in_group("game_mode")
		if gm != null and gm.has_method("local_sweep_end"):
			gm.call("local_sweep_end", _fulk_ram_action_id)
		_fulk_ram_action_id = 0
	if blocked:
		if _fulk != null:
			_fulk.ram_impact_now()
		velocity = Vector3.ZERO
	else:
		velocity = Vector3.ZERO
	if _fulk != null:
		_fulk.stop_ram()


func _start_fulk_ram() -> bool:
	if _fulk == null or _fulk_ram_phase != 0 or _fulk_dash:
		return false
	if _stun_left > 0.0 or _pvp_dead or _ui_blocked:
		return false
	if fulk_ram_windup <= 0.0:
		return false
	var dir: Vector3 = aim_flat_direction(global_position + Vector3(0.0, 1.0, 0.0))
	if dir.length() < 0.01:
		dir = _facing()
	dir = dir.normalized()
	_fulk_ram_dir = dir
	_turn_visual_to(dir)
	if not _fulk.start_ram(dir, fulk_ram_windup, fulk_ram_dash_time):
		return false
	_fulk_ram_phase = 1
	_fulk_ram_left = fulk_ram_windup
	_fulk_ram_action_id = 0
	velocity = Vector3.ZERO
	# Damage guard window: wind-up + dash + a small network margin.
	var guard_t: float = fulk_ram_windup + fulk_ram_dash_time + 0.08
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("act"):
		gm.call("act", {"n": "fulk_ram", "t": guard_t})
	_net_fx("act", {"n": "fulk_ram", "d": _fx_vec(dir),
		"w": fulk_ram_windup, "t": fulk_ram_dash_time})
	return true


func _damage_and_kick(center: Vector3, radius: float, damage: float, dir: Vector3, weapon: String = "") -> void:
	WorldDamage.hit(self, center, radius, damage, weapon)
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		flat = _facing()
	flat = flat.normalized()
	for body in get_tree().get_nodes_in_group("kickable"):
		if body is Node3D and body.has_method("kick"):
			var off: Vector3 = (body as Node3D).global_position - center
			if Vector2(off.x, off.z).length() <= radius + 0.2 and absf(off.y) <= 1.5:
				body.kick(flat, 1.4)


## Kickable props (the basketball) get a nudge whenever Cyt walks into them.
## `desired` is the horizontal velocity we were trying to move with this frame:
## move_and_slide already zeroed `velocity` on the blocked axis by the time the
## ball collision is reported.
func _kick_contacts(desired: Vector3) -> void:
	var horizontal := Vector3(desired.x, 0.0, desired.z)
	if horizontal.length() < 0.4:
		return
	var dir := horizontal.normalized()
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var body := col.get_collider()
		if body == null or not body.is_in_group("kickable") or not body.has_method("kick"):
			continue
		# Only kick when we are actually walking into it (not brushed from behind).
		if col.get_normal().dot(-dir) < 0.2:
			continue
		body.kick(dir)


func _try_step_up(delta: float) -> bool:
	var motion := Vector3(velocity.x, 0.0, velocity.z) * delta
	if motion.length_squared() < 0.000001:
		return false
	var from := global_transform
	# Only when a plain horizontal move would be blocked.
	if not test_move(from, motion):
		return false
	var up := Vector3(0.0, step_height, 0.0)
	if test_move(from, up):
		return false
	var raised := from.translated(up)
	if test_move(raised, motion):
		return false
	var raised_fwd := raised.translated(motion)
	var col := KinematicCollision3D.new()
	# Drop back down: must hit a walkable floor within step_height.
	if not test_move(raised_fwd, -up, col):
		return false
	if col.get_normal().dot(Vector3.UP) < cos(floor_max_angle):
		return false
	var landed := raised_fwd.origin + col.get_travel()
	if landed.y - from.origin.y <= 0.005:
		return false
	global_position = landed
	velocity.y = 0.0
	return true


func _face_movement(wish: Vector3, delta: float) -> void:
	if _tank_on and _dustin_tank != null and is_instance_valid(_dustin_tank):
		# Tank: the hull turns toward the drive direction; the turret + Dustin's
		# head aim at the cursor in _tank_tick and must not be rotated here.
		if wish.length_squared() >= 0.01:
			var want_yaw: float = DustinTankScript.yaw_for_dir(wish)
			_tank_body_yaw = lerp_angle(_tank_body_yaw, want_yaw, 1.0 - exp(-maxf(turn_speed, 0.5) * delta))
			_dustin_tank.call("set_body_yaw", _tank_body_yaw)
		return
	if wish.length_squared() < 0.01:
		return
	# While a throw animation owns the body, keep the aimed facing locked so
	# steering doesn't rotate him away from the aim (and back on the next
	# attack) when the player spams attacks while moving/strafing.
	if _john != null and _john.is_throwing():
		return
	if _yoga != null and _yoga.is_throwing():
		return
	if _boatship != null and _boatship.is_throwing():
		return
	if _dustin != null and _dustin.is_casting():
		return
	if _banana != null and _banana.is_throwing():
		return
	# Body forward is -Z, so the yaw that points -Z along `wish`.
	var target_yaw := atan2(-wish.x, -wish.z)
	_visual.rotation.y = lerp_angle(_visual.rotation.y, target_yaw, 1.0 - exp(-turn_speed * delta))


func _drive_animation(speed: float) -> void:
	if _yoga != null:
		_yoga.set_speed(speed)
		return
	if _boatship != null:
		_boatship.set_speed(speed)
		return
	if _paksum != null:
		_paksum.set_speed(speed)
		return
	if _fulk != null:
		_fulk.set_speed(speed)
		return
	if _kaho != null:
		_kaho.set_speed(speed)
		return
	if _dustin != null:
		_dustin.set_speed(0.0 if _tank_on else speed)
		return
	if _banana != null:
		_banana.set_speed(speed)
		return
	if not _anim or _run_clip == "":
		return
	# The swing owns the skeleton until it finishes; see animation_finished.
	if _acting:
		return
	if speed < 0.15:
		if _has_idle:
			# Stand still in the generated upright pose instead of freezing the
			# run cycle mid-stride, which left him hunched forward.
			_anim.speed_scale = 1.0
			_play_clip(IDLE_CLIP)
		else:
			_anim.speed_scale = 0.0
		return
	_anim.speed_scale = clampf(speed / maxf(anim_reference_speed, 0.01), 0.5, 1.6)
	_play_clip(_run_clip)


func _play_clip(clip: String) -> void:
	if _anim.current_animation != clip or not _anim.is_playing():
		_anim.play(clip)


## Plays the hand-authored wheel slam. Public so a test driver can trigger it
## without faking input. See scripts/characters/attack_wheel.gd.
func play_attack() -> void:
	if _pvp_locked or _pvp_dead:
		return
	if _char_id == "john":
		if _john == null:
			return
		var throw_from: Vector3 = global_position + Vector3(0.0, 1.2, 0.0)
		var aim: Vector3 = aim_direction(throw_from)
		# Only re-aim when a new throw actually starts. Clicks that arrive
		# while the throw animation still plays are ignored, otherwise spamming
		# the attack kept snapping the facing to the cursor every click.
		# Normal attacks do not root the body: he can keep moving while the
		# throw animation plays.
		if _john.start_throw(aim):
			_turn_visual_to(aim)
			_net_fx("act", {"n": "john_throw", "d": _fx_vec(aim)})
		return
	if _char_id == "paksum":
		if _paksum != null and _paksum.start_attack():
			_net_fx("act", {"n": "paksum_attack"})
		return
	if _char_id == "fulk":
		if _fulk == null:
			return
		if bool(_fulk.in_ult) and not is_on_floor():
			# Hulk mode: the super-dash slam needs a jump first. On the ground
			# (or when the cursor has no solid target / the slam is cooling
			# down) the normal punch still works, and Q is always usable.
			_start_fulk_dash()
			if _fulk_dash:
				return
		if _fulk.start_attack():
			_net_fx("act", {"n": "fulk_attack"})
		return
	if _char_id == "yoga":
		if _yoga == null:
			return
		if bool(_yoga.in_ult):
			# In the ultimate the attack is the throw-up: two lobbed liquid
			# globs in front of him (near + far). No root, so he keeps
			# staggering around.
			_yoga_vomit_attack()
			return
		var throw_from: Vector3 = global_position + Vector3(0.0, 1.2, 0.0)
		var aim: Vector3 = aim_direction(throw_from)
		if _yoga.start_throw(aim):
			_turn_visual_to(aim)
			_net_fx("act", {"n": "yoga_throw", "d": _fx_vec(aim)})
		return
	if _char_id == "boatship":
		if _boatship == null:
			return
		if bool(_boatship.in_ult):
			# Ultimate: normal attack becomes the spinning slash with the
			# giant comb (no root, he can still strut around).
			_boatship_spin_attack()
			return
		# Normal attack: throw a comb at the cursor. Moving does not stop the
		# throw - the strut keeps playing the whole time.
		var throw_from: Vector3 = global_position + Vector3(0.0, 1.2, 0.0)
		var aim: Vector3 = aim_direction(throw_from)
		if _boatship.start_throw(aim):
			_turn_visual_to(aim)
			_net_fx("act", {"n": "boatship_throw", "d": _fx_vec(aim)})
		return
	if _char_id == "dustin":
		if _dustin == null or _tank_on:
			# In the tank, holding the attack button charges the cannon shot
			# (see _tank_tick) instead of casting the sky missile.
			return
		# Caster: point at a spot (cursor ray must hit something solid, same
		# rule as Fulk's super dash) and call a missile down on that spot.
		var hit: Dictionary = aim_hit()
		if hit.is_empty():
			return
		var target: Vector3 = hit["position"]
		if _dustin.start_point(target):
			_turn_visual_to(target - global_position)
			_net_fx("act", {"n": "dustin_cast", "p": _fx_vec(target)})
		return
	if _char_id == "banana":
		if _banana == null:
			return
		# Throws two bananas at the cursor: one from each hand, alternating
		# which hand leads the wind-up. Stealth is NOT tied to throwing —
		# inside the ult window R is recast manually (1.5 s invis, then 1 s
		# cooldown before the next recast).
		var throw_from: Vector3 = global_position + Vector3(0.0, 1.05, 0.0)
		var aim: Vector3 = aim_direction(throw_from)
		var side: String = _banana_next_side
		if _banana.start_throw(aim, side):
			_turn_visual_to(aim)
			_net_fx("act", {"n": "banana_throw", "d": _fx_vec(aim), "s": side})
			_banana_next_side = "Left" if side == "Right" else "Right"
		return
	if _char_id == "kaho":
		_kaho_command_attack()
		return
	if _char_id != "cyt":
		return
	# Two variants exist: one borrows the run cycle for the legs (so the swing
	# works while moving) and one holds the legs still (so a stationary character
	# does not jog in place while the arms wheel). Pick at the moment of the
	# swing and never mid-clip, otherwise the blend would pop.
	if _start_action(ATTACK_CLIP if _wants_run_legs() else ATTACK_STAND_CLIP, false):
		_show_cyt_slam_area()
		_land_slam()


## Red ground disc showing the wheel slam's hit area during its wind-up: a
## `slam_radius` disc centred `slam_center` (1 m in front of Cyt). Pure visual;
## removed when the shockwave lands (lifetime is the wind-up time, plus a
## finish in `_land_slam`).
func _show_cyt_slam_area() -> void:
	_finish_cyt_slam_area()
	_slam_area_indicator = AttackAreaIndicatorScript.spawn_following(self, self, slam_radius, 1.0, _visual, slam_hit_time)


func _finish_cyt_slam_area() -> void:
	if _slam_area_indicator != null and is_instance_valid(_slam_area_indicator):
		_slam_area_indicator.finish()
	_slam_area_indicator = null


## The wheel slam's shockwave: after `slam_hit_time` seconds, hit every
## destructible within `slam_radius` of the point in front of Cyt.
func _land_slam() -> void:
	await get_tree().create_timer(slam_hit_time).timeout
	_finish_cyt_slam_area()
	if not is_inside_tree():
		return
	var slam_center: Vector3 = global_position + _facing()
	WorldDamage.hit(self, slam_center, slam_radius, slam_damage, "cyt_slam")
	Sfx.play_at("sfx_cyt_slam_impact", slam_center, 0.0, 1.0, 7.0, 32.0)
	_net_fx("act", {"n": "cyt_slam"})
	# The wheel slam also punts any kickable (basketball) in reach.
	for body in get_tree().get_nodes_in_group("kickable"):
		if body.has_method("kick") and body is Node3D:
			var offset: Vector3 = (body as Node3D).global_position - slam_center
			if Vector2(offset.x, offset.z).length() <= slam_radius and absf(offset.y) <= 1.5:
				body.kick(_facing(), 1.4)


## Call the police: the gesture first, then the car drives in from behind Cyt
## along the direction Cyt is facing. See scripts/vehicles/police_car.gd.
func play_special() -> void:
	if _pvp_locked or _pvp_dead:
		return
	if not _skill_ready("q"):
		return
	if _char_id == "john":
		# Energy mode (v1.3): Q costs `john_energy_q` instead of its cooldown.
		if _john_use_energy and _john_energy < john_energy_q:
			return
		if _start_cross_shield():
			if _john_use_energy:
				_john_energy = maxf(0.0, _john_energy - john_energy_q)
				_begin_skill("q", 0.0, john_shield_duration)
			else:
				_begin_skill("q", john_shield_cooldown, john_shield_duration)
		return
	if _char_id == "paksum":
		if _start_paksum_dash():
			_begin_skill("q", paksum_dash_cooldown, 0.0)
		return
	if _char_id == "fulk":
		if _fulk == null:
			return
		# Energy mode (v1.5): the charge ram (Q) costs `fulk_energy_q` (45) and
		# also has a real cooldown (`fulk_q_cooldown`, 5 s) unlike John Ma.
		if _fulk_use_energy and _fulk_energy < fulk_energy_q:
			return
		if _start_fulk_ram():
			if _fulk_use_energy:
				_fulk_energy = maxf(0.0, _fulk_energy - fulk_energy_q)
			_begin_skill("q", fulk_q_cooldown, 0.0)
		return
	if _char_id == "yoga":
		if _yoga == null:
			return
		if bool(_yoga.start_drink()):
			_begin_skill("q", yoga_drink_cooldown, yoga_drink_duration)
			_root_for(float(YogaRig.DRINK_TIME))
			_drunk_left = yoga_drink_duration
			_drunk_wander_timer = 0.0
			_yoga.set_drunk(true)
			if _drunk_overlay != null:
				_drunk_overlay.set_active(true)
			_net_fx("act", {"n": "yoga_drink"})
			_net_fx("act", {"n": "yoga_drunk", "on": true})
		return
	if _char_id == "kaho":
		_kaho_command_special()
		return
	if _char_id == "boatship":
		if _boatship == null:
			return
		# Takes out the McDonald's cup and pours cola: the cup is raised and
		# tilted (rooted for SPILL_TIME), the puddles stay for 3 s.
		if bool(_boatship.start_spill()):
			_begin_skill("q", boatship_cola_cooldown, boatship_cola_duration)
			_root_for(float(BoatshipRig.SPILL_TIME))
			_net_fx("act", {"n": "boatship_spill"})
		return
	if _char_id == "dustin":
		# Q: raise the hand toward the sky and request a missile volley on the
		# cursor point. In a match the host picks the targets and answers with
		# fx "dustin_q_missiles"; offline we spawn the ring ourselves.
		if _dustin == null or _tank_on:
			return
		var aim_pos: Vector3 = aim_point()
		var origin: Vector3 = global_position
		var dir: Vector3 = aim_flat_direction(origin)
		if not bool(_dustin.call("start_signal")):
			return
		_turn_visual_to(dir)
		_begin_skill("q", dustin_q_cooldown, 0.0)
		_net_fx("act", {"n": "dustin_q"})
		var gm_d := get_tree().get_first_node_in_group("game_mode")
		if gm_d != null and gm_d.has_method("local_dustin_q") and bool(gm_d.call("is_active")):
			gm_d.call("local_dustin_q", origin, dir, aim_pos)
		else:
			_dustin_q_offline(aim_pos)
		return
	if _char_id == "banana":
		# Q: toss a banana peel toward the cursor (clamped to peel_range). In a
		# match the host owns the peel (fx "peel" / "peel_remove" / "peel_slip").
		if _banana == null:
			return
		var from: Vector3 = global_position
		var target_pos: Vector3 = aim_point()
		var flat: Vector3 = target_pos - from
		flat.y = 0.0
		if flat.length() < 0.25:
			flat = _facing() * 0.25
		var dist: float = flat.length()
		if dist > banana_peel_range:
			flat = flat / dist * banana_peel_range
		var land: Vector3 = from + flat
		land.y = 0.0
		var peel_dir: Vector3 = flat.normalized()
		if not bool(_banana.call("start_peel", peel_dir)):
			return
		_turn_visual_to(peel_dir)
		_begin_skill("q", banana_peel_cooldown, 0.0)
		_net_fx("act", {"n": "banana_peel", "d": _fx_vec(peel_dir)})
		var gm_b := get_tree().get_first_node_in_group("game_mode")
		if gm_b != null and gm_b.has_method("local_banana_peel") and bool(gm_b.call("is_active")):
			gm_b.call("local_banana_peel", land)
		else:
			_spawn_peel_visual(land, _local_peer_id(), banana_peel_lifetime)
		return
	if _char_id != "cyt":
		return
	var aim: Vector3 = aim_flat_direction(global_position)
	_turn_visual_to(aim)
	if _start_action(SPECIAL_CLIP):
		_begin_skill("q", cyt_special_cooldown, 0.0)
		# While his own ult domain is up, the special calls a second, random
		# police car on top of the cursor-aimed one.
		_call_police_car(aim, _domain_active())


## Cyt: right hand raised in front of the face, then an 8 s domain expansion.
## John: 10 s static ultimate (book, cross, halo) with flight and free throws.
func play_ult() -> void:
	if _pvp_locked or _pvp_dead:
		return
	if _char_id == "dustin":
		# R toggles the tank. Leaving works even while the R timers still hold
		# a value (the 40 s cooldown only starts once he is out).
		if _tank_on:
			_dustin_exit_tank(true)
			_dustin_tank_act(false)
			return
		if not _skill_ready("r"):
			return
		if _dustin_enter_tank():
			_dustin_tank_act(true)
		return
	if _char_id == "banana":
		# Inside the 10 s ult window R is a recast button instead of going
		# through the normal skill gate. Each recast gives banana_ult_invis
		# (1.5 s) of invisibility; after that ends, banana_ult_recast_cd
		# (1 s) must pass before the next recast.
		if _banana_ult_left > 0.0 or (_banana != null and bool(_banana.call("is_in_ult"))):
			if _banana_recast_left <= 0.0 and _banana_stealth_left <= 0.0:
				_banana_stealth_act()
			return
	if not _skill_ready("r"):
		return
	if _char_id == "john":
		# Energy mode (v1.3): R costs `john_energy_r` instead of its cooldown.
		if _john_use_energy and _john_energy < john_energy_r:
			return
		if _john != null and bool(_john.start_ult()):
			if _john_use_energy:
				_john_energy = maxf(0.0, _john_energy - john_energy_r)
				_begin_skill("r", 0.0, float(JohnRig.ULT_TIME))
			else:
				_begin_skill("r", john_ult_cooldown, float(JohnRig.ULT_TIME))
			_net_fx("act", {"n": "john_ult"})
		return
	if _char_id == "paksum":
		# v1.5: R = two AI Justsome clones (online: host-authoritative in
		# GameMode; offline / training: local clone visuals).
		var gm := get_tree().get_first_node_in_group("game_mode")
		var clone_dur: float = BalanceScript.num("paksum.clone_duration", 10.0)
		if gm != null and gm.has_method("local_paksum_clones") and bool(gm.call("is_active")):
			gm.call("local_paksum_clones")
			_begin_skill("r", paksum_ult_cooldown, clone_dur)
		elif _start_paksum_clones_offline():
			_begin_skill("r", paksum_ult_cooldown, clone_dur)
		return
	if _char_id == "fulk":
		# Energy mode (v1.5): R (Hulk mode) costs `fulk_energy_r` (30) AND
		# still has `fulk_ult_cooldown` (10 s, starting after the duration).
		if _fulk_use_energy and _fulk_energy < fulk_energy_r:
			return
		if _fulk != null and bool(_fulk.start_ult()):
			if _fulk_use_energy:
				_fulk_energy = maxf(0.0, _fulk_energy - fulk_energy_r)
			_begin_skill("r", fulk_ult_cooldown, float(FulkRig.ULT_TIME))
			_net_fx("act", {"n": "fulk_ult"})
		return
	if _char_id == "yoga":
		if _yoga == null:
			return
		if bool(_yoga.start_ult(yoga_ult_duration)):
			_begin_skill("r", yoga_ult_cooldown, yoga_ult_duration)
			_yoga_ult_left = yoga_ult_duration
			_yoga_vomit_cd = 0.0
			# The ultimate also makes him drunk: same random stagger movement
			# and the same screen filter as the special, for the whole window.
			_drunk_left = yoga_ult_duration
			_drunk_wander_timer = 0.0
			_yoga.set_drunk(true)
			if _drunk_overlay != null:
				_drunk_overlay.set_active(true)
			_net_fx("act", {"n": "yoga_ult", "t": yoga_ult_duration})
			_net_fx("act", {"n": "yoga_drunk", "on": true})
		return
	if _char_id == "kaho":
		_kaho_command_ult()
		return
	if _char_id == "boatship":
		if _boatship == null:
			return
		# Ultimate: the giant comb comes out and normal attack turns into a
		# spinning slash for `boatship_ult_duration` seconds.
		if bool(_boatship.start_ult()):
			_begin_skill("r", boatship_ult_cooldown, boatship_ult_duration)
			_boat_ult_left = boatship_ult_duration
			_boat_spin_cd = 0.0
			_net_fx("act", {"n": "boatship_ult"})
		return
	if _char_id == "banana":
		if _banana == null:
			return
		if _banana_ult_left > 0.0 or bool(_banana.call("is_in_ult")):
			return
		# Sassy stealth ult: 10 s window + x1.3 attack speed (banana_rig) and
		# 1.5 s of invisibility on activation (the host answers with
		# fx "invis" {"id","t"} so other clients hide us). The blue filter
		# only covers that invisibility window; the recast timer is shown at
		# the middle of the screen by _banana_tick.
		_banana.call("start_ult")
		_begin_skill("r", banana_ult_cooldown, banana_ult_duration)
		_banana_ult_left = banana_ult_duration
		_net_fx("act", {"n": "banana_ult"})
		_banana_stealth_act()
		return
	if _char_id != "cyt":
		return
	# A dome is already up: the spawn would be refused, so don't start the
	# action, the skill timers or the cooldown either. Gate before
	# _start_action so no pose / net fx fires, and only begin the skill when
	# _spawn_domain() really created a dome.
	if not is_inside_tree() or get_tree().get_nodes_in_group("domain_zone").size() > 0:
		return
	if _start_action(ULT_CLIP, false):
		if _spawn_domain():
			_begin_skill("r", cyt_ult_cooldown, domain_duration)


## Roots the body until `seconds` pass (or the character is switched). Used by
## the rig-driven characters, whose attacks do not go through an AnimationPlayer
## clip that could report `animation_finished`.
func _root_for(seconds: float) -> void:
	_acting = true
	_action_rooted = true
	_root_seq += 1
	var seq := _root_seq
	await get_tree().create_timer(seconds).timeout
	if not is_inside_tree():
		return
	if seq == _root_seq:
		_acting = false


func _start_cross_shield() -> bool:
	if _shield != null and is_instance_valid(_shield):
		return false
	var shield: Node3D = CrossShieldScript.new()
	shield.duration = john_shield_duration
	shield.radius = john_shield_radius
	shield.holder = self
	get_parent().add_child(shield)
	shield.global_position = global_position
	_shield = shield
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_shield_started"):
		gm.call("local_shield_started", john_shield_duration, int(shield.cross_count))
	_net_fx("shield", {"t": john_shield_duration, "r": john_shield_radius, "n": int(shield.cross_count)})
	return true


func _start_paksum_dash() -> bool:
	if _paksum == null or bool(_paksum.dashing):
		return false
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish := Vector3(input_dir.x, 0.0, input_dir.y).rotated(Vector3.UP, _yaw)
	var dir: Vector3 = wish.normalized() if wish.length() > 0.01 else _facing()
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = Vector3.FORWARD
	_dash_dir = dir.normalized()
	_dash_side = Vector3(-_dash_dir.z, 0.0, _dash_dir.x)
	# While ZONE is active the special becomes the enhanced snake strafe.
	var enhanced: bool = _paksum_ult and bool(_paksum.in_ult)
	_dash_strafe = enhanced
	_dash_left = paksum_strafe_time if enhanced else paksum_dash_time
	_paksum.start_dash(_dash_left)
	if enhanced:
		# ZONE strafe: the contact damage follows Paksum, so the disc does too.
		AttackAreaIndicatorScript.spawn_following(self, self, paksum_ult_hit_radius, 0.0, _visual, _dash_left)
	_net_fx("act", {"n": "paksum_dash", "t": _dash_left, "s": enhanced, "r": paksum_ult_hit_radius})
	return true


func _start_paksum_clones_offline() -> bool:
	if _paksum == null:
		return false
	# No match running (training / solo): Justsome's R is the two distraction
	# clones only — there is no ZONE buff any more.
	var clones: Array = _paksum.call("spawn_offline_clones", self)
	return not clones.is_empty()


## Pays for one Hulk-ult slam: in energy mode it deducts `fulk_ult_slam_energy`
## (no cooldown), otherwise it starts the short `fulk_ult_slam_cooldown`.
func _charge_fulk_ult_slam() -> void:
	if _fulk_use_energy:
		_fulk_energy = maxf(0.0, _fulk_energy - fulk_ult_slam_energy)
		_fulk_ult_slam_cd = 0.0
	else:
		_fulk_ult_slam_cd = fulk_ult_slam_cooldown


## Fulk's Hulk-mode attack: dash toward the world point under the cursor, but
## only while airborne (so he has to jump first) and only when the cursor
## actually rests on something solid ("if cursor didn't touch ground or stuff,
## he can't slam"). The dash ends in a big slam; the ult stays active.
func _start_fulk_dash() -> void:
	if _fulk == null or _fulk_dash:
		return
	# Between two Hulk-ult slams: in energy mode each slam is paid from the
	# energy bar (no cooldown); otherwise the short cooldown still gates it.
	if _fulk_use_energy:
		if _fulk_energy < fulk_ult_slam_energy:
			return
	elif _fulk_ult_slam_cd > 0.0:
		return
	# The Hulk dash is airborne-only: jumping first is the constraint that stops
	# him from spamming slams on the ground.
	if is_on_floor():
		return
	# The camera draws a ray through the cursor/crosshair; the dash only works
	# when that ray actually touches the ground (or any other solid). Fulk
	# shoots himself straight at the hit point (full 3D direction), then slams
	# on arrival.
	var hit: Dictionary = aim_hit()
	if hit.is_empty():
		return
	var target: Vector3 = hit["position"]
	var from: Vector3 = global_position + Vector3(0.0, 0.9, 0.0)
	var to: Vector3 = target - from
	var dist: float = to.length()
	if dist < 0.05:
		# Aiming at his own feet: slam right here (after the short beat); the
		# ult stays active.
		_dash_dir = _facing()
		_begin_fulk_slam_delay()
		return
	_dash_dir = to / dist
	_fulk_dash_target = target
	var flat_aim: Vector3 = Vector3(_dash_dir.x, 0.0, _dash_dir.z)
	if flat_aim.length() > 0.01:
		_visual.rotation.y = atan2(-flat_aim.x, -flat_aim.z)
	var t: float = clampf(dist / maxf(fulk_dash_speed, 0.1), fulk_dash_min_time, fulk_dash_max_time)
	_dash_left = t
	_fulk_dash = true
	# The big slam disc is painted at the landing point, not on the flying body.
	_fulk.start_dash(t, target, true)
	_net_fx("act", {"n": "fulk_dash", "t": t, "p": _fx_vec(target)})


## Spawns the Cyt ult dome. Returns false when it was refused (not in the tree
## or another dome is still active) so the caller only starts the skill timers
## when a dome really exists.
func _spawn_domain() -> bool:
	if not is_inside_tree():
		return false
	if get_tree().get_nodes_in_group("domain_zone").size() > 0:
		return false
	var dome := DomainExpansionScript.new()
	dome.radius = domain_radius
	dome.duration = domain_duration
	# The host hit pipeline lets Cyt's own attacks through his domain wall, so
	# the dome records who owns it (PvP peer id when a match is running, else 0).
	var oid: int = 0
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("is_active") and bool(gm.call("is_active")):
		oid = int(gm.call("get_local_id"))
	dome.set_meta("owner_id", oid)
	get_parent().add_child(dome)
	dome.global_position = Vector3(global_position.x, 0.0, global_position.z)
	_domain = dome
	_net_fx("domain", {"p": _fx_vec(Vector3(global_position.x, 0.0, global_position.z)), "r": domain_radius, "t": domain_duration})
	return true


## True while Cyt's own ult domain is still on the field. The dome frees itself
## after `domain_duration`, which invalidates the stored reference.
func _domain_active() -> bool:
	return _domain != null and is_instance_valid(_domain) and _domain.is_inside_tree() and _domain.is_in_group("domain_zone")


## Public helper for the skill HUD / probes: Cyt's own ult domain is up.
func cyt_ult_active() -> bool:
	return _domain_active()


## Seconds left before Fulk's next Hulk-ult slam is allowed.
func fulk_ult_slam_cd_left() -> float:
	return _fulk_ult_slam_cd


func _start_action(clip: String, root: bool = true) -> bool:
	if _anim == null or _acting or not _anim.has_animation(clip):
		return false
	_acting = true
	_action_rooted = root
	_action_clip = clip
	_anim.speed_scale = 1.0
	_anim.play(clip)
	var clip_fx: Dictionary = {"n": "cyt_clip", "c": clip}
	if clip == ATTACK_CLIP or clip == ATTACK_STAND_CLIP:
		# Let remote clients show the same red wheel-slam area disc during the wind-up.
		clip_fx["r"] = slam_radius
		clip_fx["t"] = slam_hit_time
	_net_fx("act", clip_fx)
	return true


## True when the player is actually asking to move. Read from the input map, not
## from velocity: a shove or a slide should not start the legs running.
func _wants_run_legs() -> bool:
	var dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	return dir.length() > 0.1


func _on_animation_finished(anim_name: StringName) -> void:
	if String(anim_name) == _action_clip:
		_acting = false
		_action_clip = ""


func _call_police_car(direction: Vector3 = Vector3.ZERO, twin: bool = false) -> void:
	# Horizontal aim toward the cursor, captured when the special is cast.
	var facing: Vector3 = direction
	if facing.length() < 0.01:
		facing = _facing()
	facing.y = 0.0
	facing = facing.normalized()
	# Cyt's ult: a second car is called with the special. Its heading is random
	# (never the aimed car's heading) and it starts on the dome boundary -
	# `cyt_ult_twin_car_start_scale` of the dome radius, 1.0 = the boundary - so
	# it drives straight through the dome centre. Both decisions are taken now
	# (cast time) and replicated below via the per-car fx event.
	var second_dir: Vector3 = Vector3.ZERO
	var second_start: Vector3 = Vector3.ZERO
	if twin and _domain_active():
		var dome_pos: Vector3 = _domain.global_position
		var dome_r: float = maxf(float(_domain.get("radius")), 0.5)
		var min_turn: float = clampf(deg_to_rad(cyt_ult_twin_car_min_angle_deg), 0.0, PI)
		var turn: float = randf_range(min_turn, TAU - min_turn)
		second_dir = facing.rotated(Vector3.UP, turn).normalized()
		var start_dist: float = dome_r * clampf(cyt_ult_twin_car_start_scale, 0.0, 1.0)
		var start: Vector3 = dome_pos - second_dir * start_dist
		second_start = Vector3(start.x, global_position.y, start.z)
	await get_tree().create_timer(car_spawn_delay).timeout
	if not is_inside_tree():
		return
	_spawn_police_car(global_position - facing * car_spawn_distance, facing)
	if second_dir != Vector3.ZERO:
		_spawn_police_car(second_start, second_dir)


## Spawns one police car at `world_pos`, launches it along `heading` (each car
## takes its own sweep action id in launch(), so two cars hit separately and
## both use the shared "police_car" PvP row) and sends the cosmetic copy to the
## other peers.
func _spawn_police_car(world_pos: Vector3, heading: Vector3) -> void:
	var car := PoliceCarScene.instantiate() as Node3D
	if car == null:
		return
	get_parent().add_child(car)
	car.global_position = world_pos
	if car.has_method("launch"):
		car.launch(heading)
	_net_fx("car", {"p": _fx_vec(car.global_position), "d": _fx_vec(heading)})


## The direction the character model is pointing, in world space.
func _facing() -> Vector3:
	return -_visual.global_basis.z


# --- targeting (cursor aim) ---------------------------------------------------
# Attacks and aimed abilities use these helpers so they follow roughly where
# the cursor is (the screen centre while the mouse is captured).

## Result of the cursor ray (empty Dictionary when the cursor hits nothing).
func aim_hit(max_distance: float = 60.0) -> Dictionary:
	var viewport := get_viewport()
	var cam := viewport.get_camera_3d()
	if cam == null:
		return {}
	var screen_pos: Vector2 = viewport.get_mouse_position()
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		screen_pos = viewport.get_visible_rect().size * 0.5
	var origin: Vector3 = cam.project_ray_origin(screen_pos)
	var normal: Vector3 = cam.project_ray_normal(screen_pos)
	var end: Vector3 = origin + normal * max_distance
	var space := get_world_3d().direct_space_state
	if space == null:
		return {}
	var query := PhysicsRayQueryParameters3D.create(origin, end)
	query.exclude = [get_rid()]
	query.collide_with_areas = false
	return space.intersect_ray(query)


## World point under the cursor: casts a ray from the active camera through the
## cursor position and returns the first solid hit, or a far point along the
## ray when it hits nothing.
func aim_point(max_distance: float = 60.0) -> Vector3:
	var hit: Dictionary = aim_hit(max_distance)
	if not hit.is_empty():
		return hit["position"]
	var viewport := get_viewport()
	var cam := viewport.get_camera_3d()
	if cam == null:
		return global_position + _facing() * max_distance * 0.25
	var screen_pos: Vector2 = viewport.get_mouse_position()
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		screen_pos = viewport.get_visible_rect().size * 0.5
	return cam.project_ray_origin(screen_pos) + cam.project_ray_normal(screen_pos) * max_distance


## Unit direction from `from` (world) toward the cursor's world point.
func aim_direction(from: Vector3, max_distance: float = 60.0) -> Vector3:
	var d: Vector3 = aim_point(max_distance) - from
	if d.length() < 0.05:
		return _facing()
	return d.normalized()


## Same, flattened to XZ for ground effects (e.g. the police car).
func aim_flat_direction(from: Vector3, max_distance: float = 60.0) -> Vector3:
	var d: Vector3 = aim_point(max_distance) - from
	d.y = 0.0
	if d.length() < 0.05:
		return _facing()
	return d.normalized()


## Turn the body toward a horizontal direction so attacks read as aimed.
func _turn_visual_to(dir: Vector3) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() > 0.01:
		_visual.rotation.y = atan2(-flat.x, -flat.z)


## Builds the clips that have no authored asset yet - the stand-in idle, the
## wheel slam and the two gestures - into one "generated" library.
func _build_generated_clips() -> void:
	var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		push_warning("Player: no Skeleton3D, cannot build generated clips.")
		return
	var source_lib := _anim.get_animation_library("")
	if source_lib == null or not source_lib.has_animation(_run_clip):
		push_warning("Player: run clip is not in the default animation library.")
		return
	var source: Animation = source_lib.get_animation(_run_clip)

	var lib := AnimationLibrary.new()
	if use_generated_idle:
		lib.add_animation("Idle", IdlePoseBuilder.build(skeleton, source))
		_has_idle = true
	lib.add_animation("AttackWheel", AttackWheelBuilder.build(skeleton, source, true))
	lib.add_animation("AttackWheelStand", AttackWheelBuilder.build(skeleton, source, false))
	lib.add_animation("SpecialCall", GesturePoseBuilder.build_special(skeleton, source))
	lib.add_animation("UltDomain", GesturePoseBuilder.build_ult(skeleton, source))
	_anim.add_animation_library("generated", lib)


func _apply_camera_rotation() -> void:
	_pivot.rotation = Vector3(_pitch, _yaw, 0.0)


func _resolve_clip() -> String:
	# Prefer a run cycle, otherwise take whatever the file shipped with.
	var fallback := ""
	for lib_name in _anim.get_animation_library_list():
		var lib := _anim.get_animation_library(lib_name)
		for clip in lib.get_animation_list():
			if clip.to_lower().contains("run"):
				return clip
			if fallback == "":
				fallback = clip
	return fallback


# --- skill cooldowns + HUD ---------------------------------------------------

func _skill_key(kind: String) -> String:
	return "%s_%s" % [_char_id, kind]


func _skill_ready(kind: String) -> bool:
	var k: String = _skill_key(kind)
	return float(_skill_cd.get(k, 0.0)) <= 0.0 and float(_skill_dur.get(k, 0.0)) <= 0.0


## Starts a skill's timer bookkeeping. A skill with a duration starts its
## cooldown only when the duration runs out.
func _begin_skill(kind: String, cooldown: float, duration: float) -> void:
	# v2.0 solo campaign: Quick Cooldowns passive shortens Q / R cooldowns.
	cooldown *= _campaign_cooldown_mult()
	var k: String = _skill_key(kind)
	_skill_total[k] = maxf(cooldown, 0.0)
	_skill_dur_total[k] = maxf(duration, 0.0)
	_skill_dur[k] = maxf(duration, 0.0)
	_skill_cd[k] = 0.0 if duration > 0.0 else maxf(cooldown, 0.0)


func _tick_skills(delta: float) -> void:
	for k in _skill_dur.keys():
		var d: float = float(_skill_dur[k])
		if d > 0.0:
			d = maxf(0.0, d - delta)
			_skill_dur[k] = d
			if d <= 0.0:
				_skill_cd[k] = float(_skill_total.get(k, 0.0))
	var notify_ready := false
	for k in _skill_cd.keys():
		var c: float = float(_skill_cd[k])
		if c > 0.0:
			_skill_cd[k] = maxf(0.0, c - delta)
			if c <= delta and (k == _skill_key("q") or k == _skill_key("r")):
				notify_ready = true
	if notify_ready and not _pvp_dead and not _pvp_locked:
		Sfx.play_ui("sfx_skill_ready", -4.0)
	if _kaho_attack_cd > 0.0:
		_kaho_attack_cd = maxf(0.0, _kaho_attack_cd - delta)
	_update_skill_hud()


func _update_skill_hud() -> void:
	if _skill_hud == null:
		return
	var qk: String = "%s_q" % _char_id
	var rk: String = "%s_r" % _char_id
	var q_enabled: bool = true
	var r_enabled: bool = true
	if _char_id == "kaho":
		q_enabled = _kaho_robots.size() > 0
		r_enabled = _kaho_robots.size() < kaho_robot_max
	# John Ma's energy mode (v1.3): the slots dim when he can't afford them, and
	# the energy bar itself is driven through SkillHud.update_energy (the HUD
	# exposes it via ui-settings' task-28; guarded so older HUDs still work).
	if _char_id == "john" and _john_use_energy:
		q_enabled = q_enabled and _john_energy >= john_energy_q
		r_enabled = r_enabled and _john_energy >= john_energy_r
	# Fulk's energy mode (v1.5): same treatment — slots dim when unaffordable.
	var fulk_in_ult: bool = _char_id == "fulk" and _fulk != null and bool(_fulk.in_ult)
	if _char_id == "fulk" and _fulk_use_energy:
		q_enabled = q_enabled and _fulk_energy >= fulk_energy_q
		r_enabled = r_enabled and _fulk_energy >= (fulk_ult_slam_energy if fulk_in_ult else fulk_energy_r)
	if _char_id == "dustin" and _tank_on:
		# In the tank Q is disabled (charge/fire instead) and R (eject) is ready.
		q_enabled = false
		r_enabled = true
	if _char_id == "banana" and (_banana_ult_left > 0.0 or (_banana != null and bool(_banana.call("is_in_ult")))):
		# Inside the ult window R is the recast button: dim it until the
		# invisibility window and the 1 s recast cooldown have passed.
		r_enabled = _banana_recast_left <= 0.0 and _banana_stealth_left <= 0.0
	_skill_hud.update_slots(
		float(_skill_cd.get(qk, 0.0)), float(_skill_total.get(qk, 0.0)),
		float(_skill_dur.get(qk, 0.0)), float(_skill_dur_total.get(qk, 0.0)), q_enabled,
		float(_skill_cd.get(rk, 0.0)), float(_skill_total.get(rk, 0.0)),
		float(_skill_dur.get(rk, 0.0)), float(_skill_dur_total.get(rk, 0.0)), r_enabled,
	)
	if _skill_hud.has_method("update_energy"):
		var energy_enabled: bool = _char_id == "john" and _john_use_energy
		var energy_value: float = _john_energy if _char_id == "john" else 0.0
		var energy_max: float = john_energy_max
		var q_cost: float = john_energy_q
		var r_cost: float = john_energy_r
		var r_cost_extra: float = -1.0
		if _char_id == "fulk" and _fulk_use_energy:
			energy_enabled = true
			energy_value = _fulk_energy
			energy_max = fulk_energy_max
			q_cost = fulk_energy_q
			# v1.5.2: outside the ult R shows "30/15" (enter 30 + slam 15);
			# inside the ult it is just the next slam's "15".
			if fulk_in_ult:
				r_cost = fulk_ult_slam_energy
			else:
				r_cost = fulk_energy_r
				r_cost_extra = fulk_ult_slam_energy
		if _char_id == "dustin" and _tank_on:
			# Reuse the bar as the tank's health while riding it (v1.4).
			energy_enabled = true
			energy_value = _tank_hp
			energy_max = tank_max_hp()
			q_cost = 0.0
			r_cost = 0.0
		_skill_hud.call("update_energy", energy_enabled, energy_value, energy_max, q_cost, r_cost, r_cost_extra)
	if _skill_hud.has_method("update_charge"):
		var charge_on: bool = _char_id == "dustin" and _tank_on
		_skill_hud.call("update_charge", charge_on, _tank_charge)


# --- Kaho: spider-bot summons ------------------------------------------------

func _clear_kaho_robots() -> void:
	for bot in _kaho_robots:
		if is_instance_valid(bot):
			bot.queue_free()
	_kaho_robots.clear()
	_kaho_trail.clear()


func _update_kaho_trail() -> void:
	if _char_id != "kaho":
		return
	var p: Vector3 = global_position
	if _kaho_trail.is_empty():
		_kaho_trail.append(p)
		return
	var last: Vector3 = _kaho_trail[_kaho_trail.size() - 1]
	if Vector2(p.x - last.x, p.z - last.z).length() >= KAHO_TRAIL_STEP:
		_kaho_trail.append(p)
		while _kaho_trail.size() > KAHO_TRAIL_MAX:
			_kaho_trail.pop_front()


## Point on the walked trail that lies `back` metres behind the player.
func kaho_trail_point(back: float) -> Vector3:
	var head: Vector3 = global_position
	if _kaho_trail.is_empty():
		return head - _facing() * back
	var newest: Vector3 = _kaho_trail[_kaho_trail.size() - 1]
	var d: float = Vector2(head.x - newest.x, head.z - newest.z).length()
	if back <= d:
		return head.lerp(newest, back / maxf(d, 0.0001))
	var acc: float = d
	var cur: Vector3 = newest
	for i in range(_kaho_trail.size() - 2, -1, -1):
		var a: Vector3 = _kaho_trail[i]
		var seg: float = Vector2(cur.x - a.x, cur.z - a.z).length()
		if acc + seg >= back:
			return cur.lerp(a, (back - acc) / maxf(seg, 0.0001))
		acc += seg
		cur = a
	# Trail too short: extend from the oldest point, or straight behind him.
	var dir: Vector3 = Vector3.ZERO
	if _kaho_trail.size() >= 2:
		dir = _kaho_trail[0] - _kaho_trail[1]
		dir.y = 0.0
	if dir.length() < 0.01:
		dir = -_facing()
	dir.y = 0.0
	dir = dir.normalized()
	return _kaho_trail[0] + dir * (back - acc)


func _spawn_kaho_robot() -> bool:
	if _kaho_robots.size() >= kaho_robot_max:
		return false
	var bot: Node3D = SpiderBotScene.instantiate() as Node3D
	if bot == null:
		return false
	get_parent().add_child(bot)
	var slot_index: int = _kaho_robots.size()
	bot.call("setup", self, slot_index)
	var pos: Vector3 = kaho_trail_point(float(bot.call("current_slot_distance")))
	pos.y = global_position.y
	bot.global_position = pos
	Sfx.play_at("sfx_kaho_boot", pos + Vector3(0.0, 0.4, 0.0), -2.0, 1.0, 7.0, 30.0)
	if bot.has_signal("finished"):
		bot.connect("finished", Callable(self, "_on_kaho_robot_finished"))
	_kaho_robots.append(bot)
	return true


func _on_kaho_robot_finished(bot: Node3D) -> void:
	_kaho_robots.erase(bot)
	_reindex_kaho_robots()
	_update_skill_hud()


func _reindex_kaho_robots() -> void:
	for i in _kaho_robots.size():
		var bot = _kaho_robots[i]
		if is_instance_valid(bot):
			bot.set("slot", i)
			bot.set("slot_distance", 1.35 + 1.35 * float(i))


## Kaho's normal attack: every robot fires one laser beam toward the cursor
## in 3D (the beam follows the aim point's height, so it can shoot up/down
## like John's cross throw). No root: Kaho keeps moving.
## Gated by `kaho_attack_cooldown` so holding the button cannot spam beams.
func _kaho_command_attack() -> void:
	if _kaho_robots.is_empty():
		return
	if _kaho_attack_cd > 0.0:
		return
	if _kaho == null or not bool((_kaho as Node3D).call("start_command", float(KahoRig.ATTACK_TIME))):
		return
	_kaho_attack_cd = kaho_attack_cooldown
	_net_fx("act", {"n": "kaho_command", "t": float(KahoRig.ATTACK_TIME)})
	for bot in _kaho_robots:
		if is_instance_valid(bot) and bool(bot.get("alive")):
			var bot_pos: Vector3 = (bot as Node3D).global_position
			var dir: Vector3 = aim_direction(bot_pos + Vector3(0.0, 0.42, 0.0))
			(bot as Node3D).call("shoot_beam", dir)


## Kaho's special: the newest robot dashes toward the cursor and explodes.
func _kaho_command_special() -> void:
	if _kaho_robots.is_empty():
		return
	var bot: Node3D = null
	for i in range(_kaho_robots.size() - 1, -1, -1):
		var cand: Node3D = _kaho_robots[i] as Node3D
		if cand != null and bool(cand.get("alive")) and not bool(cand.get("dashing")):
			bot = cand
			break
	if bot == null:
		return
	var dir: Vector3 = aim_flat_direction(bot.global_position)
	if bool(bot.call("start_explode_dash", dir)):
		if _kaho != null and bool((_kaho as Node3D).call("start_command", float(KahoRig.COMMAND_TIME))):
			_root_for(float(KahoRig.COMMAND_TIME))
			_net_fx("act", {"n": "kaho_command", "t": float(KahoRig.COMMAND_TIME)})


## Kaho's ultimate: summon one more robot (up to `kaho_robot_max`).
func _kaho_command_ult() -> void:
	if not _skill_ready("r"):
		return
	if _spawn_kaho_robot():
		_begin_skill("r", kaho_robot_cooldown, 0.0)
		if _kaho != null and bool((_kaho as Node3D).call("start_command", float(KahoRig.COMMAND_TIME))):
			_root_for(float(KahoRig.COMMAND_TIME))
			_net_fx("act", {"n": "kaho_command", "t": float(KahoRig.COMMAND_TIME)})
		_update_skill_hud()


func kaho_fire_laser(origin: Vector3, dir: Vector3) -> void:
	var laser: Node3D = KahoLaserScene.instantiate() as Node3D
	if laser == null:
		return
	get_parent().add_child(laser)
	laser.global_position = origin
	laser.set("damage", kaho_laser_damage)
	laser.call("launch", dir)
	_net_fx("laser", {"p": _fx_vec(origin), "d": _fx_vec(dir)})


## Shared sphere mesh for robot explosion flashes (built once, not per boom).
static var _kaho_boom_mesh: SphereMesh = null

## Expanding sphere flash for a robot explosion.
func kaho_boom(center: Vector3, radius: float) -> void:
	Sfx.play_at("sfx_kaho_boom", center, 0.0, 1.0, 8.0, 34.0)
	var mi := MeshInstance3D.new()
	if _kaho_boom_mesh == null:
		_kaho_boom_mesh = SphereMesh.new()
		_kaho_boom_mesh.radius = 0.5
		_kaho_boom_mesh.height = 1.0
		_kaho_boom_mesh.radial_segments = 16
		_kaho_boom_mesh.rings = 8
	mi.mesh = _kaho_boom_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.62, 0.20, 0.75)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	get_parent().add_child(mi)
	mi.global_position = center
	var s: float = maxf(radius / 0.5, 0.2)
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(s, s, s), 0.22).from(Vector3(0.2, 0.2, 0.2)).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.28).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(mi.queue_free)


# --- cosmetic multiplayer mirroring ------------------------------------------

## Tell the other players what we just did so their clients can play the same
## visual (throw animation, flying cross, shield ring, domain, puddle...).
## No-op in single-player: NetGame is absent or the room is not started.
func _net_fx(fx_kind: String, fx_data: Dictionary = {}) -> void:
	if not is_inside_tree():
		return
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng != null and ng.has_method("broadcast_fx"):
		ng.call("broadcast_fx", fx_kind, fx_data)


static func _fx_vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


# --- PvP hooks (called by scripts/net/game_mode.gd) -------------------------

## Freeze the local player while a full-screen menu (pause / settings /
## controls) is open: no movement, no mouse-look, no attacks or skills.
## Unlike pvp_set_controls_locked this is owned by the pause menu, not by
## game_mode, so the two never clobber each other.
func set_input_blocked(blocked: bool) -> void:
	_ui_blocked = blocked


## Locks movement and abilities (countdown / dead / match end) while still
## allowing mouse-look.
func pvp_set_controls_locked(locked: bool) -> void:
	_pvp_locked = locked


## Loading barrier: keep the body hidden until the host has placed us at our
## assigned spawn (the scene's default spawn must never be shown).
func pvp_set_spawn_pending(pending: bool) -> void:
	_pvp_spawn_pending = pending
	if _visual != null:
		_visual.visible = not (pending or _pvp_dead)


## Dead state: hide the model; input is blocked while dead.
func pvp_set_dead(dead: bool) -> void:
	_pvp_dead = dead
	if _visual != null:
		_visual.visible = not (dead or _pvp_spawn_pending)
	if dead:
		velocity = Vector3.ZERO
		_end_pvp_follow()
		if _tank_on:
			_tank_reset()
		if _banana_ult_left > 0.0 or _banana_stealth_left > 0.0:
			_banana_ult_left = 0.0
			_banana_stealth_left = 0.0
			_banana_recast_left = 0.0
			if _banana != null and bool(_banana.call("is_in_ult")):
				_banana.call("stop_ult")
			if _banana_overlay != null:
				_banana_overlay.call("set_active", false)
				_banana_overlay.call("set_recast", false, 0.0, banana_ult_invis + banana_ult_recast_cd, false)
			_set_ghost(false)


## Respawn at `pos` with a clean state. Also ends the spawn-pending hold: the
## host's spawn row is authoritative, so the body is shown from here on.
func pvp_respawn(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_pvp_dead = false
	_pvp_locked = false
	_pvp_spawn_pending = false
	_stun_left = 0.0
	_end_pvp_follow()
	if _visual != null:
		_visual.visible = true
	_apply_camera_rotation()


## Spectate camera: point the player's camera at `target` from `eye` (used while
## dead or after the match ended). Pass the player position as `eye`? no:
## GameMode calls this every frame with world positions.
func pvp_camera_follow(eye: Vector3, target: Vector3) -> void:
	_pvp_follow = true
	_pvp_follow_eye = eye
	_pvp_follow_target = target


## Leave the spectate/follow camera and give the normal view back. The follow
## camera writes the Camera3D's *global* transform (look_at_from_position); the
## camera is normally a child of the spring arm with an identity local
## transform, so that local transform has to be restored or the view stays
## twisted after respawn (mouse-look rotates only the pivot and the stale
## camera local rotation rides on top of it).
func _end_pvp_follow() -> void:
	_pvp_follow = false
	if _camera != null:
		_camera.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, _spring.spring_length))
		_camera.h_offset = 0.0
		_camera.v_offset = 0.0


## Kaho starts every PvP match with one robot.
func pvp_grant_kaho_robot() -> void:
	if _char_id == "kaho" and _kaho_robots.is_empty():
		_spawn_kaho_robot()
		_reindex_kaho_robots()
		_update_skill_hud()


## True in a live multiplayer session (net room: room PvP / br / brawl, the
## character is fixed by the lobby pick) or while a PvP match is active.
## Solo / training has no room and an idle GameMode, so it stays unlocked.
func _pvp_lock_switching() -> bool:
	var ns := get_node_or_null("/root/NetSession")
	if ns != null and ns.has_method("is_in_room") and bool(ns.call("is_in_room")):
		return true
	if not is_inside_tree():
		return false
	# v2.0 solo campaign: the hero is fixed by the chapter map (HERO picker),
	# so the 1-9 training picker stays hidden for the whole stage.
	if _campaign() != null and bool(_campaign().call("is_active")):
		return true
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm == null:
		return false
	return bool(gm.call("is_active"))


# --- v2.0 solo campaign hooks ------------------------------------------------------

func _campaign() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/Campaign")


func _campaign_active() -> bool:
	var c := _campaign()
	return c != null and c.has_method("is_active") and bool(c.call("is_active"))


func _campaign_speed_mult() -> float:
	if not _campaign_active():
		return 1.0
	return float(_campaign().call("speed_mult"))


func _campaign_attack_mult() -> float:
	if not _campaign_active():
		return 1.0
	return float(_campaign().call("attack_cd_mult"))


func _campaign_cooldown_mult() -> float:
	if not _campaign_active():
		return 1.0
	return float(_campaign().call("cooldown_mult"))


## The rig currently driving the player model (null for Cyt's clip rig).
func _active_rig() -> Node:
	match _char_id:
		"john":
			return _john
		"paksum":
			return _paksum
		"fulk":
			return _fulk
		"yoga":
			return _yoga
		"boatship":
			return _boatship
		"dustin":
			return _dustin if not _tank_on else null
		"banana":
			return _banana
		"kaho":
			return _kaho
	return null


## v2.0 solo campaign: Adrenaline Rush (-10% normal attack cooldown) advances
## the rig's own attack timer slightly faster. Every character rig exposes
## `_advance(delta)`; its attack starts/hits/ends are all driven by that clock.
func _campaign_tick(delta: float) -> void:
	if not _campaign_active():
		return
	var mult := _campaign_attack_mult()
	if mult > 0.999 or mult <= 0.05:
		return
	var rig := _active_rig()
	if rig != null and rig.has_method("_advance"):
		rig.call("_advance", delta * (1.0 / mult - 1.0))


## F (solo_ability_1) / G (solo_ability_2): campaign bomb and shield owned from
## the upgrade tree. The runner's SoloAbilities child validates ownership + cooldown.
func _try_campaign_ability(which: int) -> void:
	if _stun_left > 0.0 or _pvp_locked or _pvp_dead or not _campaign_active():
		return
	var runner := get_tree().get_first_node_in_group("campaign_runner")
	if runner == null:
		return
	var solo := runner.get_node_or_null("SoloAbilities")
	if solo == null:
		return
	if which == 1:
		solo.call("try_bomb")
	else:
		solo.call("try_shield")


## The top-right CHARACTER roster is a training/solo character picker: in
## multiplayer matches the character is fixed by the lobby pick, so the roster
## is hidden (the number keys are ignored by _unhandled_input there too).
func _refresh_character_select() -> void:
	var locked := _pvp_lock_switching()
	if locked == _char_select_locked and _hud != null:
		return
	_char_select_locked = locked
	if _hud == null or not is_instance_valid(_hud):
		return
	if _hud.has_method("set_selector_visible"):
		_hud.call("set_selector_visible", not locked)
	else:
		_hud.visible = not locked

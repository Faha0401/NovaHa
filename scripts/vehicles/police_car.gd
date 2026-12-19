extends Node3D
##
## The police car the special calls in.
##
## Deliberately dumb: it drives in a straight line along the heading it was
## launched with and deletes itself once it has covered its distance. There is
## no steering and no homing - "undodgeable" is a speed choice, not an AI.
## At 34 m/s it crosses 45 m in 1.3 s, which is faster than a 6.5 m/s sprint.
##
## The heading is Cyt's facing at the moment of the cast (the caller passes it),
## not the camera's, so the car goes where the character points.
##
## Sound: the car carries its own looping siren (AudioStreamPlayer3D child named
## "Siren", bus SFX), so the siren is heard where the car actually is - left or
## right depending on which side of the listener it passes.  A one-shot "whoop"
## still marks the spawn point.  Cosmetic copies created from net_game's fx use
## this same script, so they get the same siren automatically.

const SIREN_SFX_ID := "sfx_police_siren"
const LAUNCH_SFX_ID := "sfx_police_car_launch"
const SIREN_STREAM_PATH := "res://assets/audio/sfx/sfx_police_siren.wav"
const BalanceScript := preload("res://autoload/balance.gd")

## Metres per second. The one number to turn if it needs to be more or less
## dodgable; everything else is presentation.
@export var speed: float = 34.0
## How far it travels before it disappears, in metres.
@export var travel_distance: float = 45.0
## How long the car ends up being, in metres. Tripo picks its own export scale,
## so the car is normalised from its own bounds on spawn instead of trusting it.
@export var target_length: float = 3.8
## Tripo/Mixamo exports face +Z; Godot forward is -Z.
@export var model_faces_positive_z: bool = true

@export_group("Damage")
## Radius around the car that hits destructible shards along its path.
@export var hit_radius: float = 1.0
## Damage applied every physics frame to destructibles in range.
@export var hit_damage: float = 500.0

@export_group("Siren")
## Volume of the looping 3D siren within unit_size of the car. The WAV is
## peak-normalised to -3 dBFS and is dense (RMS -6 dBFS), so it is mixed down
## here to sit beside the other skill SFX.
@export var siren_volume_db: float = -7.0
## unit_size of the AudioStreamPlayer3D: inverse-distance attenuation gives
## roughly -6 dB per 2x distance beyond this radius. 5 m means the siren is
## clearly louder close to the car and quietly distant at 40+ m.
@export var siren_unit_size: float = 5.0
## Beyond this distance the siren is cut off entirely.
@export var siren_max_distance: float = 65.0
## Low-pass cutoff near the car; closes toward the cutoff over distance so a
## distant siren is duller as well as quieter.
@export var siren_attenuation_filter_cutoff_hz: float = 4000.0
## How far the low-pass closes at max distance (negative = darker).
@export var siren_attenuation_filter_db: float = -20.0
## Short fade after the car reaches travel_distance so the loop never ends on a
## hard cut before the car is freed.
@export var siren_fade_out: float = 0.18
## Height of the siren emitter above the car origin.
@export var siren_height: float = 1.15

var _direction: Vector3 = Vector3.FORWARD
var _travelled: float = 0.0
var _launched: bool = false
## Set on copies spawned on other clients to mirror Cyt's special: the copy
## only drives, it never deals damage.
var cosmetic: bool = false
## Hit action id (backlog §3): one id per car, so the host can sweep the car's
## path (holder-reported segments) and damage each target at most once.
var _action_id: int = 0
var _siren: AudioStreamPlayer3D = null
var _finishing: bool = false
var _finish_left: float = 0.0

@onready var _model: Node3D = $Model


func _ready() -> void:
	# Balance overrides (config/balance.json): car size / speed / hit radius /
	# world damage (hit_damage). PvP damage lives in pvp.damage.police_car and
	# is read by game_mode.pvp_damage().
	BalanceScript.apply_exports(self, "cyt.police_car")
	_model.rotation.y = PI if model_faces_positive_z else 0.0
	_fit_model()
	_setup_siren()
	# Normally launch() is called after add_child(), but if a caller ever calls
	# launch() before the car enters the tree the deferred siren start lands here.
	if _launched:
		_start_siren()


## Starts the drive. `direction` is a world-space heading, normally Cyt's
## facing at the moment the special was cast.
func launch(direction: Vector3) -> void:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.0001:
		flat = Vector3.FORWARD
	_direction = flat.normalized()
	# Body forward is -Z, so this is the yaw that points -Z along _direction.
	rotation.y = atan2(-_direction.x, -_direction.z)
	_travelled = 0.0
	_launched = true
	_finishing = false
	_finish_left = 0.0
	_action_id = 0 if cosmetic else _next_action_id()
	# The looping siren rides on the car and starts with it.
	_start_siren()
	# Short one-shot "whoop" burst at the spawn point (3D, so it still has a
	# direction at spawn); the loop above is the part that follows the car.
	Sfx.play_at(LAUNCH_SFX_ID, global_position + Vector3(0.0, 1.0, 0.0),
		-4.0, 1.0, 5.0, 60.0)


func _physics_process(delta: float) -> void:
	if _finishing:
		_tick_finish(delta)
		return
	if not _launched:
		return
	var step := speed * delta
	var prev: Vector3 = global_position
	global_position += _direction * step
	_travelled += step
	_damage_along_path(prev)
	if _travelled >= travel_distance:
		_begin_finish()


func _damage_along_path(prev: Vector3) -> void:
	if cosmetic:
		return
	var cur_center: Vector3 = global_position + Vector3(0.0, 1.0, 0.0)
	# World damage stays the per-frame sphere; player damage is the swept
	# segment of the car centre (prev -> now) reported to the host.
	WorldDamage.hit(self, cur_center, hit_radius, hit_damage)
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_hit"):
		gm.call("local_sweep_hit", prev + Vector3(0.0, 1.0, 0.0), cur_center, hit_radius, hit_damage, "police_car", _action_id)


func _next_action_id() -> int:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("next_action_id"):
		return int(gm.call("next_action_id"))
	return 0


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)


## Creates the looping 3D siren player once. It is a child of the car, so its
## global position follows the car every physics tick - that is what makes the
## siren localisable (stereo pan, inverse-distance attenuation, distance
## low-pass, doppler). Works the same for the local car and for the cosmetic
## copies that net_game's fx spawns on other clients.
func _setup_siren() -> void:
	if _siren != null:
		return
	var stream: AudioStream = Sfx.get_stream(SIREN_SFX_ID)
	if stream == null and ResourceLoader.exists(SIREN_STREAM_PATH):
		stream = load(SIREN_STREAM_PATH)
	if stream == null:
		return
	stream = Sfx.as_loop(stream)
	var player := AudioStreamPlayer3D.new()
	player.name = "Siren"
	player.stream = stream
	player.bus = &"SFX"
	player.volume_db = siren_volume_db
	player.position = Vector3(0.0, siren_height, 0.0)
	player.unit_size = siren_unit_size
	player.max_distance = siren_max_distance
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.panning_strength = 1.0
	player.attenuation_filter_cutoff_hz = siren_attenuation_filter_cutoff_hz
	player.attenuation_filter_db = siren_attenuation_filter_db
	player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	add_child(player)
	_siren = player


func _start_siren() -> void:
	if _siren == null:
		_setup_siren()
	if _siren == null:
		return
	_siren.volume_db = siren_volume_db
	if not _siren.playing:
		_siren.play()


func _siren_stop() -> void:
	if is_instance_valid(_siren) and _siren.playing:
		_siren.stop()


## Final approach: report the sweep end, then cross the last decimetres while
## fading the siren out instead of cutting it.
func _begin_finish() -> void:
	_sweep_end()
	_finishing = true
	_finish_left = maxf(siren_fade_out, 0.0)
	if _finish_left <= 0.0:
		_siren_stop()
		queue_free()


func _tick_finish(delta: float) -> void:
	_finish_left -= delta
	var t := clampf(_finish_left / maxf(siren_fade_out, 0.001), 0.0, 1.0)
	if is_instance_valid(_siren):
		_siren.volume_db = lerpf(-60.0, siren_volume_db, t)
	if _finish_left <= 0.0:
		_siren_stop()
		queue_free()


func _exit_tree() -> void:
	# Freeing the car (finish, remote fx cleanup, scene unload) must never
	# leave a looping player behind.
	if is_instance_valid(_siren):
		_siren.stop()


## Scales the model so it is `target_length` long and sits on the ground.
func _fit_model() -> void:
	var bounds := _model_bounds()
	if bounds.size.length_squared() < 0.000001:
		return
	var longest := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	if longest <= 0.001:
		return
	_model.scale = Vector3.ONE * (target_length / longest)
	# Re-measure at the new scale and drop the car onto y = 0.
	var scaled := _model_bounds()
	_model.position.y -= scaled.position.y


func _model_bounds() -> AABB:
	var result := AABB()
	var first := true
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var world := mesh_instance.global_transform * mesh_instance.get_aabb()
		result = world if first else result.merge(world)
		first = false
	return result

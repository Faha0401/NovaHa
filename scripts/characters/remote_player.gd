extends Node3D
##
## Lightweight networked copy of a playable character.
##
## Builds the same visual model and the same procedural rig as
## player_controller.gd (see _load_character there), but has no input, camera,
## HUD or abilities. NetGame feeds it position / facing / speed at a low rate
## and it interpolates in between (no physics simulation on the receiving end).
##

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

const IdlePoseBuilder := preload("res://scripts/characters/idle_pose.gd")
const AttackWheelBuilder := preload("res://scripts/characters/attack_wheel.gd")
const GesturePoseBuilder := preload("res://scripts/characters/gesture_pose.gd")
const JohnRig := preload("res://scripts/characters/john_ma.gd")
const PaksumRig := preload("res://scripts/characters/paksum_rig.gd")
const FulkRig := preload("res://scripts/characters/fulk_rig.gd")
const KahoRig := preload("res://scripts/characters/kaho_rig.gd")
const YogaRig := preload("res://scripts/characters/yoga_rig.gd")
const BoatshipRig := preload("res://scripts/characters/boatship_rig.gd")
const DustinRig := preload("res://scripts/characters/dustin_rig.gd")
const BananaRig := preload("res://scripts/characters/banana_rig.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")

const MODEL_SCALE := 1.75
const IDLE_CLIP := "generated/Idle"
const RUN_CLIP := "generated/Run"
const ATTACK_CLIP := "generated/AttackWheel"
const ATTACK_STAND_CLIP := "generated/AttackWheelStand"
const SPECIAL_CLIP := "generated/SpecialCall"
const ULT_CLIP := "generated/UltDomain"

var peer_id: int = 0
var char_id: String = "cyt"
var display_name: String = "Player"

var _visual: Node3D = null
var _model: Node3D = null
var _rig: Node3D = null
var _anim: AnimationPlayer = null
var _run_clip: String = ""
var _has_idle: bool = false
## Cyt only: one-shot generated action clip started by a remote "act" fx.
var _action_clip: String = ""
var _action_left: float = 0.0

## Render remote avatar INTERP_DELAY behind the newest snapshot so 20 Hz host
## snapshots still produce smooth 60 fps motion. A jump longer than
## SNAP_DISTANCE (respawn/teleport) resets the buffer and snaps immediately.
const INTERP_DELAY := 0.10
const MAX_SNAPSHOTS := 24
const SNAP_DISTANCE := 4.0

var _speed: float = 0.0
var _snaps: Array = []       # [{t: float, p: Vector3, y: float, s: float}]
var _clock: float = 0.0


func setup(id: int, cid: String, pname: String = "") -> void:
	peer_id = id
	char_id = cid if CHARACTER_MODELS.has(cid) else "cyt"
	if pname != "":
		display_name = pname
	_build_model()


func _build_model() -> void:
	if _rig != null:
		_rig.set_process(false)
		_rig.queue_free()
		_rig = null
	if _visual != null:
		_visual.queue_free()
		_visual = null
	_anim = null
	_run_clip = ""
	_has_idle = false
	_action_clip = ""
	_action_left = 0.0

	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	_model = Node3D.new()
	_model.name = "Model"
	_visual.add_child(_model)
	# Same facing/scale convention as player_controller.gd.
	_model.rotation.y = PI
	_model.scale = Vector3.ONE * MODEL_SCALE

	var path: String = CHARACTER_MODELS.get(char_id, "")
	if path != "" and ResourceLoader.exists(path):
		var packed := load(path) as PackedScene
		if packed != null:
			_model.add_child(packed.instantiate())

	_anim = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if char_id == "cyt":
		if _anim != null:
			_run_clip = _resolve_clip()
			if _run_clip != "":
				_anim.play(_run_clip)
				_anim.speed_scale = 0.0
			var skeleton := _model.find_child("Skeleton3D", true, false) as Skeleton3D
			if skeleton != null and _run_clip != "":
				var source_lib := _anim.get_animation_library("")
				if source_lib != null and source_lib.has_animation(_run_clip):
					var source: Animation = source_lib.get_animation(_run_clip)
					# Same generated clip set as player_controller so remote
					# copies can play the wheel slam / gesture / domain clips
					# when their owner broadcasts an "act" fx.
					var lib := AnimationLibrary.new()
					lib.add_animation("Idle", IdlePoseBuilder.build(skeleton, source))
					lib.add_animation("AttackWheel", AttackWheelBuilder.build(skeleton, source, true))
					lib.add_animation("AttackWheelStand", AttackWheelBuilder.build(skeleton, source, false))
					lib.add_animation("SpecialCall", GesturePoseBuilder.build_special(skeleton, source))
					lib.add_animation("UltDomain", GesturePoseBuilder.build_ult(skeleton, source))
					_anim.add_animation_library("generated", lib)
					_has_idle = true
		return

	var sk := _model.find_child("Skeleton3D", true, false) as Skeleton3D
	if sk == null:
		return
	match char_id:
		"john":
			_rig = JohnRig.new()
		"paksum":
			_rig = PaksumRig.new()
		"fulk":
			_rig = FulkRig.new()
		"kaho":
			_rig = KahoRig.new()
		"yoga":
			_rig = YogaRig.new()
		"boatship":
			_rig = BoatshipRig.new()
		"dustin":
			_rig = DustinRig.new()
		"banana":
			_rig = BananaRig.new()
		_:
			_rig = null
	if _rig != null:
		add_child(_rig)
		_rig.call("setup", sk, _model, _visual)
		# Remote rigs replay the animation but never deal damage or kick.
		_rig.set("cosmetic", true)
		# ... and never touch the shared Music autoload (John Ma's ult choir).
		if "play_ult_music" in _rig:
			_rig.set("play_ult_music", false)


func _resolve_clip() -> String:
	var fallback := ""
	for lib_name in _anim.get_animation_library_list():
		var lib := _anim.get_animation_library(lib_name)
		for clip in lib.get_animation_list():
			if clip.to_lower().contains("run"):
				return clip
			if fallback == "":
				fallback = clip
	return fallback


## Called by NetGame for an authoritative snapshot from the host. Snapshots are
## buffered and rendered INTERP_DELAY seconds behind so movement is smooth even
## though snapshots only arrive at 20 Hz.
func apply_authoritative(pos: Vector3, yaw: float, speed: float) -> void:
	_push_snapshot(pos, yaw, speed)


## Called by NetGame when a state packet arrives.
func apply_state(pos: Vector3, yaw: float, speed: float) -> void:
	_push_snapshot(pos, yaw, speed)


func _push_snapshot(pos: Vector3, yaw: float, speed: float) -> void:
	if _snaps.is_empty():
		global_position = pos
		rotation.y = yaw
	elif pos.distance_to(_snaps[_snaps.size() - 1]["p"]) > SNAP_DISTANCE:
		# Teleport / respawn: do not interpolate across the map.
		_snaps.clear()
		global_position = pos
		rotation.y = yaw
	_snaps.append({"t": _clock, "p": pos, "y": yaw, "s": maxf(speed, 0.0)})
	if _snaps.size() > MAX_SNAPSHOTS:
		_snaps.pop_front()
	_speed = maxf(speed, 0.0)


func _interpolate() -> void:
	if _snaps.is_empty():
		return
	var render_t: float = _clock - INTERP_DELAY
	var last_idx: int = _snaps.size() - 1
	if render_t <= float(_snaps[0]["t"]):
		global_position = _snaps[0]["p"]
		rotation.y = _snaps[0]["y"]
		return
	if render_t >= float(_snaps[last_idx]["t"]):
		global_position = _snaps[last_idx]["p"]
		rotation.y = _snaps[last_idx]["y"]
		return
	for i in range(last_idx):
		var t0: float = _snaps[i]["t"]
		var t1: float = _snaps[i + 1]["t"]
		if render_t <= t1:
			var u: float = clampf((render_t - t0) / maxf(t1 - t0, 0.0001), 0.0, 1.0)
			var p0: Vector3 = _snaps[i]["p"]
			var p1: Vector3 = _snaps[i + 1]["p"]
			global_position = p0.lerp(p1, u)
			rotation.y = lerp_angle(float(_snaps[i]["y"]), float(_snaps[i + 1]["y"]), u)
			return


func _process(delta: float) -> void:
	_clock += delta
	_interpolate()
	if _rig != null:
		if _rig.has_method("set_speed"):
			_rig.call("set_speed", _speed)
		return
	if _anim == null or _run_clip == "":
		return
	if _action_clip != "":
		_action_left -= delta
		if _action_left <= 0.0:
			_action_clip = ""
		else:
			if _anim.current_animation != _action_clip:
				_anim.play(_action_clip)
			_anim.speed_scale = 1.0
			return
	if _speed < 0.15:
		if _has_idle:
			_anim.speed_scale = 1.0
			if _anim.current_animation != IDLE_CLIP:
				_anim.play(IDLE_CLIP)
		else:
			_anim.speed_scale = 0.0
		return
	_anim.speed_scale = clampf(_speed / 4.0, 0.5, 1.6)
	if _anim.current_animation != _run_clip:
		_anim.play(_run_clip)


## Starts the visual of an action this avatar's owner just performed (NetGame
## "fx" act packets). Purely cosmetic: no damage, no kicks, no camera shake
## beyond what the rig itself does (Fulk's slam shake is fine to replicate).
func play_action(a: Dictionary) -> void:
	var n := str(a.get("n", ""))
	if n == "cyt_slam":
		Sfx.play_at("sfx_cyt_slam_impact", global_position + Vector3(0.0, 0.4, 0.0), 0.0, 1.0, 7.0, 32.0)
		return
	if n == "fulk_ult_jump":
		Sfx.play_at("sfx_fulk_ult_jump", global_position + Vector3(0.0, 0.3, 0.0), 9.0, 1.0, 10.0, 40.0)
		return
	if n == "jump":
		Sfx.play_at("sfx_jump", global_position, -6.0, 1.0, 5.0, 20.0)
		return
	if n == "land":
		var force: float = clampf(float(a.get("force", 0.0)), 0.0, 1.0)
		Sfx.play_at("sfx_land", global_position, -9.0 + 8.0 * force, 1.08 - 0.24 * force, 5.0, 22.0)
		return
	if char_id == "cyt":
		if n == "cyt_clip" and _anim != null:
			var clip := str(a.get("c", ""))
			if clip != "" and _anim.has_animation(clip):
				_action_clip = clip
				_action_left = float(_anim.get_animation(clip).length)
				_anim.play(clip)
				_anim.speed_scale = 1.0
			if clip == ATTACK_CLIP or clip == ATTACK_STAND_CLIP:
				# Wheel-slam wind-up: the caster's red area disc, minus the hit
				# (the disc lives exactly the wind-up time; r/t travel in the fx).
				AttackAreaIndicatorScript.spawn_following(self, self, float(a.get("r", 1.8)), 1.0, _visual, float(a.get("t", 0.65)))
		return
	if _rig == null:
		return
	match n:
		"john_throw":
			_rig.call("start_throw", _action_vec(a.get("d", null)))
		"john_ult":
			_rig.call("start_ult")
		"paksum_attack":
			_rig.call("start_attack")
		"paksum_dash":
			var dash_t: float = float(a.get("t", 0.28))
			_rig.call("start_dash", dash_t)
			if bool(a.get("s", false)):
				# ZONE snake strafe: contact damage follows Paksum -> red disc follows too.
				AttackAreaIndicatorScript.spawn_following(self, self, float(a.get("r", 1.3)), 0.0, _visual, dash_t)
		"paksum_ult":
			_rig.call("start_ult")
		"paksum_ult_end":
			_rig.call("stop_ult")
		"fulk_attack":
			_rig.call("start_attack")
		"fulk_slam":
			_rig.call("start_slam", bool(a.get("b", false)))
		"fulk_ult":
			_rig.call("start_ult")
		"fulk_dash":
			_rig.call("start_dash", float(a.get("t", 0.5)), _action_vec(a.get("p", Vector3.ZERO)), a.has("p"))
		"fulk_ult_slam":
			_rig.call("ultimate_slam_effect")
		"kaho_command":
			_rig.call("start_command", float(a.get("t", 0.65)))
		"yoga_throw":
			_rig.call("start_throw", _action_vec(a.get("d", null)))
		"yoga_drink":
			_rig.call("start_drink")
		"yoga_drunk":
			_rig.call("set_drunk", bool(a.get("on", true)))
		"yoga_vomit_pulse":
			_rig.call("vomit_pulse")
		"yoga_ult":
			_rig.call("start_ult", float(a.get("t", -1.0)))
		"yoga_ult_end":
			_rig.call("stop_ult")
		"boatship_throw":
			_rig.call("start_throw", _action_vec(a.get("d", null)))
		"boatship_spill":
			_rig.call("start_spill")
		"boatship_spin":
			_rig.call("start_spin", float(a.get("r", 2.6)))
		"boatship_ult":
			_rig.call("start_ult")
		"boatship_ult_end":
			_rig.call("stop_ult")
		"dustin_cast":
			var dustin_target: Vector3 = _action_vec(a.get("p", null))
			if not a.has("p"):
				# No target in the fx: point straight ahead so the cast still reads.
				dustin_target = global_position + (-_visual.global_basis.z) * 8.0
			_rig.call("start_point", dustin_target)
		"banana_throw":
			_rig.call("start_throw", _action_vec(a.get("d", null)), str(a.get("s", "Right")))
		_:
			pass


func _action_vec(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		var arr: Array = v
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return Vector3.FORWARD

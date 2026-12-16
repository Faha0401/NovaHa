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
}

const IdlePoseBuilder := preload("res://scripts/characters/idle_pose.gd")
const JohnRig := preload("res://scripts/characters/john_ma.gd")
const PaksumRig := preload("res://scripts/characters/paksum_rig.gd")
const FulkRig := preload("res://scripts/characters/fulk_rig.gd")
const KahoRig := preload("res://scripts/characters/kaho_rig.gd")
const YogaRig := preload("res://scripts/characters/yoga_rig.gd")

const MODEL_SCALE := 1.75
const IDLE_CLIP := "generated/Idle"
const RUN_CLIP := "generated/Run"

var peer_id: int = 0
var char_id: String = "cyt"
var display_name: String = "Player"

var _visual: Node3D = null
var _model: Node3D = null
var _rig: Node3D = null
var _anim: AnimationPlayer = null
var _run_clip: String = ""
var _has_idle: bool = false

var _speed: float = 0.0
var _target_pos: Vector3 = Vector3.ZERO
var _target_yaw: float = 0.0
var _has_target: bool = false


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
					var lib := AnimationLibrary.new()
					lib.add_animation("Idle", IdlePoseBuilder.build(skeleton, source))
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
		_:
			_rig = null
	if _rig != null:
		add_child(_rig)
		_rig.call("setup", sk, _model, _visual)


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


## Called by NetGame for an authoritative snapshot from the host: snaps
## straight to the host position (no smoothing — desync prevention first,
## smoothness comes later).
func apply_authoritative(pos: Vector3, yaw: float, speed: float) -> void:
	_has_target = true
	_target_pos = pos
	_target_yaw = yaw
	_speed = maxf(speed, 0.0)
	global_position = pos
	rotation.y = yaw


## Called by NetGame when a state packet arrives.
func apply_state(pos: Vector3, yaw: float, speed: float) -> void:
	if not _has_target:
		global_position = pos
		rotation.y = yaw
		_has_target = true
	_target_pos = pos
	_target_yaw = yaw
	_speed = maxf(speed, 0.0)


func _process(delta: float) -> void:
	if _has_target:
		global_position = global_position.lerp(_target_pos, 1.0 - exp(-14.0 * delta))
		rotation.y = lerp_angle(rotation.y, _target_yaw, 1.0 - exp(-16.0 * delta))
	if _rig != null:
		if _rig.has_method("set_speed"):
			_rig.call("set_speed", _speed)
		return
	if _anim == null or _run_clip == "":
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

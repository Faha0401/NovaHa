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
const DustinTankScript := preload("res://scripts/characters/dustin_tank.gd")
const BananaStainScript := preload("res://scripts/characters/banana_stain.gd")
const BalanceScript := preload("res://autoload/balance.gd")

const MODEL_SCALE := 1.75
## Dustin's head-centre height inside the Visual node (model scaled 1.75).
const HEAD_CENTER_LOCAL_Y := 1.58
## v1.5.2: how far above the cupola hatch the head centre sits while in the
## tank — matches player_controller.DUSTIN_TANK_HEAD_LIFT so remote Dustin's
## whole head pokes out of the turret (was 0.06, leaving him sunk inside).
const DUSTIN_TANK_HEAD_LIFT := 0.26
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
## Dustin's tank (v1.4): hull + turret under the avatar, head at the cupola.
var _tank: Node3D = null
var _tank_hp: float = 0.0
## Banana Man's R stealth: avatar hidden on other clients while > 0.
var _invis_left: float = 0.0
## Banana Man's stain stacks over the head.
var _stain_node: Node3D = null
## v1.5 Justsome clones (paksum R): the same visual as the real Justsome
## (no colour tint — they look like an actual player, v1.5.1) with a physical
## capsule collider (world layer 1) so other players bump into them. Online
## clones are fed by NetGame fx (host-driven); the offline/training fallback
## runs a tiny local AI in _clone_local_tick().
var clone_mode: bool = false
var _clone_local_ai: bool = false
var _clone_owner: Node3D = null
var _clone_index: int = 0
var _clone_hp: float = 35.0
var _clone_ttl: float = 10.0
var _clone_speed: float = 4.5
var _clone_range: float = 1.8
var _clone_atk_cd: float = 0.8
var _clone_atk_wait: float = 0.0
var _clone_body: StaticBody3D = null
const CLONE_BODY_RADIUS := 0.35
const CLONE_BODY_HEIGHT := 1.7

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
	if _tank != null:
		_tank.queue_free()
		_tank = null
	_tank_hp = 0.0
	_invis_left = 0.0
	_stain_node = null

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
	if clone_mode and _clone_local_ai:
		_clone_local_tick(delta)
	if _invis_left > 0.0:
		_invis_left -= delta
		if _invis_left <= 0.0:
			_invis_left = 0.0
			_apply_remote_visibility()
	if _tank != null and is_instance_valid(_tank):
		_update_tank_head()
	if _rig != null:
		if _rig.has_method("set_speed"):
			# v1.5.2: no walking animation while Dustin is riding his tank.
			var rig_speed: float = 0.0 if (_tank != null and is_instance_valid(_tank)) else _speed
			_rig.call("set_speed", rig_speed)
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
		"fulk_ram":
			_rig.call("start_ram", _action_vec(a.get("d", null)),
				float(a.get("w", 0.55)), float(a.get("t", 0.42)))
		"fulk_ram_end":
			_rig.call("stop_ram")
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
		"dustin_q":
			_rig.call("start_signal")
		"banana_throw":
			_rig.call("start_throw", _action_vec(a.get("d", null)), str(a.get("s", "Right")))
		"banana_peel":
			_rig.call("start_peel", _action_vec(a.get("d", null)))
		"banana_ult":
			_rig.call("start_ult")
		"banana_ult_end":
			_rig.call("stop_ult")
		"peel_slip":
			Sfx.play_at("sfx_land", global_position + Vector3(0.0, 0.2, 0.0), 2.0, 1.15, 6.0, 24.0)
		_:
			pass


## Dustin's tank (v1.4): host broadcasts "tank_hp" {"id","hp"}; hp <= 0
## clears the tank. The hull and turret live under the avatar root; Dustin's
## head is positioned at the turret cupola while the tank is up.
func set_tank_hp(hp: float) -> void:
	_tank_hp = maxf(hp, 0.0)
	if char_id != "dustin":
		return
	if _tank_hp <= 0.0:
		_drop_tank()
		return
	if _tank == null or not is_instance_valid(_tank):
		_tank = DustinTankScript.new()
		if _tank == null:
			return
		add_child(_tank)
		_tank.call("build", BalanceScript.num("dustin.tank_scale", 2.8))
		# Tank model forward is +Z while the avatar faces -Z: flip the hull so
		# the barrel lines up with the avatar's facing.
		_tank.call("set_body_yaw", PI)
		_tank.call("set_turret_yaw", 0.0)
	_apply_remote_visibility()
	_update_tank_head()


func on_tank_destroy() -> void:
	_drop_tank()


func _drop_tank() -> void:
	if _tank != null:
		if is_instance_valid(_tank):
			_tank.queue_free()
		_tank = null
	_tank_hp = 0.0
	if _visual != null and is_instance_valid(_visual):
		_visual.position = Vector3.ZERO
	_apply_remote_visibility()


func _apply_remote_visibility() -> void:
	var shown: bool = _invis_left <= 0.0
	if _visual != null and is_instance_valid(_visual):
		_visual.visible = shown
	if _tank != null and is_instance_valid(_tank):
		_tank.visible = shown


func _update_tank_head() -> void:
	if _visual == null or _tank == null:
		return
	var cup: Vector3 = _tank.call("cupola_world")
	var head_local: Vector3 = global_transform.affine_inverse() * (cup + Vector3(0.0, DUSTIN_TANK_HEAD_LIFT, 0.0))
	_visual.position = head_local - Vector3(0.0, HEAD_CENTER_LOCAL_Y, 0.0)
	# v1.5.2: while riding the tank the pilot stands still in the cupola — no
	# walking / march animation on remote clients (same as the local tank).
	if _rig != null:
		if _rig.has_method("set_speed"):
			_rig.call("set_speed", 0.0)
		if _rig.has_method("stop_action"):
			_rig.call("stop_action")


## Banana Man's stain stacks: 1..5 little bananas over the head (0 clears).
func set_stain(n: int) -> void:
	if _visual == null or not is_instance_valid(_visual):
		return
	if _stain_node == null or not is_instance_valid(_stain_node):
		_stain_node = BananaStainScript.new()
		_stain_node.position = Vector3(0.0, 2.05, 0.0)
		_visual.add_child(_stain_node)
	_stain_node.call("set_stacks", n)


## Banana Man's R stealth: hide this avatar for `t` seconds (0 = show now).
func set_invisible(t: float) -> void:
	if t <= 0.0:
		_invis_left = 0.0
	else:
		_invis_left = maxf(_invis_left, t)
	_apply_remote_visibility()


func _action_vec(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		var arr: Array = v
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return Vector3.FORWARD


# --- v1.5 Justsome clones (paksum R) -----------------------------------------

## Turns this avatar into a Justsome clone: looks exactly like a real Justsome
## (no colour overlay) and gets a capsule collider so players collide with it.
## Call after setup() while the node is already in the tree.
func set_clone(enabled: bool, cfg: Dictionary = {}) -> void:
	clone_mode = enabled
	if not enabled:
		return
	_clone_hp = float(cfg.get("hp", _clone_hp))
	_ensure_clone_body()


## Hit confirmation from the host "justsome_clone_hit" fx (hp left optional).
## Kept lightweight: clones are meant to read as real decoys, so no tint swap.
func clone_hit_flash(hp: float = -1.0) -> void:
	if hp >= 0.0:
		_clone_hp = hp


## Creates (once) the clone's solid capsule body on the world layer (1) so the
## player's CharacterBody (mask 17) bumps into it like a real character.
func _ensure_clone_body() -> void:
	if _clone_body != null and is_instance_valid(_clone_body):
		_clone_body.collision_layer = 1
		_clone_body.collision_mask = 0
		if not _clone_body.is_in_group("clone_body"):
			_clone_body.add_to_group("clone_body")
		return
	_clone_body = StaticBody3D.new()
	_clone_body.name = "CloneBody"
	_clone_body.collision_layer = 1
	_clone_body.collision_mask = 0
	_clone_body.add_to_group("clone_body")
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = CLONE_BODY_RADIUS
	cap.height = CLONE_BODY_HEIGHT
	shape.shape = cap
	shape.position = Vector3(0.0, CLONE_BODY_HEIGHT * 0.5, 0.0)
	_clone_body.add_child(shape)
	add_child(_clone_body)


func _clone_world_space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var w: World3D = get_world_3d()
	if w == null:
		return null
	return w.direct_space_state


func _clone_exclude() -> Array[RID]:
	# v1.5.2: ignore every clone capsule (own + sibling clones). Otherwise the
	# ground ray hits a clone body on the world layer and the clone is lifted
	# 1.7 m per step ("clone flying").
	var ex: Array[RID] = []
	var tree: SceneTree = get_tree()
	if tree != null:
		for n in tree.get_nodes_in_group("clone_body"):
			if n is CollisionObject3D and not ex.has((n as CollisionObject3D).get_rid()):
				ex.append((n as CollisionObject3D).get_rid())
	if _clone_body != null and is_instance_valid(_clone_body):
		var rid: RID = _clone_body.get_rid()
		if not ex.has(rid):
			ex.append(rid)
	return ex


## Ground height under (x, z): ray down from `fallback + 2` to `fallback - 8`
## against the World layer (1). Returns `fallback` when nothing is hit.
func _clone_ground_y(x: float, z: float, fallback: float) -> float:
	var space: PhysicsDirectSpaceState3D = _clone_world_space()
	if space == null:
		return fallback
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, fallback + 2.0, z), Vector3(x, fallback - 8.0, z), 1, _clone_exclude())
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return fallback
	return float((hit["position"] as Vector3).y)


## Snap this clone onto the floor (training / local AI spawn while airborne).
func snap_clone_to_ground() -> void:
	var p: Vector3 = global_position
	var gy: float = _clone_ground_y(p.x, p.z, p.y)
	global_position = Vector3(p.x, gy, p.z)


## Moves a local clone by `move_xz` while respecting world colliders (walls,
## buildings): tries the full step, then X-only, then Z-only; always keeps the
## feet on the ground.
func _clone_step(from: Vector3, move_xz: Vector3) -> Vector3:
	var gy: float = _clone_ground_y(from.x, from.z, from.y)
	if move_xz.length() <= 0.00001:
		return Vector3(from.x, gy, from.z)
	var space: PhysicsDirectSpaceState3D = _clone_world_space()
	if space == null:
		var ny: float = _clone_ground_y(from.x + move_xz.x, from.z + move_xz.z, gy)
		return Vector3(from.x + move_xz.x, ny, from.z + move_xz.z)
	var ex: Array[RID] = _clone_exclude()
	var chest: Vector3 = Vector3(from.x, gy + 0.9, from.z)
	# Full step
	var full: Vector3 = Vector3(from.x + move_xz.x, gy + 0.9, from.z + move_xz.z)
	if space.intersect_ray(PhysicsRayQueryParameters3D.create(chest, full, 1, ex)).is_empty():
		var fy: float = _clone_ground_y(full.x, full.z, gy)
		return Vector3(full.x, fy, full.z)
	# Wall slide: one axis at a time.
	for axis in [Vector3(move_xz.x, 0.0, 0.0), Vector3(0.0, 0.0, move_xz.z)]:
		if absf(axis.x) + absf(axis.z) <= 0.00001:
			continue
		var cand: Vector3 = Vector3(from.x + axis.x, gy + 0.9, from.z + axis.z)
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(chest, cand, 1, ex)).is_empty():
			var cy: float = _clone_ground_y(cand.x, cand.z, gy)
			return Vector3(cand.x, cy, cand.z)
	return Vector3(from.x, gy, from.z)


## Offline / training fallback: enable a small local AI on this clone visual
## (rush the closest other "playable" node, otherwise follow the owner).
func start_local_clone(owner_node: Node3D, index: int, cfg: Dictionary = {}) -> void:
	clone_mode = true
	_clone_local_ai = true
	_clone_owner = owner_node
	_clone_index = index
	_clone_hp = float(cfg.get("hp", _clone_hp))
	_clone_ttl = float(cfg.get("ttl", _clone_ttl))
	_clone_speed = float(cfg.get("speed", _clone_speed))
	_clone_range = float(cfg.get("range", _clone_range))
	_clone_atk_cd = float(cfg.get("attack_cd", _clone_atk_cd))
	_clone_atk_wait = 0.0
	_ensure_clone_body()
	snap_clone_to_ground()


func _clone_local_tick(delta: float) -> void:
	if _clone_ttl > 0.0:
		_clone_ttl -= delta
		if _clone_ttl <= 0.0:
			queue_free()
			return
	if _clone_atk_wait > 0.0:
		_clone_atk_wait -= delta
	if not is_inside_tree():
		return
	# Feet on the floor: keep the clone grounded even if it spawned airborne.
	var here: Vector3 = global_position
	var gy: float = _clone_ground_y(here.x, here.z, here.y)
	if absf(gy - here.y) > 0.002:
		here.y = gy
		global_position = here
	var target: Node3D = null
	var best_d2: float = 1e20
	for nd in get_tree().get_nodes_in_group("playable"):
		var n3 := nd as Node3D
		if n3 == null or n3 == self or n3 == _clone_owner:
			continue
		if not n3.is_inside_tree() or not n3.visible:
			continue
		var p: Vector3 = n3.global_position
		var dx: float = p.x - here.x
		var dz: float = p.z - here.z
		var d2: float = dx * dx + dz * dz
		if d2 < best_d2:
			best_d2 = d2
			target = n3
	if target != null:
		var tp: Vector3 = target.global_position
		var flat := Vector3(tp.x - here.x, 0.0, tp.z - here.z)
		var dist: float = flat.length()
		if dist > 0.001:
			rotation.y = atan2(-flat.x, -flat.z)
		# v1.5.2: only swing when the target is on the clone's level. A player
		# jumping / ulting high above must not be hit from the ground.
		var same_level: bool = absf(tp.y - here.y) <= 1.2
		if dist > _clone_range or not same_level:
			var step: float = minf(_clone_speed * delta, maxf(0.0, dist - _clone_range))
			if step > 0.0 and dist > 0.001:
				global_position = _clone_step(here, flat / dist * step)
				_speed = _clone_speed
			else:
				_speed = 0.0
		else:
			_speed = 0.0
			if _clone_atk_wait <= 0.0:
				_clone_atk_wait = _clone_atk_cd
				play_action({"n": "paksum_attack"})
		return
	# No other playable node around: follow the owner at a short distance.
	_speed = 0.0
	if _clone_owner == null or not is_instance_valid(_clone_owner):
		return
	var op: Vector3 = _clone_owner.global_position
	var flat2 := Vector3(op.x - here.x, 0.0, op.z - here.z)
	var d: float = flat2.length()
	if d > 2.4 and d > 0.001:
		var step2: float = minf(_clone_speed * 0.6 * delta, d - 2.0)
		if step2 > 0.0:
			global_position = _clone_step(here, flat2 / d * step2)
			rotation.y = atan2(-flat2.x, -flat2.z)
			_speed = _clone_speed * 0.6

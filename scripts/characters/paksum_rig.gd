extends Node3D
##
## Paksum's procedural rig. Pakzi.glb ships no animation clips, so every pose is
## generated here at runtime with pose_builder.gd (character-space deltas) and a
## small two-bone IK for the arms:
##
##  - normal state : a procedural run cycle when the body moves (speed comes
##                   from the controller), arms relaxed at the side when idle.
##  - normal attack: a swing with a giant letter (an envelope with a wax seal)
##                   held like a sword. The controller roots him while it plays.
##  - special      : a short, fast dash in the input direction. Both hands go
##                   behind the ears during the dash. The controller drives the
##                   movement and damages destructibles along the path.
##  - ultimate     : 10 s "snake strafe" - the controller weaves an S-shaped
##                   Allen Iverson crossover path at high speed; hands stay
##                   behind the ears, after-image shadows trail behind and a
##                   "ZONE" billboard label floats above his head (no collision).
##

const PB := preload("res://scripts/characters/pose_builder.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")
const BalanceScript := preload("res://autoload/balance.gd")

## Pakzi.glb's skeleton-local space is rotated 90 deg about Y relative to the
## character (T-pose arms run along +-Z, the face looks along +X). Every
## character-space delta / IK target is mapped through this rotation before it
## reaches the bones.
const RIG_FIX := Quaternion(Vector3.UP, -PI * 0.5)

const ATTACK_TIME := 0.55
const ATTACK_HIT_TIME := 0.28
const ATTACK_DAMAGE := 90.0
const ATTACK_RADIUS := 1.45
const DASH_TIME := 0.28
const ULT_TIME := 10.0
const GHOST_INTERVAL := 0.08
const GHOST_LIFE := 1.0

# Dev balance overrides (config/balance.json paksum.envelope_*).
var _envelope_damage: float = ATTACK_DAMAGE
var _envelope_radius: float = ATTACK_RADIUS


func _init() -> void:
	_envelope_damage = BalanceScript.num("paksum.envelope_damage", ATTACK_DAMAGE)
	_envelope_radius = BalanceScript.num("paksum.envelope_radius", ATTACK_RADIUS)

const CREAM := Color(0.93, 0.88, 0.74)
const CREAM_DARK := Color(0.80, 0.74, 0.58)
const WAX := Color(0.62, 0.07, 0.10)
const WAX_DARK := Color(0.42, 0.04, 0.07)
const GHOST_COLOR := Color(0.30, 0.48, 0.95)

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

const REST_HAND_L := Vector3(0.003, 0.376, -0.285)
const REST_HAND_R := Vector3(0.006, 0.375, 0.285)

var in_ult: bool = false
var dashing: bool = false
## Set on the rig of a RemotePlayer mirroring another player: the animation
## plays the same, but hits deal no damage and kick nothing.
var cosmetic: bool = false

var _skel: Skeleton3D
var _model: Node3D
var _visual: Node3D
## Red ground disc showing the current envelope attack area (pure visual, see
## attack_area_indicator.gd); created on wind-up and removed when the hit lands.
var _area_indicator = null
var _space: Dictionary = {}
var _idx: Dictionary = {}
var _bone_count: int = 0
var _rest_rot: Array[Quaternion] = []
var _rest_global: Array[Quaternion] = []
var _rest_head: Array[Vector3] = []
var _rig_fix: Quaternion = Quaternion.IDENTITY
var _head_char: Vector3 = Vector3(0.0, 0.49, 0.0)

var _speed: float = 0.0
var _phase: float = 0.0
var _attack_time: float = -1.0
var _attack_hit_done: bool = false
var _dash_left: float = 0.0
var _ult_left: float = 0.0
var _ghost_timer: float = 0.0

var _envelope: Node3D
var _zone_label: Label3D
## v1.5: offline / training Justsome clones spawned by spawn_offline_clones().
var _offline_clones: Array = []


func setup(skeleton: Skeleton3D, model_container: Node3D, visual: Node3D) -> void:
	_skel = skeleton
	_model = model_container
	_visual = visual
	_skel.reset_bone_poses()
	_skel.force_update_all_bone_transforms()
	_space = PB.space(_skel)
	_bone_count = _skel.get_bone_count()
	_rest_rot.clear()
	_rest_global.clear()
	_rest_head.clear()
	for i in _bone_count:
		_rest_rot.append(_skel.get_bone_pose_rotation(i))
	for i in _bone_count:
		_rest_global.append(_skel.get_bone_global_pose(i).basis.get_rotation_quaternion())
		_rest_head.append(_skel.get_bone_global_pose(i).origin)
	# Detect the 90-degree armature rotation from the rest T-pose: if the arms
	# run along Z (not X), map character-space deltas through RIG_FIX.
	var arm_bone: int = int(_idx.get("LeftArm", -1)) if _idx.has("LeftArm") else -1
	if arm_bone < 0:
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with("LeftArm"):
				arm_bone = i
				break
	if arm_bone >= 0:
		var hand_bone: int = -1
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with("LeftHand"):
				hand_bone = i
				break
		if hand_bone >= 0:
			var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
			if absf(span.z) > absf(span.x):
				_rig_fix = RIG_FIX
	for suffix in BONE_SUFFIXES:
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with(suffix):
				_idx[suffix] = i
				break
	var head_bone: int = int(_idx.get("Head", -1))
	if head_bone >= 0:
		_head_char = _rig_fix.inverse() * _rest_head[head_bone]
	_build_props()


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()
	_update_props()


# --- public triggers --------------------------------------------------------

func set_speed(speed: float) -> void:
	_speed = speed


## Turn the visible body toward a horizontal travel direction (used by the dash
## and the snake strafe).
func face_dir(dir: Vector3) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() > 0.01:
		_visual.rotation.y = atan2(-flat.x, -flat.z)


func start_attack() -> bool:
	if _attack_time >= 0.0 or dashing:
		return false
	_attack_time = 0.0
	_attack_hit_done = false
	_show_attack_area()
	_envelope.visible = true
	Sfx.play_at("sfx_paksum_slap", global_position + Vector3(0.0, 1.0, 0.0),
		-4.0, randf_range(0.96, 1.04), 6.0, 30.0)
	return true


func start_dash(duration: float = DASH_TIME) -> void:
	dashing = true
	_dash_left = duration
	# Normal Q uses the plain dash whoosh; the enhanced strafe while the
	# ultimate is active swaps to the ult dash sound.
	Sfx.play_at("sfx_paksum_ult_dash" if in_ult else "sfx_paksum_dash",
		global_position + Vector3(0.0, 0.8, 0.0), -4.0, 1.0, 7.0, 32.0)


func start_ult() -> void:
	in_ult = true
	_ult_left = ULT_TIME
	_zone_label.visible = true
	_ghost_timer = 0.0
	Sfx.play_at("sfx_paksum_zone", global_position + Vector3(0.0, 0.9, 0.0),
		-1.0, 1.0, 8.0, 36.0)
	# v1.5: Justsome R = 2 distraction clones. Online matches spawn them on the
	# host through GameMode (local_paksum_clones / act). Offline or training
	# (no active GameMode) falls back to local clone visuals spawned here so R
	# still works without the controller having to special-case solo play.
	if not cosmetic:
		_spawn_offline_if_needed()


## v1.5 Justsome clones (paksum R): offline / training fallback. Spawns the
## clone visuals near `owner` (default: this rig's owner) with a local AI that
## rushes the closest other "playable" node, or follows the owner when alone.
## Online match clones are host-authoritative in GameMode instead.
func spawn_offline_clones(owner: Node3D = null, count: int = -1) -> Array:
	var host_node: Node3D = owner if owner != null else (get_parent() as Node3D)
	if host_node == null or not host_node.is_inside_tree():
		return []
	for old in _offline_clones:
		if old != null and is_instance_valid(old):
			(old as Node).queue_free()
	_offline_clones.clear()
	var n: int = count if count > 0 else maxi(1, BalanceScript.integer("paksum.clone_count", 1))
	var cfg: Dictionary = {
		"hp": BalanceScript.num("paksum.clone_hp", 35.0),
		"ttl": BalanceScript.num("paksum.clone_duration", 10.0),
		"speed": BalanceScript.num("paksum.clone_speed", 4.5),
		"range": BalanceScript.num("paksum.clone_attack_range", 1.8),
		"attack_cd": BalanceScript.num("paksum.clone_attack_cd", 0.8),
	}
	var remote_script: Script = load("res://scripts/characters/remote_player.gd")
	var parent_node: Node = host_node.get_parent()
	if remote_script == null or parent_node == null:
		return []
	for i in range(n):
		var clone: Node3D = remote_script.new() as Node3D
		if clone == null:
			continue
		clone.name = "JustsomeClone%d" % i
		parent_node.add_child(clone)
		clone.call("setup", 0, "paksum", "Justsome Clone")
		clone.call("set_clone", true, cfg)
		var side: float = float(i) - float(n - 1) * 0.5
		if n == 1:
			# v1.5.2: a lone clone pops out beside the caster (+1.2 m), not on top of him.
			side = 0.5
		clone.global_position = host_node.global_position + Vector3(side * 2.4, 0.0, 0.0)
		clone.call("start_local_clone", host_node, i, cfg)
		_offline_clones.append(clone)
	return _offline_clones


func _offline_match_active() -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	var gm := tree.get_first_node_in_group("game_mode")
	if gm == null:
		return false
	if gm.has_method("is_active"):
		return bool(gm.call("is_active"))
	return true


func _spawn_offline_if_needed() -> void:
	if cosmetic or _offline_clones.size() > 0:
		return
	if _offline_match_active():
		return
	spawn_offline_clones()


func stop_ult() -> void:
	in_ult = false
	_ult_left = 0.0
	_zone_label.visible = false


# --- timers -----------------------------------------------------------------

func _advance(delta: float) -> void:
	if _attack_time >= 0.0:
		_attack_time += delta
		if not _attack_hit_done and _attack_time >= ATTACK_HIT_TIME:
			_attack_hit_done = true
			_attack_hit()
		if _attack_time >= ATTACK_TIME:
			_attack_time = -1.0
			_attack_hit_done = false
			_envelope.visible = false
			_clear_area_indicator()

	if dashing:
		_dash_left -= delta
		if _dash_left <= 0.0:
			dashing = false

	if in_ult:
		_ult_left -= delta
		if _ult_left <= 0.0:
			stop_ult()

	if dashing:
		_ghost_timer -= delta
		if _ghost_timer <= 0.0:
			_ghost_timer = GHOST_INTERVAL
			_spawn_ghost()
	else:
		_ghost_timer = 0.0

	var moving: bool = _speed > 0.15 or dashing
	if moving:
		var rate: float = clampf(maxf(_speed, 4.0) / 2.4, 1.5, 3.8)
		_phase += delta * TAU * rate
	else:
		_phase = 0.0


# --- damage-area indicator ----------------------------------------------------

## Pure-visual red ground disc for the envelope swing (see
## attack_area_indicator.gd): a 1.45 m sphere 1 m in front of the feet, drawn
## flat on the ground under it. Auto-frees if the hit never lands.
func _show_attack_area() -> void:
	_clear_area_indicator()
	if not is_inside_tree() or _visual == null:
		return
	_area_indicator = AttackAreaIndicatorScript.spawn_following(self, self, _envelope_radius, 1.0, _visual, ATTACK_HIT_TIME + 0.3)


func _clear_area_indicator() -> void:
	if _area_indicator != null and is_instance_valid(_area_indicator):
		_area_indicator.finish()
	_area_indicator = null


func _exit_tree() -> void:
	_clear_area_indicator()
	for c in _offline_clones:
		if c != null and is_instance_valid(c):
			(c as Node).queue_free()
	_offline_clones.clear()


func _attack_hit() -> void:
	_clear_area_indicator()
	if cosmetic:
		return
	var origin: Vector3 = global_position
	var facing: Vector3 = -_visual.global_basis.z
	var center: Vector3 = origin + facing * 1.0 + Vector3(0.0, 0.9, 0.0)
	WorldDamage.hit(self, center, _envelope_radius, _envelope_damage, "paksum_envelope")
	for body in get_tree().get_nodes_in_group("kickable"):
		if body is Node3D and body.has_method("kick"):
			var off: Vector3 = (body as Node3D).global_position - center
			if Vector2(off.x, off.z).length() <= _envelope_radius and absf(off.y) <= 1.4:
				body.kick(facing, 1.3)


# --- pose -------------------------------------------------------------------

func _pose() -> void:
	_skel.reset_bone_poses()
	if _attack_time >= 0.0:
		_pose_attack()
	elif dashing:
		_pose_run(true)
	elif _speed > 0.15:
		_pose_run(false)
	else:
		_pose_stand()


func _pose_stand() -> void:
	# relaxed at the side
	_arm_pose("Left", 0.0, 74.0, 12.0)
	_arm_pose("Right", 0.0, 74.0, 12.0)


## Run-cycle legs: left thigh forward when s > 0, the trailing knee bends
## (heel kick). Shared by the run, dash and attack poses so the legs keep
## running while he moves.
func _run_legs() -> void:
	var s := sin(_phase)
	_set_rot("LeftUpLeg", PB.axis_delta(38.0 * s, 0.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-38.0 * s, 0.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-(14.0 + 58.0 * maxf(0.0, -s)), 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-(14.0 + 58.0 * maxf(0.0, s)), 0.0, 0.0))


## Neutral planted stance when standing still / attacking in place.
func _stance_legs() -> void:
	_set_rot("LeftUpLeg", PB.axis_delta(6.0, 0.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-6.0, 0.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-8.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-8.0, 0.0, 0.0))


func _pose_run(ears: bool) -> void:
	var s := sin(_phase)
	_run_legs()
	# forward lean
	_set_rot("Spine", PB.axis_delta(-4.0, 0.0, 0.0))
	_set_rot("Spine1", PB.axis_delta(-5.0, 0.0, 0.0))
	_set_rot("Spine2", PB.axis_delta(-4.0, 0.0, 0.0))
	if ears:
		# Hands up behind the ears, elbows out: IK straight to the ear points so
		# the pose does not depend on the armature rotation.
		_pose_arm("Left", _head_char + Vector3(-0.155, -0.012, 0.050), Vector3(-1.0, -0.5, 0.0))
		_pose_arm("Right", _head_char + Vector3(0.155, -0.012, 0.050), Vector3(1.0, -0.5, 0.0))
	else:
		# arms swing opposite to the legs, held close to the body
		_arm_pose("Left", 30.0 * s, 80.0, 68.0)
		_arm_pose("Right", -30.0 * s, 80.0, 68.0)


func _pose_attack() -> void:
	var t: float = _attack_time
	# wind-up (0 .. 0.18), strike (0.18 .. 0.28), recover (0.28 .. 0.55)
	var target: Vector3
	var swing: float
	if t < 0.18:
		var u: float = _smooth(t / 0.18)
		target = REST_HAND_R.lerp(Vector3(0.02, 0.60, 0.26), u)
		swing = lerpf(0.0, 1.0, u)
	elif t < ATTACK_HIT_TIME:
		var u2: float = (t - 0.18) / (ATTACK_HIT_TIME - 0.18)
		target = Vector3(0.02, 0.60, 0.26).lerp(Vector3(0.30, 0.30, -0.08), u2 * u2)
		swing = lerpf(1.0, 2.0, u2 * u2)
	else:
		var u3: float = clampf((t - ATTACK_HIT_TIME) / (ATTACK_TIME - ATTACK_HIT_TIME), 0.0, 1.0)
		target = Vector3(0.30, 0.30, -0.08).lerp(REST_HAND_R, _smooth(u3))
		swing = lerpf(2.0, 3.0, _smooth(u3))
	_pose_arm("Right", target, Vector3(0.2, -0.5, 0.8))
	_arm_pose("Left", 0.0, 70.0, 24.0)
	# the envelope leaves the hand at the end of the strike
	_attack_swing = swing
	var f: float = 0.0
	if t < 0.18:
		f = _smooth(t / 0.18)
	elif t < ATTACK_HIT_TIME:
		f = 1.0
	else:
		f = 1.0 - _smooth(clampf((t - ATTACK_HIT_TIME) / (ATTACK_TIME - ATTACK_HIT_TIME), 0.0, 1.0))
	_attack_weight = f
	# Normal attacks do not root him: keep the legs moving while he walks and
	# attacks, otherwise they stayed frozen at the rest pose.
	if _speed > 0.15 or dashing:
		_run_legs()
	else:
		_stance_legs()


var _attack_swing: float = 0.0
var _attack_weight: float = 0.0


## Two-bone IK for one arm. Targets are in character space (character-local);
## they are rotated into skeleton space here.
func _pose_arm(side: String, target: Vector3, hint: Vector3) -> void:
	var target_s: Vector3 = _rig_fix * target
	var hint_s: Vector3 = _rig_fix * hint
	var arm: int = int(_idx.get(side + "Arm", -1))
	var fore: int = int(_idx.get(side + "ForeArm", -1))
	var hand: int = int(_idx.get(side + "Hand", -1))
	if arm < 0 or fore < 0 or hand < 0:
		return
	var sh_pos: Vector3 = _rest_head[arm]
	var v1: Vector3 = _rest_head[fore] - _rest_head[arm]
	var v2: Vector3 = _rest_head[hand] - _rest_head[fore]
	var l1: float = v1.length()
	var l2: float = v2.length()
	var to_t: Vector3 = target_s - sh_pos
	var dist: float = clampf(to_t.length(), 0.02, l1 + l2 - 0.002)
	var dir_st: Vector3 = to_t.normalized()
	var cos_a: float = clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var a: float = acos(cos_a)
	var perp: Vector3 = hint_s - dir_st * hint_s.dot(dir_st)
	if perp.length() < 0.0001:
		perp = Vector3(0.0, -1.0, 0.0)
	perp = perp.normalized()
	var d_arm: Vector3 = (dir_st * cos(a) + perp * sin(a)).normalized()
	var elbow: Vector3 = sh_pos + d_arm * l1
	var hand_pos: Vector3 = sh_pos + dir_st * dist
	var d_fore: Vector3 = (hand_pos - elbow).normalized()

	var d_arm_q: Quaternion = _quat_between(v1.normalized(), d_arm)
	var d_fore_q: Quaternion = _quat_between(v2.normalized(), d_fore)

	var g_arm: Quaternion = d_arm_q * _rest_global[arm]
	var g_fore: Quaternion = d_fore_q * _rest_global[fore]
	var g_hand: Quaternion = d_fore_q * _rest_global[hand]
	var parent: int = _skel.get_bone_parent(arm)
	var g_parent: Quaternion = _rest_global[parent] if parent >= 0 else Quaternion.IDENTITY

	_skel.set_bone_pose_rotation(arm, g_parent.inverse() * g_arm)
	_skel.set_bone_pose_rotation(fore, g_arm.inverse() * g_fore)
	_skel.set_bone_pose_rotation(hand, g_fore.inverse() * g_hand)


func _quat_between(a: Vector3, b: Vector3) -> Quaternion:
	a = a.normalized()
	b = b.normalized()
	var d: float = clampf(a.dot(b), -1.0, 1.0)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var axis: Vector3 = a.cross(Vector3.UP)
		if axis.length() < 0.001:
			axis = a.cross(Vector3.RIGHT)
		return Quaternion(axis.normalized(), PI)
	return Quaternion(a.cross(b).normalized(), acos(d))


func _smooth(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


# --- pose helpers (character-space deltas) ----------------------------------

func _set_rot(suffix: String, delta: Quaternion) -> void:
	var i: int = int(_idx.get(suffix, -1))
	if i < 0:
		return
	# delta is expressed in character space; Pakzi's skeleton is rotated, so map
	# it into skeleton space first.
	var q: Quaternion = _rig_fix * delta * _rig_fix.inverse()
	_skel.set_bone_pose_rotation(i, PB.local_for(_space, _skel, i, q))


func _arm_pose(side: String, arm_deg: float, roll_deg: float, elbow_deg: float, yaw_deg: float = 0.0) -> void:
	# Character-space arm convention: roll +74 lowers the arm to the side,
	# arm_deg > 0 swings it forward, elbow folds the forearm up.
	var sgn: float = 1.0 if side == "Left" else -1.0
	_set_rot(side + "Shoulder", PB.axis_delta(-arm_deg * 0.28, roll_deg * 0.28 * sgn, yaw_deg * 0.28 * sgn))
	_set_rot(side + "Arm", PB.axis_delta(-arm_deg * 0.72, roll_deg * 0.72 * sgn, yaw_deg * 0.72 * sgn))
	var fo: int = int(_idx.get(side + "ForeArm", -1))
	if fo < 0:
		return
	# PB.straighten_delta is already in skeleton space; the elbow delta is
	# character space and has to be mapped through RIG_FIX first.
	var elbow_q: Quaternion = _rig_fix * PB.axis_delta(-elbow_deg, 0.0, 0.0) * _rig_fix.inverse()
	var fold: Quaternion = elbow_q * PB.straighten_delta(_space, _skel, fo)
	_skel.set_bone_pose_rotation(fo, PB.local_for(_space, _skel, fo, fold))


# --- held props -------------------------------------------------------------

func _palm_world(side: String) -> Vector3:
	var hand: int = int(_idx.get(side + "Hand", -1))
	var fore: int = int(_idx.get(side + "ForeArm", -1))
	if hand < 0 or fore < 0:
		return global_position
	var hand_pos: Vector3 = _skel.get_bone_global_pose(hand).origin
	var dir: Vector3 = (hand_pos - _skel.get_bone_global_pose(fore).origin).normalized()
	return _skel.global_transform * (hand_pos + dir * 0.055)


func _facing_basis() -> Basis:
	return Basis(Vector3.UP, _visual.global_rotation.y + PI)


func _update_props() -> void:
	if _envelope:
		_envelope.visible = _attack_time >= 0.0
		if _envelope.visible:
			var palm: Vector3 = _palm_world("Right")
			var swing_w: float = _attack_weight
			# windup: letter raised up/back; strike: swung forward/down
			var rot_x: float = lerpf(-1.9, 1.25, swing_w)
			var rot_z: float = lerpf(0.5, -0.5, swing_w)
			var b: Basis = _facing_basis() * Basis(Vector3.RIGHT, rot_x) * Basis(Vector3.BACK, rot_z)
			_envelope.global_transform = Transform3D(b, palm)
	if _zone_label:
		_zone_label.visible = in_ult
		if in_ult:
			_zone_label.global_position = _skel.global_transform * Vector3(0.0, 1.22, 0.0)


func _spawn_ghost() -> void:
	var body_parent: Node = _visual.get_parent()
	if body_parent == null or _model == null:
		return
	# After-images have to stay where they were left: parent them to the world
	# (the player's parent), not to the player, or they ride along with him.
	var world_parent: Node = body_parent.get_parent()
	if world_parent == null:
		world_parent = body_parent
	var clone: Node3D = _model.duplicate() as Node3D
	if clone == null:
		return
	world_parent.add_child(clone)
	clone.global_transform = _model.global_transform
	var gs := clone.find_child("Skeleton3D", true, false) as Skeleton3D
	if gs != null:
		var n: int = mini(gs.get_bone_count(), _skel.get_bone_count())
		for i in n:
			gs.set_bone_pose_position(i, _skel.get_bone_pose_position(i))
			gs.set_bone_pose_rotation(i, _skel.get_bone_pose_rotation(i))
			gs.set_bone_pose_scale(i, _skel.get_bone_pose_scale(i))
		gs.force_update_all_bone_transforms()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(GHOST_COLOR.r, GHOST_COLOR.g, GHOST_COLOR.b, 0.42)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var meshes: Array[MeshInstance3D] = []
	var sources: Array = _model.find_children("*", "MeshInstance3D", true, false)
	var src_idx: int = 0
	for child in clone.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		# First person cuts the head out of the LOCAL player's mesh only; the
		# after-image is a free-standing world copy and must keep its head.
		if src_idx < sources.size():
			var src := sources[src_idx] as MeshInstance3D
			if src != null and src.has_meta("fp_orig_mesh"):
				mi.mesh = src.get_meta("fp_orig_mesh")
				mi.remove_meta("fp_cutout")
				mi.remove_meta("fp_orig_mesh")
		src_idx += 1
		mi.material_overlay = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.transparency = 0.0
		meshes.append(mi)
	var tw := clone.create_tween()
	tw.set_parallel(true)
	for mi in meshes:
		tw.tween_property(mi, "transparency", 1.0, GHOST_LIFE)
	tw.chain().tween_callback(clone.queue_free)


# --- prop construction ------------------------------------------------------

func _build_props() -> void:
	_envelope = _make_envelope()
	add_child(_envelope)
	_envelope.visible = false
	_zone_label = Label3D.new()
	_zone_label.text = "ZONE"
	_zone_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_zone_label.no_depth_test = true
	_zone_label.pixel_size = 0.0045
	_zone_label.font_size = 64
	_zone_label.modulate = Color(1.0, 0.85, 0.25)
	_zone_label.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	_zone_label.outline_size = 14
	_zone_label.position = Vector3(0.0, 2.05, 0.0)
	_zone_label.visible = false
	add_child(_zone_label)


func _make_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	return m


## A giant cream envelope with a red wax seal, gripped at its bottom edge like a
## sword (local origin = grip point, letter extends up +Y).
func _make_envelope() -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(0.52, 1.25, 0.07)
	body.mesh = bb
	body.position = Vector3(0.0, 0.60, 0.0)
	body.material_override = _make_material(CREAM)
	root.add_child(body)
	# slightly darker border back plate
	var plate := MeshInstance3D.new()
	var pb := BoxMesh.new()
	pb.size = Vector3(0.56, 1.29, 0.05)
	plate.mesh = pb
	plate.position = Vector3(0.0, 0.60, -0.012)
	plate.material_override = _make_material(CREAM_DARK)
	root.add_child(plate)
	# triangular flap pointing down (front face, +Z)
	var flap := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(0.52, 0.46, 0.05)
	prism.left_to_right = 0.5
	flap.mesh = prism
	flap.position = Vector3(0.0, 0.52, 0.045)
	flap.rotation_degrees = Vector3(180.0, 0.0, 0.0)
	flap.material_override = _make_material(CREAM_DARK)
	root.add_child(flap)
	# red wax seal, planted where the flap tip meets the body
	var seal := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.095
	cyl.bottom_radius = 0.095
	cyl.height = 0.04
	cyl.radial_segments = 16
	seal.mesh = cyl
	seal.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	seal.position = Vector3(0.0, 0.66, 0.06)
	seal.material_override = _make_material(WAX)
	root.add_child(seal)
	var seal_in := MeshInstance3D.new()
	var cyl2 := CylinderMesh.new()
	cyl2.top_radius = 0.06
	cyl2.bottom_radius = 0.06
	cyl2.height = 0.05
	cyl2.radial_segments = 12
	seal_in.mesh = cyl2
	seal_in.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	seal_in.position = Vector3(0.0, 0.66, 0.062)
	seal_in.material_override = _make_material(WAX_DARK)
	root.add_child(seal_in)
	return root

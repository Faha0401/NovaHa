extends Node3D
##
## Fulk's procedural rig (Fulk.glb ships a rigged skeleton but no animations).
##
##  - idle      : strongman "most muscular" flex pose (2nd reference photo).
##  - walking   : double-biceps flex with a run cycle on the legs (1st photo).
##  - normal atk: a heavy right-handed punch; controller aims the torso at the
##                cursor. Sphere damage in front.
##  - special   : overhead wind-up then bends the whole upper body down into a
##                ground slam. Sphere damage + a cracked-floor sticker for 5 s.
##  - ultimate  : 2 s Hulk mode - the character turns very green, the player
##                controller grants a huge jump boost, and pressing attack while
##                airborne with the cursor resting on something dashes him at the
##                aim point and ends in a much bigger sphere slam. The ult stays
##                active so he can jump + attack again while it lasts.
##

const PB := preload("res://scripts/characters/pose_builder.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")
const RamWaveScript := preload("res://scripts/characters/fulk_ram_wave.gd")
const BalanceScript := preload("res://autoload/balance.gd")

## Fulk's skeleton-local space is rotated 90 deg about Y relative to the
## character (rest T-pose arms run along +-Z, face along +X). Character-space
## deltas / IK targets are mapped through this rotation first.
const RIG_FIX := Quaternion(Vector3.UP, -PI * 0.5)

const ATTACK_TIME := 0.5
const ATTACK_HIT_TIME := 0.2
const ATTACK_DAMAGE := 110.0
const ATTACK_RADIUS := 1.5

const SLAM_TIME := 1.0
const SLAM_HIT_TIME := 0.48
const SLAM_DAMAGE := 140.0
const SLAM_RADIUS := 2.4

const ULT_TIME := 5.0
const ULT_SLAM_DAMAGE := 230.0
const ULT_SLAM_RADIUS := 4.5
## Camera shake (metres of H/V offset, seconds) sent to every player on a slam.
const SLAM_SHAKE := 0.10
const SLAM_SHAKE_TIME := 0.35
const ULT_SLAM_SHAKE := 0.26
const ULT_SLAM_SHAKE_TIME := 0.55

## Charge ram (v1.5 Q, K'Sante-W style): a short rooted wind-up (football
## lineman crouch, hands glowing) then a fast straight ram. The controller
## moves the body and sweeps the hits; the rig animates and shows the air wave.
const RAM_WINDUP := 0.55
const RAM_DASH_TIME := 0.42
const RAM_SPEED := 30.0
const RAM_RADIUS := 3.2
const RAM_DAMAGE := 180.0
const RAM_SHAKE := 0.16
const RAM_SHAKE_TIME := 0.38


const GREEN := Color(0.08, 0.82, 0.16, 0.74)

## Hands tucked in front of the chest, elbows out — lineman waiting for the snap.
const RAM_HAND_L := Vector3(-0.070, 0.400, -0.150)
const RAM_HAND_R := Vector3(0.070, 0.400, -0.150)
const RAM_ELBOW_L := Vector3(-1.0, 0.05, -0.25)
const RAM_ELBOW_R := Vector3(1.0, 0.05, -0.25)
## Driving forward through the line: hands push ahead, elbows tucked.
const RAM_DASH_HAND_L := Vector3(-0.085, 0.450, -0.185)
const RAM_DASH_HAND_R := Vector3(0.085, 0.450, -0.185)
const RAM_DASH_ELBOW_L := Vector3(-0.9, 0.10, -0.30)
const RAM_DASH_ELBOW_R := Vector3(0.9, 0.10, -0.30)

# Dev balance overrides (config/balance.json `fulk.*`); default to the consts.
var _punch_damage: float = ATTACK_DAMAGE
var _punch_radius: float = ATTACK_RADIUS
var _slam_damage: float = SLAM_DAMAGE
var _slam_radius: float = SLAM_RADIUS
var _ult_slam_damage: float = ULT_SLAM_DAMAGE
var _ult_slam_radius: float = ULT_SLAM_RADIUS
var _ult_duration: float = ULT_TIME
var _ram_windup: float = RAM_WINDUP
var _ram_dash_time: float = RAM_DASH_TIME
var _ram_speed: float = RAM_SPEED
var _ram_radius: float = RAM_RADIUS
var _ram_damage: float = RAM_DAMAGE


func _init() -> void:
	_ult_duration = BalanceScript.num("fulk.ult_duration", ULT_TIME)
	_punch_damage = BalanceScript.num("fulk.punch_damage", ATTACK_DAMAGE)
	_punch_radius = BalanceScript.num("fulk.punch_radius", ATTACK_RADIUS)
	_slam_damage = BalanceScript.num("fulk.slam_damage", SLAM_DAMAGE)
	_slam_radius = BalanceScript.num("fulk.slam_radius", SLAM_RADIUS)
	_ult_slam_damage = BalanceScript.num("fulk.ult_slam_damage", ULT_SLAM_DAMAGE)
	_ult_slam_radius = BalanceScript.num("fulk.ult_slam_radius", ULT_SLAM_RADIUS)
	_ram_windup = BalanceScript.num("fulk.ram_windup", RAM_WINDUP)
	_ram_dash_time = BalanceScript.num("fulk.ram_dash_time", RAM_DASH_TIME)
	_ram_speed = BalanceScript.num("fulk.ram_speed", RAM_SPEED)
	_ram_radius = BalanceScript.num("fulk.ram_radius", RAM_RADIUS)
	_ram_damage = BalanceScript.num("fulk.ram_damage", RAM_DAMAGE)

const BONE_SUFFIXES: Array = [
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot",
	"RightUpLeg", "RightLeg", "RightFoot",
]

# Arm targets in CHARACTER space (x right, y up, z back; front = -z), model
# units (0.98 m model -> x1.75 in game).
const STAND_HAND_L := Vector3(-0.115, 0.415, -0.095)
const STAND_HAND_R := Vector3(0.115, 0.415, -0.095)
const STAND_ELBOW_L := Vector3(-1.0, 0.25, 0.05)
const STAND_ELBOW_R := Vector3(1.0, 0.25, 0.05)

const FLEX_HAND_L := Vector3(-0.185, 0.545, -0.020)
const FLEX_HAND_R := Vector3(0.185, 0.545, -0.020)
const FLEX_ELBOW_L := Vector3(-1.0, 0.0, 0.0)
const FLEX_ELBOW_R := Vector3(1.0, 0.0, 0.0)

const SLAM_UP_HAND_L := Vector3(-0.070, 0.680, 0.020)
const SLAM_UP_HAND_R := Vector3(0.070, 0.680, 0.020)
const SLAM_UP_ELBOW_L := Vector3(-0.7, 0.4, 0.2)
const SLAM_UP_ELBOW_R := Vector3(0.7, 0.4, 0.2)
const SLAM_DOWN_HAND_L := Vector3(-0.095, 0.230, -0.155)
const SLAM_DOWN_HAND_R := Vector3(0.095, 0.230, -0.155)
const SLAM_DOWN_ELBOW_L := Vector3(-0.8, 0.2, -0.1)
const SLAM_DOWN_ELBOW_R := Vector3(0.8, 0.2, -0.1)

const PUNCH_WINDUP_R := Vector3(0.110, 0.430, 0.110)
const PUNCH_HIT_R := Vector3(0.030, 0.455, -0.150)
const GUARD_HAND_L := Vector3(-0.090, 0.450, -0.090)
const GUARD_ELBOW_L := Vector3(-1.0, 0.0, -0.3)

const DASH_HAND_L := Vector3(-0.100, 0.400, 0.080)
const DASH_HAND_R := Vector3(0.100, 0.400, 0.080)
const DASH_ELBOW_L := Vector3(-0.9, 0.2, 0.3)
const DASH_ELBOW_R := Vector3(0.9, 0.2, 0.3)

var in_ult: bool = false
var dashing: bool = false
var slam_big: bool = false
## Set on the rig of a RemotePlayer mirroring another player: the animation
## (and camera shake) plays the same, but hits deal no damage and kick nothing.
var cosmetic: bool = false

var _skel: Skeleton3D
var _model: Node3D
var _visual: Node3D
## Red ground disc showing the current attack hit area (pure visual, see
## attack_area_indicator.gd); created on wind-up and removed when the hit lands.
var _area_indicator = null
var _space: Dictionary = {}
var _idx: Dictionary = {}
var _bone_count: int = 0
var _rest_rot: Array[Quaternion] = []
var _rest_global: Array[Quaternion] = []
var _rest_head: Array[Vector3] = []
var _rig_fix: Quaternion = Quaternion.IDENTITY
var _head_char: Vector3 = Vector3(0.0, 0.55, 0.0)

var _speed: float = 0.0
var _phase: float = 0.0
var _attack_time: float = -1.0
var _attack_hit_done: bool = false
var _slam_time: float = -1.0
var _slam_hit_done: bool = false
var _slam_big: bool = false
var _ult_left: float = 0.0
var _dash_left: float = 0.0
var _green_overlay: StandardMaterial3D
var _green_on: bool = false

var _ram_time: float = -1.0
var _ram_wind: float = 0.55
var _ram_dash: float = 0.42
var _ram_len: float = 12.6
var _ram_hit_done: bool = false
var _ram_wave: Node3D = null
var _ram_glow: MeshInstance3D = null
var _ram_glow_mat: StandardMaterial3D = null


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

	for suffix in BONE_SUFFIXES:
		for i in _bone_count:
			if _skel.get_bone_name(i).ends_with(suffix):
				_idx[suffix] = i
				break
	# Detect the 90-degree armature rotation from the rest T-pose.
	var arm_bone: int = int(_idx.get("LeftArm", -1))
	if arm_bone >= 0:
		var hand_bone: int = int(_idx.get("LeftHand", -1))
		if hand_bone >= 0:
			var span: Vector3 = _rest_head[hand_bone] - _rest_head[arm_bone]
			if absf(span.z) > absf(span.x):
				_rig_fix = RIG_FIX
	var head_bone: int = int(_idx.get("Head", -1))
	if head_bone >= 0:
		_head_char = _rig_fix.inverse() * _rest_head[head_bone]
	_green_overlay = StandardMaterial3D.new()
	_green_overlay.albedo_color = GREEN
	_green_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_green_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_green_overlay.cull_mode = BaseMaterial3D.CULL_DISABLED


func _process(delta: float) -> void:
	if _skel == null:
		return
	_advance(delta)
	_pose()
	_skel.force_update_all_bone_transforms()
	_update_green()


# --- public triggers --------------------------------------------------------

func set_speed(speed: float) -> void:
	_speed = speed


func start_attack() -> bool:
	if _attack_time >= 0.0 or _slam_time >= 0.0:
		return false
	_attack_time = 0.0
	_attack_hit_done = false
	_show_attack_area(_punch_radius, 0.7, ATTACK_HIT_TIME)
	Sfx.play_at("sfx_fulk_punch", global_position + Vector3(0.0, 0.9, 0.0),
		-3.0, randf_range(0.96, 1.04), 6.0, 30.0)
	return true


func start_slam(big: bool = false) -> bool:
	if _slam_time >= 0.0 or _attack_time >= 0.0:
		return false
	_slam_time = 0.0
	_slam_hit_done = false
	_slam_big = big
	var radius: float = _ult_slam_radius if big else _slam_radius
	_show_attack_area(radius, 0.5 + radius * 0.25, SLAM_HIT_TIME)
	return true


func start_ult() -> bool:
	if in_ult:
		return false
	in_ult = true
	_ult_left = _ult_duration
	Sfx.play_at("sfx_fulk_transform", global_position + Vector3(0.0, 0.9, 0.0),
		0.0, 1.0, 9.0, 40.0)
	return true


func stop_ult() -> void:
	in_ult = false
	_ult_left = 0.0


func start_dash(seconds: float, target: Vector3 = Vector3.ZERO, has_target: bool = false) -> void:
	dashing = true
	_dash_left = seconds
	# Hulk-ult dash: the big slam disc is painted at the LANDING SPOT (the aim
	# point under the cursor) instead of following the flying body; removed by
	# ultimate_slam_effect(). Without a known target (remote dash fx that has
	# no position) fall back to following him.
	if in_ult:
		_clear_area_indicator()
		if has_target and is_inside_tree():
			var f: Vector3 = _facing_flat()
			var center: Vector3 = target + f * (0.5 + _ult_slam_radius * 0.25)
			_area_indicator = AttackAreaIndicatorScript.spawn_at(self, center, _ult_slam_radius, seconds + 0.6)
		else:
			_show_attack_area(_ult_slam_radius, 0.5 + _ult_slam_radius * 0.25, seconds + 0.6)


func stop_dash() -> void:
	dashing = false
	_dash_left = 0.0


## Charge ram (Q, v1.5). Stand-off crouch for `windup` s (the controller keeps
## him rooted and reports the damage guard) then launch along `dir` for
## `dash_time` s. The controller moves the body and sweeps the hits along the
## lane; the rig animates the crouch + drive, paints the air-wave lane (the
## real hit area) and fires the smashing impact when the timer runs out.
func start_ram(dir: Vector3, windup: float = -1.0, dash_time: float = -1.0) -> bool:
	if _ram_time >= 0.0 or _slam_time >= 0.0 or dashing:
		return false
	# Q may interrupt a normal punch that is still playing.
	if _attack_time >= 0.0:
		_attack_time = -1.0
		_attack_hit_done = false
		_clear_area_indicator()
	if windup < 0.0:
		windup = _ram_windup
	if dash_time < 0.0:
		dash_time = _ram_dash_time
	_ram_time = 0.0
	_ram_wind = maxf(windup, 0.02)
	_ram_dash = maxf(dash_time, 0.05)
	_ram_len = maxf(_ram_speed * _ram_dash, 0.5)
	_ram_hit_done = false
	face_dir(dir)
	_ensure_ram_glow()
	if _ram_glow != null:
		_ram_glow.visible = true
		_ram_glow.scale = Vector3.ONE * 0.5
	_show_ram_wave(dir)
	Sfx.play_at("sfx_fulk_transform", global_position + Vector3(0.0, 0.9, 0.0),
		-8.0, 1.3, 8.0, 30.0)
	return true


func stop_ram() -> void:
	# `_ram_hit_done` is intentionally kept until the next start_ram() so
	# callers/probes can tell whether the last ram landed its smash.
	_ram_time = -1.0
	_clear_ram_wave()
	if _ram_glow != null:
		_ram_glow.visible = false


## Blocked by a wall mid-dash: land the smash right now and stop the ram.
func ram_impact_now() -> void:
	if _ram_time >= 0.0 and not _ram_hit_done:
		_ram_hit()
	stop_ram()


func is_ram_active() -> bool:
	return _ram_time >= 0.0


# --- damage-area indicator ----------------------------------------------------

## Pure-visual red ground disc for the current wind-up (see
## attack_area_indicator.gd). Follows this rig and offsets along the facing
## direction by the same amount as the real hit sphere. `safety_time` auto-frees
## the disc if the hit never lands (stun/cancel/disconnect).
func _show_attack_area(radius: float, facing_offset: float, safety_time: float) -> void:
	_clear_area_indicator()
	if not is_inside_tree() or _visual == null:
		return
	_area_indicator = AttackAreaIndicatorScript.spawn_following(self, self, radius, facing_offset, _visual, safety_time + 0.35)


func _clear_area_indicator() -> void:
	if _area_indicator != null and is_instance_valid(_area_indicator):
		_area_indicator.finish()
	_area_indicator = null


func _exit_tree() -> void:
	_clear_area_indicator()
	_clear_ram_wave()


func face_dir(dir: Vector3) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() > 0.01:
		_visual.rotation.y = atan2(-flat.x, -flat.z)


# --- timers -----------------------------------------------------------------

func _advance(delta: float) -> void:
	if _ult_left > 0.0:
		_ult_left -= delta
		if _ult_left <= 0.0:
			in_ult = false

	if _attack_time >= 0.0:
		_attack_time += delta
		if not _attack_hit_done and _attack_time >= ATTACK_HIT_TIME:
			_attack_hit_done = true
			_attack_hit()
		if _attack_time >= ATTACK_TIME:
			_attack_time = -1.0
			_attack_hit_done = false
			_clear_area_indicator()

	if _slam_time >= 0.0:
		_slam_time += delta
		if not _slam_hit_done and _slam_time >= SLAM_HIT_TIME:
			_slam_hit_done = true
			_slam_hit()
		if _slam_time >= SLAM_TIME:
			_slam_time = -1.0
			_slam_hit_done = false
			_clear_area_indicator()

	if dashing:
		_dash_left -= delta
		if _dash_left <= 0.0:
			dashing = false

	if _ram_time >= 0.0:
		_ram_time += delta
		if _ram_time >= _ram_wind + _ram_dash:
			if not _ram_hit_done:
				_ram_hit()
			stop_ram()

	var moving: bool = _speed > 0.15 or dashing
	if moving:
		var rate: float = clampf(maxf(_speed, 4.0) / 2.4, 1.5, 3.8)
		_phase += delta * TAU * rate
	else:
		_phase = 0.0


func _attack_hit() -> void:
	_clear_area_indicator()
	if cosmetic:
		return
	var facing: Vector3 = _facing_flat()
	var center: Vector3 = global_position + facing * 0.7 + Vector3(0.0, 0.35, 0.0)
	WorldDamage.hit(self, center, _punch_radius, _punch_damage, "fulk_punch")
	_kick_near(center, facing, _punch_radius)


func _slam_hit() -> void:
	_clear_area_indicator()
	var facing: Vector3 = _facing_flat()
	var big: bool = _slam_big
	var radius: float = _ult_slam_radius if big else _slam_radius
	var damage: float = _ult_slam_damage if big else _slam_damage
	# Sphere range: a point in front of the feet; damage_at compares against
	# each shard's AABB in 3D, so the hit volume is a real sphere.
	var center: Vector3 = global_position + facing * (0.5 + radius * 0.25) + Vector3(0.0, 0.35, 0.0)
	if not cosmetic:
		WorldDamage.hit(self, center, radius, damage, "fulk_ult_slam" if big else "fulk_slam")
		_kick_near(center, facing, radius)
	# World-wide camera shake: every player (Fulk included) in "playable".
	get_tree().call_group("playable", "add_camera_shake",
		ULT_SLAM_SHAKE if big else SLAM_SHAKE,
		ULT_SLAM_SHAKE_TIME if big else SLAM_SHAKE_TIME)
	# Normal slam and the much heavier ult slam have their own sounds.
	Sfx.play_at("sfx_fulk_ult_slam" if big else "sfx_fulk_slam_impact", center, 2.0, 1.0, 9.0 if big else 8.0, 40.0 if big else 36.0)


## Hulk-ult dash impact: only the big sphere slam effect, no extra attack
## motion (the dash itself is the motion). Called by the controller when the
## dash reaches its aim point or gets blocked by a wall/building.
func ultimate_slam_effect() -> void:
	_clear_area_indicator()
	var facing: Vector3 = _facing_flat()
	var center: Vector3 = global_position + facing * (0.5 + _ult_slam_radius * 0.25) + Vector3(0.0, 0.35, 0.0)
	if not cosmetic:
		WorldDamage.hit(self, center, _ult_slam_radius, _ult_slam_damage, "fulk_ult_slam")
		_kick_near(center, facing, _ult_slam_radius)
	get_tree().call_group("playable", "add_camera_shake", ULT_SLAM_SHAKE, ULT_SLAM_SHAKE_TIME)
	Sfx.play_at("sfx_fulk_ult_slam", center, 2.0, 1.0, 9.0, 40.0)


## Charge ram impact: world smash right in front of him, camera shake, slam
## sound. PvP damage is swept by the controller along the lane (fulk_ram).
func _ram_hit() -> void:
	_ram_hit_done = true
	_clear_ram_wave()
	if _ram_glow != null:
		_ram_glow.visible = false
	var facing: Vector3 = _facing_flat()
	var center: Vector3 = global_position + facing * 0.6 + Vector3(0.0, 0.4, 0.0)
	if not cosmetic:
		WorldDamage.hit(self, center, _ram_radius, _ram_damage, "")
		_kick_near(center, facing, _ram_radius)
	get_tree().call_group("playable", "add_camera_shake", RAM_SHAKE, RAM_SHAKE_TIME)
	Sfx.play_at("sfx_fulk_slam_impact", center, 2.0, 1.0, 8.0, 36.0)


## Air-wave lane (pure visual, the real hit area): spawned at the feet of the
## caster along the dash direction. Removed early if the ram ends.
func _show_ram_wave(dir: Vector3) -> void:
	_clear_ram_wave()
	if not is_inside_tree() or not visible:
		return
	var parent: Node = get_tree().current_scene
	if parent == null:
		parent = get_parent()
	if parent == null:
		return
	var wave: Node3D = RamWaveScript.new()
	wave.add_to_group("fulk_ram_wave")
	parent.add_child(wave)
	_ram_wave = wave
	wave.call("setup", global_position, dir, _ram_radius, _ram_len, _ram_wind, _ram_dash)


func _clear_ram_wave() -> void:
	if _ram_wave != null and is_instance_valid(_ram_wave):
		_ram_wave.call("finish")
	_ram_wave = null


## Small cyan-white orb between the hands during the wind-up (builds with the
## charge). Pure cosmetic child of the rig.
func _ensure_ram_glow() -> void:
	if _ram_glow != null and is_instance_valid(_ram_glow):
		return
	_ram_glow = MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.09
	mesh.height = 0.18
	mesh.radial_segments = 16
	mesh.rings = 8
	_ram_glow.mesh = mesh
	_ram_glow_mat = StandardMaterial3D.new()
	_ram_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ram_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ram_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_ram_glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ram_glow_mat.albedo_color = Color(0.55, 0.90, 1.0, 0.85)
	_ram_glow.material_override = _ram_glow_mat
	_ram_glow.position = Vector3(0.0, 0.74, -0.27)
	_ram_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ram_glow.visible = false
	add_child(_ram_glow)


func _kick_near(center: Vector3, facing: Vector3, radius: float) -> void:
	for body in get_tree().get_nodes_in_group("kickable"):
		if body is Node3D and body.has_method("kick"):
			var off: Vector3 = (body as Node3D).global_position - center
			if Vector2(off.x, off.z).length() <= radius and absf(off.y) <= 1.6:
				body.kick(facing, 1.4)


func _facing_flat() -> Vector3:
	var f: Vector3 = -_visual.global_basis.z
	f.y = 0.0
	if f.length() < 0.01:
		return Vector3.FORWARD
	return f.normalized()


# --- pose -------------------------------------------------------------------

func _pose() -> void:
	_skel.reset_bone_poses()
	if _slam_time >= 0.0:
		_pose_slam()
	elif _attack_time >= 0.0:
		_pose_attack()
	elif _ram_time >= 0.0:
		_pose_ram()
	elif dashing:
		_pose_dash()
	elif _speed > 0.15 or in_ult:
		# walking / hulk running: double-biceps flex on the arms, run cycle legs
		if in_ult and _speed <= 0.15:
			_pose_flex(false)
		else:
			_pose_flex(true)
	else:
		_pose_flex(false)


## Strongman "most muscular" flex when static; with legs walking when moving.
func _pose_flex(walking: bool) -> void:
	if walking:
		_run_legs()
		_spine(-4.0, -5.0, -4.0)
	else:
		# wide stance, slightly bent knees, hunched chest
		_set_rot("LeftUpLeg", PB.axis_delta(3.0, -7.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(3.0, 7.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-9.0, 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-9.0, 0.0, 0.0))
		_spine(-7.0, -6.0, -4.0)
	if walking:
		# double biceps up while legs run
		_pose_arm("Left", FLEX_HAND_L, FLEX_ELBOW_L)
		_pose_arm("Right", FLEX_HAND_R, FLEX_ELBOW_R)
	else:
		# fists in front of the chest, elbows flared out
		_pose_arm("Left", STAND_HAND_L, STAND_ELBOW_L)
		_pose_arm("Right", STAND_HAND_R, STAND_ELBOW_R)


func _pose_dash() -> void:
	_run_legs()
	_spine(-12.0, -12.0, -8.0)
	_pose_arm("Left", DASH_HAND_L, DASH_ELBOW_L)
	_pose_arm("Right", DASH_HAND_R, DASH_ELBOW_R)


## Charge ram: lineman crouch (referenced football charge photo) for the
## wind-up, then a low forward drive with the hands clamped in front.
func _pose_ram() -> void:
	var winding: bool = _ram_time < _ram_wind
	if winding:
		var u: float = clampf(_ram_time / maxf(_ram_wind, 0.01), 0.0, 1.0)
		var k: float = 1.0 - (1.0 - u) * (1.0 - u)
		# Deep, wide, weight-forward stance: knees bent, torso hunched over.
		_set_rot("LeftUpLeg", PB.axis_delta(8.0 + 22.0 * k, -13.0, 0.0))
		_set_rot("RightUpLeg", PB.axis_delta(8.0 + 22.0 * k, 13.0, 0.0))
		_set_rot("LeftLeg", PB.axis_delta(-(14.0 + 34.0 * k), 0.0, 0.0))
		_set_rot("RightLeg", PB.axis_delta(-(14.0 + 34.0 * k), 0.0, 0.0))
		_set_rot("LeftFoot", PB.axis_delta(6.0 + 12.0 * k, 0.0, 0.0))
		_set_rot("RightFoot", PB.axis_delta(6.0 + 12.0 * k, 0.0, 0.0))
		_spine(-8.0 - 12.0 * k, -5.0 - 8.0 * k, -3.0 - 5.0 * k)
		# Drop the hips a bit so the crouch reads; the feet stay planted.
		var hips: int = int(_idx.get("Hips", -1))
		if hips >= 0:
			_skel.set_bone_pose_position(hips,
				_skel.get_bone_pose_position(hips) + Vector3(0.0, -(0.02 + 0.07 * k), 0.0))
		var tuck: float = 0.02 * k
		_pose_arm("Left", RAM_HAND_L + Vector3(0.0, tuck, 0.0), RAM_ELBOW_L)
		_pose_arm("Right", RAM_HAND_R + Vector3(0.0, tuck, 0.0), RAM_ELBOW_R)
		if _ram_glow != null:
			_ram_glow.visible = true
			_ram_glow.scale = Vector3.ONE * (0.5 + 0.55 * k)
	else:
		# Driving through the line: fast run cycle, torso low, hands rammed
		# forward, head tucked down behind the shoulders.
		if _ram_glow != null:
			_ram_glow.visible = false
		_run_legs()
		_spine(-18.0, -12.0, -8.0)
		_pose_arm("Left", RAM_DASH_HAND_L, RAM_DASH_ELBOW_L)
		_pose_arm("Right", RAM_DASH_HAND_R, RAM_DASH_ELBOW_R)


func _pose_attack() -> void:
	# Normal attack: both arms swing up (flex gesture kept) and the WHOLE
	# upper body bends forward to hammer them down onto the ground.
	var t: float = _attack_time
	var lean: float
	var rec: float = 0.0
	var tgt_l: Vector3
	var tgt_r: Vector3
	var elb_l: Vector3
	var elb_r: Vector3
	if t < 0.12:
		var u: float = _smooth(clampf(t / 0.12, 0.0, 1.0))
		lean = 12.0 * u
		tgt_l = STAND_HAND_L.lerp(SLAM_UP_HAND_L, u)
		tgt_r = STAND_HAND_R.lerp(SLAM_UP_HAND_R, u)
		elb_l = STAND_ELBOW_L.lerp(SLAM_UP_ELBOW_L, u)
		elb_r = STAND_ELBOW_R.lerp(SLAM_UP_ELBOW_R, u)
	elif t < ATTACK_HIT_TIME:
		var u2: float = clampf((t - 0.12) / (ATTACK_HIT_TIME - 0.12), 0.0, 1.0)
		u2 = u2 * u2
		lean = 12.0 - 52.0 * u2
		tgt_l = SLAM_UP_HAND_L.lerp(SLAM_DOWN_HAND_L, u2)
		tgt_r = SLAM_UP_HAND_R.lerp(SLAM_DOWN_HAND_R, u2)
		elb_l = SLAM_UP_ELBOW_L.lerp(SLAM_DOWN_ELBOW_L, u2)
		elb_r = SLAM_UP_ELBOW_R.lerp(SLAM_DOWN_ELBOW_R, u2)
	else:
		var u3: float = clampf((t - ATTACK_HIT_TIME) / (ATTACK_TIME - ATTACK_HIT_TIME), 0.0, 1.0)
		rec = _smooth(u3)
		lean = -40.0 * (1.0 - rec)
		tgt_l = SLAM_DOWN_HAND_L.lerp(STAND_HAND_L, rec)
		tgt_r = SLAM_DOWN_HAND_R.lerp(STAND_HAND_R, rec)
		elb_l = SLAM_DOWN_ELBOW_L.lerp(STAND_ELBOW_L, rec)
		elb_r = SLAM_DOWN_ELBOW_R.lerp(STAND_ELBOW_R, rec)
	_spine(lean * 0.42, lean * 0.36, lean * 0.30)
	_pose_arm("Left", tgt_l, elb_l)
	_pose_arm("Right", tgt_r, elb_r)
	# Normal attacks do not root him: keep the legs running while he moves.
	if _speed > 0.15 or dashing:
		_run_legs()
	else:
		_stance_legs()


func _pose_slam() -> void:
	var t: float = _slam_time
	var raise_u: float
	var down_u: float
	if t < 0.30:
		raise_u = _smooth(clampf(t / 0.30, 0.0, 1.0))
		down_u = 0.0
	elif t < 0.42:
		raise_u = 1.0
		down_u = 0.0
	elif t < SLAM_HIT_TIME:
		raise_u = 1.0
		down_u = clampf((t - 0.42) / (SLAM_HIT_TIME - 0.42), 0.0, 1.0)
		down_u = down_u * down_u
	else:
		var u3: float = clampf((t - SLAM_HIT_TIME) / maxf(SLAM_TIME - SLAM_HIT_TIME, 0.01), 0.0, 1.0)
		raise_u = 1.0 - _smooth(u3)
		down_u = 1.0 - _smooth(u3)
	# torso: lean back on the raise, bend hard forward into the slam
	var lean: float = -8.0 + 14.0 * raise_u - 48.0 * down_u
	_spine(lean * 0.42, lean * 0.36, lean * 0.30)
	if t < 0.42:
		var target_l: Vector3 = STAND_HAND_L.lerp(SLAM_UP_HAND_L, raise_u)
		var target_r: Vector3 = STAND_HAND_R.lerp(SLAM_UP_HAND_R, raise_u)
		_pose_arm("Left", target_l, STAND_ELBOW_L.lerp(SLAM_UP_ELBOW_L, raise_u))
		_pose_arm("Right", target_r, STAND_ELBOW_R.lerp(SLAM_UP_ELBOW_R, raise_u))
	else:
		var tgt_l: Vector3 = SLAM_UP_HAND_L.lerp(SLAM_DOWN_HAND_L, down_u) if t < SLAM_HIT_TIME else SLAM_DOWN_HAND_L.lerp(STAND_HAND_L, 1.0 - down_u)
		var tgt_r: Vector3 = SLAM_UP_HAND_R.lerp(SLAM_DOWN_HAND_R, down_u) if t < SLAM_HIT_TIME else SLAM_DOWN_HAND_R.lerp(STAND_HAND_R, 1.0 - down_u)
		_pose_arm("Left", tgt_l, SLAM_UP_ELBOW_L.lerp(SLAM_DOWN_ELBOW_L, down_u))
		_pose_arm("Right", tgt_r, SLAM_UP_ELBOW_R.lerp(SLAM_DOWN_ELBOW_R, down_u))
	if _speed > 0.15 or dashing:
		_run_legs()
	else:
		_stance_legs()


## Planted wide stance for the idle / in-place poses.
func _stance_legs() -> void:
	_set_rot("LeftUpLeg", PB.axis_delta(3.0, -7.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(3.0, 7.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-9.0, 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-9.0, 0.0, 0.0))


func _run_legs() -> void:
	var s := sin(_phase)
	_set_rot("LeftUpLeg", PB.axis_delta(38.0 * s, 0.0, 0.0))
	_set_rot("RightUpLeg", PB.axis_delta(-38.0 * s, 0.0, 0.0))
	_set_rot("LeftLeg", PB.axis_delta(-(14.0 + 58.0 * maxf(0.0, -s)), 0.0, 0.0))
	_set_rot("RightLeg", PB.axis_delta(-(14.0 + 58.0 * maxf(0.0, s)), 0.0, 0.0))


func _spine(s0: float, s1: float, s2: float) -> void:
	_set_rot("Spine", PB.axis_delta(s0, 0.0, 0.0))
	_set_rot("Spine1", PB.axis_delta(s1, 0.0, 0.0))
	_set_rot("Spine2", PB.axis_delta(s2, 0.0, 0.0))
	_set_rot("Neck", PB.axis_delta(s0 * 0.45, 0.0, 0.0))
	_set_rot("Head", PB.axis_delta(s0 * 0.45, 0.0, 0.0))


# --- pose helpers (character-space deltas) ----------------------------------

func _set_rot(suffix: String, delta: Quaternion) -> void:
	var i: int = int(_idx.get(suffix, -1))
	if i < 0:
		return
	var q: Quaternion = _rig_fix * delta * _rig_fix.inverse()
	_skel.set_bone_pose_rotation(i, PB.local_for(_space, _skel, i, q))


## Two-bone IK for one arm. Targets are in character space; mapped through
## `_rig_fix` into skeleton space here.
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


# --- Hulk tint --------------------------------------------------------------

func _update_green() -> void:
	if in_ult == _green_on or _green_overlay == null:
		return
	_green_on = in_ult
	for m in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi == null:
			continue
		if in_ult:
			mi.material_overlay = _green_overlay
		elif mi.material_overlay == _green_overlay:
			mi.material_overlay = null

extends Node3D
##
## Visual split of Tank.glb for Dustin's R ult: the tank body faces movement,
## the turret yaws at the cursor and Dustin's head sits in the cupola hatch.
## The asset ships pre-split into Tank_Body and Tank_Turret meshes.
##

const TANK_SCENE_PATH := "res://assets/models/characters/Dustice/Tank.glb"
## Turret hatch top center, in Tank_Turret local model units (unscaled).
## Measured from Tank.glb: the topmost ring of turret vertices averages
## (-0.038, 0.149, -0.077) — that is the round cupola Dustin pops out of.
const CUPOLA_TURRET_LOCAL := Vector3(-0.037, 0.150, -0.077)

## Lid plate closing the turret-ring hole in the hull top (model units). The
## split body mesh has an open ring under the turret (x -0.22..0.19,
## z -0.34..0.16 at y≈0.26), so the hole shows sky when the turret yaws away.
const LID_SIZE := Vector3(0.40, 0.012, 0.50)
const LID_CENTER := Vector3(-0.018, 0.255, -0.090)
const LID_COLOR := Color(0.56, 0.49, 0.36)

var _model: Node3D = null
var _turret: Node3D = null
var _lid: MeshInstance3D = null
var _turret_rest_yaw: float = 0.0
var _tank_scale: float = 2.8
var _body_yaw: float = 0.0
var _turret_yaw: float = 0.0
var _recoil_tween: Tween = null
## Recoil kick (metres back along the barrel axis, and hull pitch-up in rad).
const RECOIL_BACK := 0.22
const RECOIL_TILT := -0.022
const RECOIL_KICK_TIME := 0.07
const RECOIL_SETTLE_TIME := 0.34


func build(scale_mult: float = 2.8) -> void:
	_tank_scale = maxf(0.5, scale_mult)
	if ResourceLoader.exists(TANK_SCENE_PATH):
		var packed := load(TANK_SCENE_PATH) as PackedScene
		if packed != null:
			_model = packed.instantiate() as Node3D
			if _model != null:
				add_child(_model)
				_model.scale = Vector3.ONE * _tank_scale
				_turret = _model.find_child("Tank_Turret", true, false) as Node3D
				if _turret != null:
					_turret_rest_yaw = _turret.rotation.y
				_add_lid()
	set_body_yaw(0.0)
	set_turret_yaw(0.0)


## Fills the open turret ring so no hole shows once the turret turns away.
func _add_lid() -> void:
	if _model == null:
		return
	var lid := MeshInstance3D.new()
	lid.name = "TurretRingLid"
	var box := BoxMesh.new()
	box.size = LID_SIZE
	lid.mesh = box
	lid.position = LID_CENTER
	var mat := StandardMaterial3D.new()
	mat.albedo_color = LID_COLOR
	mat.roughness = 0.92
	mat.metallic = 0.0
	lid.material_override = mat
	# The hull keeps its own lights; don't cast weird shadows from this plate.
	lid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_model.add_child(lid)
	_lid = lid


## First person inside the tank: hide the turret (its barrel would sit right in
## front of the camera), the hull/lid stay so the view still reads as a tank.
func set_first_person_view(fp: bool) -> void:
	if _turret != null:
		_turret.visible = not fp
	if _lid != null:
		_lid.visible = not fp


## The tank model faces +Z (barrel forward), unlike characters (-Z).
func set_body_yaw(yaw: float) -> void:
	_body_yaw = yaw
	rotation.y = yaw


## Cannon recoil: the hull kicks back along the barrel axis and pitches up,
## then settles. Kills a previous kick so rapid taps always restart cleanly.
func recoil(strength: float = 1.0) -> void:
	if _model == null:
		return
	if _recoil_tween != null and _recoil_tween.is_valid():
		_recoil_tween.kill()
	_recoil_tween = create_tween()
	_recoil_tween.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	_recoil_tween.tween_property(_model, "position:z", -RECOIL_BACK * strength, RECOIL_KICK_TIME)
	_recoil_tween.parallel().tween_property(_model, "rotation:x", RECOIL_TILT * strength, RECOIL_KICK_TIME)
	_recoil_tween.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
	_recoil_tween.tween_property(_model, "position:z", 0.0, RECOIL_SETTLE_TIME)
	_recoil_tween.parallel().tween_property(_model, "rotation:x", 0.0, RECOIL_SETTLE_TIME)


func get_body_yaw() -> float:
	return _body_yaw


func set_turret_yaw(local_yaw: float) -> void:
	_turret_yaw = local_yaw
	if _turret != null:
		_turret.rotation.y = _turret_rest_yaw + local_yaw


func get_turret_yaw() -> float:
	return _turret_yaw


## World position of the turret hatch top center (where Dustin's head sits).
func cupola_world() -> Vector3:
	if _turret != null:
		return _turret.global_transform * CUPOLA_TURRET_LOCAL
	if _model != null:
		return _model.global_transform * Vector3(0.0, 0.41, 0.05)
	return global_position + Vector3(0.0, 1.15, 0.0)


## Yaw the tank root must take so its +Z barrel points along `dir` (XZ).
static func yaw_for_dir(dir: Vector3) -> float:
	if Vector2(dir.x, dir.z).length() < 0.0001:
		return 0.0
	return atan2(dir.x, dir.z)

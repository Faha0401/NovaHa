extends Node3D
##
## Dustin's sky missile: dropped straight down from `fall_height` toward the
## spot he pointed at. A red ground disc marks the blast radius for the whole
## fall; on impact it smashes the destructibles around it and punts kickable
## props. Cosmetic copies (other clients) fly and explode visually only.
##

const BalanceScript := preload("res://autoload/balance.gd")
const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")
const MODEL_PATH := "res://assets/models/characters/Dustice/Missle.glb"
const VISUAL_SCALE := 0.22
const IMPACT_FX_TIME := 0.45

@export var fall_height: float = 14.0
@export var fall_speed: float = 22.0
@export var blast_radius: float = 2.2
@export var damage: float = 140.0
var cosmetic: bool = false

var _target: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
var _landed: bool = false
var _visual: Node3D = null
var _trail: MeshInstance3D = null
# Curved flight (Dustin's Q volley): quadratic Bezier from a launch point to
# the target, landing exactly at `_flight` seconds.
var _arc: bool = false
var _p0: Vector3 = Vector3.ZERO
var _p1: Vector3 = Vector3.ZERO
var _p2: Vector3 = Vector3.ZERO
var _flight: float = 0.8


func _ready() -> void:
	BalanceScript.apply_exports(self, "dustin.missile")
	damage = BalanceScript.num("dustin.missile_damage", damage)
	_build_visual()
	set_physics_process(false)


func _build_visual() -> void:
	if ResourceLoader.exists(MODEL_PATH):
		var packed := load(MODEL_PATH) as PackedScene
		if packed != null:
			var mdl := packed.instantiate() as Node3D
			if mdl != null:
				# Centre the rocket on the node origin, then point the nose down.
				var bounds := _bounds_of(mdl)
				mdl.position = -bounds.get_center()
				_visual = Node3D.new()
				_visual.name = "Visual"
				add_child(_visual)
				_visual.add_child(mdl)
				_visual.rotation = Vector3(PI, 0.0, 0.0)
				_visual.scale = Vector3.ONE * VISUAL_SCALE

	# Translucent exhaust trail above the falling rocket.
	var trail_mesh := CylinderMesh.new()
	trail_mesh.top_radius = 0.03
	trail_mesh.bottom_radius = 0.22
	trail_mesh.height = 5.0
	trail_mesh.radial_segments = 10
	trail_mesh.rings = 1
	var trail_mat := StandardMaterial3D.new()
	trail_mat.albedo_color = Color(1.0, 0.86, 0.62, 0.55)
	trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	trail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	trail_mesh.material = trail_mat
	_trail = MeshInstance3D.new()
	_trail.name = "Trail"
	_trail.mesh = trail_mesh
	_trail.position = Vector3(0.0, 2.8, 0.0)
	add_child(_trail)


func _bounds_of(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node3D = item[0]
		var xf: Transform3D = item[1]
		if node != root:
			xf = xf * node.transform
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var box: AABB = xf * mi.get_aabb()
				if first:
					out = box
					first = false
				else:
					out = out.merge(box)
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, xf])
	return out


## Starts the fall at the impact point `target` (world). The missile node is
## moved to `target + (0, fall_height, 0)`.
func launch(target: Vector3) -> void:
	_arc = false
	_target = target
	_landed = false
	global_position = target + Vector3(0.0, maxf(fall_height, 1.0), 0.0)
	_time_left = maxf(fall_height, 1.0) / maxf(fall_speed, 1.0)
	# Red blast disc on the ground for the whole fall, gone on impact.
	AttackAreaIndicatorScript.spawn_at(self, target, blast_radius, _time_left)
	set_physics_process(true)


## Q volley missile: leaves `from` (Dustin's launcher) and follows a quadratic
## Bezier through `control` (the arc apex) to `target`, arriving at exactly
## `flight_time` seconds. Same impact/damage/explosion as the sky drop.
func launch_arc(from: Vector3, target: Vector3, control: Vector3, flight_time: float = 0.8) -> void:
	_arc = true
	_landed = false
	_p0 = from
	_p1 = control
	_p2 = target
	_target = target
	_flight = maxf(0.05, flight_time)
	_time_left = _flight
	global_position = from
	AttackAreaIndicatorScript.spawn_at(self, target, blast_radius, _time_left)
	_orient_arc(_p1 - _p0)
	set_physics_process(true)


func _arc_point(u: float) -> Vector3:
	var a: float = 1.0 - u
	return _p0 * (a * a) + _p1 * (2.0 * a * u) + _p2 * (u * u)


func _orient_arc(tangent: Vector3) -> void:
	var dir: Vector3 = tangent
	if dir.length() < 0.0001:
		dir = _p2 - _p0
	if dir.length() < 0.0001:
		return
	dir = dir.normalized()
	if _visual != null:
		# The rocket model points along +Y; turn its nose onto the flight tangent.
		_visual.basis = Basis(Quaternion(Vector3.UP, dir)).scaled(Vector3.ONE * VISUAL_SCALE)
	if _trail != null:
		# Smoke cone trails behind the missile rather than hanging above it.
		var back: Vector3 = -dir
		_trail.basis = Basis(Quaternion(Vector3.UP, back))
		_trail.position = back * 2.4


func _physics_process(delta: float) -> void:
	if _landed:
		return
	_time_left -= delta
	if _arc:
		var u: float = clampf(1.0 - _time_left / _flight, 0.0, 1.0)
		global_position = _arc_point(u)
		var a: float = 1.0 - u
		_orient_arc((_p1 - _p0) * (2.0 * a) + (_p2 - _p1) * (2.0 * u))
		if _time_left <= 0.0:
			_impact()
		return
	global_position.y -= fall_speed * delta
	if _time_left <= 0.0 or global_position.y <= _target.y:
		_impact()


func _impact() -> void:
	_landed = true
	set_physics_process(false)
	global_position = _target
	if _visual != null:
		_visual.visible = false
	if _trail != null:
		_trail.visible = false
	if not cosmetic:
		WorldDamage.hit(self, _target, blast_radius, damage, "dustin_missile")
		Sfx.play_at("sfx_fulk_slam_impact", _target + Vector3(0.0, 0.3, 0.0), 0.0, 1.0, 10.0, 48.0)
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var dir: Vector3 = pos - _target
				dir.y = 0.0
				if dir.length() <= blast_radius:
					if dir.length() < 0.05:
						dir = Vector3.FORWARD
					body.kick(dir.normalized(), 1.5)
	_spawn_explosion()
	var tween := create_tween()
	tween.tween_interval(IMPACT_FX_TIME)
	tween.tween_callback(queue_free)


func _spawn_explosion() -> void:
	spawn_explosion(self, _target, blast_radius)


## One-shot orange blast visual (also used by the tank cannon and the synced
## "tank_shot" fx). Frees itself after IMPACT_FX_TIME.
static func spawn_explosion(parent: Node, world_pos: Vector3, radius: float) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var r: float = maxf(0.2, radius)
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.62, 0.25, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = mat
	var fx := MeshInstance3D.new()
	fx.name = "TankExplosion"
	fx.mesh = mesh
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(fx)
	fx.global_position = world_pos + Vector3(0.0, 0.4, 0.0)
	fx.scale = Vector3.ONE * 0.35 * r
	var tween := fx.create_tween()
	tween.set_parallel(true)
	tween.tween_property(fx, "scale", Vector3.ONE * r * 1.15, IMPACT_FX_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(mat, "albedo_color:a", 0.0, IMPACT_FX_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.chain().tween_callback(fx.queue_free)

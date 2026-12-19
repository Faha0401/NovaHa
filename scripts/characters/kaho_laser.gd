extends Node3D
##
## Kaho's robot laser shot. A glowing beam that flies straight (21 m/s, 1.4x
## the original 15 m/s) for 1.15 s (~24 m of travel), damaging destructible
## shards and punting kickable props along its length, then freeing itself.
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var speed: float = 21.0
@export var lifetime: float = 1.15
@export var damage: float = 60.0
@export var hit_radius: float = 0.9
@export var beam_length: float = 3.2
@export var beam_width: float = 0.09
## Set on copies spawned on other clients to mirror Kaho's shots: the copy
## only flies, it never deals damage or kicks anything.
var cosmetic: bool = false

var _dir: Vector3 = Vector3.FORWARD
var _left: float = 0.0
var _mesh_holder: Node3D = null
## Hit action id (backlog §3): one id per shot; the host dedupes
## (attacker, action, target) so a beam hits each target at most once.
var _action_id: int = 0
## Centre of the beam last physics frame: the PvP sweep runs centre -> centre.
var _last_center: Vector3 = Vector3.ZERO

## Shared between every beam: building new materials/meshes per shot made each
## WebGL2 spawn create new GPU resources (the same hitch as the vomit puddles).
static var _mat_cache: Dictionary = {}
static var _mesh_cache: Dictionary = {}


static func _cached_materials() -> Array:
	if not _mat_cache.has("m"):
		var core_mat := StandardMaterial3D.new()
		core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		core_mat.albedo_color = Color(1.0, 0.95, 1.0, 1.0)
		var glow_mat := StandardMaterial3D.new()
		glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glow_mat.albedo_color = Color(1.0, 0.35, 0.75, 0.62)
		glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mat_cache["m"] = [core_mat, glow_mat]
	return _mat_cache["m"]


static func _cached_meshes(length: float, width: float) -> Array:
	var key := "%f|%f" % [length, width]
	if not _mesh_cache.has(key):
		var glow_mesh := BoxMesh.new()
		glow_mesh.size = Vector3(width * 2.2, width * 2.2, length)
		var core_mesh := BoxMesh.new()
		core_mesh.size = Vector3(width * 0.7, width * 0.7, length)
		_mesh_cache[key] = [glow_mesh, core_mesh]
	return _mesh_cache[key]


## Task-19: build the shared beam materials/meshes (default beam size) at load.
static func warm_up() -> void:
	_cached_materials()
	_cached_meshes(3.2, 0.09)


## One drawn, inert beam for the central first-draw warm-up (fx_warmup.gd):
## the same glow + core MeshInstance3D the real beam builds, never launched.
static func warmup_preview(parent: Node3D) -> Node3D:
	warm_up()
	var root := Node3D.new()
	root.name = "KahoLaserPreview"
	var mats := _cached_materials()
	var meshes := _cached_meshes(3.2, 0.09)
	var glow := MeshInstance3D.new()
	glow.mesh = meshes[0]
	glow.material_override = mats[1]
	glow.position = Vector3(0.0, 0.0, -1.6)
	root.add_child(glow)
	var core := MeshInstance3D.new()
	core.mesh = meshes[1]
	core.material_override = mats[0]
	core.position = Vector3(0.0, 0.0, -1.6)
	root.add_child(core)
	parent.add_child(root)
	return root


func _ready() -> void:
	BalanceScript.apply_exports(self, "kaho.laser")
	BalanceScript.apply_if_default(self, "damage", "kaho.laser_damage")
	_build_mesh()
	set_physics_process(false)


func _build_mesh() -> void:
	_mesh_holder = Node3D.new()
	add_child(_mesh_holder)
	var mats := _cached_materials()
	var core_mat: StandardMaterial3D = mats[0]
	var glow_mat: StandardMaterial3D = mats[1]
	var meshes := _cached_meshes(beam_length, beam_width)

	var glow := MeshInstance3D.new()
	glow.mesh = meshes[0]
	glow.material_override = glow_mat
	glow.position = Vector3(0.0, 0.0, -beam_length * 0.5)
	_mesh_holder.add_child(glow)

	var core := MeshInstance3D.new()
	core.mesh = meshes[1]
	core.material_override = core_mat
	core.position = Vector3(0.0, 0.0, -beam_length * 0.5)
	_mesh_holder.add_child(core)


func launch(direction: Vector3) -> void:
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	_dir = dir
	# Keep looking_at stable when the beam is aimed almost straight up/down.
	var up := Vector3.UP
	if absf(_dir.dot(up)) > 0.98:
		up = Vector3.RIGHT
	global_basis = Basis.looking_at(_dir, up)
	_left = lifetime
	_last_center = global_position + _dir * (beam_length * 0.5)
	_action_id = 0 if cosmetic else _next_action_id()
	set_physics_process(true)
	Sfx.play_at("sfx_kaho_laser", global_position, -2.0, 1.0, 6.0, 30.0)


func _physics_process(delta: float) -> void:
	_left -= delta
	global_position += _dir * speed * delta
	# The beam extends from `global_position` forward along `_dir`; test the
	# middle of its length.
	var center: Vector3 = global_position + _dir * (beam_length * 0.5)
	if not cosmetic:
		# World damage stays the per-frame sphere; player damage is the swept
		# segment of the beam centre so the fast beam cannot tunnel.
		WorldDamage.hit(self, center, hit_radius, damage)
		_sweep(_last_center, center)
		_last_center = center
		for body in get_tree().get_nodes_in_group("kickable"):
			var body3d: Node3D = body as Node3D
			if body3d != null and body3d.has_method("kick"):
				var off: Vector3 = body3d.global_position - center
				if Vector2(off.x, off.z).length() <= hit_radius + 0.3 and absf(off.y) <= 1.6:
					body3d.call("kick", _dir, 1.1)
	if _mesh_holder != null and _left < 0.15:
		var k: float = clampf(_left / 0.15, 0.0, 1.0)
		_mesh_holder.scale = Vector3(k, k, 1.0)
	if _left <= 0.0:
		_sweep_end()
		queue_free()


func _next_action_id() -> int:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("next_action_id"):
		return int(gm.call("next_action_id"))
	return 0


func _sweep(prev: Vector3, cur: Vector3) -> void:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm == null or not gm.has_method("local_sweep_hit"):
		return
	gm.call("local_sweep_hit", prev, cur, hit_radius, damage, "kaho_laser", _action_id)


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)

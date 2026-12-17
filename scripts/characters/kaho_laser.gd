extends Node3D
##
## Kaho's robot laser shot. A glowing beam that flies straight (21 m/s, 1.4x
## the original 15 m/s) for 1.15 s (~24 m of travel), damaging destructible
## shards and punting kickable props along its length, then freeing itself.
##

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


func _ready() -> void:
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
	set_physics_process(true)
	Sfx.play_at("sfx_kaho_laser", global_position, -2.0, 1.0, 6.0, 30.0)


func _physics_process(delta: float) -> void:
	_left -= delta
	global_position += _dir * speed * delta
	# The beam extends from `global_position` forward along `_dir`; test the
	# middle of its length.
	var center: Vector3 = global_position + _dir * (beam_length * 0.5)
	if not cosmetic:
		WorldDamage.hit(self, center, hit_radius, damage, "kaho_laser")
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
		queue_free()

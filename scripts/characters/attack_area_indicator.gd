extends Node3D
##
## Purely visual damage-area indicator: a flat red disc painted on the ground
## showing the area an attack is about to hit.
##
## Used for abilities whose hit area is not already obvious in-world (a sphere
## centred in front of the caster, a big ground slam, a dash landing point...).
## Nothing here touches physics, damage or collision -- it is one MeshInstance3D
## with three translucent unshaded surfaces:
##   * translucent fill            (where the attack lands)
##   * bright red ring band        (the exact hit radius)
##   * thin dark outer outline     (contrast on bright sand-coloured roads)
## Depth test stays ON, so walls and buildings hide it like a real ground decal,
## and it is unshaded so it stays readable on bright roads and in first person.
##
## Callers normally use the static factories:
##   AttackAreaIndicatorScript.spawn_following(host, caster, radius, facing_offset, visual)
##   AttackAreaIndicatorScript.spawn_at(host, world_center, radius, lifetime)
## and call finish() when the hit lands. A lifetime > 0 auto-removes the disc
## (safety net for interrupted casts); the 6 s safety cap is always on.
##

const SCRIPT_PATH := "res://scripts/characters/attack_area_indicator.gd"
const GROUP := "damage_area_indicator"

const FILL_COLOR := Color(1.0, 0.10, 0.08, 0.28)
const RING_COLOR := Color(1.0, 0.24, 0.16, 0.92)
const OUTLINE_COLOR := Color(0.14, 0.02, 0.02, 0.55)
## How far above the caster's feet the disc sits (avoids z-fighting with roads).
const GROUND_LIFT := 0.05
## Ring geometry (metres; the band width is a ratio of the hit radius, clamped).
const FILL_SEGMENTS := 56
const RING_WIDTH_RATIO := 0.075
const RING_WIDTH_MIN := 0.08
const RING_WIDTH_MAX := 0.16
const OUTLINE_WIDTH := 0.05
const MAX_SAFETY_LIFETIME := 6.0

static var _mesh_cache: Dictionary = {}
static var _fill_mat: StandardMaterial3D
static var _ring_mat: StandardMaterial3D
static var _outline_mat: StandardMaterial3D

## Hit radius in metres (the bright ring sits on this radius).
var radius: float = 1.0
## When set, the disc follows this node's global position (at its feet) each frame.
var follow_node: Node3D
## Yaw source for facing_offset (-Z = forward); falls back to follow_node.
var facing_node: Node3D
## Distance in front of the follow node along the facing direction.
var facing_offset: float = 0.0

var _life: float = 0.0
var _done: bool = false
var _disc: MeshInstance3D


func _init() -> void:
	top_level = true
	add_to_group(GROUP)
	# Follow in the physics step: the caster's position changes in its
	# _physics_process (earlier in tree order), so the disc lands on the exact
	# same frame as the body instead of trailing it by one physics step.
	set_process(false)
	set_physics_process(false)


## Spawn a disc that follows `follow_node` (centred at its feet, optionally
## `facing_offset` metres along its facing direction). `facing_node` gives the
## facing direction (-Z); pass the player's Visual node when the caster's root
## never rotates. `lifetime` > 0 removes the disc after that many seconds
## (safety net for interrupted casts). Returns null if the host is not in a tree.
static func spawn_following(host: Node, follow: Node3D, radius_m: float, facing_offset_m: float = 0.0, facing: Node3D = null, lifetime: float = 0.0):
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return null
	if follow == null or not is_instance_valid(follow):
		return null
	var ind = _create(radius_m, lifetime)
	ind.follow_node = follow
	ind.facing_node = facing
	ind.facing_offset = facing_offset_m
	host.add_child(ind)
	ind._update_transform()
	ind.set_physics_process(true)
	return ind


## Spawn a disc at a fixed world point (e.g. a predicted landing point).
static func spawn_at(host: Node, world_center: Vector3, radius_m: float, lifetime: float = 0.0):
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return null
	var ind = _create(radius_m, lifetime)
	host.add_child(ind)
	ind.global_position = Vector3(world_center.x, world_center.y + GROUND_LIFT, world_center.z)
	ind.set_physics_process(lifetime > 0.0)
	return ind


static func _create(radius_m: float, lifetime: float):
	var ind = load(SCRIPT_PATH).new()
	ind.radius = maxf(radius_m, 0.1)
	ind._life = clampf(lifetime, 0.01, MAX_SAFETY_LIFETIME) if lifetime > 0.0 else MAX_SAFETY_LIFETIME
	ind._build()
	return ind


## Remove the indicator immediately (called when the hit lands / cast ends).
func finish() -> void:
	if _done:
		return
	_done = true
	set_process(false)
	set_physics_process(false)
	queue_free()


func is_finished() -> bool:
	return _done


func _build() -> void:
	_disc = MeshInstance3D.new()
	_disc.name = "Disc"
	_disc.mesh = _get_mesh(radius)
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_disc)


func _physics_process(delta: float) -> void:
	if _done:
		return
	if _life > 0.0:
		_life -= delta
		if _life <= 0.0:
			finish()
			return
	if follow_node != null:
		if not is_instance_valid(follow_node) or not follow_node.is_inside_tree():
			finish()
			return
		_update_transform()


func _update_transform() -> void:
	var p: Vector3 = follow_node.global_position
	if facing_offset != 0.0:
		p += _flat_facing() * facing_offset
	global_position = Vector3(p.x, p.y + GROUND_LIFT, p.z)


func _flat_facing() -> Vector3:
	var src: Node3D = facing_node
	if src == null or not is_instance_valid(src) or not src.is_inside_tree():
		src = follow_node
	if src == null or not is_instance_valid(src) or not src.is_inside_tree():
		return Vector3.ZERO
	var f: Vector3 = -src.global_basis.z
	f.y = 0.0
	var l: float = f.length()
	return f / l if l > 0.0001 else Vector3.ZERO


# --- shared resources ---------------------------------------------------------

static func _make_material(color: Color, priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.no_depth_test = false
	m.albedo_color = color
	m.render_priority = priority
	m.disable_fog = true
	m.disable_receive_shadows = true
	return m


static func _fill_material() -> StandardMaterial3D:
	if _fill_mat == null:
		_fill_mat = _make_material(FILL_COLOR, 0)
	return _fill_mat


static func _ring_material() -> StandardMaterial3D:
	if _ring_mat == null:
		_ring_mat = _make_material(RING_COLOR, 1)
	return _ring_mat


static func _outline_material() -> StandardMaterial3D:
	if _outline_mat == null:
		_outline_mat = _make_material(OUTLINE_COLOR, 2)
	return _outline_mat


static func _get_mesh(r: float) -> ArrayMesh:
	var key: int = int(round(r * 100.0))
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	var mesh := ArrayMesh.new()
	var ring_w: float = clampf(r * RING_WIDTH_RATIO, RING_WIDTH_MIN, RING_WIDTH_MAX)
	_add_disc(mesh, r, _fill_material())
	_add_band(mesh, r - ring_w, r, _ring_material())
	_add_band(mesh, r, r + OUTLINE_WIDTH, _outline_material())
	_mesh_cache[key] = mesh
	return mesh


static func _add_disc(mesh: ArrayMesh, r: float, mat: Material) -> void:
	var n: int = FILL_SEGMENTS
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(n + 2)
	normals.resize(n + 2)
	verts[0] = Vector3.ZERO
	normals[0] = Vector3.UP
	for i in range(n + 1):
		var a: float = TAU * float(i) / float(n)
		verts[1 + i] = Vector3(cos(a) * r, 0.0, sin(a) * r)
		normals[1 + i] = Vector3.UP
	idx.resize(n * 3)
	for i in range(n):
		idx[i * 3] = 0
		idx[i * 3 + 1] = 1 + i
		idx[i * 3 + 2] = 2 + i
	_add_surface(mesh, verts, normals, idx, mat)


static func _add_band(mesh: ArrayMesh, r0: float, r1: float, mat: Material) -> void:
	var n: int = FILL_SEGMENTS
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize((n + 1) * 2)
	normals.resize((n + 1) * 2)
	for i in range(n + 1):
		var a: float = TAU * float(i) / float(n)
		var c: float = cos(a)
		var s: float = sin(a)
		verts[i * 2] = Vector3(c * r0, 0.0, s * r0)
		verts[i * 2 + 1] = Vector3(c * r1, 0.0, s * r1)
		normals[i * 2] = Vector3.UP
		normals[i * 2 + 1] = Vector3.UP
	idx.resize(n * 6)
	for i in range(n):
		var a0: int = i * 2
		var b0: int = a0 + 1
		var a1: int = a0 + 2
		var b1: int = a0 + 3
		idx[i * 6] = a0
		idx[i * 6 + 1] = b0
		idx[i * 6 + 2] = a1
		idx[i * 6 + 3] = b0
		idx[i * 6 + 4] = b1
		idx[i * 6 + 5] = a1
	_add_surface(mesh, verts, normals, idx, mat)


static func _add_surface(mesh: ArrayMesh, verts: PackedVector3Array, normals: PackedVector3Array, idx: PackedInt32Array, mat: Material) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)

extends Node3D
##
## Purely visual damage-area indicator: a flat red disc painted on the ground
## showing the area an attack is about to hit.
##
## Used for abilities whose hit area is not already obvious in-world (a sphere
## centred in front of the caster, a big ground slam, a dash landing point...).
## Nothing here touches physics, damage or collision -- it is one MeshInstance3D
## with one translucent unshaded surface: a soft red disc whose alpha fades out
## towards the hit radius (no hard ring stroke / outer outline).
## Depth test stays ON, so walls and buildings hide it like a real ground decal,
## and it is unshaded so it stays readable on bright roads and in first person.
##
## The disc always lies on the GROUND under the attack: every physics tick its
## centre (caster position + facing offset, or a fixed landing point) is raycast
## down onto the world (layer 1) / destructible shards (layer 16), so jumping
## does not lift the ring off the street and a slam aimed at a landing spot
## shows the disc where the hit will actually land.
##
## Callers normally use the static factories:
##   AttackAreaIndicatorScript.spawn_following(host, caster, radius, facing_offset, visual)
##   AttackAreaIndicatorScript.spawn_at(host, world_center, radius, lifetime)
## and call finish() when the hit lands. A lifetime > 0 auto-removes the disc
## (safety net for interrupted casts); the 6 s safety cap is always on.
##

const SCRIPT_PATH := "res://scripts/characters/attack_area_indicator.gd"
const GROUP := "damage_area_indicator"

## Soft disc colour (alpha at the centre; fades to 0 at the hit radius).
const TINT := Color(1.0, 0.16, 0.10, 0.42)
## Radius fraction where the alpha starts fading towards the rim.
const FADE_START := 0.30

const SHADER_CODE := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform vec4 tint : source_color = vec4(1.0, 0.16, 0.10, 0.42);
uniform float fade_start = 0.30;
void fragment() {
	float d = clamp(length(UV * 2.0 - 1.0), 0.0, 1.0);
	ALBEDO = tint.rgb;
	ALPHA = tint.a * (1.0 - smoothstep(fade_start, 1.0, d));
}
"""

## How far above the ground the disc sits (avoids z-fighting with roads).
const GROUND_LIFT := 0.05
## Disc geometry.
const FILL_SEGMENTS := 64
const MAX_SAFETY_LIFETIME := 6.0

## Collision layers the ground ray sees: 1 = World (ground, buildings, props),
## 16 = Destructible shard colliders. Players are layer 2, so the caster's own
## capsule never blocks the ray.
const GROUND_RAY_MASK := 1 | 16
const GROUND_RAY_UP := 0.6
const GROUND_RAY_DOWN := 60.0

static var _mesh_cache: Dictionary = {}
static var _disc_mat: ShaderMaterial

## Hit radius in metres (the alpha fade ends exactly on this radius).
var radius: float = 1.0
## When set, the disc follows this node's global position (at its feet) each frame.
var follow_node: Node3D
## Yaw source for facing_offset (-Z = forward); falls back to follow_node.
var facing_node: Node3D
## Distance in front of the follow node along the facing direction.
var facing_offset: float = 0.0
## Fixed world point used by spawn_at (the disc is ground-projected below it).
var fixed_center: Vector3 = Vector3.ZERO
var use_fixed_center: bool = false

var _life: float = 0.0
var _done: bool = false
var _disc: MeshInstance3D
var _snapped: bool = false


func _init() -> void:
	top_level = true
	add_to_group(GROUP)
	# Follow in the physics step: the caster's position changes in its
	# _physics_process (earlier in tree order), so the disc lands on the exact
	# same frame as the body instead of trailing it by one physics step.
	set_process(false)
	set_physics_process(false)


## Spawn a disc that follows `follow_node` (centred at its feet, optionally
## `facing_offset` metres along its facing direction) and stays on the ground.
## `facing_node` gives the facing direction (-Z); pass the player's Visual node
## when the caster's root never rotates. `lifetime` > 0 removes the disc after
## that many seconds (safety net for interrupted casts). Returns null if the
## host is not in a tree.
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
	ind._place(false)
	ind.set_physics_process(true)
	return ind


## Spawn a disc at a fixed world point (e.g. a predicted landing point). The
## disc drops to the ground below that point (its x/z is kept).
static func spawn_at(host: Node, world_center: Vector3, radius_m: float, lifetime: float = 0.0):
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return null
	var ind = _create(radius_m, lifetime)
	ind.use_fixed_center = true
	ind.fixed_center = world_center
	host.add_child(ind)
	ind._place(false)
	ind.set_physics_process(true)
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
	if not use_fixed_center:
		if follow_node == null or not is_instance_valid(follow_node) or not follow_node.is_inside_tree():
			finish()
			return
	_place(true)


## Compute the disc centre (x/z) from the follow node or fixed point, then drop
## it onto the ground. `snap`: raycast in this physics tick; before the first
## physics tick just hang it at the reference height so spawning never queries
## the space state outside physics.
func _place(snap: bool) -> void:
	var ref: Vector3
	if use_fixed_center:
		ref = fixed_center
	else:
		ref = follow_node.global_position
		if facing_offset != 0.0:
			ref += _flat_facing() * facing_offset
	var y: float = ref.y
	if snap:
		y = _ground_y(ref)
		_snapped = true
	elif _snapped:
		y = global_position.y
	global_position = Vector3(ref.x, y + GROUND_LIFT, ref.z)


## Y of the first ground / world surface under `ref` (searched from slightly
## above it downwards so a flying caster lands the disc on the street below).
func _ground_y(ref: Vector3) -> float:
	if not is_inside_tree():
		return ref.y
	var world: World3D = get_world_3d()
	if world == null:
		return ref.y
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	if space == null:
		return ref.y
	var from := Vector3(ref.x, ref.y + GROUND_RAY_UP, ref.z)
	var to := Vector3(ref.x, ref.y - GROUND_RAY_DOWN, ref.z)
	var q := PhysicsRayQueryParameters3D.create(from, to, GROUND_RAY_MASK)
	q.collide_with_areas = false
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return ref.y
	return float(hit["position"].y)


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

static func _disc_material() -> ShaderMaterial:
	if _disc_mat == null:
		var sh := Shader.new()
		sh.code = SHADER_CODE
		_disc_mat = ShaderMaterial.new()
		_disc_mat.shader = sh
		_disc_mat.set_shader_parameter("tint", TINT)
		_disc_mat.set_shader_parameter("fade_start", FADE_START)
		_disc_mat.render_priority = 1
	return _disc_mat


static func _get_mesh(r: float) -> ArrayMesh:
	var key: int = int(round(r * 100.0))
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	var mesh := ArrayMesh.new()
	_add_disc(mesh, r, _disc_material())
	_mesh_cache[key] = mesh
	return mesh


static func _add_disc(mesh: ArrayMesh, r: float, mat: Material) -> void:
	var n: int = FILL_SEGMENTS
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	verts.resize(n + 2)
	normals.resize(n + 2)
	uvs.resize(n + 2)
	verts[0] = Vector3.ZERO
	normals[0] = Vector3.UP
	uvs[0] = Vector2(0.5, 0.5)
	for i in range(n + 1):
		var a: float = TAU * float(i) / float(n)
		var c: float = cos(a)
		var s: float = sin(a)
		verts[1 + i] = Vector3(c * r, 0.0, s * r)
		normals[1 + i] = Vector3.UP
		uvs[1 + i] = Vector2(0.5 + 0.5 * c, 0.5 + 0.5 * s)
	idx.resize(n * 3)
	for i in range(n):
		idx[i * 3] = 0
		idx[i * 3 + 1] = 1 + i
		idx[i * 3 + 2] = 2 + i
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)

extends Node3D
##
## Cyt's ultimate: a domain expansion.
##
## A semi-transparent half-sphere dome whose surface is tiled with Cyt's face
## (the face image repeats instead of being stretched once across the dome).
## Every node in the "playable" group is kept inside the dome while it lasts;
## after `duration` seconds the dome fades and the characters are free again.
##

const FACE_TEXTURE := preload("res://assets/models/characters/Cyt/cyt_face_tile.png")

@export var radius: float = 8.0
@export var duration: float = 8.0
@export var fill_alpha: float = 0.5
@export var face_tiles_around: float = 8.0
@export var face_tiles_up: float = 3.0
@export var fade_in_seconds: float = 0.3
@export var fade_out_seconds: float = 0.5

var _elapsed: float = 0.0
var _material: StandardMaterial3D
var _ring_material: StandardMaterial3D
var _open_sound_played: bool = false
var _close_sound_played: bool = false

## Meshes are big (64x24 hemisphere + 64x8 torus); building them per cast was a
## noticeable spawn hitch on Web. Cache by size in this session.
static var _dome_cache: Dictionary = {}
static var _ring_cache: Dictionary = {}


## Pooled per-cast StandardMaterials (dome + rim; alpha is animated per
## instance, so they cannot be shared, but the material objects are recycled).
## Non-null pool entries are pre-created blank materials; _ready() sets every
## property it needs, so reused entries behave exactly like fresh ones.
const MAT_POOL_MAX := 8
const MAT_PREWARM := 2
static var _dome_mat_pool: Array = []
static var _ring_mat_pool: Array = []


## Pre-build the default dome + rim meshes and the material pools during
## loading / match start so the first cast never builds them mid-fight.
static func warm_up(r: float = 8.0) -> void:
	_get_dome(r)
	_get_ring(r)
	while _dome_mat_pool.size() < MAT_PREWARM:
		_dome_mat_pool.append(StandardMaterial3D.new())
	while _ring_mat_pool.size() < MAT_PREWARM:
		_ring_mat_pool.append(StandardMaterial3D.new())


static func _acquire_mat(pool: Array) -> StandardMaterial3D:
	if pool.is_empty():
		return StandardMaterial3D.new()
	return pool.pop_back() as StandardMaterial3D


static func _release_mat(pool: Array, m: StandardMaterial3D) -> void:
	if m != null and pool.size() < MAT_POOL_MAX:
		pool.append(m)


static func _get_dome(r: float) -> SphereMesh:
	var dome_key := "%.2f" % r
	var mesh: SphereMesh = _dome_cache.get(dome_key, null)
	if mesh == null:
		mesh = SphereMesh.new()
		mesh.radius = r
		mesh.height = r
		mesh.is_hemisphere = true
		if OS.has_feature("web"):
			# WebGL2: a quarter of the triangles (the face texture hides the
			# coarser silhouette; the wall is a translucent overlay, not a
			# hero mesh).
			mesh.radial_segments = 32
			mesh.rings = 12
		else:
			mesh.radial_segments = 64
			mesh.rings = 24
		_dome_cache[dome_key] = mesh
	return mesh


static func _get_ring(r: float) -> TorusMesh:
	var ring_key := "%.2f" % r
	var ring: TorusMesh = _ring_cache.get(ring_key, null)
	if ring == null:
		ring = TorusMesh.new()
		ring.inner_radius = r - 0.16
		ring.outer_radius = r
		ring.rings = 32 if OS.has_feature("web") else 64
		ring.ring_segments = 6 if OS.has_feature("web") else 8
		_ring_cache[ring_key] = ring
	return ring


func _ready() -> void:
	add_to_group("domain_zone")

	var mesh: SphereMesh = _get_dome(radius)
	_material = _acquire_mat(_dome_mat_pool)
	_material.albedo_texture = FACE_TEXTURE
	_material.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.uv1_scale = Vector3(face_tiles_around, face_tiles_up, 1.0)

	var dome := MeshInstance3D.new()
	dome.name = "Dome"
	dome.mesh = mesh
	dome.material_override = _material
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(dome)

	# A glowing rim on the ground marks where the wall is (the dome itself is
	# see-through, so without this the limit is hard to judge from inside).
	var ring: TorusMesh = _get_ring(radius)
	_ring_material = _acquire_mat(_ring_mat_pool)
	_ring_material.albedo_color = Color(1.0, 0.82, 0.35, 0.9)
	_ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_material.emission_enabled = true
	_ring_material.emission = Color(1.0, 0.72, 0.28)
	_ring_material.emission_energy_multiplier = 1.6
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	rim.mesh = ring
	rim.material_override = _ring_material
	rim.position.y = 0.06
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rim)


func _exit_tree() -> void:
	_release_mat(_dome_mat_pool, _material)
	_release_mat(_ring_mat_pool, _ring_material)
	_material = null
	_ring_material = null


func _physics_process(delta: float) -> void:
	if not _open_sound_played:
		# _ready() runs before the spawner sets our global position, so the
		# open sound is deferred to the first physics tick.
		_open_sound_played = true
		Sfx.play_at("sfx_cyt_domain_open", global_position + Vector3(0.0, 1.0, 0.0),
			1.0, 1.0, 12.0, 60.0)
	_elapsed += delta
	if _elapsed >= duration:
		if not _close_sound_played:
			_close_sound_played = true
			Sfx.play_at("sfx_cyt_domain_close", global_position + Vector3(0.0, 1.0, 0.0),
				0.0, 1.0, 12.0, 60.0)
		queue_free()
		return
	var alpha := fill_alpha
	if _elapsed < fade_in_seconds:
		alpha *= clampf(_elapsed / fade_in_seconds, 0.0, 1.0)
	var remain := duration - _elapsed
	if remain < fade_out_seconds:
		alpha *= clampf(remain / fade_out_seconds, 0.0, 1.0)
	_material.albedo_color = Color(1.0, 1.0, 1.0, alpha)
	_ring_material.albedo_color = Color(1.0, 0.82, 0.35, 0.9 * clampf(remain / fade_out_seconds, 0.0, 1.0))
	_trap_playable()


## Every playable character is kept inside the dome. Only nodes in the
## "playable" group are affected (other bodies are free to come and go).
func _trap_playable() -> void:
	var limit: float = maxf(radius - 0.45, 0.5)
	var y_limit: float = radius * 0.85
	for node in get_tree().get_nodes_in_group("playable"):
		if not (node is CharacterBody3D):
			continue
		var body: CharacterBody3D = node
		var rel: Vector3 = body.global_position - global_position
		var flat := Vector2(rel.x, rel.z)
		var changed := false
		if flat.length() > limit:
			flat = flat.normalized() * limit
			changed = true
		var y := rel.y
		if y > y_limit:
			y = y_limit
			changed = true
		if y < 0.0:
			y = 0.0
			changed = true
		if changed:
			body.global_position = global_position + Vector3(flat.x, y, flat.y)
			var outward := Vector3(rel.x, 0.0, rel.z).normalized()
			if outward.length_squared() > 0.001:
				var into_wall: float = body.velocity.dot(outward)
				if into_wall > 0.0:
					body.velocity -= outward * into_wall

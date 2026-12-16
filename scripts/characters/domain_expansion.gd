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

## Meshes are big (64x24 hemisphere + 64x8 torus); building them per cast was a
## noticeable spawn hitch on Web. Cache by size in this session.
static var _dome_cache: Dictionary = {}
static var _ring_cache: Dictionary = {}


func _ready() -> void:
	add_to_group("domain_zone")

	var dome_key := "%.2f|%d|%d" % [radius, int(face_tiles_around), int(face_tiles_up)]
	var mesh: SphereMesh = _dome_cache.get(dome_key, null)
	if mesh == null:
		mesh = SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius
		mesh.is_hemisphere = true
		mesh.radial_segments = 64
		mesh.rings = 24
		_dome_cache[dome_key] = mesh

	_material = StandardMaterial3D.new()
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
	var ring_key := "%.2f" % radius
	var ring: TorusMesh = _ring_cache.get(ring_key, null)
	if ring == null:
		ring = TorusMesh.new()
		ring.inner_radius = radius - 0.16
		ring.outer_radius = radius
		ring.rings = 64
		ring.ring_segments = 8
		_ring_cache[ring_key] = ring
	_ring_material = StandardMaterial3D.new()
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


func _physics_process(delta: float) -> void:
	_elapsed += delta
	if _elapsed >= duration:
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

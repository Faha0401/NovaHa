extends Node3D
##
## Cyt's ultimate: a domain expansion.
##
## A semi-transparent half-sphere dome whose surface is tiled with Cyt's face
## (the face image repeats instead of being stretched once across the dome).
##
## The wall is BOTH real collision and a per-frame backstop:
##   - "Wall" (StaticBody3D, collision layer 1 "World") is a hollow
##     hemisphere shell. The player CharacterBody3D mask (17) and the camera
##     SpringArm3D mask (17) both include layer 1, so move_and_slide slides
##     along the wall from either side and the third-person camera can no
##     longer slip out through the dome. Nothing physical can walk, jump, fly,
##     dash or slide through it.
##   - `_trap_playable()` runs after the playable bodies have moved and is the
##     backstop for what physics cannot see: scripted position writes,
##     respawns/teleports and a very fast dash tunneling a thin shell. It keeps
##     each playable body on the side of the wall it was already on (inside
##     bodies stay inside the half-sphere, outside bodies are kept outside) and
##     cancels the velocity that would carry it through.
## After `duration` seconds the dome (wall included) frees itself and the
## characters are free again.
##

const FACE_TEXTURE := preload("res://assets/models/characters/Cyt/cyt_face_tile.png")

## Collision layer of the "Wall" StaticBody3D: layer 1 "World". The player's
## collision_mask and SpringArm3D collision_mask are both 17 (World +
## Destructible), and so are the footstep ray and the hit-occlusion ray.
const WALL_COLLISION_LAYER := 1
## Collision hull resolution. Coarser than the visual shell: the chord sag is
## well inside the body margin (the visible surface stays just outside the
## collider, so a blocked body is never seen outside the dome wall).
const WALL_SEGMENTS_DESKTOP := 32
const WALL_RINGS_DESKTOP := 12
const WALL_SEGMENTS_WEB := 20
const WALL_RINGS_WEB := 8
## Fallback body (the player capsule) when a shape cannot be read.
const FALLBACK_TOP := 1.4
const FALLBACK_RADIUS := 0.35
## One-frame displacement above this is a teleport (respawn / scripted move),
## not walking, flying or dashing: the body re-picks its side by geometry.
const TELEPORT_STEP := 2.0

const BalanceScript := preload("res://autoload/balance.gd")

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

## Backstop state, keyed by CharacterBody3D instance id (rebuilt per dome;
## the dome lives `duration` seconds, so nothing needs pruning).
var _side_inside: Dictionary = {}   # id -> bool (true = trapped inside)
var _body_dims: Dictionary = {}     # id -> Vector2(top sphere-centre height, capsule radius)
var _body_prev: Dictionary = {}     # id -> Vector3 (last frame position relative to the dome)

## Meshes are big (64x24 hemisphere + 64x8 torus); building them per cast was a
## noticeable spawn hitch on Web. Cache by size in this session.
static var _dome_cache: Dictionary = {}
static var _ring_cache: Dictionary = {}
static var _wall_cache: Dictionary = {}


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
	_get_wall(r)
	while _dome_mat_pool.size() < MAT_PREWARM:
		_dome_mat_pool.append(StandardMaterial3D.new())
	while _ring_mat_pool.size() < MAT_PREWARM:
		_ring_mat_pool.append(StandardMaterial3D.new())


## Material setup shared by the real dome and the warm-up preview so both
## compile the same StandardMaterial3D variant (face texture + alpha +
## unshaded + cull disabled).
static func _configure_dome_material(m: StandardMaterial3D) -> void:
	m.albedo_texture = FACE_TEXTURE
	m.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.uv1_scale = Vector3(8.0, 3.0, 1.0)


static func _configure_ring_material(m: StandardMaterial3D) -> void:
	m.albedo_color = Color(1.0, 0.82, 0.35, 0.9)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.emission_enabled = true
	m.emission = Color(1.0, 0.72, 0.28)
	m.emission_energy_multiplier = 1.6


## One drawn, inert dome + rim for the central first-draw warm-up (fx_warmup.gd):
## the cached r=8 meshes with fresh materials of the same StandardMaterial
## variant as the real dome. No wall body, no group, no sound, no trapping;
## the pooled per-cast materials stay in the pool for the real cast.
static func warmup_preview(parent: Node3D) -> Node3D:
	warm_up()
	var root := Node3D.new()
	root.name = "DomainPreview"
	var dome_mat := StandardMaterial3D.new()
	_configure_dome_material(dome_mat)
	var dome := MeshInstance3D.new()
	dome.name = "Dome"
	dome.mesh = _get_dome(8.0)
	dome.material_override = dome_mat
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(dome)
	var ring_mat := StandardMaterial3D.new()
	_configure_ring_material(ring_mat)
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	rim.mesh = _get_ring(8.0)
	rim.material_override = ring_mat
	rim.position.y = 0.06
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	parent.add_child(root)
	return root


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


## Collision hull of the dome wall: the same hemisphere shell as the visual
## dome, coarser (chord sag ~0.07 m at r = 8, well inside the 0.35 m capsule
## radius, so the block happens just inside the visible face surface).
static func _get_wall(r: float) -> ConcavePolygonShape3D:
	var key := "%.2f" % r
	var shape: ConcavePolygonShape3D = _wall_cache.get(key, null)
	if shape == null:
		var hull := SphereMesh.new()
		hull.radius = r
		hull.height = r
		hull.is_hemisphere = true
		if OS.has_feature("web"):
			hull.radial_segments = WALL_SEGMENTS_WEB
			hull.rings = WALL_RINGS_WEB
		else:
			hull.radial_segments = WALL_SEGMENTS_DESKTOP
			hull.rings = WALL_RINGS_DESKTOP
		shape = hull.create_trimesh_shape() as ConcavePolygonShape3D
		if shape != null:
			# The shell must stop a body pressing outward from the inside too.
			shape.backface_collision = true
		_wall_cache[key] = shape
	return shape


func _ready() -> void:
	# Balance overrides (config/balance.json) apply to the authored defaults
	# only: a caller that set `radius` / `duration` explicitly before add_child
	# (probes, scripted domes) keeps its value.
	BalanceScript.apply_if_default(self, "radius", "cyt.domain_radius")
	BalanceScript.apply_if_default(self, "duration", "cyt.domain_duration")
	add_to_group("domain_zone")

	var mesh: SphereMesh = _get_dome(radius)
	_material = _acquire_mat(_dome_mat_pool)
	_configure_dome_material(_material)
	_material.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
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
	_configure_ring_material(_ring_material)
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	rim.mesh = ring
	rim.material_override = _ring_material
	rim.position.y = 0.06
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rim)

	# Real wall: a hollow hemisphere on the World layer. The player
	# CharacterBody3D mask (17) and the camera SpringArm3D mask (17) both
	# include it, so move_and_slide slides along it from either side (walking,
	# jumping, flying, dashing) and the third-person camera can no longer slip
	# out through the dome. The per-frame backstop in _trap_playable() still
	# runs after every body's step for teleports, respawns and tunneling.
	var wall := StaticBody3D.new()
	wall.name = "Wall"
	wall.collision_layer = WALL_COLLISION_LAYER
	wall.collision_mask = 0
	var wall_shape := CollisionShape3D.new()
	wall_shape.name = "WallShape"
	wall_shape.shape = _get_wall(radius)
	wall.add_child(wall_shape)
	add_child(wall)
	# The PvP host hit pipeline skips this body when ray-casting "world blocks"
	# (GameMode._world_blocks): a thrown projectile or a laser that overlaps the
	# dome shouldn't fizzle on the translucent wall. Grouped here so the hit
	# pipeline stays decoupled from the dome script (see GameMode._domain_wall_rids).
	wall.add_to_group("domain_wall")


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


## Backstop for the dome wall (the "Wall" StaticBody3D is the primary barrier;
## this runs after every playable body's own physics step).
##
## Each playable CharacterBody3D is kept on the side of the wall it was already
## on, so the dome is a two-way barrier: inside bodies (caster included) cannot
## leave and outside bodies cannot get in. "Inside" means the whole collision
## capsule fits inside the hemisphere: the capsule's top sphere centre
## (feet + top_h) must stay within `radius - capsule_radius` of the dome centre,
## so feet, head and top are all inside the visible shell - grounded, jumping,
## flying or dashing. The velocity component that would carry the body through
## the wall next frame is cancelled (sliding along it is kept).
## A per-frame displacement above TELEPORT_STEP is a teleport/respawn, not
## movement: that body re-picks its side from its geometry.
func _trap_playable() -> void:
	var origin: Vector3 = global_position
	var r_dome: float = maxf(radius, 0.5)
	var step_sq: float = TELEPORT_STEP * TELEPORT_STEP
	for node in get_tree().get_nodes_in_group("playable"):
		if not (node is CharacterBody3D):
			continue
		var body: CharacterBody3D = node
		var id: int = body.get_instance_id()
		var rel: Vector3 = body.global_position - origin
		var dims: Vector2 = _body_dims.get(id, Vector2.ZERO)
		if dims == Vector2.ZERO:
			dims = _measure_body(body)
			_body_dims[id] = dims
		var top_h: float = dims.x
		var reach: float = maxf(r_dome - dims.y, 0.05)
		var reach_sq: float = reach * reach
		var top_y: float = rel.y + top_h
		var h_sq: float = rel.x * rel.x + rel.z * rel.z
		var has_prev: bool = _body_prev.has(id)
		var prev: Vector3 = _body_prev.get(id, Vector3.ZERO)
		var inside: bool = _side_inside.get(id, false)
		if not has_prev or rel.distance_squared_to(prev) > step_sq:
			inside = rel.y >= -0.25 and h_sq + top_y * top_y <= (reach + 0.05) * (reach + 0.05)
			_side_inside[id] = inside
		_body_prev[id] = rel
		if inside:
			# Keep the whole capsule in the half-sphere: feet on the floor
			# (y >= 0) and the top sphere centre inside `reach`.
			var y: float = rel.y
			var max_y: float = maxf(reach - top_h, 0.0)
			if y < 0.0:
				y = 0.0
			elif y > max_y:
				y = max_y
			var hy: float = y + top_h
			var max_h_sq: float = maxf(reach_sq - hy * hy, 0.0)
			var changed: bool = y != rel.y
			if h_sq > max_h_sq:
				if h_sq > 1e-8:
					var s: float = sqrt(max_h_sq / h_sq)
					rel.x *= s
					rel.z *= s
				else:
					rel.x = 0.0
					rel.z = 0.0
				changed = true
			rel.y = y
			if changed:
				body.global_position = origin + rel
				var n := Vector3(rel.x, y + top_h, rel.z)
				if n.length_squared() > 1e-6:
					n = n.normalized()
					var vn: float = body.velocity.dot(n)
					if vn > 0.0:
						body.velocity -= n * vn
		else:
			# Outside: the top sphere centre must stay at or beyond `reach`
			# from the dome centre. Never pull an outside body in; a body that
			# got in under the backstop (fast dash, scripted write) is pushed
			# back out on its own side. Airborne: radial push; grounded: sideways.
			var d_sq: float = h_sq + top_y * top_y
			if d_sq >= reach_sq - 0.0001:
				continue
			var d: float = sqrt(d_sq)
			var y_feet: float = 0.0
			var hx: float = 0.0
			var hz: float = 0.0
			if d > 0.001:
				hx = rel.x / d * reach
				hz = rel.z / d * reach
				y_feet = top_y / d * reach - top_h
			if y_feet < 0.0:
				y_feet = maxf(rel.y, 0.0)
				var hmax: float = sqrt(maxf(reach_sq - (y_feet + top_h) * (y_feet + top_h), 0.0))
				if h_sq > 1e-8:
					var flat_len: float = sqrt(h_sq)
					hx = rel.x / flat_len * hmax
					hz = rel.z / flat_len * hmax
				else:
					hx = hmax
					hz = 0.0
			rel = Vector3(hx, y_feet, hz)
			body.global_position = origin + rel
			var n_out := Vector3(hx, y_feet + top_h, hz)
			if n_out.length_squared() > 1e-6:
				n_out = n_out.normalized()
				var vn_out: float = body.velocity.dot(n_out)
				if vn_out < 0.0:
					body.velocity -= n_out * vn_out


## Reads the body's first collision shape and returns
## Vector2(top capsule-sphere centre height above the body origin, capsule radius).
## Falls back to the player capsule when no supported shape is found.
func _measure_body(body: CharacterBody3D) -> Vector2:
	for child in body.get_children():
		if not (child is CollisionShape3D):
			continue
		var cs: CollisionShape3D = child
		var shape: Shape3D = cs.shape
		if shape == null:
			continue
		var top: float
		var half_w: float
		if shape is CapsuleShape3D:
			var cap: CapsuleShape3D = shape
			top = cs.position.y + cap.height * 0.5
			half_w = cap.radius
		elif shape is BoxShape3D:
			var box: BoxShape3D = shape
			top = cs.position.y + box.size.y * 0.5
			half_w = maxf(box.size.x, box.size.z) * 0.5
		elif shape is CylinderShape3D:
			var cyl: CylinderShape3D = shape
			top = cs.position.y + cyl.height * 0.5
			half_w = cyl.radius
		elif shape is SphereShape3D:
			var sph: SphereShape3D = shape
			top = cs.position.y + sph.radius
			half_w = sph.radius
		else:
			continue
		return Vector2(maxf(top - half_w, 0.0), maxf(half_w, 0.05))
	return Vector2(FALLBACK_TOP, FALLBACK_RADIUS)

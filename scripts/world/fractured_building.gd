extends Node3D
##
## Breakable building made of pre-fractured shards (Blender Cell Fracture, see
## tools/blender_fracture.py). Each shard is a MeshInstance3D under `Model`:
## intact it is a static piece with its own trimesh collider, and `damage_at`
## turns the pieces inside the hit radius into loose debris that fades away.
##
## Shards are destroyed, not modified: the visual mesh is hidden, the static
## collider freed, and a fresh RigidBody3D with the same mesh (and a convex hull
## collider) is spawned on the building's parent so the world-space impulse
## works regardless of the building's transform.
##
## Shards that were resting on a destroyed shard (their XZ footprints overlap
## enough) collapse after a short delay, so damage propagates up in vertical
## columns instead of the whole building vanishing at once.

@export_group("Debris")
## Seconds a piece stays whole before it starts to shrink away.
@export var debris_lifetime: float = 3.5
## Seconds the shrink takes.
@export var debris_fade: float = 0.5
## Horizontal launch speed away from the hit, m/s.
@export var burst_speed: float = 3.5
## Extra upward launch speed, m/s.
@export var burst_up_speed: float = 2.0
## RigidBody mass per shard; higher = heavier debris.
@export var debris_mass: float = 40.0

@export_group("Collapse")
## Pause before a supported shard above gives way.
@export var collapse_delay: float = 0.15
## How much of the smaller footprint must overlap for the upper shard to count
## as supported by the lower one (0..1).
@export_range(0.0, 1.0, 0.05) var collapse_overlap: float = 0.3
## How many shards above the hit a single impact may knock over. 0 disables
## collapse entirely; a hit always breaks the shards inside its own radius.
@export_range(0, 8) var collapse_layers: int = 2

@export_group("Collision")
## Average triangles per shard above which the intact colliders become convex
## hulls instead of exact trimesh shapes. Trimesh is exact but GodotPhysics
## tests capsule-vs-trimesh against every triangle, so dense meshes (the 60k+
## triangle truck/van shards) are far too slow when the player walks into them.
## Low-poly pieces (buildings, street props, trees) keep exact trimesh so their
## concave shapes (lamp arms, traffic lights, steps) do not turn into invisible
## blocks.
@export var convex_hull_avg_tris: int = 2500


class Shard:
	var view: MeshInstance3D
	var collider: StaticBody3D
	var mesh: Mesh
	## AABB in this building's local space.
	var bounds: AABB
	var center: Vector3
	var broken: bool = false


var _shards: Array[Shard] = []
var _ready_done: bool = false
## World-space AABB of the whole object (union of every shard). Checked first in
## `damage_at` so a projectile/beam only walks this object's shards when it can
## actually hit it — the group scan touches 300+ destructibles every frame.
var _world_bounds: AABB = AABB()

## Merged "as-authored" mesh shared between instances of the same scene, so
## the 18-24 shard meshes of an intact building/object cost one draw instead of
## dozens (web perf: intact city was 2.4k shard meshes / 15k draw calls).
static var _merged_cache: Dictionary = {}
## Screens that only show the city as a backdrop (the title screen) set this
## to false around adding `city.tscn`: shard colliders are the slowest part of
## building the city and a backdrop never needs physics. Restore it to true
## right after the add so the match still gets its colliders.
static var build_colliders: bool = true
## Mesh resource id -> triangle count and collider shape. City instances share
## their Mesh resources (3058 MeshInstance3D -> 684 unique meshes, 2489 shard
## colliders), so the face scan and shape build run once per unique shard mesh
## instead of once per placed shard.
static var _face_count_cache: Dictionary = {}
static var _shape_cache: Dictionary = {}
var _intact_view: MeshInstance3D = null
## Shared across every building so one explosion that breaks several walls
## plays a single crash instead of stacking one per building.
static var _last_break_sound_ms: int = -10000

## Simultaneous debris bodies across the whole scene. Each one is a full
## RigidBody3D + BoxShape3D + MeshInstance3D + tween, and a collapsing row of
## buildings can spawn 100+ in a single frame (web: physics + draw cost spike).
## Beyond the cap the oldest body is retired — it is normally the one already
## shrinking, so the visual loss is negligible while the cost stays bounded.
const DEBRIS_CAP_DESKTOP := 160
const DEBRIS_CAP_WEB := 96
## Live debris bodies, oldest first, shared by every building in the session.
static var _live_debris: Array = []


static func max_debris() -> int:
	return DEBRIS_CAP_WEB if OS.has_feature("web") else DEBRIS_CAP_DESKTOP


static func live_debris_count() -> int:
	_prune_debris()
	return _live_debris.size()


static func _prune_debris() -> void:
	var i := 0
	while i < _live_debris.size():
		var b: Variant = _live_debris[i]
		if b == null or not is_instance_valid(b):
			_live_debris.remove_at(i)
			continue
		var nd := b as Node
		if nd == null or not nd.is_inside_tree() or nd.is_queued_for_deletion():
			_live_debris.remove_at(i)
		else:
			i += 1


## Register a debris body and retire the oldest ones beyond the cap. The body
## being spawned is always kept.
static func _register_debris(body: Node3D) -> void:
	_prune_debris()
	_live_debris.append(body)
	var cap := max_debris()
	while _live_debris.size() > cap:
		var oldest: Variant = _live_debris.pop_front()
		if oldest != null and is_instance_valid(oldest) and oldest != body:
			(oldest as Node).queue_free()


# Classify by source scene, not the (often renamed) city instance.
var _break_sound := "sfx_building_break"


func _ready() -> void:
	var asset := scene_file_path.get_file().get_basename().to_lower()
	if (asset in ["bench", "prop_bench", "prop_crates", "box_a", "box_b", "fence"]
			or asset.begins_with("garden_fence_") or asset.begins_with("woodlog")
			or asset.begins_with("treestump") or asset.contains("tree_")
			or asset.begins_with("willow_")):
		_break_sound = "sfx_wood_break"
	add_to_group("destructible")
	_collect_shards()
	_ready_done = true


func _collect_shards() -> void:
	var model: Node = get_node_or_null("Model")
	if model == null:
		model = self
	var grass := scene_file_path.get_file().get_basename().to_lower() in ["cozy_park_terrain", "grass", "grass_short", "grass_tile"]
	var views: Array[MeshInstance3D] = []
	var total_faces: int = 0
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var view := node as MeshInstance3D
		if view == null or view.mesh == null:
			continue
		if view.name == "IntactMesh":
			continue
		views.append(view)
		var fc: int = _face_count_cache.get(view.mesh.get_instance_id(), -1)
		if fc < 0:
			fc = view.mesh.get_faces().size() / 3
			_face_count_cache[view.mesh.get_instance_id()] = fc
		total_faces += fc
	var use_convex: bool = views.size() > 0 and total_faces / views.size() > convex_hull_avg_tris
	var xfs: Array[Transform3D] = []
	for view in views:
		var shard := Shard.new()
		shard.view = view
		shard.mesh = view.mesh
		var xf := global_transform.affine_inverse() * view.global_transform
		xfs.append(xf)
		shard.bounds = xf * view.mesh.get_aabb()
		shard.center = shard.bounds.get_center()

		if build_colliders:
			# Collider as a child of the mesh so it inherits the mesh's
			# transform (the shard mesh is in its own local space). Dense
			# meshes use a convex hull (GodotPhysics capsule-vs-trimesh tests
			# every triangle: the truck is ~436 ms/frame intact); low-poly
			# pieces keep an exact trimesh so concave parts (lamp arms,
			# traffic lights, building back walls) do not become invisible
			# blocks. The shape is shared per mesh resource (see _shape_cache)
			# so every instance of a scene reuses the one built above.
			var body := StaticBody3D.new()
			body.name = "ShardCollider"
			if grass:
				body.add_to_group("grass_surface")
			body.collision_layer = 16  # Destructible
			body.collision_mask = 0
			var col := CollisionShape3D.new()
			var shape_key := "%d:%s" % [view.mesh.get_instance_id(), "c" if use_convex else "t"]
			var shape: Shape3D = _shape_cache.get(shape_key, null)
			if shape == null:
				if use_convex:
					shape = view.mesh.create_convex_shape()
					if shape == null:
						shape = view.mesh.create_trimesh_shape()
				else:
					shape = view.mesh.create_trimesh_shape()
				if shape != null:
					_shape_cache[shape_key] = shape
			col.shape = shape
			body.add_child(col)
			view.add_child(body)
			shard.collider = body
		_shards.append(shard)
	_build_intact_visual(views, xfs, total_faces)
	if not _shards.is_empty():
		var union: AABB = _shards[0].bounds
		for i in range(1, _shards.size()):
			union = union.merge(_shards[i].bounds)
		_world_bounds = global_transform * union
	else:
		_world_bounds = AABB()


## Merge every shard mesh into one ArrayMesh (one surface per material) and
## hide the shard meshes while the object is intact. The first break swaps
## back to the individual shards (and frees the merged mesh instance).
func _build_intact_visual(views: Array[MeshInstance3D], xfs: Array[Transform3D], total_faces: int) -> void:
	if views.is_empty():
		return
	var key := get_scene_file_path()
	var merged: ArrayMesh = _merged_cache.get(key, null) if key != "" else null
	if merged == null:
		var inv := global_transform.affine_inverse()
		var tools: Dictionary = {}
		for i in views.size():
			var mesh: Mesh = views[i].mesh
			var xf := inv * views[i].global_transform
			for s in mesh.get_surface_count():
				var mat: Material = mesh.surface_get_material(s)
				var st: SurfaceTool = tools.get(mat, null)
				if st == null:
					st = SurfaceTool.new()
					st.set_material(mat)
					tools[mat] = st
				st.append_from(mesh, s, xf)
		merged = ArrayMesh.new()
		for mat in tools:
			(tools[mat] as SurfaceTool).commit(merged)
		if key != "":
			_merged_cache[key] = merged
	var node := MeshInstance3D.new()
	node.name = "IntactMesh"
	node.mesh = merged
	# Small props do not need to cast shadows into the directional cascade.
	node.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if total_faces < 300
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	add_child(node)
	_intact_view = node
	for v in views:
		v.visible = false


func _show_shards() -> void:
	for s in _shards:
		if not s.broken:
			s.view.visible = true
	if _intact_view != null:
		_intact_view.queue_free()
		_intact_view = null


## Local hit entry point (probes and old callers): destroys shards in range
## without any network routing. Multiplayer callers must go through
## `WorldDamage.hit(...)` instead so a hit travels the network only once
## instead of once per destructible.
## `center_world` is a world-space position, `radius` in metres. `damage` is
## ignored for now: a hit inside the radius destroys the shard outright.
func damage_at(center_world: Vector3, radius: float, damage: float = 0.0) -> void:
	apply_damage(center_world, radius, damage)


## Applies a destructible hit locally (no network routing). Returns how many
## shards broke. Called by WorldDamage.apply on every peer (single-player,
## host, and clients replaying the host's "dmg" event).
func apply_damage(center_world: Vector3, radius: float, _damage: float = 0.0) -> int:
	if not _ready_done:
		return 0
	# Cheap reject first: most of the 300+ destructibles are far from this hit.
	if _distance_to_aabb(center_world, _world_bounds) > radius:
		return 0
	var center := to_local(center_world)
	var hit: Array[Shard] = []
	for s in _shards:
		if s.broken:
			continue
		if _distance_to_aabb(center, s.bounds) <= radius:
			hit.append(s)
	for s in hit:
		_break(s, center_world, 0)
	return hit.size()


func _break(shard: Shard, impact_world: Vector3, depth: int = 0) -> void:
	if shard.broken:
		return
	# One crash per burst across ALL buildings (a slam can break 10+ shards in
	# several objects at once); kept quiet because the file is already loud.
	var now_ms := Time.get_ticks_msec()
	if now_ms - _last_break_sound_ms >= 220:
		_last_break_sound_ms = now_ms
		Sfx.play_at(_break_sound, impact_world, -5.0 if _break_sound == "sfx_wood_break" else -10.0, randf_range(0.92, 1.08), 9.0, 40.0)
	shard.broken = true
	_show_shards()
	_spawn_debris(shard, impact_world)
	if shard.collider != null:
		shard.collider.queue_free()
		shard.collider = null
	shard.view.visible = false
	if depth < collapse_layers:
		_propagate_collapse(shard, impact_world, depth)


func _spawn_debris(shard: Shard, impact_world: Vector3) -> void:
	var view := shard.view
	var world_xf := view.global_transform

	var body := RigidBody3D.new()
	body.name = "Debris"
	body.collision_layer = 0
	body.collision_mask = 1  # world only, so debris does not push the player
	body.mass = debris_mass
	body.add_to_group("debris")

	# RigidBody3D drops any scale from its transform on the next physics step
	# (physics only stores rotation + origin), so a shard spawned under the
	# scaled Model would collapse to 1/5 size. Keep the visual scale on the
	# mesh child and scale the hull points instead.
	var rot := world_xf.basis.orthonormalized()
	var scale := world_xf.basis.get_scale()

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = shard.mesh
	mesh_inst.transform = Transform3D(rot.inverse() * world_xf.basis, Vector3.ZERO)
	# Debris pieces are tiny and fly away within a few seconds: skipping their
	# shadow keeps breaking a wall from flooding the shadow atlas render.
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh_inst)

	var col := CollisionShape3D.new()
	# A BoxShape3D from the shard's local AABB is orders of magnitude cheaper to
	# build than create_convex_shape() (which scans every triangle) and is all
	# the debris needs for tumbling on the ground.
	var box := BoxShape3D.new()
	var aabb := shard.mesh.get_aabb()
	box.size = aabb.size * scale
	col.shape = box
	col.position = aabb.get_center() * scale
	body.add_child(col)

	var host := get_parent()
	if host == null:
		host = get_tree().current_scene
	host.add_child(body)
	body.global_transform = Transform3D(rot, world_xf.origin)
	_register_debris(body)

	# Push away from the impact point, into the wall, plus a little lift.
	var direction := (shard.center - to_local(impact_world))
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		direction = Vector3.FORWARD
	direction = global_transform.basis * direction.normalized()
	var impulse := direction * burst_speed + Vector3.UP * burst_up_speed
	body.linear_velocity = impulse * 0.5
	body.angular_velocity = Vector3(
		randf_range(-0.9, 0.9), randf_range(-0.9, 0.9), randf_range(-0.9, 0.9))

	var tween := body.create_tween()
	tween.tween_interval(debris_lifetime)
	tween.tween_property(mesh_inst, "scale", Vector3.ZERO, debris_fade)
	tween.tween_callback(body.queue_free)


func _propagate_collapse(shard: Shard, impact_world: Vector3, depth: int) -> void:
	await get_tree().create_timer(collapse_delay).timeout
	if not is_inside_tree():
		return
	var area := _xz_area(shard.bounds)
	if area <= 0.0001:
		return
	# Only look at the layer immediately resting on this shard: the closest
	# unbroken shard above whose footprint overlaps enough to count as support.
	var best: Shard = null
	var best_overlap := 0.0
	var best_y := 1e9
	for s in _shards:
		if s.broken:
			continue
		if s.center.y <= shard.center.y + 0.05:
			continue
		var overlap := _xz_overlap(s.bounds, shard.bounds)
		if overlap < collapse_overlap * minf(area, _xz_area(s.bounds)):
			continue
		if s.center.y < best_y - 0.5:
			best_y = s.center.y
			best = s
			best_overlap = overlap
		elif absf(s.center.y - best_y) <= 0.5 and overlap > best_overlap:
			best_overlap = overlap
			best = s
	if best == null:
		return
	_break(best, impact_world, depth + 1)


func shards_total() -> int:
	return _shards.size()


func shards_standing() -> int:
	var n := 0
	for s in _shards:
		if not s.broken:
			n += 1
	return n


func is_shattered() -> bool:
	return _shards.size() > 0 and shards_standing() == 0


func _distance_to_aabb(p: Vector3, b: AABB) -> float:
	var closest := Vector3(
		clampf(p.x, b.position.x, b.end.x),
		clampf(p.y, b.position.y, b.end.y),
		clampf(p.z, b.position.z, b.end.z),
	)
	return p.distance_to(closest)


func _xz_area(b: AABB) -> float:
	return maxf(b.size.x, 0.0) * maxf(b.size.z, 0.0)


func _xz_overlap(a: AABB, b: AABB) -> float:
	var x := minf(a.end.x, b.end.x) - maxf(a.position.x, b.position.x)
	var z := minf(a.end.z, b.end.z) - maxf(a.position.z, b.position.z)
	if x <= 0.0 or z <= 0.0:
		return 0.0
	return x * z

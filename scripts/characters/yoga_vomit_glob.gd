extends Node3D
##
## Yoga's ultimate throw-up projectile (v1.3): a lobbed green liquid glob that
## flies a ballistic arc and splashes on the first thing it touches (the static
## world, a destructible, or another player's body).
##
## The splash is a brief cosmetic liquid burst (the old puddle look, only for
## `splash_time` s) plus, for the local player's own throw:
##   - `WorldDamage.hit(...)` in `splash_radius * 0.85` breaks destructibles;
##   - other playable characters within `splash_radius * 0.9` are stunned for
##     `stun_time` s (host-authoritative in PvP via GameMode.local_splash_stun).
## There is NO lingering damaging puddle.
##
## Mirrors spawned on other clients (`cosmetic = true`) only fly and splash for
## the eyes: no damage, no stun.
##

const BalanceScript := preload("res://autoload/balance.gd")
const YogaVomitScript := preload("res://scripts/characters/yoga_vomit.gd")

## Collision layers the glob splats on: 1 = static world (floor/buildings),
## 16 = destructible building bodies (layer 5). The Cyt domain wall (also on
## layer 1) is excluded at query time so a translucent domain never stops a
## glob mid-air.
const WORLD_MASK := 17
const BODY_RADIUS := 0.42

## Visual radius of the flying glob.
@export var radius: float = 0.22
## Splash / damage radius at the landing point.
@export var splash_radius: float = 2.0
## How long the splash liquid visual stays after the impact.
@export var splash_time: float = 0.75
## Stun seconds applied to other players caught in the splash.
@export var stun_time: float = 2.0
## Destructible damage of the splash.
@export var break_damage: float = 200.0
@export var gravity: float = 16.0
## Safety lifetime; a normal lob lands well before this.
@export var lifetime: float = 3.0
## Purely visual mirror of another client's throw.
var cosmetic: bool = false
var caster: Node3D = null

const BASE_ALPHA := 0.88

static var _mesh_cache: SphereMesh = null

var _vel: Vector3 = Vector3.ZERO
var _age: float = 0.0
var _done: bool = false
var _mat: ShaderMaterial = null
var _pvp_uid: int = randi()


static func _get_mesh() -> SphereMesh:
	if _mesh_cache == null:
		var sp := SphereMesh.new()
		sp.radius = 1.0
		sp.height = 2.0
		if OS.has_feature("web"):
			sp.radial_segments = 10
			sp.rings = 5
		else:
			sp.radial_segments = 16
			sp.rings = 8
		_mesh_cache = sp
	return _mesh_cache


## Pre-build the shared liquid shader + glob mesh so the first throw never
## allocates or compiles mid-fight (called by fx_warmup.gd).
static func warm_up() -> void:
	YogaVomitScript.warm_up()
	_get_mesh()


## One drawn, inert preview of the flying glob for the central first-draw
## warm-up (fx_warmup.gd). Uses a FRESH ShaderMaterial (not the puddle pool) so
## the pool stays full for the first real puddle.
static func warmup_preview(parent: Node3D) -> Node3D:
	warm_up()
	var root := Node3D.new()
	root.name = "YogaVomitGlobPreview"
	var mat: ShaderMaterial = YogaVomitScript._new_material()
	mat.set_shader_parameter("seed_offset", 12.0)
	mat.set_shader_parameter("alpha", BASE_ALPHA)
	var mi := MeshInstance3D.new()
	mi.mesh = _get_mesh()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.scale = Vector3(0.22, 0.19, 0.22)
	root.add_child(mi)
	parent.add_child(root)
	return root


func _ready() -> void:
	BalanceScript.apply_if_default(self, "radius", "yoga.vomit_glob_radius")
	BalanceScript.apply_if_default(self, "splash_radius", "yoga.vomit_glob_splash_radius")
	BalanceScript.apply_if_default(self, "splash_time", "yoga.vomit_glob_splash_time")
	BalanceScript.apply_if_default(self, "gravity", "yoga.vomit_glob_gravity")
	BalanceScript.apply_if_default(self, "lifetime", "yoga.vomit_glob_lifetime")
	BalanceScript.apply_if_default(self, "stun_time", "yoga.vomit_stun")
	BalanceScript.apply_if_default(self, "break_damage", "yoga.vomit_damage")
	_mat = YogaVomitScript._acquire_material()
	_mat.set_shader_parameter("seed_offset", randf_range(0.0, 100.0))
	_mat.set_shader_parameter("alpha", BASE_ALPHA)
	var mi := MeshInstance3D.new()
	mi.name = "Glob"
	mi.mesh = _get_mesh()
	mi.material_override = _mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.scale = Vector3(radius, radius * 0.86, radius)
	add_child(mi)
	set_physics_process(false)


func _exit_tree() -> void:
	YogaVomitScript._release_material(_mat)
	_mat = null


## Starts the lob from world `origin` with initial velocity `velocity` (m/s).
func launch(origin: Vector3, velocity: Vector3) -> void:
	global_position = origin
	_vel = velocity
	_age = 0.0
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	if _done:
		return
	_age += delta
	if _age >= lifetime:
		_impact(Vector3(global_position.x, 0.02, global_position.z))
		return
	var from: Vector3 = global_position
	_vel.y -= gravity * delta
	var to: Vector3 = from + _vel * delta
	# 1) Another player's body in the way (anyone but the thrower).
	var body_hit: Variant = _body_hit(to)
	if body_hit != null:
		_impact(body_hit)
		return
	# 2) Static world / destructibles along this step.
	var space := _space()
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(from, to, WORLD_MASK)
		q.collide_with_areas = false
		q.collide_with_bodies = true
		var excl: Array[RID] = _domain_wall_rids()
		if not excl.is_empty():
			q.exclude = excl
		var res := space.intersect_ray(q)
		if not res.is_empty():
			_impact(res.get("position", to))
			return
	# 3) Ground plane fallback (y = 0) when no collider was hit.
	if to.y <= 0.02:
		_impact(Vector3(to.x, 0.02, to.z))
		return
	global_position = to


func _space() -> PhysicsDirectSpaceState3D:
	var vp := get_viewport()
	if vp == null:
		return null
	var world := vp.find_world_3d()
	if world == null:
		return null
	return world.direct_space_state


## RIDs of active Cyt domain walls (see domain_expansion.gd). A translucent
## domain is not a physical wall for thrown globs.
func _domain_wall_rids() -> Array[RID]:
	var out: Array[RID] = []
	if get_tree() == null:
		return out
	for node in get_tree().get_nodes_in_group("domain_wall"):
		if node is CollisionObject3D:
			out.append((node as CollisionObject3D).get_rid())
	return out


## Returns the impact point when `at` touches another player's body, else null.
## Covers local playable bodies (offline PvP / the caster is skipped) and the
## remote PvP avatars (NetGame's `_avatars`, which are not physics bodies).
func _body_hit(at: Vector3) -> Variant:
	var reach: float = radius + BODY_RADIUS + 0.12
	var best_d: float = 1e9
	var hit: bool = false
	for node in get_tree().get_nodes_in_group("playable"):
		if node == caster or not is_instance_valid(node) or not (node is Node3D):
			continue
		var p: Vector3 = (node as Node3D).global_position
		if at.y < p.y + 0.05 or at.y > p.y + 1.9:
			continue
		var dx: float = at.x - p.x
		var dz: float = at.z - p.z
		var d2: float = dx * dx + dz * dz
		if d2 <= reach * reach and d2 < best_d:
			best_d = d2
			hit = true
	if not hit:
		var ng := get_tree().get_first_node_in_group("net_game")
		if ng != null:
			var avs: Variant = ng.get("_avatars")
			if avs is Dictionary:
				for pid in (avs as Dictionary).keys():
					var av: Variant = (avs as Dictionary)[pid]
					if not (av is Node3D) or not is_instance_valid(av):
						continue
					var p2: Vector3 = (av as Node3D).global_position
					if at.y < p2.y + 0.05 or at.y > p2.y + 1.9:
						continue
					var dx2: float = at.x - p2.x
					var dz2: float = at.z - p2.z
					var d2b: float = dx2 * dx2 + dz2 * dz2
					if d2b <= reach * reach and d2b < best_d:
						best_d = d2b
						hit = true
	return at if hit else null


func _impact(point: Vector3) -> void:
	if _done:
		return
	_done = true
	set_physics_process(false)
	_spawn_splash(point)
	if cosmetic:
		queue_free()
		return
	if is_inside_tree():
		WorldDamage.hit(self, point + Vector3(0.0, 0.4, 0.0), splash_radius * 0.85, break_damage, "yoga_vomit")
	_apply_stun(point)
	queue_free()


## Short-lived liquid splash visual (the old puddle look, no gameplay).
func _spawn_splash(point: Vector3) -> void:
	var parent: Node = get_parent()
	if parent == null or not is_inside_tree():
		return
	var splash: Node3D = YogaVomitScript.new()
	if splash == null:
		return
	splash.set("cosmetic", true)
	# Explicit per-instance values MUST be set before add_child: the puddle's
	# _ready() keeps non-default exports (otherwise it would apply the balance
	# lifetime / stun / damage of the old lingering puddle).
	splash.set("radius", splash_radius * 0.75)
	splash.set("lifetime", splash_time)
	splash.set("stun_time", 0.0)
	splash.set("break_damage", 0.0)
	var pos := Vector3(point.x, 0.02, point.z)
	if parent is Node3D:
		splash.position = (parent as Node3D).to_local(pos)
	else:
		splash.position = pos
	parent.add_child(splash)


func _apply_stun(point: Vector3) -> void:
	if stun_time <= 0.0:
		return
	var limit: float = splash_radius * 0.9
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and bool(gm.call("is_active")):
		if gm.has_method("local_splash_stun"):
			gm.call("local_splash_stun", point, limit, stun_time, _pvp_uid)
		return
	for node in get_tree().get_nodes_in_group("playable"):
		if node == caster or not is_instance_valid(node) or not (node is Node3D):
			continue
		var off: Vector3 = (node as Node3D).global_position - point
		if Vector2(off.x, off.z).length() <= limit and absf(off.y) <= 1.6:
			if node.has_method("apply_stun"):
				node.call("apply_stun", stun_time)

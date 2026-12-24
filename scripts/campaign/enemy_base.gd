## Shared base for campaign enemies (v2.0 solo stages).
##
## Enemies are lightweight Node3D simulations driven by the StageRunner: they
## chase the player, take damage through StageRunner.hit_enemies and report
## their death back to the runner. They live on no physics layer, so the
## player's CharacterBody never collides with them; the runner's scripts call
## take_bash() for the shield-bash knockback/stun.
extends Node3D

var kind: String = "robot"
var hp: float = 100.0
var max_hp: float = 100.0
var radius: float = 0.45
var alive: bool = true
var runner: Node = null
var cfg: Dictionary = {}
var _stun_left: float = 0.0
var _knock_vel: Vector3 = Vector3.ZERO


func setup(p_runner: Node, p_config: Dictionary) -> void:
	runner = p_runner
	cfg = p_config
	kind = String(cfg.get("kind", kind))
	max_hp = float(cfg.get("hp", max_hp))
	hp = max_hp
	radius = float(cfg.get("radius", radius))
	add_to_group("campaign_enemy")


func apply_damage(amount: float) -> void:
	if not alive or amount <= 0.0:
		return
	hp = maxf(0.0, hp - amount)
	if hp <= 0.0:
		die()


## Shield bash: knockback away from `center` (along XZ) + stun + damage.
func take_bash(center: Vector3, bash_radius: float, knockback: float, stun: float, damage: float) -> void:
	if not alive:
		return
	var flat := global_position - center
	flat.y = 0.0
	if flat.length() > bash_radius + radius:
		return
	var dir := flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	_stun_left = maxf(_stun_left, stun)
	_knock_vel = dir * (knockback / maxf(0.05, minf(stun, 0.6)))
	apply_damage(damage)


func die() -> void:
	if not alive:
		return
	alive = false
	_on_death()
	if runner != null and is_instance_valid(runner):
		runner.call("on_enemy_died", self)
	queue_free()


## Override for death effects (the tank explodes, the robot explodes, the clone
## just vanishes).
func _on_death() -> void:
	pass


func _physics_process(delta: float) -> void:
	if not alive:
		return
	if _stun_left > 0.0:
		_stun_left = maxf(0.0, _stun_left - delta)
		if _knock_vel.length() > 0.05:
			_move_world(_knock_vel * delta)
			_knock_vel = _knock_vel.move_toward(Vector3.ZERO, delta * maxf(1.0, _knock_vel.length() / 0.6))
		return
	_tick(delta)


func _tick(_delta: float) -> void:
	pass


# --- helpers shared by subclasses -------------------------------------------------

func _player_node() -> Node3D:
	if runner == null or not is_instance_valid(runner):
		return null
	var n: Variant = runner.call("player_node")
	if n != null and is_instance_valid(n) and n is Node3D:
		return n as Node3D
	return null


func _player_pos() -> Vector3:
	var p := _player_node()
	return p.global_position if p != null and is_instance_valid(p) else global_position


func _space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var w := get_world_3d()
	return w.direct_space_state if w != null else null


func _ground_at(x: float, z: float, from_y: float) -> float:
	var space := _space()
	if space == null:
		return from_y
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, from_y + 1.2, z), Vector3(x, from_y - 12.0, z), 1, _exclude_rids())
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return from_y
	return float((hit["position"] as Vector3).y)


func _exclude_rids() -> Array[RID]:
	# Ignore clone capsule bodies (layer 1) so ground/wall rays never hit a
	# fellow enemy and lift it into the air.
	var ex: Array[RID] = []
	if is_inside_tree():
		for g in ["clone_body", "variant_body"]:
			for n in get_tree().get_nodes_in_group(g):
				if n is CollisionObject3D:
					ex.append((n as CollisionObject3D).get_rid())
	return ex


func _ground_self() -> void:
	global_position.y = _ground_at(global_position.x, global_position.z, global_position.y)


## Horizontal move with a chest-height wall ray (World layer 1). Tries the full
## step, then X-only, then Z-only, and keeps the feet on the ground.
func _move_world(motion: Vector3) -> void:
	if not is_inside_tree():
		return
	var from := global_position
	var space := _space()
	if space == null:
		global_position = Vector3(from.x + motion.x, from.y, from.z + motion.z)
		_ground_self()
		return
	var ex := _exclude_rids()
	var gy := _ground_at(from.x, from.z, from.y)
	var chest := Vector3(from.x, gy + 0.9, from.z)
	var step := Vector3(motion.x, 0.0, motion.z)
	if step.length_squared() <= 0.0000001:
		global_position.y = gy
		return
	var candidates: Array[Vector3] = [step, Vector3(step.x, 0.0, 0.0), Vector3(0.0, 0.0, step.z)]
	for c in candidates:
		if absf(c.x) + absf(c.z) <= 0.00001:
			continue
		var to := Vector3(from.x + c.x, gy + 0.9, from.z + c.z)
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(chest, to, 1, ex)).is_empty():
			var ny := _ground_at(to.x, to.z, gy)
			global_position = Vector3(to.x, ny, to.z)
			return
	global_position.y = gy


## Ring point around the player on the ground (used by the runner for spawns).
func _face(target: Vector3) -> void:
	var flat := Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
	if flat.length() > 0.001:
		rotation.y = atan2(-flat.x, -flat.z)

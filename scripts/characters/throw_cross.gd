extends Node3D
##
## A wooden cross thrown by John Ma's special (and during his ultimate).
## Flies straight, damages destructible shards it touches and punts kickable
## props (the basketball) out of the way, then frees itself.
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var speed: float = 13.0
@export var damage: float = 60.0
@export var hit_radius: float = 0.6
@export var lifetime: float = 1.4
@export var tumble_speed: float = 10.0
## Set on copies spawned on other clients to mirror another player's throw:
## the copy only flies/kicks nothing, it never deals damage.
var cosmetic: bool = false

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
## Hit action id (backlog §3): one id per thrown cross, used by the host to
## dedupe (attacker, action, target) and by the sweep report stream.
var _action_id: int = 0


func _ready() -> void:
	BalanceScript.apply_exports(self, "john.cross")
	set_physics_process(false)


func launch(direction: Vector3) -> void:
	# The controller aims the throw at the cursor, including the vertical part,
	# so the cross can be sent at something above or below eye level.
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	dir = dir.normalized()
	_velocity = dir * speed
	_time_left = lifetime
	_action_id = 0 if cosmetic else _next_action_id()
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	var prev := global_position
	global_position += _velocity * delta
	rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		# World damage stays the per-frame sphere; player damage is the swept
		# segment prev -> now so fast crosses cannot tunnel between frames.
		WorldDamage.hit(self, global_position, hit_radius, damage)
		_sweep(prev, global_position)
		var dir := _velocity.normalized()
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var off := pos - global_position
				if Vector2(off.x, off.z).length() <= hit_radius and absf(off.y) <= 1.2:
					body.kick(dir, 1.0)
	if _time_left <= 0.0:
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
	gm.call("local_sweep_hit", prev, cur, hit_radius, damage, "john_cross", _action_id)


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)

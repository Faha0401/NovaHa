extends Node3D
##
## A beer can thrown by Yoga's normal attack. Flies straight, tumbles, damages
## destructible shards it touches and punts kickable props (the basketball),
## then frees itself.
##
## `size_multiplier` is random (4x - 6x) while Yoga is drunk; the model root
## is scaled and the hit radius grows with it. PvE damage stays constant; the
## PvP damage is multiplied by `pvp_damage_multiplier` (1.5 while drunk).
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var speed: float = 14.0
@export var damage: float = 60.0
@export var hit_radius: float = 0.55
@export var lifetime: float = 1.6
@export var tumble_speed: float = 11.0
@export var base_scale: float = 0.075
## Set on copies spawned on other clients to mirror Yoga's throw: the copy
## only flies, it never deals damage or kicks anything.
var cosmetic: bool = false
## Multiplies the PvP damage of this throw (1.5 while Yoga is drunk, 1.0
## otherwise). The PvE world damage is not affected.
var pvp_damage_multiplier: float = 1.0

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
var _hit_radius: float = 0.55
## Hit action id (backlog §3): one id per thrown can, used by the host to
## dedupe (attacker, action, target) and by the sweep report stream.
var _action_id: int = 0


func _ready() -> void:
	BalanceScript.apply_exports(self, "yoga.beer")
	scale = Vector3.ONE * base_scale
	set_physics_process(false)


## Launch the can. `size_multiplier` 1.0 = normal, 0.6-4.0 while drunk.
func launch(direction: Vector3, size_multiplier: float = 1.0) -> void:
	var mult: float = clampf(size_multiplier, 0.05, 8.0)
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	_velocity = dir.normalized() * speed
	_time_left = lifetime
	scale = Vector3.ONE * base_scale * mult
	_hit_radius = hit_radius * mult
	_action_id = 0 if cosmetic else _next_action_id()
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	var prev := global_position
	global_position += _velocity * delta
	rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		# World damage stays the per-frame sphere; player damage is the swept
		# segment prev -> now so fast cans cannot tunnel between frames.
		WorldDamage.hit(self, global_position, _hit_radius, damage)
		_sweep(prev, global_position)
		var dir := _velocity.normalized()
		for body in get_tree().get_nodes_in_group("kickable"):
			if body is Node3D and body.has_method("kick"):
				var pos: Vector3 = (body as Node3D).global_position
				var off := pos - global_position
				if Vector2(off.x, off.z).length() <= _hit_radius and absf(off.y) <= 1.2:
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
	gm.call("local_sweep_hit", prev, cur, _hit_radius, damage, "yoga_beer", _action_id, pvp_damage_multiplier)


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)

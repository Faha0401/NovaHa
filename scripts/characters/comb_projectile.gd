extends Node3D
##
## The wooden comb Boatship throws with his normal attack. Flies straight,
## tumbles, damages destructibles it touches and punts kickable props, then
## frees itself. Uses the same swept hit report as the cross so fast combs
## cannot tunnel through players.
##

const BalanceScript := preload("res://autoload/balance.gd")

@export var speed: float = 16.0
@export var damage: float = 40.0
## Scaled up ~3x together with the visual comb (Model scale 4.35 in the
## scene) so the hit sphere matches what the player sees.
@export var hit_radius: float = 0.70
@export var lifetime: float = 1.4
@export var tumble_speed: float = 14.0
## Set on copies spawned on other clients to mirror another player's throw:
## the copy only flies/kicks nothing, it never deals damage.
var cosmetic: bool = false

var _velocity: Vector3 = Vector3.ZERO
var _time_left: float = 0.0
var _action_id: int = 0


func _ready() -> void:
	BalanceScript.apply_exports(self, "boatship.comb")
	damage = BalanceScript.num("boatship.comb_damage", damage)
	set_physics_process(false)


func launch(direction: Vector3) -> void:
	var dir := direction.normalized()
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	_velocity = dir.normalized() * speed
	_time_left = lifetime
	_action_id = 0 if cosmetic else _next_action_id()
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_time_left -= delta
	var prev := global_position
	global_position += _velocity * delta
	rotate_object_local(Vector3.RIGHT, tumble_speed * delta)
	if not cosmetic:
		WorldDamage.hit(self, global_position, hit_radius, damage, "boatship_comb")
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
	gm.call("local_sweep_hit", prev, cur, hit_radius, damage, "boatship_comb", _action_id)


func _sweep_end() -> void:
	if cosmetic or _action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", _action_id)

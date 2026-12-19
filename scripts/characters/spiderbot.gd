extends Node3D
##
## One of Kaho's spider-bot summons.
##
## Follows the player in a single line (slot 0 closest, slot 2 farthest) by
## chasing the point on the player's breadcrumb trail that is `slot_distance`
## metres behind him. Following the trail keeps the bots in a neat queue and
## stops them from overlapping each other. While it moves it does many short,
## quick hops; when it stops it settles on the ground.
##
## Commands:
##  - shoot_beam(dir)        : fires one Kaho laser from its body.
##  - start_explode_dash(dir): special - dashes in `dir` (movement only: the
##                             dash deals NO damage), then explodes and removes
##                             itself; the explosion is the only damage it deals.
##

signal finished(bot: Node3D)

const AttackAreaIndicatorScript := preload("res://scripts/characters/attack_area_indicator.gd")
const BalanceScript := preload("res://autoload/balance.gd")

@export var follow_speed: float = 7.5
@export var follow_gain: float = 5.0
@export var hop_height: float = 0.16
## Hops per second while moving: the bob is abs(sin) at TAU * hop_rate, so the
## hop period is 1/(2*hop_rate) s (1.5 -> one short hop every ~0.33 s).
@export var hop_rate: float = 1.5
@export var min_separation: float = 1.15

@export var dash_speed: float = 15.0
@export var dash_range: float = 7.0
@export var explode_radius: float = 2.6
@export var explode_damage: float = 150.0

var controller: Node3D = null
var slot: int = 0
var slot_distance: float = 1.35
var alive: bool = true
var dashing: bool = false

var _model: Node3D = null
var _velocity: Vector3 = Vector3.ZERO
var _yaw: float = 0.0
var _hop_clock: float = 0.0
var _dash_dir: Vector3 = Vector3.FORWARD
var _dash_left: float = 0.0
var _dash_travel: float = 0.0
## Hit action id (backlog §3): one per explosion. The host dedupes
## (attacker, action, target), so a boom hits each target once. (The dash is
## movement only and deals no damage, so it needs no action id.)
var _boom_action_id: int = 0
## Red ground disc at the predicted landing point of the explode dash (pure
## visual, see attack_area_indicator.gd); removed when the explosion lands.
var _area_indicator = null


func _ready() -> void:
	BalanceScript.apply_exports(self, "kaho.robot")
	add_to_group("kaho_robot")
	_model = get_node_or_null("Model")
	_hop_clock = fmod(float(get_instance_id()) * 0.37, TAU)


func setup(owner_ctrl: Node3D, slot_index: int) -> void:
	controller = owner_ctrl
	slot = slot_index
	slot_distance = 1.35 + 1.35 * float(slot)


func current_slot_distance() -> float:
	return 1.35 + 1.35 * float(slot)


func shoot_beam(dir: Vector3) -> void:
	if not alive or dashing or controller == null:
		return
	if controller.has_method("kaho_fire_laser"):
		controller.kaho_fire_laser(global_position + Vector3(0.0, 0.42, 0.0), dir)


func start_explode_dash(dir: Vector3) -> bool:
	if not alive or dashing:
		return false
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		return false
	_dash_dir = flat.normalized()
	dashing = true
	_dash_left = maxf(dash_range / maxf(dash_speed, 0.1), 0.05)
	_dash_travel = 0.0
	_velocity = Vector3.ZERO
	_clear_area_indicator()
	# Show where the boom will land: the dash travels `dash_range` in a straight
	# line and _explode() hits a sphere of `explode_radius` at its end point.
	var landing: Vector3 = global_position + _dash_dir * dash_range
	_area_indicator = AttackAreaIndicatorScript.spawn_at(self, landing, explode_radius, _dash_left)
	return true


func _clear_area_indicator() -> void:
	if _area_indicator != null and is_instance_valid(_area_indicator):
		_area_indicator.finish()
	_area_indicator = null


func _exit_tree() -> void:
	_clear_area_indicator()


func _physics_process(delta: float) -> void:
	if not alive:
		return
	if dashing:
		_physics_dash(delta)
		return
	_follow(delta)


func _follow(delta: float) -> void:
	var target: Vector3 = global_position
	if controller != null and controller.has_method("kaho_trail_point"):
		target = controller.kaho_trail_point(current_slot_distance())
	var to := Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
	var dist := to.length()
	var desired := Vector3.ZERO
	if dist > 0.05:
		var want := clampf(dist * follow_gain, 0.6, follow_speed)
		desired = to / dist * want
		# Do not drive into the robot ahead of us (never overlap each other).
		if controller != null:
			for other in get_tree().get_nodes_in_group("kaho_robot"):
				if other == self:
					continue
				var other3d: Node3D = other as Node3D
				if other3d == null or not bool(other.get("alive")):
					continue
				if int(other.get("slot")) >= slot:
					continue
				var off: Vector3 = other3d.global_position - global_position
				off.y = 0.0
				if off.length() < min_separation and off.length() > 0.001:
					desired = Vector3.ZERO
					break
	_velocity = _velocity.move_toward(desired, 26.0 * delta)
	global_position += _velocity * delta
	global_position.y = target.y

	# face the direction of travel (the robot glb faces +Z, unlike the
	# character Visual nodes whose forward is -Z)
	var spd := _velocity.length()
	if spd > 0.4:
		var ty: float = atan2(_velocity.x, _velocity.z)
		_yaw = lerp_angle(_yaw, ty, 1.0 - exp(-12.0 * delta))

	var moving := spd > 0.6
	if _model != null:
		_model.rotation.y = _yaw
		if moving:
			_hop_clock += delta * TAU * hop_rate
			_model.position.y = absf(sin(_hop_clock)) * hop_height
		else:
			_model.position.y = lerpf(_model.position.y, 0.0, clampf(10.0 * delta, 0.0, 1.0))


func _physics_dash(delta: float) -> void:
	_dash_left -= delta
	var step: float = dash_speed * delta
	global_position += _dash_dir * step
	_dash_travel += step
	if _model != null:
		_model.rotation.y = atan2(_dash_dir.x, _dash_dir.z)
		_hop_clock += delta * TAU * hop_rate * 1.5
		_model.position.y = absf(sin(_hop_clock)) * hop_height
	# The dash is movement only: it deals NO damage to players, world objects or
	# the ball. All of the robot's damage comes from the explosion in _explode().
	if _dash_left <= 0.0 or _dash_travel >= dash_range:
		_explode()


func _explode() -> void:
	if not alive:
		return
	alive = false
	dashing = false
	_clear_area_indicator()
	var center: Vector3 = global_position + Vector3(0.0, 0.4, 0.0)
	if controller != null and controller.has_method("_damage_and_kick"):
		controller._damage_and_kick(center, explode_radius, explode_damage, _dash_dir)
	else:
		WorldDamage.hit(self, center, explode_radius, explode_damage)
	# Explosion: a one-point sweep (sphere) with its own action id.
	_boom_action_id = _next_action_id()
	_sweep(center, center, explode_radius, explode_damage, "kaho_robot_boom", _boom_action_id)
	_sweep_end(_boom_action_id)
	if controller != null and controller.has_method("kaho_boom"):
		controller.kaho_boom(center, explode_radius)
		if controller.has_method("_net_fx"):
			controller.call("_net_fx", "boom", {"p": [center.x, center.y, center.z], "r": explode_radius})
	finished.emit(self)
	queue_free()


func _next_action_id() -> int:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("next_action_id"):
		return int(gm.call("next_action_id"))
	return 0


func _sweep(prev: Vector3, cur: Vector3, radius: float, dmg: float, weapon: String, action_id: int) -> void:
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm == null or not gm.has_method("local_sweep_hit"):
		return
	gm.call("local_sweep_hit", prev, cur, radius, dmg, weapon, action_id)


func _sweep_end(action_id: int) -> void:
	if action_id <= 0:
		return
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and gm.has_method("local_sweep_end"):
		gm.call("local_sweep_end", action_id)

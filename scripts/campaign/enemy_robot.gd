## Campaign hostile robot (wave enemy in stage 1-2 / harasser in 1-4).
## Reuses Kaho's spider-bot visual; chases the player, arms for a moment and
## explodes (hurts the player, the world and other enemies).
extends "res://scripts/campaign/enemy_base.gd"

const RobotScene := preload("res://assets/models/characters/Robot/spiderbot_clean.glb")
const MissileScript := preload("res://scripts/characters/dustin_missile.gd")
const WorldDamageScript := preload("res://scripts/world/world_damage.gd")
const RobotScale := 0.222

var speed: float = 4.2
var arm_time: float = 0.9
var arm_range: float = 1.9
var explode_radius: float = 2.6
var player_damage: float = 28.0
var world_damage: float = 120.0
var enemy_damage: float = 50.0
var _arm_left: float = -1.0
var _view: Node3D = null
var _pulse: float = 0.0
var _self_detonated: bool = false


func _ready() -> void:
	speed = float(cfg.get("speed", speed))
	arm_time = float(cfg.get("arm_time", arm_time))
	arm_range = float(cfg.get("arm_range", arm_range))
	explode_radius = float(cfg.get("explode_radius", explode_radius))
	player_damage = float(cfg.get("player_damage", player_damage))
	world_damage = float(cfg.get("world_damage", world_damage))
	enemy_damage = float(cfg.get("enemy_damage", enemy_damage))
	_view = RobotScene.instantiate() as Node3D
	if _view != null:
		_view.scale = Vector3.ONE * RobotScale
		add_child(_view)


func _tick(delta: float) -> void:
	var pp := _player_pos()
	_face(pp)
	var flat := Vector3(pp.x - global_position.x, 0.0, pp.z - global_position.z)
	var dist := flat.length()
	if _arm_left >= 0.0:
		# Armed: stop and tick down, pulse the model so the player can read it.
		_arm_left -= delta
		_pulse += delta
		if _view != null:
			var s := RobotScale * (1.0 + 0.10 * absf(sin(_pulse * 18.0)))
			_view.scale = Vector3.ONE * s
		if _arm_left <= 0.0:
			_self_detonated = true
			die()
		return
	if dist <= arm_range:
		_arm_left = arm_time
		return
	if dist > 0.001:
		_move_world(flat / dist * speed * delta)


func _on_death() -> void:
	var c := global_position + Vector3(0.0, 0.6, 0.0)
	MissileScript.spawn_explosion(self, global_position, explode_radius)
	if runner != null and is_instance_valid(runner):
		if _self_detonated:
			runner.call("hit_player_at", player_damage, global_position, explode_radius)
		runner.call("shake", 0.22, 0.35)
		WorldDamageScript.hit(self, c, explode_radius, world_damage, "")
		runner.call("hit_enemies", c, explode_radius, enemy_damage, "campaign_robot", false)

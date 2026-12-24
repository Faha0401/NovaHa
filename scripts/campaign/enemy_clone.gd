## Campaign hostile Justsome clone (harasser in stage 1-4).
## Reuses the remote-player clone visual (no tint); chases the player and
## attacks at close range for a small hit. No explosion on death.
extends "res://scripts/campaign/enemy_base.gd"

const RemotePlayerScript := preload("res://scripts/characters/remote_player.gd")

var speed: float = 5.0
var attack_damage: float = 3.0
var attack_cd: float = 0.8
var attack_range: float = 1.8
var _atk_left: float = 0.0
var _view: Node3D = null
var _walking: bool = false


func _ready() -> void:
	speed = float(cfg.get("speed", speed))
	attack_damage = float(cfg.get("attack_damage", attack_damage))
	attack_cd = float(cfg.get("attack_cd", attack_cd))
	attack_range = float(cfg.get("attack_range", attack_range))
	_view = RemotePlayerScript.new()
	_view.name = "CloneVisual"
	_view.call("setup", 0, "paksum", "")
	add_child(_view)
	_view.call("set_clone", true, {"hp": max_hp})


func _tick(delta: float) -> void:
	if _atk_left > 0.0:
		_atk_left -= delta
	var pp := _player_pos()
	_face(pp)
	var flat := Vector3(pp.x - global_position.x, 0.0, pp.z - global_position.z)
	var dist := flat.length()
	var same_level := absf(pp.y - global_position.y) <= 1.2
	if dist > attack_range or not same_level:
		if dist > 0.001:
			_move_world(flat / dist * speed * delta)
			_set_walk(true)
		else:
			_set_walk(false)
		return
	_set_walk(false)
	if _atk_left <= 0.0:
		_atk_left = attack_cd
		if _view != null:
			_view.call("play_action", {"n": "paksum_attack"})
		if runner != null and is_instance_valid(runner):
			runner.call("hit_player_at", attack_damage, global_position, attack_range + 0.6, same_level)


func _set_walk(walking: bool) -> void:
	if walking == _walking:
		return
	_walking = walking
	if _view != null:
		_view.set("_speed", 5.0 if walking else 0.0)

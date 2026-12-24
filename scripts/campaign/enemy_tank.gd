## Campaign hostile tank (boss of stage 1-3).
## Reuses Dustin's split Tank.glb visual (body + turret). Keeps 8-14 m from
## the player, drives slowly, aims its turret and fires a shell every 2.4 s.
extends "res://scripts/campaign/enemy_base.gd"

const TankScript := preload("res://scripts/characters/dustin_tank.gd")
const ShellScript := preload("res://scripts/campaign/campaign_shell.gd")
const MissileScript := preload("res://scripts/characters/dustin_missile.gd")
const WorldDamageScript := preload("res://scripts/world/world_damage.gd")
const TankScale := 2.8

var speed: float = 1.8
var keep_min: float = 8.0
var keep_max: float = 14.0
var shell_cd: float = 2.4
var shell_speed: float = 14.0
var shell_radius: float = 2.6
var shell_player_damage: float = 30.0
var shell_world_damage: float = 120.0
var crush_radius: float = 1.2
var crush_damage: float = 60.0
var death_radius: float = 5.0
var death_world_damage: float = 150.0
var _tank: Node3D = null
var _body_yaw: float = 0.0
var _shell_left: float = 0.0
var _crush_left: float = 0.0
var _moving: bool = false


func _ready() -> void:
	speed = float(cfg.get("speed", speed))
	keep_min = float(cfg.get("keep_min", keep_min))
	keep_max = float(cfg.get("keep_max", keep_max))
	shell_cd = float(cfg.get("shell_cd", shell_cd))
	shell_speed = float(cfg.get("shell_speed", shell_speed))
	shell_radius = float(cfg.get("shell_radius", shell_radius))
	shell_player_damage = float(cfg.get("shell_player_damage", shell_player_damage))
	shell_world_damage = float(cfg.get("shell_world_damage", shell_world_damage))
	crush_radius = float(cfg.get("crush_radius", crush_radius))
	crush_damage = float(cfg.get("crush_damage", crush_damage))
	death_radius = float(cfg.get("death_radius", death_radius))
	_tank = TankScript.new()
	add_child(_tank)
	_tank.call("build", TankScale)
	_shell_left = 1.0


func _tick(delta: float) -> void:
	if _tank == null or not is_instance_valid(_tank):
		return
	var pp := _player_pos()
	var flat := Vector3(pp.x - global_position.x, 0.0, pp.z - global_position.z)
	var dist := flat.length()
	var dir := flat.normalized() if dist > 0.001 else Vector3.FORWARD
	# Body faces the player.
	_body_yaw = TankScript.yaw_for_dir(dir)
	_tank.call("set_body_yaw", _body_yaw)
	# Turret leads at the player (aims slightly ahead of the player's motion).
	var aim := pp + Vector3(0.0, 0.0, 0.0)
	var aim_dir := Vector3(aim.x - global_position.x, 0.0, aim.z - global_position.z)
	if aim_dir.length() > 0.05:
		aim_dir = aim_dir.normalized()
	else:
		aim_dir = dir
	_tank.call("set_turret_yaw", wrapf(TankScript.yaw_for_dir(aim_dir) - _body_yaw, -PI, PI))
	# Keep distance: drive closer when far, back off when too close.
	_moving = false
	var move_dir := Vector3.ZERO
	if dist > keep_max:
		move_dir = dir
	elif dist < keep_min:
		move_dir = -dir
	if move_dir.length_squared() > 0.5:
		_move_world(move_dir * speed * delta)
		_moving = true
	# Crush props the hull drives into.
	if _crush_left > 0.0:
		_crush_left -= delta
	if _moving and _crush_left <= 0.0:
		_crush_left = 0.1
		WorldDamageScript.hit(self, global_position + Vector3(0.0, 0.6, 0.0), crush_radius, crush_damage, "")
	# Shell fire.
	if _shell_left > 0.0:
		_shell_left -= delta
	if _shell_left <= 0.0:
		_shell_left = shell_cd
		_fire_shell(dir)


func _fire_shell(dir: Vector3) -> void:
	var pp := _player_pos()
	if _tank != null and is_instance_valid(_tank):
		_tank.call("recoil", 1.0)
	var muzzle := global_position + Vector3(0.0, 1.0, 0.0) + dir * 1.6
	Sfx.play_at("sfx_dustin_tank_shot", muzzle, 4.0, 1.0, 12.0, 60.0)
	var shell: Node3D = ShellScript.new()
	add_child(shell)
	shell.global_position = muzzle
	shell.call("launch", runner, global_position, pp, shell_speed, shell_radius, shell_player_damage, shell_world_damage, self)
	if runner != null and is_instance_valid(runner):
		runner.call("shake", 0.12, 0.25)


func _on_death() -> void:
	var c := global_position + Vector3(0.0, 0.8, 0.0)
	MissileScript.spawn_explosion(self, global_position, death_radius)
	Sfx.play_at("sfx_kaho_boom", c, 3.0, 1.0, 12.0, 50.0)
	WorldDamageScript.hit(self, c, death_radius, death_world_damage, "")
	if runner != null and is_instance_valid(runner):
		runner.call("shake", 0.45, 0.7)

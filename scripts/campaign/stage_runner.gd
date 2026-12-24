## Stage runner for the v2.0 solo campaign (chapter 1 "Corner Block").
## Added to the level (scenes/main.tscn as node "CampaignRunner"). Only acts
## while `Campaign.active_stage != ""` (Campaign.is_active()): a normal solo /
## training / PvP load just disables it. It places the chosen hero, hides the
## 1-9 character picker, drives the stage objective (demolish / waves / boss),
## spawns and ticks the enemies' death bookkeeping, owns the CampaignHud and
## ends the stage (stars + coins via Campaign.finish_stage).
extends Node3D

const CampaignScript := preload("res://autoload/campaign.gd")
const EnemyRobotScript := preload("res://scripts/campaign/enemy_robot.gd")
const EnemyCloneScript := preload("res://scripts/campaign/enemy_clone.gd")
const EnemyTankScript := preload("res://scripts/campaign/enemy_tank.gd")
const SoloAbilitiesScript := preload("res://scripts/campaign/solo_abilities.gd")
const CampaignHudScript := preload("res://scripts/ui/campaign_hud.gd")
const LoadingScreenScript := preload("res://scripts/ui/loading_screen.gd")
const GameCursorScript := preload("res://scripts/ui/game_cursor.gd")

## World damage from a player weapon is scaled to enemy damage (campaign
## enemies have their own HP scale; bombs / robot blasts pass explicit numbers).
const ENEMY_HIT_SCALE := 0.5
## Weapons whose enemy damage is applied explicitly by the ability itself.
const SKIP_ENEMY_WEAPONS := [
	"campaign_bomb", "campaign_bomblet", "campaign_robot", "campaign_robot_boom",
	"campaign_shell", "campaign_tank_shell", "campaign_tank_death", "campaign_tank",
	"campaign_shield_bash",
]
const SPAWN_RING_MIN := 14.0
const SPAWN_RING_MAX := 18.0

var _campaign: Node = null
var _player: Node3D = null
var _stage: Dictionary = {}
var _stage_id: String = ""
var _objective: Dictionary = {}
var _otype: String = ""
var _active: bool = false
var _ended: bool = false
var _time_limit: float = 60.0
var _time_left: float = 60.0
var _hp: float = 100.0
var _max_hp: float = 100.0
var _invuln_left: float = 0.0
var _solo: Node3D = null
var _hud: CanvasLayer = null
var _poll_left: float = 0.0
var _standing: Array = []
var _destroyed: int = 0
var _need_destroy: int = 2
var _waves: Array = []
var _wave_index: int = -1
var _wave_delay: float = 0.5
var _boss_max_hp: float = 350.0
var _harass: Array = []
var _robot_timer: float = 1000.0
var _robot_every: float = 15.0
var _robot_max: int = 4
var _result: Dictionary = {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_campaign = get_node_or_null("/root/Campaign")
	if _campaign == null or not bool(_campaign.call("is_active")):
		set_physics_process(false)
		set_process(false)
		return
	_rng.randomize()
	add_to_group("campaign_runner")
	_start_stage()


# --- setup ---------------------------------------------------------------------

func _start_stage() -> void:
	_stage_id = String(_campaign.get("active_stage"))
	_stage = Dictionary(_campaign.call("stage", _stage_id))
	_objective = Dictionary(_stage.get("objective", {}))
	_otype = String(_objective.get("type", ""))
	if _stage.is_empty():
		set_physics_process(false)
		return
	_time_limit = float(_objective.get("time", 60.0))
	_time_left = _time_limit
	_active = true
	_ended = false
	_player = get_tree().get_first_node_in_group("playable") as Node3D
	_max_hp = float(_campaign.call("player_hp"))
	_hp = _max_hp
	_invuln_left = 0.0
	if _player != null:
		_player.set("_ui_blocked", false)
		_player.call("select_character", String(_campaign.call("hero")))
		if _player.has_method("_refresh_character_select"):
			_player.call("_refresh_character_select")
	# Solo ability owner (F bomb / G shield), reads the tree from Campaign.
	_solo = SoloAbilitiesScript.new()
	_solo.name = "SoloAbilities"
	add_child(_solo)
	_solo.call("setup", _player, self, _campaign)
	# HUD.
	_hud = CampaignHudScript.new()
	_hud.name = "CampaignHud"
	add_child(_hud)
	_hud.call("setup", _stage, _stage_id)
	_hud.connect("retry_pressed", Callable(self, "_on_retry_pressed"))
	_hud.connect("map_pressed", Callable(self, "_on_map_pressed"))
	_hud.connect("tree_pressed", Callable(self, "_on_tree_pressed"))
	# Objective-specific state.
	if _otype == "demolish":
		_need_destroy = int(_objective.get("count", 2))
		_standing.clear()
		for n in get_tree().get_nodes_in_group("destructible"):
			if n != null and n.has_method("shards_standing") and int(n.call("shards_standing")) > 0:
				_standing.append(n)
	elif _otype == "waves":
		_waves = _objective.get("waves", [])
		_wave_index = -1
		_wave_delay = 0.5
	elif _otype == "boss":
		var boss: Dictionary = _objective.get("boss", {})
		_boss_max_hp = float(boss.get("hp", 350.0))
		_spawn_enemy("tank", _spawn_pos_ring(9.0, 11.0), {"hp": _boss_max_hp})
	for h in _stage.get("harass", []):
		var hd: Dictionary = h
		_harass.append(hd)
		var hkind := String(hd.get("kind", ""))
		if hkind == "clone":
			for i in range(int(hd.get("count", 1))):
				_spawn_enemy("clone", _spawn_pos_ring(8.0, 12.0))
		elif hkind == "robot":
			_robot_every = float(hd.get("every", 15.0))
			_robot_max = int(hd.get("max", 4))
			_robot_timer = _robot_every * 0.5
	_refresh_hud()


# --- frame loop ------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not _active or _ended:
		return
	_time_left = maxf(0.0, _time_left - delta)
	if _invuln_left > 0.0:
		_invuln_left = maxf(0.0, _invuln_left - delta)
	if _solo != null and bool(_campaign.call("consume_second_wind_flag", _stage_id)):
		if _hud != null and _hud.has_method("flash_second_wind"):
			_hud.call("flash_second_wind")
	# Harass robots: 1 every `every` s, keeping at most `max` alive.
	if not _harass.is_empty() and _has_robot_harass():
		_robot_timer -= delta
		if _robot_timer <= 0.0:
			_robot_timer = _robot_every
			if _count_enemies("robot") < _robot_max:
				_spawn_enemy("robot", _spawn_pos_ring(SPAWN_RING_MIN, SPAWN_RING_MAX))
	# Objective checks.
	if _otype == "demolish":
		_poll_left -= delta
		if _poll_left <= 0.0:
			_poll_left = 0.2
			_poll_demolish()
		if _destroyed >= _need_destroy and not _ended:
			_finish(true, "")
			return
	elif _otype == "waves":
		_tick_waves(delta)
		if _ended:
			return
	elif _otype == "boss":
		if _count_enemies("tank") == 0 and _ended == false and _time_left < _time_limit - 0.2:
			_finish(true, "")
			return
	_refresh_hud()
	if not _ended and _time_left <= 0.0:
		_finish(false, "time")


func _has_robot_harass() -> bool:
	for h in _harass:
		if String((h as Dictionary).get("kind", "")) == "robot":
			return true
	return false


func _poll_demolish() -> void:
	var destroyed := 0
	for n in _standing:
		if n == null or not is_instance_valid(n):
			destroyed += 1
		elif n.has_method("shards_standing") and int(n.call("shards_standing")) == 0:
			destroyed += 1
	_destroyed = mini(destroyed, _need_destroy)


func _tick_waves(delta: float) -> void:
	if _ended:
		return
	var alive := _count_enemies("")
	if _wave_index >= _waves.size() - 1 and _wave_index >= 0 and alive == 0:
		_finish(true, "")
		return
	if alive == 0:
		_wave_delay -= delta
		if _wave_delay <= 0.0:
			_wave_index += 1
			if _wave_index < _waves.size():
				_wave_delay = 1.5
				var wave: Array = _waves[_wave_index]
				for k in wave:
					_spawn_enemy(String(k), _spawn_pos_ring(SPAWN_RING_MIN, SPAWN_RING_MAX))


func _refresh_hud() -> void:
	if _hud == null or _player == null:
		return
	var text := _objective_text()
	var f_owned: bool = _solo != null and bool(_solo.call("has_bomb"))
	var g_owned: bool = _solo != null and bool(_solo.call("has_shield"))
	var f_cd: float = float(_solo.call("f_cd_left")) if f_owned else 0.0
	var g_cd: float = float(_solo.call("g_cd_left")) if g_owned else 0.0
	_hud.call("update_state", _time_left, _time_limit, text, _hp, _max_hp, f_owned, f_cd, g_owned, g_cd)


func _objective_text() -> String:
	match _otype:
		"demolish":
			return "DESTROY BUILDINGS  %d / %d" % [_destroyed, _need_destroy]
		"waves":
			var w := maxi(1, _wave_index + 1)
			var alive := _count_enemies("")
			return "WAVE %d / %d  -  ROBOTS LEFT %d" % [w, maxi(1, _waves.size()), alive]
		"boss":
			var tank := _first_enemy("tank")
			var hp := float(tank.get("hp")) if tank != null else 0.0
			return "DESTROY THE TANK  %d / %d" % [int(ceil(hp)), int(_boss_max_hp)]
	return ""


# --- player / enemy damage hooks --------------------------------------------------

func player_node() -> Node3D:
	return _player


func shake(strength: float, duration: float) -> void:
	if not is_inside_tree():
		return
	get_tree().call_group("playable", "add_camera_shake", strength, duration)


func on_player_world_hit(source: Variant, center: Vector3, radius: float, damage: float, weapon: String) -> void:
	# Called from scripts/world/world_damage.gd for every WorldDamage.hit().
	if not _active or _ended:
		return
	if source == null or source != _player:
		return
	if SKIP_ENEMY_WEAPONS.has(weapon):
		return
	hit_enemies(center, radius, damage * ENEMY_HIT_SCALE, weapon, true)


## Player damage to enemies (bomb, abilities, shield bash, WorldDamage hits).
## Applies Executioner (+30% below 30% HP) when owned and by_player is true.
func hit_enemies(center: Vector3, radius: float, amount: float, source_weapon: String = "", by_player: bool = true) -> int:
	if not _active or _ended:
		return 0
	var hit := 0
	var ex_th := float(_campaign.call("executioner_threshold"))
	var ex_bonus := float(_campaign.call("executioner_bonus"))
	for e in get_tree().get_nodes_in_group("campaign_enemy"):
		if e == null or not is_instance_valid(e):
			continue
		if not bool(e.get("alive")):
			continue
		var ep: Vector3 = (e as Node3D).global_position
		var d: float = Vector3(ep.x - center.x, ep.y + 0.6 - center.y, ep.z - center.z).length()
		if d > radius + float(e.get("radius")):
			continue
		var dmg := amount
		if by_player and ex_th > 0.0:
			var frac: float = float(e.get("hp")) / maxf(1.0, float(e.get("max_hp")))
			if frac < ex_th:
				dmg *= 1.0 + ex_bonus
		e.call("apply_damage", dmg)
		hit += 1
	return hit


func shield_bash(center: Vector3, bash_radius: float, knockback: float, stun: float, damage: float) -> void:
	for e in get_tree().get_nodes_in_group("campaign_enemy"):
		if e == null or not is_instance_valid(e) or not bool(e.get("alive")):
			continue
		var ep: Vector3 = (e as Node3D).global_position
		var d: float = Vector2(ep.x - center.x, ep.z - center.z).length()
		if d > bash_radius + float(e.get("radius")):
			continue
		e.call("take_bash", center, bash_radius, knockback, stun, damage)


## Enemy damage to the player from a position/radius (shell blast, robot
## explosion, clone melee).
func hit_player_at(amount: float, source_pos: Vector3, radius: float, vertical: float = 2.5) -> void:
	if not _active or _ended or amount <= 0.0:
		return
	if _solo != null and bool(_solo.call("is_shielded")):
		return
	if _invuln_left > 0.0:
		return
	if _player == null or not is_instance_valid(_player):
		return
	var pp: Vector3 = _player.global_position
	var d: float = Vector2(pp.x - source_pos.x, pp.z - source_pos.z).length()
	if d > radius + 0.45:
		return
	if absf(pp.y - source_pos.y) > vertical:
		return
	hit_player(amount)


func hit_player(amount: float, _source_pos: Vector3 = Vector3.ZERO, _radius: float = 0.0) -> void:
	if not _active or _ended or amount <= 0.0:
		return
	if _solo != null and bool(_solo.call("is_shielded")):
		return
	if _invuln_left > 0.0:
		return
	if _hp - amount <= 0.0:
		if bool(_campaign.call("on_lethal")):
			var sw: Dictionary = _campaign.call("solo_config").get("second_wind", {})
			_hp = _max_hp * float(sw.get("hp_frac", 0.5))
			_invuln_left = float(sw.get("invuln", 2.0))
			if _hud != null and _hud.has_method("flash_second_wind"):
				_hud.call("flash_second_wind")
			return
		_hp = 0.0
		_finish(false, "defeated")
		return
	_hp -= amount


func on_enemy_died(e: Node) -> void:
	if e == null or not _active:
		return
	# Boss death is detected in _physics_process (tank count == 0).


# --- enemies -----------------------------------------------------------------------

func _spawn_enemy(kind: String, pos: Vector3, extra_cfg: Dictionary = {}) -> Node3D:
	var cfg: Dictionary = Dictionary(_campaign.call("enemy_config", kind)).duplicate(true)
	cfg["kind"] = kind
	for k in extra_cfg.keys():
		cfg[k] = extra_cfg[k]
	var e: Node3D = null
	match kind:
		"robot":
			e = EnemyRobotScript.new()
		"clone":
			e = EnemyCloneScript.new()
		"tank":
			e = EnemyTankScript.new()
		_:
			return null
	e.name = "Enemy_%s_%d" % [kind, get_child_count()]
	add_child(e)
	e.global_position = pos
	e.call("setup", self, cfg)
	return e


func _count_enemies(kind: String = "") -> int:
	var n := 0
	for e in get_tree().get_nodes_in_group("campaign_enemy"):
		if e == null or not is_instance_valid(e):
			continue
		if not bool(e.get("alive")):
			continue
		if kind == "" or String(e.get("kind")) == kind:
			n += 1
	return n


func _first_enemy(kind: String) -> Node:
	for e in get_tree().get_nodes_in_group("campaign_enemy"):
		if e != null and is_instance_valid(e) and bool(e.get("alive")) and String(e.get("kind")) == kind:
			return e
	return null


func _spawn_pos_ring(min_r: float = SPAWN_RING_MIN, max_r: float = SPAWN_RING_MAX) -> Vector3:
	var c: Vector3 = _player.global_position if _player != null and is_instance_valid(_player) else Vector3(0.0, 0.3, 26.0)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	for attempt in range(28):
		var ang := _rng.randf() * TAU
		var r := _rng.randf_range(min_r, max_r)
		var x := c.x + sin(ang) * r
		var z := c.z + cos(ang) * r
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, c.y + 6.0, z), Vector3(x, c.y - 4.0, z), 1)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var gp: Vector3 = hit["position"]
		if absf(gp.y - c.y) > 1.5:
			continue
		# Free space check: a 1.1 m clearance at chest height in 4 directions.
		var blocked := false
		var base := gp + Vector3(0.0, 0.9, 0.0)
		for dir in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
			var qq := PhysicsRayQueryParameters3D.create(base, base + dir * 1.1, 1)
			if not space.intersect_ray(qq).is_empty():
				blocked = true
				break
		if blocked:
			continue
		return gp
	return Vector3(c.x + sin(0.7) * min_r, c.y, c.z + cos(0.7) * min_r)


# --- ending ------------------------------------------------------------------------

func _finish(cleared: bool, reason: String) -> void:
	if _ended:
		return
	_ended = true
	for e in get_tree().get_nodes_in_group("campaign_enemy"):
		if e != null and is_instance_valid(e):
			e.set_physics_process(false)
			e.set_process(false)
	if _player != null and is_instance_valid(_player):
		_player.set("_ui_blocked", true)
	GameCursorScript.release()
	if cleared:
		var used: float = _time_limit - _time_left
		var stars: int = int(_campaign.call("stars_for_time", _stage_id, used))
		_result = Dictionary(_campaign.call("finish_stage", stars, used))
		_result["time"] = used
		if _hud != null:
			_hud.call("show_result", true, stars, _result, "")
	else:
		_result = {"ok": false, "reason": reason}
		if _hud != null:
			_hud.call("show_result", false, 0, _result, reason)


func _on_retry_pressed() -> void:
	if _campaign != null:
		_campaign.call("begin_stage", _stage_id)
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/main.tscn")


func _on_map_pressed() -> void:
	if _campaign != null:
		_campaign.call("end_stage")
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/campaign_map.tscn")


func _on_tree_pressed() -> void:
	if _campaign != null:
		_campaign.call("end_stage")
	LoadingScreenScript.load_scene(get_tree(), "res://scenes/ui/upgrade_tree.tscn")

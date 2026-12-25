## Player-owned solo campaign abilities (v2.0 upgrade tree):
##   F = Demolition Charge (bomb thrown to the cursor)
##   G = Aegis Shield (translucent damage-immune bubble + optional Shield Bash)
## Created by the StageRunner while a stage is active and only used then.
extends Node3D

const BombScript := preload("res://scripts/campaign/campaign_bomb.gd")

var _player: Node3D = null
var _runner: Node = null
var _campaign: Node = null
var _f_cd: float = 0.0
var _g_cd: float = 0.0
var _f_total: float = 1.0
var _g_total: float = 1.0
var _shield_left: float = 0.0
var _shield_total: float = 1.0
var _bubble: MeshInstance3D = null
var _bubble_mat: StandardMaterial3D = null


func setup(player: Node3D, runner: Node, campaign: Node) -> void:
	_player = player
	_runner = runner
	_campaign = campaign
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	_bubble_mat = StandardMaterial3D.new()
	_bubble_mat.albedo_color = Color(0.35, 0.85, 1.0, 0.25)
	_bubble_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_bubble_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_bubble_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = _bubble_mat
	_bubble = MeshInstance3D.new()
	_bubble.mesh = mesh
	_bubble.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bubble.visible = false
	add_child(_bubble)


func _physics_process(delta: float) -> void:
	if _f_cd > 0.0:
		_f_cd = maxf(0.0, _f_cd - delta)
	if _g_cd > 0.0:
		_g_cd = maxf(0.0, _g_cd - delta)
	if _shield_left > 0.0:
		_shield_left = maxf(0.0, _shield_left - delta)
		if _shield_left <= 0.0:
			_set_bubble(false)
			return
	_update_bubble()


func _bomb_cfg() -> Dictionary:
	if _campaign == null:
		return {}
	return Dictionary(_campaign.call("solo_config").get("bomb", {}))


func _shield_cfg() -> Dictionary:
	if _campaign == null:
		return {}
	return Dictionary(_campaign.call("solo_config").get("shield", {}))


func _owns(node_id: String) -> bool:
	return _campaign != null and bool(_campaign.call("owned", node_id))


func _node_value(node_id: String, key: String, default: Variant) -> Variant:
	if _campaign == null:
		return default
	return _campaign.call("node_value", node_id, key, default)


func has_bomb() -> bool:
	return _owns("demolition_charge")


func has_shield() -> bool:
	return _owns("aegis_shield")


func f_cd_left() -> float:
	return _f_cd


func g_cd_left() -> float:
	return _g_cd


func f_total() -> float:
	return _f_total


func g_total() -> float:
	return _g_total


func is_shielded() -> bool:
	return _shield_left > 0.0


func _cd_mult() -> float:
	return float(_campaign.call("cooldown_mult")) if _campaign != null else 1.0


## F: throw the Demolition Charge at the cursor (aim_point, clamped to range).
func try_bomb() -> bool:
	if _player == null or _runner == null or not has_bomb() or _f_cd > 0.0:
		return false
	if not is_instance_valid(_player):
		return false
	var cfg := _bomb_cfg()
	var bigger := _owns("bigger_blast")
	var src := "bigger_blast" if bigger else "demolition_charge"
	var radius := float(_node_value(src, "radius", 5.0))
	var world_dmg := float(_node_value(src, "world_damage", 240.0))
	var enemy_dmg := float(_node_value(src, "enemy_damage", 80.0))
	var cd := float(_node_value(src, "cooldown", 14.0)) * _cd_mult()
	_f_cd = cd
	_f_total = cd
	var from: Vector3 = _player.global_position
	var target: Vector3 = _player.call("aim_point")
	var flat := Vector3(target.x - from.x, 0.0, target.z - from.z)
	var max_range := float(cfg.get("range", 14.0))
	if flat.length() > max_range:
		target = from + flat.normalized() * max_range
		target.y = from.y
	var shoulder := from + Vector3(0.0, 1.3, 0.0)
	var has_cluster := _owns("cluster_bombs")
	var launch_cfg: Dictionary = cfg.duplicate(true)
	if has_cluster:
		launch_cfg["cluster_count"] = int(_node_value("cluster_bombs", "count", 2))
		launch_cfg["cluster_radius"] = float(_node_value("cluster_bombs", "radius", 2.5))
		launch_cfg["cluster_world_damage"] = float(_node_value("cluster_bombs", "world_damage", 120.0))
		launch_cfg["cluster_enemy_damage"] = float(_node_value("cluster_bombs", "enemy_damage", 40.0))
	var b: Node3D = BombScript.new()
	_runner.add_child(b)
	b.call("launch", _runner, _player, shoulder, target, float(cfg.get("arc_time", 0.55)),
		float(cfg.get("fuse", 0.9)), radius, world_dmg, enemy_dmg, has_cluster, launch_cfg)
	Sfx.play_at("sfx_ui_click", shoulder, 1.0, 1.0, 8.0, 25.0)
	return true


## G: Aegis Shield bubble (+ Shield Bash on activation when owned).
func try_shield() -> bool:
	if _player == null or _runner == null or not has_shield() or _g_cd > 0.0:
		return false
	var sc := _shield_cfg()
	var cd := float(_node_value("aegis_shield", "cooldown", 20.0)) * _cd_mult()
	_g_cd = cd
	_g_total = cd
	_shield_left = float(_node_value("aegis_shield", "duration", 3.0))
	_shield_total = maxf(0.1, _shield_left)
	_set_bubble(true)
	_update_bubble()
	Sfx.play_at("sfx_ui_click", _player.global_position, 1.0, 1.0, 8.0, 25.0)
	if _owns("shield_bash"):
		_runner.call("shield_bash", _player.global_position,
			float(_node_value("shield_bash", "radius", 2.5)),
			float(_node_value("shield_bash", "knockback", 4.0)),
			float(_node_value("shield_bash", "stun", 1.5)),
			float(_node_value("shield_bash", "damage", 50.0)))
	return true


func _set_bubble(on: bool) -> void:
	if _bubble == null:
		return
	_bubble.visible = on
	if on and _bubble_mat != null:
		_bubble_mat.albedo_color = Color(0.35, 0.85, 1.0, 0.25)


func _update_bubble() -> void:
	if _bubble == null or not _bubble.visible or _player == null or not is_instance_valid(_player):
		return
	var sc := _shield_cfg()
	var r := float(sc.get("radius", 1.35))
	_bubble.global_position = _player.global_position + Vector3(0.0, 0.95, 0.0)
	_bubble.scale = Vector3.ONE * r
	if _bubble_mat != null:
		var frac := _shield_left / maxf(0.1, _shield_total)
		_bubble_mat.albedo_color = Color(0.35, 0.85, 1.0, lerpf(0.08, 0.28, clampf(frac, 0.0, 1.0)))

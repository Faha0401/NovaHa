class_name WorldDamage
extends RefCounted
##
## Single entry point for area damage against the "destructible" group.
##
## In multiplayer a hit must travel through NetGame ONCE per logical hit: the
## host applies it and broadcasts one "dmg" event, a client only sends one
## "dreq" request. Calling `fractured_building.damage_at` per destructible
## (`call_group("destructible", ...)`) routed one hit once per destructible —
## hundreds of network messages per frame per projectile — which is what made
## spawning any projectile/effect tank the web build.
##

## Applies an area hit: routed through the host when a networked room is
## running, otherwise applied locally right away.
## `weapon` (optional) names the PvP attack; when a GameMode match is running
## the same call also submits the player-damage request (host validated).
static func hit(source: Node, center: Vector3, radius: float, damage: float, weapon: String = "") -> void:
	if source == null or not source.is_inside_tree():
		return
	var tree := source.get_tree()
	if tree == null:
		return
	# v2.0 solo campaign: the free root passive scales player world damage and
	# every player world hit also damages campaign enemies (see stage_runner).
	var runner := tree.get_first_node_in_group("campaign_runner")
	var campaign: Node = tree.root.get_node_or_null("Campaign") if tree.root != null else null
	var campaign_active: bool = campaign != null and runner != null \
		and campaign.has_method("is_active") and bool(campaign.call("is_active"))
	if campaign_active:
		damage *= float(campaign.call("world_mult"))
	var net_game := tree.get_first_node_in_group("net_game")
	if net_game == null or not bool(net_game.call("submit_world_damage", center, radius, damage)):
		apply(tree, center, radius, damage)
	if weapon != "":
		var game_mode := tree.get_first_node_in_group("game_mode")
		if game_mode != null and game_mode.has_method("local_attack_hit"):
			game_mode.call("local_attack_hit", center, radius, damage, weapon)
	if campaign_active and runner.has_method("on_player_world_hit"):
		runner.call("on_player_world_hit", source, center, radius, damage, weapon)


## Local-only apply (no network routing): used in single-player and by the
## host / by clients replaying the host's "dmg" broadcast.
static func apply(tree: SceneTree, center: Vector3, radius: float, damage: float) -> void:
	if tree == null:
		return
	for node in tree.get_nodes_in_group("destructible"):
		if node.has_method("apply_damage"):
			node.call("apply_damage", center, radius, damage)

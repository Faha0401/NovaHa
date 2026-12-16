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
static func hit(source: Node, center: Vector3, radius: float, damage: float) -> void:
	if source == null or not source.is_inside_tree():
		return
	var tree := source.get_tree()
	if tree == null:
		return
	var net_game := tree.get_first_node_in_group("net_game")
	if net_game != null and bool(net_game.call("submit_world_damage", center, radius, damage)):
		return
	apply(tree, center, radius, damage)


## Local-only apply (no network routing): used in single-player and by the
## host / by clients replaying the host's "dmg" broadcast.
static func apply(tree: SceneTree, center: Vector3, radius: float, damage: float) -> void:
	if tree == null:
		return
	for node in tree.get_nodes_in_group("destructible"):
		if node.has_method("apply_damage"):
			node.call("apply_damage", center, radius, damage)

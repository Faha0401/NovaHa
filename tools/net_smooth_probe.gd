extends SceneTree
##
## Plan A smoothness / network-traffic probe.
##
##   godot --headless --path . --script tools/_planA_probe.gd
##
## A) WorldDamage.hit must reach the network ONCE per hit, not once per
##    destructible, and must still apply locally in single-player.
## B) RemotePlayer must interpolate buffered 20 Hz snapshots into continuous
##    60 fps motion and snap on teleports.
##

const RemotePlayerScript := preload("res://scripts/characters/remote_player.gd")

var _fails := 0


class FakeDestructible extends Node3D:
	var hits: int = 0
	var broken: int = 0
	func _init() -> void:
		add_to_group("destructible")
	func apply_damage(_c: Vector3, _r: float, _d: float) -> int:
		hits += 1
		broken += 1
		return 1


class FakeNetGame extends Node:
	var submits: int = 0
	var applied: int = 0
	func _init() -> void:
		add_to_group("net_game")
	func submit_world_damage(_c: Vector3, _r: float, _d: float) -> bool:
		submits += 1
		return true


func _check(ok: bool, label: String) -> void:
	if ok:
		print("  ok   ", label)
	else:
		_fails += 1
		print("  FAIL ", label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("[planA] A. WorldDamage routing")
	var world := Node3D.new()
	root.add_child(world)
	var dests: Array = []
	for i in 8:
		var d := FakeDestructible.new()
		world.add_child(d)
		dests.append(d)

	# Single-player: one hit reaches every destructible once.
	WorldDamage.hit(dests[0], Vector3.ZERO, 3.0, 100.0)
	var sum := 0
	for d in dests:
		sum += d.hits
	_check(sum == 8, "single-player: apply_damage called on all 8 destructibles (got %d)" % sum)

	# Multiplayer: one hit reaches the network once, zero local applies.
	var fake_net := FakeNetGame.new()
	world.add_child(fake_net)
	for d in dests:
		d.hits = 0
	WorldDamage.hit(dests[0], Vector3.ZERO, 3.0, 100.0)
	var local_after := 0
	for d in dests:
		local_after += d.hits
	_check(fake_net.submits == 1, "network: submit_world_damage called once for 8 destructibles (got %d)" % fake_net.submits)
	_check(local_after == 0, "network: no local apply when network owns the hit (got %d)" % local_after)
	fake_net.queue_free()

	print("[planA] B. RemotePlayer interpolation")
	var rp: Node3D = RemotePlayerScript.new()
	root.add_child(rp)
	# Simulate 20 Hz snapshots (0.05 s apart) of a target moving 6 m/s along +X.
	for i in 10:
		rp.call("_push_snapshot", Vector3(i * 0.3, 0.0, 0.0), 0.0, 6.0)
		rp.set("_clock", (i + 1) * 0.05)
	# Snapshot i was pushed at t = i*0.05 s with x = i*0.3 m. Render time is now
	# 0.5 s; with INTERP_DELAY 0.10 the avatar renders at render_t = 0.4 s ->
	# snapshot 8 -> x = 2.4 m exactly.
	rp.call("_interpolate")
	var p: Vector3 = rp.global_position
	_check(absf(p.x - 2.4) < 0.02, "interpolated position at render_t 0.4 s = 2.4 m (got %.3f)" % p.x)
	# Move the clock another 0.025 s (half a snapshot interval): expect halfway.
	rp.set("_clock", 0.525)
	rp.call("_interpolate")
	p = rp.global_position
	_check(absf(p.x - 2.55) < 0.03, "half-interval interpolation = 2.55 m (got %.3f)" % p.x)
	# Teleport: a jump > SNAP_DISTANCE resets the buffer and snaps at once.
	rp.call("_push_snapshot", Vector3(100.0, 0.0, 0.0), 0.0, 0.0)
	_check(rp.global_position.distance_to(Vector3(100.0, 0.0, 0.0)) < 0.05, "teleport snap resets buffer (pos %.2f)" % rp.global_position.x)
	_check((rp.get("_snaps") as Array).size() == 1, "teleport cleared old snapshots (size %d)" % (rp.get("_snaps") as Array).size())
	rp.queue_free()

	print("[planA] %s" % ("ALL PASS" if _fails == 0 else ("FAILED (%d)" % _fails)))
	quit(0 if _fails == 0 else 1)

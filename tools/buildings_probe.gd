extends SceneTree

func _init() -> void:
	for n in ["A", "B", "C", "D", "E", "F", "G", "H"]:
		var ps: PackedScene = load("res://scenes/world/buildings/building_%s.tscn" % n)
		if ps == null:
			print("LOAD FAIL ", n)
			continue
		var b = ps.instantiate()
		root.add_child(b)
		await process_frame
		var total = b.call("shards_total") if b.has_method("shards_total") else -1
		print("BUILDING ", n, " shards=", total, " standing=", b.call("shards_standing") if b.has_method("shards_standing") else -1)
		var model = b.get_node_or_null("Model")
		if model != null:
			var lo := Vector3(1e9, 1e9, 1e9)
			var hi := Vector3(-1e9, -1e9, -1e9)
			for c in model.get_children():
				if c is MeshInstance3D and c.mesh != null:
					var aabb: AABB = c.mesh.get_aabb()
					var xf: Transform3D = c.global_transform
					for corner in 8:
						var p: Vector3 = xf * aabb.position + xf.basis * Vector3(
							(aabb.size.x if (corner & 1) != 0 else 0.0),
							(aabb.size.y if (corner & 2) != 0 else 0.0),
							(aabb.size.z if (corner & 4) != 0 else 0.0))
						lo = lo.min(p)
						hi = hi.max(p)
			print("  world_bounds=", (hi - lo), " model_children=", model.get_child_count())
		if b.has_method("damage_at"):
			b.call("damage_at", b.global_transform * Vector3(0, 0.8, 1.3), 1.0, 100.0)
		await create_timer(0.6).timeout
		print("  after_hit standing=", b.call("shards_standing") if b.has_method("shards_standing") else -1, " debris=", get_nodes_in_group("debris").size())
		await create_timer(4.2).timeout
		print("  after_4s8 debris=", get_nodes_in_group("debris").size())
		b.queue_free()
		await process_frame
	quit()
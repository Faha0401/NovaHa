extends SceneTree

func _initialize() -> void:
	var scr: Script = load("res://scripts/dev/balance_panel.gd")
	var p: Node = scr.new()
	root.add_child(p)
	await process_frame
	await process_frame
	for v in [2.5, 3.2, 0.0022, 60.0, 4, 0.16, 1.15, 0.0001]:
		print("[fmt] ", v, " -> [", p.call("_format_value", v), "]")
	p.call("_toggle")
	await process_frame
	print("[panel] visible=", p.get("_root").visible, " rows=", p.get("_rows").size())
	quit()

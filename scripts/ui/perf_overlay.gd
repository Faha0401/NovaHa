extends CanvasLayer
##
## Lightweight F3 performance overlay (per docs/web-optimization.md §0).
## Shows FPS, draw calls, primitives, video memory, active physics bodies, and
## current 3D render scale. Hidden by default; press F3 to toggle.
##

var _panel: PanelContainer
var _label: Label
var _accum: float = 0.0


func _ready() -> void:
	layer = 45
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.offset_left = 14.0
	_panel.offset_top = 14.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.11, 0.78)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.86, 0.96, 0.88))
	_panel.add_child(_label)
	_panel.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3:
		_panel.visible = not _panel.visible
		if _panel.visible:
			_refresh()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _panel.visible:
		return
	_accum += delta
	if _accum >= 0.25:
		_accum = 0.0
		_refresh()


func _refresh() -> void:
	var fps := Engine.get_frames_per_second()
	var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var tris := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var vram_mb := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / (1024.0 * 1024.0)
	var bodies := PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_ACTIVE_OBJECTS)
	var vp := get_viewport()
	var scale_3d := vp.scaling_3d_scale if vp != null else 1.0
	_label.text = "FPS: %d  |  Scale: %.2f\nDraws: %d  |  Tris: %d\nVRAM: %.1f MB  |  Active Bodies: %d" % [
		fps, scale_3d, draws, tris, vram_mb, bodies
	]

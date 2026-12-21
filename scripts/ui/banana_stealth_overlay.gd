extends CanvasLayer
##
## Banana Man's R ult: a light-blue filter over the whole screen while the ult
## is active. Plain ColorRect (no shader / no BackBufferCopy), so it is cheap
## on Web as well.
##

const FILTER_RGB := Color(0.45, 0.72, 1.0)
const MAX_ALPHA := 0.16

var _rect: ColorRect = null
var _intensity: float = 0.0
var _target: float = 0.0


func _ready() -> void:
	layer = 11
	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.color = Color(FILTER_RGB.r, FILTER_RGB.g, FILTER_RGB.b, 0.0)
	_rect.visible = false
	add_child(_rect)


func set_active(on: bool) -> void:
	_target = 1.0 if on else 0.0


func is_active() -> bool:
	return _target > 0.5


func _process(delta: float) -> void:
	if is_equal_approx(_intensity, _target):
		return
	_intensity = move_toward(_intensity, _target, 4.0 * delta)
	var on: bool = _intensity > 0.001
	_rect.visible = on
	if on:
		_rect.color = Color(FILTER_RGB.r, FILTER_RGB.g, FILTER_RGB.b, MAX_ALPHA * _intensity)

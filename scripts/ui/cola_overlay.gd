extends CanvasLayer
##
## Boatship's cola blindness: a strong brown filter over the whole screen when
## the local player steps into spilled cola. Shader-only (no BackBufferCopy),
## so it is cheap on Web as well.
##

const SHADER_CODE := """
shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 c = SCREEN_UV - vec2(0.5);
	float r = length(c * vec2(1.0, 0.82));
	float vig = smoothstep(0.22, 0.78, r);
	float slosh = 0.5 + 0.5 * sin(TIME * 1.7 + SCREEN_UV.y * 19.0
		+ sin(TIME * 0.9 + SCREEN_UV.x * 15.0) * 1.4);
	vec3 brown = mix(vec3(0.32, 0.18, 0.06), vec3(0.09, 0.045, 0.015), vig);
	float alpha = intensity * mix(0.78, 0.94, vig) * (0.92 + 0.08 * slosh);
	COLOR = vec4(brown, alpha);
}
"""

var _rect: ColorRect
var _mat: ShaderMaterial
var _intensity: float = 0.0
var _target: float = 0.0
var _fade_speed: float = 1.0


func _ready() -> void:
	layer = 11
	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER_CODE
	_mat.shader = sh
	_mat.set_shader_parameter("intensity", 0.0)
	_rect.material = _mat
	_rect.visible = false
	add_child(_rect)


func set_active(on: bool) -> void:
	_target = 1.0 if on else 0.0
	_fade_speed = 3.5 if on else 1.6


func set_intensity(v: float) -> void:
	_intensity = clampf(v, 0.0, 1.0)
	_target = _intensity


func is_active() -> bool:
	return _target > 0.5


func _process(delta: float) -> void:
	if is_equal_approx(_intensity, _target):
		return
	_intensity = move_toward(_intensity, _target, _fade_speed * delta)
	var on: bool = _intensity > 0.001
	_rect.visible = on
	if on:
		_mat.set_shader_parameter("intensity", _intensity)

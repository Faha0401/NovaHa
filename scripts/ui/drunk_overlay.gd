extends CanvasLayer
##
## "Muzzle" (drunk blur) screen effect shown while Yoga's special is active:
## a full-screen CanvasLayer ColorRect with a shader that samples the back
## buffer (BackBufferCopy) and applies a wobbling blur, double-vision ghosting,
## warm tint and vignette. Intensity fades in/out over a fraction of a second;
## when idle the layer is hidden so it costs nothing.
##

const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")

const SHADER_CODE := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - vec2(0.5);
	float r = length(c);
	float t = TIME;
	// whole-picture wobble (sea-sick sway)
	uv += vec2(sin(uv.y * 9.0 + t * 2.6), cos(uv.x * 7.0 + t * 2.1)) * (0.010 * intensity);
	// blur: 3x3 taps with a blur radius that grows with intensity
	vec3 col = vec3(0.0);
	vec2 px = SCREEN_PIXEL_SIZE * (1.5 + 6.0 * intensity);
	for (int i = -1; i <= 1; i++) {
		for (int j = -1; j <= 1; j++) {
			col += texture(screen_tex, uv + vec2(float(i), float(j)) * px).rgb;
		}
	}
	col /= 9.0;
	// double vision ghosting
	vec2 guv = uv + vec2(sin(t * 1.4), cos(t * 1.1)) * (0.006 * intensity) + c * (0.02 * intensity);
	col = mix(col, texture(screen_tex, guv).rgb, 0.35 * intensity);
	// drained colours + warm tint
	col = mix(col, vec3(dot(col, vec3(0.299, 0.587, 0.114))), 0.20 * intensity);
	col *= mix(vec3(1.0), vec3(1.06, 0.97, 0.84), intensity);
	// vignette
	float vig = smoothstep(0.92, 0.30, r);
	col *= mix(1.0, mix(0.42, 1.0, vig), intensity);
	COLOR = vec4(col, 1.0);
}
"""

const SHADER_CODE_WEB := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - vec2(0.5);
	float r = length(c);
	float t = TIME;
	uv += vec2(sin(uv.y * 9.0 + t * 2.6), cos(uv.x * 7.0 + t * 2.1)) * (0.010 * intensity);
	vec2 px = SCREEN_PIXEL_SIZE * (1.8 + 5.5 * intensity);
	vec3 col = texture(screen_tex, uv).rgb;
	col += texture(screen_tex, uv + vec2(px.x, 0.0)).rgb;
	col += texture(screen_tex, uv - vec2(px.x, 0.0)).rgb;
	col += texture(screen_tex, uv + vec2(0.0, px.y)).rgb;
	col += texture(screen_tex, uv - vec2(0.0, px.y)).rgb;
	col *= 0.2;
	vec2 guv = uv + vec2(sin(t * 1.4), cos(t * 1.1)) * (0.006 * intensity) + c * (0.02 * intensity);
	col = mix(col, texture(screen_tex, guv).rgb, 0.35 * intensity);
	col = mix(col, vec3(dot(col, vec3(0.299, 0.587, 0.114))), 0.20 * intensity);
	col *= mix(vec3(1.0), vec3(1.06, 0.97, 0.84), intensity);
	float vig = smoothstep(0.92, 0.30, r);
	col *= mix(1.0, mix(0.42, 1.0, vig), intensity);
	COLOR = vec4(col, 1.0);
}
"""

const SHADER_CODE_FAST := """
shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 c = SCREEN_UV - vec2(0.5);
	float r = length(c);
	float sway = 0.5 + 0.5 * sin(TIME * 2.4 + SCREEN_UV.y * 6.0);
	float vig = smoothstep(0.95, 0.28, r);
	vec3 tint = mix(vec3(0.45, 0.34, 0.14), vec3(0.18, 0.12, 0.04), vig);
	float alpha = intensity * mix(0.12, 0.55, 1.0 - vig) * (0.85 + 0.15 * sway);
	COLOR = vec4(tint, alpha);
}
"""

var _rect: ColorRect
var _mat: ShaderMaterial
var _intensity: float = 0.0
var _target: float = 0.0
var _fade_speed: float = 1.0


func _ready() -> void:
	layer = 12
	var fast_web: bool = OS.has_feature("web") or SettingsPanelScript.is_low_quality_active()
	if not fast_web:
		var copy := BackBufferCopy.new()
		copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
		add_child(copy)

	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER_CODE_FAST if fast_web else SHADER_CODE_WEB if OS.has_feature("web") else SHADER_CODE
	_mat.shader = sh
	_mat.set_shader_parameter("intensity", 0.0)
	_rect.material = _mat
	_rect.visible = false
	add_child(_rect)


func set_active(on: bool) -> void:
	_target = 1.0 if on else 0.0
	_fade_speed = 1.6 if on else 1.2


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

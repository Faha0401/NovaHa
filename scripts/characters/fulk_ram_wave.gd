extends Node3D
##
## Fulk's charge-ram air wave (Q, v1.5) — pure visual, top_level world node.
##
## A translucent cyan/white lane painted on the ground from the caster along
## the dash direction: the REAL hit area (width `2 * radius`, length
## `speed * dash_time`, drawn slightly wider + a vertical shock front that
## rushes down the lane while he charges through it). The lane brightens during
## the wind-up, streams streaks during the dash and fades out afterwards.
## Spawned by fulk_rig.start_ram(): `setup(from, dir, radius, length, windup,
## dash)`, freed after the fade (or early through `finish()`).

const LANE_SHADER := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_add;
uniform vec4 tint : source_color = vec4(0.72, 0.94, 1.0, 1.0);
uniform float alpha = 0.0;
void fragment() {
	// UV.x across the lane (0..1), UV.y along it (0 = far end .. 1 = caster)
	float across = abs(UV.x - 0.5) * 2.0;
	float body = 1.0 - smoothstep(0.72, 1.0, across);
	float rail = smoothstep(0.60, 0.80, across) * (1.0 - smoothstep(0.86, 1.0, across));
	float streak = 0.55 + 0.45 * sin((UV.y * 7.0 + TIME * 5.0) * 6.28318 + UV.x * 3.0);
	ALBEDO = tint.rgb * (0.62 + 0.55 * rail + 0.25 * streak);
	ALPHA = alpha * body * (0.30 + 0.45 * streak + 0.45 * rail);
}
"""

const FRONT_SHADER := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_add;
uniform vec4 tint : source_color = vec4(0.84, 0.97, 1.0, 1.0);
uniform float alpha = 0.0;
void fragment() {
	// UV.x across the front (0..1), UV.y bottom (1) .. top (0)
	float across = abs(UV.x - 0.5) * 2.0;
	float body = 1.0 - smoothstep(0.50, 1.0, across);
	float height = smoothstep(0.0, 0.22, UV.y) * (1.0 - smoothstep(0.55, 1.0, UV.y));
	float swirl = 0.62 + 0.38 * sin((UV.x * 5.0 + UV.y * 3.0) * 6.28318 + TIME * 8.0);
	ALBEDO = tint.rgb * (0.85 + 0.30 * swirl);
	ALPHA = alpha * body * height * swirl;
}
"""

## Seconds the lane lingers after the dash ends before it is freed.
const FADE_OUT := 0.28
const LANE_WIDEN := 0.8
const FRONT_HEIGHT := 2.6
const FRONT_WIDEN := 1.2

var _t: float = 0.0
var _windup: float = 0.55
var _dash: float = 0.42
var _radius: float = 3.2
var _length: float = 12.6
var _from: Vector3 = Vector3.ZERO
var _dir: Vector3 = Vector3.FORWARD
var _yaw: float = 0.0
var _lane: MeshInstance3D = null
var _lane_mat: ShaderMaterial = null
var _front: MeshInstance3D = null
var _front_mat: ShaderMaterial = null
var _done: bool = false


func setup(from: Vector3, dir: Vector3, radius: float, length: float, windup: float, dash: float) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.001:
		flat = Vector3.FORWARD
	flat = flat.normalized()
	_from = from
	_dir = flat
	_radius = maxf(radius, 0.2)
	_length = maxf(length, 0.5)
	_windup = maxf(windup, 0.02)
	_dash = maxf(dash, 0.05)
	_yaw = atan2(flat.x, flat.z)
	top_level = true
	global_transform = Transform3D.IDENTITY

	_lane = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(_radius * 2.0 + LANE_WIDEN, _length)
	_lane.mesh = plane
	_lane_mat = _make_material(LANE_SHADER)
	_lane.material_override = _lane_mat
	_lane.rotation.y = _yaw
	_lane.position = _from + flat * (_length * 0.5) + Vector3(0.0, 0.06, 0.0)
	_lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_lane)

	_front = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(_radius * 2.0 + FRONT_WIDEN, FRONT_HEIGHT)
	_front.mesh = quad
	_front_mat = _make_material(FRONT_SHADER)
	_front.material_override = _front_mat
	_front.rotation.y = _yaw
	_front.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_front)
	_place_front(0.0)


func _make_material(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("alpha", 0.0)
	return mat


func _place_front(distance: float) -> void:
	if _front == null:
		return
	var u: float = clampf(distance / maxf(_length, 0.01), 0.0, 1.0)
	_front.position = _from + _dir * distance + Vector3(0.0, FRONT_HEIGHT * 0.5, 0.0)
	# The shock front swells a little as it rushes down the lane.
	_front.scale = Vector3(0.55 + 0.45 * u, 0.55 + 0.65 * u, 1.0)


func _process(delta: float) -> void:
	if _done or _lane_mat == null:
		return
	_t += delta
	var total: float = _windup + _dash
	var lane_a: float = 0.0
	var front_a: float = 0.0
	var u: float = 0.0
	if _t < _windup:
		var k: float = _t / _windup
		lane_a = 0.30 + 0.34 * k
		front_a = 0.55 * k
		u = 0.0
	elif _t < total:
		var d: float = (_t - _windup) / _dash
		lane_a = 0.66 * (1.0 - 0.30 * d)
		front_a = 0.95 * (1.0 - 0.55 * d)
		u = d
	else:
		var o: float = clampf((_t - total) / FADE_OUT, 0.0, 1.0)
		lane_a = 0.46 * (1.0 - o)
		front_a = 0.42 * (1.0 - o)
		u = 1.0
		if o >= 1.0:
			finish()
			return
	_lane_mat.set_shader_parameter("alpha", lane_a)
	_front_mat.set_shader_parameter("alpha", front_a)
	_place_front(_length * u)


## Remove the wave immediately (ram cancelled / blocked / rig left the tree).
func finish() -> void:
	if _done:
		return
	_done = true
	queue_free()

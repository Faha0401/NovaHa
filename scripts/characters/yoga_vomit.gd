extends Node3D
##
## Yoga's ultimate throw-up substance. A glossy, slowly-swirling green liquid
## puddle that lingers for `lifetime` seconds, then fades out. A lumpy splash
## silhouette is built from a flattened sphere plus a few satellite blobs (the
## liquid shader wobbles the outline and animates the swirling colour + specular
## highlights). No collision shape.
##
## On spawn the puddle breaks every destructible (building shards, props) within
## `radius * 0.85` of its centre; any other playable character standing in it is
## stunned for `stun_time` seconds (once per puddle). The caster is immune.
##

@export var radius: float = 1.0
@export var lifetime: float = 15.0
@export var stun_time: float = 5.0
@export var break_damage: float = 200.0
## Set on copies spawned on other clients to mirror another Yoga's puddles:
## purely visual, never breaks anything and never stuns anyone.
var cosmetic: bool = false

const FADE_IN := 0.12
const FADE_OUT := 0.55
const BASE_ALPHA := 0.88

const LIQUID_SHADER := """
shader_type spatial;

uniform vec4 base_color : source_color = vec4(0.62, 0.76, 0.20, 1.0);
uniform vec4 light_color : source_color = vec4(0.88, 0.93, 0.42, 1.0);
uniform vec4 dark_color : source_color = vec4(0.40, 0.50, 0.11, 1.0);
uniform float alpha = 0.88;
uniform float wobble = 0.22;
uniform float seed_offset = 0.0;

varying vec3 wpos;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Make the shoreline goo slowly sideways and let the top surface ripple.
	float w = sin(TIME * 3.1 + VERTEX.x * 8.0 + VERTEX.z * 6.0 + seed_offset)
		+ sin(TIME * 2.3 + VERTEX.z * 11.0 - VERTEX.x * 5.0 + seed_offset * 1.7);
	vec2 dir = normalize(VERTEX.xz + vec2(0.0001));
	float edge = clamp(1.0 - VERTEX.y, 0.0, 1.0);
	VERTEX.xz += dir * w * wobble * 0.5 * edge;
	VERTEX.y += w * 0.03 * (0.5 + 0.5 * VERTEX.y);
}

void fragment() {
	vec2 p = wpos.xz * 1.25 + vec2(seed_offset);
	float n1 = vnoise(p + vec2(TIME * 0.35, TIME * 0.22));
	float n2 = vnoise(p * 2.4 - vec2(TIME * 0.5, TIME * 0.32));
	float n3 = vnoise(p * 5.5 + vec2(TIME * 0.8, -TIME * 0.6));
	vec3 col = mix(dark_color.rgb, base_color.rgb, smoothstep(0.18, 0.78, n1));
	col = mix(col, light_color.rgb, smoothstep(0.58, 0.96, n2) * 0.55);
	col += vec3(0.06, 0.07, 0.02) * smoothstep(0.75, 1.0, n3);
	ALBEDO = col;
	ROUGHNESS = 0.05;
	SPECULAR = 0.75;
	METALLIC = 0.0;
	ALPHA = alpha;
	EMISSION = col * 0.08;
}
"""

## Cheap variant for WebGL2 (single-threaded browser): one noise lookup instead
## of three, plus a simpler wobble. The full shader is 12 sin() calls per pixel
## right now, which is painful when a 2.4 m puddle covers half the screen.
const LIQUID_SHADER_FAST := """
shader_type spatial;

uniform vec4 base_color : source_color = vec4(0.62, 0.76, 0.20, 1.0);
uniform vec4 light_color : source_color = vec4(0.88, 0.93, 0.42, 1.0);
uniform vec4 dark_color : source_color = vec4(0.40, 0.50, 0.11, 1.0);
uniform float alpha = 0.88;
uniform float wobble = 0.22;
uniform float seed_offset = 0.0;

varying vec3 wpos;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = sin(TIME * 2.6 + VERTEX.x * 8.0 + VERTEX.z * 6.0 + seed_offset);
	vec2 dir = normalize(VERTEX.xz + vec2(0.0001));
	float edge = clamp(1.0 - VERTEX.y, 0.0, 1.0);
	VERTEX.xz += dir * w * wobble * 0.5 * edge;
	VERTEX.y += w * 0.03 * (0.5 + 0.5 * VERTEX.y);
}

void fragment() {
	vec2 p = wpos.xz * 1.25 + vec2(seed_offset);
	float n1 = vnoise(p + vec2(TIME * 0.35, TIME * 0.22));
	vec3 col = mix(dark_color.rgb, base_color.rgb, smoothstep(0.18, 0.78, n1));
	col = mix(col, light_color.rgb, smoothstep(0.55, 0.95, n1 * 0.7 + 0.15) * 0.5);
	ALBEDO = col;
	ROUGHNESS = 0.10;
	SPECULAR = 0.65;
	METALLIC = 0.0;
	ALPHA = alpha;
	EMISSION = col * 0.07;
}
"""

## Shared across every puddle in the session. A brand new web Shader compiles
## a new WebGL2 program on first draw, so creating one per puddle froze the
## browser every spawn; instead the Shader (and the blob mesh) are built once
## and only the lightweight ShaderMaterial is per-puddle.
static var _shader_cache: Shader = null
static var _sphere_cache: SphereMesh = null


static func _get_shader() -> Shader:
	if _shader_cache == null:
		var s := Shader.new()
		s.code = LIQUID_SHADER_FAST if OS.has_feature("web") else LIQUID_SHADER
		_shader_cache = s
	return _shader_cache


static func _get_sphere() -> SphereMesh:
	if _sphere_cache == null:
		var sp := SphereMesh.new()
		sp.radius = 1.0
		sp.height = 2.0
		if OS.has_feature("web"):
			sp.radial_segments = 10
			sp.rings = 4
		else:
			sp.radial_segments = 16
			sp.rings = 6
		_sphere_cache = sp
	return _sphere_cache


var caster: Node3D = null

var _age: float = 0.0
var _hit: Array[int] = []
var _mat: ShaderMaterial
var _pvp_uid: int = randi()
var _pvp_reported: bool = false


func _ready() -> void:
	add_to_group("yoga_vomit")
	# Splash landing cue (local and mirrored puddles alike).
	Sfx.play_at("sfx_vomit_splat", global_position, -3.0, randf_range(0.94, 1.06), 7.0, 32.0)
	_mat = ShaderMaterial.new()
	_mat.shader = _get_shader()
	var rng := RandomNumberGenerator.new()
	rng.seed = randi()
	_mat.set_shader_parameter("seed_offset", rng.randf_range(0.0, 100.0))
	_mat.set_shader_parameter("alpha", BASE_ALPHA)

	# A lumpy splash silhouette: one main blob and a handful of satellite
	# blobs around the rim. Spheres are squashed into thin lenses; the lower
	# half sinks under the ground plane so only the liquid top shows.
	# Web: fewer blobs + shared low-poly sphere (spawning must not hitch).
	var web: bool = OS.has_feature("web")
	var blobs: int = 4 if web else 9
	var sphere: SphereMesh = _get_sphere()
	for i in blobs:
		var mi := MeshInstance3D.new()
		mi.mesh = sphere
		mi.material_override = _mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ang: float = rng.randf_range(0.0, TAU)
		var dist: float = 0.0 if i == 0 else rng.randf_range(0.28, 0.75) * radius
		mi.position = Vector3(cos(ang) * dist, 0.015 + 0.003 * float(i % 3), sin(ang) * dist)
		var r: float = radius * (rng.randf_range(0.68, 0.86) if i == 0 else rng.randf_range(0.20, 0.40))
		mi.scale = Vector3(r, r * 0.085 + 0.02, r)
		add_child(mi)

	# The splash beats on the destructibles around it once, on impact.
	if not cosmetic and break_damage > 0.0 and radius > 0.05 and is_inside_tree():
		WorldDamage.hit(self, global_position + Vector3(0.0, 0.6, 0.0), radius * 0.85, break_damage, "yoga_vomit")


func _physics_process(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		queue_free()
		return
	var fade: float = clampf(_age / FADE_IN, 0.0, 1.0)
	var remain: float = lifetime - _age
	if remain < FADE_OUT:
		fade *= clampf(remain / FADE_OUT, 0.0, 1.0)
	if _mat != null:
		_mat.set_shader_parameter("alpha", BASE_ALPHA * fade)
	if not cosmetic:
		_check_stun()


func _check_stun() -> void:
	if _age < FADE_IN or _age > lifetime - FADE_OUT:
		return
	# PvP: the host decides who is stunned (clients report the puddle once).
	var gm := get_tree().get_first_node_in_group("game_mode")
	if gm != null and bool(gm.call("is_active")):
		if not _pvp_reported and gm.has_method("local_puddle_stun"):
			_pvp_reported = true
			gm.call("local_puddle_stun", global_position, radius * 0.9, stun_time, _pvp_uid)
		return
	var limit: float = radius * 0.9
	for node in get_tree().get_nodes_in_group("playable"):
		if node == caster or not is_instance_valid(node) or not (node is Node3D):
			continue
		var id: int = node.get_instance_id()
		if _hit.has(id):
			continue
		var off: Vector3 = (node as Node3D).global_position - global_position
		if Vector2(off.x, off.z).length() <= limit and absf(off.y) <= 1.6:
			if node.has_method("apply_stun"):
				node.call("apply_stun", stun_time)
				_hit.append(id)

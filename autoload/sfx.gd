extends Node
## Central sound helper (autoload `Sfx`).
##
## Sounds are looked up as `res://assets/audio/sfx/<id>.wav` (see
## `dev-notes/audio-inventory.md` for the id list). Missing files are skipped
## once with a push_warning so the game keeps running without audio assets.
##
## - `play_2d` / `play_ui`: pooled 2D players (UI, countdown, local feedback).
## - `play_at`: one-shot AudioStreamPlayer3D at a world position (the active
##   Camera3D is the listener, so panning follows the camera).
## - `play_on`: one-shot 3D sound attached to a node (follows it).
##  3D sources should be mono; stereo files still play but do not pan.

const SFX_DIR := "res://assets/audio/sfx/"
## Some ids share one file (Fulk's normal slam and ult slam are the same hit).
const ALIASES := {
	"sfx_fulk_ult_slam": "sfx_fulk_slam_impact",
}
## Second / third batch drops live in `P2/` and `T3/` folders; ids that are
## not listed here fall back to `<id>.wav` directly in SFX_DIR.
const FILES := {
	"sfx_swing_light": "P2/John_yoga_throw_sound.wav",
	"sfx_paksum_slap": "P2/justsome_slap.wav",
	"sfx_paksum_dash": "P2/Dash.wav",
	"sfx_paksum_ult_dash": "P2/Justsome_Ult_Dash.wav",
	"sfx_john_ult_cast": "P2/Johnma_Ult.wav",
	"sfx_yoga_drink": "P2/yoga_drink.wav",
	"sfx_vomit_splat": "P2/vomit.wav",
	"sfx_police_car_launch": "P2/police.wav",
	"sfx_pickup_heal": "P2/minecraft-pickup.wav",
	"sfx_victory": "P2/Winning.wav",
	"sfx_defeat": "P2/losing_sound.wav",
	"sfx_shield_block": "T3/block_hit.wav",
	"sfx_fulk_punch": "T3/punch.wav",
	"sfx_hit_flesh": "T3/mc.wav",
	"sfx_ui_error": "T3/error.wav",
}
const POOL_SIZE := 8

var _streams: Dictionary = {}
var _warned: Dictionary = {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_index: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.name = "Pool2D%d" % i
		p.bus = &"SFX"
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_pool.append(p)
	# Every BaseButton (menus, lobby, HUD buttons) gets the UI click for free.
	# The main scene's own buttons are already in the tree by the time this
	# autoload's _ready runs (node_added never fires for them), so sweep the
	# existing tree once deferred as well as hooking future nodes.
	get_tree().node_added.connect(_on_node_added)
	call_deferred("_hook_existing_buttons")


func _hook_existing_buttons() -> void:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	for node in tree.root.find_children("*", "BaseButton", true, false):
		_hook_button(node as BaseButton)


func _hook_button(btn: BaseButton) -> void:
	if btn == null:
		return
	if not btn.pressed.is_connected(_on_any_button_pressed):
		btn.pressed.connect(_on_any_button_pressed)


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		_hook_button(node as BaseButton)


func _on_any_button_pressed() -> void:
	play_ui("sfx_ui_click", -3.0)


func _get_stream(id: String) -> AudioStream:
	var key := str(ALIASES.get(id, id))
	if _streams.has(key):
		return _streams[key]
	var path := SFX_DIR + str(FILES.get(key, key + ".wav"))
	if ResourceLoader.exists(path):
		var stream := load(path) as AudioStream
		if stream != null:
			_streams[key] = stream
			return stream
	if not _warned.has(key):
		_warned[key] = true
		push_warning("[sfx] missing sound: %s" % key)
	return null


## True when the sound id resolves to a loadable stream (handy for probes).
func has_sound(id: String) -> bool:
	return _get_stream(id) != null


## 2D one-shot on the pooled players (UI and local feedback).
func play_2d(id: String, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	var stream := _get_stream(id)
	if stream == null or _pool.is_empty():
		return
	var p := _pool[_pool_index]
	_pool_index = (_pool_index + 1) % _pool.size()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


## UI click / menu feedback (2D, plays while the tree is paused).
func play_ui(id: String, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	play_2d(id, volume_db, pitch)


## One-shot 3D sound at a world position.
func play_at(id: String, pos: Vector3, volume_db: float = 0.0, pitch: float = 1.0,
		unit_size: float = 6.0, max_distance: float = 30.0) -> AudioStreamPlayer3D:
	var stream := _get_stream(id)
	if stream == null:
		return null
	var host := get_tree().current_scene
	if host == null:
		host = get_tree().root
	var p := AudioStreamPlayer3D.new()
	p.name = "Sfx3D_" + str(ALIASES.get(id, id))
	p.stream = stream
	p.bus = &"SFX"
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.unit_size = unit_size
	p.max_distance = max_distance
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	host.add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()
	return p


## One-shot 3D sound attached to a node (follows the node's transform).
func play_on(node: Node3D, id: String, volume_db: float = 0.0, pitch: float = 1.0,
		unit_size: float = 6.0, max_distance: float = 30.0) -> AudioStreamPlayer3D:
	var stream := _get_stream(id)
	if stream == null or node == null:
		return null
	var p := AudioStreamPlayer3D.new()
	p.name = "SfxOn_" + str(ALIASES.get(id, id))
	p.stream = stream
	p.bus = &"SFX"
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.unit_size = unit_size
	p.max_distance = max_distance
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	node.add_child(p)
	p.finished.connect(p.queue_free)
	p.play()
	return p


## Clears cached streams (probes / hot reload).
func reset_cache() -> void:
	_streams.clear()
	_warned.clear()

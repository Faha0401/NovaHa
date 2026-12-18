extends RefCounted
##
## Shared persistent store for the controls settings (mouse sensitivity + key
## rebinding). Both the Settings panel, the Controls overlay and the player
## controller go through this file, so a value saved in user://settings.cfg is
## applied on boot (title screen / first level) and live in game without a
## restart.
##
## The file is shared with the audio/display/graphics settings owned by
## settings_panel.gd. Every save here loads the existing ConfigFile first and
## only touches its own keys, so no section is ever clobbered.
##
## Layout in user://settings.cfg:
##   [controls]
##   sensitivity = 1.0                  (0.2 .. 3.0)
##   [input]
##   <action> = <physical keycode>      (only actions rebound from default)
##
## Rebindable actions. `extras` are the secondary default keys that come from
## project.godot's InputMap (WASD + arrow keys) and are restored by RESET
## DEFAULTS. Actions that project.godot does not define (first_person,
## scoreboard, descend, pause, character_1..7) are added to the InputMap at
## runtime; the player controller / pause menu / HUD read them as InputMap
## actions instead of hard-coded keycodes.
##

const SETTINGS_PATH := "user://settings.cfg"
const CONTROLS_SECTION := "controls"
const INPUT_SECTION := "input"

const SENSITIVITY_MIN := 0.2
const SENSITIVITY_MAX := 3.0
const SENSITIVITY_STEP := 0.05
const SENSITIVITY_DEFAULT := 1.0

# Secondary defaults from project.godot (Key enum values).
const K_UP := 4194320
const K_DOWN := 4194322
const K_LEFT := 4194319
const K_RIGHT := 4194321
const K_SHIFT := 4194325
const K_CTRL := 4194326
const K_ESCAPE := 4194305
const K_TAB := 4194306

const ACTIONS := [
	{"action": "move_forward", "label": "Move Forward", "key": KEY_W, "extras": [K_UP]},
	{"action": "move_back", "label": "Move Back", "key": KEY_S, "extras": [K_DOWN]},
	{"action": "move_left", "label": "Move Left", "key": KEY_A, "extras": [K_LEFT]},
	{"action": "move_right", "label": "Move Right", "key": KEY_D, "extras": [K_RIGHT]},
	{"action": "sprint", "label": "Sprint", "key": K_SHIFT, "extras": []},
	{"action": "jump", "label": "Jump / Fly Up", "key": KEY_SPACE, "extras": []},
	{"action": "descend", "label": "Fly Down (John ult)", "key": K_CTRL, "extras": []},
	{"action": "special", "label": "Special Ability", "key": KEY_Q, "extras": []},
	{"action": "ultimate", "label": "Ultimate Ability", "key": KEY_R, "extras": []},
	{"action": "first_person", "label": "First-Person View", "key": KEY_V, "extras": []},
	{"action": "scoreboard", "label": "Scoreboard (hold)", "key": K_TAB, "extras": []},
	{"action": "pause", "label": "Pause Menu", "key": K_ESCAPE, "extras": []},
	{"action": "character_1", "label": "Switch: Cyt", "key": KEY_1, "extras": []},
	{"action": "character_2", "label": "Switch: John Ma", "key": KEY_2, "extras": []},
	{"action": "character_3", "label": "Switch: Kaho", "key": KEY_3, "extras": []},
	{"action": "character_4", "label": "Switch: Paksum", "key": KEY_4, "extras": []},
	{"action": "character_5", "label": "Switch: Fulk", "key": KEY_5, "extras": []},
	{"action": "character_6", "label": "Switch: Yoga", "key": KEY_6, "extras": []},
	{"action": "character_7", "label": "Switch: Boatship", "key": KEY_7, "extras": []},
]

static var _loaded: bool = false
static var _sensitivity: float = SENSITIVITY_DEFAULT
static var _saved: Dictionary = {}   # action -> keycode read from disk
static var _keys: Dictionary = {}    # action -> effective keycode


## Loads the config once and pushes key bindings into the InputMap. Cheap to
## call from every _ready(); repeated calls are no-ops.
static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load()


## Forces a re-read from disk (used by probes / an explicit settings reload).
static func reload() -> void:
	_loaded = false
	_saved.clear()
	_keys.clear()
	ensure_loaded()


static func _load() -> void:
	_keys.clear()
	for meta in ACTIONS:
		_keys[str(meta["action"])] = int(meta["key"])
	_saved.clear()
	_sensitivity = SENSITIVITY_DEFAULT
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		_sensitivity = clampf(
			float(cfg.get_value(CONTROLS_SECTION, "sensitivity", SENSITIVITY_DEFAULT)),
			SENSITIVITY_MIN,
			SENSITIVITY_MAX
		)
		for meta in ACTIONS:
			var action := str(meta["action"])
			if cfg.has_section_key(INPUT_SECTION, action):
				var kc: int = int(cfg.get_value(INPUT_SECTION, action, 0))
				if kc > 0:
					_saved[action] = kc
					_keys[action] = kc
	_apply_to_input_map()


static func _apply_to_input_map() -> void:
	for meta in ACTIONS:
		var action := str(meta["action"])
		if _saved.has(action):
			# Rebound by the player: replace every event with the chosen key.
			_write_action(action, int(_saved[action]), [])
		elif not InputMap.has_action(action):
			# Runtime action that project.godot does not define yet.
			_write_action(action, int(meta["key"]), meta.get("extras", []))
		# Project-defined actions with no saved override keep the events from
		# project.godot (primary key + arrow-key extras) untouched.


static func _write_action(action: String, keycode: int, extras: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, _key_event(keycode))
	for extra in extras:
		InputMap.action_add_event(action, _key_event(int(extra)))


static func _key_event(keycode: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	return ev


static func get_sensitivity() -> float:
	ensure_loaded()
	return _sensitivity


static func set_sensitivity(value: float) -> void:
	ensure_loaded()
	_sensitivity = clampf(value, SENSITIVITY_MIN, SENSITIVITY_MAX)
	_save_value(CONTROLS_SECTION, "sensitivity", _sensitivity)


## Rebind one action to a physical key. Updates the InputMap immediately and
## persists the override.
static func rebind(action: String, keycode: int) -> bool:
	ensure_loaded()
	if keycode <= 0 or not _keys.has(action):
		return false
	_saved[action] = keycode
	_keys[action] = keycode
	_write_action(action, keycode, [])
	return _save_value(INPUT_SECTION, action, keycode)


## Restores every action to its default binding (primary + extra keys from
## project.godot) and drops the saved [input] overrides.
static func reset_defaults() -> void:
	ensure_loaded()
	_saved.clear()
	for meta in ACTIONS:
		var action := str(meta["action"])
		var key := int(meta["key"])
		_keys[action] = key
		_write_action(action, key, meta.get("extras", []))
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	if cfg.has_section(INPUT_SECTION):
		cfg.erase_section(INPUT_SECTION)
		cfg.save(SETTINGS_PATH)


static func get_key(action: String) -> int:
	ensure_loaded()
	return int(_keys.get(action, 0))


static func get_key_text(action: String) -> String:
	var kc := get_key(action)
	if kc <= 0:
		return "?"
	return OS.get_keycode_string(kc)


static func action_label(action: String) -> String:
	for meta in ACTIONS:
		if str(meta["action"]) == action:
			return str(meta["label"])
	return action


## Merges `values` into [section] of settings.cfg, preserving every other
## section/key. Used by settings_panel.gd for audio/display/graphics.
static func set_section_values(section: String, values: Dictionary) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for key in values:
		cfg.set_value(section, str(key), values[key])
	cfg.save(SETTINGS_PATH)


static func _save_value(section: String, key: String, value: Variant) -> bool:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value(section, key, value)
	return cfg.save(SETTINGS_PATH) == OK

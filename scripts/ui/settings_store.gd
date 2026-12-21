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
##   <action>_extras = [<keycode>, ..]  (current secondary keys; only written
##                                       together with an override, [] included)
##
## Key conflicts: rebind() never lets two rebindable actions share a key. If
## the requested key already belongs to another action (as its primary key or
## as one of its secondary keys), the two actions swap keys instead.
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
const EXTRAS_SUFFIX := "_extras"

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
	{"action": "character_8", "label": "Switch: Dustin", "key": KEY_8, "extras": []},
	{"action": "character_9", "label": "Switch: Banana Man", "key": KEY_9, "extras": []},
]

static var _loaded: bool = false
static var _sensitivity: float = SENSITIVITY_DEFAULT
static var _saved: Dictionary = {}    # action -> primary keycode read from disk
static var _keys: Dictionary = {}     # action -> effective primary keycode
static var _extras: Dictionary = {}   # action -> Array[int] effective secondary keys
static var _custom: Dictionary = {}   # action -> true when its binding differs from the defaults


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
	_extras.clear()
	_custom.clear()
	ensure_loaded()


static func _default_extras(action: String) -> Array:
	for meta in ACTIONS:
		if str(meta["action"]) == action:
			return (meta.get("extras", []) as Array).duplicate()
	return []


static func _reset_bindings_to_defaults() -> void:
	_keys.clear()
	_extras.clear()
	_custom.clear()
	_saved.clear()
	for meta in ACTIONS:
		var action := str(meta["action"])
		_keys[action] = int(meta["key"])
		_extras[action] = (meta.get("extras", []) as Array).duplicate()


static func _load() -> void:
	_reset_bindings_to_defaults()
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
					# Legacy files (saved before extras were persisted) store
					# only the primary key; a rebind replaces the whole slot.
					_extras[action] = []
					_custom[action] = true
			if cfg.has_section_key(INPUT_SECTION, action + EXTRAS_SUFFIX):
				var ex: Array = []
				for v in cfg.get_value(INPUT_SECTION, action + EXTRAS_SUFFIX, []):
					var k: int = int(v)
					if k > 0 and k != int(_keys[action]) and not ex.has(k):
						ex.append(k)
				_extras[action] = ex
				_custom[action] = true
	_sanitize_bindings()
	_apply_to_input_map()


## Repairs bindings that collide (for example a settings.cfg written before
## conflict handling existed): the first action in ACTIONS keeps its key, a
## later owner falls back to a free default key and colliding secondary keys
## are dropped. Guarantees unique bindings for a normal 19-action layout.
static func _sanitize_bindings() -> void:
	var owner_of: Dictionary = {}   # keycode -> action
	for meta in ACTIONS:
		var action := str(meta["action"])
		var key := int(_keys[action])
		if not owner_of.has(key):
			owner_of[key] = action
			continue
		# Primary key collision: prefer the first owner's default key, then our
		# own default key, then any free default key.
		var alt := int(_keys[owner_of[key]])
		for candidate in _fallback_keys(action, str(owner_of[key])):
			if not owner_of.has(int(candidate)):
				alt = int(candidate)
				break
		_keys[action] = alt
		_custom[action] = true
		owner_of[alt] = action
	# Secondary keys: drop any that collide with a primary key or with an
	# earlier secondary key.
	var taken: Dictionary = owner_of.duplicate()
	for meta in ACTIONS:
		var action := str(meta["action"])
		var kept: Array = []
		for k in _extras[action]:
			var kc := int(k)
			if kc == int(_keys[action]) or taken.has(kc):
				continue
			taken[kc] = action
			kept.append(kc)
		if kept != _extras[action]:
			_extras[action] = kept
			_custom[action] = true


static func _fallback_keys(action: String, owner_action: String) -> Array:
	var out: Array = []
	for meta in ACTIONS:
		var a := str(meta["action"])
		if a == owner_action:
			out.append(int(meta["key"]))
	for meta in ACTIONS:
		var a := str(meta["action"])
		if a == action:
			out.append(int(meta["key"]))
	for meta in ACTIONS:
		out.append(int(meta["key"]))
	return out


static func _apply_to_input_map() -> void:
	for meta in ACTIONS:
		var action := str(meta["action"])
		if _custom.has(action):
			# Rebound (or had a secondary key changed): write the effective
			# binding, primary key first, then its remaining secondary keys.
			_write_action(action, int(_keys[action]), _extras.get(action, []))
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
##
## Conflict handling: if another rebindable action already owns `keycode` the
## two actions SWAP keys, so no two rebindable actions ever share a key:
##   - other action owns it as its primary key  -> primaries swap
##   - other action owns it as a secondary key  -> that secondary key is
##     dropped from the other action (its primary key stays)
## The rebound action's old secondary keys are always dropped (the new key
## replaces its slot). Returns true when the binding was applied/saved;
## rebinding to the key an action already has is a no-op that returns true.
static func rebind(action: String, keycode: int) -> bool:
	ensure_loaded()
	if keycode <= 0 or not _keys.has(action):
		return false
	var old_key: int = int(_keys[action])
	if keycode == old_key:
		return true
	# Who owns the requested key right now? Primary owners win over secondary.
	var owner_action := ""
	for meta in ACTIONS:
		var other := str(meta["action"])
		if other != action and int(_keys.get(other, 0)) == keycode:
			owner_action = other
			break
	if owner_action == "":
		for meta in ACTIONS:
			var other := str(meta["action"])
			if other != action and (_extras.get(other, []) as Array).has(keycode):
				owner_action = other
				break
	_extras[action] = []
	_keys[action] = keycode
	_custom[action] = true
	var changed: Array = [action]
	for meta in ACTIONS:
		var other := str(meta["action"])
		if other == action:
			continue
		var other_extras: Array = (_extras.get(other, []) as Array).duplicate()
		var touched := false
		if other == owner_action and int(_keys.get(other, 0)) == keycode:
			# Primary-vs-primary conflict: swap the two primary keys.
			_keys[other] = old_key
			other_extras.erase(old_key)
			touched = true
		if other_extras.has(keycode):
			# The requested key was one of this action's secondary keys.
			other_extras.erase(keycode)
			touched = true
		if touched:
			_extras[other] = other_extras
			_custom[other] = true
			if not changed.has(other):
				changed.append(other)
	for other in changed:
		_write_action(str(other), int(_keys[other]), _extras.get(other, []))
	return _persist_bindings(changed)


## Writes the current binding of every action in `changed` to [input] in
## settings.cfg (both the primary key and its secondary keys), leaving every
## other section/key untouched. Actions that match their defaults again are
## removed from [input].
static func _persist_bindings(changed: Array) -> bool:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for item in changed:
		var action := str(item)
		var is_custom: bool = _custom.has(action) or (_extras.get(action, []) as Array) != _default_extras(action)
		if is_custom:
			cfg.set_value(INPUT_SECTION, action, int(_keys[action]))
			cfg.set_value(INPUT_SECTION, action + EXTRAS_SUFFIX, (_extras.get(action, []) as Array).duplicate())
		else:
			if cfg.has_section_key(INPUT_SECTION, action):
				cfg.erase_section_key(INPUT_SECTION, action)
			if cfg.has_section_key(INPUT_SECTION, action + EXTRAS_SUFFIX):
				cfg.erase_section_key(INPUT_SECTION, action + EXTRAS_SUFFIX)
	return cfg.save(SETTINGS_PATH) == OK


## Restores every action to its default binding (primary + extra keys from
## project.godot) and drops the saved [input] overrides.
static func reset_defaults() -> void:
	ensure_loaded()
	_reset_bindings_to_defaults()
	for meta in ACTIONS:
		var action := str(meta["action"])
		_write_action(action, int(meta["key"]), meta.get("extras", []))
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


## Short uppercase keycap label for HUD hints. OS.get_keycode_string() returns
## "Tab" / "Escape" / "Shift" / "Up"; the HUD hints used to be hard-coded
## "TAB" / "ESC" / "ENTER", so the defaults must keep that exact wording.
## Single-character keys ("Q", "1", "F1", ...) pass through unchanged.
static func get_keycap_text(action: String) -> String:
	var t := get_key_text(action)
	if t.length() <= 1:
		return t.to_upper()
	match t:
		"Escape":
			return "ESC"
		"Tab":
			return "TAB"
		"Enter", "Kp Enter":
			return "ENTER"
		"Up":
			return "UP"
		"Down":
			return "DOWN"
		"Left":
			return "LEFT"
		"Right":
			return "RIGHT"
	return t.to_upper()


## Secondary keycodes currently bound to `action` (e.g. the arrow keys next to
## WASD). Returned as a copy; an action that was rebound has none.
static func get_extras(action: String) -> Array:
	ensure_loaded()
	return (_extras.get(action, []) as Array).duplicate()


## Primary + secondary keycodes currently bound to `action`, in InputMap order.
static func get_binding_keys(action: String) -> Array:
	ensure_loaded()
	var out: Array = []
	if _keys.has(action):
		out.append(int(_keys[action]))
	for k in _extras.get(action, []):
		out.append(int(k))
	return out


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

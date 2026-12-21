extends Node
##
## Balance — single source of truth for tunable gameplay numbers (task-22).
##
## Defaults live in res://config/balance.json (committed, baked into every
## export as-is). The file is read once and cached in static storage so that
## static functions and headless probe harnesses (where autoloads may not
## exist) can read values too, via `BalanceScript.num(...)`:
##     const BalanceScript := preload("res://autoload/balance.gd")
##     var hp := BalanceScript.num("pvp.max_hp", 100.0)
##
## Dotted keys follow the JSON tree: "general.walk_speed",
## "pvp.damage.john_cross", "cyt.police_car.hit_radius".
##
## Local-only dev panel: scripts/dev/balance_panel.gd is installed only on
## desktop debug builds (or with `--dev-balance` on the command line). The Web
## export excludes scripts/dev/* and never loads it; the shipped Web build
## carries whatever config/balance.json was committed when it was exported.
##
## The panel edits values live and writes the file back with Save. Commit the
## JSON and run tools/release_web.ps1 to publish a new Web version (it bumps
## the version, rebuilds, updates the patch notes and pushes gh-pages).

signal changed(key: String)

const PATH := "res://config/balance.json"
const PANEL_SCRIPT := "res://scripts/dev/balance_panel.gd"
const DEV_ARG := "--dev-balance"

static var _table: Dictionary = {}
static var _loaded: bool = false
## Authored defaults per script (cached): used to tell "caller set this export
## explicitly before add_child" (probes, scripted effects) from "left at the
## authored default" (the case a balance override should apply to).
static var _defaults_cache: Dictionary = {}

func _ready() -> void:
	ensure()
	if dev_allowed():
		_install_panel()

func _install_panel() -> void:
	if not ResourceLoader.exists(PANEL_SCRIPT):
		return
	var scr: Script = load(PANEL_SCRIPT)
	if scr == null:
		return
	var panel: Node = scr.new()
	panel.name = "BalancePanel"
	add_child(panel)

# --- lookup ------------------------------------------------------------------

## True when the local dev panel may be shown/loaded. Never on Web.
static func dev_allowed() -> bool:
	if OS.has_feature("web"):
		return false
	if not ResourceLoader.exists(PANEL_SCRIPT):
		return false
	if OS.is_debug_build():
		return true
	for a in OS.get_cmdline_args():
		if a == DEV_ARG:
			return true
	for a in OS.get_cmdline_user_args():
		if a == DEV_ARG:
			return true
	return false

## Loads the JSON file once. Safe to call from anywhere.
static func ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_table = _read_file()

static func _read_file() -> Dictionary:
	if not FileAccess.file_exists(PATH):
		push_warning("Balance: %s not found — using fallbacks" % PATH)
		return {}
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_warning("Balance: cannot read %s" % PATH)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return parsed as Dictionary
	push_warning("Balance: %s is not a JSON object" % PATH)
	return {}

## Re-reads the file from disk (discards unsaved edits).
static func reload() -> void:
	_table = _read_file()
	_loaded = true
	var inst := _instance()
	if inst != null:
		inst.emit_signal("changed", "*")

static func _instance() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("Balance")
	return null

static func _lookup(key: String) -> Variant:
	ensure()
	var cur: Variant = _table
	for part in key.split("."):
		if cur is Dictionary and (cur as Dictionary).has(part):
			cur = (cur as Dictionary)[part]
		else:
			return null
	return cur

static func has_value(key: String) -> bool:
	return _lookup(key) != null

## Numeric value at dotted `key`, or `fallback` when the key is missing or not
## a number.
static func num(key: String, fallback: float) -> float:
	var v: Variant = _lookup(key)
	if v is float or v is int:
		return float(v)
	return fallback

static func integer(key: String, fallback: int) -> int:
	var v: Variant = _lookup(key)
	if v is float or v is int:
		return int(round(float(v)))
	return fallback

## Boolean value at dotted `key`, or `fallback` when the key is missing or not
## a bool. (Named `flag` because `bool` is a built-in GDScript function.)
static func flag(key: String, fallback: bool = false) -> bool:
	var v: Variant = _lookup(key)
	if v is bool:
		return bool(v)
	return fallback

# --- edits -------------------------------------------------------------------

## Sets a number at dotted `key` (in memory) and emits `changed` on the
## autoload so live consumers (player controller) can re-read it.
static func set_value(key: String, value: Variant) -> void:
	ensure()
	var parts: PackedStringArray = key.split(".")
	var cur: Dictionary = _table
	for i in parts.size() - 1:
		var part: String = parts[i]
		if not (cur.get(part) is Dictionary):
			cur[part] = {}
		cur = cur[part] as Dictionary
	cur[parts[parts.size() - 1]] = value
	var inst := _instance()
	if inst != null:
		inst.emit_signal("changed", key)

## Writes the in-memory table back to res://config/balance.json. Only used by
## the local dev panel (editor / desktop debug builds). Returns false on Web.
func save() -> bool:
	if OS.has_feature("web"):
		return false
	ensure()
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		push_warning("Balance: cannot write %s" % PATH)
		return false
	f.store_string(JSON.stringify(_table, "\t") + "\n")
	f.close()
	return true

## Every numeric leaf as {"key": String, "value": Variant}, sorted by key.
static func leaves() -> Array:
	ensure()
	var out: Array = []
	_collect_leaves(_table, "", out)
	out.sort_custom(func(a, b): return str(a["key"]) < str(b["key"]))
	return out

static func _collect_leaves(d: Dictionary, prefix: String, out: Array) -> void:
	for k in d.keys():
		var key: String = str(k)
		if key.begins_with("_"):
			continue
		var v: Variant = d[k]
		var full: String = key if prefix == "" else prefix + "." + key
		if v is Dictionary:
			_collect_leaves(v as Dictionary, full, out)
		elif v is float or v is int:
			out.append({"key": full, "value": v})

## Authored defaults of `obj`'s script (numeric exports), cached per script.
## A fresh scratch instance of the script gives the values the @export lines
## declare, without running _ready (the node is never added to the tree).
static func _defaults_for(obj: Object) -> Dictionary:
	var scr: Script = obj.get_script() as Script
	var key: String = scr.resource_path if scr != null else "?"
	if _defaults_cache.has(key):
		return _defaults_cache[key]
	var d: Dictionary = {}
	if scr != null and scr.can_instantiate():
		var tmp: Object = scr.new()
		if tmp != null:
			for p in tmp.get_property_list():
				if (int(p.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
					continue
				var pname: String = str(p.get("name", ""))
				var ptype: int = int(p.get("type", 0))
				if ptype == TYPE_INT or ptype == TYPE_FLOAT:
					d[pname] = tmp.get(pname)
			if tmp is Node:
				(tmp as Node).free()
	_defaults_cache[key] = d
	return d


## True when `obj`'s `prop` is still at the value the script authored.
## Exports set explicitly before add_child (probe harnesses, scripted effects)
## are NOT at their default, so balance must leave them alone.
static func _at_default(obj: Object, prop: String) -> bool:
	var defaults := _defaults_for(obj)
	if not defaults.has(prop):
		return true
	var cur: Variant = obj.get(prop)
	var def: Variant = defaults[prop]
	if (cur is float or cur is int) and (def is float or def is int):
		return is_equal_approx(float(cur), float(def))
	return cur == def


## Applies one float export `prop` of `obj` from dotted `key`, but only while
## the property still holds its authored default (explicit per-instance values
## are respected). Used by scripts whose _ready wants a single balance value.
static func apply_if_default(obj: Object, prop: String, key: String) -> void:
	if obj == null or not _at_default(obj, prop):
		return
	var v: Variant = _lookup(key)
	if v is float or v is int:
		obj.set(prop, float(v))


## Applies every numeric export of `obj` whose name matches a leaf under
## `prefix` (e.g. prefix "john.cross" maps "john.cross.speed" onto `speed`).
## Keys that do not exist leave the object's own default untouched. An export
## that already differs from the script's authored default (set explicitly by
## the caller before add_child) is left alone. Used by short-lived ability
## scripts (projectiles, robots, the police car) spawned fresh for every cast.
static func apply_exports(obj: Object, prefix: String) -> void:
	if obj == null:
		return
	for p in obj.get_property_list():
		if (int(p.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var pname: String = str(p.get("name", ""))
		var ptype: int = int(p.get("type", 0))
		if ptype != TYPE_FLOAT and ptype != TYPE_INT:
			continue
		if not _at_default(obj, pname):
			continue
		var v: Variant = _lookup(prefix + "." + pname)
		if v == null or not (v is float or v is int):
			continue
		if ptype == TYPE_INT:
			obj.set(pname, int(round(float(v))))
		else:
			obj.set(pname, float(v))

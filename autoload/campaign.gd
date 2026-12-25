extends Node
## Campaign — v2.0 solo campaign rules, save and account (autoload "Campaign").
##
## All tuning lives in config/campaign.json. The save blob is client-authoritative
## (offline solo mode): it is mirrored to a local JSON file (user://campaign.cfg)
## and, when online, to the Cloudflare D1 storage via the room worker's
## /api/campaign/* routes. Same browser / same PC = same account: a random UUID
## token is created once and lives in the local file.
##
## Every gameplay modifier is read only while a stage is running (is_active());
## PvP and training never see any of them.

signal changed
signal coins_changed
signal tree_changed
signal name_changed

const CONFIG_PATH := "res://config/campaign.json"
const SAVE_PATH := "user://campaign.cfg"
const API_BASE := "https://novaha-room-server.novaha.workers.dev"
const HEROES: Array[String] = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship", "dustin", "banana"]
const SAVE_VERSION := 1
const MAX_COINS := 1_000_000
const SAVE_DEBOUNCE := 0.5
const HTTP_TIMEOUT := 6.0
const NAME_MAX := 16

## Overridable before add_child for probes (temporary file / offline mode).
var save_path: String = SAVE_PATH
var net_enabled: bool = true

var offline: bool = false
var active_stage: String = ""

var _config: Dictionary = {}
var _save: Dictionary = {}
var _token: String = ""
var _save_timer: float = -1.0
var _second_wind_used: bool = false
var _second_wind_flash: bool = false
var _http: HTTPRequest = null
var _http_kind: String = ""
var _save_dirty: bool = false
var _loaded: bool = false

func _ready() -> void:
	_load_config()
	_load_local()
	_loaded = true
	if net_enabled:
		_http = HTTPRequest.new()
		_http.timeout = HTTP_TIMEOUT
		add_child(_http)
		_http.request_completed.connect(_on_http_completed)
		_fetch_remote()

func _process(delta: float) -> void:
	if _save_timer >= 0.0:
		_save_timer -= delta
		if _save_timer <= 0.0:
			_save_timer = -1.0
			flush()

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

func _load_config() -> void:
	_config = {}
	if not FileAccess.file_exists(CONFIG_PATH):
		push_error("[campaign] missing %s" % CONFIG_PATH)
		return
	var txt := FileAccess.get_file_as_string(CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(txt)
	if parsed is Dictionary:
		_config = parsed
	else:
		push_error("[campaign] invalid JSON in %s" % CONFIG_PATH)

func get_config() -> Dictionary:
	return _config

func chapter_name() -> String:
	return str((_config.get("chapter", {}) as Dictionary).get("name", "Corner Block"))

func stages() -> Array:
	return _config.get("stages", [])

func stage(stage_id: String) -> Dictionary:
	for s in stages():
		if typeof(s) == TYPE_DICTIONARY and str(s.get("id", "")) == stage_id:
			return s
	return {}

func stage_ids() -> Array:
	var out: Array = []
	for s in stages():
		out.append(str((s as Dictionary).get("id", "")))
	return out

func tree_nodes() -> Array:
	return ((_config.get("tree", {}) as Dictionary).get("nodes", []))

func tree_root() -> Dictionary:
	return (_config.get("tree", {}) as Dictionary).get("root", {})

func root_id() -> String:
	return str(tree_root().get("id", "breaker_instinct"))

func tree_node(node_id: String) -> Dictionary:
	for n in tree_nodes():
		if typeof(n) == TYPE_DICTIONARY and str((n as Dictionary).get("id", "")) == node_id:
			return n
	if node_id == root_id():
		return tree_root()
	return {}

func solo_config() -> Dictionary:
	return _config.get("solo_abilities", {})

func enemy_config(kind: String) -> Dictionary:
	return (_config.get("enemies", {}) as Dictionary).get(kind, {})

func player_hp() -> float:
	return float((_config.get("player", {}) as Dictionary).get("hp", 100.0))

# ---------------------------------------------------------------------------
# Save loading / normalization
# ---------------------------------------------------------------------------

func _make_token() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	var h := bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]

static func clean_name(raw: String) -> String:
	var n := raw.strip_edges()
	if n == "":
		n = "Player"
	if n.length() > NAME_MAX:
		n = n.substr(0, NAME_MAX)
	return n

func _default_name() -> String:
	return "Player-%04d" % (randi() % 10000)

func _default_save() -> Dictionary:
	return {
		"v": SAVE_VERSION,
		"name": _default_name(),
		"coins": 0,
		"stars": 0,
		"clears": {},
		"nodes": {root_id(): 1},
		"hero": "cyt",
		"cosmetics_owned": [],
		"cosmetics_equipped": {},
		"second_wind_used": false,
	}

func _valid_node_ids() -> Array:
	var ids: Array = [root_id()]
	for n in tree_nodes():
		ids.append(str((n as Dictionary).get("id", "")))
	return ids

func _normalize_save(raw: Variant) -> Dictionary:
	var s: Dictionary = _default_save()
	if not (raw is Dictionary):
		return s
	var r: Dictionary = raw
	s["v"] = SAVE_VERSION
	var nm: Variant = r.get("name", s["name"])
	if nm is String:
		s["name"] = clean_name(str(nm))
	s["coins"] = clampi(int(r.get("coins", 0)), 0, MAX_COINS)
	var clears: Dictionary = {}
	var raw_clears: Variant = r.get("clears", {})
	if raw_clears is Dictionary:
		for k in (raw_clears as Dictionary).keys():
			var sid := str(k)
			if stage(sid).is_empty():
				continue
			var st := clampi(int((raw_clears as Dictionary)[k]), 1, 3)
			clears[sid] = st
	s["clears"] = clears
	var valid_nodes := _valid_node_ids()
	var nodes: Dictionary = {root_id(): 1}
	var raw_nodes: Variant = r.get("nodes", {})
	if raw_nodes is Array:
		for nv in (raw_nodes as Array):
			var nid := str(nv)
			if nid != root_id() and valid_nodes.has(nid) and not nodes.has(nid):
				nodes[nid] = 1
	elif raw_nodes is Dictionary:
		for nkv in (raw_nodes as Dictionary).keys():
			var nid := str(nkv)
			if not valid_nodes.has(nid):
				continue
			var mx := maxi(1, node_max_level(nid))
			var lv := clampi(int((raw_nodes as Dictionary)[nkv]), 1, mx)
			if nid == root_id():
				nodes[nid] = lv
			else:
				nodes[nid] = lv
	s["nodes"] = nodes
	var hero_id := str(r.get("hero", "cyt")).to_lower()
	s["hero"] = hero_id if HEROES.has(hero_id) else "cyt"
	var valid_skins: Array = []
	for c in cosmetics():
		if c is Dictionary:
			valid_skins.append(str((c as Dictionary).get("id", "")))
	var owned_c: Array = []
	var raw_owned: Variant = r.get("cosmetics_owned", [])
	if raw_owned is Array:
		for c in (raw_owned as Array):
			var cs := str(c)
			if cs != "" and valid_skins.has(cs) and not owned_c.has(cs):
				owned_c.append(cs)
	s["cosmetics_owned"] = owned_c
	var equipped: Dictionary = {}
	var raw_equipped: Variant = r.get("cosmetics_equipped", {})
	if raw_equipped is Dictionary:
		var skin_val := str((raw_equipped as Dictionary).get("skin", ""))
		if skin_val != "" and owned_c.has(skin_val):
			equipped["skin"] = skin_val
	s["cosmetics_equipped"] = equipped
	if s["stars"] == null:
		s["stars"] = 0
	s["stars"] = 0
	for k in (s["clears"] as Dictionary).keys():
		s["stars"] = int(s["stars"]) + int((s["clears"] as Dictionary)[k])
	s["second_wind_used"] = false
	return s

func _recalc() -> void:
	var total: int = 0
	var clears: Dictionary = _save.get("clears", {})
	for k in clears.keys():
		total += int(clears[k])
	_save["stars"] = total

func _load_local() -> void:
	_token = ""
	_save = _default_save()
	if FileAccess.file_exists(save_path):
		var txt := FileAccess.get_file_as_string(save_path)
		var parsed: Variant = JSON.parse_string(txt)
		if parsed is Dictionary:
			var d: Dictionary = parsed
			if d.get("token", null) is String:
				_token = str(d["token"])
			if d.get("save", null) is Dictionary:
				_save = _normalize_save(d["save"])
	if _token == "":
		_token = _make_token()
	_recalc()

func _write_local() -> void:
	var payload := {"token": _token, "save": _save}
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()

func _schedule_save() -> void:
	_save_dirty = true
	_save_timer = SAVE_DEBOUNCE

## Writes the local file immediately and (when online) pushes to the worker.
func flush() -> void:
	_save_timer = -1.0
	_save_dirty = false
	_write_local()
	if net_enabled and not offline:
		_push_remote()

# ---------------------------------------------------------------------------
# Remote mirror (Cloudflare D1 via the room worker)
# ---------------------------------------------------------------------------

func _fetch_remote() -> void:
	if _http == null:
		return
	var url := "%s/api/campaign/load?token=%s" % [API_BASE, _token.uri_encode()]
	_http_kind = "load"
	var err := _http.request(url, ["Accept: application/json"])
	if err != OK:
		offline = true

func _push_remote() -> void:
	if _http == null:
		return
	var body := JSON.stringify({"token": _token, "save": _save})
	_http_kind = "save"
	var err := _http.request(API_BASE + "/api/campaign/save", ["Content-Type: application/json"], HTTPClient.METHOD_POST, body)
	if err != OK:
		offline = true

func _on_http_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := _http_kind
	_http_kind = ""
	if kind == "load":
		var ok_remote: bool = result == HTTPRequest.RESULT_SUCCESS and code == 200
		if not ok_remote:
			offline = true
			return
		offline = false
		var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
		if not (parsed is Dictionary):
			return
		var d: Dictionary = parsed
		if not bool(d.get("ok", false)):
			return
		var remote: Variant = d.get("save", null)
		if remote is Dictionary and not (remote as Dictionary).is_empty():
			var r: Dictionary = remote
			if int(r.get("stars", 0)) >= int(_save.get("stars", 0)) and int(r.get("coins", 0)) >= int(_save.get("coins", 0)):
				_save = _normalize_save(r)
				_recalc()
				_write_local()
				changed.emit()
				coins_changed.emit()
				tree_changed.emit()
				name_changed.emit()
				return
		# Server has no save (or an older one): upload the local save once.
		_push_remote()
	elif kind == "save":
		offline = not (result == HTTPRequest.RESULT_SUCCESS and code == 200)

# ---------------------------------------------------------------------------
# Profile
# ---------------------------------------------------------------------------

func profile_name() -> String:
	return str(_save.get("name", "Player"))

func set_profile_name(raw: String) -> void:
	var n := clean_name(raw)
	if n == profile_name():
		return
	_save["name"] = n
	_schedule_save()
	name_changed.emit()
	changed.emit()

func token() -> String:
	return _token

func coins() -> int:
	return int(_save.get("coins", 0))

func hero() -> String:
	return str(_save.get("hero", "cyt"))

func set_hero(hero_id: String) -> void:
	var h := hero_id.to_lower()
	if not HEROES.has(h) or h == hero():
		return
	_save["hero"] = h
	_schedule_save()
	changed.emit()

# ---------------------------------------------------------------------------
# Stage flow
# ---------------------------------------------------------------------------

func is_active() -> bool:
	return active_stage != ""

func begin_stage(stage_id: String) -> bool:
	if stage(stage_id).is_empty():
		return false
	active_stage = stage_id
	_second_wind_used = false
	_second_wind_flash = false
	_save["second_wind_used"] = false
	changed.emit()
	return true

func end_stage() -> void:
	if active_stage == "":
		return
	active_stage = ""
	_second_wind_used = false
	_second_wind_flash = false
	_save["second_wind_used"] = false
	changed.emit()

func can_play(stage_id: String) -> bool:
	var st := stage(stage_id)
	if st.is_empty():
		return false
	var unlock: Dictionary = st.get("unlock", {})
	var after := str(unlock.get("after", ""))
	var need_after: bool = after == "" or stage_stars(after) > 0
	var need_stars: int = int(unlock.get("stars", 0))
	return need_after and total_stars() >= need_stars

func stage_stars(stage_id: String) -> int:
	return int((_save.get("clears", {}) as Dictionary).get(stage_id, 0))

func total_stars() -> int:
	return int(_save.get("stars", 0))

func stars_for_time(stage_id: String, time: float) -> int:
	var st := stage(stage_id)
	if st.is_empty():
		return 0
	var s: int = 1
	var thresholds: Dictionary = st.get("stars", {})
	if time <= float(thresholds.get("two", 0.0)):
		s += 1
	if time <= float(thresholds.get("three", 0.0)):
		s += 1
	return s

func finish_stage(stars: int, time: float = 0.0) -> Dictionary:
	var id := active_stage
	var st := stage(id)
	if id == "" or st.is_empty():
		return {"ok": false, "reason": "no_stage"}
	var s := clampi(int(stars), 1, 3)
	if int(stars) <= 0 and time > 0.0:
		s = clampi(stars_for_time(id, time), 1, 3)
	var was_clear: bool = stage_stars(id) > 0
	var reward: Dictionary = st.get("reward", {})
	var base: int = int(reward.get("repeat", 0)) if was_clear else int(reward.get("first", 0))
	var star_bonus: int = 0 if was_clear else int(reward.get("star_bonus", 0)) * (s - 1)
	var earned: int = base + star_bonus
	_save["coins"] = clampi(coins() + earned, 0, MAX_COINS)
	var clears: Dictionary = _save.get("clears", {})
	clears[id] = maxi(int(clears.get(id, 0)), s)
	_save["clears"] = clears
	_recalc()
	_schedule_save()
	changed.emit()
	coins_changed.emit()
	if not was_clear:
		tree_changed.emit()
	return {
		"ok": true,
		"stage": id,
		"stars": s,
		"first_clear": not was_clear,
		"best_stars": stage_stars(id),
		"base": base,
		"star_bonus": star_bonus,
		"coins": earned,
		"total_coins": coins(),
		"time": time,
	}

# ---------------------------------------------------------------------------
# Upgrade tree
# ---------------------------------------------------------------------------

func node_max_level(node_id: String) -> int:
	var n := tree_node(node_id)
	var levels: Variant = n.get("levels", [])
	if levels is Array and (levels as Array).size() > 0:
		return (levels as Array).size()
	return 1

## Current level of a node (0 = not unlocked yet, root always >= 1).
func node_level(node_id: String) -> int:
	var nodes: Variant = _save.get("nodes", {})
	var lv := 0
	if nodes is Dictionary:
		lv = int((nodes as Dictionary).get(node_id, 0))
	elif nodes is Array:
		lv = 1 if (nodes as Array).has(node_id) else 0
	if node_id == root_id():
		return maxi(1, lv)
	return clampi(lv, 0, node_max_level(node_id))

func node_level_def(node_id: String, level: int) -> Dictionary:
	var n := tree_node(node_id)
	var levels: Variant = n.get("levels", [])
	if levels is Array and (levels as Array).size() > 0:
		var idx := clampi(level, 1, (levels as Array).size()) - 1
		return Dictionary((levels as Array)[idx])
	return {}

## Value of a per-level effect key (e.g. "radius", "world_mult"). Falls back to
## the node's top-level key, then to `default`.
func node_value(node_id: String, key: String, default: Variant) -> Variant:
	var d := node_level_def(node_id, node_level(node_id))
	if d.has(key):
		return d[key]
	var n := tree_node(node_id)
	if n.has(key):
		return n[key]
	return default

func node_next_cost(node_id: String) -> int:
	var lv := node_level(node_id)
	if lv >= node_max_level(node_id):
		return -1
	return int(node_level_def(node_id, lv + 1).get("cost", 0))

func owned(node_id: String) -> bool:
	return node_level(node_id) >= 1

func buy_node(node_id: String) -> Dictionary:
	var n := tree_node(node_id)
	if n.is_empty():
		return {"ok": false, "reason": "unknown"}
	var lv := node_level(node_id)
	if lv >= node_max_level(node_id):
		return {"ok": false, "reason": "max"}
	var parent := str(n.get("parent", ""))
	if parent != "" and not owned(parent):
		return {"ok": false, "reason": "parent"}
	var cost := node_next_cost(node_id)
	if coins() < cost:
		return {"ok": false, "reason": "coins"}
	_save["coins"] = coins() - cost
	var nodes: Dictionary = {root_id(): 1}
	var cur: Variant = _save.get("nodes", {})
	if cur is Dictionary:
		nodes = (cur as Dictionary).duplicate(true)
		if not nodes.has(root_id()):
			nodes[root_id()] = 1
	elif cur is Array:
		for v in (cur as Array):
			nodes[str(v)] = 1
	nodes[node_id] = lv + 1
	_save["nodes"] = nodes
	_schedule_save()
	coins_changed.emit()
	tree_changed.emit()
	changed.emit()
	return {"ok": true, "reason": "", "cost": cost, "coins": coins(), "level": lv + 1}

# ---------------------------------------------------------------------------
# Cosmetics (v2.0.1) — global skins for every hero, no gameplay effect
# ---------------------------------------------------------------------------

func cosmetics() -> Array:
	var list: Variant = _config.get("cosmetics", [])
	return list if list is Array else []

func cosmetic(skin_id: String) -> Dictionary:
	for c in cosmetics():
		if c is Dictionary and str((c as Dictionary).get("id", "")) == skin_id:
			return c
	return {}

func owns_cosmetic(skin_id: String) -> bool:
	return skin_id != "" and (_save.get("cosmetics_owned", []) as Array).has(skin_id)

func equipped_skin() -> String:
	var e: Variant = _save.get("cosmetics_equipped", {})
	if e is Dictionary:
		return str((e as Dictionary).get("skin", ""))
	return ""

## Multiply tint for the equipped skin (white = default look).
func skin_tint() -> Color:
	var c := cosmetic(equipped_skin())
	if c.is_empty():
		return Color(1, 1, 1, 1)
	var col: Variant = c.get("color", [1, 1, 1])
	if col is Array and (col as Array).size() >= 3:
		return Color(float(col[0]), float(col[1]), float(col[2]), 1.0)
	return Color(1, 1, 1, 1)

func buy_cosmetic(skin_id: String) -> Dictionary:
	var c := cosmetic(skin_id)
	if c.is_empty():
		return {"ok": false, "reason": "unknown"}
	if owns_cosmetic(skin_id):
		return {"ok": false, "reason": "owned"}
	var cost := int(c.get("cost", 0))
	if coins() < cost:
		return {"ok": false, "reason": "coins"}
	_save["coins"] = coins() - cost
	var owned_c: Array = _save.get("cosmetics_owned", [])
	owned_c.append(skin_id)
	_save["cosmetics_owned"] = owned_c
	_schedule_save()
	coins_changed.emit()
	changed.emit()
	return {"ok": true, "reason": "", "cost": cost, "coins": coins()}

## Equips an owned skin ("" unequips). Returns false for an unowned skin.
func equip_skin(skin_id: String) -> bool:
	if skin_id != "" and not owns_cosmetic(skin_id):
		return false
	var e: Dictionary = {}
	if skin_id != "":
		e["skin"] = skin_id
	_save["cosmetics_equipped"] = e
	_schedule_save()
	changed.emit()
	return true

# ---------------------------------------------------------------------------
# Modifiers — all only effective while a stage is active (solo isolation)
# ---------------------------------------------------------------------------

func _passives() -> Dictionary:
	return solo_config().get("passives", {})

func world_mult() -> float:
	if not is_active():
		return 1.0
	return float(node_value(root_id(), "world_mult", 1.15))

func speed_mult() -> float:
	if not is_active() or not owned("adrenaline_rush"):
		return 1.0
	return float(node_value("adrenaline_rush", "speed_mult", 1.15))

func attack_cd_mult() -> float:
	if not is_active() or not owned("adrenaline_rush"):
		return 1.0
	return float(node_value("adrenaline_rush", "attack_cd_mult", 0.9))

func cooldown_mult() -> float:
	if not is_active() or not owned("quick_cooldowns"):
		return 1.0
	return float(node_value("quick_cooldowns", "cooldown_mult", 0.75))

func start_energy() -> float:
	return 0.0

func executioner_threshold() -> float:
	if not is_active() or not owned("executioner"):
		return 0.0
	return float(node_value("executioner", "threshold", 0.3))

func executioner_bonus() -> float:
	if not is_active() or not owned("executioner"):
		return 0.0
	return float(node_value("executioner", "bonus", 0.3))

## Second Wind: called on a lethal hit. Returns true when the hit is negated.
func on_lethal() -> bool:
	if not is_active() or not owned("second_wind") or _second_wind_used:
		return false
	_second_wind_used = true
	_second_wind_flash = true
	_save["second_wind_used"] = true
	return true

func second_wind_used() -> bool:
	return _second_wind_used

func consume_second_wind_flag(stage_id: String = "") -> bool:
	if stage_id != "" and stage_id != active_stage:
		return false
	if not _second_wind_flash:
		return false
	_second_wind_flash = false
	return true

# ---------------------------------------------------------------------------
# Probe / developer helpers
# ---------------------------------------------------------------------------

## Wipes the save back to a fresh account (keeps the token unless full_reset).
func reset_save(full_reset: bool = false) -> void:
	_save = _default_save()
	if full_reset:
		_token = _make_token()
	active_stage = ""
	_second_wind_used = false
	_second_wind_flash = false
	_write_local()
	changed.emit()
	coins_changed.emit()
	tree_changed.emit()

func add_coins(amount: int) -> void:
	_save["coins"] = clampi(coins() + amount, 0, MAX_COINS)
	_schedule_save()
	coins_changed.emit()
	changed.emit()

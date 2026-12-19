extends Node
##
## Central music helper (autoload `Music`).
##
## Three looping themes on the `Music` bus:
##   menu     assets/audio/music/lobby.ogg    title screen / lobby
##   combat   assets/audio/music/combat.mp3   match (countdown + active)
##   victory  assets/audio/music/victory.mp3  match-end screen for the winner
## John Ma's ultimate replaces the combat theme with a looping ultimate track
## (`P2/Johnma_Ult.wav`, ~10 s) for the duration of that ultimate; the combat
## theme is ducked underneath and restored afterwards. Missing files are
## skipped silently so the game keeps running without music assets.
##

const MUSIC_DIR := "res://assets/audio/music/"
const SettingsPanelScript := preload("res://scripts/ui/settings_panel.gd")
const TRACKS := {
	"menu": "lobby.ogg",
	"combat": "combat.mp3",
	"victory": "victory.mp3",
}
## Character key -> ultimate theme track (looped while the ultimate runs).
const ULT_TRACKS := {
	"john": "res://assets/audio/sfx/P2/Johnma_Ult.wav",
}
const THEME_VOLUME_DB := -7.0
## -8 dB ≈ half the amplitude of the old -2 dB setting, at the user's request
## (the ult theme was noticeably louder than the ducked combat bed).
const ULT_VOLUME_DB := -8.0
const COMBAT_DUCK_DB := -15.0

var _players: Dictionary = {}
var _ult_player: AudioStreamPlayer = null
var _ult_left: float = 0.0
var _ult_key: String = ""
var _current: String = ""
var _warned: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for theme in TRACKS.keys():
		var p := AudioStreamPlayer.new()
		p.name = "Music_" + str(theme)
		p.bus = &"Music"
		p.volume_db = THEME_VOLUME_DB
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_players[theme] = p
	_ult_player = AudioStreamPlayer.new()
	_ult_player.name = "Music_Ult"
	_ult_player.bus = &"Music"
	_ult_player.volume_db = ULT_VOLUME_DB
	_ult_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_ult_player)
	# Restore saved audio bus volumes before anything plays.
	SettingsPanelScript.apply_saved_audio()
	# The game boots into the title screen, so start the menu theme right away.
	play_menu()


func _process(delta: float) -> void:
	if _ult_left > 0.0:
		_ult_left -= delta
		if _ult_left <= 0.0:
			stop_ult_theme()


func _looped_stream(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		if not _warned.has(path):
			_warned[path] = true
			push_warning("[music] missing track: %s" % path)
		return null
	var stream := load(path) as AudioStream
	if stream == null:
		return null
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamWAV:
		var w := stream as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	return stream


## Plays (or keeps playing) a looping theme; other themes are stopped.
func _play_theme(theme: String) -> void:
	if not TRACKS.has(theme):
		return
	if _current != theme:
		stop_ult_theme()
		for k in _players.keys():
			(_players[k] as AudioStreamPlayer).stop()
		_current = theme
	var p := _players[theme] as AudioStreamPlayer
	if p == null or p.playing:
		return
	if p.stream == null:
		p.stream = _looped_stream(MUSIC_DIR + str(TRACKS[theme]))
	if p.stream == null:
		return
	if theme == "combat" and _ult_left > 0.0:
		p.volume_db = COMBAT_DUCK_DB
	else:
		p.volume_db = THEME_VOLUME_DB
	p.play()


func play_menu() -> void:
	stop_ult_theme()
	_play_theme("menu")


func play_combat() -> void:
	stop_ult_theme()
	_play_theme("combat")


func play_victory() -> void:
	stop_ult_theme()
	_play_theme("victory")


func stop_music() -> void:
	stop_ult_theme()
	for k in _players.keys():
		(_players[k] as AudioStreamPlayer).stop()
	_current = ""


## Loops a character's ultimate theme for `seconds` and ducks the combat theme.
func play_ult_theme(key: String, seconds: float = 10.0) -> void:
	var path := str(ULT_TRACKS.get(key, ""))
	if path == "":
		return
	if _ult_player.stream == null or _ult_key != key:
		_ult_player.stream = _looped_stream(path)
	_ult_key = key
	if _ult_player.stream == null:
		return
	_ult_left = maxf(seconds, 0.05)
	_ult_player.play()
	var combat := _players.get("combat") as AudioStreamPlayer
	if combat != null and combat.playing:
		combat.volume_db = COMBAT_DUCK_DB


func stop_ult_theme() -> void:
	if _ult_player.playing:
		_ult_player.stop()
	_ult_left = 0.0
	_ult_key = ""
	var combat := _players.get("combat") as AudioStreamPlayer
	if combat != null and _current == "combat":
		combat.volume_db = THEME_VOLUME_DB


## Current looping theme: "menu" | "combat" | "victory" | "" (probes / HUD).
func current_theme() -> String:
	return _current


## True while a character ultimate theme is playing.
func is_ult_active() -> bool:
	return _ult_left > 0.0


## True when the theme's audio file exists in the project.
func has_track(theme: String) -> bool:
	if not TRACKS.has(theme):
		return false
	return ResourceLoader.exists(MUSIC_DIR + str(TRACKS[theme]))


## Clears cached streams (probes / hot reload).
func reset_cache() -> void:
	for k in _players.keys():
		var p := _players[k] as AudioStreamPlayer
		p.stop()
		p.stream = null
	_ult_player.stop()
	_ult_player.stream = null
	_current = ""
	_ult_left = 0.0
	_ult_key = ""
	_warned.clear()

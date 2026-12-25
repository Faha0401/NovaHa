extends Node
## Desktop self-updater (Windows app only; web builds and the editor are no-ops).
##
## Flow: check the GitHub "latest release" -> if it is newer than the running
## version, the title screen shows an UPDATE button -> download the release zip
## into user://update -> extract the new exe -> start a tiny .bat helper that
## waits for this process to exit, swaps the exe and launches the new one.

signal update_available(version: String)
signal status(text: String, progress: float)
signal update_prepared(version: String)
signal update_failed(reason: String)
signal up_to_date()

const REPO := "Faha0401/NovaHa"
const LATEST_API := "https://api.github.com/repos/Faha0401/NovaHa/releases/latest"
const RELEASE_PAGE := "https://github.com/Faha0401/NovaHa/releases/latest"
const ASSET_PREFIX := "NovaHa-v"
const ASSET_SUFFIX := "-win64.zip"
const HTTP_TIMEOUT := 15.0
const DOWNLOAD_TIMEOUT := 300.0

var _check_http: HTTPRequest = null
var _download_http: HTTPRequest = null
var _busy: bool = false
var _local_version: String = ""
var _remote_version: String = ""
var _remote_asset_name: String = ""
var _remote_asset_url: String = ""
var _zip_path: String = ""
var _new_exe_path: String = ""


func _ready() -> void:
	_local_version = current_version()
	_check_http = HTTPRequest.new()
	_check_http.timeout = HTTP_TIMEOUT
	_check_http.request_completed.connect(_on_check_completed)
	add_child(_check_http)
	_download_http = HTTPRequest.new()
	_download_http.timeout = DOWNLOAD_TIMEOUT
	_download_http.request_completed.connect(_on_download_completed)
	add_child(_download_http)


static func current_version() -> String:
	# The version lives in config/release.json (shipped inside the pck) so the
	# updater and the info panel always agree.
	if FileAccess.file_exists("res://config/release.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://config/release.json"))
		if parsed is Dictionary:
			var v := str((parsed as Dictionary).get("version", "")).strip_edges()
			if v != "":
				return v
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


## "v2.1.0" / "2.1.0-beta" -> "2.1.0" (numeric pre-release suffix dropped).
static func normalize_version(raw: String) -> String:
	var v := raw.strip_edges()
	if v.begins_with("v") or v.begins_with("V"):
		v = v.substr(1)
	var dash := v.find("-")
	if dash >= 0:
		v = v.substr(0, dash)
	return v


static func version_parts(raw: String) -> Array:
	var out: Array = []
	for p in normalize_version(raw).split("."):
		out.append(int(p) if p.is_valid_int() else 0)
	return out


static func is_newer(remote: String, local: String) -> bool:
	var a := version_parts(remote)
	var b := version_parts(local)
	var n: int = maxi(a.size(), b.size())
	for i in range(n):
		var x: int = int(a[i]) if i < a.size() else 0
		var y: int = int(b[i]) if i < b.size() else 0
		if x > y:
			return true
		if x < y:
			return false
	return false


## Parse the GitHub "latest release" JSON. Returns {} when no usable zip asset
## exists, otherwise {version, asset_name, asset_url}.
static func parse_release_json(text: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {}
	var parsed: Variant = parser.data
	if not (parsed is Dictionary):
		return {}
	var rel: Dictionary = parsed as Dictionary
	var version := normalize_version(str(rel.get("tag_name", "")))
	if version == "":
		return {}
	var assets: Variant = rel.get("assets", [])
	if not (assets is Array):
		return {}
	for a in (assets as Array):
		if not (a is Dictionary):
			continue
		var asset: Dictionary = a as Dictionary
		var name := str(asset.get("name", ""))
		var url := str(asset.get("browser_download_url", ""))
		if name == (ASSET_PREFIX + version + ASSET_SUFFIX) and url != "":
			return {"version": version, "asset_name": name, "asset_url": url}
	return {}


## Safe extraction (zip-slip guarded). Returns true when at least one file was
## written; the caller looks for "NovaHa.exe" itself.
static func extract_zip(zip_path: String, out_dir: String) -> bool:
	if not FileAccess.file_exists(zip_path):
		return false
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return false
	DirAccess.make_dir_recursive_absolute(out_dir)
	var wrote := false
	for entry in reader.get_files():
		var rel := str(entry).replace("\\", "/")
		if rel == "" or rel.ends_with("/"):
			continue
		if rel.begins_with("/") or rel.contains("..") or rel.contains(":"):
			continue
		var data := reader.read_file(entry)
		if data == null:
			continue
		var target := out_dir.path_join(rel)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var f := FileAccess.open(target, FileAccess.WRITE)
		if f == null:
			continue
		f.store_buffer(data)
		f.close()
		wrote = true
	reader.close()
	return wrote


## Batch helper: waits for the old exe to exit, retries the swap while the
## exe file is still locked by the OS, starts the new exe from the original
## folder, cleans up and deletes itself. Every step is appended to
## %TEMP%\\novaha_update.log so a failed update can be diagnosed afterwards.
static func build_apply_script(exe_path: String, new_exe_path: String, run_dir: String) -> String:
	var exe_name := exe_path.get_file()
	var lines: Array = [
		"@echo off",
		"setlocal",
		"set \"TARGET=" + exe_path + "\"",
		"set \"NEW=" + new_exe_path + "\"",
		"set \"RUN=" + run_dir + "\"",
		"set \"LOG=%TEMP%\\novaha_update.log\"",
		"echo [%DATE% %TIME%] helper started >> \"%LOG%\"",
		"set N=0",
		":waitproc",
		"tasklist /FI \"IMAGENAME eq " + exe_name + "\" 2>nul | find /I \"" + exe_name + "\" >nul",
		"if errorlevel 1 goto tryswap",
		"set /a N=%N%+1",
		"if %N% geq 30 goto tryswap",
		"ping -n 2 127.0.0.1 >nul",
		"goto waitproc",
		":tryswap",
		"echo [%TIME%] old process gone after %N% checks >> \"%LOG%\"",
		"set N=0",
		":swaploop",
		"move /Y \"%TARGET%\" \"%TARGET%.old\" >nul 2>nul",
		"if not errorlevel 1 goto copynew",
		"set /a N=%N%+1",
		"if %N% geq 30 goto done",
		"ping -n 2 127.0.0.1 >nul",
		"goto swaploop",
		":copynew",
		"echo [%TIME%] moved old exe (try %N%) >> \"%LOG%\"",
		"set N=0",
		":copyloop",
		"copy /Y \"%NEW%\" \"%TARGET%\" >nul 2>nul",
		"if not errorlevel 1 goto startnew",
		"set /a N=%N%+1",
		"if %N% geq 30 goto restore",
		"ping -n 2 127.0.0.1 >nul",
		"goto copyloop",
		":startnew",
		"echo [%TIME%] copied new exe >> \"%LOG%\"",
		"start \"\" /D \"%RUN%\" \"%TARGET%\"",
		"ping -n 3 127.0.0.1 >nul",
		"del /F /Q \"%TARGET%.old\" >nul 2>nul",
		"del /F /Q \"%NEW%\" >nul 2>nul",
		"echo [%TIME%] done >> \"%LOG%\"",
		"goto done",
		":restore",
		"echo [%TIME%] copy failed; restoring old exe >> \"%LOG%\"",
		"move /Y \"%TARGET%.old\" \"%TARGET%\" >nul 2>nul",
		"goto done",
		":done",
		"del /F /Q \"%~f0\" >nul 2>nul",
		"",
	]
	return "\r\n".join(lines)


static func exe_dir_writable(exe_path: String) -> bool:
	var probe := exe_path.get_base_dir().path_join(".novaha_update_probe")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


func check_for_update() -> void:
	if _busy or OS.has_feature("web") or OS.has_feature("editor"):
		return
	_busy = true
	status.emit("CHECKING FOR UPDATES...", -1.0)
	var err := _check_http.request(LATEST_API, ["Accept: application/vnd.github+json", "User-Agent: NovaHa-Updater"])
	if err != OK:
		_busy = false
		update_failed.emit("could not start update check")
		up_to_date.emit()


## Entry point for the title button: download when a release is known, else re-check.
func start() -> void:
	if _remote_asset_url != "":
		download_and_prepare()
	else:
		check_for_update()


func has_update() -> bool:
	return _remote_version != "" and is_newer(_remote_version, _local_version)


func remote_version() -> String:
	return _remote_version


func _on_check_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		update_failed.emit("update check failed (http %d)" % response_code)
		up_to_date.emit()
		return
	var info := parse_release_json(body.get_string_from_utf8())
	if info.is_empty():
		update_failed.emit("no Windows download found in the latest release")
		up_to_date.emit()
		return
	_remote_version = str(info.get("version", ""))
	_remote_asset_name = str(info.get("asset_name", ""))
	_remote_asset_url = str(info.get("asset_url", ""))
	if is_newer(_remote_version, _local_version):
		update_available.emit(_remote_version)
	else:
		up_to_date.emit()


func download_and_prepare() -> void:
	if _busy or _remote_asset_url == "":
		return
	if OS.has_feature("editor"):
		update_failed.emit("in-app update is available in the exported Windows app only")
		return
	_busy = true
	status.emit("DOWNLOADING UPDATE...", 0.0)
	var base := "user://update"
	DirAccess.make_dir_recursive_absolute(base)
	_zip_path = base.path_join(_remote_asset_name)
	var err := _download_http.request(_remote_asset_url, ["User-Agent: NovaHa-Updater"])
	if err != OK:
		_busy = false
		update_failed.emit("could not start download")
		return
	var size := -1
	while _busy and _download_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		var got := _download_http.get_downloaded_bytes()
		var total := _download_http.get_body_size()
		if total > 0:
			size = total
			status.emit("DOWNLOADING UPDATE...", clampf(float(got) / float(total), 0.0, 1.0))
		else:
			status.emit("DOWNLOADING UPDATE...", -1.0)
		await get_tree().process_frame


func _on_download_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200 or body.is_empty():
		update_failed.emit("download failed (http %d)" % response_code)
		return
	status.emit("INSTALLING UPDATE...", -1.0)
	var f := FileAccess.open(_zip_path, FileAccess.WRITE)
	if f == null:
		update_failed.emit("could not save the update file")
		return
	f.store_buffer(body)
	f.close()
	var out_dir := "user://update/app"
	_clean_dir(out_dir)
	if not extract_zip(_zip_path, out_dir):
		update_failed.emit("could not extract the update")
		return
	_new_exe_path = _find_new_exe(out_dir)
	if _new_exe_path == "":
		update_failed.emit("the update file did not contain NovaHa.exe")
		return
	update_prepared.emit(_remote_version)


static func _clean_dir(dir_path: String) -> void:
	if not DirAccess.dir_exists_absolute(dir_path):
		return
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for n in d.get_files():
		DirAccess.remove_absolute(dir_path.path_join(n))
	for sub in d.get_directories():
		_clean_dir(dir_path.path_join(sub))
	DirAccess.remove_absolute(dir_path)


static func _find_new_exe(dir_path: String) -> String:
	var target := "NovaHa.exe"
	var d := DirAccess.open(dir_path)
	if d == null:
		return ""
	if d.file_exists(target):
		return ProjectSettings.globalize_path(dir_path.path_join(target))
	for sub in d.get_directories():
		var found := _find_new_exe(dir_path.path_join(sub))
		if found != "":
			return found
	return ""


## Swap the exe through the .bat helper and quit. Returns false (and reports
## why) when the running exe's folder is not writable.
func apply_and_quit() -> bool:
	if _new_exe_path == "" or not FileAccess.file_exists(_new_exe_path):
		update_failed.emit("no prepared update")
		return false
	var exe_path := OS.get_executable_path()
	if not OS.has_feature("windows") or exe_path == "":
		update_failed.emit("in-app update needs the Windows app")
		return false
	if not exe_dir_writable(exe_path):
		update_failed.emit("the app folder is read-only - download the new version from GitHub")
		OS.shell_open(RELEASE_PAGE)
		return false
	var script_path := ProjectSettings.globalize_path("user://update/apply_update.bat")
	var f := FileAccess.open(script_path, FileAccess.WRITE)
	if f == null:
		update_failed.emit("could not write the update helper")
		return false
	f.store_string(build_apply_script(exe_path, _new_exe_path, exe_path.get_base_dir()))
	f.close()
	status.emit("RESTARTING...", 1.0)
	var cmd_path := "cmd.exe"
	var sysroot := OS.get_environment("SystemRoot")
	if sysroot != "":
		var full := sysroot.path_join("System32").path_join("cmd.exe")
		if FileAccess.file_exists(full):
			cmd_path = full
	var pid := OS.create_process(cmd_path, ["/C", script_path])
	if pid <= 0:
		# Fallback: let the shell try to run the helper (a console may flash).
		OS.shell_open(script_path)
		pid = OS.create_process(cmd_path, ["/C", script_path])
		if pid <= 0:
			update_failed.emit("could not start the update helper")
			return false
	get_tree().quit()
	return true

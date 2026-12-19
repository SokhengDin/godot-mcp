@tool
extends RefCounted
## Connects MCP apps that start a command (Claude Desktop) to this project: writes a
## "godot" entry into the app's MCP settings that runs the stdio relay with this Godot.
## The file is backed up once before the first change, and other entries are kept.

const ENTRY  := "godot"
const RELAY  := "res://addons/godot_mcp/relay/stdio_relay.gd"
const BACKUP := ".godot-mcp.bak"


## Claude Desktop's settings file on this system. GODOT_MCP_CLAUDE_CONFIG overrides it.
static func claude_config_path() -> String:
	var forced := OS.get_environment("GODOT_MCP_CLAUDE_CONFIG")
	if forced != "":
		return forced
	match OS.get_name():
		"macOS":
			return OS.get_environment("HOME").path_join("Library/Application Support/Claude/claude_desktop_config.json")
		"Windows":
			return OS.get_environment("APPDATA").path_join("Claude/claude_desktop_config.json")
	var base := OS.get_environment("XDG_CONFIG_HOME")
	if base == "":
		base = OS.get_environment("HOME").path_join(".config")
	return base.path_join("Claude/claude_desktop_config.json")


## The command that starts the relay for this project.
static func entry(port: int, token: String) -> Dictionary:
	var args := [
		"--headless", "--no-header",
		"--path", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--script", RELAY,
		"--", "--port", str(port),
	]
	if token != "":
		args.append_array(["--token", token])
	return {"command": OS.get_executable_path(), "args": args}


static func _read(path: String):
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges() == "":
		return {}
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return null
	return json.data


## "connected" (this project), "other" (another project or Godot), "none", or "unreadable".
static func claude_state(port: int, token: String) -> String:
	var data = _read(claude_config_path())
	if data == null:
		return "unreadable"
	var servers = data.get("mcpServers", {})
	if not servers is Dictionary or not servers.has(ENTRY):
		return "none"
	var want := entry(port, token)
	var have  = servers[ENTRY]
	if have is Dictionary and str(have.get("command", "")) == want.command and have.get("args", []) == want.args:
		return "connected"
	return "other"


## Writes the entry. Returns "" when done, else the reason it could not.
static func connect_claude(port: int, token: String) -> String:
	var path := claude_config_path()
	var data  = _read(path)
	if data == null:
		return "%s is not valid JSON; fix or remove it first." % path

	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if FileAccess.file_exists(path) and not FileAccess.file_exists(path + BACKUP):
		DirAccess.copy_absolute(path, path + BACKUP)

	var servers = data.get("mcpServers", {})
	if not servers is Dictionary:
		servers = {}
	servers[ENTRY]      = entry(port, token)
	data["mcpServers"]  = servers

	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())]
	file.store_string(JSON.stringify(data, "  ", false) + "\n")
	file.close()
	return ""


## Removes the entry. Returns "" when done.
static func disconnect_claude() -> String:
	var path := claude_config_path()
	var data  = _read(path)
	if data == null:
		return "%s is not valid JSON." % path
	var servers = data.get("mcpServers", {})
	if not servers is Dictionary or not servers.has(ENTRY):
		return ""
	servers.erase(ENTRY)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "Cannot write %s" % path
	file.store_string(JSON.stringify(data, "  ", false) + "\n")
	file.close()
	return ""

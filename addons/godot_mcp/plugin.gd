@tool
extends EditorPlugin
## Godot MCP: an MCP server running inside the editor, for Claude and other agents.

const Server      := preload("core/http_server.gd")
const Mcp         := preload("core/mcp.gd")
const LogBuffer   := preload("core/log_buffer.gd")
const Debugger    := preload("core/debugger.gd")
const Dock        := preload("core/dock.gd")
const ArtWatch    := preload("core/art_watch.gd")

const TOOL_MODULES := [
	preload("tools/scene_tools.gd"),
	preload("tools/file_tools.gd"),
	preload("tools/script_tools.gd"),
	preload("tools/project_tools.gd"),
	preload("tools/run_tools.gd"),
	preload("tools/pixel_tools.gd"),
	preload("tools/code_tools.gd"),
	preload("tools/art_tools.gd"),
]

## Where the relay (relay/stdio_relay.gd) finds the tool list while the editor is closed.
const TOOLS_CACHE := "res://.godot/godot_mcp/tools.json"

const AUTOLOAD     := "McpRuntime"
const DEFAULT_PORT := 6550

var logs      : RefCounted
var mcp       : RefCounted
var server    : Node
var debugger  : EditorDebuggerPlugin
var dock      : Control
var art       : Node

var _logger   : Object
var _modules  : Array = []


func _enter_tree() -> void:
	logs = LogBuffer.new()
	if ClassDB.class_exists("Logger"):
		_logger = load(_dir() + "/core/editor_logger.gd").new(logs, "editor")
		OS.call("add_logger", _logger)

	debugger      = Debugger.new()
	debugger.logs = logs
	add_debugger_plugin(debugger)

	art        = ArtWatch.new()
	art.name   = "ArtWatch"
	art.plugin = self
	add_child(art)

	mcp        = Mcp.new()
	mcp.plugin = self
	for module_script in TOOL_MODULES:
		var module = module_script.new()
		module.register(mcp, self)
		_modules.append(module)

	_save_tool_list()

	server     = Server.new()
	server.mcp = mcp
	add_child(server)

	dock        = Dock.new()
	dock.name   = "MCP"
	dock.plugin = self
	add_control_to_dock(DOCK_SLOT_RIGHT_BL, dock)

	restart_server()


func _exit_tree() -> void:
	if art != null:
		art.queue_free()
	if server != null:
		server.stop()
		server.queue_free()
	if dock != null:
		remove_control_from_docks(dock)
		dock.queue_free()
	if debugger != null:
		remove_debugger_plugin(debugger)
	if _logger != null:
		OS.call("remove_logger", _logger)
	_modules.clear()


func _enable_plugin() -> void:
	if not ProjectSettings.has_setting("autoload/" + AUTOLOAD):
		add_autoload_singleton(AUTOLOAD, _dir() + "/runtime/runtime.gd")


func _disable_plugin() -> void:
	if ProjectSettings.has_setting("autoload/" + AUTOLOAD):
		remove_autoload_singleton(AUTOLOAD)


func _save_tool_list() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TOOLS_CACHE.get_base_dir()))
	var file := FileAccess.open(TOOLS_CACHE, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(mcp.tool_defs()))
		file.close()


func _dir() -> String:
	return get_script().resource_path.get_base_dir()


# Settings are kept per project in the editor's project metadata (.godot/, not committed).

func get_port() -> int:
	var env := OS.get_environment("GODOT_MCP_PORT")
	if env.is_valid_int():
		return int(env)
	return int(EditorInterface.get_editor_settings().get_project_metadata("godot_mcp", "port", DEFAULT_PORT))


func set_port(port: int) -> void:
	EditorInterface.get_editor_settings().set_project_metadata("godot_mcp", "port", port)


func get_token() -> String:
	return str(EditorInterface.get_editor_settings().get_project_metadata("godot_mcp", "token", ""))


func set_token(value: String) -> void:
	EditorInterface.get_editor_settings().set_project_metadata("godot_mcp", "token", value)


func restart_server() -> void:
	server.port  = get_port()
	server.token = get_token()
	if server.start() == OK:
		print_rich("[color=#7fd88f]Godot MCP[/color] listening on %s" % server.url())
	else:
		push_warning("Godot MCP: " + server.last_error)
	if dock != null:
		dock.refresh()

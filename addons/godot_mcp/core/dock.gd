@tool
extends VBoxContainer
## The "MCP" dock: server status, port, token, and connecting Claude Desktop and Claude Code.

const DesktopApps := preload("desktop_apps.gd")

var plugin

var _status_icon : TextureRect
var _status      : Label
var _port        : SpinBox
var _token       : LineEdit
var _activity    : Label
var _desktop     : Button
var _desktop_note: Label
var _art_note    : Label


func _ready() -> void:
	add_theme_constant_override("separation", 8)

	var status_row := HBoxContainer.new()
	_status_icon = TextureRect.new()
	_status_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode         = TextServer.AUTOWRAP_WORD_SMART
	status_row.add_child(_status_icon)
	status_row.add_child(_status)
	add_child(status_row)

	var port_row := HBoxContainer.new()
	var port_label := Label.new()
	port_label.text = "Port"
	_port = SpinBox.new()
	_port.min_value             = 1024
	_port.max_value             = 65535
	_port.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var apply := Button.new()
	apply.icon         = _icon("Reload")
	apply.tooltip_text = "Save the port and token, and restart the server"
	apply.pressed.connect(_apply)
	port_row.add_child(port_label)
	port_row.add_child(_port)
	port_row.add_child(apply)
	add_child(port_row)

	_token = LineEdit.new()
	_token.placeholder_text = "Bearer token (optional)"
	_token.secret           = true
	add_child(_token)

	_desktop = Button.new()
	_desktop.icon         = _icon("PluginScript")
	_desktop.tooltip_text = "Add this project to Claude Desktop's MCP settings (a backup of the file is kept)"
	_desktop.pressed.connect(_connect_desktop)
	add_child(_desktop)

	_desktop_note = Label.new()
	_desktop_note.modulate      = Color(1, 1, 1, 0.6)
	_desktop_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_desktop_note)

	var copy := Button.new()
	copy.text  = "Copy Claude Code command"
	copy.icon  = _icon("ActionCopy")
	copy.pressed.connect(_copy_command)
	add_child(copy)

	_art_note = Label.new()
	_art_note.modulate      = Color(1, 1, 1, 0.6)
	_art_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_art_note)

	_activity = Label.new()
	_activity.modulate      = Color(1, 1, 1, 0.6)
	_activity.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_activity)

	plugin.server.handled.connect(_on_handled)
	refresh()


func _icon(name: String) -> Texture2D:
	var theme := EditorInterface.get_editor_theme()
	return theme.get_icon(name, "EditorIcons") if theme != null and theme.has_icon(name, "EditorIcons") else null


func refresh() -> void:
	if _status == null:
		return
	_port.value  = plugin.get_port()
	_token.text  = plugin.get_token()
	if plugin.server.is_listening():
		_status_icon.texture = _icon("StatusSuccess")
		_status.text         = "Listening on " + plugin.server.url()
	else:
		_status_icon.texture = _icon("StatusError")
		_status.text         = plugin.server.last_error if plugin.server.last_error != "" else "Stopped"
	_activity.text = "%d tools ready" % plugin.mcp.tool_names().size()
	_refresh_desktop()
	refresh_art()


func _refresh_desktop() -> void:
	match DesktopApps.claude_state(plugin.get_port(), plugin.get_token()):
		"connected":
			_desktop.text      = "Claude Desktop: connected"
			_desktop_note.text = "Claude Desktop starts Godot MCP for this project. After connecting, quit and reopen Claude Desktop once."
		"other":
			_desktop.text      = "Connect Claude Desktop to this project"
			_desktop_note.text = "Claude Desktop is set up for another project or Godot; connecting switches it here."
		"unreadable":
			_desktop.text      = "Connect Claude Desktop"
			_desktop_note.text = "Claude Desktop's settings file is not valid JSON: " + DesktopApps.claude_config_path()
		_:
			_desktop.text      = "Connect Claude Desktop"
			_desktop_note.text = ""


func refresh_art() -> void:
	if _art_note == null or plugin.art == null:
		return
	var count : int = plugin.art.asset_count()
	_art_note.text = "Pixel Studio art: none yet in res://pixel_studio/" if count == 0 else "Pixel Studio art: %d in res://pixel_studio/, imported on arrival" % count


func _connect_desktop() -> void:
	var problem := DesktopApps.connect_claude(plugin.get_port(), plugin.get_token())
	_refresh_desktop()
	if problem != "":
		_desktop_note.text = problem
	else:
		_desktop_note.text = "Connected. Quit and reopen Claude Desktop, then its chats have the Godot tools (keep this editor open)."


func _apply() -> void:
	plugin.set_port(int(_port.value))
	plugin.set_token(_token.text.strip_edges())
	plugin.restart_server()


func _copy_command() -> void:
	var command := "claude mcp add --scope user --transport http godot %s" % plugin.server.url()
	if plugin.get_token() != "":
		command += " --header \"Authorization: Bearer %s\"" % plugin.get_token()
	DisplayServer.clipboard_set(command)
	_activity.text = "Copied: " + command


func _on_handled(summary: String) -> void:
	_activity.text = "%d calls, last: %s" % [plugin.mcp.calls, summary]

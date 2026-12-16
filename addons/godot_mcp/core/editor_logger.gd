extends Logger
## Copies editor output (prints, warnings, errors) into the MCP log buffer.
## Loaded only on Godot 4.5+, where the Logger class exists.

var buffer
var source : String


func _init(log_buffer, log_source := "editor") -> void:
	buffer = log_buffer
	source = log_source


func _log_message(message: String, error: bool) -> void:
	if message.strip_edges() == "":
		return
	buffer.add(source, "error" if error else "info", message)


func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var text  : String = rationale if rationale != "" else code
	var where : String = "%s:%d" % [file, line] if file != "" else function
	var kind  : String = "warning" if error_type == ERROR_TYPE_WARNING else "error"
	buffer.add(source, kind, "%s (%s)" % [text, where])

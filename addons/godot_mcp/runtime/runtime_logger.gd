extends Logger
## Game-side logger (Godot 4.5+): hands prints and errors to McpRuntime,
## which forwards them to the editor.

var runtime


func _init(owner_runtime) -> void:
	runtime = owner_runtime


func _log_message(message: String, error: bool) -> void:
	if message.strip_edges() != "":
		runtime.push_log("error" if error else "info", message)


func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var text  : String = rationale if rationale != "" else code
	var where : String = "%s:%d" % [file, line] if file != "" else function
	runtime.push_log("warning" if error_type == ERROR_TYPE_WARNING else "error", "%s (%s)" % [text, where])

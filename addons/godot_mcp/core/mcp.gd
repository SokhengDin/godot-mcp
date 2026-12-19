@tool
extends RefCounted
## MCP JSON-RPC dispatcher: initialize, ping, tools/list, tools/call.

const U       := preload("util.gd")
const VERSION := "0.2.0"
const PROTOCOL_VERSIONS := ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

const INSTRUCTIONS := """Godot MCP drives the open Godot editor.
- Node paths are relative to the edited scene's root: "." is the root, "Player/Sprite2D" a child.
- File paths use res://. Write scripts with fs_write or script_create; check them with script_check.
- Scene edits go through the editor's undo history (editor_undo), and are not on disk until scene_save.
- To test: game_run, then output_get for errors, game_screenshot to see it, game_input to play it.
- Unsure of a Godot API? Ask class_docs before writing code.
- Art from Pixel Studio lands in res://pixel_studio/<document>/ (link it there with Pixel Studio's godot_link tool). pixel_studio_assets lists it and waits for a drawing to arrive; instance <document>.tscn with node_add.
- C# (.cs) scripts: script_create writes the class, script_check builds the project with dotnet and lists the errors."""

var plugin
var last_summary := ""
var calls        := 0

var _tools  := {}
var _order  : Array = []


func add(name: String, description: String, properties: Dictionary, required: Array, handler: Callable, read_only := false) -> void:
	var schema := {"type": "object", "properties": properties}
	if not required.is_empty():
		schema["required"] = required
	_tools[name] = {
		"def": {
			"name"        : name,
			"description" : description,
			"inputSchema" : schema,
			"annotations" : {"readOnlyHint": read_only},
		},
		"fn": handler,
	}
	_order.append(name)


func tool_names() -> Array:
	return _order.duplicate()


## Every tool's definition, as tools/list sends them.
func tool_defs() -> Array:
	var defs := []
	for name in _order:
		defs.append(_tools[name].def)
	return defs


## Returns the JSON response text, or null when nothing must be sent back (notifications).
func handle_body(body: String):
	var json := JSON.new()
	if json.parse(body) != OK:
		return JSON.stringify(_error(null, -32700, "Parse error: " + json.get_error_message()))

	var data = json.data
	if data is Array:
		var outs := []
		for message in data:
			var reply = await _handle(message)
			if reply != null:
				outs.append(reply)
		return null if outs.is_empty() else _json(outs)

	var reply = await _handle(data)
	return null if reply == null else _json(reply)


## JSON.stringify leaves control characters such as ESC raw, which is invalid JSON.
static func _json(value) -> String:
	var text := JSON.stringify(value)
	for code in range(1, 32):
		var ch := char(code)
		if text.contains(ch):
			text = text.replace(ch, "\\u%04x" % code)
	return text


func _handle(message):
	if not message is Dictionary:
		return _error(null, -32600, "Invalid request")
	if not message.has("id") or not message.has("method"):
		return null  # a notification, or a response to us

	var id = message.id
	if id is float and id == floorf(id):
		id = int(id)
	var method : String     = str(message.method)
	var params : Dictionary = message.params if message.get("params") is Dictionary else {}

	match method:
		"initialize":
			var asked   : String = str(params.get("protocolVersion", PROTOCOL_VERSIONS[1]))
			var version : String = asked if asked in PROTOCOL_VERSIONS else PROTOCOL_VERSIONS[1]
			last_summary = "initialize"
			return _result(id, {
				"protocolVersion" : version,
				"capabilities"    : {"tools": {"listChanged": false}},
				"serverInfo"      : {"name": "godot-mcp", "title": "Godot MCP", "version": VERSION},
				"instructions"    : INSTRUCTIONS,
			})
		"ping":
			return _result(id, {})
		"tools/list":
			return _result(id, {"tools": tool_defs()})
		"tools/call":
			return _result(id, await _call(params))
		"resources/list":
			return _result(id, {"resources": []})
		"prompts/list":
			return _result(id, {"prompts": []})
	return _error(id, -32601, "Method not found: " + method)


func _call(params: Dictionary) -> Dictionary:
	var name : String = str(params.get("name", ""))
	var args          = params.get("arguments", {})
	if not args is Dictionary:
		args = {}

	calls       += 1
	last_summary = name
	if not _tools.has(name):
		return _text("Unknown tool: %s" % name, true)

	var log_mark : int = plugin.logs.last_seq()
	var result         = await _tools[name].fn.call(args)

	if result == null:
		# A GDScript runtime error aborts the handler and leaves null: show what the log caught.
		var lines := []
		for line in plugin.logs.query(20, "warning", "all", log_mark):
			lines.append(line.text)
		var detail := "\n".join(lines) if not lines.is_empty() else "No details were logged."
		return _text("The tool '%s' failed inside the editor.\n%s" % [name, detail], true)

	if U.is_err(result):
		return _text(str(result.__error), true)

	if result is Dictionary and result.has("__image"):
		var content := [{"type": "image", "data": result.__image, "mimeType": "image/png"}]
		if result.get("__text", "") != "":
			content.append({"type": "text", "text": str(result.__text)})
		return {"content": content, "isError": false}

	if result is String:
		return _text(result)
	return _text(JSON.stringify(U.to_json(result), "  ", false))


func _text(text: String, is_error := false) -> Dictionary:
	return {"content": [{"type": "text", "text": text}], "isError": is_error}


func _result(id, result) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "result": result}


func _error(id, code: int, message: String) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}}

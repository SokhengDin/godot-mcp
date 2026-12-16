extends Node
## McpRuntime autoload. Inside a game started from the editor it answers the
## editor's MCP requests (screenshots, input, tree, eval) and forwards logs.
## In an exported game, or one run without the debugger, it does nothing.

var _logs    : Array = []
var _mutex   := Mutex.new()
var _logger  : Object
var _active  := false


func _ready() -> void:
	if not EngineDebugger.is_active():
		set_process(false)
		return

	_active      = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	EngineDebugger.register_message_capture("mcp", _on_message)

	if ClassDB.class_exists("Logger"):
		_logger = load(get_script().resource_path.get_base_dir() + "/runtime_logger.gd").new(self)
		OS.call("add_logger", _logger)


func _exit_tree() -> void:
	if not _active:
		return
	_flush()
	EngineDebugger.unregister_message_capture("mcp")
	if _logger != null:
		OS.call("remove_logger", _logger)


func push_log(level: String, text: String) -> void:
	_mutex.lock()
	_logs.append([level, text])
	if _logs.size() > 500:
		_logs = _logs.slice(_logs.size() - 500)
	_mutex.unlock()


func _process(_delta: float) -> void:
	_flush()


func _flush() -> void:
	_mutex.lock()
	var batch := _logs
	_logs = []
	_mutex.unlock()
	if not batch.is_empty():
		EngineDebugger.send_message("mcp:log", [batch])


func _on_message(message: String, data: Array) -> bool:
	var command : String = message.trim_prefix("mcp:")
	var id      : int    = int(data[0]) if data.size() > 0 else 0
	_run(command, id, data.slice(1))
	return true


func _reply(id: int, value) -> void:
	EngineDebugger.send_message("mcp:reply", [id, value])


func _run(command: String, id: int, args: Array) -> void:
	match command:
		"screenshot":
			var image : Image = null
			if DisplayServer.get_name() != "headless":
				image = get_viewport().get_texture().get_image()
			if image == null or image.is_empty():
				_reply(id, {"error": "Nothing rendered (headless or minimised window)."})
			else:
				_reply(id, {"png": Marshalls.raw_to_base64(image.save_png_to_buffer())})

		"tree":
			var root : Node = get_tree().current_scene
			if root == null:
				_reply(id, {"error": "No current scene."})
			else:
				var lines := []
				_tree_lines(root, 0, int(args[0]) if args.size() > 0 else 8, lines)
				_reply(id, {"tree": "\n".join(lines)})

		"eval":
			_reply(id, _eval(str(args[0]) if args.size() > 0 else ""))

		"input":
			var spec : Dictionary = args[0] if args.size() > 0 and args[0] is Dictionary else {}
			_reply(id, await _send_input(spec))

		"pause":
			get_tree().paused = bool(args[0]) if args.size() > 0 else not get_tree().paused
			_reply(id, {"paused": get_tree().paused})

		_:
			_reply(id, {"error": "Unknown command: " + command})


func _tree_lines(node: Node, depth: int, max_depth: int, lines: Array) -> void:
	var text := "%s%s (%s)" % ["  ".repeat(depth), node.name, node.get_class()]
	if node is Node2D:
		text += " pos=%s" % [node.position]
	elif node is Node3D:
		text += " pos=%s" % [node.position]
	elif node is Control:
		text += " pos=%s size=%s" % [node.position, node.size]
	if node is CanvasItem and not node.visible:
		text += " hidden"
	lines.append(text)
	if depth >= max_depth:
		if node.get_child_count() > 0:
			lines.append("%s... %d children" % ["  ".repeat(depth + 1), node.get_child_count()])
		return
	for child in node.get_children():
		_tree_lines(child, depth + 1, max_depth, lines)


func _eval(code: String) -> Dictionary:
	var expression := Expression.new()
	var scene      : Node = get_tree().current_scene
	var names      := ["scene", "tree"]
	var values     := [scene, get_tree()]
	for singleton in ["Input", "Engine", "OS", "Time", "ProjectSettings", "InputMap", "DisplayServer", "AudioServer", "PhysicsServer2D", "RenderingServer"]:
		if Engine.has_singleton(singleton):
			names.append(singleton)
			values.append(Engine.get_singleton(singleton))
	for child in get_tree().root.get_children():
		if child != scene and not String(child.name) in names:
			names.append(String(child.name))  # autoloads
			values.append(child)
	if expression.parse(code, PackedStringArray(names)) != OK:
		return {"error": expression.get_error_text()}
	var value = expression.execute(values, scene, true)
	if expression.has_execute_failed():
		return {"error": expression.get_error_text()}
	return {"value": var_to_str(value) if typeof(value) != TYPE_OBJECT else str(value)}


func _send_input(spec: Dictionary) -> Dictionary:
	var hold_ms : int = int(spec.get("duration_ms", 100))

	if spec.has("action"):
		var action := StringName(str(spec.action))
		if not InputMap.has_action(action):
			return {"error": "No input action '%s'." % action}
		Input.action_press(action)
		await get_tree().create_timer(hold_ms / 1000.0, true, false, true).timeout
		Input.action_release(action)
		return {"ok": "pressed %s for %d ms" % [action, hold_ms]}

	if spec.has("key"):
		var keycode : Key = OS.find_keycode_from_string(str(spec.key))
		if keycode == KEY_NONE:
			return {"error": "Unknown key '%s'." % spec.key}
		var event := InputEventKey.new()
		event.keycode          = keycode
		event.physical_keycode = keycode
		event.pressed          = true
		Input.parse_input_event(event)
		await get_tree().create_timer(hold_ms / 1000.0, true, false, true).timeout
		var release : InputEventKey = event.duplicate()
		release.pressed = false
		Input.parse_input_event(release)
		return {"ok": "pressed key %s for %d ms" % [spec.key, hold_ms]}

	if spec.has("click"):
		var point  : Vector2 = Vector2(float(spec.click[0]), float(spec.click[1]))
		var button : int     = MOUSE_BUTTON_RIGHT if str(spec.get("button", "left")) == "right" else MOUSE_BUTTON_LEFT
		var motion := InputEventMouseMotion.new()
		motion.position = point
		Input.parse_input_event(motion)
		var press := InputEventMouseButton.new()
		press.position    = point
		press.button_index = button
		press.pressed     = true
		Input.parse_input_event(press)
		await get_tree().create_timer(hold_ms / 1000.0, true, false, true).timeout
		var release : InputEventMouseButton = press.duplicate()
		release.pressed = false
		Input.parse_input_event(release)
		return {"ok": "clicked %s" % [point]}

	return {"error": "Give one of: action, key or click."}

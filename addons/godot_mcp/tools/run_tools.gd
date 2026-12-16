@tool
extends RefCounted
## Run and debug: play/stop, logs, screenshots, and driving the running game.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("game_run",
		"Run the game from the editor. Then read errors with output_get and look at it with game_screenshot.",
		{
			"scene" : U.s("\"main\" (default), \"current\" (the edited scene) or a res:// scene path."),
			"wait"  : U.n("Seconds to wait before returning the first logs (default 2)."),
		}, [], game_run)

	m.add("game_stop",
		"Stop the running game.",
		{}, [], game_stop)

	m.add("game_status",
		"Is the game running, which scene, and is it connected for game_* tools.",
		{}, [], game_status, true)

	m.add("output_get",
		"Read the log: prints, warnings and errors from the editor and the running game (newest last).",
		{
			"lines"  : U.i("How many lines (default 80)."),
			"level"  : U.e("Filter by level (default all).", ["all", "warning", "error"]),
			"source" : U.e("Editor, game or both (default all).", ["all", "editor", "game"]),
			"since"  : U.i("Only lines after this sequence number (each line shows its number)."),
		}, [], output_get, true)

	m.add("output_clear",
		"Clear the MCP log buffer.",
		{}, [], output_clear)

	m.add("editor_screenshot",
		"Screenshot of the editor: the 2D or 3D viewport, or the whole editor window.",
		{"view": U.e("What to capture (default 2d).", ["2d", "3d", "editor"])}, [], editor_screenshot, true)

	m.add("game_screenshot",
		"Screenshot of the running game.",
		{}, [], game_screenshot, true)

	m.add("game_input",
		"Send input to the running game: press an action, a key, or click at a position (game viewport pixels).",
		{
			"action"      : U.s("Input action name, e.g. jump."),
			"key"         : U.s("Key name, e.g. Space, A, Left."),
			"click"       : U.a("[x, y] to click.", {"type": "number"}),
			"button"      : U.e("Mouse button for click.", ["left", "right"]),
			"duration_ms" : U.i("How long to hold (default 100)."),
		}, [], game_input)

	m.add("game_tree",
		"The live node tree of the running game, with positions.",
		{"max_depth": U.i("Depth (default 8).")}, [], game_tree, true)

	m.add("game_eval",
		"Evaluate a GDScript expression inside the running game. 'scene' is the current scene, 'tree' the SceneTree. E.g. scene.get_node(\"Player\").position",
		{"expression": U.s("Expression.")}, ["expression"], game_eval)

	m.add("game_pause",
		"Pause or resume the running game (SceneTree.paused).",
		{"paused": U.b("true to pause, false to resume.")}, ["paused"], game_pause)


func game_run(args: Dictionary):
	var scene := str(args.get("scene", "main"))
	if EditorInterface.is_playing_scene():
		EditorInterface.stop_playing_scene()
		await p.get_tree().create_timer(0.5).timeout

	var mark : int = p.logs.last_seq()
	match scene:
		"main", "":
			var main := str(ProjectSettings.get_setting("application/run/main_scene", ""))
			if main == "":
				return U.err("No main scene is set. Set application/run/main_scene with project_settings, or use scene: \"current\".")
			EditorInterface.play_main_scene()
		"current":
			if U.root() == null:
				return U.no_scene()
			EditorInterface.play_current_scene()
		_:
			var path := U.res_path(scene)
			if not ResourceLoader.exists(path):
				return U.err("No scene at " + path)
			EditorInterface.play_custom_scene(path)

	await p.get_tree().create_timer(clampf(float(args.get("wait", 2.0)), 0.2, 30.0)).timeout
	var lines := []
	for line in p.logs.query(40, "all", "all", mark):
		lines.append("[%s %s] %s" % [line.source, line.level, line.text])
	return {
		"playing"   : EditorInterface.is_playing_scene(),
		"scene"     : EditorInterface.get_playing_scene(),
		"connected" : p.debugger.active_session() != null,
		"log"       : lines,
	}


func game_stop(_args: Dictionary):
	if not EditorInterface.is_playing_scene():
		return "The game is not running."
	EditorInterface.stop_playing_scene()
	return "Stopped."


func game_status(_args: Dictionary):
	return {
		"playing"   : EditorInterface.is_playing_scene(),
		"scene"     : EditorInterface.get_playing_scene() if EditorInterface.is_playing_scene() else null,
		"connected" : p.debugger.active_session() != null,
	}


func output_get(args: Dictionary):
	var lines : Array = p.logs.query(int(args.get("lines", 80)), str(args.get("level", "all")), str(args.get("source", "all")), int(args.get("since", 0)))
	if lines.is_empty():
		if not ClassDB.class_exists("Logger"):
			return _panel_text(int(args.get("lines", 80)))
		return "(no log lines)"
	var out := []
	for line in lines:
		out.append("#%d [%s %s] %s" % [line.seq, line.source, line.level, line.text])
	return "\n".join(out)


## Fallback for Godot < 4.5 (no Logger class): read the Output panel's text.
func _panel_text(count: int) -> String:
	var logs := EditorInterface.get_base_control().find_children("*", "EditorLog", true, false)
	if logs.is_empty():
		return "(no log available)"
	var labels := logs[0].find_children("*", "RichTextLabel", true, false)
	if labels.is_empty():
		return "(no log available)"
	var lines : PackedStringArray = labels[0].get_parsed_text().split("\n")
	return "\n".join(lines.slice(maxi(0, lines.size() - count)))


func output_clear(_args: Dictionary):
	p.logs.clear()
	return "Cleared."


func editor_screenshot(args: Dictionary):
	var view     := str(args.get("view", "2d"))
	var viewport : Viewport
	match view:
		"3d":     viewport = EditorInterface.get_editor_viewport_3d(0)
		"editor": viewport = EditorInterface.get_base_control().get_viewport()
		_:        viewport = EditorInterface.get_editor_viewport_2d()
	if viewport == null:
		return U.err("No %s viewport." % view)
	if DisplayServer.get_name() == "headless":
		return U.err("The editor runs headless: there is nothing to capture.")
	return U.image_result(viewport.get_texture().get_image(), "Editor %s view" % view)


func game_screenshot(_args: Dictionary):
	var answer = await p.debugger.request("screenshot", [], 8.0)
	if U.is_err(answer):
		return answer
	if answer is Dictionary and answer.has("error"):
		return U.err(str(answer.error))
	var image := Image.new()
	if image.load_png_from_buffer(Marshalls.base64_to_raw(answer.png)) != OK:
		return U.err("The game sent an unreadable image.")
	return U.image_result(image, "Game %dx%d" % [image.get_width(), image.get_height()])


func _game(command: String, args: Array, timeout := 6.0):
	var answer = await p.debugger.request(command, args, timeout)
	if U.is_err(answer):
		return answer
	if answer is Dictionary and answer.has("error"):
		return U.err(str(answer.error))
	return answer


func game_input(args: Dictionary):
	var spec := {}
	for key in ["action", "key", "click", "button", "duration_ms"]:
		if args.has(key):
			spec[key] = args[key]
	var answer = await _game("input", [spec], 6.0 + float(args.get("duration_ms", 100)) / 1000.0)
	return answer if U.is_err(answer) else str(answer.ok)


func game_tree(args: Dictionary):
	var answer = await _game("tree", [int(args.get("max_depth", 8))])
	return answer if U.is_err(answer) else str(answer.tree)


func game_eval(args: Dictionary):
	var answer = await _game("eval", [str(args.get("expression", ""))])
	return answer if U.is_err(answer) else str(answer.value)


func game_pause(args: Dictionary):
	var answer = await _game("pause", [bool(args.get("paused", true))])
	return answer if U.is_err(answer) else ("Paused." if answer.paused else "Running.")

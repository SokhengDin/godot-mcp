@tool
extends EditorDebuggerPlugin
## Talks to the running game through the editor debugger ("mcp:*" messages),
## where the McpRuntime autoload answers.

signal reply(id: int, data)

var logs
var _next_id := 0


func _has_capture(prefix: String) -> bool:
	return prefix == "mcp"


func _capture(message: String, data: Array, _session_id: int) -> bool:
	match message:
		"mcp:reply":
			reply.emit(int(data[0]), data[1] if data.size() > 1 else null)
			return true
		"mcp:log":
			if logs != null and data.size() > 0:
				logs.add_many("game", data[0])
			return true
	return false


func active_session() -> EditorDebuggerSession:
	for session in get_sessions():
		if session.is_active():
			return session
	return null


## Sends a command to the game and waits for its answer.
func request(command: String, args: Array = [], timeout_sec := 6.0):
	var session := active_session()
	if session == null:
		return {"__error": "The game is not running (or not connected to the debugger). Start it with game_run."}

	_next_id += 1
	var id    := _next_id
	var box   := {"done": false, "data": null}
	var on_reply := func(rid: int, data) -> void:
		if rid == id:
			box.done = true
			box.data = data
	reply.connect(on_reply)

	session.send_message("mcp:" + command, [id] + args)
	var tree     : SceneTree = Engine.get_main_loop()
	var deadline : int       = Time.get_ticks_msec() + int(timeout_sec * 1000)
	while not box.done and Time.get_ticks_msec() < deadline:
		await tree.process_frame

	reply.disconnect(on_reply)
	if not box.done:
		return {"__error": "The game did not answer within %.0f s. Is the McpRuntime autoload enabled?" % timeout_sec}
	return box.data

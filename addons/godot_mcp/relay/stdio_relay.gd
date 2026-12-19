extends SceneTree
## Stdio relay for MCP apps that start a command (Claude Desktop, ChatGPT desktop, Cursor):
## reads JSON-RPC messages from stdin, one per line, sends each to the editor's server
## (POST /mcp) and writes the answer to stdout. Run by Godot itself, so nothing else is
## needed:
##
##   godot --headless --no-header --path <project> --script res://addons/godot_mcp/relay/stdio_relay.gd -- --port 6550
##
## While the editor is closed it still answers initialize and tools/list (from the list
## the editor saved last), and each tool call says to open the editor.

const TOOLS_CACHE := "res://.godot/godot_mcp/tools.json"
const CONNECT_MS  := 1500
const CALL_MS     := 10 * 60 * 1000
const PROTOCOL    := "2025-06-18"

var host  := "127.0.0.1"
var port  := 6550
var token := ""


func _init() -> void:
	_read_args()
	var line := PackedByteArray()
	while true:
		var byte := OS.read_buffer_from_stdin(1)
		if byte.is_empty():
			break  # the app closed stdin: it is done with us
		if byte[0] == 10:
			_handle(line.get_string_from_utf8().strip_edges())
			line = PackedByteArray()
		else:
			line.append_array(byte)
	if not line.is_empty():
		_handle(line.get_string_from_utf8().strip_edges())
	quit()


func _read_args() -> void:
	var args := OS.get_cmdline_user_args()
	for idx in range(args.size() - 1):
		match args[idx]:
			"--port":
				if args[idx + 1].is_valid_int():
					port = int(args[idx + 1])
			"--host":
				host = args[idx + 1]
			"--token":
				token = args[idx + 1]
	var env := OS.get_environment("GODOT_MCP_PORT")
	if env.is_valid_int():
		port = int(env)
	if OS.get_environment("GODOT_MCP_TOKEN") != "":
		token = OS.get_environment("GODOT_MCP_TOKEN")


func _send(text: String) -> void:
	print(text)


func _handle(text: String) -> void:
	if text == "":
		return
	var reply = _post(text)
	if reply is String:
		if reply != "":
			_send(reply)
		return

	# The editor is not reachable: answer what we can by ourselves.
	var message = JSON.parse_string(text)
	if message is Array:
		var outs := []
		for item in message:
			var one = _offline(item, str(reply))
			if one != null:
				outs.append(one)
		if not outs.is_empty():
			_send(JSON.stringify(outs))
	else:
		var one = _offline(message, str(reply))
		if one != null:
			_send(JSON.stringify(one))


## The editor's answer as text ("" for 202 Accepted), or a Dictionary {offline: reason}.
func _post(body: String):
	var http  := HTTPClient.new()
	var error := http.connect_to_host(host, port)
	if error != OK:
		return {"offline": "cannot connect (%s)" % error_string(error)}

	var start := Time.get_ticks_msec()
	while http.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING]:
		http.poll()
		if Time.get_ticks_msec() - start > CONNECT_MS:
			return {"offline": "no answer on %s:%d" % [host, port]}
		OS.delay_msec(2)
	if http.get_status() != HTTPClient.STATUS_CONNECTED:
		return {"offline": "nothing listens on %s:%d" % [host, port]}

	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json, text/event-stream",
	])
	if token != "":
		headers.append("Authorization: Bearer " + token)
	if http.request(HTTPClient.METHOD_POST, "/mcp", headers, body) != OK:
		return {"offline": "the request could not be sent"}

	start = Time.get_ticks_msec()
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		if Time.get_ticks_msec() - start > CALL_MS:
			return {"offline": "the editor took too long to answer"}
		OS.delay_msec(1)

	if not http.has_response():
		return {"offline": "the editor closed the connection"}

	var code := http.get_response_code()
	var data := PackedByteArray()
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		if http.get_status() != HTTPClient.STATUS_BODY:
			break
		var chunk := http.read_response_body_chunk()
		if chunk.is_empty():
			OS.delay_msec(1)
		else:
			data.append_array(chunk)
	http.close()

	if code == 202:
		return ""
	var text := data.get_string_from_utf8()
	if code != 200:
		return {"offline": "the editor answered %d: %s" % [code, text]}
	return text


func _offline(message, reason: String):
	if not message is Dictionary or not message.has("id") or not message.has("method"):
		return null  # a notification: nobody waits for it

	var id = message.id
	if id is float and id == floorf(id):
		id = int(id)
	var where := "%s (port %d)" % [ProjectSettings.globalize_path("res://"), port]

	match str(message.method):
		"initialize":
			var params : Dictionary = message.get("params") if message.get("params") is Dictionary else {}
			return _result(id, {
				"protocolVersion" : str(params.get("protocolVersion", PROTOCOL)),
				"capabilities"    : {"tools": {"listChanged": false}},
				"serverInfo"      : {"name": "godot-mcp", "title": "Godot MCP", "version": "0.2.0"},
				"instructions"    : "Godot MCP drives the open Godot editor of %s. It is not open now: open the project in Godot, then use the tools." % where,
			})
		"ping":
			return _result(id, {})
		"tools/list":
			return _result(id, {"tools": _cached_tools()})
		"resources/list":
			return _result(id, {"resources": []})
		"prompts/list":
			return _result(id, {"prompts": []})
		"tools/call":
			return _result(id, {
				"content": [{"type": "text", "text": "The Godot editor is not open with %s, so this tool cannot run (%s). Open the project in Godot (the MCP dock shows Listening), then call the tool again." % [where, reason]}],
				"isError": true,
			})
	return {"jsonrpc": "2.0", "id": id, "error": {"code": -32603, "message": "The Godot editor is not open (%s)." % reason}}


func _cached_tools() -> Array:
	if not FileAccess.file_exists(TOOLS_CACHE):
		return []
	var data = JSON.parse_string(FileAccess.get_file_as_string(TOOLS_CACHE))
	return data if data is Array else []


func _result(id, result) -> Dictionary:
	return {"jsonrpc": "2.0", "id": id, "result": result}

@tool
extends Node
## A small HTTP/1.1 server for MCP's Streamable HTTP transport (JSON responses, no SSE).
## Listens on 127.0.0.1 only and serves POST /mcp.

signal handled(summary: String)

const MAX_HEADER := 32 * 1024
const MAX_BODY   := 64 * 1024 * 1024
const IDLE_MS    := 30000

var mcp          : RefCounted
var host         := "127.0.0.1"
var port         := 6550
var token        := ""
var last_error   := ""
var session_id   := ""

var _server      : TCPServer
var _clients     : Array = []


func start() -> Error:
	stop()
	_server    = TCPServer.new()
	session_id = "%x%x" % [Time.get_unix_time_from_system(), randi()]

	var result : Error = _server.listen(port, host)
	if result != OK:
		last_error = "Could not listen on %s:%d (%s). Is the port in use?" % [host, port, error_string(result)]
		_server    = null
		return result

	last_error = ""
	return OK


func stop() -> void:
	for client in _clients:
		client.peer.disconnect_from_host()
	_clients.clear()
	if _server != null:
		_server.stop()
		_server = null


func is_listening() -> bool:
	return _server != null and _server.is_listening()


func url() -> String:
	return "http://%s:%d/mcp" % [host, port]


func _exit_tree() -> void:
	stop()


func _process(_delta: float) -> void:
	if _server == null:
		return

	while _server.is_connection_available():
		var peer : StreamPeerTCP = _server.take_connection()
		_clients.append({"peer": peer, "buf": PackedByteArray(), "busy": false, "since": Time.get_ticks_msec()})

	for client in _clients.duplicate():
		var peer : StreamPeerTCP = client.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_clients.erase(client)
			continue
		if client.busy:
			continue

		var available : int = peer.get_available_bytes()
		if available > 0:
			var chunk : Array = peer.get_partial_data(available)
			if chunk[0] == OK:
				client.buf.append_array(chunk[1])

		var request = _parse(client.buf)
		if request == null:
			if Time.get_ticks_msec() - client.since > IDLE_MS:
				peer.disconnect_from_host()
				_clients.erase(client)
			continue

		client.busy = true
		if request.has("bad"):
			_reply(client, 400, "text/plain", request.bad)
		else:
			_serve(client, request)


func _parse(buf: PackedByteArray):
	var end   := -1
	var limit : int = mini(buf.size() - 3, MAX_HEADER)
	for idx in range(limit):
		if buf[idx] == 13 and buf[idx + 1] == 10 and buf[idx + 2] == 13 and buf[idx + 3] == 10:
			end = idx
			break

	if end < 0:
		return {"bad": "Header too large"} if buf.size() > MAX_HEADER else null

	var lines   : PackedStringArray = buf.slice(0, end).get_string_from_utf8().split("\r\n")
	var first   : PackedStringArray = lines[0].split(" ")
	if first.size() < 2:
		return {"bad": "Bad request line"}

	var headers := {}
	for idx in range(1, lines.size()):
		var colon : int = lines[idx].find(":")
		if colon > 0:
			headers[lines[idx].substr(0, colon).strip_edges().to_lower()] = lines[idx].substr(colon + 1).strip_edges()

	var length : int = int(headers.get("content-length", "0"))
	if length > MAX_BODY:
		return {"bad": "Body too large"}
	if buf.size() < end + 4 + length:
		return null

	return {
		"method"  : first[0].to_upper(),
		"path"    : first[1].split("?")[0],
		"headers" : headers,
		"body"    : buf.slice(end + 4, end + 4 + length).get_string_from_utf8(),
	}


func _serve(client: Dictionary, request: Dictionary) -> void:
	var headers : Dictionary = request.headers
	var origin  : String     = headers.get("origin", "")

	# Browsers send Origin; only local pages may talk to the editor (DNS rebinding guard).
	if origin != "" and not (origin.begins_with("http://localhost") or origin.begins_with("http://127.0.0.1") or origin.begins_with("https://localhost")):
		_reply(client, 403, "text/plain", "Forbidden origin")
		return

	if token != "" and headers.get("authorization", "") != "Bearer " + token:
		_reply(client, 401, "text/plain", "Missing or wrong bearer token")
		return

	if request.path != "/mcp" and request.path != "/":
		_reply(client, 404, "text/plain", "Not found. The MCP endpoint is /mcp")
		return

	match request.method:
		"POST":
			pass
		"OPTIONS":
			_reply(client, 204, "", "")
			return
		"DELETE":
			_reply(client, 200, "", "")
			return
		_:
			# No server-initiated stream: GET is not offered (allowed by the spec).
			_reply(client, 405, "text/plain", "Method not allowed")
			return

	var out = await mcp.handle_body(request.body)
	if out == null:
		_reply(client, 202, "", "")
	else:
		_reply(client, 200, "application/json", out)
	handled.emit(mcp.last_summary)


func _reply(client: Dictionary, code: int, content_type: String, body: String) -> void:
	var peer  : StreamPeerTCP   = client.peer
	var bytes : PackedByteArray = body.to_utf8_buffer()
	var head  := "HTTP/1.1 %d %s\r\n" % [code, _reason(code)]
	if content_type != "":
		head += "Content-Type: %s; charset=utf-8\r\n" % content_type
	head += "Content-Length: %d\r\n" % bytes.size()
	head += "Mcp-Session-Id: %s\r\n" % session_id
	head += "Access-Control-Allow-Origin: http://localhost\r\n"
	head += "Connection: close\r\n\r\n"

	if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		peer.put_data(head.to_utf8_buffer())
		if bytes.size() > 0:
			peer.put_data(bytes)
		peer.disconnect_from_host()
	_clients.erase(client)


func _reason(code: int) -> String:
	match code:
		200: return "OK"
		202: return "Accepted"
		204: return "No Content"
		400: return "Bad Request"
		401: return "Unauthorized"
		403: return "Forbidden"
		404: return "Not Found"
		405: return "Method Not Allowed"
	return "OK"

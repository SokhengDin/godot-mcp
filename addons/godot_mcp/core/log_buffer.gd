@tool
extends RefCounted
## Thread-safe ring buffer of log lines from the editor and the running game.

const MAX_LINES := 3000

var _lines  : Array = []
var _mutex  := Mutex.new()
var _seq    := 0
var _ansi   := RegEx.create_from_string("\\x1b\\[[0-9;]*[A-Za-z]")


func add(source: String, level: String, text: String) -> void:
	_mutex.lock()
	_seq += 1
	_lines.append({"seq": _seq, "source": source, "level": level, "text": _ansi.sub(text, "", true).strip_edges(false, true)})
	if _lines.size() > MAX_LINES:
		_lines = _lines.slice(_lines.size() - MAX_LINES)
	_mutex.unlock()


func add_many(source: String, entries: Array) -> void:
	for entry in entries:
		if entry is Array and entry.size() >= 2:
			add(source, str(entry[0]), str(entry[1]))


func last_seq() -> int:
	return _seq


## level: "all", "warning" (warnings and errors) or "error".
func query(limit := 100, level := "all", source := "all", since := 0) -> Array:
	_mutex.lock()
	var picked := []
	for line in _lines:
		if line.seq <= since:
			continue
		if source != "all" and line.source != source:
			continue
		if level == "error" and line.level != "error":
			continue
		if level == "warning" and line.level == "info":
			continue
		picked.append(line)
	_mutex.unlock()
	if picked.size() > limit:
		picked = picked.slice(picked.size() - limit)
	return picked


func clear() -> void:
	_mutex.lock()
	_lines.clear()
	_mutex.unlock()

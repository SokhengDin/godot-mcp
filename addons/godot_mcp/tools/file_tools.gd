@tool
extends RefCounted
## Project files: list, read, write (text and binary), search, move, delete.

const U := preload("../core/util.gd")

const TEXT_EXT    := ["gd", "gdshader", "gdshaderinc", "tscn", "tres", "cfg", "godot", "md", "txt", "json", "csv", "cs", "import", "yml", "yaml", "xml", "html", "svg", "ini", "gdextension"]
const IMPORT_EXT  := ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga", "wav", "ogg", "mp3", "ttf", "otf", "woff", "woff2", "glb", "gltf", "obj", "fbx", "blend", "exr", "hdr"]
const SKIP_DIRS   := [".godot", ".git", ".import"]

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("fs_list",
		"List files and folders in the project. Folders end with /.",
		{
			"dir"        : U.s("Folder (default res://)."),
			"recursive"  : U.b("Include sub-folders (default false)."),
			"extensions" : U.a("Only these extensions, e.g. [\"gd\", \"tscn\"].", {"type": "string"}),
		}, [], fs_list, true)

	m.add("fs_read",
		"Read a text file of the project. Lines are numbered.",
		{
			"path"   : U.s("res:// path."),
			"offset" : U.i("First line, from 1 (default 1)."),
			"limit"  : U.i("How many lines (default 2000)."),
		}, ["path"], fs_read, true)

	m.add("fs_write",
		"Write a text file (creates folders). An open script reloads in the editor. Use it for .gd, .gdshader, .tres, .json, .md and similar.",
		{
			"path"    : U.s("res:// path."),
			"content" : U.s("The whole file content."),
		}, ["path", "content"], fs_write)

	m.add("fs_edit",
		"Replace exact text in a file. old_text must occur once (or set all).",
		{
			"path"     : U.s("res:// path."),
			"old_text" : U.s("Exact text to replace."),
			"new_text" : U.s("Replacement."),
			"all"      : U.b("Replace every occurrence."),
		}, ["path", "old_text", "new_text"], fs_edit)

	m.add("fs_write_base64",
		"Write a binary file from base64 (a PNG sprite sheet, a sound) and import it.",
		{
			"path" : U.s("res:// path."),
			"data" : U.s("File bytes as base64."),
		}, ["path", "data"], fs_write_base64)

	m.add("fs_search",
		"Search text files of the project for a regular expression. Returns file:line: text.",
		{
			"pattern"    : U.s("Regular expression (or plain text)."),
			"dir"        : U.s("Folder (default res://)."),
			"extensions" : U.a("File extensions to search (default: gd, tscn, tres, gdshader, cfg, godot, json, md).", {"type": "string"}),
			"max"        : U.i("Most matches (default 200)."),
		}, ["pattern"], fs_search, true)

	m.add("fs_move",
		"Move or rename a file or folder; import files move with it.",
		{"from": U.s("res:// path."), "to": U.s("New res:// path.")}, ["from", "to"], fs_move)

	m.add("fs_delete",
		"Move a file or folder to the system trash.",
		{"path": U.s("res:// path.")}, ["path"], fs_delete)

	m.add("fs_mkdir",
		"Create a folder (and its parents).",
		{"path": U.s("res:// path.")}, ["path"], fs_mkdir)


func _path(args: Dictionary, key := "path"):
	var path := U.res_path(str(args.get(key, "")))
	if path == "" or path == "res://":
		return U.err("Give a res:// path inside the project.")
	return path


## Tells the editor about a changed file, importing it when needed.
func refresh(path: String) -> void:
	var efs := EditorInterface.get_resource_filesystem()
	efs.update_file(path)
	if path.get_extension().to_lower() in IMPORT_EXT:
		efs.reimport_files(PackedStringArray([path]))

	if path.get_extension() in ["gd", "gdshader", "tres", "tscn"] and ResourceLoader.has_cached(path):
		var res : Resource = load(path)
		if res is Script:
			res.source_code = FileAccess.get_file_as_string(path)
			res.reload(true)
		elif res != null and not res is PackedScene:
			res.take_over_path(path)


func _walk(dir: String, recursive: bool, extensions: Array, out: Array, limit := 5000) -> void:
	var access := DirAccess.open(dir)
	if access == null:
		return
	access.include_hidden = false
	var base := dir if dir.ends_with("/") else dir + "/"
	for sub in access.get_directories():
		if sub in SKIP_DIRS or out.size() >= limit:
			continue
		if extensions.is_empty():
			out.append(base + sub + "/")
		if recursive:
			_walk(base + sub, true, extensions, out, limit)
	for file in access.get_files():
		if out.size() >= limit:
			return
		if file.ends_with(".import") or file.ends_with(".uid"):
			continue
		if extensions.is_empty() or file.get_extension().to_lower() in extensions:
			out.append(base + file)


func fs_list(args: Dictionary):
	var dir := U.res_path(str(args.get("dir", "res://")))
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return U.err("No folder at '%s'." % args.get("dir", ""))
	var extensions := []
	for ext in args.get("extensions", []):
		extensions.append(str(ext).trim_prefix(".").to_lower())
	var out := []
	_walk(dir, bool(args.get("recursive", false)), extensions, out)
	if out.is_empty():
		return "(empty)"
	return "\n".join(out)


func fs_read(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	if not FileAccess.file_exists(path):
		return U.err("No file at " + path)
	if path.get_extension().to_lower() in IMPORT_EXT and path.get_extension() != "svg":
		var size := FileAccess.get_file_as_bytes(path).size()
		var info := "%s is binary (%d bytes)." % [path, size]
		if ResourceLoader.exists(path) and load(path) is Texture2D:
			var texture : Texture2D = load(path)
			info += " Texture %dx%d." % [texture.get_width(), texture.get_height()]
		return info

	var text   := FileAccess.get_file_as_string(path)
	var lines  : PackedStringArray = text.split("\n")
	var offset : int = maxi(1, int(args.get("offset", 1)))
	var limit  : int = maxi(1, int(args.get("limit", 2000)))
	var out    := []
	var width  : int = str(mini(lines.size(), offset + limit - 1)).length()
	for idx in range(offset - 1, mini(lines.size(), offset - 1 + limit)):
		out.append("%s\t%s" % [str(idx + 1).lpad(width), lines[idx]])
	if offset - 1 + limit < lines.size():
		out.append("... %d more lines (use offset)" % (lines.size() - (offset - 1 + limit)))
	return "\n".join(out)


func fs_write(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	U.ensure_dir(path)
	var existed := FileAccess.file_exists(path)
	var file    := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return U.err("Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())])
	file.store_string(str(args.get("content", "")))
	file.close()
	refresh(path)
	return "%s %s (%d bytes)" % ["Updated" if existed else "Created", path, str(args.get("content", "")).to_utf8_buffer().size()]


func fs_edit(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	if not FileAccess.file_exists(path):
		return U.err("No file at " + path)
	var text     := FileAccess.get_file_as_string(path)
	var old_text := str(args.get("old_text", ""))
	if old_text == "":
		return U.err("old_text is empty.")
	var count := text.count(old_text)
	if count == 0:
		return U.err("old_text was not found in %s. Read the file first; spaces and tabs must match." % path)
	if count > 1 and not bool(args.get("all", false)):
		return U.err("old_text occurs %d times; add context to make it unique, or set all." % count)
	text = text.replace(old_text, str(args.get("new_text", "")))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	refresh(path)
	return "Edited %s (%d replacement%s)" % [path, count, "" if count == 1 else "s"]


func fs_write_base64(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	var data := str(args.get("data", ""))
	if data.begins_with("data:"):
		data = data.substr(data.find(",") + 1)
	var bytes := Marshalls.base64_to_raw(data)
	if bytes.is_empty():
		return U.err("data is not valid base64.")
	U.ensure_dir(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return U.err("Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())])
	file.store_buffer(bytes)
	file.close()
	refresh(path)
	return "Wrote %s (%d bytes)" % [path, bytes.size()]


func fs_search(args: Dictionary):
	var dir := U.res_path(str(args.get("dir", "res://")))
	var regex := RegEx.new()
	var pattern := str(args.get("pattern", ""))
	if regex.compile(pattern, false) != OK:
		var escaped := ""
		for ch in pattern:
			escaped += ("\\" + ch) if ch in "\\^$.|?*+()[]{}" else ch
		regex.compile(escaped)
	var extensions : Array = args.get("extensions", ["gd", "tscn", "tres", "gdshader", "cfg", "godot", "json", "md"])
	var files := []
	_walk(dir, true, extensions, files)
	var limit := int(args.get("max", 200))
	var out   := []
	for path in files:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for idx in range(lines.size()):
			if regex.search(lines[idx]) != null:
				out.append("%s:%d: %s" % [path, idx + 1, lines[idx].strip_edges().substr(0, 200)])
				if out.size() >= limit:
					out.append("... stopped at %d matches" % limit)
					return "\n".join(out)
	return "\n".join(out) if not out.is_empty() else "No matches."


func fs_move(args: Dictionary):
	var source = _path(args, "from")
	if U.is_err(source):
		return source
	var target = _path(args, "to")
	if U.is_err(target):
		return target
	if not FileAccess.file_exists(source) and not DirAccess.dir_exists_absolute(source):
		return U.err("Nothing at " + source)
	U.ensure_dir(target)
	var result := DirAccess.rename_absolute(source, target)
	if result != OK:
		return U.err("Move failed: " + error_string(result))
	for extra in [".import", ".uid"]:
		if FileAccess.file_exists(source + extra):
			DirAccess.rename_absolute(source + extra, target + extra)
	EditorInterface.get_resource_filesystem().scan()
	return "Moved %s -> %s" % [source, target]


func fs_delete(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	if not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		return U.err("Nothing at " + path)
	var result := OS.move_to_trash(ProjectSettings.globalize_path(path))
	if result != OK:
		result = DirAccess.remove_absolute(path) if FileAccess.file_exists(path) else result
	if result != OK:
		return U.err("Delete failed: " + error_string(result))
	for extra in [".import", ".uid"]:
		if FileAccess.file_exists(path + extra):
			DirAccess.remove_absolute(path + extra)
	EditorInterface.get_resource_filesystem().scan()
	return "Deleted " + path


func fs_mkdir(args: Dictionary):
	var path = _path(args)
	if U.is_err(path):
		return path
	var result := DirAccess.make_dir_recursive_absolute(path)
	if result != OK:
		return U.err("mkdir failed: " + error_string(result))
	EditorInterface.get_resource_filesystem().scan()
	return "Created " + path

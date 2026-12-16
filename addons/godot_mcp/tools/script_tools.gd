@tool
extends RefCounted
## GDScript files: create, check for errors, attach to nodes, open in the editor.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("script_create",
		"Create a GDScript file. Without content it writes a small template. Can attach it to a node right away.",
		{
			"path"       : U.s("res:// path ending in .gd."),
			"extends"    : U.s("Base class (default Node)."),
			"class_name" : U.s("Optional global class_name."),
			"content"    : U.s("Full source; overrides the template."),
			"attach_to"  : U.s("Node path in the edited scene to attach it to."),
		}, ["path"], script_create)

	m.add("script_check",
		"Compile a GDScript file (or given source) and report parse and type errors with line numbers, without running it.",
		{
			"path"    : U.s("res:// path of a .gd file."),
			"content" : U.s("Source to check instead of a file."),
		}, [], script_check, true)

	m.add("script_check_all",
		"Compile every .gd file in the project (or a folder) and list the ones with errors.",
		{"dir": U.s("Folder (default res://).")}, [], script_check_all, true)

	m.add("script_attach",
		"Attach a script to a node of the edited scene (null to detach).",
		{
			"node"   : U.s("Node path."),
			"script" : U.s("res:// path of the script, or empty to detach."),
		}, ["node"], script_attach)

	m.add("script_open",
		"Open a script in the editor's script tab, at a line.",
		{"path": U.s("res:// path."), "line": U.i("Line number.")}, ["path"], script_open)


func _template(base: String, klass: String) -> String:
	var lines := []
	if klass != "":
		lines.append("class_name " + klass)
	lines.append("extends " + base)
	lines.append("")
	lines.append("")
	if ClassDB.is_parent_class(base, "Node") or not ClassDB.class_exists(base):
		lines.append("func _ready() -> void:")
		lines.append("\tpass")
		lines.append("")
	return "\n".join(lines)


## Compiles source and returns {ok, errors}. Errors come from the editor log.
func compile(source: String, path_hint := "") -> Dictionary:
	# A copy that kept its class_name would clash with the real global class: blank it
	# out (same line count, so line numbers still match).
	var regex := RegEx.create_from_string("(?m)^class_name\\s+\\w+")
	var script := GDScript.new()
	script.source_code = regex.sub(source, "", true)
	var mark   : int = p.logs.last_seq()
	var result : int = script.reload()
	var errors := []
	var where := RegEx.create_from_string("\\((?:gdscript://|res://<unknown>)[^:()]*:(\\d+)\\)")
	for line in p.logs.query(50, "warning", "editor", mark):
		var text : String = where.sub(line.text, "(line $1)")
		if not text in errors:
			errors.append(text)
	if result != OK and errors.is_empty():
		errors.append("Compile failed (%s). Details are in the Output panel; Godot 4.5+ shows them here." % error_string(result))
	return {"ok": result == OK, "errors": errors}


func script_create(args: Dictionary):
	var path := U.res_path(str(args.get("path", "")))
	if path == "":
		return U.err("Give a res:// path.")
	if path.get_extension() != "gd":
		path += ".gd"

	var base    := str(args.get("extends", "Node"))
	var source  := str(args.get("content", "")) if args.has("content") else _template(base, str(args.get("class_name", "")))
	var checked := compile(source, path)

	U.ensure_dir(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return U.err("Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())])
	file.store_string(source)
	file.close()
	EditorInterface.get_resource_filesystem().update_file(path)

	var out := {"created": path, "compiles": checked.ok}
	if not checked.ok:
		out["errors"] = checked.errors

	if args.has("attach_to") and str(args.attach_to) != "":
		out["attached"] = await script_attach({"node": args.attach_to, "script": path})
	return out


func script_check(args: Dictionary):
	var source := ""
	var name   := "source"
	if args.has("content"):
		source = str(args.content)
	elif args.has("path"):
		var path := U.res_path(str(args.path))
		if not FileAccess.file_exists(path):
			return U.err("No file at " + path)
		source = FileAccess.get_file_as_string(path)
		name   = path
	else:
		return U.err("Give path or content.")
	var checked := compile(source, name)
	if checked.ok and checked.errors.is_empty():
		return "%s compiles with no errors." % name
	return {"file": name, "ok": checked.ok, "errors": checked.errors}


func script_check_all(args: Dictionary):
	var files := []
	p._modules[1]._walk(U.res_path(str(args.get("dir", "res://"))), true, ["gd"], files)
	files = files.filter(func(path): return not path.begins_with("res://addons/godot_mcp/"))
	var broken := {}
	for path in files:
		var checked := compile(FileAccess.get_file_as_string(path), path)
		if not checked.ok:
			broken[path] = checked.errors
	if broken.is_empty():
		return "All %d scripts compile." % files.size()
	return {"checked": files.size(), "with_errors": broken}


func script_attach(args: Dictionary):
	var node := U.find_node(str(args.get("node", ".")))
	if node == null:
		return U.no_scene() if U.root() == null else U.err("No node at '%s'." % args.get("node", ""))
	var script : Script = null
	var path   := str(args.get("script", "")) if args.get("script") != null else ""
	if path != "":
		path = U.res_path(path)
		if not ResourceLoader.exists(path):
			return U.err("No script at " + path)
		script = load(path)
		var base := script.get_instance_base_type()
		if not node.is_class(base):
			return U.err("The script extends %s, but %s is a %s." % [base, node.name, node.get_class()])

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: script on %s" % node.name, UndoRedo.MERGE_DISABLE, U.root())
	ur.add_do_property(node, "script", script)
	ur.add_undo_property(node, "script", node.get_script())
	ur.commit_action()
	return "%s %s" % ["Attached " + path + " to" if script != null else "Detached the script from", U.path_of(node)]


func script_open(args: Dictionary):
	var path := U.res_path(str(args.get("path", "")))
	if not ResourceLoader.exists(path):
		return U.err("No script at " + path)
	EditorInterface.set_main_screen_editor("Script")
	EditorInterface.edit_script(load(path), int(args.get("line", -1)))
	return "Opened %s" % path

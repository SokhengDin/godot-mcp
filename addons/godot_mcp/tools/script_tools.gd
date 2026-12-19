@tool
extends RefCounted
## GDScript and C# files: create, check for errors, attach to nodes, open in the editor.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("script_create",
		"Create a GDScript (.gd) or C# (.cs) script. Without content it writes a small template; a C# class is named after its file (Player.cs holds public partial class Player). Can attach it to a node right away (a C# script only once the project was built: script_check builds it).",
		{
			"path"       : U.s("res:// path ending in .gd or .cs."),
			"extends"    : U.s("Base class (default Node)."),
			"class_name" : U.s("Optional global class_name."),
			"content"    : U.s("Full source; overrides the template."),
			"attach_to"  : U.s("Node path in the edited scene to attach it to."),
		}, ["path"], script_create)

	m.add("script_check",
		"Compile a GDScript file (or given source) and report parse and type errors with line numbers, without running it. For a .cs file it builds the C# project with dotnet and lists the errors and warnings in that file (all_files for the whole project).",
		{
			"path"      : U.s("res:// path of a .gd or .cs file."),
			"content"   : U.s("GDScript source to check instead of a file."),
			"all_files" : U.b("For a .cs file: list the build's errors in every file, not only this one."),
		}, [], script_check, true)

	m.add("script_check_all",
		"Compile every .gd file in the project (or a folder) and list the ones with errors; with C# files in the project it also builds the C# project and lists its errors.",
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
	if path.get_extension() == "cs":
		return await _create_cs(path, args)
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
		if path.get_extension() == "cs":
			return await _check_cs(path, bool(args.get("all_files", false)))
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

	var cs_files := []
	p._modules[1]._walk(U.res_path(str(args.get("dir", "res://"))), true, ["cs"], cs_files)
	var cs_note := ""
	if not cs_files.is_empty():
		var built = await csharp_build()
		if U.is_err(built):
			cs_note = str(built.__error)
		else:
			for item in built.errors:
				if not broken.has(item.file):
					broken[item.file] = []
				broken[item.file].append("line %d: %s %s" % [item.line, item.code, item.message])
			cs_note = "C# build: %s" % ("ok" if built.ok else "failed")

	var total := files.size() + cs_files.size()
	if broken.is_empty():
		var done := "All %d scripts compile." % total
		return done if cs_note == "" or cs_note.begins_with("C# build") else "%s (GDScript only: %s)" % [done, cs_note]
	var out := {"checked": total, "with_errors": broken}
	if cs_note != "":
		out["csharp"] = cs_note
	return out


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



# C# #################################################################

const CS_LOG := "res://.godot/godot_mcp/dotnet_build.log"
const CS_TIMEOUT_MS := 5 * 60 * 1000


func _cs_template(klass: String, base: String) -> String:
	var lines := [
		"using Godot;",
		"",
		"public partial class %s : %s" % [klass, base],
		"{",
	]
	if ClassDB.is_parent_class(base, "Node") or not ClassDB.class_exists(base):
		lines.append_array([
			"\tpublic override void _Ready()",
			"\t{",
			"\t}",
			"",
			"\tpublic override void _Process(double delta)",
			"\t{",
			"\t}",
		])
	lines.append("}")
	lines.append("")
	return "\n".join(lines)


func _create_cs(path: String, args: Dictionary):
	var klass := path.get_file().get_basename()
	if not RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]*$").search(klass):
		return U.err("A C# script's file name is its class name, so it must be a C# identifier (Player.cs, not %s)." % path.get_file())

	var base   := str(args.get("extends", "Node"))
	var source := str(args.content) if args.has("content") else _cs_template(klass, base)

	U.ensure_dir(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return U.err("Cannot write %s: %s" % [path, error_string(FileAccess.get_open_error())])
	file.store_string(source)
	file.close()
	EditorInterface.get_resource_filesystem().update_file(path)

	var out := {"created": path, "class": klass}
	if not ClassDB.class_exists("CSharpScript"):
		out["note"] = "This editor is not the Godot .NET build, so it cannot run C# scripts."
	elif csproj() == "":
		out["note"] = "The project has no C# project yet: in Godot use Project > Tools > C# > Create C# solution, then script_check builds it."
	else:
		out["note"] = "Not built yet: script_check this file to build and see errors."
	if args.has("attach_to") and str(args.attach_to) != "":
		out["attach_note"] = "Attach it with script_attach once script_check reports it builds (Godot loads C# classes from the build)."
	return out


func _check_cs(path: String, all_files: bool):
	var built = await csharp_build()
	if U.is_err(built):
		return built
	var mine := []
	for item in built.errors + built.warnings:
		if all_files or item.file == path:
			mine.append(item)
	if built.ok and mine.is_empty():
		return "%s builds with no errors (C# project %s)." % [path, built.project]
	return {"file": path, "ok": built.ok, "project": built.project, "problems": mine, "errors_in_other_files": built.errors.filter(func(e): return e.file != path).size()}


## The project's .csproj (res:// path), or "".
func csproj() -> String:
	var da := DirAccess.open("res://")
	if da == null:
		return ""
	for name in da.get_files():
		if name.ends_with(".csproj"):
			return "res://" + name
	return ""


## The dotnet command: apps started from the Dock or Finder do not get the shell's PATH.
func dotnet_path() -> String:
	var home := OS.get_environment("HOME")
	var candidates := []
	if OS.get_environment("DOTNET_ROOT") != "":
		candidates.append(OS.get_environment("DOTNET_ROOT").path_join("dotnet"))
	if OS.get_name() == "Windows":
		candidates.append_array(["C:/Program Files/dotnet/dotnet.exe", OS.get_environment("USERPROFILE").path_join(".dotnet/dotnet.exe")])
	else:
		candidates.append_array([
			"/usr/local/share/dotnet/dotnet",
			"/opt/homebrew/bin/dotnet",
			"/usr/local/bin/dotnet",
			home.path_join(".dotnet/dotnet"),
			"/usr/share/dotnet/dotnet",
			"/usr/lib/dotnet/dotnet",
			"/usr/bin/dotnet",
		])
	for path in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


## Builds the C# project. {ok, project, errors: [{file, line, column, code, message}], warnings}.
func csharp_build():
	var project := csproj()
	if project == "":
		return U.err("This project has no C# project (.csproj). In Godot: Project > Tools > C# > Create C# solution.")
	var dotnet := dotnet_path()
	if dotnet == "":
		return U.err("dotnet was not found. Install the .NET SDK (8 or newer) from dotnet.microsoft.com, or set DOTNET_ROOT.")

	var log_path := ProjectSettings.globalize_path(CS_LOG)
	DirAccess.make_dir_recursive_absolute(log_path.get_base_dir())
	if FileAccess.file_exists(log_path):
		DirAccess.remove_absolute(log_path)

	var args := ["build", ProjectSettings.globalize_path(project), "-nologo", "-v:q", "-clp:NoSummary", "-fl", "-flp:LogFile=%s;Verbosity=minimal" % log_path]
	var pid := OS.create_process(dotnet, args)
	if pid <= 0:
		return U.err("Could not start %s." % dotnet)

	var start := Time.get_ticks_msec()
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() - start > CS_TIMEOUT_MS:
			OS.kill(pid)
			return U.err("dotnet build took more than 5 minutes and was stopped.")
		await p.get_tree().create_timer(0.2).timeout

	var text := FileAccess.get_file_as_string(log_path) if FileAccess.file_exists(log_path) else ""
	var parsed := parse_build_log(text)
	parsed["project"] = project
	if text == "":
		parsed["ok"] = false
		parsed.errors.append({"file": project, "line": 0, "column": 0, "code": "", "message": "dotnet wrote no build log."})
	return parsed


## Reads MSBuild lines such as "/game/Player.cs(12,5): error CS1002: ; expected [/game/Game.csproj]".
static func parse_build_log(text: String) -> Dictionary:
	var regex    := RegEx.create_from_string("^\\s*(.+?\\.cs)\\((\\d+),(\\d+)\\): (error|warning) (\\w+): (.+?)(?: \\[[^\\]]*\\])?\\s*$")
	var general  := RegEx.create_from_string(": error (\\w+): (.+?)(?: \\[[^\\]]*\\])?\\s*$")
	var errors   := []
	var warnings := []
	var seen     := {}
	for line in text.split("\n"):
		var m := regex.search(line)
		if m == null:
			var g := general.search(line)
			if g != null and not seen.has(line.strip_edges()):
				seen[line.strip_edges()] = true
				errors.append({"file": "", "line": 0, "column": 0, "code": g.get_string(1), "message": g.get_string(2)})
			continue
		var key := line.strip_edges()
		if seen.has(key):
			continue
		seen[key] = true
		var file := m.get_string(1).replace("\\", "/")
		var local := ProjectSettings.localize_path(file)
		var item := {
			"file"    : local,
			"line"    : int(m.get_string(2)),
			"column"  : int(m.get_string(3)),
			"code"    : m.get_string(5),
			"message" : m.get_string(6),
		}
		if m.get_string(4) == "error":
			errors.append(item)
		else:
			warnings.append(item)
	return {"ok": errors.is_empty(), "errors": errors, "warnings": warnings}

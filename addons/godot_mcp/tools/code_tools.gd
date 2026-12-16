@tool
extends RefCounted
## Run GDScript inside the editor, for anything the other tools do not cover.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("gdscript_run",
		"Run GDScript code inside the editor and return its result. The code is the body of a function with: scene (the edited scene root), editor (EditorInterface), plugin (the EditorPlugin, e.g. plugin.get_undo_redo()). Use return to send a value back; print() output is returned too. await works. Changes made here are not undoable unless you use plugin.get_undo_redo().",
		{"code": U.s("Function body, e.g. \"return scene.get_child_count()\".")}, ["code"], gdscript_run)


func gdscript_run(args: Dictionary):
	var code := str(args.get("code", ""))
	if code.strip_edges() == "":
		return U.err("Give code.")

	var body := []
	for line in code.split("\n"):
		body.append("\t" + line)
	var source := "@tool\nextends RefCounted\n\n\nfunc run(scene: Node, editor, plugin):\n%s\n\tpass\n" % "\n".join(body)

	var script := GDScript.new()
	script.source_code = source
	var mark   : int = p.logs.last_seq()
	var result : int = script.reload()
	if result != OK:
		var errors := []
		var where := RegEx.create_from_string("\\(gdscript://[^:()]*:(\\d+)\\)")
		for line in p.logs.query(20, "warning", "editor", mark):
			var match_ := where.search(line.text)
			var text   : String = line.text
			if match_ != null:
				text = where.sub(text, "(your line %d)" % (int(match_.get_string(1)) - 5))
			if not text in errors:
				errors.append(text)
		return U.err("The code does not compile:\n" + "\n".join(errors))

	var runner = script.new()
	var value  = await runner.run(U.root(), EditorInterface, p)

	var printed := []
	for line in p.logs.query(100, "all", "editor", mark):
		printed.append(("[%s] " % line.level if line.level != "info" else "") + line.text)
	var out := {"result": U.to_json(value)}
	if not printed.is_empty():
		out["output"] = printed
	return out

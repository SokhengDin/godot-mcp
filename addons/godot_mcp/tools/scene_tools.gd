@tool
extends RefCounted
## Scenes and nodes. Every edit goes through the editor's undo history.

const U := preload("../core/util.gd")

var p   # the EditorPlugin


func register(m, plugin) -> void:
	p = plugin

	m.add("scene_tree",
		"Show the node tree of the scene open in the editor: names, types, scripts, instanced scenes.",
		{
			"path"      : U.s("Start from this node (default: the root \".\")."),
			"max_depth" : U.i("How deep to go (default 12)."),
		}, [], scene_tree, true)

	m.add("scene_open",
		"Open a scene file (.tscn/.scn) in the editor and make it the edited scene.",
		{"path": U.s("res:// path of the scene.")}, ["path"], scene_open)

	m.add("scene_new",
		"Create a new scene file with one root node, save it and open it.",
		{
			"path"      : U.s("res:// path for the new .tscn."),
			"root_type" : U.s("Root node class, e.g. Node2D, Node3D, Control, CharacterBody2D (default Node2D)."),
			"root_name" : U.s("Root node name (default: the file name in PascalCase)."),
		}, ["path"], scene_new)

	m.add("scene_save",
		"Save the edited scene. Give path to save it under a new name (Save As).",
		{"path": U.s("Optional res:// path for Save As.")}, [], scene_save)

	m.add("scene_list_open",
		"List the scenes open in editor tabs and which one is being edited.",
		{}, [], scene_list_open, true)

	m.add("node_add",
		"Add a node to the edited scene. type is a class (Sprite2D), a class_name, a script (res://x.gd) or a scene to instance (res://enemy.tscn).",
		{
			"parent"     : U.s("Parent node path (default \".\", the root)."),
			"type"       : U.s("Class, class_name, res:// script or res:// scene."),
			"name"       : U.s("Node name."),
			"properties" : U.o("Properties to set, e.g. {\"position\": [16, 32], \"texture\": \"res://icon.svg\"}."),
			"index"      : U.i("Position among the parent's children (default: last)."),
		}, ["type"], node_add)

	m.add("node_remove",
		"Delete a node (and its children) from the edited scene.",
		{"path": U.s("Node path.")}, ["path"], node_remove)

	m.add("node_rename",
		"Rename a node.",
		{"path": U.s("Node path."), "name": U.s("New name.")}, ["path", "name"], node_rename)

	m.add("node_move",
		"Reparent and/or reorder a node.",
		{
			"path"       : U.s("Node path."),
			"new_parent" : U.s("New parent path (default: keep the parent)."),
			"index"      : U.i("New position among the children (default: last)."),
		}, ["path"], node_move)

	m.add("node_duplicate",
		"Duplicate a node (with its children) next to the original.",
		{"path": U.s("Node path."), "name": U.s("Name for the copy.")}, ["path"], node_duplicate)

	m.add("node_get",
		"Read a node: type, script, groups, and its properties (by default only those that differ from the class default).",
		{
			"path"       : U.s("Node path."),
			"properties" : U.a("Only these properties.", {"type": "string"}),
			"all"        : U.b("Include properties left at their default."),
			"signals"    : U.b("Also list the node's signals and connections."),
		}, ["path"], node_get, true)

	m.add("node_set",
		"Set node properties. Values: numbers, strings, [x, y] for vectors, \"#ff8800\" for colours, res:// paths for resources, \"new:RectangleShape2D\" for a new resource, or Godot syntax like \"Vector2(1, 2)\". Sub-properties use a colon: \"shape:size\".",
		{
			"path"       : U.s("Node path."),
			"properties" : U.o("Property name -> value."),
		}, ["path", "properties"], node_set)

	m.add("node_groups",
		"Add a node to groups or remove it from them (groups are saved with the scene).",
		{
			"path"   : U.s("Node path."),
			"add"    : U.a("Groups to join.", {"type": "string"}),
			"remove" : U.a("Groups to leave.", {"type": "string"}),
		}, ["path"], node_groups)

	m.add("signal_connect",
		"Connect a signal between two nodes of the scene (saved with the scene). Set disconnect to remove the connection.",
		{
			"from"       : U.s("Emitting node path."),
			"signal"     : U.s("Signal name, e.g. body_entered."),
			"to"         : U.s("Receiving node path."),
			"method"     : U.s("Method on the receiver, e.g. _on_area_body_entered."),
			"disconnect" : U.b("Remove this connection instead."),
		}, ["from", "signal", "to", "method"], signal_connect)

	m.add("node_select",
		"Select nodes in the editor (shows them in the Inspector).",
		{"paths": U.a("Node paths.", {"type": "string"})}, ["paths"], node_select)

	m.add("editor_undo",
		"Undo (or redo) the last changes of the edited scene's history.",
		{
			"steps" : U.i("How many steps (default 1)."),
			"redo"  : U.b("Redo instead of undo."),
		}, [], editor_undo)


# Helpers ##############################################################

func _node(args: Dictionary, key := "path"):
	if U.root() == null:
		return U.no_scene()
	var node := U.find_node(str(args.get(key, ".")))
	if node == null:
		return U.err("No node at '%s'. Use scene_tree to see the paths." % args.get(key, "."))
	return node


func _make_node(type: String):
	if type.ends_with(".tscn") or type.ends_with(".scn"):
		var path := U.res_path(type)
		if not ResourceLoader.exists(path):
			return U.err("No scene at " + path)
		var root := U.root()
		if root != null and root.scene_file_path == path:
			return U.err("A scene cannot contain an instance of itself.")
		var scene : PackedScene = load(path)
		return scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)

	var script : Script = null
	if type.ends_with(".gd") or type.ends_with(".cs"):
		var path := U.res_path(type)
		if not ResourceLoader.exists(path):
			return U.err("No script at " + path)
		script = load(path)
	else:
		for info in ProjectSettings.get_global_class_list():
			if info["class"] == type:
				script = load(info.path)
				break

	if script != null:
		var base := script.get_instance_base_type()
		if not ClassDB.is_parent_class(base, "Node"):
			return U.err("The script extends %s, which is not a Node." % base)
		var node : Node = ClassDB.instantiate(base)
		node.set_script(script)
		return node

	if not ClassDB.class_exists(type):
		return U.err("Unknown node type '%s'. Check the name with class_docs." % type)
	if not ClassDB.is_parent_class(type, "Node"):
		return U.err("%s is not a Node class." % type)
	if not ClassDB.can_instantiate(type):
		return U.err("%s is abstract and cannot be created." % type)
	return ClassDB.instantiate(type)


## Resolves "shape:size" into [object, "size"].
func _target(node: Object, property: String) -> Array:
	var parts  : PackedStringArray = property.split(":")
	var object : Object            = node
	for idx in range(parts.size() - 1):
		var next = object.get(parts[idx])
		if not next is Object:
			return [null, property]
		object = next
	return [object, parts[parts.size() - 1]]


func _set_properties(node: Node, properties: Dictionary, ur: EditorUndoRedoManager) -> Array:
	var errors := []
	for key in properties:
		var target   : Array  = _target(node, str(key))
		var object   : Object = target[0]
		var property : String = target[1]
		if object == null:
			errors.append("Cannot reach '%s'." % key)
			continue
		if property == "script":
			var script = load(U.res_path(str(properties[key]))) if properties[key] != null else null
			if ur != null:
				ur.add_do_property(object, "script", script)
				ur.add_undo_property(object, "script", object.get_script())
			else:
				object.set_script(script)
			continue
		var converted : Array = U.convert_for(object, property, properties[key])
		if converted[1] != "":
			errors.append(converted[1])
			continue
		if ur != null:
			ur.add_do_property(object, property, converted[0])
			ur.add_undo_property(object, property, object.get(property))
		else:
			object.set(property, converted[0])
	return errors


func _tree_lines(node: Node, root: Node, depth: int, max_depth: int, lines: Array) -> void:
	var text := "%s%s (%s)" % ["  ".repeat(depth), node.name, node.get_class()]
	var script : Script = node.get_script()
	if script != null:
		text += " script=" + script.resource_path
	if node != root and node.scene_file_path != "":
		text += " instance=" + node.scene_file_path
	if node.unique_name_in_owner:
		text += " %unique"
	lines.append(text)

	var kids := []
	for child in node.get_children():
		if child.owner == root or (child.owner != null and child.owner == node and node.scene_file_path != "" and root.is_editable_instance(node)):
			kids.append(child)
	if depth >= max_depth and not kids.is_empty():
		lines.append("%s... %d children" % ["  ".repeat(depth + 1), kids.size()])
		return
	for child in kids:
		_tree_lines(child, root, depth + 1, max_depth, lines)


# Tools ################################################################

func scene_tree(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var root  := U.root()
	var lines := ["Scene: %s" % (root.scene_file_path if root.scene_file_path != "" else "(not saved yet)")]
	_tree_lines(node, root, 0, int(args.get("max_depth", 12)), lines)
	return "\n".join(lines)


func scene_open(args: Dictionary):
	var path := U.res_path(str(args.get("path", "")))
	if path == "" or not ResourceLoader.exists(path):
		return U.err("No scene at '%s'." % args.get("path", ""))
	EditorInterface.open_scene_from_path(path)
	await p.get_tree().process_frame
	return scene_tree({})


func scene_new(args: Dictionary):
	var path := U.res_path(str(args.get("path", "")))
	if path == "":
		return U.err("Give a res:// path.")
	if not path.get_extension() in ["tscn", "scn"]:
		path += ".tscn"
	if FileAccess.file_exists(path):
		return U.err("%s already exists. Open it with scene_open." % path)

	var made = _make_node(str(args.get("root_type", "Node2D")))
	if U.is_err(made):
		return made
	var root : Node = made
	root.name = str(args.get("root_name", path.get_file().get_basename().to_pascal_case()))

	var packed := PackedScene.new()
	packed.pack(root)
	U.ensure_dir(path)
	var result := ResourceSaver.save(packed, path)
	root.free()
	if result != OK:
		return U.err("Could not save %s: %s" % [path, error_string(result)])

	EditorInterface.get_resource_filesystem().update_file(path)
	EditorInterface.open_scene_from_path(path)
	await p.get_tree().process_frame
	return "Created and opened %s" % path


func scene_save(args: Dictionary):
	var root := U.root()
	if root == null:
		return U.no_scene()
	if args.has("path") and str(args.path) != "":
		var path := U.res_path(str(args.path))
		if not path.get_extension() in ["tscn", "scn"]:
			path += ".tscn"
		U.ensure_dir(path)
		EditorInterface.save_scene_as(path)
		return "Saved as " + path
	if root.scene_file_path == "":
		return U.err("This scene has never been saved; give a path.")
	var result := EditorInterface.save_scene()
	if result != OK:
		return U.err("Save failed: " + error_string(result))
	return "Saved " + root.scene_file_path


func scene_list_open(_args: Dictionary):
	var root := U.root()
	return {
		"open"    : Array(EditorInterface.get_open_scenes()),
		"edited"  : root.scene_file_path if root != null else null,
		"playing" : EditorInterface.get_playing_scene() if EditorInterface.is_playing_scene() else null,
	}


func node_add(args: Dictionary):
	var parent = _node(args, "parent")
	if U.is_err(parent):
		return parent
	var made = _make_node(str(args.get("type", "")))
	if U.is_err(made):
		return made
	var node : Node = made
	if args.has("name") and str(args.name) != "":
		node.name = str(args.name)
	elif node.name == "":
		node.name = str(args.type).get_file().get_basename()

	var errors : Array = _set_properties(node, args.get("properties", {}), null) if args.get("properties") is Dictionary else []
	var root   := U.root()
	var ur     : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: add %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "add_child", node, true)
	if args.has("index"):
		ur.add_do_method(parent, "move_child", node, int(args.index))
	ur.add_do_method(node, "set_owner", root)
	ur.add_do_reference(node)
	ur.add_undo_method(parent, "remove_child", node)
	ur.commit_action()

	var text := "Added %s (%s)" % [U.path_of(node), node.get_class()]
	if not errors.is_empty():
		text += "\nNot set: " + "; ".join(errors)
	return text


func node_remove(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var root := U.root()
	if node == root:
		return U.err("The root cannot be removed.")
	var parent : Node  = node.get_parent()
	var owned  : Array = U.owned_subtree(node, root)
	var path   := U.path_of(node)

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: remove %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "remove_child", node)
	ur.add_undo_method(parent, "add_child", node, true)
	ur.add_undo_method(parent, "move_child", node, node.get_index())
	for each in owned:
		ur.add_undo_method(each, "set_owner", root)
	ur.add_undo_reference(node)
	ur.commit_action()
	return "Removed " + path


func node_rename(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: rename %s" % node.name, UndoRedo.MERGE_DISABLE, U.root())
	ur.add_do_property(node, "name", str(args.get("name", node.name)))
	ur.add_undo_property(node, "name", node.name)
	ur.commit_action()
	return "Renamed to " + U.path_of(node)


func node_move(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var root := U.root()
	if node == root:
		return U.err("The root cannot be moved.")

	var old_parent : Node = node.get_parent()
	var new_parent : Node = old_parent
	if args.has("new_parent") and str(args.new_parent) != "":
		new_parent = U.find_node(str(args.new_parent))
		if new_parent == null:
			return U.err("No node at '%s'." % args.new_parent)
		if new_parent == node or node.is_ancestor_of(new_parent):
			return U.err("A node cannot move inside itself.")

	var old_index : int   = node.get_index()
	var new_index : int   = int(args.get("index", -1))
	var owned     : Array = U.owned_subtree(node, root)

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: move %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	if new_parent != old_parent:
		ur.add_do_method(old_parent, "remove_child", node)
		ur.add_do_method(new_parent, "add_child", node, true)
		for each in owned:
			ur.add_do_method(each, "set_owner", root)
		ur.add_undo_method(new_parent, "remove_child", node)
		ur.add_undo_method(old_parent, "add_child", node, true)
		for each in owned:
			ur.add_undo_method(each, "set_owner", root)
	if new_index >= 0:
		ur.add_do_method(new_parent, "move_child", node, new_index)
	ur.add_undo_method(old_parent, "move_child", node, old_index)
	ur.commit_action()
	return "Moved to %s (index %d)" % [U.path_of(node), node.get_index()]


func node_duplicate(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var root := U.root()
	if node == root:
		return U.err("The root cannot be duplicated.")

	var copy   : Node = node.duplicate()
	var parent : Node = node.get_parent()
	if args.has("name") and str(args.name) != "":
		copy.name = str(args.name)
	var unowned := []
	var stack   := [copy]
	while not stack.is_empty():
		var each : Node = stack.pop_back()
		if each.owner == null:
			unowned.append(each)
		if each == copy or each.scene_file_path == "":
			stack.append_array(each.get_children())

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: duplicate %s" % node.name, UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "add_child", copy, true)
	ur.add_do_method(parent, "move_child", copy, node.get_index() + 1)
	for each in unowned:
		ur.add_do_method(each, "set_owner", root)
	ur.add_do_reference(copy)
	ur.add_undo_method(parent, "remove_child", copy)
	ur.commit_action()
	return "Duplicated as " + U.path_of(copy)


func node_get(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node

	var out := {
		"path"  : U.path_of(node),
		"type"  : node.get_class(),
	}
	if node.get_script() != null:
		out["script"] = node.get_script().resource_path
	if node.scene_file_path != "" and node != U.root():
		out["instance"] = node.scene_file_path
	var groups := []
	for group in node.get_groups():
		if not str(group).begins_with("_"):
			groups.append(str(group))
	if not groups.is_empty():
		out["groups"] = groups

	var wanted : Array = args.get("properties", []) if args.get("properties") is Array else []
	var props  := {}
	if not wanted.is_empty():
		for key in wanted:
			var target : Array = _target(node, str(key))
			props[str(key)] = U.to_json(target[0].get(target[1])) if target[0] != null else null
	else:
		var show_all : bool = bool(args.get("all", false))
		var klass    : String = node.get_class()
		var native   := {}
		for info in ClassDB.class_get_property_list(klass):
			native[info.name] = true
		for info in node.get_property_list():
			if not info.usage & PROPERTY_USAGE_EDITOR:
				continue
			if info.usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP):
				continue
			var value = node.get(info.name)
			if not show_all and info.name != "script":
				if native.has(info.name):
					var default = ClassDB.class_get_property_default_value(klass, info.name)
					if typeof(default) == typeof(value) and default == value:
						continue
				elif value == null:
					continue
			props[info.name] = U.to_json(value)
	out["properties"] = props

	if bool(args.get("signals", false)):
		var common := {}
		for base in ["Object", "Node", "CanvasItem"]:
			for info in ClassDB.class_get_signal_list(base, true):
				common[info.name] = true
		var signals := []
		for info in node.get_signal_list():
			var connections := []
			for connection in node.get_signal_connection_list(info.name):
				var callable : Callable = connection.callable
				if callable.get_object() is Node and (connection.flags & CONNECT_PERSIST):
					connections.append("%s.%s" % [U.path_of(callable.get_object()), callable.get_method()])
			if not connections.is_empty():
				signals.append({"name": info.name, "connections": connections})
			elif not common.has(info.name):
				signals.append(info.name)
		out["signals"] = signals
		out["signals_note"] = "Object/Node/CanvasItem signals (ready, draw, visibility_changed...) are left out unless connected."
	return out


func node_set(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	if not args.get("properties") is Dictionary or args.properties.is_empty():
		return U.err("Give properties as an object, e.g. {\"position\": [10, 20]}.")

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: set %s" % node.name, UndoRedo.MERGE_DISABLE, U.root())
	var errors : Array = _set_properties(node, args.properties, ur)
	ur.commit_action()

	var now := {}
	for key in args.properties:
		var target : Array = _target(node, str(key))
		if target[0] != null:
			now[str(key)] = U.to_json(target[0].get(target[1]))
	var out := {"node": U.path_of(node), "now": now}
	if not errors.is_empty():
		out["errors"] = errors
	return out


func node_groups(args: Dictionary):
	var node = _node(args)
	if U.is_err(node):
		return node
	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: groups of %s" % node.name, UndoRedo.MERGE_DISABLE, U.root())
	for group in args.get("add", []):
		ur.add_do_method(node, "add_to_group", str(group), true)
		ur.add_undo_method(node, "remove_from_group", str(group))
	for group in args.get("remove", []):
		if node.is_in_group(str(group)):
			ur.add_do_method(node, "remove_from_group", str(group))
			ur.add_undo_method(node, "add_to_group", str(group), true)
	ur.commit_action()
	var groups := []
	for group in node.get_groups():
		if not str(group).begins_with("_"):
			groups.append(str(group))
	return {"node": U.path_of(node), "groups": groups}


func signal_connect(args: Dictionary):
	var source = _node(args, "from")
	if U.is_err(source):
		return source
	var target = _node(args, "to")
	if U.is_err(target):
		return target
	var signal_name := str(args.get("signal", ""))
	var method      := str(args.get("method", ""))
	if not source.has_signal(signal_name):
		return U.err("%s has no signal '%s'." % [source.get_class(), signal_name])

	var callable := Callable(target, method)
	var ur : EditorUndoRedoManager = p.get_undo_redo()
	if bool(args.get("disconnect", false)):
		if not source.is_connected(signal_name, callable):
			return U.err("That connection does not exist.")
		ur.create_action("MCP: disconnect " + signal_name, UndoRedo.MERGE_DISABLE, U.root())
		ur.add_do_method(source, "disconnect", signal_name, callable)
		ur.add_undo_method(source, "connect", signal_name, callable, CONNECT_PERSIST)
		ur.commit_action()
		return "Disconnected %s.%s from %s.%s" % [U.path_of(source), signal_name, U.path_of(target), method]

	if source.is_connected(signal_name, callable):
		return "Already connected."
	ur.create_action("MCP: connect " + signal_name, UndoRedo.MERGE_DISABLE, U.root())
	ur.add_do_method(source, "connect", signal_name, callable, CONNECT_PERSIST)
	ur.add_undo_method(source, "disconnect", signal_name, callable)
	ur.commit_action()

	var note := ""
	var script : Script = target.get_script()
	var has_it := target.has_method(method)
	if script != null:
		for info in script.get_script_method_list():
			if info.name == method:
				has_it = true
	if not has_it:
		note = "\nNote: %s has no method %s yet; add it to its script." % [U.path_of(target), method]
	return "Connected %s.%s -> %s.%s%s" % [U.path_of(source), signal_name, U.path_of(target), method, note]


func node_select(args: Dictionary):
	if U.root() == null:
		return U.no_scene()
	var selection := EditorInterface.get_selection()
	selection.clear()
	var picked := []
	for path in args.get("paths", []):
		var node := U.find_node(str(path))
		if node != null:
			selection.add_node(node)
			picked.append(U.path_of(node))
	if picked.size() == 1:
		EditorInterface.edit_node(selection.get_selected_nodes()[0])
	return {"selected": picked}


func editor_undo(args: Dictionary):
	var root := U.root()
	if root == null:
		return U.no_scene()
	var ur      : EditorUndoRedoManager = p.get_undo_redo()
	var history : UndoRedo = ur.get_history_undo_redo(ur.get_object_history_id(root))
	var redo    : bool = bool(args.get("redo", false))
	var done    := []
	for step in range(maxi(1, int(args.get("steps", 1)))):
		var name : String = history.get_current_action_name()
		var ok   : bool   = history.redo() if redo else history.undo()
		if not ok:
			break
		done.append(name if not redo else history.get_current_action_name())
	if done.is_empty():
		return "Nothing to %s." % ("redo" if redo else "undo")
	return "%s: %s" % ["Redid" if redo else "Undid", ", ".join(done)]

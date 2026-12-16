@tool
extends RefCounted
## Project: overview, settings, input actions, autoloads, class lookup.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("project_info",
		"Overview of the project: name, Godot version, renderer, main scene, window size, autoloads, input actions, plugins.",
		{}, [], project_info, true)

	m.add("project_settings",
		"Read and/or change project settings (saved to project.godot). Keys look like display/window/size/viewport_width.",
		{
			"get" : U.a("Setting keys to read. A key ending in / lists the whole section, e.g. rendering/2d/.", {"type": "string"}),
			"set" : U.o("Key -> value to change. null resets a setting to its default."),
		}, [], project_settings)

	m.add("input_action",
		"Create or replace an input action. Events: \"key:A\", \"key:Space\", \"key:Ctrl+S\", \"mouse:left\", \"mouse:right\", \"joy_button:0\", \"joy_axis:0:-1\" (axis 0, negative side).",
		{
			"name"     : U.s("Action name, e.g. move_left."),
			"events"   : U.a("Events.", {"type": "string"}),
			"deadzone" : U.n("Deadzone (default 0.2)."),
			"remove"   : U.b("Delete the action instead."),
		}, ["name"], input_action)

	m.add("autoload",
		"Add or remove an autoload (a global singleton scene or script).",
		{
			"name"   : U.s("Singleton name, e.g. GameState."),
			"path"   : U.s("res:// script or scene."),
			"remove" : U.b("Remove it instead."),
		}, ["name"], autoload)

	m.add("class_docs",
		"Look up a Godot class (or a class_name script): parents, properties, methods with signatures, signals, constants. Use member to look up one name.",
		{
			"class"     : U.s("Class name, e.g. CharacterBody2D."),
			"member"    : U.s("Only members whose name contains this."),
			"inherited" : U.b("Include members of parent classes (default false)."),
		}, ["class"], class_docs, true)

	m.add("class_search",
		"Find classes by name, optionally only those inheriting a base (e.g. all Node2D types with 'Light').",
		{
			"query" : U.s("Part of the name (case-insensitive)."),
			"base"  : U.s("Only classes inheriting this, e.g. Node2D."),
		}, [], class_search, true)


func project_info(_args: Dictionary):
	var autoloads := {}
	var actions   := []
	for info in ProjectSettings.get_property_list():
		var key : String = info.name
		if key.begins_with("autoload/"):
			autoloads[key.trim_prefix("autoload/")] = str(ProjectSettings.get_setting(key)).trim_prefix("*")
		elif key.begins_with("input/") and not key.begins_with("input/ui_"):
			actions.append(key.trim_prefix("input/"))

	var root := U.root()
	return {
		"name"          : ProjectSettings.get_setting("application/config/name", ""),
		"godot"         : Engine.get_version_info().string,
		"renderer"      : ProjectSettings.get_setting("rendering/renderer/rendering_method", ""),
		"main_scene"    : ProjectSettings.get_setting("application/run/main_scene", ""),
		"viewport"      : [ProjectSettings.get_setting("display/window/size/viewport_width"), ProjectSettings.get_setting("display/window/size/viewport_height")],
		"stretch_mode"  : ProjectSettings.get_setting("display/window/stretch/mode"),
		"texture_filter": ["nearest", "linear"][clampi(int(ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter", 1)), 0, 1)],
		"autoloads"     : autoloads,
		"input_actions" : actions,
		"plugins"       : Array(ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())),
		"edited_scene"  : root.scene_file_path if root != null else null,
		"open_scenes"   : Array(EditorInterface.get_open_scenes()),
	}


func project_settings(args: Dictionary):
	var out := {}
	var changes : Dictionary = args.get("set", {}) if args.get("set") is Dictionary else {}
	if not changes.is_empty():
		var changed := {}
		for key in changes:
			var value = changes[key]
			if value == null:
				ProjectSettings.set_setting(key, null)
				changed[key] = "(default)"
				continue
			var type : int = typeof(ProjectSettings.get_setting(key)) if ProjectSettings.has_setting(key) else TYPE_NIL
			var converted = U.to_variant(value, type)
			ProjectSettings.set_setting(key, converted)
			changed[key] = U.to_json(converted)
		var result := ProjectSettings.save()
		if result != OK:
			return U.err("Could not save project.godot: " + error_string(result))
		out["changed"] = changed
	for key in args.get("get", []):
		key = str(key)
		if key.ends_with("/"):
			for info in ProjectSettings.get_property_list():
				if info.name.begins_with(key):
					out[info.name] = U.to_json(ProjectSettings.get_setting(info.name))
		else:
			out[key] = U.to_json(ProjectSettings.get_setting(key)) if ProjectSettings.has_setting(key) else "(not set)"

	if out.is_empty():
		return U.err("Give get and/or set.")
	return out


func _event(spec: String):
	var parts : PackedStringArray = spec.split(":")
	var kind  : String = parts[0].to_lower()
	match kind:
		"key":
			var keys   : PackedStringArray = (parts[1] if parts.size() > 1 else "").split("+")
			var event  := InputEventKey.new()
			for idx in range(keys.size() - 1):
				match keys[idx].to_lower():
					"ctrl", "control": event.ctrl_pressed  = true
					"shift":           event.shift_pressed = true
					"alt":             event.alt_pressed   = true
					"meta", "cmd":     event.meta_pressed  = true
			var code : Key = OS.find_keycode_from_string(keys[keys.size() - 1])
			if code == KEY_NONE:
				return null
			event.physical_keycode = code
			return event
		"mouse":
			var event := InputEventMouseButton.new()
			var names := {"left": MOUSE_BUTTON_LEFT, "right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE, "wheel_up": MOUSE_BUTTON_WHEEL_UP, "wheel_down": MOUSE_BUTTON_WHEEL_DOWN}
			var name : String = parts[1].to_lower() if parts.size() > 1 else "left"
			event.button_index = names.get(name, int(name) if name.is_valid_int() else MOUSE_BUTTON_LEFT)
			return event
		"joy_button":
			var event := InputEventJoypadButton.new()
			event.button_index = int(parts[1]) if parts.size() > 1 else 0
			return event
		"joy_axis":
			var event := InputEventJoypadMotion.new()
			event.axis        = int(parts[1]) if parts.size() > 1 else 0
			event.axis_value  = float(parts[2]) if parts.size() > 2 else 1.0
			return event
	return null


func input_action(args: Dictionary):
	var name := str(args.get("name", "")).strip_edges()
	if name == "":
		return U.err("Give an action name.")
	var key := "input/" + name

	if bool(args.get("remove", false)):
		if not ProjectSettings.has_setting(key):
			return U.err("No action '%s'." % name)
		ProjectSettings.set_setting(key, null)
		ProjectSettings.save()
		return "Removed action " + name

	var events := []
	var bad    := []
	for spec in args.get("events", []):
		var event = _event(str(spec))
		if event == null:
			bad.append(str(spec))
		else:
			events.append(event)
	if not bad.is_empty():
		return U.err("Could not read these events: %s" % ", ".join(bad))

	ProjectSettings.set_setting(key, {"deadzone": float(args.get("deadzone", 0.2)), "events": events})
	var result := ProjectSettings.save()
	if result != OK:
		return U.err("Could not save project.godot: " + error_string(result))
	if not InputMap.has_action(name):
		InputMap.add_action(name)
	return "Action %s: %s" % [name, ", ".join(args.get("events", []))]


func autoload(args: Dictionary):
	var name := str(args.get("name", ""))
	if name == "":
		return U.err("Give a name.")
	if bool(args.get("remove", false)):
		if not ProjectSettings.has_setting("autoload/" + name):
			return U.err("No autoload '%s'." % name)
		p.remove_autoload_singleton(name)
		return "Removed autoload " + name
	var path := U.res_path(str(args.get("path", "")))
	if path == "" or not FileAccess.file_exists(path):
		return U.err("No file at '%s'." % args.get("path", ""))
	p.add_autoload_singleton(name, path)
	return "Autoload %s -> %s" % [name, path]


func _sig(method: Dictionary) -> String:
	var params := []
	var defaults : Array = method.get("default_args", [])
	var first_default : int = method.args.size() - defaults.size()
	for idx in range(method.args.size()):
		var arg  : Dictionary = method.args[idx]
		var text : String = "%s: %s" % [arg.name, _type_name(arg)]
		if idx >= first_default:
			text += " = %s" % var_to_str(defaults[idx - first_default])
		params.append(text)
	if method.flags & METHOD_FLAG_VARARG:
		params.append("...")
	var prefix := "static func " if method.flags & METHOD_FLAG_STATIC else "func "
	return "%s%s(%s) -> %s" % [prefix, method.name, ", ".join(params), _type_name(method.get("return", {}))]


func _type_name(info: Dictionary) -> String:
	if info.is_empty():
		return "void"
	var type : int = info.get("type", TYPE_NIL)
	if type == TYPE_OBJECT:
		return str(info.get("class_name", "Object")) if str(info.get("class_name", "")) != "" else "Object"
	if type == TYPE_NIL:
		return "Variant" if info.get("usage", 0) & PROPERTY_USAGE_NIL_IS_VARIANT else "void"
	if type == TYPE_INT and info.get("usage", 0) & PROPERTY_USAGE_CLASS_IS_ENUM:
		return str(info.get("class_name", "int"))
	return type_string(type)


func class_docs(args: Dictionary):
	var klass  := str(args.get("class", ""))
	var filter := str(args.get("member", "")).to_lower()
	var lines  := []

	var script : Script = null
	for info in ProjectSettings.get_global_class_list():
		if info["class"] == klass:
			script = load(info.path)
			lines.append("%s (script %s, extends %s)" % [klass, info.path, info.base])
			break

	if script != null:
		for method in script.get_script_method_list():
			if filter == "" or method.name.to_lower().contains(filter):
				lines.append("  " + _sig(method))
		for prop in script.get_script_property_list():
			if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and (filter == "" or prop.name.to_lower().contains(filter)):
				lines.append("  var %s: %s" % [prop.name, _type_name(prop)])
		for sig in script.get_script_signal_list():
			if filter == "" or sig.name.to_lower().contains(filter):
				lines.append("  signal " + sig.name)
		klass = script.get_instance_base_type()
		if not bool(args.get("inherited", false)):
			return "\n".join(lines)

	if not ClassDB.class_exists(klass):
		var scored := []
		for name in ClassDB.get_class_list():
			scored.append([klass.to_lower().similarity(name.to_lower()), name])
		scored.sort_custom(func(x, y): return x[0] > y[0])
		var close := []
		for pair in scored.slice(0, 5):
			if pair[0] > 0.4:
				close.append(pair[1])
		return U.err("No class '%s'.%s" % [klass, (" Did you mean: " + ", ".join(close)) if not close.is_empty() else ""])

	var chain := [klass]
	var parent := ClassDB.get_parent_class(klass)
	while parent != "":
		chain.append(parent)
		parent = ClassDB.get_parent_class(parent)
	lines.append(" < ".join(chain))

	var classes := chain if bool(args.get("inherited", false)) else [klass]
	for each in classes:
		# Setters and getters repeat the properties: leave them out.
		var accessors := {}
		for prop in ClassDB.class_get_property_list(each, true):
			accessors[ClassDB.class_get_property_setter(each, prop.name)] = true
			accessors[ClassDB.class_get_property_getter(each, prop.name)] = true
		var section := []
		for prop in ClassDB.class_get_property_list(each, true):
			if prop.usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP):
				continue
			if filter == "" or prop.name.to_lower().contains(filter):
				section.append("  var %s: %s" % [prop.name, _type_name(prop)])
		for method in ClassDB.class_get_method_list(each, true):
			if method.name.begins_with("_") and not method.flags & METHOD_FLAG_VIRTUAL:
				continue
			if accessors.has(StringName(method.name)) and filter != method.name.to_lower():
				continue
			if filter == "" or method.name.to_lower().contains(filter):
				section.append("  " + ("virtual " if method.flags & METHOD_FLAG_VIRTUAL else "") + _sig(method))
		for sig in ClassDB.class_get_signal_list(each, true):
			if filter == "" or sig.name.to_lower().contains(filter):
				var params := []
				for arg in sig.args:
					params.append("%s: %s" % [arg.name, _type_name(arg)])
				section.append("  signal %s(%s)" % [sig.name, ", ".join(params)])
		for enum_name in ClassDB.class_get_enum_list(each, true):
			if filter == "" or enum_name.to_lower().contains(filter):
				section.append("  enum %s { %s }" % [enum_name, ", ".join(ClassDB.class_get_enum_constants(each, enum_name, true))])
		if filter != "":
			for constant in ClassDB.class_get_integer_constant_list(each, true):
				if constant.to_lower().contains(filter):
					section.append("  const %s = %d" % [constant, ClassDB.class_get_integer_constant(each, constant)])
		if not section.is_empty():
			lines.append("[%s]" % each)
			lines.append_array(section)

	if lines.size() <= 1 and filter != "":
		lines.append("No member matching '%s'. Try inherited: true." % filter)
	return "\n".join(lines)


func class_search(args: Dictionary):
	var query := str(args.get("query", "")).to_lower()
	var base  := str(args.get("base", ""))
	var found := []
	for name in ClassDB.get_class_list():
		if query != "" and not name.to_lower().contains(query):
			continue
		if base != "" and name != base and not ClassDB.is_parent_class(name, base):
			continue
		if name.begins_with("Editor") and not base.begins_with("Editor"):
			continue
		found.append(name)
	for info in ProjectSettings.get_global_class_list():
		if (query == "" or str(info["class"]).to_lower().contains(query)) and (base == "" or str(info.base) == base):
			found.append("%s (script %s)" % [info["class"], info.path])
	found.sort()
	if found.size() > 300:
		return "%d classes; first 300:\n%s" % [found.size(), "\n".join(found.slice(0, 300))]
	return "\n".join(found) if not found.is_empty() else "No classes found."

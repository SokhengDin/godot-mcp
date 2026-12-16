@tool
extends RefCounted
## Shared helpers: errors, schema fragments, node lookup and Variant <-> JSON conversion.


# Results ##############################################################

static func err(message: String) -> Dictionary:
	return {"__error": message}


static func is_err(value) -> bool:
	return value is Dictionary and value.has("__error")


static func image_result(image: Image, note := "", max_width := 1600) -> Dictionary:
	if image == null or image.is_empty():
		return err("The image is empty (a headless editor or a hidden viewport has nothing to capture).")

	if image.get_width() > max_width:
		var ratio  : float = float(max_width) / image.get_width()
		image.resize(max_width, int(image.get_height() * ratio), Image.INTERPOLATE_BILINEAR)

	var png : PackedByteArray = image.save_png_to_buffer()
	return {
		"__image" : Marshalls.raw_to_base64(png),
		"__text"  : note if note != "" else "%dx%d PNG" % [image.get_width(), image.get_height()],
	}


# JSON schema fragments ################################################

static func s(description: String) -> Dictionary:
	return {"type": "string", "description": description}


static func i(description: String) -> Dictionary:
	return {"type": "integer", "description": description}


static func n(description: String) -> Dictionary:
	return {"type": "number", "description": description}


static func b(description: String) -> Dictionary:
	return {"type": "boolean", "description": description}


static func o(description: String) -> Dictionary:
	return {"type": "object", "description": description, "additionalProperties": true}


static func a(description: String, items := {}) -> Dictionary:
	var schema := {"type": "array", "description": description}
	if not items.is_empty():
		schema["items"] = items
	return schema


static func e(description: String, values: Array) -> Dictionary:
	return {"type": "string", "description": description, "enum": values}


# Paths ################################################################

## Normalises a project path to res://, refusing paths that leave the project.
static func res_path(path: String) -> String:
	path = path.strip_edges()
	if path.begins_with("uid://"):
		var id   : int = ResourceUID.text_to_id(path)
		if ResourceUID.has_id(id):
			return ResourceUID.get_id_path(id)
		return ""
	if not path.begins_with("res://"):
		path = "res://" + path.trim_prefix("/")
	if ".." in path.split("/"):
		return ""
	return path.simplify_path()


static func ensure_dir(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())


# Edited scene #########################################################

static func root() -> Node:
	return EditorInterface.get_edited_scene_root()


static func no_scene() -> Dictionary:
	return err("No scene is open in the editor. Open one with scene_open or make one with scene_new.")


## Finds a node in the edited scene. "." (or "", or the root's name) is the root;
## other paths are relative to the root, with or without the root's name in front.
static func find_node(path: String) -> Node:
	var r : Node = root()
	if r == null:
		return null

	path = path.strip_edges().trim_prefix("/root/").trim_prefix("/")
	if path in ["", ".", String(r.name)]:
		return r
	if path.begins_with(String(r.name) + "/"):
		path = path.substr(String(r.name).length() + 1)
	if path.begins_with("./"):
		path = path.substr(2)
	return r.get_node_or_null(NodePath(path))


static func path_of(node: Node) -> String:
	var r : Node = root()
	if r == null or node == null:
		return ""
	if node == r:
		return "."
	return String(r.get_path_to(node))


## The node itself and every descendant that the edited scene owns.
static func owned_subtree(node: Node, owner: Node) -> Array:
	var out := []
	if node == owner or node.owner == owner:
		out.append(node)
	for child in node.get_children():
		out.append_array(owned_subtree(child, owner))
	return out


# Variant <-> JSON #####################################################

static func prop_info(object: Object, property: String) -> Dictionary:
	for info in object.get_property_list():
		if info.name == property:
			return info
	return {}


static func to_json(value, depth := 0):
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value
		TYPE_FLOAT:
			return value if is_finite(value) else str(value)
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(value)
		TYPE_OBJECT:
			if not is_instance_valid(value):
				return null
			if value is Resource:
				if value.resource_path != "" and not value.resource_path.contains("::"):
					return value.resource_path
				return "<%s>" % value.get_class()
			if value is Node:
				return "<%s %s>" % [value.get_class(), value.name]
			return "<%s>" % value.get_class()
		TYPE_ARRAY:
			if depth > 6:
				return "[...]"
			var out := []
			for idx in range(mini(value.size(), 500)):
				out.append(to_json(value[idx], depth + 1))
			if value.size() > 500:
				out.append("... %d more" % (value.size() - 500))
			return out
		TYPE_DICTIONARY:
			if depth > 6:
				return "{...}"
			var out := {}
			for key in value:
				out[str(key)] = to_json(value[key], depth + 1)
			return out
		TYPE_PACKED_BYTE_ARRAY:
			return "<%d bytes>" % value.size()
		_:
			var text : String = var_to_str(value)
			return text if text.length() < 4000 else text.substr(0, 4000) + "..."


static func _num(list: Array, index: int, fallback := 0.0) -> float:
	return float(list[index]) if index < list.size() else fallback


## Converts a JSON value into a Variant of the given type. Strings in Godot
## syntax ("Vector2(1, 2)", "Color(1, 0, 0)") work for every type.
static func to_variant(value, type: int):
	if value == null:
		return null

	if value is String and type not in [TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH, TYPE_OBJECT, TYPE_COLOR]:
		var parsed = str_to_var(value)
		if parsed != null and (type == TYPE_NIL or typeof(parsed) == type):
			return parsed

	match type:
		TYPE_NIL:
			return value
		TYPE_BOOL:
			if value is String:
				return value.to_lower() in ["true", "1", "yes", "on"]
			return bool(value)
		TYPE_INT:
			return int(value)
		TYPE_FLOAT:
			return float(value)
		TYPE_STRING:
			return str(value)
		TYPE_STRING_NAME:
			return StringName(str(value))
		TYPE_NODE_PATH:
			return NodePath(str(value))
		TYPE_OBJECT:
			if value is String:
				if value.begins_with("res://") or value.begins_with("uid://"):
					return load(value)
				if value.begins_with("new:"):
					return ClassDB.instantiate(value.substr(4))
			return null
		TYPE_COLOR:
			if value is String:
				var parsed = str_to_var(value)
				if parsed is Color:
					return parsed
				return Color.from_string(value, Color.WHITE)
			if value is Array:
				return Color(_num(value, 0), _num(value, 1), _num(value, 2), _num(value, 3, 1.0))
			if value is Dictionary:
				return Color(value.get("r", 0), value.get("g", 0), value.get("b", 0), value.get("a", 1))

	if value is Dictionary:
		var list := []
		for key in ["x", "y", "z", "w"]:
			if value.has(key):
				list.append(value[key])
		if value.has("position") and value.has("size"):
			list = [value.position[0], value.position[1], value.size[0], value.size[1]]
		value = list

	if value is Array:
		match type:
			TYPE_VECTOR2:  return Vector2(_num(value, 0), _num(value, 1))
			TYPE_VECTOR2I: return Vector2i(int(_num(value, 0)), int(_num(value, 1)))
			TYPE_VECTOR3:  return Vector3(_num(value, 0), _num(value, 1), _num(value, 2))
			TYPE_VECTOR3I: return Vector3i(int(_num(value, 0)), int(_num(value, 1)), int(_num(value, 2)))
			TYPE_VECTOR4:  return Vector4(_num(value, 0), _num(value, 1), _num(value, 2), _num(value, 3))
			TYPE_RECT2:    return Rect2(_num(value, 0), _num(value, 1), _num(value, 2), _num(value, 3))
			TYPE_RECT2I:   return Rect2i(int(_num(value, 0)), int(_num(value, 1)), int(_num(value, 2)), int(_num(value, 3)))
			TYPE_ARRAY:    return value
			TYPE_PACKED_STRING_ARRAY:  return PackedStringArray(value)
			TYPE_PACKED_INT32_ARRAY:   return PackedInt32Array(value)
			TYPE_PACKED_FLOAT32_ARRAY: return PackedFloat32Array(value)
			TYPE_PACKED_VECTOR2_ARRAY:
				var points := PackedVector2Array()
				for point in value:
					points.append(to_variant(point, TYPE_VECTOR2))
				return points

	return type_convert(value, type)


## Sets a property from JSON, converting the value to the property's type.
## Returns "" on success or an error message.
static func convert_for(object: Object, property: String, value) -> Array:
	var info : Dictionary = prop_info(object, property)
	if info.is_empty():
		return [null, "%s has no property '%s'." % [object.get_class(), property]]
	var converted = to_variant(value, info.type)
	if value != null and converted == null and info.type == TYPE_OBJECT:
		return [null, "Could not load '%s' for property '%s'." % [str(value), property]]
	return [converted, ""]

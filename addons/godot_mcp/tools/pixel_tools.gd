@tool
extends RefCounted
## Pixel-art assets: crisp project settings, SpriteFrames from sheets, TileSets, painting TileMapLayers.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("pixel_setup",
		"Set the project up for pixel art: nearest filtering, pixel snapping, a low base resolution scaled up by whole numbers.",
		{
			"width"  : U.i("Base width in pixels (default 320)."),
			"height" : U.i("Base height in pixels (default 180)."),
			"scale"  : U.i("Window scale for the desktop window (default 4)."),
			"stretch": U.e("viewport: draws at base size then scales (sharpest). canvas_items: smoother movement and UI.", ["viewport", "canvas_items"]),
		}, [], pixel_setup)

	m.add("image_info",
		"Size of an image and, given a frame size, how many frames it holds and which cells are empty.",
		{
			"path"       : U.s("res:// image."),
			"frame_size" : U.a("[w, h] of one frame or tile.", {"type": "integer"}),
		}, ["path"], image_info, true)

	m.add("sprite_frames_create",
		"Make a SpriteFrames resource from a sprite sheet grid, for AnimatedSprite2D/3D. Frames are numbered left to right, top to bottom from 0.",
		{
			"texture"    : U.s("res:// sprite sheet."),
			"frame_size" : U.a("[w, h] of one frame.", {"type": "integer"}),
			"animations" : U.o("name -> {frames: [0,1,2] | row: 0 | range: [4, 7], fps: 8, loop: true}."),
			"save_path"  : U.s("res:// path for the .tres (default: next to the texture)."),
			"margin"     : U.a("[x, y] pixels before the first frame (default [0, 0]).", {"type": "integer"}),
			"separation" : U.a("[x, y] pixels between frames (default [0, 0]).", {"type": "integer"}),
			"attach_to"  : U.s("AnimatedSprite2D node path to give these frames."),
			"autoplay"   : U.s("Animation to autoplay on that node."),
		}, ["texture", "frame_size", "animations"], sprite_frames_create)

	m.add("tileset_create",
		"Make a TileSet from a tile sheet: one atlas tile per non-empty cell, optional full-tile collision.",
		{
			"texture"    : U.s("res:// tile sheet."),
			"tile_size"  : U.a("[w, h] (default [16, 16]).", {"type": "integer"}),
			"save_path"  : U.s("res:// path for the .tres (default: next to the texture)."),
			"collision"  : U.a("Atlas coords [[x, y], ...] that get a full square collision. Use \"all\" in the list for every tile.", {}),
			"margin"     : U.a("[x, y] (default [0, 0]).", {"type": "integer"}),
			"separation" : U.a("[x, y] (default [0, 0]).", {"type": "integer"}),
			"attach_to"  : U.s("TileMapLayer node path to give this TileSet."),
		}, ["texture"], tileset_create)

	m.add("tilemap_paint",
		"Paint cells on a TileMapLayer of the edited scene (undoable). Cells: {x, y, atlas: [ax, ay]}; rects fill an area; set erase to clear.",
		{
			"node"   : U.s("TileMapLayer node path."),
			"cells"  : U.a("[{x, y, atlas: [ax, ay], source: 0}]", {"type": "object"}),
			"rects"  : U.a("[{rect: [x, y, w, h], atlas: [ax, ay], source: 0}]", {"type": "object"}),
			"erase"  : U.a("[[x, y], ...] cells to clear.", {"type": "array"}),
			"clear"  : U.b("Clear the whole layer first."),
		}, ["node"], tilemap_paint)

	m.add("tilemap_read",
		"Read the used cells of a TileMapLayer as a character grid (one char per atlas tile) plus a legend.",
		{"node": U.s("TileMapLayer node path.")}, ["node"], tilemap_read, true)


func _vec(value, fallback: Vector2i) -> Vector2i:
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return fallback


func _texture(path_value) -> Variant:
	var path := U.res_path(str(path_value))
	if not ResourceLoader.exists(path):
		return U.err("No texture at '%s'. Write it with fs_write_base64 first." % path_value)
	var texture = load(path)
	if not texture is Texture2D:
		return U.err("%s is not a texture." % path)
	return texture


func _save(resource: Resource, path: String):
	U.ensure_dir(path)
	var result := ResourceSaver.save(resource, path)
	if result != OK:
		return U.err("Could not save %s: %s" % [path, error_string(result)])
	resource.take_over_path(path)
	EditorInterface.get_resource_filesystem().update_file(path)
	return OK


func pixel_setup(args: Dictionary):
	var width   := int(args.get("width", 320))
	var height  := int(args.get("height", 180))
	var scale   := int(args.get("scale", 4))
	var stretch := str(args.get("stretch", "viewport"))
	var settings := {
		"rendering/textures/canvas_textures/default_texture_filter" : 0,
		"display/window/size/viewport_width"                        : width,
		"display/window/size/viewport_height"                       : height,
		"display/window/size/window_width_override"                 : width * scale,
		"display/window/size/window_height_override"                : height * scale,
		"display/window/stretch/mode"                               : stretch,
		"display/window/stretch/aspect"                             : "keep",
		"display/window/stretch/scale_mode"                         : "integer",
		"rendering/2d/snap/snap_2d_transforms_to_pixel"             : true,
		"rendering/2d/snap/snap_2d_vertices_to_pixel"               : true,
	}
	for key in settings:
		ProjectSettings.set_setting(key, settings[key])
	var result := ProjectSettings.save()
	if result != OK:
		return U.err("Could not save project.godot: " + error_string(result))
	return {"set": settings, "note": "Restart the editor if the 2D view still looks blurry."}


func _cell_rect(index: Vector2i, size: Vector2i, margin: Vector2i, separation: Vector2i) -> Rect2i:
	return Rect2i(margin + index * (size + separation), size)


func _grid(texture: Texture2D, size: Vector2i, margin: Vector2i, separation: Vector2i) -> Vector2i:
	var usable := Vector2i(texture.get_width(), texture.get_height()) - margin + separation
	return Vector2i(usable.x / (size.x + separation.x), usable.y / (size.y + separation.y))


func image_info(args: Dictionary):
	var texture = _texture(args.get("path"))
	if U.is_err(texture):
		return texture
	var out := {"size": [texture.get_width(), texture.get_height()]}
	if args.get("frame_size") is Array:
		var size  := _vec(args.frame_size, Vector2i(16, 16))
		var grid  := _grid(texture, size, Vector2i.ZERO, Vector2i.ZERO)
		var image : Image = texture.get_image()
		var empty := []
		if image != null:
			if image.is_compressed():
				image.decompress()
			for y in range(grid.y):
				for x in range(grid.x):
					if image.get_region(_cell_rect(Vector2i(x, y), size, Vector2i.ZERO, Vector2i.ZERO)).is_invisible():
						empty.append(y * grid.x + x)
		out["columns"] = grid.x
		out["rows"]    = grid.y
		out["frames"]  = grid.x * grid.y
		out["empty_frames"] = empty
	return out


func sprite_frames_create(args: Dictionary):
	var texture = _texture(args.get("texture"))
	if U.is_err(texture):
		return texture
	var size       := _vec(args.get("frame_size"), Vector2i(16, 16))
	var margin     := _vec(args.get("margin"), Vector2i.ZERO)
	var separation := _vec(args.get("separation"), Vector2i.ZERO)
	var grid       := _grid(texture, size, margin, separation)
	if grid.x <= 0 or grid.y <= 0:
		return U.err("Frame size %s does not fit the %dx%d texture." % [size, texture.get_width(), texture.get_height()])
	if not args.get("animations") is Dictionary or args.animations.is_empty():
		return U.err("Give animations, e.g. {\"idle\": {\"row\": 0, \"fps\": 6}}.")

	var frames := SpriteFrames.new()
	frames.remove_animation(&"default")
	var summary := {}
	for anim_name in args.animations:
		var spec    : Dictionary = args.animations[anim_name] if args.animations[anim_name] is Dictionary else {}
		var indices := []
		if spec.get("frames") is Array:
			indices = spec.frames
		elif spec.has("row"):
			for x in range(grid.x):
				indices.append(int(spec.row) * grid.x + x)
		elif spec.get("range") is Array and spec.range.size() >= 2:
			for idx in range(int(spec.range[0]), int(spec.range[1]) + 1):
				indices.append(idx)
		else:
			return U.err("Animation '%s' needs frames, row or range." % anim_name)

		frames.add_animation(anim_name)
		frames.set_animation_speed(anim_name, float(spec.get("fps", 8)))
		frames.set_animation_loop(anim_name, bool(spec.get("loop", true)))
		for idx in indices:
			var index := int(idx)
			if index < 0 or index >= grid.x * grid.y:
				return U.err("Frame %d is outside the %dx%d grid (0..%d)." % [index, grid.x, grid.y, grid.x * grid.y - 1])
			var atlas := AtlasTexture.new()
			atlas.atlas  = texture
			atlas.region = Rect2(_cell_rect(Vector2i(index % grid.x, index / grid.x), size, margin, separation))
			frames.add_frame(anim_name, atlas)
		summary[anim_name] = indices.size()

	var save_path := U.res_path(str(args.get("save_path", texture.resource_path.get_basename() + "_frames.tres")))
	var saved = _save(frames, save_path)
	if U.is_err(saved):
		return saved

	var out := {"saved": save_path, "grid": [grid.x, grid.y], "animations": summary}
	if args.has("attach_to") and str(args.attach_to) != "":
		var node := U.find_node(str(args.attach_to))
		if node == null or not (node is AnimatedSprite2D or node is AnimatedSprite3D):
			out["attach_error"] = "No AnimatedSprite2D/3D at '%s'." % args.attach_to
		else:
			var ur : EditorUndoRedoManager = p.get_undo_redo()
			ur.create_action("MCP: sprite frames", UndoRedo.MERGE_DISABLE, U.root())
			ur.add_do_property(node, "sprite_frames", load(save_path))
			ur.add_undo_property(node, "sprite_frames", node.sprite_frames)
			var autoplay := str(args.get("autoplay", summary.keys()[0]))
			ur.add_do_property(node, "animation", StringName(autoplay))
			ur.add_undo_property(node, "animation", node.animation)
			ur.add_do_property(node, "autoplay", autoplay)
			ur.add_undo_property(node, "autoplay", node.autoplay)
			ur.commit_action()
			out["attached"] = U.path_of(node)
	return out


func tileset_create(args: Dictionary):
	var texture = _texture(args.get("texture"))
	if U.is_err(texture):
		return texture
	var size       := _vec(args.get("tile_size"), Vector2i(16, 16))
	var margin     := _vec(args.get("margin"), Vector2i.ZERO)
	var separation := _vec(args.get("separation"), Vector2i.ZERO)
	var grid       := _grid(texture, size, margin, separation)
	if grid.x <= 0 or grid.y <= 0:
		return U.err("Tile size %s does not fit the texture." % [size])

	var image : Image = texture.get_image()
	if image != null and image.is_compressed():
		image.decompress()

	var tileset := TileSet.new()
	tileset.tile_size = size
	var source := TileSetAtlasSource.new()
	source.texture             = texture
	source.texture_region_size = size
	source.margins             = margin
	source.separation          = separation
	tileset.add_source(source, 0)

	var created := 0
	for y in range(grid.y):
		for x in range(grid.x):
			if image != null and image.get_region(_cell_rect(Vector2i(x, y), size, margin, separation)).is_invisible():
				continue
			source.create_tile(Vector2i(x, y))
			created += 1

	var wanted : Array = args.get("collision", []) if args.get("collision") is Array else []
	var solid  := 0
	if not wanted.is_empty():
		tileset.add_physics_layer()
		var half   := Vector2(size) / 2.0
		var square := PackedVector2Array([-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)])
		var every  : bool = "all" in wanted
		for idx in range(source.get_tiles_count()):
			var coords := source.get_tile_id(idx)
			if not every and not [coords.x, coords.y] in wanted and not [float(coords.x), float(coords.y)] in wanted:
				continue
			var data := source.get_tile_data(coords, 0)
			data.add_collision_polygon(0)
			data.set_collision_polygon_points(0, 0, square)
			solid += 1

	var save_path := U.res_path(str(args.get("save_path", texture.resource_path.get_basename() + "_tileset.tres")))
	var saved = _save(tileset, save_path)
	if U.is_err(saved):
		return saved

	var out := {"saved": save_path, "grid": [grid.x, grid.y], "tiles": created, "with_collision": solid, "source_id": 0}
	if args.has("attach_to") and str(args.attach_to) != "":
		var node := U.find_node(str(args.attach_to))
		if node == null or not node is TileMapLayer:
			out["attach_error"] = "No TileMapLayer at '%s'." % args.attach_to
		else:
			var ur : EditorUndoRedoManager = p.get_undo_redo()
			ur.create_action("MCP: tile set", UndoRedo.MERGE_DISABLE, U.root())
			ur.add_do_property(node, "tile_set", load(save_path))
			ur.add_undo_property(node, "tile_set", node.tile_set)
			ur.commit_action()
			out["attached"] = U.path_of(node)
	return out


func _layer(args: Dictionary):
	if U.root() == null:
		return U.no_scene()
	var node := U.find_node(str(args.get("node", "")))
	if node == null or not node is TileMapLayer:
		return U.err("No TileMapLayer at '%s'." % args.get("node", ""))
	if node.tile_set == null:
		return U.err("That TileMapLayer has no TileSet; make one with tileset_create.")
	return node


func tilemap_paint(args: Dictionary):
	var layer = _layer(args)
	if U.is_err(layer):
		return layer

	var before : PackedByteArray = layer.tile_map_data
	if bool(args.get("clear", false)):
		layer.clear()
	var painted := 0
	for cell in args.get("cells", []):
		if cell is Dictionary:
			layer.set_cell(Vector2i(int(cell.get("x", 0)), int(cell.get("y", 0))), int(cell.get("source", 0)), _vec(cell.get("atlas"), Vector2i.ZERO))
			painted += 1
	for spec in args.get("rects", []):
		if spec is Dictionary and spec.get("rect") is Array and spec.rect.size() >= 4:
			var r : Array = spec.rect
			for y in range(int(r[1]), int(r[1]) + int(r[3])):
				for x in range(int(r[0]), int(r[0]) + int(r[2])):
					layer.set_cell(Vector2i(x, y), int(spec.get("source", 0)), _vec(spec.get("atlas"), Vector2i.ZERO))
					painted += 1
	var erased := 0
	for spot in args.get("erase", []):
		if spot is Array and spot.size() >= 2:
			layer.erase_cell(Vector2i(int(spot[0]), int(spot[1])))
			erased += 1
	var after : PackedByteArray = layer.tile_map_data

	var ur : EditorUndoRedoManager = p.get_undo_redo()
	ur.create_action("MCP: paint tiles", UndoRedo.MERGE_DISABLE, U.root())
	ur.add_do_property(layer, "tile_map_data", after)
	ur.add_undo_property(layer, "tile_map_data", before)
	ur.commit_action()
	return {"painted": painted, "erased": erased, "used_cells": layer.get_used_cells().size()}


func tilemap_read(args: Dictionary):
	var layer = _layer(args)
	if U.is_err(layer):
		return layer
	var used : Array = layer.get_used_cells()
	if used.is_empty():
		return "The layer is empty."
	var rect   : Rect2i = layer.get_used_rect()
	var chars  := "#=%@&$+*ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	var legend := {}
	var lines  := ["Origin (%d, %d), size %dx%d. '.' = empty." % [rect.position.x, rect.position.y, rect.size.x, rect.size.y]]
	var rows   := []
	for y in range(rect.position.y, rect.end.y):
		var row := ""
		for x in range(rect.position.x, rect.end.x):
			var source : int = layer.get_cell_source_id(Vector2i(x, y))
			if source < 0:
				row += "."
				continue
			var key := "%d:%s" % [source, layer.get_cell_atlas_coords(Vector2i(x, y))]
			if not legend.has(key):
				legend[key] = chars[mini(legend.size(), chars.length() - 1)]
			row += legend[key]
		rows.append(row)
	lines.append_array(rows)
	lines.append("Legend (source:atlas):")
	for key in legend:
		lines.append("  %s = %s" % [legend[key], key])
	return "\n".join(lines)

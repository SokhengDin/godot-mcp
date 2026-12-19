@tool
extends Node
## Watches res://pixel_studio/, where Pixel Studio exports drawings (its godot_link tool or
## "Export to Godot"), and has the editor import what arrives right away, even while the
## Godot window is in the background. Pictures and SpriteFrames already loaded are
## reloaded in place, so sprites placed in a scene show the new drawing at once.

const ROOT  := "res://pixel_studio"
const EVERY := 1.0

var plugin

## Unix time of the last change seen in the folder.
var last_change := 0.0

var _sig     := ""
var _timer   := 0.0
var _files   := {}
## Changed files whose loaded copy still has to be reloaded.
var _pending := {}


func _process(delta: float) -> void:
	_timer += delta
	if _timer < EVERY:
		return
	_timer = 0.0
	check()
	reload_pending()


## Looks at the folder; on a change, scans the project so the files are imported.
## Returns true when something changed.
func check() -> bool:
	var sig := signature()
	if sig == _sig:
		return false
	var fs := EditorInterface.get_resource_filesystem()
	if fs.is_scanning():
		return false  # look again next time, once this scan is over
	_sig        = sig
	last_change = Time.get_unix_time_from_system()

	var now := {}
	for line in sig.split("\n", false):
		var cut := line.rfind(":", line.rfind(":") - 1)
		now[line.substr(0, cut)] = line.substr(cut + 1)
	for path in now:
		if _files.get(path, "") != now[path] and not _files.is_empty():
			_pending[path] = true
	_files = now
	fs.scan()
	if plugin != null and plugin.dock != null:
		plugin.dock.refresh_art()
	return true


## path:modified:size of every exported file (not Godot's .import files).
func signature() -> String:
	var parts := PackedStringArray()
	_walk(ROOT, parts)
	return "\n".join(parts)


func _walk(dir: String, out: PackedStringArray) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	da.include_hidden = false
	for name in da.get_directories():
		_walk(dir.path_join(name), out)
	for name in da.get_files():
		if name.ends_with(".import") or name.ends_with(".uid"):
			continue
		var path := dir.path_join(name)
		var file := FileAccess.open(path, FileAccess.READ)
		var size := file.get_length() if file != null else 0
		out.append("%s:%d:%d" % [path, FileAccess.get_modified_time(path), size])


## Reloads changed pictures once Godot has imported them, then changed resources.
func reload_pending() -> void:
	if _pending.is_empty() or EditorInterface.get_resource_filesystem().is_scanning():
		return
	var later := {}
	var pngs  := []
	var rest  := []
	for path in _pending:
		if not FileAccess.file_exists(path):
			continue
		if path.ends_with(".png"):
			if not _fresh_import(path):
				later[path] = true
			else:
				pngs.append(path)
		elif path.ends_with(".tres") or path.ends_with(".res"):
			rest.append(path)
	# Resources point at the pictures: reload those first, into the instances already
	# loaded (and used by scenes), so placed sprites show the new drawing.
	for path in pngs:
		if ResourceLoader.has_cached(path):
			var tex = ResourceLoader.load(path)
			if tex is CompressedTexture2D:
				tex.load(_import_target(path))
	for path in rest:
		if ResourceLoader.has_cached(path):
			ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	_pending = later


## The folder's changes are imported and reloaded.
func settled(folder: String) -> bool:
	for path in _pending:
		if str(path).begins_with(folder + "/"):
			return false
	return true


func asset_count() -> int:
	var da := DirAccess.open(ROOT)
	return 0 if da == null else da.get_directories().size()


## One entry per exported document folder, newest first.
func assets() -> Array:
	var out := []
	var da  := DirAccess.open(ROOT)
	if da == null:
		return out
	for name in da.get_directories():
		out.append(asset(name))
	out.sort_custom(func(a, b): return a.modified > b.modified)
	return out


func asset(name: String) -> Dictionary:
	var dir   := ROOT.path_join(name)
	var info  := {"name": name, "folder": dir, "modified": 0, "tilesets": []}
	var da    := DirAccess.open(dir)
	if da == null:
		info["missing"] = true
		return info

	for file in da.get_files():
		if file.ends_with(".import") or file.ends_with(".uid"):
			continue
		var path := dir.path_join(file)
		info.modified = maxi(info.modified, FileAccess.get_modified_time(path))
		if file.ends_with(".tilemap.tscn"):
			info["tilemap"] = path
		elif file.ends_with(".tileset.tres"):
			info.tilesets.append(path)
		elif file.ends_with(".tscn"):
			info["scene"] = path
		elif file.ends_with(".tres"):
			info["frames"] = path
		elif file.ends_with(".png") and not file.ends_with(".tiles.png"):
			info["sheet"] = path
	if da.dir_exists("items"):
		info["items"] = DirAccess.get_directories_at(dir.path_join("items"))
	if da.dir_exists("kinds"):
		info["kinds"] = DirAccess.get_directories_at(dir.path_join("kinds"))

	var main = info.get("scene", info.get("tilemap", ""))
	info["imported"] = main != "" and _imported(info) and settled(dir)
	if info.imported and info.has("frames"):
		var frames = load(info.frames)
		if frames is SpriteFrames:
			var anims := []
			for anim in frames.get_animation_names():
				anims.append({"name": anim, "frames": frames.get_frame_count(anim), "fps": frames.get_animation_speed(anim), "loop": frames.get_animation_loop(anim)})
			info["animations"] = anims
	return info


## Every picture in the folder is imported as it is now on disk, and the scene loads.
func _imported(info: Dictionary) -> bool:
	var dir := str(info.folder)
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".png") and not _fresh_import(dir.path_join(file)):
			return false
	var main := str(info.get("scene", info.get("tilemap", "")))
	return ResourceLoader.exists(main)


## The picture's imported copy (.godot/imported/...) is at least as new as the picture.
func _fresh_import(png: String) -> bool:
	var target := _import_target(png)
	if target == "" or not FileAccess.file_exists(target):
		return false
	return FileAccess.get_modified_time(target) >= FileAccess.get_modified_time(png)


## Where Godot keeps the imported copy of a picture, from its .import file.
func _import_target(png: String) -> String:
	var cfg := ConfigFile.new()
	if not FileAccess.file_exists(png + ".import") or cfg.load(png + ".import") != OK or not cfg.has_section("remap"):
		return ""
	var target := str(cfg.get_value("remap", "path", ""))
	if target == "":
		for key in cfg.get_section_keys("remap"):
			if str(key).begins_with("path."):
				return str(cfg.get_value("remap", key))
	return target

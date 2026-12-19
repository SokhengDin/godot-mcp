@tool
extends RefCounted
## Pixel Studio art in the project: what arrived in res://pixel_studio/, and waiting for a drawing.

const U := preload("../core/util.gd")

var p


func register(m, plugin) -> void:
	p = plugin

	m.add("pixel_studio_assets",
		"List the drawings Pixel Studio exported into res://pixel_studio/ (its godot_link tool sends each drawing there after every change): per document its scene (<name>.tscn, an AnimatedSprite2D to instance with node_add), SpriteFrames and animations, sheet, tilemap scene and tilesets, items and whether Godot has imported it. With name, waits up to wait seconds for that drawing to arrive (and, with since, for an export newer than that unix time) and be imported, so a drawing made a moment ago can be placed right away.",
		{
			"name"  : U.s("Document name (its folder under res://pixel_studio/) to show or wait for."),
			"wait"  : U.n("Seconds to wait for it to arrive and be imported (default 0, at most 60)."),
			"since" : U.n("Unix time: wait for an export newer than this (for example the time you changed the drawing)."),
		}, [], pixel_studio_assets, true)


func pixel_studio_assets(args: Dictionary):
	var art = p.art
	if not args.has("name") or str(args.name) == "":
		art.check()
		var list : Array = art.assets()
		if list.is_empty():
			return "Nothing in res://pixel_studio/ yet. In Pixel Studio, call godot_link with this project's folder (%s); every drawing then lands here by itself." % ProjectSettings.globalize_path("res://").trim_suffix("/")
		return {"folder": art.ROOT, "assets": list}

	var name  := str(args.name)
	var wait  := clampf(float(args.get("wait", 0)), 0.0, 60.0)
	var since := float(args.get("since", 0))
	var end   := Time.get_ticks_msec() + int(wait * 1000)

	while true:
		art.check()
		art.reload_pending()
		var fs := EditorInterface.get_resource_filesystem()
		var info : Dictionary = art.asset(name)
		var fresh : bool = not info.has("missing") and (since <= 0 or info.modified >= int(since))
		if fresh and info.imported and not fs.is_scanning():
			return info
		if Time.get_ticks_msec() >= end:
			if info.has("missing"):
				return U.err("No drawing named '%s' in res://pixel_studio/ yet. Is the Pixel Studio project linked to this Godot project (godot_link)? Present: %s" % [name, ", ".join(_names(art))])
			info["note"] = "Not imported yet; call again with wait." if not info.imported else "No export newer than since yet."
			return info
		await p.get_tree().create_timer(0.25).timeout
	return null


func _names(art) -> PackedStringArray:
	var out := PackedStringArray()
	for item in art.assets():
		out.append(item.name)
	return out

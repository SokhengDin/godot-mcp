# Godot MCP

An MCP server that runs **inside the Godot editor**, written in plain GDScript.
There is no Node, Python or other process to install: enable the plugin and point
Claude Code (or any MCP client) at it.

Claude can then edit scenes, write and check scripts (GDScript and C#), run the game, read
its errors, take screenshots, press keys in it, and build pixel-art assets, all in your
open editor. Drawings from Pixel Studio land in the project by themselves and are imported
on arrival, so Claude can draw a sprite and put it in the game in one conversation.

Needs Godot **4.5 or newer** (built and tested on 4.8), standard or .NET build.

## Install

1. Copy `addons/godot_mcp/` into your project's `addons/` folder.
2. In Godot: **Project → Project Settings → Plugins** → enable **Godot MCP**.
   The Output panel prints `Godot MCP listening on http://127.0.0.1:6550/mcp`.
3. Connect your AI app from the **MCP** dock:

   - **Claude Desktop:** press **Connect Claude Desktop**, then quit and reopen Claude
     Desktop once. Its chats get the Godot tools while this editor is open. The button adds
     a `godot` entry to Claude Desktop's settings (a backup of the file is kept as
     `claude_desktop_config.json.godot-mcp.bak`) that starts the small relay below with your
     own Godot, so nothing else needs installing.
   - **Claude Code:** press **Copy Claude Code command**, or run:

     ```bash
     claude mcp add --scope user --transport http godot http://127.0.0.1:6550/mcp
     ```

     Start `claude` and run `/mcp`: `godot` shows as connected. The editor must be open.

### The stdio relay

Apps that start a command (Claude Desktop, ChatGPT desktop, Cursor) talk to the editor
through `addons/godot_mcp/relay/stdio_relay.gd`, run by Godot itself with no window:

```bash
<godot> --headless --no-header --path <project> \
        --script res://addons/godot_mcp/relay/stdio_relay.gd -- --port 6550 [--token <token>]
```

While the editor is closed the relay still lists the tools (the editor saves the list in
`.godot/godot_mcp/tools.json`), and each call says to open the editor.

Enabling the plugin also adds an autoload, `McpRuntime`. It lets the editor talk to the
running game (screenshots, input, logs). It does nothing in exported games.

## Settings

The **MCP** dock (right side) shows the server status.

| Setting | Default   | Where |
|---------|-----------|-------|
| Port    | `6550`    | Dock, saved per project (in `.godot/`, not committed). The env var `GODOT_MCP_PORT` overrides it. |
| Token   | none      | Dock. When set, clients must send `Authorization: Bearer <token>`. |

The server listens on `127.0.0.1` only and rejects requests from web pages on other origins.

## Tools (55)

| Group | Tools |
|-------|-------|
| Scenes | `scene_tree` `scene_open` `scene_new` `scene_save` `scene_list_open` |
| Nodes | `node_add` `node_remove` `node_rename` `node_move` `node_duplicate` `node_get` `node_set` `node_groups` `node_select` `signal_connect` `editor_undo` |
| Files | `fs_list` `fs_read` `fs_write` `fs_edit` `fs_write_base64` `fs_search` `fs_move` `fs_delete` `fs_mkdir` |
| Scripts | `script_create` `script_check` `script_check_all` `script_attach` `script_open` |
| Project | `project_info` `project_settings` `input_action` `autoload` `class_docs` `class_search` |
| Run and debug | `game_run` `game_stop` `game_status` `output_get` `output_clear` `editor_screenshot` `game_screenshot` `game_input` `game_tree` `game_eval` `game_pause` |
| Pixel art | `pixel_setup` `image_info` `sprite_frames_create` `tileset_create` `tilemap_paint` `tilemap_read` `pixel_studio_assets` |
| Code | `gdscript_run` |

A few notes:

- **Undo:** every scene edit goes through the editor's undo history, so Ctrl+Z (or `editor_undo`) works. Edits are not on disk until `scene_save`.
- **Node paths** are relative to the edited scene's root: `.` is the root, `Player/Sprite2D` a child.
- **Values** for `node_set`: numbers, strings, `[x, y]` for vectors, `"#ff8800"` for colours, `res://` paths for resources, `"new:RectangleShape2D"` for a new resource, or Godot syntax such as `"Vector2(1, 2)"`. Sub-properties use a colon: `"shape:size"`.
- **Logs:** `output_get` returns prints, warnings and errors from the editor and the running game, with file and line.
- **`gdscript_run`** runs any GDScript in the editor. It is powerful: only connect clients you trust.
- **`fs_delete`** moves files to the system trash.

## Pixel Studio

In Pixel Studio, link the project once with its `godot_link` tool (or File, Export to
Godot, with Export to Godot on change):

```text
godot_link             {"dir": "/Users/me/my-game"}
```

Every drawing is then exported into `res://pixel_studio/<document>/` after each change:
`<document>.tscn` (an AnimatedSprite2D with one animation per tag), the SpriteFrames
`.tres`, the sheet, and for maps a `<document>.tilemap.tscn` with its TileSets. The plugin
watches that folder and imports what arrives right away, even with the editor in the
background, and reloads pictures and SpriteFrames already in use, so placed sprites show
the new drawing.

```text
pixel_studio_assets    {"name": "hero", "wait": 20}        # waits until it is imported
node_add               {"type": "res://pixel_studio/hero/hero.tscn", "parent": ".", "name": "Hero"}
```

## C#

With the Godot .NET build and a C# solution (Project, Tools, C#, Create C# solution):

- `script_create` with a `.cs` path writes `public partial class <FileName> : <extends>`.
- `script_check` on a `.cs` file builds the project with `dotnet build` and lists the
  errors and warnings with file, line and code; `script_check_all` includes them.
- dotnet is looked for in `DOTNET_ROOT`, `/usr/local/share/dotnet`, `/opt/homebrew/bin`,
  `~/.dotnet` and the usual Linux and Windows places, since apps started from the Dock do
  not get the shell's PATH.

## Pixel-art workflow (your own PNGs)

```text
pixel_setup            {"width": 320, "height": 180, "scale": 4}
fs_write_base64        {"path": "res://art/hero.png", "data": "<base64 PNG>"}
sprite_frames_create   {"texture": "res://art/hero.png", "frame_size": [16, 16],
                        "animations": {"idle": {"row": 0, "fps": 6}, "run": {"row": 1, "fps": 10}},
                        "attach_to": "Player/AnimatedSprite2D"}
tileset_create         {"texture": "res://art/tiles.png", "tile_size": [16, 16],
                        "collision": ["all"], "attach_to": "Ground"}
tilemap_paint          {"node": "Ground", "rects": [{"rect": [0, 10, 20, 1], "atlas": [0, 0]}]}
```

## How it works

```text
Claude Code ──HTTP POST /mcp──▶ http_server.gd (TCPServer in the editor)
Claude Desktop ─stdio─▶ relay/stdio_relay.gd (godot --headless --script) ──HTTP──┘
                                   └─ mcp.gd: initialize, tools/list, tools/call
                                        └─ tools/*.gd ── EditorInterface, undo history, files
                                        └─ debugger.gd ──editor debugger──▶ McpRuntime (in the running game)
```

The transport is MCP Streamable HTTP with JSON responses (no SSE stream), protocol
versions 2024-11-05 to 2025-11-25.

## Development

Tests drive a headless editor (`godot --headless --editor --path <project>`) with `curl`
and the official MCP SDKs (stdio through the relay, and HTTP). Screenshots, the dock and the
live refresh of placed sprites need a real display.

## License

MIT

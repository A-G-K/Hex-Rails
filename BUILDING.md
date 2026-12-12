# Building Hex Rails

Referenced from CLAUDE.md.

Export the Windows game (one self-contained .exe, the game data embedded):

```bash
godot --headless --path . --export-release "Windows Desktop" builds/windows/HexRails.exe
```

- Needs the Godot 4.7.2 export templates in `~/.local/share/godot/export_templates/4.7.2.stable/`
  (from the official `Godot_v4.7.2-stable_export_templates.tpz` on the Godot GitHub releases page; only
  `version.txt` and `windows_*_x86_64*.exe` are needed). They're outside `/workspace`, so they're lost when
  the container is rebuilt; ask before downloading them again (about 1.3 GB).
- The preset includes `*.json` (for `data/config.json`) and excludes `tests/*`.
- From Linux the .exe keeps Godot's default icon and version info (`application/modify_resources=false`;
  changing them needs rcedit on Windows).
- Quick check without Windows: `godot --headless --main-pack builds/windows/HexRails.exe --quit-after 300`.


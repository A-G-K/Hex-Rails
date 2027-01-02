# Building Hex Rails

Referenced from CLAUDE.md.

Export the Windows game (one self-contained .exe, the game data embedded):

```bash
godot --headless --path . --export-release "Windows Desktop" builds/windows/HexRails.exe
```

- Needs the Godot 4.7.2 Windows export templates in `builds/templates/4.7.2.stable/` (`version.txt` and
  `windows_*_x86_64*.exe` from the official `Godot_v4.7.2-stable_export_templates.tpz`). The preset points at
  them with `custom_template/release` and `custom_template/debug`, so nothing goes in `~/.local/share/godot`.
  `builds/` is git-ignored; ask the user before downloading them again (about 1.3 GB).
- The preset includes `*.json` (for `data/config/*.json`, `data/mapgen.json`, `data/difficulty.json`) and excludes `tests/*`.
- From Linux the .exe keeps Godot's default icon and version info (`application/modify_resources=false`;
  changing them needs rcedit on Windows).
- Quick check without Windows: `godot --headless --main-pack builds/windows/HexRails.exe --quit-after 300`.


## Versioned builds

`tools/build.sh [version]` makes `builds/<ver>/HexRails-<ver>.exe`; run it before commits (see CLAUDE.md step 4).
From a worktree it links the main checkout's `builds/templates` in for the export (removed afterwards) and moves the build into the main checkout's `builds/<ver>/`.

- Builds always go to the **main checkout's** `builds/<ver>/` (the checkout holding the shared `.git`), even from a
  worktree. Never leave a build inside a worktree; report the main-checkout path.
- On `BUILD OK` commit/push and report the .exe path; on `BUILD FAILED` don't commit, report the error and ask.
- Skip the build for commits that touch nothing under `scripts/`, `scenes/`, `data/` or `assets/` (docs/tooling).
- Agents never download export templates themselves; ask the user.
- The installed Godot 4.4 rewrites ~30 tracked `assets/**/*.import` files during the import check; restore them
  before staging (the /implement-game-version script's `build` and `stage` do it), and stage explicit paths, never `git add -A`.

- Version: the argument; else `vX.Y.Z` from the branch name (`feature/v0.2.3` → `v0.2.3`); else
  `git describe --tags --abbrev=0`. `-dirty` is appended if tracked files have uncommitted changes.
- Checks the templates exist (exits 1 with a message if not), runs the import check, exports, then
  smoke-runs the .exe with `--main-pack ... --quit-after 300`. Script errors fail the build.
- Writes `builds/<ver>/BUILD.txt` (version, git hash, branch, dirty flag, date, `godot --version`).
- The last line is always `BUILD OK <path>` or `BUILD FAILED: <reason>`.

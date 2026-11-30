# CLAUDE.md

Pill tracker plugin for the Noctalia v5 shell (Luau, plugin API 43). Repo root is a Noctalia
plugin *source*: `catalog.toml` + one folder per plugin (`pill-tracker/`).

## Layout

- `pill-tracker/plugin.toml` — manifest: `[[service]]`, `[[widget]]` (bar), `[[panel]]`. No `[[setting]]`s on purpose (see Gotchas).
- `pill-tracker/service.luau` — the only owner of data. Loads/saves `data.json`, computes today's dose, publishes state, sends reminders, handles commands and IPC.
- `pill-tracker/bar.luau` — dot in the bar: white = no pills, red = not taken today, green = taken.
- `pill-tracker/panel.luau` — popup: pill list, "New pill" form, reminder settings view, take/undo button.
- `pill-tracker/translations/{en,ru}.json` — all UI strings via `noctalia.tr`. Keep both files' keys identical.
- `catalog.toml` — source index; required by Noctalia for any source (git or path).
- `tests/ipc-smoke.sh` — end-to-end test against the running shell.

## Architecture

- Bar and panel never write data. They read `noctalia.state` key `pill.state`
  (`{pills=[{id,name,unit,dose,doseB,alt,todayDose}], taken, remind}`) and send commands with
  `noctalia.state.set("pill.cmd", {op=...})`.
- Ops: `add {name,dose,unit,alt,doseB}`, `remove {id}`, `swap {id}`, `take`, `untake`,
  `settings {enabled,hour,minute,every}`. The service validates every op; invalid ones are ignored.
- IPC (keybinds, tests): `noctalia msg plugin halti/pill-tracker:service all take|untake|cmd '<json op>'`.
- Data: `~/.local/state/noctalia/plugins/data/halti/pill-tracker/data.json`
  `{pills=[{id,name,unit,dose,doseB,alt,anchor}], takenDate, nextId, remind}`.
- Alternation: dose A on days where `(date - anchor)` is even, dose B otherwise. Day count =
  difference of local noons / 86400, **rounded** (DST-safe in every zone). Don't go back to
  flooring epoch seconds — it breaks in UTC+12/+13.
- Daily reset is just `takenDate ~= today()`; `update()` runs every 30 s and republishes on date change.

## Data safety rules

- `save()` writes `data.json.tmp` then `renameFile` — keep it atomic; notify on failure.
- `load()` copies an undecodable file to `data.json.broken` before anything can overwrite it,
  drops malformed pill rows, and keeps `nextId > max(id)`.
- Never put a real user's pill names in commits, screenshots or test fixtures. Use demo data
  (`Pill A`, `Vitamin D`) — see `assets/screenshot.png`.

## Noctalia gotchas (learned the hard way)

- API reference: `git -C ~/.local/state/noctalia/plugins/sources/official/repo show HEAD:noctalia.d.luau`.
- Bar icon color: `barWidget.setGlyphColor(color, "script")`. `setColor` only colors text; hex
  colors need mode `"script"`, otherwise a theme role name is expected.
- `ui.toggle` `onChange` value is not a reliable boolean — flip your own state.
- `noctalia.state.watch` fires only on later changes; read the current value with `state.get` at startup.
- Plugins cannot write their own manifest settings (no `setConfig`). Settings declared with
  `[[setting]]` open in the big Noctalia settings window, so reminder settings live in `data.json`
  and are edited in the panel.
- `noctalia msg plugins enable` re-materializes the plugin from the source's **committed** git
  state — local edits to the materialized copy are thrown away.
- A newly added git source may not sync until Noctalia restarts; `noctalia msg plugins update <source>` works once it exists.
- Noctalia resets the data dir's permissions, so `chmod` can't be used to simulate write errors
  (the smoke test blocks `data.json.tmp` with a directory instead).

## Dev loop

Local source for fast iteration (hot reload on file save):

```bash
noctalia msg plugins source add local path ~/noctalia-plugins
noctalia msg plugins enable halti/pill-tracker
```

Only one source may provide `halti/pill-tracker`; remove the other (`noctalia msg plugins source remove <name>`) first.
Logs: `~/.cache/noctalia/noctalia.log` (grep `pill`, `[ERR]`).

## Checks before pushing

1. `noctalia plugins lint pill-tracker` — 0 errors.
2. Service starts cleanly (`started service 'halti/pill-tracker:service'`, no `[ERR]`): its
   built-in asserts cover date math and settings validation and abort the service if broken.
3. `tests/ipc-smoke.sh` — all pass. It backs up and restores your real `data.json`.
4. UI change: open the panel (`noctalia msg panel-open halti/pill-tracker:panel`) and screenshot it
   (`grim -g "$(hyprctl layers -j | ...noctalia-attached-panel...)"`).

## Release

- Bump `version` in **both** `pill-tracker/plugin.toml` and `catalog.toml`.
- Push to `main`, then `noctalia msg plugins update pills` on the machine.
- Commit messages end with the `Co-Authored-By` line; README is English.

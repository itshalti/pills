# CLAUDE.md

Pill tracker plugin for the Noctalia v5 shell (Luau, plugin API 43). Repo root is a Noctalia
plugin *source*: `catalog.toml` + one folder per plugin (`pill-tracker/`).

## Layout

- `pill-tracker/plugin.toml` — manifest: `[[service]]`, `[[widget]]` (bar), `[[panel]]`. No `[[setting]]`s on purpose (see Gotchas).
- `pill-tracker/service.luau` — the only owner of data. Loads/saves `data.json`, computes today's dose, publishes state, sends reminders, handles commands and IPC.
- `pill-tracker/bar.luau` — dot in the bar: white = no pills, red = an intake time passed unmarked, green = nothing overdue. Middle click = take (manifest sets `[widget.actions] middle = "none"` so the click reaches `onMiddleClick`).
- `pill-tracker/panel.luau` — popup with three views: list (cards with one button per intake time, edit, delete-with-confirm), form (create and edit share it), reminder settings.
- `pill-tracker/translations/<lang>.json` — all UI strings via `noctalia.tr`, one file per Noctalia language (29, same codes as `/usr/share/noctalia/assets/translations/`).
- `catalog.toml` — source index; required by Noctalia for any source (git or path).
- `tests/ipc-smoke.sh` — end-to-end test against the running shell.

## Architecture

- A **slot** is one pill × one intake time on a day it is scheduled. Marks are kept only for
  today: `taken["<id>@HH:MM"] = true`, cleared when `day ~= today()`. A slot is *due* once its
  time `<= now` (string compare of `HH:MM`); *overdue* = due and not taken.
- Bar and panel never write data. They read `noctalia.state` key `pill.state`
  (`{pills=[{id,name,unit,dose,doseB,alt,sched,every,days,times,scheduledToday,todayDose,slots=[{time,taken,due}]}], overdue, pending, remind}`)
  and send commands with `noctalia.state.set("pill.cmd", {op=...})`.
- Ops: `add`/`edit {id, name,dose,unit,times,sched,every,days,alt,doseB}`, `remove {id}`, `swap {id}`,
  `mark {id,time}` (toggle one slot), `take` (all overdue slots, else the next upcoming time),
  `untake` (clear today), `settings {enabled,every}`. `validPill` checks every field; invalid ops are ignored.
- `handle()` snapshots `data`, applies the op, and rolls back if `save()` fails, so the UI never shows unsaved state.
- IPC (keybinds, tests): `noctalia msg plugin halti/pill-tracker:service all take|untake|cmd '<json op>'`.
- Data (v2): `~/.local/state/noctalia/plugins/data/halti/pill-tracker/data.json`
  `{pills=[{id,name,unit,dose,doseB,alt,anchor,sched,every?,days?,times}], nextId, remind={enabled,every}, day, taken}`.
  `load()` migrates v1 (no `times`, global `remind.hour/minute`, `takenDate`). Keep that path working.
- Schedules: `daily` (only one that may `alt`), `every` (N ≥ 2 days from `anchor`), `weekdays` (`days` 1=Mon…7=Sun).
  `edit` keeps `anchor` unless the cycle kind changed (sched/alt/every); then it restarts today.
- Day math: `daysBetween` = difference of local noons / 86400, **rounded** (DST-safe in every zone). Don't go
  back to flooring epoch seconds — it breaks in UTC+12/+13.
- `update()` runs every 30 s: resets marks at a new day, republishes when the overdue count changes
  (that's what turns the dot red at an intake time), and sends reminders (immediately when a new slot
  becomes due, then every `remind.every` minutes while anything is overdue).

## Translations

- Language is chosen by Noctalia, not the plugin: `noctalia.tr` reads `translations/<lang>.json`
  for the shell's current language (log line `[i18n] language: …`; override in Settings →
  Appearance → Language). Nothing to sync in code.
- Adding or renaming a key: change **every** file, keep `{placeholders}` identical, then run
  `python3 tests/i18n-check.py` (key + placeholder parity, exits 1 on mismatch).
- `noctalia.trp` only knows one/other plural forms, so phrase numbers neutrally
  ("Каждые {n} дн.", "Overdue: {n}") instead of relying on plurals.
- `panel.default_unit` is the unit prefilled in the new-pill form ("mg", "мг", "毫克").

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
- Bar widgets get `middle = "settings-open-widget"` by default; `onMiddleClick` only fires with
  `[widget.actions] middle = "none"` in the manifest.
- `noctalia msg plugins update` does not restart the running service; disable + enable to load new code.
- The log file is written with a delay of tens of seconds; a line cut off mid-way is not a hang.
  Check the process (`ps`) before assuming noctalia froze.
- The smoke test's "due" checks use times `00:00` (always due) and `23:59` (never due) so they don't
  depend on when it runs. Keep it that way.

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
   `python3 tests/i18n-check.py` — all files OK.
2. Service starts cleanly (`started service 'halti/pill-tracker:service'`, no `[ERR]`): its
   built-in asserts cover date math and settings validation and abort the service if broken.
3. `tests/ipc-smoke.sh` — all pass. It backs up and restores your real `data.json`.
4. UI change: open the panel (`noctalia msg panel-open halti/pill-tracker:panel`) and screenshot it
   (`grim -g "$(hyprctl layers -j | ...noctalia-attached-panel...)"`).

## Release

- Bump `version` in **both** `pill-tracker/plugin.toml` and `catalog.toml`.
- Push to `main`, then `noctalia msg plugins update pills` on the machine.
- Commit messages end with the `Co-Authored-By` line; README is English.

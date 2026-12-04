# pills

A pill tracker plugin for [Noctalia](https://noctalia.dev) (v5, plugin API 43+).

<img src="assets/screenshot.png" alt="Pill Tracker panel" width="300">

- Bar dot: **red** when an intake time has passed and isn't marked, **green** when nothing is overdue, **white** when no pills are set. Left click opens the panel, middle click marks due pills taken.
- Each pill has its own intake times (`08:00, 20:00`); every time is a separate button you tick in the panel.
- Schedules: every day, every N days, or chosen weekdays.
- "Different dose every other day" (daily pills): two doses that alternate strictly day by day (40 / 60 mg…), with no glitches at month boundaries or DST. The ⇄ button swaps which dose is today's.
- Edit pills in place; deleting asks for confirmation.
- Reminders: a notification when an intake time arrives, repeated (interval set under the gear icon) until you mark it.
- UI in all 29 languages Noctalia ships; it follows the shell's language (Settings → Appearance → Language) automatically. Translations are machine-assisted — corrections welcome as PRs to `pill-tracker/translations/`.
- Mark due pills taken from a keybind or script: `noctalia msg plugin halti/pill-tracker:service all take` (`untake` clears today's marks).

Upgrading from 1.x: your pills are kept; the old reminder time becomes each pill's intake time.

## Installation

```bash
noctalia msg plugins source add pills git https://github.com/itshalti/pills
noctalia msg plugins enable halti/pill-tracker
```

If `enable` says the plugin is not found, Noctalia hasn't fetched the source yet: restart Noctalia (or log out and back in) and run `enable` again.

Then: Settings → Bar → add the **Pill Tracker** widget.

Updating:

```bash
noctalia msg plugins update pills
```

### Local (for development)

```bash
git clone https://github.com/itshalti/pills ~/noctalia-plugins
noctalia msg plugins source add local path ~/noctalia-plugins
noctalia msg plugins enable halti/pill-tracker
```

Data (pills, taken flag, reminder settings) is stored in
`~/.local/state/noctalia/plugins/data/halti/pill-tracker/data.json`.

## License

MIT

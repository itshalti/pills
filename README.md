# pills

A pill tracker plugin for [Noctalia](https://noctalia.dev) (v5, plugin API 43+).

<img src="assets/screenshot.png" alt="Pill Tracker panel" width="300">

- Bar dot: **red** until today's pills are marked taken, **green** after "I took my pills". Resets at midnight.
- Panel on click: list of pills and a "+ New pill" button (name, dose, unit).
- "Different dose every other day" toggle: two doses that alternate strictly day by day (40 / 60 mg…), with no glitches at month boundaries. The ⇄ button swaps which dose is today's.
- Reminders (gear icon in the panel): start time and repeat interval — notifications keep coming until you press "I took my pills".
- English and Russian UI.
- Mark pills taken from a keybind or script: `noctalia msg plugin halti/pill-tracker:service all take` (`untake` to undo).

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

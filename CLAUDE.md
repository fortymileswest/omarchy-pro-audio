# CLAUDE.md — Pro Audio (Omarchy plugin)

An Omarchy bar plugin for DAW work: live sample-rate/buffer switching, stereo
metering, a peak-envelope scope, Focusrite Scarlett hardware controls, and
realtime/xrun diagnostics. Target machine runs PipeWire 1.6.8, WirePlumber
0.5.15, Quickshell 0.3.1, Omarchy 4.0.0.alpha, with a Scarlett Solo 4th Gen.

## Architecture

QML stays declarative; all system access goes through one bash backend.

```
Panel.qml      bar widget (WidgetButton) + dropdown panel (KeyboardPanel)
Meter.qml      one channel: zoned bar, peak hold, dBFS readout
BarMeter.qml   compact stereo pair for the bar
WaveScope.qml  scrolling stereo envelope, ring buffer, Canvas, scroll-to-zoom
Model.js       thresholds, colours, formatting, option lists (.pragma library)
bin/pro-audio-ctl   backend: `status` emits ONE JSON object; setters per change
scripts/pro-audio-setup.sh   one-off host tuning, not part of the plugin
```

**Never shell out ad hoc from QML.** One `pro-audio-ctl status` per poll returns
the whole stack state. Adding a field means editing the JSON in `cmd_status`
and reading it off `root.status`. This keeps the panel testable from a terminal:

```bash
bin/pro-audio-ctl status | python3 -m json.tool
bin/pro-audio-ctl quantum 128     # or auto
bin/pro-audio-ctl scarlett direct-monitor 1
```

Metering does **not** go through the backend — it uses Quickshell's native
`PwNodePeakMonitor` (`peaks` is per-channel, `channels` names them). Polling
ALSA for levels would be far more expensive and no more accurate.

## Gotchas that cost real time here

These are all things that fail confusingly rather than loudly.

- **`left` / `right` are FINAL properties on `Item`** (anchor lines). Shadowing
  them gives `Cannot override FINAL property`. This code uses `levelLeft` /
  `levelRight`.
- **`Scope` is a Quickshell type.** A local `Scope.qml` silently loses to
  `Quickshell.Scope` because `import Quickshell` is in scope — the symptom is
  "Cannot assign to non-existent property". Hence `WaveScope.qml`. Check any new
  component name against Quickshell's types.
- **`Ui/Dropdown` assigns `value` imperatively** on selection, destroying a
  plain `value:` binding. Every dropdown here binds through a `Binding` element
  with `restoreMode: Binding.RestoreBindingOrValue` so the control keeps showing
  real system state rather than the last click.
- **`BarIconButton` pins itself to one square icon slot** and paints through a
  fixed 16px optical canvas. Anything wider than a single glyph overflows onto
  the neighbouring widget. Wide bar content must use `WidgetButton` and report a
  measured `fixedWidth` — the bar spaces widgets by the width they claim.
- **IPC handlers go stale after a hot reload.** Saving under
  `~/.config/omarchy/plugins/` reloads the QML but leaves the old `IpcHandler`
  registered, so `omarchy-shell pro-audio open` hits a dead handler. Use
  `omarchy restart shell` when scripting; clicking the widget always works.
- **`pw-metadata` prints `allowed-rates` comma-separated** (`[ 44100, 48000 ]`).
  A `[0-9 ]+` pattern stops at the first comma and silently reports one rate.
- **Scarlett controls must be matched by control NAME, not `numid`.** Numids
  shift between firmware revisions, and names carry channel numbers that differ
  across the range. Note `Firmware Version` is a prefix of `Minimum Firmware
  Version` — disambiguate or you read the wrong one.
- **Restarting PipeWire relocates the default sink.** WirePlumber re-picks from
  whatever enumerated first, and USB loses to on-board HDMI. Always capture the
  default sink before a restart and restore it after — this presents to the user
  as "the audio just stopped".
- **WirePlumber re-applies its profile policy on restart**, so a card profile set
  beforehand is simply undone. Set profiles *after* the restart.

## Conventions

Match the built-in panels in `/usr/share/omarchy/shell/plugins/panels/` —
`audio/Panel.qml` is the closest reference. Use `qs.Ui` components
(`PanelSectionHeader`, `PanelSeparator`, `Dropdown`, `Toggle`, `PanelSlider`)
and `Style.space()` / `Style.font.*` rather than raw pixels. Colours come from
`root.bar.foreground`; the meter green/orange/red in `Model.js` is the one
deliberate exception, because there the colour *is* the reading.

`/usr/share/omarchy/` is read-only — read it freely, never edit it.

## Verifying a change

```bash
omarchy restart shell && sleep 6
journalctl --user -b --since "20 seconds ago" -t omarchy-shell \
  | grep -iE 'pro-audio|TypeError|unavailable|Cannot' | grep -v IpcHandler
```

Empty output means it loaded. QML errors here are warnings, not crashes — the
widget just silently fails to appear, so always check the log after editing QML.

Host state: `scripts/pro-audio-setup.sh --verify-only` (read-only, changes
nothing).

## Safety

- Never toggle **48V phantom power** to test. It can damage ribbon mics.
- Restarting PipeWire drops every client's connection; some apps don't reconnect.
- Changing the Scarlett card profile renames every node in the graph, which
  breaks DAW routing pinned to the old names. `--pro-audio` is opt-in for this
  reason.

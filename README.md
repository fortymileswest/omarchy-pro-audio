# Pro Audio — Omarchy bar plugin

Low-latency audio control for DAW work on Omarchy: live sample-rate and
buffer-size switching, stereo metering, Focusrite Scarlett hardware controls,
and the diagnostics that actually predict dropouts.

![bar widget: headphone glyph, stereo meter, current latency](#)

## What it shows

**In the bar** — a headphone glyph, a live stereo output meter, and the current
round-trip latency (`5.33 ms`). Click to open the panel.

**In the panel**

| Section | What it does |
|---|---|
| Engine | Sample rate and buffer size, switched live via `pw-metadata` — no daemon restart, no dropped clients |
| Output | Stereo peak meters with dBFS readout, plus a scrolling envelope scope |
| Input | One meter per source channel, so a mono source never shows a dead second meter |
| Interface | Direct Monitor, 48V phantom, Air, and Inst/Line — straight to the `scarlett2` ALSA controls |
| Status | Realtime priority, xruns, DSP load, clock sync, firmware |

Meters are green below −6 dBFS, orange to −1 dBFS, red above. Those colours are
the one place the panel ignores the theme's monochrome palette: the colour *is*
the reading.

The scope draws a single green trace against centre and ±6 dBFS guide lines —
those lines carry the level reference so the trace itself doesn't have to. It
opens on a ~2.5 s window, enough for a few bars at normal tempos; scroll over it
to change the span. The window is specified in seconds and converted to samples
from the measured capture rate, so it stays the same duration when the buffer
size changes. Once you scroll, the span is yours and won't be recalibrated.

The panel leads with a red banner whenever PipeWire lacks realtime priority,
because no buffer setting below it is trustworthy while the graph is on the
normal scheduler.

## Requirements

- PipeWire (tested on 1.6.8) and WirePlumber
- Quickshell 0.3.x — uses `PwNodePeakMonitor` for metering
- Optional: a Focusrite Scarlett on the `scarlett2` driver (mainline kernel).
  Without one, the Interface section simply hides itself.

## Install

```bash
ln -s /path/to/this/repo ~/.config/omarchy/plugins/io.github.fortymileswest.pro-audio
omarchy bar put io.github.fortymileswest.pro-audio --section right
```

Saving any file under `~/.config/omarchy/plugins/` hot-reloads the plugin. Note
that a reload leaves the old IPC handler registered, so `omarchy-shell pro-audio
open` may hit a stale handler until `omarchy restart shell` — clicking the bar
widget always works.

## Settings

Both live in the widget's `shell.json` entry:

- `showLatencyInBar` (default `true`) — show the latency figure beside the meter
- `pollIntervalSec` (default `2`) — status refresh cadence while open

## Layout

```
manifest.json          plugin metadata and settings schema
Panel.qml              bar widget + dropdown panel
Meter.qml              one channel: zoned bar, peak hold, dBFS readout
BarMeter.qml           the compact stereo pair for the bar
WaveScope.qml          scrolling stereo envelope, scroll to zoom
Model.js               thresholds, colours, formatting, option lists
bin/pro-audio-ctl      backend: one JSON object per poll, one setter per change
scripts/pro-audio-setup.sh   one-off host tuning (see below)
```

The QML never shells out ad hoc. `pro-audio-ctl status` returns the entire
audio-stack state as one JSON object per poll, and every change goes through one
of its subcommands, which keeps the QML declarative and the panel testable from
a terminal:

```bash
bin/pro-audio-ctl status | python3 -m json.tool
bin/pro-audio-ctl quantum 128      # or: auto
bin/pro-audio-ctl rate 44100       # or: auto
bin/pro-audio-ctl scarlett direct-monitor 1
```

Scarlett controls are located by matching the control *name*, never a hardcoded
`numid` — numids shift between firmware revisions, and the names carry channel
numbers that differ across the Scarlett range.

## Host setup

`scripts/pro-audio-setup.sh` is separate from the plugin and only needs running
once. It installs `realtime-privileges` and joins the `realtime` group (the fix
that actually matters), writes a PipeWire clock fragment, aligns REAPER's sample
rate, and installs `alsa-scarlett-gui`.

```bash
./scripts/pro-audio-setup.sh              # apply
./scripts/pro-audio-setup.sh --verify-only # report, change nothing
```

Flags: `--quantum N`, `--rate N`, `--no-reaper`, `--no-gui`, `--pro-audio`.

The group change only takes effect on a **fresh login** — a restarted service
inherits limits from the session that spawned it.

`--pro-audio` is off by default. The stock UCM profile already exposes the output
and every input as separately named sources and works fine; Pro Audio's gain is
marginal on a 2-in/2-out interface while it renames every node in the graph,
which silently breaks any DAW routing pinned to the current names.

## Known limits

- The scope plots the **peak envelope**, not the PCM waveform. It shows the shape
  of the dynamics, not the shape of the wave, because `PwNodePeakMonitor` reports
  one magnitude per channel per tick. A sample-accurate scope would need a
  capture stream on the sink monitor — deliberately not done, since this is meant
  to run on a machine that is trying to track audio.
- Output metering is stereo only.
- Scope detail is bounded by how often `PwNodePeakMonitor` emits, which follows
  the graph's quantum. Every update is captured, so it is as detailed as the
  source allows, but a smaller buffer yields a finer trace.
- The Interface section is written against a Scarlett Solo 4th Gen. Other
  Scarletts expose the same control names and should work, but are untested.

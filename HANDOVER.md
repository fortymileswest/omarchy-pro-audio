# Handover — Pro Audio Omarchy plugin

Status as of 2026-08-29. Written for whoever picks this up next, including a
future session with no memory of building it.

## Where things stand

The plugin is **feature-complete and running** on the author's machine. It is
installed by symlink:

```
~/.config/omarchy/plugins/io.github.fortymileswest.pro-audio -> this repo
```

and placed on the bar's right section (`omarchy bar put io.github.fortymileswest.pro-audio
--section right`). Because the symlink points at `/run/media/...`, the plugin
disappears if that drive is unmounted. Copy the directory in instead if that
matters.

## Verified working

Each of these was confirmed against real hardware, not just assumed:

- **Live buffer switching** — 1024 → 256 → 128 and back, no daemon restart and
  no dropped clients (21.33 → 5.33 → 2.67 ms).
- **Sample rate list** — all six allowed rates (44.1 through 192 kHz) parse and
  populate the dropdown.
- **Meters** — output stereo and per-channel input, driven by
  `PwNodePeakMonitor`, colour-zoned with peak hold.
- **Scarlett controls** — Direct Monitor, Air, and Inst/Line were each toggled
  on and confirmed reading back, then restored to their original values.
  **Phantom power was deliberately never tested** (48V can damage ribbon mics);
  the code path is identical to the others but is unexercised.
- **Diagnostics** — realtime status, xruns, DSP load, clock sync, and firmware
  (2417 against a driver minimum of 2115) all read correctly.
- **Bar widget** — glyph, stereo meter, latency; measured width, no overlap.

## Not verified

- The **final two scope changes** (single-green trace, time-based 2.5 s default
  window) load without QML errors but were never seen rendered — scripted IPC
  would not hold the panel open long enough to screenshot. Open the panel and
  look before trusting them.
- **Phantom power**, as above.
- Any **Scarlett other than a Solo 4th Gen**. Control names should match across
  the range but this is untested.

## Outstanding

1. **Realtime privileges need a logout/reboot.** `pro-audio-setup.sh` installed
   `realtime-privileges` and joined the `realtime` group, but a restarted service
   inherits limits from the session that spawned it. Until then PipeWire runs
   `SCHED_OTHER` and the panel shows a red banner. After rebooting:

   ```bash
   ./scripts/pro-audio-setup.sh --verify-only
   ```

   Expect `CLS=FF` with a non-zero `RTPRIO` on `data-loop.0`. It was already
   stable at 128/2.67 ms with 0 xruns *without* realtime, so it should be
   comfortable once scheduling is correct.

2. **A silent-output issue was open at handover, and it is not software.** The
   Scarlett's own hardware level meter showed live signal tracking playback, the
   PipeWire graph was `RUNNING` with the stream routed correctly, and the device
   mixer path was intact (`PCM 1 → Mixer Input 01 → Mix A → Analogue Output 01`).
   Everything in software checks out, so the cause is physical — front-panel
   monitor knob or which jack is used. Do not go looking for a software fix
   before re-checking that.

## Possible next steps

- **A true oscilloscope.** The current scope plots the peak envelope, not the
  waveform, because `PwNodePeakMonitor` gives one magnitude per channel per
  update. A sample-accurate version would need `pw-cat --record` on the sink
  monitor, downsampled by a helper to a min/max envelope per column and streamed
  as JSON lines. Feasible, but it adds a capture stream to the graph — keep it
  active only while the panel is open.
- **Publishing.** Already carries the community id form,
  `io.github.fortymileswest.pro-audio`. If it is ever renamed again, the id in
  `manifest.json`, the `moduleName` in `Panel.qml`, the symlink under
  `~/.config/omarchy/plugins/`, and the `shell.json` bar entry all have to move
  together — miss one and the widget silently vanishes from the bar.
- **Wider hardware support.** The Interface section hides itself when no Scarlett
  is present, so other interfaces degrade gracefully but gain nothing.

## Read first

`CLAUDE.md` lists the gotchas that cost the most time — FINAL `left`/`right`
properties, the `Scope` name collision, `Dropdown`'s imperative `value`
assignment, `BarIconButton`'s fixed slot, stale IPC after hot reload, and the
PipeWire-restart behaviours that present as broken audio. Read it before editing
QML; every one of those fails quietly rather than loudly.

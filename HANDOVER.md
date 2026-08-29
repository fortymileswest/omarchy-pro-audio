# Handover — Pro Audio Omarchy plugin

Status as of 2026-08-30. Written for whoever picks this up next, including a
future session with no memory of building it. The 2026-08-30 session was the
first boot after the machine was rebooted for realtime privileges; see
"Session 2026-08-30" below, which supersedes parts of the original handover.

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

1. **The default sink does not reliably stay on the Scarlett. Check this
   first — before anything else.** WirePlumber's saved state had an explicit
   *configured* default pinning the on-board HDMI:

   ```
   default.configured.audio.sink=alsa_output.pci-0000_66_00.1.hdmi-stereo
   ```

   A configured default overrides priority ranking, so the Scarlett lost
   despite scoring far higher (`priority.session` 1100 against HDMI's 696).
   This presents exactly as "audio is not working": streams link to
   `BenQ LCD:playback_FL/FR`, the Scarlett's `pcm0p` stays `closed`, and sound
   comes out of the monitor's speakers. Set with `wpctl set-default 44` (the
   state file is written lazily, so allow a few seconds before reading it back).

   Treat this as watching, not closed: during the session the default flipped
   back to HDMI on its own at least once after being set. What moved it was
   never identified. If it recurs, the durable fix is a WirePlumber rule rather
   than `wpctl`, since `wpctl` only writes the same sticky preference that keeps
   losing.

   ```bash
   wpctl status | sed -n '/Sinks:/,/Sources:/p'          # which line has the *
   grep configured.audio.sink ~/.local/state/wireplumber/default-nodes
   ```

2. **Writing the Scarlett's output routing appears to be needed after the device
   reopens, but this is not fully pinned down.** Early in the session, with
   playback explicitly targeted at the Scarlett (`pw-play --target 44`), the
   graph was correct and PipeWire was measurably delivering audio — a capture of
   the sink monitor read -24.7 dBFS peak, exactly the -20 dBFS test tone times
   the 0.59 sink volume — yet the interface was silent and its hardware meter's
   mixer legs never moved. Every control read correct and at unity gain:

   ```
   PCM 1 -> Mixer Input 01 -> Mix A Input 01 (0.00 dB) -> Analogue Output 01
   PCM 2 -> Mixer Input 02 -> Mix B Input 02 (0.00 dB) -> Analogue Output 02
   ```

   Rewriting `Analogue Output 01/02` (to `PCM 1`/`PCM 2` and straight back to
   `Mix A`/`Mix B`) restored audio, confirmed by ear. The values were identical
   before and after — only the act of writing them changed anything, which points
   at the device holding routing state that the driver's cached control values do
   not reflect after a reopen.

   **Caveat, and the reason this is not marked solved:** the default-sink problem
   in item 1 was discovered later and can produce the same symptom. Some of the
   silence attributed to stale routing may simply have been audio going to HDMI.
   The one observation that resists that explanation is the pair of `--target 44`
   tests, which bypassed the default sink entirely and still went from silent to
   audible across nothing but a routing rewrite. Re-test both mechanisms
   independently before building anything automatic.

   A re-assert, if it proves necessary:

   ```bash
   amixer -c 0 sset 'Analogue Output 01' 'Mix A'
   amixer -c 0 sset 'Analogue Output 02' 'Mix B'
   ```

   Note that a udev rule is the *wrong* tool if the trigger turns out to be
   PipeWire's idle suspend (default 5 s, `session.suspend-timeout-seconds`):
   udev fires on USB add/remove, not on ALSA close/reopen, so it would miss it.

3. **The panel misreports the sample rate.** `pro-audio-ctl status` reported
   `rate: 48000` while the device was actually open at 44100
   (`/proc/asound/card0/pcm0p/sub0/hw_params`). `cmd_status` reads the graph's
   `clock.rate` rather than the device's live rate, so adaptive rate switching is
   invisible in the panel. Real bug, not yet fixed.

## Session 2026-08-30

The reboot promised in the original handover happened. What it fixed, what it
broke, and what turned out to be misdiagnosed.

### Resolved

- **Realtime privileges — now working.** `pro-audio-ctl status` reports
  `rt: {threads: 1, priority: 88, ok: true}` with 0 xruns at 256/5.33 ms. The
  red banner condition is gone. Original outstanding item 1 is closed.

- **The plugin did not load at boot.** The bar scanned plugins at 00:02:33; the
  data drive did not mount until 00:04:09, roughly 96 seconds later, because it
  was mounted by hand from Nautilus's "Other Locations". `/dev/nvme0n1p1` had no
  `/etc/fstab` entry at all, so udisks2 only ever mounted it on demand, always
  after the session was up. The symlink under `~/.config/omarchy/plugins/` was
  therefore dangling at scan time and the widget silently vanished — no error in
  the journal, exactly the failure mode this document warns about.

  Fixed by adding a boot-time mount at the same path, so the symlink and every
  other reference to `/run/media/...` keep working unchanged:

  ```
  UUID=6729b103-1b73-40d9-af0e-74655f986ed9	/run/media/fortymileswest/data	ext4	rw,nosuid,nodev,relatime,nofail,x-systemd.device-timeout=10,x-gvfs-show	0 2
  ```

  `nosuid,nodev` mirrors what udisks2 applied; `nofail` plus the device timeout
  keeps a failed disk from dropping the machine into emergency mode;
  `x-gvfs-show` keeps the drive visible in the Nautilus sidebar rather than
  turning it into an invisible system mount. `findmnt --verify` passes. A backup
  of the previous fstab sits in `/etc/fstab.bak.*`.

  **Not yet verified across a reboot.** On the next boot, confirm the mount
  precedes the shell:

  ```bash
  journalctl -b | grep -E 'nvme0n1p1|omarchy-shell.*Configuration Loaded'
  ```

### Corrected from the previous handover

The original handover concluded the silent output was physical — "the cause is
physical — front-panel monitor knob or which jack is used. Do not go looking for
a software fix before re-checking that." **That was wrong**, and it cost time.
Audio was restored twice by software alone (a routing rewrite, and moving the
default sink off HDMI) without touching the hardware. The note claiming the
Scarlett's hardware meter showed live signal tracking playback was most likely
reading the *input* meter legs: in this session the mic-input legs wander
constantly whether or not anything is playing, which is easy to misread as
playback.

Method that settled it, worth reusing — it separates "PipeWire thinks it sent
audio" from "the device received it":

```bash
# Is PipeWire actually delivering non-silent samples to the sink?
pw-play --target <sink-id> tone.wav & sleep 0.8
timeout 2 pw-record --target <sink-id> mon.wav      # then measure peak dBFS
# Did the device receive it? 12 values, one per routing source.
amixer -c 0 cget numid=46                            # 'Level Meter'
```

### Not a bug

- **The bar meter already follows any output device.** It binds
  `PwNodePeakMonitor.node` to `Pipewire.defaultAudioSink` and reads
  `peaks[0]/peaks[1]` with no Scarlett-specific assumption, so HDMI (plain
  stereo `[FL, FR]`) meters fine. Reports of it not metering HDMI were the
  widget being absent from the bar entirely — the mount problem above, not the
  metering code.

### Unrelated desktop observations

Recorded only so they are not re-investigated as plugin faults:

- Nautilus's icons changed because the Solitude theme sets
  `icons.theme = Yaru-sage-dark`. Working as intended.
- Windows have no titlebar because `~/.config/hypr/floating-mode.lua` sets
  `plugin:hyprbars:enabled = false`; the Floating Mode plugin only draws
  titlebars while Floating Mode is active. `hyprbars` itself loads fine. Not
  caused by the theme change.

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

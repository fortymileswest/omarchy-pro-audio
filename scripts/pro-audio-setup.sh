#!/usr/bin/env bash
#
# pro-audio-setup.sh -- bring this machine's PipeWire graph up to DAW standard.
#
# Written against the state found on 2026-08-29:
#   - PipeWire 1.6.8 / WirePlumber 0.5.15, no PulseAudio, no JACK daemon
#   - Focusrite Scarlett Solo 4th Gen on USB (scarlett2 driver, full mixer)
#   - PipeWire running entirely SCHED_OTHER because rtkit is absent and the
#     user's rtprio/memlock rlimits are 0/8MB
#
# Every step is idempotent -- re-running changes nothing that is already correct.
# The privileged steps are grouped up front so there is a single sudo prompt.
#
# Usage:  ./pro-audio-setup.sh [--quantum N] [--rate N] [--no-reaper] [--no-gui] [--verify-only]

set -uo pipefail

QUANTUM=256
RATE=48000
ALLOWED_RATES="44100 48000 88200 96000 176400 192000"
DO_REAPER=1
DO_GUI=1
VERIFY_ONLY=0

# Off by default. On this machine the stock UCM profile ("HiFi (Line1, Line2,
# Mic1, Mic2)") already exposes the output plus every input as separately named
# sources, and it works. Pro Audio's gain over that is marginal for a 2-in/2-out
# interface, while it renames every node in the graph -- which silently breaks
# any DAW routing, script, or default already pinned to the current names.
# Opt in with --pro-audio when that trade is actually wanted.
DO_PRO_AUDIO=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --quantum)     QUANTUM="$2"; shift 2 ;;
    --rate)        RATE="$2"; shift 2 ;;
    --no-reaper)   DO_REAPER=0; shift ;;
    --no-gui)      DO_GUI=0; shift ;;
    --pro-audio)   DO_PRO_AUDIO=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    -h|--help)     sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
PW_FRAGMENT="$CONFIG_HOME/pipewire/pipewire.conf.d/99-lowlatency.conf"
REAPER_INI="$CONFIG_HOME/REAPER/reaper.ini"

bold()  { printf '\033[1m%s\033[0m\n' "$*"; }
ok()    { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn()  { printf '  \033[33m!\033[0m %s\n' "$*"; }
fail()  { printf '  \033[31m✗\033[0m %s\n' "$*"; }
step()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

needs_relogin=0

# ---------------------------------------------------------------------------
# 1. Realtime scheduling privileges
#
# This is the step that actually matters. PipeWire asks for SCHED_FIFO prio 88
# via module-rt, which tries two routes: RTKit over D-Bus, then plain setrlimit.
# With rtkit absent and the hard rtprio limit at 0, both fail and the audio
# thread ends up on the normal scheduler competing with everything else.
#
# realtime-privileges ships /etc/security/limits.d/99-realtime-privileges.conf
# granting the `realtime` group rtprio 98 and unlimited memlock.
# ---------------------------------------------------------------------------
setup_realtime() {
  step "Realtime scheduling privileges"

  if pacman -Qq realtime-privileges >/dev/null 2>&1; then
    ok "realtime-privileges already installed"
  else
    echo "  installing realtime-privileges..."
    if sudo pacman -S --needed --noconfirm realtime-privileges; then
      ok "realtime-privileges installed"
    else
      fail "could not install realtime-privileges"
      return 1
    fi
  fi

  if id -nG "$USER" | tr ' ' '\n' | grep -qx realtime; then
    ok "$USER is in the realtime group"
  else
    if sudo usermod -aG realtime "$USER"; then
      ok "added $USER to the realtime group"
      needs_relogin=1
    else
      fail "could not add $USER to the realtime group"
      return 1
    fi
  fi

  # The audio group governs direct /dev/snd access, which matters if REAPER is
  # ever pointed at ALSA directly rather than going through PipeWire.
  if id -nG "$USER" | tr ' ' '\n' | grep -qx audio; then
    ok "$USER is in the audio group"
  else
    sudo usermod -aG audio "$USER" && { ok "added $USER to the audio group"; needs_relogin=1; }
  fi
}

# ---------------------------------------------------------------------------
# 1b. alsa-scarlett-gui
#
# Nothing depends on this. The scarlett2 controls are already live in the kernel
# and both this script and the Omarchy panel drive them through amixer directly.
# It earns its place for the two things the ALSA CLI cannot do: flashing signed
# Focusrite firmware (hence its openssl dependency), and acting as the reference
# UI for the controls the panel wraps -- same author as the kernel driver.
#
# It lives in the `extra` repo, so no AUR helper is involved. Kept next to the
# realtime step so both sudo calls land inside one authentication window.
# ---------------------------------------------------------------------------
setup_gui() {
  step "alsa-scarlett-gui"

  if ! pactl list cards short 2>/dev/null | grep -qiE 'Focusrite|Scarlett'; then
    warn "no Scarlett detected -- skipping GUI install"
    return 0
  fi

  if pacman -Qq alsa-scarlett-gui >/dev/null 2>&1; then
    ok "alsa-scarlett-gui already installed ($(pacman -Q alsa-scarlett-gui | awk '{print $2}'))"
    return 0
  fi

  echo "  installing alsa-scarlett-gui..."
  if sudo pacman -S --needed --noconfirm alsa-scarlett-gui; then
    ok "alsa-scarlett-gui installed -- launch with: alsa-scarlett-gui"
  else
    # Deliberately not fatal. Every functional change this script makes is
    # independent of the GUI, so a failure here must not abort the rest.
    warn "could not install alsa-scarlett-gui (non-fatal, nothing depends on it)"
  fi
}

# ---------------------------------------------------------------------------
# 2. PipeWire clock configuration
#
# Dropped in as a conf.d fragment rather than editing the shipped pipewire.conf,
# so a package update never clobbers it and removing the file fully reverts.
# ---------------------------------------------------------------------------
setup_pipewire() {
  step "PipeWire clock configuration"

  mkdir -p "$(dirname "$PW_FRAGMENT")"

  local rates_list
  rates_list="$(echo "$ALLOWED_RATES" | sed 's/ / /g')"

  local new
  new=$(cat <<EOF
# Low-latency / DAW tuning -- written by pro-audio-setup.sh
# Delete this file and restart PipeWire to return to stock behaviour.
context.properties = {
    # allowed-rates lets the graph follow a session's native rate instead of
    # resampling everything into one fixed clock.
    default.clock.rate          = $RATE
    default.clock.allowed-rates = [ $rates_list ]

    # $QUANTUM/$RATE = $(awk "BEGIN{printf \"%.2f\", $QUANTUM/$RATE*1000}") ms per period.
    default.clock.quantum       = $QUANTUM
    default.clock.min-quantum   = 32
    default.clock.max-quantum   = 2048
}
EOF
)

  if [[ -f $PW_FRAGMENT ]] && [[ "$(cat "$PW_FRAGMENT")" == "$new" ]]; then
    ok "clock fragment already current ($QUANTUM @ $RATE)"
  else
    printf '%s\n' "$new" > "$PW_FRAGMENT"
    ok "wrote $PW_FRAGMENT ($QUANTUM @ $RATE)"
  fi
}

# ---------------------------------------------------------------------------
# 3. Scarlett -> Pro Audio profile
#
# The HiFi UCM profile presents cooked, remapped stereo streams. Pro Audio hands
# over every channel raw with no conversion layer, which is what a DAW wants.
# Card name carries the serial, so it is matched by pattern rather than hardcoded.
# ---------------------------------------------------------------------------
setup_interface() {
  step "Audio interface profile"

  local card
  card=$(pactl list cards short 2>/dev/null | awk '/Focusrite|Scarlett/ {print $2; exit}')

  if [[ -z $card ]]; then
    warn "no Focusrite/Scarlett card found -- is it plugged in?"
    return 0
  fi

  local current
  current=$(pactl list cards 2>/dev/null \
            | awk -v c="$card" '$0 ~ "Name: "c {f=1} f && /Active Profile:/ {print $3; exit}')

  if [[ $current == "pro-audio" ]]; then
    ok "$card already on pro-audio"
  elif pactl set-card-profile "$card" pro-audio 2>/dev/null; then
    ok "$card switched from '$current' to pro-audio"
  else
    warn "could not switch $card to pro-audio (was: $current)"
  fi
}

# ---------------------------------------------------------------------------
# 4. REAPER sample rate
#
# REAPER was set to 44100 while the graph ran at 48000, so every session was
# being resampled. Only touched while REAPER is closed -- it rewrites reaper.ini
# wholesale on exit and would discard an edit made underneath it.
# ---------------------------------------------------------------------------
setup_reaper() {
  step "REAPER sample rate"

  [[ -f $REAPER_INI ]] || { warn "no reaper.ini at $REAPER_INI -- skipping"; return 0; }

  if pgrep -x reaper >/dev/null 2>&1; then
    warn "REAPER is running -- close it and re-run, or set the rate in its own prefs"
    return 0
  fi

  local current
  current=$(grep -oP '^linux_audio_srate=\K.*' "$REAPER_INI" 2>/dev/null | head -1)

  if [[ $current == "$RATE" ]]; then
    ok "REAPER already at $RATE Hz"
    return 0
  fi

  cp -n "$REAPER_INI" "$REAPER_INI.bak-$(date +%Y%m%d)" 2>/dev/null
  if grep -q '^linux_audio_srate=' "$REAPER_INI"; then
    sed -i "s/^linux_audio_srate=.*/linux_audio_srate=$RATE/" "$REAPER_INI"
  else
    printf 'linux_audio_srate=%s\n' "$RATE" >> "$REAPER_INI"
  fi
  ok "REAPER sample rate ${current:-unset} -> $RATE (backup alongside reaper.ini)"
}

# ---------------------------------------------------------------------------
# 5. Restart the graph so the new clock config is picked up
# ---------------------------------------------------------------------------
restart_pipewire() {
  step "Restarting PipeWire"

  # A restart tears down the whole graph, and WirePlumber then re-picks a default
  # output from whatever has enumerated by that point. USB devices come back
  # slower than the on-board HDMI codec, so without this the default silently
  # lands on HDMI and the speakers go quiet -- which looks exactly like the
  # script having broken the audio.
  local previous_sink
  previous_sink=$(pactl get-default-sink 2>/dev/null)

  systemctl --user restart pipewire pipewire-pulse wireplumber

  # The socket hands the daemon back almost immediately, but ALSA cards take
  # longer. Wait for the graph, then for the card itself, rather than guessing
  # at a sleep -- everything after this reads device state.
  local _
  for _ in $(seq 1 20); do
    pw-cli info 0 >/dev/null 2>&1 && break
    sleep 0.25
  done
  for _ in $(seq 1 40); do
    pactl list sinks short 2>/dev/null | grep -q . && break
    sleep 0.25
  done

  if [[ -n $previous_sink ]]; then
    # Wait for the specific sink to return before restoring it; asking for a
    # sink that has not enumerated yet fails silently.
    for _ in $(seq 1 40); do
      pactl list sinks short 2>/dev/null | awk '{print $2}' | grep -qx "$previous_sink" && break
      sleep 0.25
    done
    if pactl list sinks short 2>/dev/null | awk '{print $2}' | grep -qx "$previous_sink"; then
      local now
      now=$(pactl get-default-sink 2>/dev/null)
      if [[ $now != "$previous_sink" ]]; then
        pactl set-default-sink "$previous_sink" 2>/dev/null \
          && ok "restored default output (was moved to ${now:-unknown})"
      else
        ok "default output unchanged"
      fi
    else
      warn "previous default output did not come back: $previous_sink"
    fi
  fi

  ok "PipeWire restarted"
}

# ---------------------------------------------------------------------------
# 6. Verify
# ---------------------------------------------------------------------------
verify() {
  step "Verification"

  # --- realtime ---
  local rtprio memlock
  rtprio=$(ulimit -r 2>/dev/null)
  memlock=$(ulimit -l 2>/dev/null)
  if [[ ${rtprio:-0} -gt 0 ]]; then
    ok "rtprio limit: $rtprio (memlock: $memlock)"
  else
    fail "rtprio limit is $rtprio -- realtime not yet active in THIS shell"
    [[ $needs_relogin -eq 1 ]] && warn "expected: group change needs a full logout"
  fi

  # --- actual thread scheduling, the ground truth ---
  local pid rt_threads
  pid=$(pgrep -x pipewire | head -1)
  if [[ -n $pid ]]; then
    rt_threads=$(ps -L -o cls=,rtprio= -p "$pid" 2>/dev/null | awk '$1=="FF"||$1=="RR"' | wc -l)
    if [[ $rt_threads -gt 0 ]]; then
      ok "PipeWire has $rt_threads realtime thread(s)"
      ps -L -o tid,cls,rtprio,comm -p "$pid" 2>/dev/null | sed 's/^/      /'
    else
      fail "PipeWire still has no realtime threads"
      ps -L -o tid,cls,rtprio,comm -p "$pid" 2>/dev/null | sed 's/^/      /'
    fi
  fi

  # --- clock ---
  local q r
  q=$(pw-metadata -n settings 2>/dev/null | grep -oP "clock.quantum' value:'\K[0-9]+")
  r=$(pw-metadata -n settings 2>/dev/null | grep -oP "clock.rate' value:'\K[0-9]+")
  if [[ -n $q && -n $r ]]; then
    ok "clock: $q @ $r Hz = $(awk "BEGIN{printf \"%.2f\", $q/$r*1000}") ms per period"
  fi
  pw-metadata -n settings 2>/dev/null | grep -oP "allowed-rates' value:'\K[^']+" \
    | sed 's/^/      allowed rates: /'

  # --- interface ---
  # Matched on exact fields rather than a substring, and the whole profile name
  # is kept: these names contain spaces and parentheses, so taking $3 truncates
  # "HiFi (Line1, Line2, Mic1, Mic2)" down to a bare "HiFi".
  local card prof
  card=$(pactl list cards short 2>/dev/null | awk '/Focusrite|Scarlett/ {print $2; exit}')
  if [[ -n $card ]]; then
    prof=$(pactl list cards 2>/dev/null | awk -v c="$card" '
      $1 == "Name:" { f = ($2 == c); next }
      f && $1 == "Active" && $2 == "Profile:" { sub(/^[[:space:]]*Active Profile:[[:space:]]*/, ""); print; exit }
    ')
    if [[ -z $prof || $prof == "off" ]]; then
      fail "Scarlett profile: ${prof:-unknown} -- the card has no active profile"
    elif [[ $DO_PRO_AUDIO -eq 1 && $prof != "pro-audio" ]]; then
      warn "Scarlett profile: $prof (--pro-audio was requested but did not stick)"
    else
      ok "Scarlett profile: $prof"
    fi
  fi

  # --- default output ---
  # Called out explicitly because a restart silently relocating this is the one
  # failure here that presents as "the audio just stopped".
  local defsink
  defsink=$(pactl get-default-sink 2>/dev/null)
  if [[ -n $defsink ]]; then
    if [[ $defsink == *[Ff]ocusrite* || $defsink == *[Ss]carlett* ]]; then
      ok "default output: Scarlett"
    else
      warn "default output is NOT the Scarlett: $defsink"
    fi
  fi

  # --- Scarlett hardware state, straight off the scarlett2 controls ---
  # The ALSA card id ("Gen" on this machine) is derived rather than hardcoded --
  # it comes from the device's product string and differs across the range.
  # Controls are read by numid: names carry channel numbers that vary by model.
  local acard
  acard=$(awk '/\]: USB-Audio - .*Scarlett/ {gsub(/[][]/,"",$2); print $2; exit}' /proc/asound/cards 2>/dev/null)

  if [[ -n $acard ]] && amixer -c "$acard" cget numid=4 >/dev/null 2>&1; then
    local fw fwmin sync dmon
    fw=$(amixer -c "$acard" cget numid=4 2>/dev/null | grep -oP ': values=\K.*')
    fwmin=$(amixer -c "$acard" cget numid=5 2>/dev/null | grep -oP ': values=\K.*')
    sync=$(amixer -c "$acard" cget numid=47 2>/dev/null | grep -oP ': values=\K.*')
    dmon=$(amixer -c "$acard" cget numid=48 2>/dev/null | grep -oP ': values=\K.*')

    if [[ -n $fw && -n $fwmin ]]; then
      if [[ $fw -ge $fwmin ]]; then
        ok "Scarlett firmware $fw (driver minimum $fwmin)"
      else
        fail "Scarlett firmware $fw is BELOW the driver minimum $fwmin -- update via alsa-scarlett-gui"
      fi
    fi
    [[ $sync == "1" ]] && ok "clock sync: Locked" || warn "clock sync: Unlocked"
    # Not a fault -- just the single biggest latency lever while tracking, so
    # it is surfaced rather than left to be discovered in a mixer page.
    [[ $dmon == "on" ]] && ok "Direct Monitor: on (hardware zero-latency monitoring)" \
                        || warn "Direct Monitor: off -- turn it on to monitor with no round-trip latency"
  fi

  # --- optional GUI ---
  if pacman -Qq alsa-scarlett-gui >/dev/null 2>&1; then
    ok "alsa-scarlett-gui $(pacman -Q alsa-scarlett-gui | awk '{print $2}') (run: alsa-scarlett-gui)"
  fi

  # --- rtkit sanity: should be irrelevant now, but flag if it reappears ---
  systemctl is-active rtkit-daemon >/dev/null 2>&1 && warn "rtkit-daemon is running (rlimits take precedence; harmless)"
}

# ---------------------------------------------------------------------------

bold "Pro audio setup -- PipeWire / Scarlett Solo 4th Gen"

if [[ $VERIFY_ONLY -eq 1 ]]; then
  verify
  exit 0
fi

setup_realtime
[[ $DO_GUI -eq 1 ]] && setup_gui
setup_pipewire
[[ $DO_REAPER -eq 1 ]] && setup_reaper
restart_pipewire
# Deliberately after the restart: WirePlumber re-applies its own profile policy
# as the card re-enumerates, so a profile set beforehand is simply undone.
[[ $DO_PRO_AUDIO -eq 1 ]] && setup_interface
verify

step "Done"
if [[ $needs_relogin -eq 1 ]]; then
  cat <<'EOF'
  Group membership changed, and that only takes effect on a fresh login --
  a restarted service still inherits the old limits from the session that
  spawned it. Log out and back in (or reboot), then confirm with:

      ./pro-audio-setup.sh --verify-only

  The PipeWire threads should come back as CLS=FF with a non-zero RTPRIO.
  Once they do, try --quantum 128 for 2.7 ms and watch pw-top for xruns.
EOF
else
  echo "  Everything applied. Re-check any time with: ./pro-audio-setup.sh --verify-only"
fi

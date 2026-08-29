.pragma library

// Meter zone thresholds, in linear peak (which is what PwNodePeakMonitor
// reports). Expressed here as the dBFS points they correspond to, because
// that is how anyone setting a recording level thinks about them:
//
//   below -6 dBFS   healthy signal          green
//   -6 to -1 dBFS   approaching clipping    orange
//   above -1 dBFS   effectively clipped     red
//
var GREEN_MAX = 0.501   // -6 dBFS
var ORANGE_MAX = 0.891  // -1 dBFS

// Meters are the one place this panel does not follow the theme's monochrome
// palette. The colour is the reading -- an orange bar means "back off" whatever
// the theme is -- so these stay fixed rather than tracking bar.foreground.
var GREEN = "#3fb950"
var ORANGE = "#d29922"
var RED = "#f85149"

function meterZones() {
  return [
    { from: 0, to: GREEN_MAX, color: GREEN },
    { from: GREEN_MAX, to: ORANGE_MAX, color: ORANGE },
    { from: ORANGE_MAX, to: 1.0, color: RED }
  ]
}

// Colour for a peak-hold tick or a numeric readout.
function levelColor(level) {
  if (level >= ORANGE_MAX) return RED
  if (level >= GREEN_MAX) return ORANGE
  return GREEN
}

function clamp01(v) {
  if (!isFinite(v)) return 0
  return Math.max(0, Math.min(1, v))
}

function toDb(linear) {
  if (!isFinite(linear) || linear <= 0.0000001) return -Infinity
  return 20 * Math.log10(linear)
}

function dbLabel(linear) {
  var db = toDb(linear)
  if (db === -Infinity) return "-∞"
  return (db >= 0 ? "+" : "") + db.toFixed(1)
}

function formatRate(hz) {
  if (!hz) return "--"
  var k = hz / 1000
  // 44.1 and 88.2 need the decimal; 48/96/192 read better without it.
  return (Math.round(k) === k ? k.toFixed(0) : k.toFixed(1)) + " kHz"
}

function formatLatency(ms) {
  if (!ms) return "--"
  return (ms < 10 ? ms.toFixed(2) : ms.toFixed(1)) + " ms"
}

// Buffer sizes worth offering. PipeWire clamps to min/max-quantum anyway, so
// the list stays fixed and the panel marks what is actually in force.
function quantumOptions() {
  return [
    { value: "auto", label: "Auto" },
    { value: "32",   label: "32" },
    { value: "64",   label: "64" },
    { value: "128",  label: "128" },
    { value: "256",  label: "256" },
    { value: "512",  label: "512" },
    { value: "1024", label: "1024" },
    { value: "2048", label: "2048" }
  ]
}

// Only rates the graph will actually accept are offered: forcing a rate outside
// clock.allowed-rates silently does nothing, which would look like a broken control.
function rateOptions(allowedRates) {
  var opts = [{ value: "auto", label: "Auto" }]
  var list = allowedRates && allowedRates.length ? allowedRates : []
  for (var i = 0; i < list.length; i++) {
    opts.push({ value: String(list[i]), label: formatRate(list[i]) })
  }
  return opts
}

// Short human summary for the bar tooltip and the hero subtitle.
function engineSummary(status) {
  if (!status || !status.rate) return "Not connected"
  return formatRate(status.rate) + " · " + status.quantum
       + " · " + formatLatency(status.latencyMs)
}

// The panel's single health verdict, used for the bar glyph. Realtime is the
// one that actually predicts dropouts, so it outranks a stale xrun count.
function health(status) {
  if (!status || !status.rate) return "unknown"
  if (!status.rt || !status.rt.ok) return "degraded"
  if (status.xruns > 0) return "warning"
  return "good"
}

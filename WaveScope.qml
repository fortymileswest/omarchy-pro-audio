import QtQuick
import qs.Ui
import qs.Commons
import "Model.js" as Model

// Scrolling stereo envelope: left channel above the centre line, right below,
// the way a DAW draws a stereo waveform. Scroll over it to change the time span.
//
// This plots the peak envelope over time, sampled from PipeWire's peak monitor.
// It is not a sample-accurate oscilloscope -- it shows the shape of the
// dynamics, not the shape of the wave, because the peak monitor reports one
// magnitude per channel per update. That trade buys a display costing nothing
// beyond the metering already running, and adds no capture stream to a graph
// that is trying to track audio.
//
// Detail comes from capturing every update the monitor emits rather than
// polling it on a timer: a timer slower than the source duplicates values into
// visible stair-steps, and a timer faster than it duplicates them too. Painting
// stays on its own 60fps timer so a fast source cannot drive the repaint rate.
Item {
  id: root

  property real levelLeft: 0
  property real levelRight: 0
  property bool active: true
  property color foreground: Color.foreground

  // Ring buffer, flat and preallocated. An array with push/shift would be O(n)
  // per sample on every update, which at this capture rate is the one thing in
  // the panel that could actually cost measurable CPU.
  readonly property int bufferLength: 4096
  property var buf: []
  property int writeIdx: 0
  property int filled: 0

  // The window is specified in seconds and converted to samples once the
  // capture rate is known. Specifying it in samples instead made its duration
  // depend on however fast the peak monitor happened to emit -- which changes
  // with the graph's quantum -- so the same number meant 3 seconds at one
  // buffer size and 20 at another. 2.5s puts roughly 4-6 beats on screen at
  // normal tempos, which is the point of looking at it.
  property real targetSpanSeconds: 2.5
  property bool userZoomed: false

  property int visibleLength: 150
  readonly property int minVisible: 12
  readonly property int maxVisible: bufferLength

  // Measured rather than assumed: the emission rate follows the graph's quantum,
  // so it changes whenever the buffer size does. The span readout would be a
  // guess otherwise.
  property real measuredHz: 60
  property int _sinceTick: 0
  readonly property real spanSeconds: measuredHz > 0 ? visibleLength / measuredHz : 0

  implicitHeight: Style.space(54)

  Component.onCompleted: reset()

  function reset() {
    var n = bufferLength * 2
    var b = new Array(n)
    for (var i = 0; i < n; i++) b[i] = 0
    buf = b
    writeIdx = 0
    filled = 0
  }

  function push(l, r) {
    if (!buf || buf.length === 0) return
    var i = writeIdx * 2
    buf[i] = l
    buf[i + 1] = r
    writeIdx = (writeIdx + 1) % bufferLength
    if (filled < bufferLength) filled++
    _sinceTick++
  }

  function zoom(factor) {
    userZoomed = true
    var next = Math.round(visibleLength * factor)
    // Rounding can stall the step at small spans; nudge by one so every notch
    // of the wheel moves.
    if (next === visibleLength) next = visibleLength + (factor < 1 ? -1 : 1)
    visibleLength = Math.max(minVisible, Math.min(maxVisible, next))
    canvas.requestPaint()
  }

  onActiveChanged: {
    if (!active) {
      reset()
      canvas.requestPaint()
    }
  }

  // Capture on the source's own cadence.
  onLevelLeftChanged: if (active) push(Model.clamp01(levelLeft), Model.clamp01(levelRight))

  Timer {
    interval: 16
    running: root.active
    repeat: true
    onTriggered: canvas.requestPaint()
  }

  Timer {
    interval: 500
    running: root.active
    repeat: true
    onTriggered: {
      var hz = root._sinceTick * 2
      root._sinceTick = 0
      if (hz <= 0) return
      root.measuredHz = hz
      // Calibrate the window to the measured rate, but only until the user
      // scrolls -- after that the span is theirs and must not be overwritten.
      if (!root.userZoomed) {
        var want = Math.round(root.targetSpanSeconds * hz)
        root.visibleLength = Math.max(root.minVisible, Math.min(root.maxVisible, want))
      }
    }
  }

  Rectangle {
    anchors.fill: parent
    color: Util.alpha(root.foreground, 0.07)
  }

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      var w = width
      var h = height
      ctx.clearRect(0, 0, w, h)

      var mid = h / 2

      // Centre line, plus -6 dBFS above and below it. The trace is a single
      // colour, so these lines carry the level reference on their own -- they
      // are what tells you how hot the envelope is running.
      ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.10)
      ctx.lineWidth = 1
      var guides = [mid, mid - Model.GREEN_MAX * mid, mid + Model.GREEN_MAX * mid]
      for (var g = 0; g < guides.length; g++) {
        var gy = Math.round(guides[g]) + 0.5
        ctx.beginPath()
        ctx.moveTo(0, gy)
        ctx.lineTo(w, gy)
        ctx.stroke()
      }

      var count = Math.min(root.visibleLength, root.filled)
      if (count < 2 || !root.buf || root.buf.length === 0) return

      var pixels = Math.max(2, Math.floor(w))
      var topY = new Array(pixels)
      var botY = new Array(pixels)

      // Oldest visible sample, walking backwards from the write head.
      var first = (root.writeIdx - count + root.bufferLength) % root.bufferLength

      function sampleAt(k) {
        var idx = ((first + k) % root.bufferLength) * 2
        return [root.buf[idx], root.buf[idx + 1]]
      }

      if (count >= pixels) {
        // More samples than pixels: reduce by peak within each column, which is
        // what keeps a loud transient visible instead of letting it fall between
        // two sampling points.
        for (var px = 0; px < pixels; px++) {
          var s0 = Math.floor(px * count / pixels)
          var s1 = Math.max(s0 + 1, Math.floor((px + 1) * count / pixels))
          var ml = 0, mr = 0
          for (var k = s0; k < s1 && k < count; k++) {
            var v = sampleAt(k)
            if (v[0] > ml) ml = v[0]
            if (v[1] > mr) mr = v[1]
          }
          topY[px] = mid - ml * mid
          botY[px] = mid + mr * mid
        }
      } else {
        // Fewer samples than pixels: interpolate between them so the trace is a
        // continuous line rather than a staircase of held values.
        for (var px2 = 0; px2 < pixels; px2++) {
          var pos = px2 * (count - 1) / (pixels - 1)
          var i0 = Math.floor(pos)
          var i1 = Math.min(count - 1, i0 + 1)
          var t = pos - i0
          var a = sampleAt(i0)
          var b = sampleAt(i1)
          var li = a[0] + (b[0] - a[0]) * t
          var ri = a[1] + (b[1] - a[1]) * t
          topY[px2] = mid - li * mid
          botY[px2] = mid + ri * mid
        }
      }

      // One closed path down the top edge and back along the bottom, filled.
      // Drawing the envelope as a shape rather than per-sample rectangles is
      // what removes the blockiness -- the outline is continuous at any zoom.
      ctx.beginPath()
      ctx.moveTo(0, topY[0])
      for (var x1 = 1; x1 < pixels; x1++) ctx.lineTo(x1, topY[x1])
      for (var x2 = pixels - 1; x2 >= 0; x2--) ctx.lineTo(x2, botY[x2])
      ctx.closePath()

      ctx.fillStyle = Model.GREEN
      ctx.fill()

      // A crisp edge over the fill: at low levels the body collapses toward the
      // centre line and the shape alone becomes hard to read.
      ctx.strokeStyle = Model.GREEN
      ctx.lineWidth = 1
      ctx.stroke()
    }
  }

  // Time span, surfaced only while the pointer is over the scope so it adds no
  // permanent chrome to a display whose whole job is the trace.
  Text {
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Style.space(3)
    visible: wheelArea.containsMouse
    text: root.spanSeconds < 10
      ? root.spanSeconds.toFixed(1) + "s"
      : Math.round(root.spanSeconds) + "s"
    color: Qt.darker(root.foreground, 1.3)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  MouseArea {
    id: wheelArea
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.NoButton

    onWheel: function(wheel) {
      // Accepted unconditionally so the panel's ScrollView does not also act on
      // the notch -- zooming the scope while the panel scrolled underneath would
      // make both feel broken.
      wheel.accepted = true
      if (wheel.angleDelta.y === 0) return
      root.zoom(wheel.angleDelta.y > 0 ? 0.82 : 1.22)
    }
  }
}

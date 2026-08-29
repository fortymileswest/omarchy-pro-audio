import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Ui
import qs.Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "io.github.fortymileswest.pro-audio"
  ipcTarget: "pro-audio"

  // Resolved against the plugin directory so the panel keeps working whether it
  // lives in ~/.config/omarchy/plugins or is symlinked in from a dev checkout.
  readonly property string ctl: String(Qt.resolvedUrl("bin/pro-audio-ctl")).replace(/^file:\/\//, "")

  // --- state -------------------------------------------------------------
  property var status: ({})
  property bool statusLoaded: false
  property string lastError: ""

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property bool vertical: root.bar ? root.bar.vertical : false

  readonly property int quantum: status.quantum || 0
  readonly property int rate: status.rate || 0
  readonly property real latencyMs: status.latencyMs || 0
  readonly property int xruns: status.xruns || 0
  readonly property real dspLoad: status.dspLoad || 0
  readonly property var rt: status.rt || ({ ok: false, priority: 0, threads: 0 })
  readonly property var scarlett: status.scarlett || ({ present: false })
  readonly property var allowedRates: status.allowedRates || []

  readonly property string forcedQuantumValue: (status.forcedQuantum && status.forcedQuantum > 0)
    ? String(status.forcedQuantum) : "auto"
  readonly property string forcedRateValue: (status.forcedRate && status.forcedRate > 0)
    ? String(status.forcedRate) : "auto"

  readonly property string healthState: Model.health(status)
  readonly property bool firmwareStale: scarlett.present
    && scarlett.firmware > 0 && scarlett.firmwareMin > 0
    && scarlett.firmware < scarlett.firmwareMin

  readonly property int pollMs: Math.max(1, root.setting("pollIntervalSec", 2)) * 1000

  // --- actions -----------------------------------------------------------
  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function run(args) {
    if (actionProc.running) return
    actionProc.command = [root.ctl].concat(args)
    actionProc.running = true
  }

  function applyStatus(text) {
    try {
      var parsed = JSON.parse(String(text))
      root.status = parsed
      root.statusLoaded = true
      root.lastError = ""
    } catch (e) {
      // Keep the last good reading on screen rather than blanking the panel;
      // a transient parse failure is far less useful than stale-but-true values.
      root.lastError = "Could not read audio status"
    }
  }

  function setQuantum(value) { run(["quantum", value]) }
  function setRate(value) { run(["rate", value]) }
  function setScarlett(key, value) { run(["scarlett", key, String(value)]) }

  // --- layout ------------------------------------------------------------
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Binding the nodes keeps their audio properties valid while the panel reads them.
  PwObjectTracker { objects: root.sink ? [root.sink] : [] }
  PwObjectTracker { objects: root.source ? [root.source] : [] }

  // One monitor on the output, shared by the bar meter and the panel, rather
  // than a second monitor on the same node -- two readers on one node is twice
  // the graph cost for identical numbers. It runs whether or not the panel is
  // open because the bar meter is the whole point of glancing at the bar.
  PwNodePeakMonitor {
    id: outputPeaks
    node: root.sink
    enabled: !!root.sink
  }

  PwNodePeakMonitor {
    id: inputPeaks
    node: root.source
    enabled: root.opened && !!root.source
  }

  Process {
    id: statusProc
    command: [root.ctl, "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
  }

  Process {
    id: actionProc
    onExited: root.refresh()
  }

  // Polls while closed too, at a slower cadence: the bar shows the current
  // latency, so it would otherwise go stale until the panel was next opened.
  Timer {
    interval: root.opened ? root.pollMs : Math.max(root.pollMs, 10000)
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // Built on WidgetButton rather than BarIconButton because this widget is wider
  // than one icon slot. BarIconButton pins itself to a square slot and paints
  // through a fixed optical canvas, so anything past a single glyph spills over
  // its own bounds and lands on top of the neighbouring widget. Measuring the
  // real content and reporting it as fixedWidth is what keeps the bar's layout
  // honest -- the bar spaces widgets by the width they claim.
  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    tooltipText: Model.engineSummary(root.status)
    fixedWidth: root.vertical ? -1 : Math.ceil(content.implicitWidth) + button.scaledHorizontalMargin * 2
    fixedHeight: root.vertical ? Math.ceil(content.implicitHeight) + button.scaledVerticalPadding * 2 : -1
    onPressed: function(b) { root.toggle() }

    Row {
      id: content
      anchors.centerIn: parent
      spacing: Style.space(5)

      Text {
        text: "󰋋"
        color: button.foreground
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Style.bar.iconFont
        renderType: Text.NativeRendering
        anchors.verticalCenter: parent.verticalCenter
      }

      BarMeter {
        anchors.verticalCenter: parent.verticalCenter
        height: Style.bar.iconCanvas
        foreground: button.foreground
        // Metering for the bar runs continuously, unlike the panel's, because
        // this is the readout someone glances at without opening anything.
        active: !!root.sink
        levelLeft: {
          var p = outputPeaks.peaks
          return (p && p.length > 0) ? p[0] : 0
        }
        levelRight: {
          var p = outputPeaks.peaks
          return (p && p.length > 1) ? p[1] : (p && p.length > 0 ? p[0] : 0)
        }
      }

      Text {
        visible: root.setting("showLatencyInBar", true) && root.statusLoaded
        text: Model.formatLatency(root.latencyMs)
        color: button.foreground
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Style.bar.iconFont
        renderType: Text.NativeRendering
        anchors.verticalCenter: parent.verticalCenter
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panelColumn.implicitHeight, Style.space(900))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: panelColumn.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: panelColumn.implicitHeight > scrollArea.height
        }

        Column {
          id: panelColumn
          width: scrollArea.availableWidth
          spacing: Style.space(14)

          // ---------- Hero ----------
          Item {
            id: heroItem
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)

            Text {
              id: heroIcon
              text: "󰋋"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                text: "Pro Audio"
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                text: Model.engineSummary(root.status).toUpperCase()
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
                elide: Text.ElideRight
                width: parent.width
              }
            }
          }

          // ---------- Realtime warning ----------
          // Promoted above the controls because no buffer setting below is
          // trustworthy while the graph is on the normal scheduler.
          Rectangle {
            width: parent.width
            visible: root.statusLoaded && !root.rt.ok
            implicitHeight: rtWarnText.implicitHeight + Style.space(16)
            color: Util.alpha(Model.RED, 0.12)
            radius: Style.cornerRadius

            Text {
              id: rtWarnText
              anchors.centerIn: parent
              width: parent.width - Style.space(20)
              text: "No realtime priority — dropouts likely at low buffers.\nRun pro-audio-setup.sh, then log out and back in."
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
              horizontalAlignment: Text.AlignHCenter
            }
          }

          PanelSeparator { foreground: root.bar.foreground }

          // ---------- Engine ----------
          Column {
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              text: "ENGINE"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            // Every dropdown here is bound through a Binding element rather than
            // a plain `value:` assignment. Dropdown sets `value` imperatively
            // when a row is chosen, which would overwrite a declarative binding
            // and leave the control displaying the last click forever -- even if
            // the graph refused the change. A Binding re-asserts itself on each
            // poll, so these always show the engine's real state, not an intent.
            Dropdown {
              id: rateDropdown
              width: parent.width
              label: "Sample rate"
              fontFamily: root.bar.fontFamily
              options: Model.rateOptions(root.allowedRates)
              onChanged: function(v) { root.setRate(v) }

              Binding {
                target: rateDropdown
                property: "value"
                value: root.forcedRateValue
                restoreMode: Binding.RestoreBindingOrValue
              }
            }

            Dropdown {
              id: quantumDropdown
              width: parent.width
              label: "Buffer size"
              fontFamily: root.bar.fontFamily
              options: Model.quantumOptions()
              onChanged: function(v) { root.setQuantum(v) }

              Binding {
                target: quantumDropdown
                property: "value"
                value: root.forcedQuantumValue
                restoreMode: Binding.RestoreBindingOrValue
              }
            }
          }

          PanelSeparator { foreground: root.bar.foreground }

          // ---------- Meters ----------
          Column {
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: "OUTPUT"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            // Stereo only: the physical monitor pair is what a mix is judged on,
            // and a Solo has nothing else to show.
            Repeater {
              model: 2

              Meter {
                required property int index
                width: panelColumn.width
                label: index === 0 ? "L" : "R"
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                active: root.opened && !!root.sink
                level: {
                  var p = outputPeaks.peaks
                  return (p && p.length > index) ? p[index] : 0
                }
              }
            }

            WaveScope {
              width: parent.width
              foreground: root.bar.foreground
              active: root.opened && !!root.sink
              levelLeft: {
                var p = outputPeaks.peaks
                return (p && p.length > 0) ? p[0] : 0
              }
              levelRight: {
                var p = outputPeaks.peaks
                return (p && p.length > 1) ? p[1] : (p && p.length > 0 ? p[0] : 0)
              }
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: !!root.source

            PanelSectionHeader {
              text: "INPUT"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            // Driven by the source's own channel count rather than a fixed two:
            // the input side is what gets recorded, and a mono source showing a
            // dead second meter would read as a broken channel.
            Repeater {
              model: inputPeaks.peaks ? inputPeaks.peaks.length : 0

              Meter {
                required property int index
                width: panelColumn.width
                label: String(index + 1)
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                active: root.opened && !!root.source
                level: {
                  var p = inputPeaks.peaks
                  return (p && p.length > index) ? p[index] : 0
                }
              }
            }
          }

          // ---------- Interface ----------
          PanelSeparator {
            foreground: root.bar.foreground
            visible: root.scarlett.present
          }

          Column {
            width: parent.width
            spacing: Style.space(8)
            visible: root.scarlett.present

            PanelSectionHeader {
              text: "INTERFACE"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            Toggle {
              width: parent.width
              label: "Direct Monitor"
              description: "Hardware monitoring, no round-trip latency"
              checked: !!root.scarlett.directMonitor
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: root.setScarlett("direct-monitor", root.scarlett.directMonitor ? 0 : 1)
            }

            Toggle {
              width: parent.width
              label: "48V Phantom Power"
              description: "Required by condenser mics"
              checked: !!root.scarlett.phantom
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: root.setScarlett("phantom", root.scarlett.phantom ? 0 : 1)
            }

            Dropdown {
              id: airDropdown
              width: parent.width
              label: "Air"
              fontFamily: root.bar.fontFamily
              visible: (root.scarlett.airItems || []).length > 0
              options: (root.scarlett.airItems || []).map(function(name, i) {
                return { value: String(i), label: name }
              })
              onChanged: function(v) { root.setScarlett("air", v) }

              Binding {
                target: airDropdown
                property: "value"
                value: String(root.scarlett.air || 0)
                restoreMode: Binding.RestoreBindingOrValue
              }
            }

            Dropdown {
              id: instDropdown
              width: parent.width
              label: "Input 1"
              fontFamily: root.bar.fontFamily
              visible: (root.scarlett.instItems || []).length > 0
              options: (root.scarlett.instItems || []).map(function(name, i) {
                return { value: String(i), label: name }
              })
              onChanged: function(v) { root.setScarlett("inst", v) }

              Binding {
                target: instDropdown
                property: "value"
                value: String(root.scarlett.inst || 0)
                restoreMode: Binding.RestoreBindingOrValue
              }
            }
          }

          PanelSeparator { foreground: root.bar.foreground }

          // ---------- Diagnostics ----------
          Column {
            width: parent.width
            spacing: Style.space(5)

            PanelSectionHeader {
              text: "STATUS"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            Repeater {
              model: {
                var rows = []
                rows.push({
                  key: "Realtime",
                  value: root.rt.ok ? ("FIFO " + root.rt.priority) : "not active",
                  bad: !root.rt.ok
                })
                rows.push({
                  key: "Xruns",
                  value: String(root.xruns),
                  bad: root.xruns > 0
                })
                rows.push({
                  key: "DSP load",
                  value: Math.round(root.dspLoad * 100) + "%",
                  bad: root.dspLoad > 0.75
                })
                if (root.scarlett.present) {
                  rows.push({
                    key: "Clock sync",
                    value: root.scarlett.sync ? "locked" : "unlocked",
                    bad: !root.scarlett.sync
                  })
                  rows.push({
                    key: "Firmware",
                    value: String(root.scarlett.firmware),
                    bad: root.firmwareStale
                  })
                }
                return rows
              }

              Item {
                required property var modelData
                width: panelColumn.width
                implicitHeight: Math.max(rowKey.implicitHeight, rowValue.implicitHeight)

                Text {
                  id: rowKey
                  text: modelData.key
                  color: Qt.darker(root.bar.foreground, 1.4)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  id: rowValue
                  text: modelData.value
                  color: modelData.bad ? Model.RED : root.bar.foreground
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                }
              }
            }

            Text {
              width: parent.width
              visible: root.lastError !== ""
              text: root.lastError
              color: Model.RED
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }
          }
        }
      }
    }
  }
}

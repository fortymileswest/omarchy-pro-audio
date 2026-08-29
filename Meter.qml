import QtQuick
import qs.Ui
import qs.Commons
import "Model.js" as Model

// One channel of level metering: a three-zone bar with a decaying peak-hold
// tick and a dBFS readout.
//
// The zones are drawn as fixed bands that the fill reveals, rather than one bar
// that changes colour. A bar that recolours wholesale reads as a mode change; a
// bar whose tip crosses into orange reads as a level, which is what it is.
Item {
  id: root

  property string label: ""
  property real level: 0            // linear peak, 0..1
  property color foreground: Color.foreground
  property string fontFamily: Style.font.family
  property bool showReadout: true
  property bool active: true

  // Peak-hold decays rather than latching forever: a stuck tick from a single
  // transient several minutes ago is misleading when you are setting a level.
  property real peakHold: 0

  implicitHeight: Math.max(labelText.implicitHeight, Style.space(10))

  onLevelChanged: {
    if (level > peakHold) {
      peakHold = level
      holdTimer.restart()
    }
  }

  onActiveChanged: if (!active) peakHold = 0

  Timer {
    id: holdTimer
    interval: 1200
    repeat: false
    onTriggered: peakDecay.start()
  }

  NumberAnimation {
    id: peakDecay
    target: root
    property: "peakHold"
    to: 0
    duration: 600
    easing.type: Easing.InQuad
  }

  Text {
    id: labelText
    text: root.label
    color: Qt.darker(root.foreground, 1.4)
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
    anchors.left: parent.left
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(16)
  }

  Text {
    id: readout
    visible: root.showReadout
    text: root.active ? Model.dbLabel(root.level) : "--"
    color: root.active && root.level > 0.0001
           ? Model.levelColor(root.level)
           : Qt.darker(root.foreground, 1.6)
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(34)
    horizontalAlignment: Text.AlignRight
  }

  Item {
    id: track
    anchors.left: labelText.right
    anchors.leftMargin: Style.space(6)
    anchors.right: readout.visible ? readout.left : parent.right
    anchors.rightMargin: readout.visible ? Style.space(6) : 0
    anchors.verticalCenter: parent.verticalCenter
    height: Math.max(Style.space(5), Style.spacing.xs)

    Rectangle {
      anchors.fill: parent
      color: Util.alpha(root.foreground, 0.18)
    }

    // Each zone paints only the part of itself the current level has reached,
    // so the bar shows green, then green+orange, then green+orange+red.
    Repeater {
      model: Model.meterZones()

      Rectangle {
        required property var modelData
        readonly property real fill: Model.clamp01(root.active ? root.level : 0)
        readonly property real span: Math.max(0, Math.min(fill, modelData.to) - modelData.from)

        x: modelData.from * track.width
        width: Math.max(0, span * track.width)
        height: track.height
        color: modelData.color
        visible: width > 0
        Behavior on width { NumberAnimation { duration: 60 } }
      }
    }

    Rectangle {
      id: peakTick
      visible: root.active && root.peakHold > 0.001
      width: Math.max(1, Style.space(2))
      height: track.height
      x: Math.min(track.width - width, Model.clamp01(root.peakHold) * track.width)
      color: Model.levelColor(root.peakHold)
    }
  }
}

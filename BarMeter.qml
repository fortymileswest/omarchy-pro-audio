import QtQuick
import qs.Ui
import qs.Commons
import "Model.js" as Model

// Two thin vertical bars -- left and right output -- sized to sit beside a bar
// glyph. Deliberately vertical rather than horizontal: it stays the same narrow
// width whichever way the bar is oriented, and a stereo pair standing side by
// side reads as a meter at a glance where two stacked horizontal bars do not.
Item {
  id: root

  property real levelLeft: 0
  property real levelRight: 0
  property bool active: true
  property color foreground: Color.foreground

  readonly property int barWidth: Math.max(2, Style.space(3))
  readonly property int gap: Math.max(1, Style.space(2))

  implicitWidth: barWidth * 2 + gap
  implicitHeight: Style.bar.iconCanvas

  Row {
    anchors.fill: parent
    spacing: root.gap

    Repeater {
      model: 2

      Item {
        required property int index
        width: root.barWidth
        height: root.height

        readonly property real level: root.active
          ? Model.clamp01(index === 0 ? root.levelLeft : root.levelRight)
          : 0

        Rectangle {
          anchors.fill: parent
          color: Util.alpha(root.foreground, 0.20)
        }

        // Grows from the bottom, like every hardware meter.
        Rectangle {
          width: parent.width
          height: Math.round(parent.height * parent.level)
          anchors.bottom: parent.bottom
          color: Model.levelColor(parent.level)
          visible: height > 0
          Behavior on height { NumberAnimation { duration: 60 } }
        }
      }
    }
  }
}

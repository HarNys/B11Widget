import QtQuick
import qs.Commons
import qs.Commons as Commons

// The large widget: departures, or the messages or problem in place of them.
Column {
  id: root

  property var view: null
  property string failure: ""
  property string panel: ""
  signal panelRequested(string panel)

  readonly property var sailings: view ? view.large : null
  readonly property color muted: Util.alpha(Commons.Color.popups.text, 0.7)

  spacing: Style.spacing.lg

  component Clickable: MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
  }

  Item {
    width: parent.width
    height: line.height

    Rectangle {
      id: line
      width: lineName.implicitWidth + Style.spacing.md * 2
      height: lineName.implicitHeight + Style.spacing.xxs * 2
      radius: Style.spacing.sm
      color: Util.alpha(Commons.Color.popups.text, 0.15)
      PlainText { id: lineName; anchors.centerIn: parent; text: root.view ? root.view.line : "B11"; font.bold: true }
    }
    PlainText {
      anchors.left: line.right
      anchors.leftMargin: Style.spacing.lg
      anchors.right: problem.left
      anchors.verticalCenter: line.verticalCenter
      elide: Text.ElideRight
      text: root.view ? root.view.route : ""
    }
    PlainText {
      id: problem
      visible: !!root.view && !!root.view.problem
      anchors.right: parent.right
      anchors.verticalCenter: line.verticalCenter
      text: "󰀨"
      color: Commons.Color.warning
      font.pixelSize: Style.font.title
      Clickable { onClicked: root.panelRequested(root.panel === "problem" ? "" : "problem") }
    }
  }

  Row {
    visible: root.panel === "" && !!root.view && !!root.view.banner
    width: parent.width
    spacing: Style.spacing.sm
    PlainText { id: bannerIcon; text: "󰀦"; color: Commons.Color.warning }
    PlainText {
      width: Math.min(implicitWidth, parent.width - bannerIcon.width - bannerArrow.width - parent.spacing * 2)
      elide: Text.ElideRight
      text: root.view && root.view.banner ? root.view.banner : ""
      color: Commons.Color.warning
    }
    PlainText { id: bannerArrow; text: "󰅂"; color: Commons.Color.warning }

    TapHandler { onTapped: root.panelRequested("messages") }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
  }

  // Clicking anywhere in the text goes back to the departures.
  Column {
    visible: root.panel !== ""
    width: parent.width
    spacing: Style.spacing.lg

    TapHandler { onTapped: root.panelRequested("") }
    HoverHandler { cursorShape: Qt.PointingHandCursor }

    PlainText {
      visible: root.panel === "problem"
      width: parent.width
      wrapMode: Text.Wrap
      text: root.view && root.view.problem ? root.view.problem : ""
    }
    Repeater {
      model: root.panel === "messages" ? root.view.messages : []
      Column {
        required property var modelData
        width: parent.width
        spacing: Style.spacing.xxs
        PlainText {
          width: parent.width
          wrapMode: Text.Wrap
          text: modelData.summary
          color: Commons.Color.warning
          font.bold: true
        }
        PlainText {
          visible: text !== ""
          width: parent.width
          wrapMode: Text.Wrap
          text: modelData.details || ""
        }
      }
    }
  }

  PlainText {
    visible: root.panel === "" && text !== ""
    width: parent.width
    wrapMode: Text.Wrap
    text: root.sailings && root.sailings.kind === "notice" ? root.sailings.text : root.failure
    color: root.muted
  }

  Repeater {
    model: root.panel === "" && root.sailings && root.sailings.kind === "list" ? root.sailings.rows : []
    Item {
      id: row
      required property var modelData
      width: root.width
      height: time.implicitHeight

      Row {
        spacing: Style.spacing.md
        PlainText { id: time; text: row.modelData.time; font.bold: true; font.strikeout: row.modelData.cancelled }
        PlainText {
          visible: text !== ""
          text: row.modelData.delay || ""
          color: Commons.Color.warning
          font.bold: true
          font.strikeout: row.modelData.cancelled
        }
        PlainText { visible: row.modelData.live; text: "󰀃"; color: root.muted }
      }
      PlainText {
        anchors.right: parent.right
        text: row.modelData.status
        color: row.modelData.cancelled ? Commons.Color.urgent : root.muted
        font.strikeout: row.modelData.cancelled
      }
    }
  }
}

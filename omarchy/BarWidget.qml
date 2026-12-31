import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Draws what the b11 command says. All decisions about departures are made there.
BarWidget {
  id: root
  moduleName: "harnys.b11"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string command: Qt.resolvedUrl("b11").toString().replace(/^file:\/\//, "")
  // The latest answer from b11, described by View in core/src/view.rs.
  property var view: null
  // Why there is no answer.
  property string failure: ""
  property bool popupOpen: false
  // What takes the place of the departures in the card: "messages", "problem" or nothing.
  property string panel: ""

  readonly property var next: view && view.small.kind === "next" ? view.small : null
  readonly property var notice: view && view.small.kind === "notice" ? view.small : null
  readonly property string shownPanel: view && (panel === "messages" && view.messages.length > 0
                                                || panel === "problem" && view.problem) ? panel : ""

  function close() { popupOpen = false }
  function refresh() { if (!process.running) process.running = true }

  onPopupOpenChanged: if (!popupOpen) panel = ""

  function read(output) {
    try {
      view = JSON.parse(output)
      failure = ""
    } catch (error) {
      view = null
      failure = "Couldn't run b11"
    }
  }

  Process {
    id: process
    command: [root.command]
    stdout: StdioCollector { id: output }
    // Not onExited, which never comes when the command is missing.
    onRunningChanged: if (!running) root.read(output.text)
  }

  // Run at the start of every minute, so that the countdown is right. b11 asks Entur only every ten minutes.
  Timer {
    running: true
    repeat: true
    triggeredOnStart: true
    interval: 60000
    onTriggered: {
      root.refresh()
      interval = 60000 - Date.now() % 60000 + 100
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.next ? "󰈓" + (root.vertical ? "\n" : " ") + root.next.countdown : "󰈓"
    active: root.next ? !!root.next.note && root.next.note.kind === "cancelled"
                      : !!root.notice && root.notice.reason === "allCancelled"
    dimmed: !root.next && !active
    tooltipText: root.next ? [root.next.status, root.next.note ? root.next.note.text : ""].filter(Boolean).join("\n")
                           : root.notice ? root.notice.text : root.failure
    onPressed: root.popupOpen = !root.popupOpen
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(card.implicitHeight)

    DeparturesCard {
      id: card
      width: parent.width
      view: root.view
      failure: root.failure
      panel: root.shownPanel
      onPanelRequested: function(panel) { root.panel = panel }
    }
  }
}

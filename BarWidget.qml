import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "granviladmin.pracker"

  property var view: ({})
  property bool ready: false
  readonly property int openCount: Number(view.open || 0)
  readonly property var alerts: view.alerts || []
  readonly property string dataDir: Quickshell.env("PRACKER_DIR")
    || (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/pracker"

  function clean(value) {
    return String(value || "").replace(/[\r\n\t]+/g, " ").slice(0, 80).replace(/</g, "‹").replace(/>/g, "›")
  }
  readonly property string tip: {
    if (alerts.length) return "Immediate: " + clean(alerts[0].title) + (alerts.length > 1 ? "  +" + (alerts.length - 1) + " more" : "")
    var s = openCount + (openCount === 1 ? " open task" : " open tasks")
    if (view.late) s += "  ·  " + view.late + " overdue"
    if (view.sync && view.sync.s === "err") s += "  ·  sync problem"
    return "Pracker: " + s
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    running: true
    command: [Qt.resolvedUrl("pracker-engine").toString().replace(/^file:\/\//, ""), "view"]
    onExited: root.ready = true
  }

  FileView {
    path: root.ready ? root.dataDir + "/view.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { try { root.view = JSON.parse(text()) } catch (e) {} }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.openCount > 0 ? "" + (root.vertical ? "\n" : " ") + root.openCount : ""
    active: root.alerts.length > 0
    activeColor: "#f08a24"
    tooltipText: root.tip
    onPressed: function(mouseButton) {
      if (!root.bar) return
      if (mouseButton === Qt.LeftButton) root.bar.run("omarchy-shell shell toggle granviladmin.pracker")
      else if (mouseButton === Qt.RightButton) root.bar.run("omarchy-launch-webapp https://granviladmin-lab.github.io/pracker/")
    }
  }
}

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Commons
import qs.Ui

// Owns the window, the engine process queue and the sync schedule.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  property bool opened: false
  property bool ready: false
  property var queue: []
  property bool syncWanted: false
  readonly property bool connected: board.view.connected === true
  readonly property string dataDir: Quickshell.env("PRACKER_DIR")
    || (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/pracker"
  function local(name) { return Qt.resolvedUrl(name).toString().replace(/^file:\/\//, "") }

  function open(payloadJson) {
    opened = true
    panel.visible = true
    requestSync()
    Qt.callLater(board.takeFocus)
  }
  function close() {
    opened = false
    panel.visible = false
  }
  function dismiss() {
    close()
    if (shell && typeof shell.hide === "function") shell.hide((manifest && manifest.id) || "granviladmin.pracker")
  }

  // Edits run one at a time, in order.
  function edit(op) { queue = queue.concat([{ args: ["op"], input: JSON.stringify(op) + "\n" }]); pump() }
  function command(args) { queue = queue.concat([{ args: args, input: "" }]); pump() }
  function pump() {
    if (runner.running || queue.length === 0) return
    var next = queue[0]
    queue = queue.slice(1)
    runner.input = next.input
    runner.kind = next.args[0]
    runner.command = [local("pracker-engine")].concat(next.args)
    runner.running = true
  }
  function requestSync() {
    if (!connected) return
    if (syncer.running) { syncWanted = true; return }
    syncer.running = true
  }

  Process {
    id: runner
    property string input: ""
    property string kind: ""
    stdinEnabled: true
    onStarted: if (input) write(input)
    stderr: StdioCollector { id: runnerErr; waitForEnd: true }
    onExited: function(code) {
      var failed = code !== 0
      board.finished(kind, failed ? (runnerErr.text.trim().split("\n").pop() || "Something went wrong") : "")
      if (kind === "op" && !failed) syncSoon.restart()
      Qt.callLater(root.pump)
    }
  }
  Process {
    id: syncer
    command: [root.local("pracker-engine"), "sync"]
    onExited: if (root.syncWanted) { root.syncWanted = false; syncSoon.restart() }
  }
  Timer { id: syncSoon; interval: 1200; onTriggered: root.requestSync() }
  Timer {
    interval: root.opened ? 20000 : 120000
    running: root.connected
    repeat: true
    triggeredOnStart: true
    onTriggered: root.requestSync()
  }

  Process {
    running: true
    command: [root.local("pracker-engine"), "view"]
    onExited: root.ready = true
  }
  FileView {
    path: root.ready ? root.dataDir + "/view.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: board.load(text())
  }

  Process {
    id: windowRule
    running: true
    command: [root.local("pracker-window"), String(panel.implicitWidth), String(panel.implicitHeight)]
  }

  FloatingWindow {
    id: panel
    visible: false
    title: "Pracker"
    color: Commons.Color.menu.background
    implicitWidth: Style.space(1120)
    implicitHeight: Style.space(720)
    minimumSize: Qt.size(Style.space(760), Style.space(460))
    onVisibleChanged: if (!visible && root.opened) root.dismiss()

    BoardView {
      id: board
      anchors.fill: parent
      busy: syncer.running
      onEdit: function(op) { root.edit(op) }
      onCommand: function(args) { root.command(args) }
      onSyncRequested: root.requestSync()
      onDismissed: root.dismiss()
      onWebRequested: {
        Quickshell.execDetached(["omarchy-launch-webapp", "https://granviladmin-lab.github.io/pracker/"])
        root.dismiss()
      }
    }
  }
}

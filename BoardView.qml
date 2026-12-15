import QtQuick
import QtQuick.Controls as QQC
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The board itself. It only shows view.json and emits edits; the engine
// decides what each edit does.
BorderSurface {
  id: root

  signal edit(var op)
  signal command(var args)
  signal syncRequested()
  signal dismissed()
  signal webRequested()

  property var view: ({})
  property var projects: []
  property var tasks: ({ start: [], doing: [], done: [] })
  property var alerts: []
  property string projectsJson: ""
  property string tasksJson: ""
  property bool busy: false
  property bool loaded: false
  property string message: ""
  property string armed: ""          // delete button waiting for a second click
  property var draft: null           // task open in the editor
  property bool settingsOpen: false
  property bool renaming: false
  property var searchIndex: ({ projects: [], tasks: [] })   // every project and task, for the search box
  property string searchJson: ""
  property var hits: []
  property int hit: 0

  readonly property string current: String(view.current || "")
  readonly property var project: {
    for (var i = 0; i < projects.length; i++) if (projects[i].id === current) return projects[i]
    return null
  }
  readonly property var columns: [{ key: "start", name: "Start" }, { key: "doing", name: "Doing" }, { key: "done", name: "Done" }]

  readonly property color fg: Commons.Color.menu.text
  readonly property color bg: Commons.Color.menu.background
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.62)
  readonly property color faint: Qt.rgba(fg.r, fg.g, fg.b, 0.10)
  readonly property color wash: Qt.rgba(fg.r, fg.g, fg.b, 0.045)
  readonly property color alertColor: "#f08a24"
  readonly property int pad: Style.spacing.panelPadding

  readonly property string syncText: {
    if (!view.connected) return "Not connected"
    if (busy) return "Syncing…"
    var s = view.sync || {}
    if (s.s === "err") return "Sync failed: " + s.msg
    if (s.s === "ok") return "Synced " + new Date(s.t).toLocaleTimeString(Qt.locale(), "h:mm AP")
    return "Waiting to sync"
  }

  color: root.bg
  borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.normalBorderWidth))
  radius: Style.cornerRadius

  function load(raw) {
    var v
    try { v = JSON.parse(raw) } catch (e) { return }
    // Replace lists only when they changed, so a routine sync never redraws the board.
    var p = JSON.stringify(v.projects), t = JSON.stringify(v.tasks)
    view = v
    alerts = v.alerts || []
    if (p !== projectsJson) { projectsJson = p; projects = v.projects }
    if (t !== tasksJson) { tasksJson = t; tasks = v.tasks }
    var si = JSON.stringify(v.search || {})
    if (si !== searchJson) { searchJson = si; searchIndex = v.search || { projects: [], tasks: [] }; if (searchField.text.trim()) runSearch() }
    loaded = true
  }
  function finished(kind, error) {
    message = error
    if (error) { messageTimer.restart(); return }
    if (kind === "connect") settingsOpen = false
  }
  function takeFocus() { keys.forceActiveFocus() }
  function arm(id) { armed = id; armTimer.restart() }
  function shortDate(d) {
    var p = String(d).split("-")
    return p.length === 3 ? new Date(+p[0], +p[1] - 1, +p[2]).toLocaleDateString(Qt.locale(), "MMM d") : ""
  }
  function openEditor(task) {
    draft = JSON.parse(JSON.stringify(task))
    steps.clear()
    for (var i = 0; i < task.items.length; i++)
      steps.append({ stepId: task.items[i].id, label: task.items[i].text, checked: task.items[i].done })
    fTitle.text = task.title; fOwner.text = task.owner; fStart.text = task.start; fDue.text = task.due
    fNotes.text = task.notes; fUrgent.on = task.urgentFlag; fAuto.on = task.auto; newStep.text = ""
    fTitle.forceActiveFocus()
  }
  function addStep() {
    if (!newStep.text.trim()) return
    steps.append({ stepId: "", label: newStep.text.trim(), checked: false })
    newStep.text = ""
  }
  function saveEditor() {
    if (!fTitle.text.trim()) { message = "A task needs a name"; messageTimer.restart(); return }
    var bad = [fStart.text.trim(), fDue.text.trim()].some(function(d) {
      if (!d) return false
      var m = /^(\d{4})-(\d\d)-(\d\d)$/.exec(d), x = m && new Date(+m[1], +m[2] - 1, +m[3])
      return !m || x.getMonth() !== +m[2] - 1 || x.getDate() !== +m[3]
    })
    if (bad) { message = "Write dates as YYYY-MM-DD"; messageTimer.restart(); return }
    addStep()
    var items = []
    for (var i = 0; i < steps.count; i++) {
      var s = steps.get(i)
      items.push({ id: s.stepId, text: s.label, done: s.checked })
    }
    edit({ op: "edit", id: draft.id, title: fTitle.text, owner: fOwner.text, start: fStart.text, due: fDue.text,
           notes: fNotes.text, urgent: fUrgent.on, auto: fAuto.on, items: items })
    closeEditor()
  }
  // ---------- search ----------
  function esc(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;") }
  function hl(s, ts) {
    s = String(s || "")
    var lo = s.toLowerCase(), r = []
    ts.forEach(function(w) { for (var i = lo.indexOf(w); i > -1; i = lo.indexOf(w, i + w.length)) r.push([i, i + w.length]) })
    if (!r.length) return esc(s)
    r.sort(function(a, b) { return a[0] - b[0] })
    var m = [r[0].slice()]
    for (var k = 1; k < r.length; k++) { var l = m[m.length - 1]; if (r[k][0] <= l[1]) l[1] = Math.max(l[1], r[k][1]); else m.push(r[k].slice()) }
    var o = "", p = 0
    m.forEach(function(x) { o += esc(s.slice(p, x[0])) + "<b><font color=\"" + Commons.Color.accent + "\">" + esc(s.slice(x[0], x[1])) + "</font></b>"; p = x[1] })
    return o + esc(s.slice(p))
  }
  function snip(s, ts) {
    s = String(s).replace(/\s+/g, " ").trim()
    var lo = s.toLowerCase(), i = 1e9
    ts.forEach(function(w) { var k = lo.indexOf(w); if (k > -1 && k < i) i = k })
    if (i === 1e9) i = 0
    var a = Math.max(0, i - 30), b = Math.min(s.length, a + 90)
    return (a > 0 ? "…" : "") + hl(s.slice(a, b), ts) + (b < s.length ? "…" : "")
  }
  function runSearch() {
    var ts = searchField.text.toLowerCase().split(/\s+/).filter(Boolean)
    if (!ts.length) { hits = []; return }
    var has = function(v, w) { return String(v || "").toLowerCase().indexOf(w) > -1 }
    var P = [], T = []
    ;(searchIndex.projects || []).forEach(function(p) {
      if (!ts.every(function(w) { return has(p.name, w) || has(p.desc, w) })) return
      var nameHits = ts.filter(function(w) { return has(p.name, w) }).length
      P.push({ kind: "project", id: p.id, project: p.id, score: nameHits * 20 + (p.id === root.current ? 5 : 0),
               title: hl(p.name, ts), meta: "Project", why: nameHits < ts.length && p.desc ? "<i>Description:</i> " + snip(p.desc, ts) : "" })
    })
    ;(searchIndex.tasks || []).forEach(function(t) {
      var f = [["Title", t.title], ["Owner", t.owner], ["Notes", t.notes]]
      ;(t.items || []).forEach(function(i) { f.push([i.done ? "Done step" : "Step", i.text]) })
      ;(t.fileNames || []).forEach(function(n) { f.push(["File", n]) })
      var inTask = function(w) { return f.some(function(x) { return has(x[1], w) }) }
      // Words may also match the project name, but at least one must match the task itself.
      if (!ts.every(function(w) { return inTask(w) || has(t.projectName, w) }) || !ts.some(inTask)) return
      var score = ts.filter(function(w) { return has(t.title, w) }).length * 20 + (String(t.title).toLowerCase().indexOf(ts[0]) === 0 ? 15 : 0)
        + (t.project === root.current ? 5 : 0) - (t.col === "done" ? 4 : 0)
      var why = []
      for (var k = 1; k < f.length; k++) if (f[k][1] && ts.some(function(w) { return has(f[k][1], w) })) {
        score += f[k][0] === "Owner" ? 8 : f[k][0] === "Notes" ? 6 : 4
        if (why.length < 2) why.push("<i>" + f[k][0] + ":</i> " + snip(f[k][1], ts))
      }
      T.push({ kind: "task", id: t.id, project: t.project, task: t, score: score, title: hl(t.title, ts),
               meta: [t.projectName, { start: "Start", doing: "Doing", done: "Done" }[t.col], t.due ? "due " + shortDate(t.due) : ""].filter(Boolean).join("  ·  "),
               done: t.col === "done", why: why.join("   ·   ") })
    })
    var by = function(a, b) { return b.score - a.score }
    P.sort(by); T.sort(by)
    var all = P.concat(T.slice(0, 60))
    all.forEach(function(h, i) { h.first = i === 0 || all[i - 1].kind !== h.kind; h.count = h.kind === "task" ? T.length : P.length })
    hits = all
    hit = 0
  }
  function openSearch() { if (draft || settingsOpen) return; searchField.forceActiveFocus(); searchField.selectAll() }
  function choose(h) {
    if (!h) return
    searchField.text = ""
    hits = []
    takeFocus()
    if (h.project !== root.current) edit({ op: "select", id: h.project })
    if (h.kind === "task") openEditor(h.task)
  }

  function closeEditor() { draft = null; armed = ""; takeFocus() }
  function openSettings() { fRepo.text = view.repo || ""; fMe.text = view.me || ""; settingsOpen = true }
  function closeSettings() { settingsOpen = false; takeFocus() }

  Timer { id: messageTimer; interval: 6000; onTriggered: root.message = "" }
  Timer { id: armTimer; interval: 4000; onTriggered: root.armed = "" }
  ListModel { id: steps }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }
  component Meter: Rectangle {
    property real value: 0
    height: Math.max(3, Style.space(4))
    radius: height / 2
    color: root.faint
    Rectangle {
      width: parent.width * Math.min(100, parent.value) / 100
      height: parent.height
      radius: parent.radius
      color: Commons.Color.accent
    }
  }
  component Check: Rectangle {
    property bool on: false
    implicitWidth: Style.space(15)
    implicitHeight: implicitWidth
    radius: Math.min(Style.cornerRadius, Style.space(3))
    color: on ? Commons.Color.accent : "transparent"
    border.width: 1
    border.color: on ? Commons.Color.accent : root.dim
    Label {
      anchors.centerIn: parent
      visible: parent.on
      text: "✓"
      color: root.bg
      font.pixelSize: Style.font.bodySmall
      font.bold: true
    }
  }
  component CheckRow: Item {
    id: checkRow
    property bool on: false
    property string text: ""
    implicitWidth: checkRowContent.implicitWidth
    implicitHeight: Style.space(26)
    activeFocusOnTab: true
    Keys.onSpacePressed: on = !on
    Row {
      id: checkRowContent
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.spacing.controlGap
      Check { on: checkRow.on; anchors.verticalCenter: parent.verticalCenter }
      Label { text: checkRow.text; font.underline: checkRow.activeFocus }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: checkRow.on = !checkRow.on }
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true
  }
  Keys.priority: Keys.AfterItem
  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_Escape) {
      if (draft) closeEditor()
      else if (settingsOpen) closeSettings()
      else if (renaming) renaming = false
      else if (!keys.activeFocus) takeFocus()
      else dismissed()
      event.accepted = true
    } else if (event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier) && !draft && !settingsOpen) {
      openSearch(); event.accepted = true
    } else if (draft && event.key === Qt.Key_S && (event.modifiers & Qt.ControlModifier)) {
      saveEditor(); event.accepted = true
    } else if (keys.activeFocus && !draft && !settingsOpen) {
      if (event.key === Qt.Key_Slash) { openSearch(); event.accepted = true }
      else if (event.key === Qt.Key_N) { var c = columnRepeater.itemAt(0); if (c) c.focusAdd(); event.accepted = true }
      else if (event.key === Qt.Key_U) { if (view.undo) edit({ op: "undo" }); event.accepted = true }
      else if ((event.key === Qt.Key_Up || event.key === Qt.Key_Down) && projects.length) {
        var i = projects.findIndex(function(p) { return p.id === root.current })
        var n = Math.max(0, Math.min(projects.length - 1, i + (event.key === Qt.Key_Up ? -1 : 1)))
        if (n !== i) edit({ op: "select", id: projects[n].id })
        event.accepted = true
      }
    }
  }
  MouseArea { anchors.fill: parent; onClicked: root.takeFocus() }

  // ---------- header ----------
  Item {
    id: header
    anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: root.pad; rightMargin: root.pad }
    height: Style.space(56)

    Label {
      id: brand
      anchors.verticalCenter: parent.verticalCenter
      text: "PRACKER"
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.heading
      font.bold: true
    }
    TextField {
      id: searchField
      anchors { left: brand.right; leftMargin: root.pad; verticalCenter: parent.verticalCenter }
      width: Math.max(Style.space(180), Math.min(Style.space(340), header.width - brand.width - actions.width - root.pad * 4))
      placeholderText: "Search tasks, notes, steps…  ( / )"
      maximumLength: 120
      onTextChanged: root.runSearch()
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
          if (root.hits.length) root.hit = (root.hit + (event.key === Qt.Key_Down ? 1 : -1) + root.hits.length) % root.hits.length
          event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          root.choose(root.hits[root.hit]); event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
          if (text) text = ""; else root.takeFocus()
          event.accepted = true
        }
      }
    }
    Label {
      anchors { left: searchField.right; leftMargin: root.pad; right: actions.left; rightMargin: root.pad; verticalCenter: parent.verticalCenter }
      text: root.message || root.syncText
      color: root.message || (root.view.sync && root.view.sync.s === "err" && !root.busy) ? root.alertColor : root.dim
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }
    Row {
      id: actions
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      spacing: Style.spacing.sm
      Button { visible: !!root.view.undo; text: "Undo " + (root.view.undo || ""); onClicked: root.edit({ op: "undo" }) }
      Button { visible: root.view.connected === true; text: "Sync"; onClicked: root.syncRequested() }
      Button { text: "Full app"; tooltipText: "Gantt, wireframe, attachments, voice and AI"; onClicked: root.webRequested() }
      Button { text: "Settings"; onClicked: root.openSettings() }
      Button { text: "✕"; onClicked: root.dismissed() }
    }
    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: root.faint }
  }

  // ---------- connect and immediate banners ----------
  Column {
    id: banners
    anchors { left: parent.left; right: parent.right; top: header.bottom; leftMargin: root.pad; rightMargin: root.pad }
    topPadding: visibleChildren.length ? Style.spacing.lg : 0
    spacing: Style.spacing.md

    Rectangle {
      visible: root.loaded && !root.view.connected
      width: parent.width
      height: Style.space(44)
      color: root.wash
      radius: Style.cornerRadius
      Label {
        anchors { left: parent.left; leftMargin: Style.spacing.xxl; right: connectButton.left; verticalCenter: parent.verticalCenter }
        text: "This board is only on this computer. Connect it to share tasks with the web app and your phone."
        elide: Text.ElideRight
      }
      Button {
        id: connectButton
        anchors { right: parent.right; rightMargin: Style.spacing.lg; verticalCenter: parent.verticalCenter }
        text: "Connect…"; bordered: true; onClicked: root.openSettings()
      }
    }
    Rectangle {
      visible: root.alerts.length > 0
      width: parent.width
      height: alertFlow.implicitHeight + Style.spacing.lg * 2
      radius: Style.cornerRadius
      color: Qt.rgba(root.alertColor.r, root.alertColor.g, root.alertColor.b, 0.14)
      border { width: 1; color: root.alertColor }
      Flow {
        id: alertFlow
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Style.spacing.xxl }
        spacing: Style.spacing.lg
        Label { text: root.view.me ? "Immediate for you" : "Immediate"; font.bold: true; height: Style.space(26); verticalAlignment: Text.AlignVCenter }
        Repeater {
          model: root.alerts
          Button {
            required property var modelData
            height: Style.space(26)
            width: Math.min(implicitWidth, alertFlow.width)
            text: modelData.title + (modelData.project !== root.current ? "  ·  " + modelData.projectName : "")
            bordered: true
            onClicked: root.edit({ op: "select", id: modelData.project })
          }
        }
      }
    }
  }

  // ---------- projects ----------
  Item {
    id: side
    anchors { left: parent.left; top: banners.bottom; bottom: parent.bottom; margins: root.pad }
    width: Math.min(Style.space(230), root.width * 0.24)

    Flickable {
      anchors { left: parent.left; right: parent.right; top: parent.top; bottom: addProject.top; bottomMargin: Style.spacing.lg }
      contentHeight: projectColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      Column {
        id: projectColumn
        width: parent.width
        spacing: Style.spacing.xs
        Repeater {
          model: root.projects
          Rectangle {
            id: projectRow
            required property var modelData
            readonly property bool selected: modelData.id === root.current
            width: projectColumn.width
            height: Style.space(52)
            radius: Style.cornerRadius
            color: selected ? Style.selectedFillFor(root.fg, Commons.Color.accent) : projectMouse.containsMouse ? root.wash : "transparent"
            MouseArea {
              id: projectMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: { root.renaming = false; root.takeFocus(); root.edit({ op: "select", id: projectRow.modelData.id }) }
            }
            Label {
              id: projectName
              anchors { left: parent.left; right: projectCount.left; top: parent.top; margins: Style.spacing.lg }
              text: projectRow.modelData.name
              font.bold: projectRow.selected
              elide: Text.ElideRight
            }
            Label {
              id: projectCount
              anchors { right: parent.right; baseline: projectName.baseline; rightMargin: Style.spacing.lg }
              text: projectRow.modelData.done + "/" + projectRow.modelData.total
              color: projectRow.modelData.urgent ? root.alertColor : root.dim
              font.pixelSize: Style.font.bodySmall
            }
            Meter {
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Style.spacing.xl }
              value: projectRow.modelData.pct
            }
          }
        }
      }
    }
    TextField {
      id: addProject
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      placeholderText: "+ New project"
      maximumLength: 60
      onAccepted: if (text.trim()) { root.edit({ op: "add_project", name: text }); text = "" }
    }
  }

  // ---------- columns ----------
  Item {
    id: main
    anchors { left: side.right; right: parent.right; top: banners.bottom; bottom: parent.bottom; margins: root.pad }

    Label {
      anchors.centerIn: parent
      visible: root.loaded && !root.project
      text: "No projects yet. Add one on the left to get started."
      color: root.dim
    }

    Item {
      id: projectHeader
      visible: !!root.project
      anchors { left: parent.left; right: parent.right; top: parent.top }
      height: Style.space(32)
      Label {
        visible: !root.renaming
        anchors { left: parent.left; right: projectActions.left; rightMargin: Style.spacing.lg; verticalCenter: parent.verticalCenter }
        text: root.project ? root.project.name + "  ·  " + root.project.pct + "%" : ""
        font.pixelSize: Style.font.heading
        font.bold: true
        elide: Text.ElideRight
      }
      TextField {
        id: renameField
        visible: root.renaming
        anchors { left: parent.left; right: projectActions.left; rightMargin: Style.spacing.lg; verticalCenter: parent.verticalCenter }
        maximumLength: 60
        onAccepted: if (text.trim()) {
          root.edit({ op: "rename_project", id: root.current, name: text })
          root.renaming = false
          root.takeFocus()
        }
      }
      Row {
        id: projectActions
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        spacing: Style.spacing.sm
        Button {
          text: root.renaming ? "Cancel" : "Rename"
          onClicked: {
            root.renaming = !root.renaming
            if (root.renaming) { renameField.text = root.project.name; renameField.forceActiveFocus(); renameField.selectAll() }
          }
        }
        Button {
          readonly property bool isArmed: root.armed === "project:" + root.current
          text: !isArmed ? "Delete" : root.project && root.project.total ? "Delete project and its tasks?" : "Delete project?"
          foreground: isArmed ? root.alertColor : root.fg
          onClicked: {
            if (!isArmed) { root.arm("project:" + root.current); return }
            root.armed = ""
            root.edit({ op: "del_project", id: root.current })
          }
        }
      }
    }

    Row {
      visible: !!root.project
      anchors { left: parent.left; right: parent.right; top: projectHeader.bottom; bottom: parent.bottom; topMargin: Style.spacing.lg }
      spacing: Style.spacing.xxl
      Repeater {
        id: columnRepeater
        model: root.columns
        Rectangle {
          id: column
          required property var modelData
          required property int index
          readonly property var list: root.tasks[modelData.key] || []
          property bool follow: false   // show the task just added at the bottom
          function focusAdd() { addTask.forceActiveFocus() }
          onListChanged: if (follow) { follow = false; Qt.callLater(showEnd) }
          function showEnd() { scroller.contentY = Math.max(0, cards.implicitHeight - scroller.height) }
          width: (parent.width - parent.spacing * 2) / 3
          height: parent.height
          color: root.wash
          radius: Style.cornerRadius

          Label {
            id: columnTitle
            anchors { left: parent.left; top: parent.top; margins: Style.spacing.xxl }
            text: column.modelData.name
            font.bold: true
            font.pixelSize: Style.font.title
          }
          Label {
            anchors { right: parent.right; baseline: columnTitle.baseline; rightMargin: Style.spacing.xxl }
            text: column.list.length
            color: root.dim
          }

          Flickable {
            id: scroller
            anchors { left: parent.left; right: parent.right; top: columnTitle.bottom; bottom: addTask.top; margins: Style.spacing.lg }
            contentHeight: cards.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: QQC.ScrollBar { policy: scroller.contentHeight > scroller.height ? QQC.ScrollBar.AsNeeded : QQC.ScrollBar.AlwaysOff }
            Column {
              id: cards
              width: scroller.width
              spacing: Style.spacing.lg
              Label {
                visible: column.list.length === 0
                width: parent.width
                topPadding: Style.spacing.xxl
                horizontalAlignment: Text.AlignHCenter
                text: column.modelData.key === "done" ? "Finished tasks land here." : "No tasks here."
                color: root.dim
                font.pixelSize: Style.font.bodySmall
              }
              Repeater {
                model: column.list
                Rectangle {
                  id: card
                  required property var modelData
                  width: cards.width
                  height: cardContent.implicitHeight + Style.spacing.xl * 2
                  radius: Style.cornerRadius
                  color: root.bg
                  border { width: 1; color: modelData.urgent ? root.alertColor : cardMouse.containsMouse ? root.dim : root.faint }

                  MouseArea {
                    id: cardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openEditor(card.modelData)
                  }
                  Column {
                    id: cardContent
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Style.spacing.xl }
                    spacing: Style.spacing.md

                    Label { width: parent.width; text: card.modelData.title; font.bold: true; wrapMode: Text.Wrap }
                    Label {
                      readonly property string meta: [
                        card.modelData.owner,
                        card.modelData.due ? (card.modelData.late ? "Overdue " : "Due ") + root.shortDate(card.modelData.due) : "",
                        card.modelData.files ? card.modelData.files + (card.modelData.files === 1 ? " file" : " files") : ""
                      ].filter(Boolean).join("  ·  ")
                      visible: meta !== ""
                      width: parent.width
                      text: meta
                      color: card.modelData.late ? Commons.Color.urgent : root.dim
                      font.pixelSize: Style.font.bodySmall
                      elide: Text.ElideRight
                    }
                    Label {
                      visible: card.modelData.notes !== ""
                      width: parent.width
                      text: card.modelData.notes
                      color: root.dim
                      font.pixelSize: Style.font.bodySmall
                      wrapMode: Text.Wrap
                      maximumLineCount: 2
                      elide: Text.ElideRight
                    }
                    Repeater {
                      model: card.modelData.items
                      Item {
                        id: step
                        required property var modelData
                        width: cardContent.width
                        height: Math.max(Style.space(22), stepText.implicitHeight + Style.spacing.sm)
                        Check { id: stepCheck; on: step.modelData.done; y: (Style.space(22) - height) / 2 }
                        Label {
                          id: stepText
                          anchors { left: stepCheck.right; leftMargin: Style.spacing.lg; right: parent.right }
                          y: (Style.space(22) - Style.font.body * 1.3) / 2
                          text: step.modelData.text
                          color: step.modelData.done ? root.dim : root.fg
                          font.strikeout: step.modelData.done
                          wrapMode: Text.Wrap
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.edit({ op: "toggle", id: card.modelData.id, item: step.modelData.id, done: !step.modelData.done })
                        }
                      }
                    }
                    Meter { visible: card.modelData.items.length > 0; width: parent.width; value: card.modelData.pct }
                    Item {
                      width: parent.width
                      height: Style.space(24)
                      Button {
                        visible: column.index > 0
                        height: parent.height
                        horizontalPadding: Style.spacing.md
                        fontSize: Style.font.bodySmall
                        text: column.index > 0 ? "← " + root.columns[column.index - 1].name : ""
                        onClicked: root.edit({ op: "move", id: card.modelData.id, to: root.columns[column.index - 1].key })
                      }
                      Button {
                        visible: column.index < 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: parent.height
                        horizontalPadding: Style.spacing.md
                        fontSize: Style.font.bodySmall
                        text: "!"
                        tooltipText: card.modelData.urgentFlag ? "Clear Immediate" : "Mark as Immediate"
                        foreground: card.modelData.urgentFlag ? root.alertColor : root.dim
                        onClicked: root.edit({ op: "urgent", id: card.modelData.id, on: !card.modelData.urgentFlag })
                      }
                      Button {
                        visible: column.index < 2
                        anchors.right: parent.right
                        height: parent.height
                        horizontalPadding: Style.spacing.md
                        fontSize: Style.font.bodySmall
                        text: column.index < 2 ? root.columns[column.index + 1].name + " →" : ""
                        onClicked: root.edit({ op: "move", id: card.modelData.id, to: root.columns[column.index + 1].key })
                      }
                    }
                  }
                }
              }
            }
          }
          TextField {
            id: addTask
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Style.spacing.lg }
            placeholderText: "+ Add task"
            maximumLength: 120
            onAccepted: if (text.trim()) {
              column.follow = true
              root.edit({ op: "add_task", project: root.current, title: text, col: column.modelData.key })
              text = ""
            }
          }
        }
      }
    }
  }

  // ---------- search results ----------
  BorderSurface {
    id: searchResults
    visible: searchField.activeFocus && searchField.text.trim() !== ""
    x: header.x + searchField.x
    y: header.y + searchField.y + searchField.height + Style.spacing.sm
    width: Math.min(Math.max(searchField.width, Style.space(520)), root.width - x - root.pad)
    height: Math.min(resultColumn.implicitHeight, root.height - y - root.pad)
    color: root.bg
    borderSpec: root.borderSpec
    radius: Style.cornerRadius
    MouseArea { anchors.fill: parent; onWheel: function(w) { w.accepted = false } }

    Flickable {
      id: resultScroll
      anchors.fill: parent
      contentHeight: resultColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      QQC.ScrollBar.vertical: QQC.ScrollBar { policy: resultScroll.contentHeight > resultScroll.height ? QQC.ScrollBar.AsNeeded : QQC.ScrollBar.AlwaysOff }
      Column {
        id: resultColumn
        width: resultScroll.width
        padding: Style.spacing.sm
        Label {
          visible: root.hits.length === 0
          padding: Style.spacing.xl
          text: "Nothing matches “" + searchField.text.trim() + "”"
          color: root.dim
        }
        Repeater {
          model: root.hits
          Column {
            id: result
            required property var modelData
            required property int index
            readonly property bool current: index === root.hit
            width: resultColumn.width - resultColumn.padding * 2
            onCurrentChanged: if (current) {
              if (y < resultScroll.contentY) resultScroll.contentY = y
              else if (y + height > resultScroll.contentY + resultScroll.height) resultScroll.contentY = y + height - resultScroll.height
            }
            Label {
              visible: result.modelData.first
              leftPadding: Style.spacing.lg
              topPadding: Style.spacing.lg
              bottomPadding: Style.spacing.sm
              text: (result.modelData.kind === "project" ? "PROJECTS" : "TASKS") + "  ·  " + result.modelData.count
              color: root.dim
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
            Rectangle {
              width: parent.width
              height: resultBody.implicitHeight + Style.spacing.lg * 2
              radius: Style.cornerRadius
              color: result.current ? Style.selectedFillFor(root.fg, Commons.Color.accent) : resultMouse.containsMouse ? root.wash : "transparent"
              MouseArea {
                id: resultMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.hit = result.index
                onClicked: root.choose(result.modelData)
              }
              Column {
                id: resultBody
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: Style.spacing.lg; rightMargin: Style.spacing.lg }
                spacing: Style.spacing.xs
                Item {
                  width: parent.width
                  height: resultTitle.implicitHeight
                  Label {
                    id: resultTitle
                    anchors { left: parent.left; right: resultMeta.left; rightMargin: Style.spacing.lg }
                    textFormat: Text.StyledText
                    text: result.modelData.title
                    elide: Text.ElideRight
                  }
                  Label {
                    id: resultMeta
                    anchors { right: parent.right; baseline: resultTitle.baseline }
                    width: Math.min(implicitWidth, parent.width * 0.55)
                    text: result.modelData.meta
                    color: result.modelData.done ? Commons.Color.accent : root.dim
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideLeft
                  }
                }
                Label {
                  visible: result.modelData.why !== ""
                  width: parent.width
                  textFormat: Text.StyledText
                  text: result.modelData.why
                  color: root.dim
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                  maximumLineCount: 2
                  elide: Text.ElideRight
                }
              }
            }
          }
        }
      }
    }
  }

  // ---------- dialogs ----------
  Rectangle {
    anchors.fill: parent
    visible: !!root.draft || root.settingsOpen
    color: Qt.rgba(0, 0, 0, 0.55)
    MouseArea { anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.AllButtons; onWheel: function(w) { w.accepted = true } }

    BorderSurface {
      id: editor
      visible: !!root.draft
      anchors.centerIn: parent
      width: Math.min(Style.space(520), parent.width - root.pad * 2)
      height: Math.min(editorBody.implicitHeight + editorActions.height + root.pad * 3, parent.height - root.pad * 2)
      color: root.bg
      borderSpec: root.borderSpec
      radius: Style.cornerRadius

      Flickable {
        id: editorScroll
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: editorActions.top; margins: root.pad }
        contentHeight: editorBody.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
          id: editorBody
          width: editorScroll.width
          spacing: Style.spacing.lg
          Label { text: "Task"; color: root.dim }
          TextField { id: fTitle; width: parent.width; maximumLength: 120; onAccepted: root.saveEditor() }
          Row {
            width: parent.width
            spacing: Style.spacing.lg
            Column {
              width: (parent.width - parent.spacing * 2) / 3; spacing: Style.spacing.sm
              Label { text: "Owner"; color: root.dim }
              TextField { id: fOwner; width: parent.width; maximumLength: 40 }
            }
            Column {
              width: (parent.width - parent.spacing * 2) / 3; spacing: Style.spacing.sm
              Label { text: "Start date"; color: root.dim }
              TextField { id: fStart; width: parent.width; maximumLength: 10; placeholderText: "YYYY-MM-DD" }
            }
            Column {
              width: (parent.width - parent.spacing * 2) / 3; spacing: Style.spacing.sm
              Label { text: "Due date"; color: root.dim }
              TextField { id: fDue; width: parent.width; maximumLength: 10; placeholderText: "YYYY-MM-DD" }
            }
          }
          Label { text: "Notes"; color: root.dim }
          QQC.TextArea {
            id: fNotes
            width: parent.width
            height: Math.max(Style.space(60), implicitHeight)
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: root.fg
            selectionColor: Style.selectionFill
            selectedTextColor: root.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            KeyNavigation.priority: KeyNavigation.BeforeItem
            KeyNavigation.tab: newStep
            background: Rectangle {
              color: root.wash
              radius: Style.cornerRadius
              border { width: 1; color: fNotes.activeFocus ? Commons.Color.accent : root.faint }
            }
          }
          Label { text: "Checklist"; color: root.dim }
          Repeater {
            model: steps
            Item {
              id: stepRow
              required property int index
              required property string label
              required property bool checked
              width: editorBody.width
              height: Style.space(30)
              Check {
                id: rowCheck
                on: stepRow.checked
                anchors.verticalCenter: parent.verticalCenter
                MouseArea {
                  anchors.fill: parent
                  anchors.margins: -Style.spacing.sm
                  cursorShape: Qt.PointingHandCursor
                  onClicked: steps.setProperty(stepRow.index, "checked", !stepRow.checked)
                }
              }
              TextField {
                anchors { left: rowCheck.right; leftMargin: Style.spacing.lg; right: removeStep.left; verticalCenter: parent.verticalCenter }
                maximumLength: 200
                Component.onCompleted: text = stepRow.label
                onTextEdited: steps.setProperty(stepRow.index, "label", text)
              }
              Button {
                id: removeStep
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: "✕"
                onClicked: steps.remove(stepRow.index)
              }
            }
          }
          TextField { id: newStep; width: parent.width; maximumLength: 200; placeholderText: "+ Add step"; onAccepted: root.addStep() }
          CheckRow { id: fUrgent; text: "Immediate" }
          CheckRow { id: fAuto; text: "Move automatically as steps are ticked" }
        }
      }
      Item {
        id: editorActions
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: root.pad }
        height: Style.space(30)
        Button {
          readonly property bool isArmed: !!root.draft && root.armed === "task:" + root.draft.id
          text: isArmed ? "Delete task?" : "Delete"
          foreground: isArmed ? root.alertColor : root.fg
          onClicked: {
            if (!isArmed) { root.arm("task:" + root.draft.id); return }
            root.edit({ op: "del_task", id: root.draft.id })
            root.closeEditor()
          }
        }
        Label {
          anchors.centerIn: parent
          text: root.message
          color: root.alertColor
          font.pixelSize: Style.font.bodySmall
        }
        Row {
          anchors.right: parent.right
          spacing: Style.spacing.lg
          Button { text: "Cancel"; onClicked: root.closeEditor() }
          Button { text: "Save"; bordered: true; selected: true; onClicked: root.saveEditor() }
        }
      }
    }

    BorderSurface {
      visible: root.settingsOpen && !root.draft
      anchors.centerIn: parent
      width: Math.min(Style.space(480), parent.width - root.pad * 2)
      height: settingsBody.implicitHeight + root.pad * 2
      color: root.bg
      borderSpec: root.borderSpec
      radius: Style.cornerRadius
      Column {
        id: settingsBody
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.pad }
        spacing: Style.spacing.lg
        Label { text: "Settings"; font.bold: true; font.pixelSize: Style.font.heading }
        Label { text: "Your name, as it appears in task owners"; color: root.dim }
        TextField {
          id: fMe
          width: parent.width
          maximumLength: 40
          placeholderText: "Leave empty to be alerted about every Immediate task"
          onEditingFinished: if (root.settingsOpen && text.trim() !== (root.view.me || "")) root.edit({ op: "me", name: text })
        }
        Label { text: "Private GitHub repository for your board"; color: root.dim }
        TextField { id: fRepo; width: parent.width; enabled: !root.view.connected; placeholderText: "owner/name" }
        Label {
          width: parent.width
          wrapMode: Text.Wrap
          color: root.message ? root.alertColor : root.dim
          font.pixelSize: Style.font.bodySmall
          text: root.message || (root.view.connected
            ? "Connected. Disconnecting keeps the copy on this computer."
            : "Uses the GitHub sign-in from the gh command on this computer. Tasks already here are merged into the shared board.")
        }
        Row {
          anchors.right: parent.right
          spacing: Style.spacing.lg
          Button {
            text: root.view.connected ? "Disconnect" : "Connect"
            bordered: true
            onClicked: root.command(root.view.connected ? ["disconnect"] : ["connect", fRepo.text])
          }
          Button { text: "Close"; onClicked: { settingsBody.forceActiveFocus(); root.closeSettings() } }
        }
      }
    }
  }
}

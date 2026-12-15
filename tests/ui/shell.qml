import QtQuick
import QtTest
import Quickshell
import "plugin" as P

// Drives the real plugin with mouse and keyboard events. Started by run.sh.
ShellRoot {
  id: s
  property var board: null
  property var win: null
  property var steps: []
  property int at: 0
  property int failures: 0
  readonly property string out: Quickshell.env("OUT")

  P.Pracker { id: plugin }
  FloatingWindow { id: barWindow; visible: true; implicitWidth: 120; implicitHeight: 60; color: "#1f1f28"
    P.BarWidget { id: bar; height: 26; width: implicitWidth }
    P.BarWidget { id: sideBar; bar: fakeBar; x: 70; width: implicitWidth; height: implicitHeight }
  }
  QtObject { id: fakeBar; property bool vertical: true; property int barSize: 28; property string fontFamily: "monospace"; property color barForeground: "white"; property color urgent: "red"; property bool foregroundAnimationEnabled: false
    function hideTooltip(x) {} function showTooltip(x, t) {} }
  TestEvent { id: ev }

  function all(o, test, found) {
    found = found || []
    if (!o || o.visible === false) return found
    if (test(o)) found.push(o)
    for (var i = 0; i < (o.children || []).length; i++) all(o.children[i], test, found)
    return found
  }
  function one(test, what) { var f = all(board, test); if (!f.length) throw new Error("not found: " + what); return f[0] }
  function button(t) { return one(function(o) { return o.text === t && o.clicked !== undefined }, "button " + t) }
  function label(t) { return one(function(o) { return o.text === t && o.renderType !== undefined }, "label " + t) }
  function field(t) { return one(function(o) { return o.placeholderText === t }, "field " + t) }
  function inView(o) { for (var p = o.parent; p; p = p.parent) if (p.contentY !== undefined) { var y = o.mapToItem(p, 0, 0).y; return y >= 0 && y + o.height <= p.height + 1 } return true }
  function reveal(o) { for (var p = o.parent; p; p = p.parent) if (p.contentY !== undefined) { if (!inView(o)) p.contentY = Math.max(0, Math.min(p.contentHeight - p.height, o.mapToItem(p.contentItem, 0, 0).y - 40)); return } }
  function lastButton(t) { return all(board, function(o) { return o.text === t && o.clicked !== undefined }).pop() }
  function click(o) { reveal(o); ev.mouseClick(o, o.width / 2, o.height / 2, Qt.LeftButton, Qt.NoModifier, -1) }
  function key(k, m) { ev.keyClick(k, m || Qt.NoModifier, -1) }
  function type(t) { for (var i = 0; i < t.length; i++) ev.keyClickChar(t[i], Qt.NoModifier, -1) }
  function task(t) { var v = board.tasks; return v.start.concat(v.doing, v.done).filter(function(x) { return x.title === t })[0] }
  function check(name, ok) { if (!ok) failures++; console.log((ok ? "PASS " : "FAIL ") + name) }
  function shot(n) { board.grabToImage(function(r) { r.saveToFile(out + "/" + n + ".png") }) }

  readonly property string odd: "<b>bold</b> & \"quotes\" <img src=x>"
  Component.onCompleted: steps = [
    function() { plugin.open("{}"); for (var i = 0; i < plugin.data.length; i++) if (plugin.data[i].title === "Pracker") { win = plugin.data[i]; board = win.contentItem.children[0] } },
    function() { check("starts unconnected", board.view.connected === false); click(button("Connect…")) },
    function() { click(field("owner/name")); type("nope"); click(button("Connect")) },
    function() { check("bad repository is explained", board.message.indexOf("owner/name") >= 0); click(field("owner/name")); key(Qt.Key_A, Qt.ControlModifier); type("o/r"); click(button("Connect")) },
    function() { check("connect loads board", board.projects.length === 3 && !board.settingsOpen); shot("board") },
    function() { board.takeFocus(); key(Qt.Key_Slash); type("showroom") },
    function() { check("/ focuses search and finds a step in another project", board.hits.length === 1 && board.hits[0].title.indexOf("Pick cabinets") >= 0 && board.hits[0].why.indexOf("Step") >= 0); shot("search") },
    function() { key(Qt.Key_Return) },
    function() { check("Enter opens the task in its project", board.project.name === "Kitchen remodel" && !!board.draft && board.draft.title === "Pick cabinets"); key(Qt.Key_Escape) },
    function() { key(Qt.Key_F, Qt.ControlModifier); type("h") },
    function() { check("Ctrl+F opens search; projects come first", board.hits.length > 3 && board.hits[0].kind === "project"); shot("search-many") },
    function() { key(Qt.Key_A, Qt.ControlModifier); key(Qt.Key_Backspace); type("hero short") },
    function() { check("searches notes with all words", board.hits.length === 1 && board.hits[0].why.indexOf("Notes") >= 0); type(" zzz") },
    function() { check("no match shows nothing", board.hits.length === 0); key(Qt.Key_Escape) },
    function() { check("Esc clears the search", field("Search tasks, notes, steps…  ( / )").text === ""); type("Website") },
    function() { check("project name lists the project, not its tasks", board.hits.length === 1 && board.hits[0].kind === "project"); key(Qt.Key_Down); key(Qt.Key_Return) },
    function() { check("choosing a project selects it", board.project.name === "Website relaunch" && !board.draft) },
    function() { board.takeFocus(); key(Qt.Key_Down) },
    function() { check("down arrow changes project", board.project.name === "Kitchen remodel"); key(Qt.Key_Up) },
    function() { check("up arrow changes back", board.project.name === "Website relaunch"); key(Qt.Key_N); type("Typed task"); key(Qt.Key_Return) },
    function() { check("N, type, Enter adds a task", !!task("Typed task") && task("Typed task").col === "start"); check("the new task is scrolled into view", inView(label("Typed task"))); click(label("Typed task")) },
    function() { check("click opens editor", !!board.draft); click(field("+ Add step")); type("one"); key(Qt.Key_Return); type("two"); key(Qt.Key_S, Qt.ControlModifier) },
    function() { var t = task("Typed task"); check("editor saves steps, including one not yet added", !board.draft && t.items.length === 2); click(label("one")) },
    function() { check("ticking a step moves the task", task("Typed task").col === "doing"); click(label("two")) },
    function() { check("last step finishes the task", task("Typed task").col === "done"); board.takeFocus(); key(Qt.Key_U) },
    function() { check("U undoes", task("Typed task").col === "doing"); board.openEditor(task("Typed task")); click(all(board, function(o) { return o.placeholderText === "YYYY-MM-DD" })[1]); type("2026-02-31"); click(button("Save")) },
    function() { check("impossible date is refused, editor stays open", !!board.draft && board.message.indexOf("YYYY") >= 0); key(Qt.Key_Escape) },
    function() { check("Esc closes the editor only", !board.draft && win.visible); plugin.edit({ op: "add_task", project: board.current, title: odd, col: "doing" }) },
    function() { board.openEditor(task(odd)) },
    function() { click(lastButton("Delete")) },
    function() { check("first delete click only asks", !!task(odd) && !!board.draft); click(lastButton("Delete task?")) },
    function() { check("second click deletes", !task(odd) && !board.draft); plugin.edit({ op: "undo" }) },
    function() { check("text is shown literally", !!label(odd)); plugin.edit({ op: "urgent", id: task(odd).id, on: true }) },
    function() { check("bar counts and alerts", bar.alerts.length === 2 && bar.openCount === board.view.open && bar.tip.indexOf("<") < 0 && bar.width > 30); check("vertical bar fits", sideBar.width === 28 && sideBar.height > 20); click(field("+ New project")); type("Third"); key(Qt.Key_Return) },
    function() { check("new project is selected", board.project.name === "Third"); click(button("Rename")); key(Qt.Key_A, Qt.ControlModifier); type("Renamed"); key(Qt.Key_Return) },
    function() { check("rename", board.project.name === "Renamed"); click(button("Delete")) },
    function() { click(button("Delete project?")) },
    function() { check("delete project", board.projects.length === 3); board.parent = null; board.parent = win.contentItem; board.anchors.fill = undefined; board.width = 760; board.height = 460 },
    function() { var bad = all(board, function(o) { return o.clicked !== undefined && o.text && o.width > 0 && (o.mapToItem(board, 0, 0).x < 0 || o.mapToItem(board, o.width, 0).x > board.width) }); check("smallest window keeps every button inside", bad.length === 0); shot("small") },
    function() { plugin.close(); plugin.open("{}") },
    function() { check("reopens", win.visible); board.takeFocus(); key(Qt.Key_Escape) },
    function() { check("Esc closes the window", !win.visible && !plugin.opened) }
  ]
  Timer {
    interval: 1100; running: true; repeat: true
    onTriggered: {
      if (s.at >= s.steps.length) { console.log("DONE failures=" + s.failures); Qt.quit(); return }
      try { s.steps[s.at]() } catch (e) { s.failures++; console.log("FAIL step " + s.at + ": " + e) }
      s.at++
    }
  }
}

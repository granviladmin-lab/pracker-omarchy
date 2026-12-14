#!/usr/bin/env python3
"""Runs the interface test offscreen with made-up data and a fake GitHub.
Usage: run.py [OUTPUT_DIR]   (screenshots are saved there)"""
import datetime, json, os, re, subprocess, sys, tempfile
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tests"))
import test_engine as T

day = lambda n: (datetime.date.today() + datetime.timedelta(n)).isoformat()
board = {"v": 1, "projects": {}, "tasks": {}, "deleted": {}}
for i, (pid, name) in enumerate([("a", "Website relaunch"), ("b", "Kitchen remodel"), ("c", "Spring fundraiser")]):
    board["projects"][pid] = T.engine.norm_p({"name": name, "order": i + 1, "updated": 1}, pid)
def add(p, col, title, steps, **k):
    i = f"t{len(board['tasks'])}"
    items = [{"id": f"{i}-{n}", "text": s.lstrip("*"), "done": s[0] == "*"} for n, s in enumerate(steps)]
    board["tasks"][i] = T.engine.norm({"project": p, "col": col, "title": title, "items": items, "order": len(board["tasks"]), "updated": 1, "created": 1, **k}, i)
add("a", "start", "Launch checklist", ["Test on phones", "Speed check", "Announce launch"], owner="Priya", due=day(20))
add("a", "start", "Analytics setup", ["Choose a tool", "Define key events"], owner="Jon", due=day(12))
add("a", "doing", "Homepage wireframes", ["*Hero layout", "*Pricing section", "Mobile navigation"], owner="Maya", due=day(2), urgent=True, notes="Keep the hero short. Review with the team before building.")
add("a", "doing", "Content migration", ["*Export old posts", "Set up redirects"], owner="Priya", due=day(-1))
add("a", "done", "Brand refresh brief", ["*Collect reference sites", "*Draft the brief", "*Sign-off"], owner="Maya")
add("b", "start", "Pick cabinets", ["Visit showroom"]); add("b", "done", "Measure the room", [])
add("c", "doing", "Book the venue", ["*Call three places", "Sign the contract"])
T.Hub.board, T.Hub.rev = json.dumps(board).encode(), 1

out = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else tempfile.mkdtemp(prefix="pracker-shots-")
os.makedirs(out, exist_ok=True)
with tempfile.TemporaryDirectory() as d:
    shell = os.path.join(os.environ.get("OMARCHY_PATH", "/usr/share/omarchy"), "shell")
    for name, target in (("Commons", f"{shell}/Commons"), ("Ui", f"{shell}/Ui"), ("plugin", ROOT), ("shell.qml", f"{HERE}/shell.qml")):
        os.symlink(target, os.path.join(d, name))
    env = {**os.environ, "PRACKER_DIR": f"{d}/data", "PRACKER_API": f"http://127.0.0.1:{T.server.server_port}", "PRACKER_TOKEN": "fake", "OUT": out, "QT_QPA_PLATFORM": "offscreen"}
    r = subprocess.run(["quickshell", "-p", f"{d}/shell.qml"], env=env, capture_output=True, text=True, timeout=100)
log = re.sub(r"\x1b\[\d*m", "", r.stdout + r.stderr)
lines = [l for l in log.splitlines() if re.search(r"PASS|FAIL|DONE|ERROR|Error|@plugin|undefined", l)]
print("\n".join(l.split("qml: ")[-1] for l in lines)); print("screenshots:", out)
sys.exit(0 if "DONE failures=0" in log and not any("@plugin" in l for l in lines) else 1)

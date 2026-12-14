#!/usr/bin/env python3
"""Engine tests against a fake GitHub on localhost. Never touches the real board.
Set PRACKER_WEB=/path/to/index.html to also compare merging with the web app,
and PRACKER_SAMPLE=/path/to/board.json to start from a copy of a board."""
import atexit, base64, importlib.machinery, importlib.util, json, os, random, shutil, subprocess, sys, tempfile, threading, time, unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
ENGINE = os.path.join(HERE, "..", "pracker-engine")
loader = importlib.machinery.SourceFileLoader("engine", ENGINE)
spec = importlib.util.spec_from_loader("engine", loader)
engine = importlib.util.module_from_spec(spec)
loader.exec_module(engine)


class Hub(BaseHTTPRequestHandler):
    board, rev, puts, private, race, auth, delay = None, 0, 0, True, None, set(), 0

    def log_message(self, *a): pass

    def reply(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        Hub.auth.add(self.headers["Authorization"])
        time.sleep(Hub.delay)
        if self.path == "/repos/o/r":
            return self.reply(200, {"private": Hub.private, "permissions": {"push": True}})
        if self.path != "/repos/o/r/contents/board.json" or Hub.board is None:
            return self.reply(404, {})
        self.reply(200, {"sha": str(Hub.rev), "encoding": "base64", "content": base64.encodebytes(Hub.board).decode()})

    def do_PUT(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if Hub.race:
            Hub.race, f = None, Hub.race
            f()
        if body.get("sha") != (str(Hub.rev) if Hub.board is not None else None):
            return self.reply(409, {})
        Hub.board, Hub.rev, Hub.puts = base64.b64decode(body["content"]), Hub.rev + 1, Hub.puts + 1
        self.reply(200, {})


server = ThreadingHTTPServer(("127.0.0.1", 0), Hub)
threading.Thread(target=server.serve_forever, daemon=True).start()


class Device:
    def __init__(self, connect=True):
        self.dir = tempfile.mkdtemp(prefix="pracker-test-")
        atexit.register(shutil.rmtree, self.dir, True)
        self.api = f"http://127.0.0.1:{server.server_port}"
        if connect: self.run("connect", "o/r")

    def run(self, *args, stdin="", ok=True):
        r = subprocess.run([ENGINE, *args], input=stdin, capture_output=True, text=True,
                           env={**os.environ, "PRACKER_DIR": self.dir, "PRACKER_API": self.api, "PRACKER_TOKEN": "fake"})
        if ok and r.returncode: raise AssertionError(r.stderr)
        return r

    def op(self, ok=True, **o): return self.run("op", stdin=json.dumps(o) + "\n", ok=ok)
    def sync(self, ok=True): return self.run("sync", ok=ok)
    def get(self, name):
        with open(os.path.join(self.dir, name), encoding="utf-8") as f: return json.load(f)
    @property
    def board(self): return self.get("board.json")
    @property
    def view(self): return self.get("view.json")
    def task(self, title): return next(t for t in self.board["tasks"].values() if t["title"] == title)


def seed():
    items = [{"id": "a", "text": "One", "done": False}, {"id": "b", "text": "Two", "done": False}]
    t = dict(project="p", col="start", owner="", due="", start="", auto=True, urgent=False, ex=False, notes="", files=[], created=1, updated=1000)
    return {"v": 1, "projects": {"p": dict(id="p", name="Café ☕", order=1, updated=1, desc="", start="", end="")},
            "tasks": {"t1": dict(t, id="t1", title="First", order=1, items=items), "t2": dict(t, id="t2", title="Second", order=2, items=[])},
            "deleted": {}}


class Tests(unittest.TestCase):
    def setUp(self):
        Hub.board, Hub.rev, Hub.puts, Hub.private, Hub.race = json.dumps(seed(), ensure_ascii=False).encode(), 1, 0, True, None

    remote = property(lambda s: json.loads(Hub.board))

    def test_first_sync_is_read_only(self):
        d = Device(); d.sync(); d.sync()
        self.assertEqual(Hub.puts, 0); self.assertEqual(d.board, seed()); self.assertEqual(d.view["sync"]["s"], "ok")

    def test_real_board_copy_is_read_only(self):
        sample = os.environ.get("PRACKER_SAMPLE")
        if not sample: self.skipTest("no sample")
        with open(sample, "rb") as f: Hub.board = f.read()
        want = self.remote
        d = Device(); d.sync()
        print(f"\n  sample: {len(want['tasks'])} tasks, pushes after two syncs: {Hub.puts}")
        self.assertEqual(d.board["tasks"].keys(), want["tasks"].keys())
        self.assertEqual(d.board["projects"].keys(), want["projects"].keys())
        for k, t in want["tasks"].items():
            for f, v in t.items(): self.assertEqual(d.board["tasks"][k][f], v)
        puts = Hub.puts; d.sync(); self.assertEqual(Hub.puts, puts)
        t = next(iter(want["tasks"])); d.op(op="urgent", id=t, on=True); d.sync()
        others = lambda b: {k: v for k, v in b["tasks"].items() if k != t}
        self.assertEqual(others(self.remote), others(d.board)); self.assertEqual(len(self.remote["tasks"]), len(want["tasks"]))

    def test_two_devices(self):
        a, b = Device(), Device()
        a.op(op="add_task", project="p", title="From A", col="doing"); b.op(op="move", id="t2", to="done")
        a.sync(); b.sync(); a.sync()
        self.assertEqual(a.board, b.board); self.assertEqual(a.board, self.remote)
        self.assertEqual(a.task("Second")["col"], "done"); self.assertEqual(b.task("From A")["col"], "doing")

    def test_newest_edit_wins(self):
        a, b = Device(), Device()
        e = dict(op="edit", id="t2", items=[])
        a.op(**e, title="Old"); time.sleep(.01); b.op(**e, title="New")
        b.sync(); a.sync(); b.sync()
        self.assertEqual(a.board["tasks"]["t2"]["title"], "New"); self.assertEqual(a.board, b.board)

    def test_conflict_retries(self):
        a, b = Device(), Device()
        a.op(op="add_task", project="p", title="A"); b.op(op="add_task", project="p", title="B")
        Hub.race = b.sync
        a.sync()
        self.assertLessEqual({"A", "B"}, {t["title"] for t in self.remote["tasks"].values()})

    def test_edit_during_push_is_kept(self):
        a = Device(); a.op(op="add_task", project="p", title="A")
        Hub.race = lambda: a.op(op="add_task", project="p", title="Mid")
        a.sync(); a.sync()
        self.assertLessEqual({"A", "Mid"}, {t["title"] for t in self.remote["tasks"].values()})

    def test_delete_and_undo(self):
        a, b = Device(), Device()
        a.op(op="del_project", id="p"); a.sync(); b.sync()
        self.assertEqual((b.board["tasks"], b.board["projects"]), ({}, {}))
        a.op(op="undo"); a.sync(); b.sync()
        self.assertEqual(set(b.board["tasks"]), {"t1", "t2"}); self.assertEqual(b.board["projects"]["p"]["name"], "Café ☕")

    def test_undo_beats_synced_edit(self):
        a = Device(); a.op(op="move", id="t2", to="done"); a.sync(); a.op(op="undo"); a.sync()
        self.assertEqual(self.remote["tasks"]["t2"]["col"], "start")

    def test_clock_skew(self):
        s = seed(); s["tasks"]["t2"]["updated"] = future = engine.now_ms() + 3600000; Hub.board = json.dumps(s).encode()
        a = Device(); a.op(op="move", id="t2", to="doing"); a.sync()
        self.assertEqual(self.remote["tasks"]["t2"]["col"], "doing"); self.assertGreater(self.remote["tasks"]["t2"]["updated"], future)
        a.op(op="del_task", id="t2"); a.sync(); self.assertNotIn("t2", self.remote["tasks"])

    def test_checklist_auto_move(self):
        a = Device()
        a.op(op="toggle", id="t1", item="a", done=True); self.assertEqual(a.board["tasks"]["t1"]["col"], "doing")
        a.op(op="toggle", id="t1", item="b", done=True); self.assertEqual(a.board["tasks"]["t1"]["col"], "done")
        a.op(op="toggle", id="t1", item="b", done=False); self.assertEqual(a.board["tasks"]["t1"]["col"], "doing")
        a.op(op="move", id="t1", to="done"); self.assertTrue(all(i["done"] for i in a.board["tasks"]["t1"]["items"]))

    def test_alerts(self):
        a = Device(); a.op(op="edit", id="t2", title="Second", owner="Sam Lee", urgent=True, items=[])
        self.assertEqual(len(a.view["alerts"]), 1)
        a.op(op="me", name="Alex"); self.assertEqual(a.view["alerts"], [])
        a.op(op="me", name="sam"); self.assertEqual(len(a.view["alerts"]), 1)
        a.op(op="move", id="t2", to="done"); self.assertEqual(a.view["alerts"], [])

    def test_public_repo_refused(self):
        a = Device(); a.op(op="add_task", project="p", title="Secret"); Hub.private = False
        self.assertIn("public", a.sync(ok=False).stderr); self.assertEqual(Hub.puts, 0); self.assertEqual(a.view["sync"]["s"], "err")

    def test_offline_then_back(self):
        a = Device(); api, a.api = a.api, "http://127.0.0.1:9"
        a.op(op="add_task", project="p", title="Offline"); self.assertIn("offline", a.sync(ok=False).stderr)
        a.api = api; a.sync(); self.assertIn("Offline", [t["title"] for t in self.remote["tasks"].values()])

    def test_bad_remote_is_not_overwritten(self):
        a = Device(); a.op(op="add_task", project="p", title="Local"); Hub.board = b"not json"
        a.sync(ok=False); self.assertEqual(Hub.board, b"not json"); self.assertEqual(a.view["sync"]["s"], "err")
        Hub.board = b"[]"; a.sync(ok=False); self.assertEqual(Hub.board, b"[]")

    def test_bad_input(self):
        a = Device()
        before = a.board
        for o in (dict(op="edit", id="t2", title="x", due="2026-13-40"), dict(op="edit", id="t2", title="x", due="soon"),
                  dict(op="add_task", project="p", title=" "), dict(op="move", id="nope", to="done"), dict(op="zap")):
            self.assertEqual(a.op(ok=False, **o).returncode, 1)
        self.assertEqual(a.board, before)

    def test_unknown_fields_survive(self):
        s = seed(); s["tasks"]["t2"]["later"] = {"x": 1}; Hub.board = json.dumps(s).encode()
        a = Device(); a.op(op="move", id="t2", to="done"); a.sync(); self.assertEqual(self.remote["tasks"]["t2"]["later"], {"x": 1})

    def test_slow_server_is_stopped(self):
        a = Device(); a.op(op="add_task", project="p", title="Kept"); Hub.delay = 5; os.environ["PRACKER_DEADLINE"] = "1"
        try:
            start = time.time(); self.assertIn("too long", a.sync(ok=False).stderr); self.assertLess(time.time() - start, 3)
        finally:
            Hub.delay = 0; del os.environ["PRACKER_DEADLINE"]
        self.assertEqual(a.view["sync"]["s"], "err"); a.sync(); self.assertIn("Kept", [t["title"] for t in self.remote["tasks"].values()])

    def test_damaged_local_files_are_kept(self):
        a = Device()
        for n in ("board.json", "config.json", "undo.json"):
            with open(os.path.join(a.dir, n), "w") as f: f.write('{"v":1,"tas')
        a.run("view"); self.assertEqual(len([n for n in os.listdir(a.dir) if ".damaged-" in n]), 3)
        a.run("connect", "o/r"); self.assertEqual(set(a.board["tasks"]), {"t1", "t2"}); self.assertEqual(Hub.puts, 0)

    def test_malformed_tasks(self):
        s = seed(); s["tasks"].update(x1=None, x2={"items": [None, 3, {}], "order": "z", "due": 5, "files": {}, "updated": "9"}, x3=[1]); Hub.board = json.dumps(s).encode()
        a = Device(); self.assertEqual(a.view["sync"]["s"], "ok"); a.op(op="move", id="x2", to="done"); a.sync()

    def test_many_edits_at_once(self):
        a = Device()
        ts = [threading.Thread(target=a.op, kwargs=dict(op="add_task", project="p", title=f"T{i}")) for i in range(20)]
        ts.append(threading.Thread(target=a.sync))
        [t.start() for t in ts]; [t.join() for t in ts]; a.sync()
        self.assertEqual(len(self.remote["tasks"]), 22); self.assertEqual(len({t["order"] for t in a.board["tasks"].values()}), 22)

    def test_large_board(self):
        s = seed(); t = s["tasks"]["t1"]
        for i in range(3000): s["tasks"][f"b{i}"] = dict(t, id=f"b{i}", order=i, notes="n" * 300)
        Hub.board = json.dumps(s).encode(); a = Device(); start = time.time(); a.op(op="move", id="b5", to="done")
        took = time.time() - start; print(f"\n  3,000 tasks: one edit took {took:.2f}s"); self.assertLess(took, 3)

    def test_private_files_and_fake_token(self):
        a = Device()
        for n in ("board.json", "config.json", "view.json"): self.assertEqual(os.stat(os.path.join(a.dir, n)).st_mode & 0o77, 0)
        self.assertEqual(Hub.auth, {"Bearer fake"})

    def test_merge_matches_web_app(self):
        web = os.environ.get("PRACKER_WEB")
        if not web or not shutil.which("node"): self.skipTest("no web app source")
        rnd, now, cases = random.Random(7), engine.now_ms(), []
        def half(tag):
            b = {"v": 1, "projects": {}, "tasks": {}, "deleted": {}}
            for i in range(6):
                if rnd.random() < .7: b["projects"][f"p{i}"] = engine.norm_p({"name": f"{tag}{i}", "updated": now + rnd.randint(1, 10 ** 6)}, f"p{i}")
                if rnd.random() < .3: b["deleted"][f"p{i}"] = now + rnd.randint(1, 10 ** 6)
            for i in range(12):
                if rnd.random() < .7: b["tasks"][f"t{i}"] = engine.norm({"title": f"{tag}{i}", "project": f"p{i % 6}", "updated": now + rnd.randint(1, 10 ** 6)}, f"t{i}")
                if rnd.random() < .3: b["deleted"][f"t{i}"] = now + rnd.randint(1, 10 ** 6)
            return b
        for _ in range(300): cases.append([half("L"), half("R")])
        with open(web, encoding="utf-8") as f: src = f.read()
        def fn(name):
            s = src.index(f"function {name}("); e = src.index("\n}", s) if name == "mergeRemote" else src.index("\n", s)
            return src[s:e + 2] if name == "mergeRemote" else src[s:e]
        js = ("const uid=()=>'x',DEFP='p1',CN={start:1,doing:1,done:1};let tasks,projects,tomb;"
              "const clone=o=>JSON.parse(JSON.stringify(o)),projTasks=p=>Object.values(tasks).filter(t=>t.project===p);"
              "const validDate=d=>/^\\d{4}-\\d{2}-\\d{2}$/.test(String(d||''))?d:'';\n"
              + "\n".join(map(fn, ("normP", "norm", "mergeRemote"))) +
              "\nconst C=JSON.parse(require('fs').readFileSync(0,'utf8'));"
              "console.log(JSON.stringify(C.map(([l,r])=>{tasks=l.tasks;projects=l.projects;tomb=l.deleted;mergeRemote(r);return {v:1,projects,tasks,deleted:tomb}})))")
        out = subprocess.run(["node", "-e", js], input=json.dumps(cases), capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        for (l, r), want in zip(cases, json.loads(out.stdout)):
            b = engine.Board(l); b.merge(r); self.assertEqual(b.raw(), want)


if __name__ == "__main__":
    unittest.main()

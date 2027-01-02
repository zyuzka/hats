"""The cases of the notes' term: what the start hook removes and what it keeps (handoff_clean.py).

handoff.test.sh runs this file on the copy of the hook it tests and counts its lines, one per check:
  ok<TAB>name   or   bad<TAB>name<TAB>what was there instead
By hand: python3 -I plugin/tests/keep_notes_cases.py plugin/scripts
Every case has a home of its own in a temporary folder; the real settings and notes are never touched.
"""
import fcntl
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HOOKS = os.path.realpath(sys.argv[1])
FIXTURE = os.path.join(os.path.dirname(os.path.realpath(__file__)), "fixtures", "keep-notes-days.json")
DAY = 24 * 3600
STAMP = "%Y-%m-%dT%H:%M:%SZ"
DEAD = (99990, "Thu Jan 1 00:00:00 2026")
OTHER_DEAD = (99991, "Thu Jan 1 00:00:00 2026")
HEADER = "# Resume index — written by the Hats plugin; do not edit"
TEXT = "## NOW\n\nthe line\n"


def get_started(pid):
    env = dict(os.environ, LC_ALL="C", TZ="UTC")
    out = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], env=env, stdout=subprocess.PIPE, text=True, check=True)
    return " ".join(out.stdout.split())


LIVE = (os.getpid(), get_started(os.getpid()))


def get_stamp(days):
    return time.strftime(STAMP, time.gmtime(time.time() - days * DAY))


def get_key(path):
    return hashlib.sha256(os.fsencode(path)).hexdigest()


def check(name, passed, found=""):
    line = "ok\t%s" % name if passed else "bad\t%s\t%s" % (name, " ".join(str(found).split())[:400])
    print(line, flush=True)


class World:
    def __init__(self, term=90):
        self.home = os.path.realpath(tempfile.mkdtemp(prefix="keep-notes-"))
        self.config = os.path.join(self.home, ".claude")
        self.memory = os.path.join(self.config, "projects", "-p", "memory")
        self.markers = os.path.join(self.config, "state", "handoff")
        self.taken = os.path.join(self.markers, "taken")
        self.created = os.path.join(self.markers, "created")
        self.hats = os.path.join(self.home, "Library", "Application Support", "Hats")
        self.work = os.path.join(self.home, "work")
        for folder in (self.memory, self.created, self.hats, self.work):
            os.makedirs(folder)
        self.put(os.path.join(self.config, "settings.json"), json.dumps(
            {"hooks": {"SessionStart": [{"hooks": [{"command": "handoff.py start"}]}]}}))
        if term != "none":
            self.term(term)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        subprocess.run(["chmod", "-R", "u+rwx", self.home], stderr=subprocess.DEVNULL, check=False)
        shutil.rmtree(self.home, ignore_errors=True)

    def term(self, value):
        self.put(os.path.join(self.hats, "window-thresholds.json"), json.dumps({"keep_notes_days": value}))

    def put(self, path, text):
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)

    def note(self, slug="t", days=91, folder=None, saved=None, created=None, changed=None, sha=None):
        path = os.path.join(folder or self.memory, "resume-%s.md" % slug)
        self.put(path, TEXT)
        self.record(path, days if saved is None else saved, days if created is None else created, sha)
        self.index()
        self.age(path, days if changed is None else changed)
        return path

    def record(self, path, saved, created, sha=None):
        self.put(self.record_of(path), json.dumps({
            "note": path,
            "created_at": get_stamp(created),
            "saved_at": get_stamp(saved),
            "sha256": sha or hashlib.sha256(TEXT.encode()).hexdigest(),
        }))

    def record_of(self, path):
        return os.path.join(self.created, get_key(path) + ".json")

    def index(self):
        names = [name for name in sorted(os.listdir(self.memory)) if name.startswith("resume-") and name != "resume-index.md"]
        rows = ["- [topic](<%s>) — saved %s, folder /w" % (name, get_stamp(1)) for name in names]
        self.put(os.path.join(self.memory, "resume-index.md"), "\n".join([HEADER, "", "about", "", *rows]) + "\n")

    def is_indexed(self, path):
        with open(os.path.join(self.memory, "resume-index.md"), encoding="utf-8") as f:
            return "(<%s>)" % os.path.basename(path) in f.read()

    def age(self, path, days):
        at = time.time() - days * DAY
        os.utime(path, (at, at))

    def marker(self, name, path, proc=DEAD, days=91, saved_at=None, cwd="/elsewhere"):
        self.put(os.path.join(self.markers, name + ".json"), json.dumps({
            "pid": proc[0], "started": proc[1], "cwd": cwd, "note": path, "topic": "t",
            "saved_at": saved_at or get_stamp(days),
        }))

    def readers(self, path, *procs):
        os.makedirs(self.taken, exist_ok=True)
        self.put(os.path.join(self.taken, get_key(path) + ".json"), json.dumps({
            "note": path,
            "readers": [{"pid": pid, "started": started, "session": None, "at": get_stamp(91)} for pid, started in procs],
        }))

    def env(self, **extra):
        env = {key: value for key, value in os.environ.items() if not key.startswith(("CLAUDE", "HANDOFF", "HATS"))}
        env.update(HOME=self.home, HANDOFF_TEST="1", CLAUDE_CODE_SESSION_ATTENDED="1")
        env.update(extra)
        return env

    def popen(self, *args, stdin="", code=None, **extra):
        command = [sys.executable, "-I", "-B", os.path.join(HOOKS, "handoff.py"), *args]
        # The real 0.5 s of the removal ran out on a busy machine. What is run through code sets its own time.
        if not code:
            extra = dict({"HANDOFF_TEST_CLEAN_BUDGET": "30"}, **extra)
        if code:
            command = [sys.executable, "-I", "-B", "-c", code, HOOKS, *args]
        proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, env=self.env(**extra), cwd=self.work)
        proc.stdin.write(stdin)
        proc.stdin.close()
        proc.stdin = None
        return proc

    def run(self, *args, **extra):
        proc = self.popen(*args, **extra)
        out, _ = proc.communicate(timeout=60)
        return proc.returncode, out

    def input(self, source="startup"):
        return json.dumps({"session_id": "s", "cwd": self.work, "source": source})

    def start(self, source="startup", **extra):
        return self.run("start", stdin=self.input(source), **extra)

    def start_open(self, **extra):
        return self.popen("start", stdin=self.input(), **dict({"HANDOFF_TEST_CLEAN_BUDGET": "30"}, **extra))

    def save(self, path, proc=DEAD, **extra):
        return self.run("save", "--cwd", self.work, "--note", path, "--topic", "t",
                        HANDOFF_PROCESS="%d:%s" % proc, **extra)

    def quiet(self):
        """As if the last save or read were a minute ago: a younger one stops the removal."""
        path = os.path.join(self.markers, "saves.stamp")
        if os.path.exists(path):
            self.age(path, 60 / DAY)

    def log(self, back=1):
        try:
            with open(os.path.join(self.markers, "runs.log"), encoding="utf-8") as f:
                return json.loads(f.read().splitlines()[-back])
        except (OSError, IndexError):
            return {}


def is_whole(world, path):
    return os.path.exists(path) and world.is_indexed(path) and os.path.exists(world.record_of(path))


def is_gone(world, path):
    return not os.path.lexists(path) and not world.is_indexed(path) and not os.path.exists(world.record_of(path))


def check_kept(name, world, path, reason, **extra):
    world.start(**extra)
    log = world.log()
    found = "exists=%s log=%s" % (os.path.lexists(path), {key: log.get(key) for key in ("removed", "kept", "clean", "clean_error")})
    check(name, os.path.lexists(path) and not log.get("removed") and (log.get("kept") or {}).get(reason) == 1, found)


def wait_until(is_met, seconds=10):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if is_met():
            return True
        time.sleep(0.01)
    return False


INSIDE = """import sys, time
sys.path.insert(0, sys.argv[1])
import handoff_clean, handoff_state
handoff_state.deadline = time.monotonic() + 60
handoff_clean.CLEAN_BUDGET_S = 60
seen = {}
%s
began = time.monotonic()
handoff_clean.clean_notes(seen, [])
print(round((time.monotonic() - began) * 1000), seen)
"""


def clean_with(world, prepare="", *args, **extra):
    _, out = world.run(*args, code=INSIDE % prepare, **extra)
    return out


WRITE_BEFORE_THE_LOCKS = """
def clean_folder(*args, real=handoff_clean.clean_folder):
    with open(sys.argv[2], "w") as f:
        f.write(sys.argv[3])
    real(*args)
handoff_clean.clean_folder = clean_folder
"""
SAVE_WAITS_FOR_THE_LOCK = """
import os, subprocess
from handoff_paths import get_saves_path
before = os.stat(get_saves_path()).st_mtime_ns
def get_index_lock(*args, real=handoff_clean.get_index_lock):
    lock = real(*args)
    save = subprocess.Popen([sys.executable, "-I", "-B", sys.argv[1] + "/handoff.py", *sys.argv[2:]], stdout=open(os.environ["OUT"], "w"))
    end = time.monotonic() + 20
    while os.stat(get_saves_path()).st_mtime_ns == before and time.monotonic() < end:
        time.sleep(0.01)
    return lock
handoff_clean.get_index_lock = get_index_lock
"""


def case_old_note():
    with World() as world:
        old, fresh = world.note("old"), world.note("fresh", days=45)
        world.marker("a", old)
        world.readers(old, DEAD)
        code, out = world.start()
        log = world.log()
        check("old note: the file, the index line and the record are removed", is_gone(world, old), log)
        check("not old: 45 days, term 90 — kept whole", is_whole(world, fresh), log)
        check("runs.log: the numbers and the reasons", log.get("removed") == 1 and log.get("kept") == {"fresh": 1}, log)
        text = json.dumps(log)
        check("runs.log: no name, path or topic of a note", "resume-" not in text and "memory" not in text, text)
        check("old note: the answer of the hook is one JSON object, code 0", code == 0 and isinstance(json.loads(out), dict), out)
    with World(term=30) as world:
        note = world.note(days=45)
        world.start()
        check("45 days, term 30 — removed", is_gone(world, note), world.log())
    with World() as world:
        folder = os.path.join(world.hats, "notes", "0123456789abcdef")
        os.makedirs(folder)
        note = world.note(folder=folder)
        world.start()
        check("a note of the Hats notes folder is removed too", not os.path.exists(note), world.log())


def case_boundary():
    for days, stays in ((89.99, True), (90.01, False)):
        with World() as world:
            note = world.note(days=days)
            world.start()
            check("the edge of the term: %s days" % days, os.path.exists(note) == stays, world.log())


def case_table():
    with open(FIXTURE, encoding="utf-8") as f:
        table = json.load(f)
    check("table: at least 18 files", len(table["files"]) >= 18, len(table["files"]))
    for entry in table["files"]:
        with World(term="none") as world:
            if entry["text"] is not None:
                world.put(os.path.join(world.hats, "window-thresholds.json"), entry["text"])
            term = entry["claude"]
            far = world.note("far", days=400 if term is None else term + 1)
            near = world.note("near", days=100 if term is None else term - 1)
            world.start()
            log = world.log()
            check("table, %s: the older note" % entry["name"], os.path.exists(far) == (term is None), log)
            check("table, %s: the newer note" % entry["name"], is_whole(world, near), log)
            check("table, %s: runs.log says when there is no term" % entry["name"], (log.get("clean") == "no-term") == (term is None), log)
    with World() as world:
        note = world.note()
        path = os.path.join(world.hats, "window-thresholds.json")
        os.rename(path, path + ".real")
        os.symlink(path + ".real", path)
        world.start()
        check("the term's file is a link — nothing removed", is_whole(world, note), world.log())
    with World() as world:
        note = world.note()
        world.start(HATS_STATE_HOME="relative")
        check("HATS_STATE_HOME is relative, no Hats folder — nothing removed", is_whole(world, note), world.log())


def case_not_ours():
    with World() as world:
        note = world.note()
        os.unlink(world.record_of(note))
        world.marker("a", note)
        world.start()
        check("no record (made by hand or before the update), with a marker — not touched",
              os.path.exists(note) and world.is_indexed(note), world.log())
    with World() as world:
        note = world.note()
        world.put(world.record_of(note), "{")
        check_kept("a broken record", world, note, "bad-record")
    with World() as world:
        note, other = world.note(), world.note("other", days=1)
        os.replace(world.record_of(other), world.record_of(note))
        check_kept("a record of another path", world, note, "bad-record")
    for missing in ("saved_at", "sha256"):
        with World() as world:
            note, other = world.note(), world.note("other")
            record = {"note": note, "created_at": get_stamp(91), "saved_at": None, "sha256": None}
            del record[missing]
            world.put(world.record_of(note), json.dumps(record))
            world.start()
            check("a record without %s: its note stays, the other goes" % missing,
                  is_whole(world, note) and is_gone(world, other) and world.log().get("kept") == {"bad-record": 1}, world.log())
    with World() as world:
        note = world.note()
        world.put(world.record_of(note), json.dumps({"note": note, "created_at": get_stamp(91), "saved_at": None, "sha256": None}))
        check_kept("created, never saved", world, note, "not-saved")
    for name in ("resume-index.md", "MEMORY.md", "note.md", "resume-Big.md", "resume-t.txt"):
        with World() as world:
            path = os.path.join(world.memory, name)
            world.note("x", days=1)
            world.put(path, HEADER + "\n" if name == "resume-index.md" else TEXT)
            world.record(path, 91, 91, hashlib.sha256(open(path, "rb").read()).hexdigest())
            world.age(path, 91)
            check_kept("the name %s is not one `new` gives" % name, world, path, "place")
    for folder in (("elsewhere",), (".claude", "projects", "-p", "memory", "sub"), (".claude", "projects", "-p", "docs"),
                   ("Library", "Application Support", "Hats", "notes", "not-a-hash")):
        with World() as world:
            path = os.path.join(world.home, *folder)
            os.makedirs(path)
            check_kept("the folder %s is not a notes folder" % "/".join(folder), world, world.note(folder=path), "place")


def case_times():
    for field in ("saved", "created", "changed"):
        with World() as world:
            check_kept("only %s is newer than the term" % field, world, world.note(**{field: 45}), "fresh")
        with World() as world:
            check_kept("%s is in the future" % field, world, world.note(**{field: -2}), "clock")
    with World() as world:
        note = world.note()
        world.marker("a", note, days=45)
        check_kept("a marker newer than the term", world, note, "fresh")
    for value in ("yesterday", get_stamp(-2)):
        with World() as world:
            note = world.note()
            world.marker("a", note, saved_at=value)
            check_kept("a marker's time is %s" % ("unreadable" if value == "yesterday" else "in the future"), world, note, "clock")


def case_file():
    with World() as world:
        note = world.note()
        world.put(note, TEXT + "a line by hand\n")
        world.age(note, 91)
        check_kept("changed after the last save", world, note, "edited")
    with World() as world:
        note = world.note()
        os.link(note, os.path.join(world.home, "second"))
        check_kept("a second hard link", world, note, "links")
    with World() as world:
        note = world.note()
        real = os.path.join(world.memory, "resume-real.md")
        os.rename(note, real)
        os.symlink(real, note)
        world.start()
        check("a link in place of the note", os.path.islink(note) and os.path.exists(real) and world.log().get("kept") == {"place": 1}, world.log())
    with World() as world:
        note = world.note()
        code = ("import os, runpy, sys\nos.getuid = lambda: 4242424\nsys.argv = [sys.argv[1] + '/handoff.py'] + sys.argv[2:]\n"
                "runpy.run_path(sys.argv[0], run_name='__main__')")
        check_kept("another user's file", world, note, "owner", code=code)
    with World() as world:
        note = world.note()
        os.unlink(note)
        os.mkdir(note)
        world.age(note, 91)
        check_kept("a folder in place of the note", world, note, "not-file")
    if os.getuid() != 0:
        with World() as world:
            note = world.note()
            os.chmod(note, 0)
            check_kept("the note cannot be read", world, note, "unreadable")


def case_sessions():
    for name, proc in (("a live process", LIVE), ("a process that ps cannot tell", None)):
        extra = {}
        for kind in ("marker", "reader"):
            with World() as world:
                note = world.note()
                if proc is None:
                    tools = os.path.join(world.home, "tools")
                    os.mkdir(tools)
                    world.put(os.path.join(tools, "ps"), "#!/bin/sh\nexit 2\n")
                    os.chmod(os.path.join(tools, "ps"), 0o755)
                    extra = {"PATH": tools + ":" + os.environ["PATH"]}
                if kind == "marker":
                    world.marker("a", note, DEAD)
                    world.marker("b", note, proc or LIVE)
                else:
                    world.readers(note, DEAD, proc or LIVE)
                check_kept("a %s of %s" % (kind, name), world, note, "in-use" if proc else "unknown-process", **extra)
    with World() as world:
        note, other = world.note(), world.note("other", days=1)
        world.marker("a", other, LIVE)
        world.readers(other, LIVE)
        world.start()
        check("a live session on another note does not keep this one", is_gone(world, note), world.log())


def case_unreadable():
    def bad_marker(world, _):
        world.put(os.path.join(world.markers, "bad.json"), "{")

    def shapeless_marker(world, note):
        world.put(os.path.join(world.markers, "bad.json"), json.dumps({"pid": 1, "note": note}))

    def marker_link(world, note):
        world.marker("a", note)
        os.rename(os.path.join(world.markers, "a.json"), os.path.join(world.home, "a"))
        os.symlink(os.path.join(world.home, "a"), os.path.join(world.markers, "a.json"))

    def bad_readers(world, note):
        world.readers(note)
        world.put(os.path.join(world.taken, get_key(note) + ".json"), "{")

    def bad_reader(world, note):
        world.readers(note, ("x", "y"))

    def many_readers(world, note):
        world.readers(note, *[DEAD] * 101)

    def taken_link(world, _):
        os.mkdir(os.path.join(world.home, "away"))
        os.symlink(os.path.join(world.home, "away"), world.taken)

    for name, prepare, reason in (
        ("a marker that is not JSON", bad_marker, "markers-unreadable"),
        ("a marker without its fields", shapeless_marker, "markers-unreadable"),
        ("a marker that is a link", marker_link, "markers-unreadable"),
        ("a readers file that is not JSON", bad_readers, "readers-unreadable"),
        ("a reader without its fields", bad_reader, "readers-unreadable"),
        ("more than 100 readers", many_readers, "readers-unreadable"),
        ("the readers' folder is a link", taken_link, "readers-unreadable"),
    ):
        with World() as world:
            note = world.note()
            prepare(world, note)
            check_kept(name, world, note, reason)
    if os.getuid() != 0:
        with World() as world:
            note = world.note()
            world.readers(note, LIVE)
            os.chmod(world.taken, 0)
            world.start()
            check("the readers' folder cannot be read", is_whole(world, note), world.log())
        with World() as world:
            note = world.note()
            os.chmod(world.created, 0)
            world.start()
            log = world.log()
            os.chmod(world.created, 0o700)
            check("the records' folder cannot be read", is_whole(world, note) and log.get("clean") == "records-unreadable", log)
    with World() as world:
        note, other = world.note(), world.note("other")
        world.readers(other, LIVE)
        broken = ("import errno, os\nbroken = sys.argv[2]\ndef fail(path, *args, real=None, **more):\n"
                  "    if path == broken:\n        raise OSError(errno.EIO, 'Input/output error', path)\n    return real(path, *args, **more)\n"
                  "import functools\nos.lstat = functools.partial(fail, real=os.lstat)\nos.open = functools.partial(fail, real=os.open)")
        out = clean_with(world, broken, os.path.join(world.taken, get_key(other) + ".json"))
        check("an I/O error on a readers file keeps its note", is_whole(world, other) and is_gone(world, note) and "'readers-unreadable': 1" in out, out)
    with World() as world:
        note, other = world.note(), world.note("other")
        bad_readers(world, other)
        world.start()
        check("an unreadable readers file keeps its own note only", is_gone(world, note) and is_whole(world, other), world.log())


def case_memory():
    def link(world, path):
        world.put(os.path.join(world.home, "m"), "empty")
        os.symlink(os.path.join(world.home, "m"), path)

    for name, make, reason in (
        ("MEMORY.md names the note", lambda world, path: world.put(path, "- [t](resume-t.md)\n"), "in-memory"),
        ("MEMORY.md names it in another case", lambda world, path: world.put(path, "see RESUME-T.MD\n"), "in-memory"),
        ("MEMORY.md names it as [[resume-t]]", lambda world, path: world.put(path, "see [[resume-t]]\n"), "in-memory"),
        ("MEMORY.md links to it without .md", lambda world, path: world.put(path, "[t](resume-t)\n"), "in-memory"),
        ("MEMORY.md is a link", link, "memory-unreadable"),
        ("MEMORY.md is over 100 KB", lambda world, path: world.put(path, "x" * (100 * 1024 + 1)), "memory-unreadable"),
        ("MEMORY.md is a folder", lambda world, path: os.mkdir(path), "memory-unreadable"),
        ("MEMORY.md is not UTF-8", lambda world, path: open(path, "wb").write(b"\xff\xfe"), "memory-unreadable"),
    ):
        with World() as world:
            note = world.note()
            make(world, os.path.join(world.memory, "MEMORY.md"))
            check_kept(name, world, note, reason)
    with World() as world:
        note, path = world.note(), os.path.join(world.memory, "MEMORY.md")
        text = "- [Resume index](resume-index.md)\n- [other](resume-other.md)\nresume-t-2.md resume-tail resume-t_x my-resume-t.md\n"
        world.put(path, text)
        world.start()
        with open(path, encoding="utf-8") as f:
            check("MEMORY.md without the name — removed, MEMORY.md unchanged",
                  is_gone(world, note) and f.read() == text, world.log())


def case_index():
    with World() as world:
        note = world.note()
        world.put(os.path.join(world.memory, "resume-index.md"), "# mine\n(<resume-t.md>)\n")
        check_kept("an index the plugin did not write", world, note, "index")
    with World() as world:
        note = world.note()
        os.unlink(os.path.join(world.memory, "resume-index.md"))
        world.start()
        check("no index at all — removed", not os.path.exists(note), world.log())
    with World() as world:
        note, other = world.note(), world.note("other", days=1)
        path = os.path.join(world.memory, "resume-index.md")
        with open(path, encoding="utf-8") as f:
            before = f.read().splitlines()
        world.start()
        with open(path, encoding="utf-8") as f:
            check("the other index lines stay as they were",
                  f.read().splitlines() == [line for line in before if "(<resume-t.md>)" not in line] and is_whole(world, other), before)


def case_where_it_runs():
    with World() as world:
        note = world.note()
        for name, run in (
            ("HANDOFF_OFF=1", lambda: world.start(HANDOFF_OFF="1")),
            ("after /clear", lambda: world.start("clear", HANDOFF_PROCESS="%d:%s" % OTHER_DEAD)),
            ("a session without a person", lambda: world.start(CLAUDE_CODE_SESSION_ATTENDED="0")),
            ("the list command", lambda: world.run("list", "--cwd", world.work)),
        ):
            run()
            check("not run: %s" % name, is_whole(world, note), world.log())
        world.start(HANDOFF_TEST_BUDGET="0")
        check("no time left of the hook — nothing removed", is_whole(world, note) and world.log().get("kept") == {"late": 1}, world.log())
        world.start()
        check("the same note goes on a start", is_gone(world, note), world.log())


def case_order_and_limit_of_time():
    with World() as world:
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        line = proc.stdout.readline()
        check("the answer goes out before the removal", line.startswith("{") and os.path.exists(note), line)
        proc.communicate(timeout=60)
        check("the answer first, then the note is removed", is_gone(world, note), world.log())
    with World() as world:
        note = world.note()
        world.readers(note, LIVE)
        tools = os.path.join(world.home, "tools")
        os.mkdir(tools)
        world.put(os.path.join(tools, "ps"), "#!/bin/sh\nsleep 5\n")
        os.chmod(os.path.join(tools, "ps"), 0o755)
        check_kept("a slow ps", world, note, "unknown-process", PATH=tools + ":" + os.environ["PATH"],
                   HANDOFF_TEST_CLEAN_BUDGET="0.5")
        check("a slow ps: the removal stops at 0.5 s", 200 <= world.log().get("ms", 0) <= 1200, world.log())


def case_locks():
    for name in ("index", "taken"):
        with World() as world:
            note = world.note()
            path = os.path.join(world.markers, "index-%s.lock" % get_key(world.memory)[:16])
            if name == "taken":
                os.mkdir(world.taken)
                path = os.path.join(world.taken, ".lock")
            with open(path, "w", encoding="utf-8") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                began = time.monotonic()
                check_kept("the %s lock is busy — left at once" % name, world, note, "busy")
                check("the %s lock is busy — not waited for" % name, time.monotonic() - began < 2, time.monotonic() - began)


def case_one_try():
    with World() as world:
        note = world.note()
        os.mkdir(world.taken)
        with open(os.path.join(world.taken, ".lock"), "w", encoding="utf-8") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            out = clean_with(world, "time.sleep = lambda _: print('slept')")
        check("the taken lock is busy: one try, no sleep", "slept" not in out and "'kept': {'busy': 1}" in out and is_whole(world, note), out)


def case_limit():
    with World() as world:
        notes = [world.note("n%d" % number) for number in range(25)]
        world.start()
        left = [note for note in notes if os.path.exists(note)]
        log = world.log()
        check("25 old notes: at most 20 a run", 5 <= len(left) < 25 and log["removed"] == 25 - len(left), log)
        for _ in range(3):
            world.start()
        check("25 old notes: the next runs finish", not any(os.path.exists(note) for note in notes), world.log())


def case_races():
    with World() as world:
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        check("race: the index line goes first", wait_until(lambda: not world.is_indexed(note)) and os.path.exists(note))
        _, out = world.save(note, HANDOFF_TEST_INDEX_WAIT="0.1")
        proc.communicate(timeout=60)
        check("race: a save with the lock busy still writes its marker", "marker: " in out and "lock busy" in out, out)
        check("race: a save between the check and the removal keeps the note and its index line", is_whole(world, note) and world.log().get("kept") == {"changed": 1}, world.log())
    with World() as world:
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        wait_until(lambda: not world.is_indexed(note))
        code, out = world.save(note)
        proc.communicate(timeout=60)
        check("race: a save that waits for the lock keeps the note and saves it", code == 0 and is_whole(world, note), out)
    with World() as world:
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        wait_until(lambda: not world.is_indexed(note))
        world.put(note, TEXT + "edited\n")
        proc.communicate(timeout=60)
        check("race: an edit before the removal keeps the note and its index line", is_whole(world, note) and world.log().get("kept") == {"changed": 1}, world.log())
    with World() as world:
        world.start(HANDOFF_OFF="1")
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        wait_until(lambda: not world.is_indexed(note))
        world.start()
        second = world.log()
        proc.communicate(timeout=60)
        check("race: of two runs one leaves, the other removes",
              second.get("kept") == {"busy": 1} and is_gone(world, note) and world.log().get("removed") == 1, second)
    with World() as world:
        note = world.note()
        proc = world.start_open(HANDOFF_TEST_PAUSE="20")
        wait_until(lambda: not world.is_indexed(note))
        proc.send_signal(signal.SIGKILL)
        proc.communicate(timeout=60)
        check("killed after the index: the note is there", os.path.exists(note) and os.path.exists(world.record_of(note)))
        world.start()
        check("killed after the index: the next run finishes", is_gone(world, note), world.log())
    with World() as world:
        notes = [world.note(name) for name in ("a", "b", "c")]
        proc = world.start_open(HANDOFF_TEST_PAUSE="1")
        wait_until(lambda: not all(world.is_indexed(note) for note in notes))
        world.save(notes[0], HANDOFF_TEST_INDEX_WAIT="0.1")
        proc.communicate(timeout=60)
        check("race: a save stops the whole folder, every note keeps its index line",
              all(is_whole(world, note) for note in notes) and world.log().get("kept") == {"changed": 3}, world.log())
    with World() as world:
        note = world.note()
        output = os.path.join(world.home, "saved")
        world.put(os.path.join(world.markers, "saves.stamp"), "")
        world.quiet()
        out = clean_with(world, SAVE_WAITS_FOR_THE_LOCK, "save", "--cwd", world.work, "--note", note, "--topic", "t",
                         OUT=output, HANDOFF_PROCESS="%d:%s" % DEAD)

        def get_saved():
            with open(output, encoding="utf-8") as f:
                return f.read()
        wait_until(lambda: "index: updated" in get_saved())
        check("race: a save that announced itself after the first pass and waits for the lock keeps the note",
              "'kept': {'changed': 1}" in out and is_whole(world, note) and "index: updated" in get_saved(), out + get_saved())
    with World() as world:
        note, index = world.note(), os.path.join(world.memory, "resume-index.md")
        before = os.stat(index).st_ino
        out = clean_with(world, WRITE_BEFORE_THE_LOCKS, os.path.join(world.markers, "saves.stamp"), "")
        check("race: a save seen before the removal began — the index is not rewritten at all",
              "'kept': {'changed': 1}" in out and is_whole(world, note) and os.stat(index).st_ino == before, out)
    for kind in ("reader", "marker"):
        with World() as world:
            note = world.note()
            if kind == "reader":
                path = os.path.join(world.taken, get_key(note) + ".json")
                world.readers(note, LIVE)
            else:
                path = os.path.join(world.markers, "late.json")
                world.marker("late", note, LIVE)
            with open(path, encoding="utf-8") as f:
                text = f.read()
            os.unlink(path)
            out = clean_with(world, WRITE_BEFORE_THE_LOCKS, path, text)
            check("race: a live %s that appears between the first pass and the locks keeps the note" % kind,
                  is_whole(world, note) and "'kept': {'unknown-process': 1}" in out, out)
    with World() as world:
        note = world.note()
        os.unlink(note)
        world.start()
        check("a record without its note is removed", not os.path.exists(world.record_of(note)) and world.log().get("removed") == 0, world.log())


def get_record(world, path):
    try:
        with open(world.record_of(path), encoding="utf-8") as f:
            return json.load(f)
    except OSError:
        return {}


def case_last_check():
    late = ("def test_pause():\n    time.sleep(1.2)\nhandoff_clean.test_pause = test_pause\nhandoff_clean.CLEAN_BUDGET_S = 1")
    named = ("def test_pause():\n    with open(sys.argv[2], 'w') as f:\n        f.write('[[resume-t]]')\nhandoff_clean.test_pause = test_pause")
    for name, prepare, reason in (("the time is up", late, "late"), ("MEMORY.md names the note", named, "in-memory")):
        with World() as world:
            note = world.note()
            out = clean_with(world, prepare, os.path.join(world.memory, "MEMORY.md"))
            check("right before the removal %s: the note and its index line stay" % name,
                  is_whole(world, note) and "'kept': {'%s': 1}" % reason in out, out)
    for name, term in (("switched off", None), ("raised", 365)):
        with World() as world:
            notes = [world.note("t"), world.note("u")]
            changed = ("def test_pause():\n    with open(sys.argv[2], 'w') as f:\n        f.write(sys.argv[3])\nhandoff_clean.test_pause = test_pause")
            out = clean_with(world, changed, os.path.join(world.hats, "window-thresholds.json"), json.dumps({"keep_notes_days": term}))
            check("the removal is %s during the run: the notes and their index lines stay" % name,
                  all(is_whole(world, note) for note in notes) and "'kept': {'term-changed': 2}" in out, out)
    with World() as world:
        note = world.note()
        failing = ("import errno, os\nfrom handoff_paths import get_saves_path\nreads = []\ndef lstat(path, *args, real=os.lstat, **more):\n"
                   "    if path == get_saves_path():\n        reads.append(1)\n        if len(reads) == 3:\n            raise OSError(errno.EIO, 'I/O', path)\n"
                   "    return real(path, *args, **more)\nos.lstat = lstat")
        out = clean_with(world, failing)
        check("the stamp cannot be read at the last check: the note and its index line stay",
              is_whole(world, note) and "'kept': {'changed': 1}" in out, out)
    with World() as world:
        note = world.note()
        order = ("import os\ncalls = []\ndef lstat(path, *args, real=os.lstat, **more):\n    calls.append(path)\n    return real(path, *args, **more)\n"
                 "def unlink(path, *args, real=os.unlink, **more):\n    if path == sys.argv[2]:\n        print('last', calls[-1] == path)\n"
                 "    return real(path, *args, **more)\nos.lstat, os.unlink = lstat, unlink")
        out = clean_with(world, order, note)
        check("the look at the note is the last step before it is removed", "last True" in out and is_gone(world, note), out)
    with World() as world:
        note = world.note()
        again = ("import os\ndef find_change(note, *args, real=handoff_clean.find_change):\n    calls.append(1)\n    if len(calls) == 1:\n"
                 "        return real(note, *args)\n    os.unlink(note)\n    found = real(note, *args)\n    open(note, 'w').close()\n"
                 "    return found\ncalls = []\nhandoff_clean.find_change = find_change")
        out = clean_with(world, again)
        check("a note gone at the last check: a new file of that name is not removed, the record is",
              os.path.exists(note) and not os.path.exists(world.record_of(note)) and "'removed': 0" in out, out)


def case_listed():
    with World() as world:
        note, other = world.note(), world.note("other")
        world.marker("a", note, cwd=world.work)
        code = ("import datetime, sys\nsys.path.insert(0, sys.argv[1])\nimport handoff, handoff_start\n"
                "handoff_start.get_shown_age = lambda: datetime.timedelta(days=200)\nhandoff.main(['start'])")
        _, out = world.run(code=code, stdin=world.input())
        check("a note offered in the list of this start stays, another old one goes",
              "resume-t.md" in out and is_whole(world, note) and is_gone(world, other) and world.log().get("kept") == {"listed": 1}, world.log())


def case_records():
    with World() as world:
        code, out = world.run("new", "--slug", "real", "--memory", world.memory)
        note = out.strip()
        record = get_record(world, note)
        check("new: writes the record", code == 0 and record.get("note") == note and record.get("saved_at", 0) is None and bool(record.get("created_at")), record)
        check("new: the record is for this user alone", os.stat(world.record_of(note)).st_mode & 0o777 == 0o600)
        world.put(note, TEXT)
        world.save(note)
        record = get_record(world, note)
        check("save: the time and the hash go into the record",
              bool(record.get("saved_at")) and record.get("sha256") == hashlib.sha256(TEXT.encode()).hexdigest(), record)
        world.record(note, 91, 91, record.get("sha256"))
        world.age(note, 91)
        for name in os.listdir(world.markers):
            if name.endswith(".json"):
                os.unlink(os.path.join(world.markers, name))
        world.start()
        check("a save less than 15 s ago: nothing is removed", is_whole(world, note) and world.log().get("clean") == "recent-use", world.log())
        world.quiet()
        world.start()
        check("new, save, 91 days: removed", is_gone(world, note), world.log())
    with World() as world:
        note = os.path.join(world.memory, "resume-hand.md")
        world.put(note, TEXT)
        code, out = world.save(note)
        check("save: makes no record for a note it did not create", code == 0 and os.listdir(world.created) == [], out)
        check("save: a note without a record does not touch the stamp", not os.path.exists(os.path.join(world.markers, "saves.stamp")))
    with World() as world:
        note = world.note()
        world.put(world.record_of(note), "{")
        code, out = world.save(note)
        check("save: a broken record does not stop it and goes to runs.log",
              code == 0 and "marker: " in out and any(name.startswith("99990-") for name in os.listdir(world.markers))
              and world.log(2).get("outcome") == "record-not-updated" and world.log().get("outcome") == "saved",
              "%s %s" % (out, world.log(2)))
    if os.getuid() != 0:
        with World() as world:
            note, stamp = world.note(), os.path.join(world.markers, "saves.stamp")
            world.put(stamp, "")
            os.chmod(stamp, 0o400)
            world.save(note)
            check("save: the stamp cannot be touched — the note's own time is now", time.time() - os.stat(note).st_mtime < 60, os.stat(note))
        with World() as world:
            first, second = world.note("first"), world.note("second")
            os.chmod(world.created, 0o500)
            world.save(first)
            os.chmod(world.created, 0o700)
            world.save(second)
            world.quiet()
            world.start()
            check("save: the record cannot be updated, then the marker goes to another note — the first note stays",
                  is_whole(world, first) and world.log().get("kept") == {"fresh": 1, "listed": 1}, world.log())
        with World() as world:
            hand = os.path.join(world.memory, "resume-hand.md")
            world.put(hand, TEXT)
            world.age(hand, 91)
            world.put(os.path.join(world.markers, "saves.stamp"), "")
            os.chmod(os.path.join(world.markers, "saves.stamp"), 0o400)
            world.save(hand)
            check("save: the time of a note without a record is left alone", time.time() - os.stat(hand).st_mtime > 90 * DAY)
    with World() as world:
        note, tools = world.note(), os.path.join(world.home, "tools")
        os.mkdir(tools)
        world.put(os.path.join(tools, "ps"), "#!/bin/sh\nexit 1\n")
        os.chmod(os.path.join(tools, "ps"), 0o755)
        world.marker("alive", note, LIVE)
        world.marker("dead", note, DEAD)
        world.save(note, OTHER_DEAD, PATH=tools + ":" + os.environ["PATH"])
        names = os.listdir(world.markers)
        check("save: an empty answer of ps does not remove the marker of a live author", "alive.json" in names and "dead.json" not in names, names)
    with World() as world:
        note = world.note()
        os.rename(world.memory, world.memory + "-away")
        world.start()
        check("the memory folder is away: the record stays",
              os.path.exists(world.record_of(note)) and world.log().get("kept") == {"no-folder": 1}, world.log())
        os.rename(world.memory + "-away", world.memory)
        world.start()
        check("the memory folder is back: the old note is removed", is_gone(world, note), world.log())
    with World() as world:
        os.rmdir(world.created)
        world.put(world.created, "x")
        code, out = world.run("new", "--slug", "real", "--memory", world.memory)
        check("new: a record that cannot be written does not stop it and goes to runs.log",
              code == 0 and os.path.exists(out.strip()) and world.log().get("outcome") == "record-not-written", world.log())


def case_took():
    with World() as world:
        note = world.note()
        data = {"hook_event_name": "PostToolUse", "tool_name": "Read", "session_id": "r", "tool_input": {"file_path": note}}
        _, out = world.run("took", stdin=json.dumps(data), HANDOFF_PROCESS="%d:%s" % LIVE)
        check("took: finds a note without markers by its record", world.log().get("outcome") == "took" and out == "", world.log())
        world.start()
        check("took: a read less than 15 s ago stops the removal", is_whole(world, note) and world.log().get("clean") == "recent-use", world.log())
        world.quiet()
        check_kept("an old note read in a live session stays when another session starts", world, note, "in-use")
    with World() as world:
        note = world.note()
        tools = os.path.join(world.home, "tools")
        os.mkdir(tools)
        world.put(os.path.join(tools, "ps"), "#!/bin/sh\n[ -e '%s/saves.stamp' ] && : >'%s/seen'\nexit 2\n" % (world.markers, world.home))
        os.chmod(os.path.join(tools, "ps"), 0o755)
        world.run("took", stdin=json.dumps(dict(data, tool_input={"file_path": note})), PATH=tools + ":" + os.environ["PATH"])
        check("took: the stamp is touched before a process is asked about", os.path.exists(os.path.join(world.home, "seen")), world.log())
        os.unlink(os.path.join(world.home, "seen"))
        os.unlink(os.path.join(world.markers, "saves.stamp"))
        _, out = world.run("save", "--note", note, "--topic", "t", PATH=tools + ":" + os.environ["PATH"])
        check("save: the stamp is touched before a process is asked about", os.path.exists(os.path.join(world.home, "seen")), out)
    if os.getuid() != 0:
        with World() as world:
            note, stamp = world.note(), os.path.join(world.markers, "saves.stamp")
            world.put(stamp, "")
            os.chmod(stamp, 0o400)
            world.run("took", stdin=json.dumps(dict(data, tool_input={"file_path": note})), HANDOFF_PROCESS="%d:%s" % LIVE)
            check("took: the stamp cannot be touched — the note's own time is now", time.time() - os.stat(note).st_mtime < 60, world.log())
    with World() as world:
        note = world.note()
        os.unlink(world.record_of(note))
        world.marker("a", note)
        world.run("took", stdin=json.dumps(dict(data, tool_input={"file_path": note})), HANDOFF_PROCESS="%d:%s" % LIVE)
        check("took: a note without a record does not touch the stamp", not os.path.exists(os.path.join(world.markers, "saves.stamp")))
    with World() as world:
        note = world.note()
        world.marker("z", note)
        code = ("import json, sys, time\nsys.path.insert(0, sys.argv[1])\nimport handoff_state, handoff_took\n"
                "from handoff_files import get_file_id\nreal = handoff_took.find_marker_real\n"
                "def find_marker_real(*args):\n    found = real(*args)\n    handoff_state.deadline = time.monotonic()\n    return found\n"
                "handoff_took.find_marker_real = find_marker_real\nhandoff_state.deadline = time.monotonic() + 60\n"
                "print(json.dumps(handoff_took.find_took_group(None, get_file_id(sys.argv[2]))))")
        _, out = world.run(note, code=code)
        check("took: the time ran out after the markers — what they found is kept", out.strip() == json.dumps([[note], [list(DEAD)]]), out)


def case_shown():
    for term, days, is_shown in ((90, 45, True), (30, 45, False), (365, 200, True), (None, 29, True), (None, 31, False), ("none", 31, False), (7, 8, False)):
        with World(term=term) as world:
            note = world.note(days=days)
            world.marker("a", note, days=days, cwd=world.work)
            _, out = world.run("list", "--cwd", world.work)
            check("the list: term %s, saved %s days ago" % (term, days), ("resume-t.md" in out) == is_shown, out)
            other = world.note("other", days=1)
            path = os.path.join(world.memory, "resume-index.md")
            world.put(path, "%s\n\nabout\n\n- [t](<resume-t.md>) — saved %s, folder /w\n" % (HEADER, get_stamp(days)))
            world.save(other, OTHER_DEAD)
            check("the index: term %s, saved %s days ago" % (term, days), world.is_indexed(note) == is_shown, out)
            check("the marker: term %s, saved %s days ago" % (term, days),
                  os.path.exists(os.path.join(world.markers, "a.json")) == is_shown, sorted(os.listdir(world.markers)))


def case_time():
    with World() as world:
        for number in range(20):
            world.note("old%d" % number)
        for number in range(180):
            world.note("fresh%d" % number, days=1)
        for number in range(100):
            world.marker("m%d" % number, os.path.join(world.memory, "resume-old%d.md" % (number % 20)), (90000 + number, DEAD[1]))
        out = clean_with(world)
        check("time: 200 records, 100 markers — all 20 old notes are removed (%s ms)" % out.split(" ", 1)[0],
              "'removed': 20" in out and "'fresh': 180" in out
              and not [name for name in os.listdir(world.memory) if name.startswith("resume-old")], out)
    with World() as world:
        for number in range(30):
            world.note("n%d" % number)
        slow = ("def get_created_record(*args, real=handoff_clean.get_created_record):\n    time.sleep(0.1)\n    return real(*args)\n"
                "handoff_clean.get_created_record = get_created_record\nhandoff_clean.CLEAN_BUDGET_S = 2")
        out = clean_with(world, slow)
        check("time: a slow first pass leaves time to remove what it found", "'removed': 0" not in out and "'late'" in out, out)
    with World() as world:
        world.note(days=1)
        world.marker("a", world.note("other", days=2))
        count = ("def find_markers(run):\n    print('markers read')\nhandoff_clean.find_markers = find_markers")
        out = clean_with(world, count)
        check("time: without an old note no marker is read", "markers read" not in out and "'fresh': 2" in out, out)
    with World() as world:
        note = world.note()
        for number in range(3):
            world.marker("m%d" % number, note)
        slow = ("def get_small_json(*args, real=handoff_clean.get_small_json):\n    calls.append(1)\n    time.sleep(0.3)\n"
                "    return real(*args)\ncalls = []\nhandoff_clean.get_small_json = get_small_json\nhandoff_clean.CLEAN_BUDGET_S = 0.2\n"
                "import atexit\natexit.register(lambda: print('calls', len(calls)))")
        out = clean_with(world, slow)
        check("time: reading the markers stops when the time is up, the notes stay",
              "calls 1" in out and "'kept': {'late': 1}" in out and is_whole(world, note), out)


def main():
    for name, case in sorted(globals().items()):
        if name.startswith("case_"):
            try:
                case()
            except Exception as error:
                check(name, False, "%s: %s" % (type(error).__name__, error))


if __name__ == "__main__":
    main()

"""pty test bench for boo (macOS).

usage: python3 -I tests/bootest.py <boo binary> [filter...]
       python3 -I tests/bootest.py --fallback [filter...]

--fallback runs the same tests on boo.swift built so that it can't open the terminal a
second time and writes to plain stdout, as when the tty belongs to another user.

Runs boo in pseudo-terminals and checks keys, signals, Ctrl+Z, terminal restore, caffeinate
handling and odd terminals. See tests/README.md.
"""
import os, sys, time, select, signal, struct, fcntl, termios, array, subprocess, re
import json, shutil, tempfile

BIN = None  # set by main(); Boo(binary=...) overrides it
FALLBACK = False  # set by main() for --fallback
ENV = {}  # added to every boo's environment
TIOCPTYGNAME = 0x40807453
LEAVE = b"\x1b[?1049l"
results = []


class Boo:
    def __init__(self, args=(), ixany=True, nonblock=False, size=(100, 30), env=None,
                 hold=False, binary=None):
        self.out = []
        pid, fd = os.forkpty()
        if pid == 0:
            e = dict(os.environ, COLORTERM="truecolor")
            e.pop("NO_COLOR", None)
            e.update(ENV)
            e.update(env or {})
            if nonblock:
                fl = fcntl.fcntl(1, fcntl.F_GETFL)
                fcntl.fcntl(1, fcntl.F_SETFL, fl | os.O_NONBLOCK)
            try:
                b = binary or BIN
                os.execve(b, [b, *args], e)
            finally:
                os._exit(127)
        self.pid, self.fd = pid, fd
        self.status = None
        self.resize(*size)
        if not ixany:
            a = termios.tcgetattr(fd)
            a[0] &= ~termios.IXANY
            termios.tcsetattr(fd, termios.TCSANOW, a)
        self.held = None
        if hold:
            # macOS drops unread output on the slave's last close; holding it keeps it
            buf = array.array("b", b"\0" * 128)
            fcntl.ioctl(fd, TIOCPTYGNAME, buf)
            self.held = os.open(buf.tobytes().split(b"\0")[0].decode(), os.O_RDWR | os.O_NOCTTY)
        self.initial_termios = termios.tcgetattr(fd)

    def resize(self, cols, rows):
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    def drain(self, secs):
        end = time.time() + secs
        while True:
            left = end - time.time()
            r, _, _ = select.select([self.fd], [], [], max(0, min(0.02, left)))
            if r:
                try:
                    self.out.append(os.read(self.fd, 1 << 16))
                except OSError:
                    return
            if left <= 0:
                return

    def send(self, b, then=0.0):
        try:
            os.write(self.fd, b)
        except OSError:
            pass  # boo is already gone
        if then:
            self.drain(then)

    def data(self):
        return b"".join(self.out)

    def mark(self):
        return len(self.data())

    def since(self, m):
        return self.data()[m:]

    def poll_exit(self):
        if self.status is None:
            p, st = os.waitpid(self.pid, os.WNOHANG)
            if p:
                self.status = st
        return self.status

    def wait(self, secs=2.0, reading=True):
        end = time.time() + secs
        while time.time() < end:
            if self.poll_exit() is not None:
                self.drain(0.1)
                return True
            if reading:
                self.drain(0.05)
            else:
                time.sleep(0.05)
        return False

    def exit_code(self):
        return None if self.status is None else os.waitstatus_to_exitcode(self.status)

    def stat(self):
        return subprocess.run(["ps", "-o", "stat=", "-p", str(self.pid)], capture_output=True,
                              text=True).stdout.strip()

    def caffeinates(self):
        """(pid, stat, args) of caffeinate processes whose parent is boo."""
        r = subprocess.run(["ps", "-ax", "-o", "pid=,ppid=,stat=,command="], capture_output=True,
                           text=True).stdout
        found = []
        for line in r.splitlines():
            parts = line.split(None, 3)
            if len(parts) == 4 and parts[1] == str(self.pid) and "caffeinate" in parts[3]:
                found.append((int(parts[0]), parts[2], parts[3]))
        return found

    def termios_now(self):
        return termios.tcgetattr(self.fd)

    def close(self):
        if self.poll_exit() is None:
            try:
                os.kill(self.pid, signal.SIGKILL)
                os.kill(self.pid, signal.SIGCONT)
            except ProcessLookupError:
                pass
            try:
                os.write(self.fd, b"\x11")
            except OSError:
                pass
            end = time.time() + 3
            while self.poll_exit() is None and time.time() < end:
                self.drain(0.05)
        if self.held is not None:
            os.close(self.held)
        os.close(self.fd)


def check(name, cond, detail=""):
    results.append((name, bool(cond)))
    print(f"  {'ok  ' if cond else 'FAIL'} {name}{(': ' + detail) if detail else ''}")


def clean_exit(b, name, code=0):
    d = b.data()
    check(f"{name}: exits with {code}", b.exit_code() == code, f"exit {b.exit_code()}")
    check(f"{name}: leaves alt screen, shows cursor", LEAVE in d and b"\x1b[?25h" in d)


def frames(data):
    return data.count(b"\x1b[?2026h")


def no_caffeinate_left(name, b, wait=1.0):
    time.sleep(wait)
    left = b.caffeinates()
    check(f"{name}: no caffeinate left", not left, str(left))


TESTS = []


def test(fn):
    TESTS.append(fn)
    return fn


# ---------------------------------------------------------------- basics

@test
def keys():
    for label, seq in [("q", b"q"), ("Q", b"Q"), ("Esc", b"\x1b"), ("Ctrl+C", b"\x03")]:
        b = Boo()
        b.drain(0.6)
        b.send(seq)
        b.wait()
        clean_exit(b, label)
        check(f"{label}: message on exit", b"kept awake" in b.data())
        b.close()
    b = Boo()
    b.drain(0.6)
    for seq in [b"\x1b[A", b"\x1bOP", b"\x1bq", b"x", b"\r", b"\x04"]:
        b.send(seq, 0.15)
    check("arrows, F1, Alt+q, letters, Enter, Ctrl+D don't quit", b.poll_exit() is None)
    b.send(b"q")
    b.wait()
    b.close()


@test
def double_esc():
    b = Boo()
    b.drain(0.6)
    b.send(b"\x1b\x1b")
    b.wait()
    clean_exit(b, "Esc Esc in one read")
    b.close()
    b = Boo()
    b.drain(0.6)
    for seq in [b"\x1b\x1b[D", b"\x1b\x1b[1;5C", b"\x1b\x1bOA"]:
        b.send(seq, 0.2)
    check("Alt+arrow as ESC ESC [ / ESC ESC O doesn't quit", b.poll_exit() is None)
    b.send(b"\x1b\x1bx", 0.2)
    b.wait()
    clean_exit(b, "Esc Esc x")
    b.close()


@test
def ctrl_s():
    for ixany in (True, False):
        tag = "ixany" if ixany else "-ixany"
        b = Boo(ixany=ixany)
        b.drain(0.6)
        b.send(b"\x13", 0.5)
        m = b.mark()
        b.drain(0.3)
        check(f"{tag}: frames keep coming after Ctrl+S", frames(b.since(m)) > 3)
        b.send(b"q")
        b.wait()
        clean_exit(b, f"{tag}: Ctrl+S, q")
        b.close()


@test
def not_reading():
    b = Boo(hold=True)
    b.drain(0.6)
    time.sleep(1.0)
    os.kill(b.pid, signal.SIGTERM)
    time.sleep(1.0)
    st = b.stat()
    check("not reading, SIGTERM: boo gets to exit", st == "" or "E" in st or "Z" in st, st)
    b.drain(0.5)
    b.wait()
    d = b.data()
    check("not reading, SIGTERM: cleanup written", LEAVE in d and b"kept awake" in d)
    b.close()


@test
def termios_restored():
    b = Boo()
    b.drain(0.6)
    during = b.termios_now()
    check("raw mode: no ICANON, ECHO, IXON",
          not during[3] & (termios.ICANON | termios.ECHO) and not during[0] & termios.IXON)
    b.send(b"q", 0.3)
    check("termios restored exactly", b.termios_now() == b.initial_termios)
    b.wait()
    b.close()


@test
def terminal_closed():
    b = Boo()
    b.drain(0.5)
    cafs = b.caffeinates()
    os.close(b.fd)
    end = time.time() + 3
    while b.poll_exit() is None and time.time() < end:
        time.sleep(0.05)
    check("terminal closed: boo exits", b.poll_exit() is not None)
    b.fd = os.open("/dev/null", os.O_RDONLY)
    no_caffeinate_left("terminal closed", b, 0.5)
    b.close()


# ---------------------------------------------------------------- review fixes

@test
def sigquit():
    b = Boo()
    b.drain(0.6)
    b.send(b"\x1c")  # Ctrl+\
    b.wait()
    clean_exit(b, "Ctrl+\\")
    b.drain(0.1)
    check("Ctrl+\\: termios restored", b.termios_now() == b.initial_termios)
    b.close()


@test
def crash_signals():
    for sig in [signal.SIGSEGV, signal.SIGBUS, signal.SIGILL, signal.SIGFPE, signal.SIGABRT,
                signal.SIGTRAP]:
        name = signal.Signals(sig).name
        b = Boo()
        b.drain(0.6)
        os.kill(b.pid, sig)
        b.wait(5)
        st = b.status
        died = st is not None and os.WIFSIGNALED(st) and os.WTERMSIG(st) == sig
        check(f"{name}: still dies by {name}", died, f"status {st}")
        check(f"{name}: leaves alt screen, shows cursor", LEAVE in b.data() and b"\x1b[?25h" in b.data())
        check(f"{name}: termios restored", b.termios_now() == b.initial_termios)
        no_caffeinate_left(name, b, 0.3)
        b.close()


JOBSHELL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "jobshell.py")


class Job:
    """boo run as a foreground job under jobshell.py, so Ctrl+Z really stops it."""

    def __init__(self, args=()):
        self.dir = tempfile.mkdtemp(prefix="boo-test-")
        self.cmd_path = os.path.join(self.dir, "cmd")
        self.report_path = os.path.join(self.dir, "report")
        self.term = Boo(binary=sys.executable,
                        args=["-I", JOBSHELL, self.cmd_path, self.report_path, BIN, *args])
        self.pid = None
        end = time.time() + 3
        while self.pid is None and time.time() < end:
            self.term.drain(0.05)
            for ev in self.events():
                if ev["ev"] == "job":
                    self.pid = ev["pid"]

    def events(self):
        if not os.path.exists(self.report_path):
            return []
        return [json.loads(l) for l in open(self.report_path).read().splitlines()]

    def last(self, kind):
        evs = [e for e in self.events() if e["ev"] == kind]
        return evs[-1] if evs else None

    def command(self, cmd):
        with open(self.cmd_path, "a") as f:
            f.write(cmd + "\n")

    def stat(self):
        return subprocess.run(["ps", "-o", "stat=", "-p", str(self.pid)], capture_output=True,
                              text=True).stdout.strip()

    def caffeinates(self):
        r = subprocess.run(["ps", "-ax", "-o", "pid=,stat=,command="], capture_output=True,
                           text=True).stdout
        found = []
        for line in r.splitlines():
            args = line.split()[2:]  # after pid and stat
            if args[:1] and args[0].endswith("caffeinate") and args[-2:] == ["-w", str(self.pid)]:
                found.append(line.strip())
        return found

    def wait_for(self, pred, secs=3.0):
        end = time.time() + secs
        while time.time() < end:
            if pred():
                return True
            self.term.drain(0.05)
        return pred()

    def close(self):
        if self.pid:
            for s in (signal.SIGKILL, signal.SIGCONT):
                try:
                    os.kill(self.pid, s)
                except ProcessLookupError:
                    pass
        self.term.close()
        shutil.rmtree(self.dir, ignore_errors=True)


def status_line(data):
    """The status text of the last complete frame."""
    i = data.rfind(b"\x1b[?2026l")
    j = data.rfind(b"\x1b[?2026h", 0, i)
    frame = data[j:i].decode("utf-8", "replace")
    return re.sub(r"\x1b\[[0-9;]*m", "", frame.splitlines()[-1]).strip() if j >= 0 else ""


def ctrl_z(job, name):
    m = job.term.mark()
    job.term.send(b"\x1a")
    ok = job.wait_for(lambda: job.last("stopped") is not None
                      and len([e for e in job.events() if e["ev"] == "stopped"]) > job.stops)
    job.stops += 1
    job.term.drain(0.3)
    check(f"{name}: Ctrl+Z stops boo", ok and "T" in job.stat(), job.stat())
    d = job.term.since(m)
    check(f"{name}: screen left, cursor back", LEAVE in d and b"\x1b[?25h" in d)
    # the kernel sets PENDIN itself when canonical mode comes back with input pending
    unpend = lambda a: [a[0], a[1], a[2], a[3] & ~termios.PENDIN, a[4], a[5]]
    start_t = job.last("start")["termios"]
    check(f"{name}: termios back to the shell's", unpend(job.last("stopped")["termios"]) == unpend(start_t))
    time.sleep(0.3)
    check(f"{name}: no caffeinate while stopped", not job.caffeinates(), str(job.caffeinates()))


def fg(job, name, fps=60):
    m = job.term.mark()
    job.command("fg")
    job.term.drain(1.0)
    d = job.term.since(m)
    check(f"{name}: after fg, screen entered and redrawn",
          b"\x1b[?1049h" in d and b"\x1b[2J" in d and frames(d) > fps / 3, f"{frames(d)} frames")
    return d


@test
def suspend():
    job = Job(["20s"])
    job.stops = 0
    job.term.drain(3.0)
    cafs = job.caffeinates()
    check("boo 20s: caffeinate without -t", len(cafs) == 1 and "-t" not in cafs[0], str(cafs))
    first_caf = cafs[0].split()[0] if cafs else None
    left_before = status_line(job.term.data())
    ctrl_z(job, "awake")
    time.sleep(3.0)  # stopped time must not count
    d = fg(job, "awake")
    cafs = job.caffeinates()
    check("after fg: a new caffeinate runs", len(cafs) == 1 and cafs[0].split()[0] != first_caf
          and "-t" not in cafs[0], str(cafs))
    left_after = status_line(job.term.data())
    check("after fg: the timer goes on from where it was",
          "left 00:00:16" in left_after or "left 00:00:15" in left_after,
          f"before Ctrl+Z: '{left_before}', 1 s after fg: '{left_after}'")
    # asleep: Ctrl+Z, fg, caffeinate must stay off
    job.term.drain(16.5)
    check("timer ended: asleep", "was awake 00:00:20" in status_line(job.term.data()))
    ctrl_z(job, "asleep")
    fg(job, "asleep", fps=20)
    check("asleep after fg: still asleep", "was awake 00:00:20" in status_line(job.term.data()))
    time.sleep(0.3)
    check("asleep after fg: caffeinate stays off", not job.caffeinates(), str(job.caffeinates()))
    job.term.send(b"q")
    job.wait_for(lambda: job.last("exited") is not None)
    ex = job.last("exited")
    check("then q: exit 0, kept awake for 00:00:20",
          ex and ex["code"] == 0 and b"kept awake for 00:00:20" in job.term.data(), str(ex))
    job.close()


@test
def suspend_bg_and_kill():
    job = Job()
    job.stops = 0
    job.term.drain(1.0)
    ctrl_z(job, "bg")
    job.command("bg")
    ok = job.wait_for(lambda: len([e for e in job.events() if e["ev"] == "stopped"]) == 2)
    st = job.last("stopped")
    check("bg: boo stops again on SIGTTOU", ok and st["sig"] == signal.SIGTTOU, str(st))
    time.sleep(0.5)
    check("bg: caffeinate not restarted from the background", not job.caffeinates(),
          str(job.caffeinates()))
    job.stops = 2
    fg(job, "bg, then fg")
    check("bg, then fg: caffeinate back", len(job.caffeinates()) == 1)
    t = job.term.termios_now()
    check("bg, then fg: raw mode again (no ICANON, ECHO, IXON)",
          not t[3] & (termios.ICANON | termios.ECHO) and not t[0] & termios.IXON, str(t[:4]))
    job.term.send(b"q")
    job.wait_for(lambda: job.last("exited") is not None)
    ex = job.last("exited")
    check("bg, then fg: q quits with 0", ex is not None and ex["code"] == 0, str(ex))
    job.close()

    for cmd, label in [("kill+cont 15", "SIGTERM+SIGCONT"), ("kill 9", "SIGKILL"),
                       ("kill+cont 1", "SIGHUP+SIGCONT")]:
        job = Job()
        job.stops = 0
        job.term.drain(1.0)
        ctrl_z(job, label)
        m = job.term.mark()
        job.command(cmd)
        job.wait_for(lambda: job.last("exited") is not None)
        ex = job.last("exited")
        check(f"stopped, {label}: boo is gone", ex is not None, str(ex))
        time.sleep(0.3)
        check(f"stopped, {label}: no caffeinate", not job.caffeinates())
        if "cont" in cmd:
            d = job.term.since(m)
            check(f"stopped, {label}: exits 0 without re-entering the screen",
                  ex and ex["code"] == 0 and b"\x1b[?1049h" not in d, f"{ex}, {d[-80:]!r}")
        job.close()


def open_files(pid, fds="0-2", flags=False):
    """{fd: name} of a process's open files, as lsof names them (a pipe gets a kernel address).

    With flags, {fd: (name, open file flags)}: FREAD 1, FWRITE 2, O_NONBLOCK 4."""
    r = subprocess.run(["/usr/sbin/lsof", "-p", str(pid), "-a", "-d", fds, "-F", "fGn"],
                       capture_output=True, text=True).stdout
    files, fd, fl = {}, None, 0
    for line in r.splitlines():
        if line[:1] == "f":
            fd, fl = line[1:], 0
        elif line[:1] == "G":
            fl = int(line[1:].split(";")[0], 16)
        elif line[:1] == "n" and fd is not None:
            files[fd] = (line[1:], fl) if flags else line[1:]
    return files


@test
def caffeinate_stdio():
    job = Job()
    job.stops = 0
    job.term.drain(1.0)
    cafs = job.caffeinates()
    first = open_files(int(cafs[0].split()[0])) if cafs else {}
    check("caffeinate at start: stdin, stdout, stderr are the terminal",
          len(first) == 3 and all(n.startswith("/dev/tty") for n in first.values()), str(first))
    ctrl_z(job, "caffeinate stdio")
    fg(job, "caffeinate stdio")
    cafs = job.caffeinates()
    again = open_files(int(cafs[0].split()[0])) if cafs else {}
    check("caffeinate after fg: the same stdin, stdout, stderr as at start", again == first,
          f"start {first}, after fg {again}")
    every = open_files(int(cafs[0].split()[0]), "0-255") if cafs else {}
    check("caffeinate after fg: no other descriptors of boo's", sorted(every) == ["0", "1", "2"],
          str(every))
    job.term.send(b"q")
    job.wait_for(lambda: job.last("exited") is not None)
    job.close()


def rss_mb(pid):
    r = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)], capture_output=True, text=True).stdout
    return int(r.strip() or 0) / 1024


@test
def huge_window():
    b = Boo(size=(65535, 65535))
    b.drain(3.0)
    mem = rss_mb(b.pid)
    check("65535x65535: memory stays small", mem < 200, f"{mem:.0f} MB")
    t = time.time()
    b.send(b"q")
    b.wait(5)
    check("65535x65535: q quits within 2 s", b.poll_exit() is not None and time.time() - t < 2,
          f"{time.time() - t:.2f} s")
    clean_exit(b, "65535x65535")
    b.close()
    b = Boo(size=(2000, 600))
    b.drain(2.0)
    d = b.data()
    end = d.rfind(b"\x1b[?2026l")
    last = d[d.rfind(b"\x1b[?2026h", 0, end):end]  # the last complete frame
    check("2000x600: ghost is drawn", end > 0 and (b"@" in last or b"$" in last or b"#" in last),
          f"{frames(d)} frames, last complete one {len(last)} bytes")
    b.send(b"q")
    b.wait(5)
    clean_exit(b, "2000x600")
    b.close()


@test
def output_path():
    b = Boo()
    b.drain(0.6)
    # screenFd: the terminal opened again, non-blocking (the saved stderr is a plain dup)
    own = [(fd, n) for fd, (n, fl) in open_files(b.pid, "3-255", flags=True).items()
           if n.startswith("/dev/tty") and fl & 4]
    if FALLBACK:
        check("fallback: boo writes to stdout, no terminal opened again", not own, str(own))
    else:
        check("boo opens the terminal again for its output", len(own) == 1, str(own))
    b.send(b"q")
    b.wait()
    clean_exit(b, "output path, q")
    b.close()


@test
def nonblocking_stdout():
    b = Boo(nonblock=True, size=(200, 50))
    b.drain(1.5)
    n = frames(b.data())
    check("O_NONBLOCK stdout: keeps drawing", b.poll_exit() is None and n > 30, f"{n} frames in 1.5 s")
    b.send(b"q")
    b.wait()
    clean_exit(b, "O_NONBLOCK stdout, q")
    check("O_NONBLOCK stdout: message on exit", b"kept awake" in b.data())
    b.close()


@test
def timer():
    b = Boo(args=["3s"])
    b.drain(1.0)
    cafs = b.caffeinates()
    check("timer: caffeinate -dims -w <boo>, no -t (boo's own timer stops it)",
          len(cafs) == 1 and cafs[0][2].endswith(f"-dims -w {b.pid}"), str(cafs))
    b.drain(3.0)
    check("timer: after 3 s caffeinate is gone", not b.caffeinates())
    check("timer: boo keeps running asleep", b.poll_exit() is None and b"was awake 00:00:03" in b.data())
    m = b.mark()
    b.drain(1.0)
    n = frames(b.since(m))
    check("timer: about 20 FPS asleep", 15 <= n <= 22, f"{n} frames/s")
    b.send(b"q")
    b.wait()
    clean_exit(b, "timer, then q")
    check("timer: 'kept awake for 00:00:03'", b"kept awake for 00:00:03" in b.data())
    b.close()


@test
def caffeinate_killed():
    b = Boo()
    b.drain(0.8)
    cafs = b.caffeinates()
    check("caffeinate runs as a child", len(cafs) == 1 and "-dims" in cafs[0][2], str(cafs))
    for c in cafs:
        os.kill(c[0], signal.SIGTERM)
    b.wait()
    clean_exit(b, "caffeinate killed", code=1)
    d = b.data()
    check("caffeinate killed: says so, no 'kept awake'",
          b"caffeinate stopped on its own" in d and b"kept awake" not in d)
    b.close()


@test
def caffeinate_missing():
    tmp = tempfile.mkdtemp(prefix="boo-test-")
    patched = os.path.join(tmp, "boo-nocaf")
    raw = open(BIN, "rb").read()
    assert raw.count(b"/usr/bin/caffeinate") >= 1
    open(patched, "wb").write(raw.replace(b"/usr/bin/caffeinate", b"/usr/bin/caffeinatX"))
    os.chmod(patched, 0o755)
    subprocess.run(["codesign", "-f", "-s", "-", patched], capture_output=True)
    b = Boo(binary=patched)
    b.wait(3)
    d = b.data()
    check("no caffeinate: exits 1", b.exit_code() == 1, f"exit {b.exit_code()}")
    check("no caffeinate: error text, screen never entered",
          b"can't start /usr/bin/caffeinatX" in d and b"\x1b[?1049h" not in d, repr(d[-120:]))
    b.close()
    shutil.rmtree(tmp, ignore_errors=True)


# ---------------------------------------------------------------- hooked build
#
# Some failures can't be caused from outside: a signal landing just before write(), a Swift
# fatalError, a stack overflow. For those the bench builds a copy of boo.swift with test
# hooks, chosen at run time by BOO_TEST_HOOK. boo.swift itself has no hooks.

SOURCE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "boo.swift")
HOOK_GLOBALS = """
// ---- test hooks added by tests/bootest.py
let testHook = ProcessInfo.processInfo.environment["BOO_TEST_HOOK"] ?? ""
let testStart = ProcessInfo.processInfo.systemUptime
nonisolated(unsafe) var testRaceArmed = testHook == "race"
let testFallback = ProcessInfo.processInfo.environment["BOO_TEST_FALLBACK"] != nil
"""
# Before the write() in writeAll: once, a second after the start, stop the terminal's output
# (like Ctrl+S with IXON) and get SIGTERM before the write that will now have to wait.
HOOK_WRITE = """\
            if testRaceArmed && !finish && ProcessInfo.processInfo.systemUptime - testStart > 1.0 {
                testRaceArmed = false
                tcflow(STDOUT_FILENO, TCOOFF)
                raise(SIGTERM)
            }
"""
# Right after boo enters the screen.
HOOK_SCREEN = """
if testHook == "fatal" { usleep(300_000); fatalError("boo test: crash on screen") }
if testHook == "overflow" {
    usleep(300_000)
    func down(_ n: Int) -> Int { return n < 0 ? 0 : down(n + 1) + 1 }
    print(down(0))
}
"""
# BOO_TEST_FALLBACK: don't open the terminal again, write to stdout.
OWN_TTY = "if let name = ttyname(STDOUT_FILENO) {"
_hooked = {}


def hooked_binary(opt="-Onone"):
    """Path to boo.swift built with the hooks above (once per run and opt level), or None.

    -Onone keeps the endless recursion of the overflow hook from becoming a loop."""
    if opt in _hooked:
        return _hooked[opt]
    src = open(SOURCE).read()
    write_at = re.search(r"^ *let n = write\(", src, re.M)
    screen_at = src.find("\nenterScreen()\n")
    assert write_at and screen_at > 0 and "\nimport Foundation\n" in src \
        and src.count(OWN_TTY) == 1, "hook points moved"
    src = src.replace(OWN_TTY, "if !testFallback, let name = ttyname(STDOUT_FILENO) {")
    src = src[:write_at.start()] + HOOK_WRITE + src[write_at.start():]
    screen_at = src.find("\nenterScreen()\n") + len("\nenterScreen()\n")
    src = src[:screen_at] + HOOK_SCREEN + src[screen_at:]
    src = src.replace("\nimport Foundation\n", "\nimport Foundation\n" + HOOK_GLOBALS, 1)
    tmp = tempfile.mkdtemp(prefix="boo-test-")
    path = os.path.join(tmp, "main.swift")
    open(path, "w").write(src)
    r = subprocess.run(["swiftc", opt, "-swift-version", "5", path, "-o",
                        os.path.join(tmp, "boo-hooked")], capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stderr[-2000:])
    _hooked[opt] = os.path.join(tmp, "boo-hooked") if r.returncode == 0 else None
    return _hooked[opt]


def hooked(hook, **kw):
    binary = hooked_binary()
    check(f"hooked build of {os.path.basename(SOURCE)} compiles", binary)
    return Boo(binary=binary, env={"BOO_TEST_HOOK": hook}, **kw) if binary else None


@test
def signal_before_write():
    if FALLBACK:
        # stdout blocks, so the write waits until the terminal reads again: the race stays
        print("  skip signal just before a blocked write: not handled on the fallback path")
        return
    b = hooked("race", hold=True)
    if not b:
        return
    b.drain(0.8)
    t = time.time()
    exited = b.wait(3.0)
    check("signal just before a blocked write: boo still quits", exited,
          f"stat {b.stat()} after {time.time() - t:.1f} s")
    termios.tcflow(b.fd, termios.TCOON)  # let the terminal take output again
    b.wait(3.0)
    d = b.data()
    check("signal just before a blocked write: exits 0, cleanup and message written",
          b.exit_code() == 0 and LEAVE in d and b"kept awake" in d, f"exit {b.exit_code()}")
    b.close()


def crashed(b, name, sigs, secs=10):
    b.wait(secs)
    st = b.status
    died = st is not None and os.WIFSIGNALED(st) and os.WTERMSIG(st) in sigs
    check(f"{name}: dies by {' or '.join(signal.Signals(s).name for s in sigs)}", died,
          f"status {st}")
    check(f"{name}: leaves alt screen, shows cursor", LEAVE in b.data() and b"\x1b[?25h" in b.data())
    check(f"{name}: termios restored", b.termios_now() == b.initial_termios)
    no_caffeinate_left(name, b, 0.3)


@test
def stack_overflow():
    b = hooked("overflow")
    if b:
        crashed(b, "stack overflow", (signal.SIGSEGV, signal.SIGBUS))
        b.close()


@test
def fatal_error():
    b = hooked("fatal")
    if b:
        crashed(b, "fatalError", (signal.SIGTRAP, signal.SIGILL))
        d = b.data()
        after = d[d.rfind(LEAVE):] if LEAVE in d else b""
        check("fatalError: its message shows after the screen is left",
              b"Fatal error: boo test: crash on screen" in after, repr(after[-200:]))
        b.close()


@test
def crash_while_stopped():
    job = Job()
    job.stops = 0
    job.term.drain(1.0)
    ctrl_z(job, "crash while stopped")
    m = job.term.mark()
    job.command("kill+cont 11")
    job.wait_for(lambda: job.last("exited") is not None)
    ex = job.last("exited")
    check("stopped, SIGSEGV+SIGCONT: dies by SIGSEGV",
          ex is not None and ex["code"] == -signal.SIGSEGV, str(ex))
    job.term.drain(0.3)
    d = job.term.since(m)
    # the screen was already left on Ctrl+Z; leaving it again would pop the title once more
    check("stopped, SIGSEGV+SIGCONT: doesn't leave the screen again",
          LEAVE not in d and b"\x1b[23;0t" not in d, repr(d[-120:]))
    job.close()


def main():
    global BIN, FALLBACK
    if len(sys.argv) < 2:
        sys.exit(__doc__.strip())
    if sys.argv[1] == "--fallback":
        FALLBACK = True
        ENV["BOO_TEST_FALLBACK"] = "1"
        BIN = hooked_binary("-O")
        if not BIN:
            sys.exit("the hooked build of boo.swift doesn't compile")
        print(f"fallback path: {os.path.basename(SOURCE)} built with hooks, writing to stdout")
    else:
        BIN = os.path.abspath(sys.argv[1])
    filters = sys.argv[2:]
    for fn in TESTS:
        if filters and not any(f in fn.__name__ for f in filters):
            continue
        print(f"[{fn.__name__}]")
        fn()
    failed = [n for n, ok in results if not ok]
    print(f"\n{len(results) - len(failed)}/{len(results)} passed")
    if failed:
        print("failed:", *failed, sep="\n  ")
        sys.exit(1)


if __name__ == "__main__":
    main()

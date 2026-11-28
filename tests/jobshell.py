"""A minimal job-control shell for testing Ctrl+Z, run inside a pty.

usage: jobshell.py <command file> <report file> <program> [args...]

Runs the program as a foreground job in its own process group, like zsh does. Each time the
job stops, takes the terminal back, logs the terminal settings, then waits for one line in
the command file: fg, bg, or "kill N" / "kill+cont N".
"""
import os, sys, signal, termios, json, time

cmd_path, report_path, argv = sys.argv[1], sys.argv[2], sys.argv[3:]
for s in (signal.SIGTTOU, signal.SIGTTIN, signal.SIGTSTP):
    signal.signal(s, signal.SIG_IGN)


def log(**ev):
    ev["t"] = time.time()
    with open(report_path, "a") as f:
        f.write(json.dumps(ev) + "\n")


log(ev="start", termios=termios.tcgetattr(0)[:6])
pid = os.fork()
if pid == 0:
    os.setpgid(0, 0)
    os.tcsetpgrp(0, os.getpid())
    for s in (signal.SIGTTOU, signal.SIGTTIN, signal.SIGTSTP):
        signal.signal(s, signal.SIG_DFL)
    os.execv(argv[0], argv)
try:
    os.setpgid(pid, pid)
except OSError:
    pass
os.tcsetpgrp(0, pid)
log(ev="job", pid=pid)

seen = 0
while True:
    p, st = os.waitpid(pid, os.WUNTRACED)
    if os.WIFSTOPPED(st):
        os.tcsetpgrp(0, os.getpid())
        log(ev="stopped", sig=os.WSTOPSIG(st), termios=termios.tcgetattr(0)[:6])
        while True:
            lines = open(cmd_path).read().splitlines() if os.path.exists(cmd_path) else []
            if len(lines) > seen:
                cmd = lines[seen]
                seen += 1
                break
            time.sleep(0.05)
        if cmd == "fg":
            os.tcsetpgrp(0, pid)
            os.killpg(pid, signal.SIGCONT)
        elif cmd == "bg":
            os.killpg(pid, signal.SIGCONT)
        elif cmd.startswith("kill+cont "):
            os.kill(pid, int(cmd.split()[1]))
            os.killpg(pid, signal.SIGCONT)
        elif cmd.startswith("kill "):
            os.kill(pid, int(cmd.split()[1]))
        log(ev="cmd", cmd=cmd)
    else:
        log(ev="exited", code=os.waitstatus_to_exitcode(st))
        break

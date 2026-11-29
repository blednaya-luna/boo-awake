"""Frames per second and CPU of boo in a pty (macOS).

usage: python3 -I tests/fps.py <boo binary> [another binary...]

Gives several binaries side by side, e.g. before and after a change.
"""
import os, sys, time, select, subprocess

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script dir out
from bootest import Boo

SECS = 6.0
FRAME_START = b"\x1b[?2026h"
CASES = [((80, 24), [], "80x24"), ((100, 40), [], "100x40"), ((300, 100), [], "300x100"),
         ((1, 1), [], "1x1"), ((100, 40), ["1s"], "100x40 asleep")]


def cpu_seconds(pid):
    out = subprocess.run(["ps", "-o", "cputime=", "-p", str(pid)], capture_output=True,
                         text=True).stdout.strip()
    s = 0.0
    for part in out.replace("-", ":").split(":") if out else []:
        s = s * 60 + float(part)
    return s


def count_frames(b, secs):
    """Reads boo's output for secs as fast as it can, counting frames and keeping nothing.

    boo can't draw faster than the terminal takes its output, so a slow reader would
    measure itself: Boo.drain() keeps everything and waits in short select() steps."""
    n, tail = 0, b""
    end = time.time() + secs
    while True:
        left = end - time.time()
        if left <= 0 or not select.select([b.fd], [], [], left)[0]:
            return n
        try:
            chunk = os.read(b.fd, 1 << 20)
        except OSError:
            return n
        data = tail + chunk
        n += data.count(FRAME_START)
        tail = data[-(len(FRAME_START) - 1):]  # shorter than a marker: never counted twice


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__.strip())
    for binary in sys.argv[1:]:
        print(f"== {os.path.basename(binary)}")
        for size, args, label in CASES:
            b = Boo(binary=os.path.abspath(binary), size=size, args=args)
            count_frames(b, 2.0)  # let it start, and fall asleep for "1s"
            c0, t0 = cpu_seconds(b.pid), time.time()
            n = count_frames(b, SECS)
            c1, t1 = cpu_seconds(b.pid), time.time()
            print(f"  {label:14s} {n / (t1 - t0):5.1f} FPS   "
                  f"CPU {100 * (c1 - c0) / (t1 - t0):4.1f}% of a core")
            b.send(b"q")
            b.wait()
            b.close()


if __name__ == "__main__":
    main()

"""Frames per second and CPU of boo in a pty (macOS).

usage: python3 -I tests/fps.py <boo binary> [another binary...]

Gives several binaries side by side, e.g. before and after a change.
"""
import os, sys, time, subprocess

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script dir out
from bootest import Boo, frames

SECS = 6.0
CASES = [((80, 24), [], "80x24"), ((100, 40), [], "100x40"), ((300, 100), [], "300x100"),
         ((1, 1), [], "1x1"), ((100, 40), ["1s"], "100x40 asleep")]


def cpu_seconds(pid):
    out = subprocess.run(["ps", "-o", "cputime=", "-p", str(pid)], capture_output=True,
                         text=True).stdout.strip()
    s = 0.0
    for part in out.replace("-", ":").split(":") if out else []:
        s = s * 60 + float(part)
    return s


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__.strip())
    for binary in sys.argv[1:]:
        print(f"== {os.path.basename(binary)}")
        for size, args, label in CASES:
            b = Boo(binary=os.path.abspath(binary), size=size, args=args)
            b.drain(2.0)  # let it start, and fall asleep for "1s"
            m = b.mark()
            c0, t0 = cpu_seconds(b.pid), time.time()
            b.drain(SECS)
            c1, t1 = cpu_seconds(b.pid), time.time()
            n = frames(b.since(m))
            print(f"  {label:14s} {n / (t1 - t0):5.1f} FPS   "
                  f"CPU {100 * (c1 - c0) / (t1 - t0):4.1f}% of a core")
            b.send(b"q")
            b.wait()
            b.close()


if __name__ == "__main__":
    main()

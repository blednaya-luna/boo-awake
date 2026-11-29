"""Checks that boo draws exactly the same frames as before (macOS, needs swiftc).

usage: python3 -I tests/frames.py [boo.swift]             compare with tests/frames.txt
       python3 -I tests/frames.py --against v0.1.0         compare with a git revision
       python3 -I tests/frames.py --write [boo.swift]      store new hashes after a
                                                           change meant to look different

Builds boo.swift without its Main section plus tests/frames.swift, which renders
fixed-seed frames and prints one hash of all the bytes per color mode. Exits with 1 if
the hashes differ.
"""
import os, sys, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
HARNESS = os.path.join(HERE, "frames.swift")
BASELINE = os.path.join(HERE, "frames.txt")
MAIN = "// MARK: - Main"


def hashes(source):
    """Hash lines for one boo.swift source text."""
    if MAIN not in source:
        sys.exit(f"no '{MAIN}' line in the source")
    with tempfile.TemporaryDirectory(prefix="boo-frames-") as tmp:
        main = os.path.join(tmp, "main.swift")
        with open(main, "w") as f:
            f.write(source[:source.index(MAIN)])
            with open(HARNESS) as h:
                f.write(h.read())
        exe = os.path.join(tmp, "frames")
        build = subprocess.run(["swiftc", "-O", "-swift-version", "5", main, "-o", exe],
                               capture_output=True, text=True)
        if build.returncode != 0:
            sys.exit(build.stderr.strip())
        return subprocess.run([exe], capture_output=True, text=True, check=True).stdout


def read(path):
    with open(path) as f:
        return f.read()


def main():
    args = sys.argv[1:]
    write = "--write" in args
    args = [a for a in args if a != "--write"]
    against = None
    if args[:1] == ["--against"]:
        if len(args) < 2:
            sys.exit(__doc__.strip())
        against, args = args[1], args[2:]
    if len(args) > 1 or (write and against) or any(a.startswith("-") for a in args):
        sys.exit(__doc__.strip())
    path = args[0] if args else os.path.join(REPO, "boo.swift")

    new = hashes(read(path))
    if write:
        with open(BASELINE, "w") as f:
            f.write(new)
        print(f"frames: stored in {os.path.relpath(BASELINE)}")
        return
    if against:
        old_src = subprocess.run(["git", "-C", REPO, "show", f"{against}:boo.swift"],
                                 capture_output=True, text=True)
        if old_src.returncode != 0:
            sys.exit(old_src.stderr.strip())
        old, what = hashes(old_src.stdout), against
    else:
        old, what = read(BASELINE), os.path.relpath(BASELINE)
    if new == old:
        print(f"frames: same as {what} (full, 256, mono)")
        return
    print(f"frames: DIFFERENT from {what}")
    old_lines = dict(line.split(" ", 1) for line in old.splitlines())
    for line in new.splitlines():
        mode, rest = line.split(" ", 1)
        mark = "same" if old_lines.get(mode) == rest else f"was {old_lines.get(mode)}"
        print(f"  {mode:5s} {rest}   {mark}")
    sys.exit(1)


if __name__ == "__main__":
    main()

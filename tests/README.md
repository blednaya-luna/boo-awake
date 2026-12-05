# Tests

`boo` is about terminal behavior, so the tests run it in real pseudo-terminals. macOS only;
needs Python 3.9+ and nothing else.

```bash
swiftc -O -swift-version 5 boo.swift -o boo
python3 -I tests/bootest.py ./boo            # everything, about 2 minutes
python3 -I tests/bootest.py ./boo suspend    # only tests whose name contains "suspend"
python3 -I tests/bootest.py --fallback       # the same tests on the fallback output path
python3 -I tests/fps.py ./boo                # frames per second and CPU
python3 -I tests/fps.py ./old-boo ./boo      # compare two builds
python3 -I tests/frames.py                   # same frames as before? a few seconds
```

`bootest.py` exits with 1 if any check fails. It starts the real `/usr/bin/caffeinate`,
kills only processes it started, and keeps temporary files in the system temp folder.

What it covers: quit keys and escape sequences, Ctrl+S, a terminal that stops reading,
restoring the terminal settings, closing the terminal, Ctrl+\, crash signals, a stack
overflow, a Swift `fatalError` and its message, Ctrl+Z with `fg`, `bg`, `kill` and a crash
while stopped, huge windows, a non-blocking stdout, a signal just before a blocked write,
the timer, caffeinate missing or killed, and what caffeinate gets as stdin, stdout and
stderr after `fg`.

Some failures can't be caused from outside the program: a signal that lands just before a
`write()` that will block, a Swift `fatalError`, a stack overflow. For those `bootest.py`
builds a copy of `../boo.swift` with test hooks (needs `swiftc`, takes a few seconds) and
picks the hook with `BOO_TEST_HOOK`. `boo.swift` itself has no hooks, so these tests check
the source next to them, not the binary given on the command line.

`boo` writes to the terminal opened a second time, non-blocking, so a terminal that stops
reading can't keep it from quitting. If that open fails (the tty belongs to another user,
say), it writes to plain stdout as 0.1.0 did. `--fallback` builds `../boo.swift` with a hook
that skips the open and runs every test on that path. One is skipped there: a signal just
before a blocked write still waits until the terminal reads again.

## Frames

`frames.py` checks that a change to the code didn't change a single byte of what `boo`
draws. It cuts `boo.swift` off at `// MARK: - Main`, appends `frames.swift` and builds that.
The result renders fixed-seed frames for 12 window sizes from 1x1 to 500x150, 139 moments,
awake and 8 stages of falling asleep, and prints one hash of all the bytes per color mode.

```bash
python3 -I tests/frames.py                   # boo.swift against the hashes in frames.txt
python3 -I tests/frames.py --against v0.1.0  # boo.swift against boo.swift at a git revision
python3 -I tests/frames.py other/boo.swift   # another copy of the source
python3 -I tests/frames.py --write           # store new hashes after a change meant to
                                             # look different
```

`frames.txt` holds the hashes of the 0.1.2 faces (v0.1.0 and v0.1.1 drew the same
frames as each other). Run it before committing anything that touches
the rendering, and use `--write` only when the frames are meant to change. It relies on
`render()`, `Star`, `ColorMode` and the star constants, and on everything `render()` needs
being above the Main section; if those change, change `frames.swift` with them.

## Notes

`jobshell.py` is a tiny job-control shell for the Ctrl+Z tests. A program started straight
from `forkpty` has an orphaned process group, and the kernel drops Ctrl+Z for those, so
`boo` needs a parent shell that runs it as a foreground job, the way zsh does.

Two macOS details the tests account for:

- A pty has IXANY on by default, so any key resumes output after Ctrl+S. The Ctrl+S tests
  also run with IXANY off.
- Output nobody has read is dropped when the terminal closes, so tests that check what
  `boo` wrote while the terminal wasn't reading keep the terminal open from outside.

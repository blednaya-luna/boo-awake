# Tests

`boo` is about terminal behavior, so the tests run it in real pseudo-terminals. macOS only;
needs Python 3.9+ and nothing else.

```bash
swiftc -O -swift-version 5 boo.swift -o boo
python3 -I tests/bootest.py ./boo            # everything, about 2 minutes
python3 -I tests/bootest.py ./boo suspend    # only tests whose name contains "suspend"
python3 -I tests/fps.py ./boo                # frames per second and CPU
python3 -I tests/fps.py ./old-boo ./boo      # compare two builds
```

`bootest.py` exits with 1 if any check fails. It starts the real `/usr/bin/caffeinate`,
kills only processes it started, and keeps temporary files in the system temp folder.

What it covers: quit keys and escape sequences, Ctrl+S, a terminal that stops reading,
restoring the terminal settings, closing the terminal, Ctrl+\, crash signals, Ctrl+Z with
`fg`, `bg` and `kill`, huge windows, a non-blocking stdout, the timer, and caffeinate
missing or killed.

`jobshell.py` is a tiny job-control shell for the Ctrl+Z tests. A program started straight
from `forkpty` has an orphaned process group, and the kernel drops Ctrl+Z for those, so
`boo` needs a parent shell that runs it as a foreground job, the way zsh does.

Two macOS details the tests account for:

- A pty has IXANY on by default, so any key resumes output after Ctrl+S. The Ctrl+S tests
  also run with IXANY off.
- Output nobody has read is dropped when the terminal closes, so tests that check what
  `boo` wrote while the terminal wasn't reading keep the terminal open from outside.

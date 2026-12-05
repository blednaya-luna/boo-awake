# boo

**English** · [Русский](README.ru.md)

![boo: an ASCII ghost turns its head, changes its face and falls asleep when the timer ends](docs/demo.gif)

A tiny ghost that keeps your Mac awake.

`boo` runs `caffeinate` for as long as you need and shows an animated ASCII ghost in your
terminal while it does. Press `q` and your Mac can sleep again.

> The repository is called `boo-awake`; the command is just `boo`.

## Usage

```bash
boo               # stay awake until you press q
boo 90            # 90 minutes
boo 45m           # also: 2h, 1h30m, 30s; up to 7 days
boo --color=256   # pick a color mode, see Colors below
boo --help        # usage; boo --version prints the version
```

Quit with `q`, `Esc` or `Ctrl+C`. Sleep is allowed again the moment `boo` exits. For more
than 7 days, run `boo` without a timer.

`Ctrl+Z` suspends `boo` like any terminal program: `caffeinate` stops, so your Mac can
sleep. `fg` brings the ghost back, and the timer goes on from where it was.

When a timer runs out, `caffeinate` stops right away, but the ghost stays on screen: it
turns to face you, closes its eyes and starts snoring `z z Z` until you press `q`. That way
you can see that the timer ended and your Mac is free to sleep.

### Colors

`boo` has three color modes:

- `full`: 24-bit color, the way the ghost is meant to look.
- `256`: the nearest colors from the standard 256-color palette. The blue-to-violet
  shimmer gets a little banded.
- `mono`: no color at all, only characters. The blush is drawn as `/////` on the cheeks.

By default `boo` picks `mono` if `NO_COLOR` is set, otherwise `full` if `COLORTERM` is
`truecolor` or `24bit`, otherwise `256`. To choose by hand, pass `--color=full`,
`--color=256` or `--color=mono`. Inside tmux `COLORTERM` is often lost, so `boo`
falls back to 256 colors; pass `--color=full` if your terminal supports 24-bit color.

## Install

With Homebrew:

```bash
brew install blednaya-luna/tap/boo-awake
```

Or build from source (needs Xcode or the Command Line Tools; tested with Swift 6.4):

```bash
git clone https://github.com/blednaya-luna/boo-awake.git
cd boo-awake
swiftc -O -swift-version 5 boo.swift -o boo
mkdir -p ~/.local/bin
mv boo ~/.local/bin/    # or anywhere on your PATH
```

If `boo` then says "command not found", `~/.local/bin` is not on your PATH yet. Add it
for zsh, the default shell on macOS, and open a new terminal window:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

## Requirements

- **macOS.** `boo` uses the built-in `/usr/bin/caffeinate`.
- **A terminal with 24-bit color, ideally.** Ghostty, iTerm2, WezTerm, kitty and Alacritty
  support it. The ghost's volume and shimmer come mostly from color; other terminals get
  256 colors (see [Colors](#colors)).

## What it keeps awake

`boo` runs `caffeinate -dims` tied to its own process: the display, the system, and the
disk stay awake. If `boo` exits or crashes, `caffeinate` goes with it. The other way round
too: if `caffeinate` stops on its own, `boo` quits with an error instead of pretending to
keep your Mac awake.

Closing the lid still puts a MacBook to sleep. `caffeinate` cannot prevent that.

## How it works

The whole thing is one Swift file with no dependencies. It uses about 5% of one CPU core
at 60 FPS, and drops to 20 FPS once the ghost is asleep.

### Staying awake

`boo` starts `caffeinate -dims -w <its own pid>`, so `caffeinate` exits as soon as `boo`
does, even after a crash. With a timer, `boo` stops `caffeinate` the moment the time is
up.

### Drawing the ghost

The ghost isn't a sprite. Its body, eyes and mouth are signed distance functions
(positive means inside the body, or inside a hole for the face), evaluated for every
terminal cell on every frame.

- **Soft edges.** A smoothstep on the distance gives about one cell of anti-aliasing.
- **Glyphs and color.** Each cell gets a brightness from the shimmer, a light sweep
  across the body and the turn of the head. That brightness picks a character from the
  ramp ` .:-=+*o#%&@$`, from sparse to dense, and also sets the 24-bit color, which drifts
  between blue and violet. Toward the edges and around the eyes and mouth the characters
  get sparser.
- **Expressions.** A face switch blends the hole distances of the two faces over half a
  second, so one expression morphs into the next instead of popping.
- **Head turn.** Eyes, mouth and blush are placed on a sphere by longitude and squeezed
  by the cosine as the head turns. The side turning away gets darker, and the wavy tail
  lags a little behind.
- **Outline.** A blue ring of `+ = * x` runs at a fixed distance from the body. Its
  thickness is measured along the surface normal (a finite-difference gradient), so it
  stays about one cell thick on curves as well as on straight edges.
- **Stars** drift in the background but are never drawn inside the ghost or in the gap
  between the body and the outline.
- **No flicker.** Frames go to the alternate screen with the cursor hidden and use
  synchronized output (`ESC[?2026h … ESC[?2026l`), so the terminal shows only complete
  frames. The terminal title is saved, set to `boo` and restored on exit.

### Faces

Every 6 seconds the ghost switches between four faces: `o o` (small oval eyes and an
"o" mouth, with blinking), `^ ^` with a smile, `> <` with an open mouth and heart eyes
with a small "o". The last three blush lightly.

A row of a terminal is tall next to these details, so they are shaped to survive it as the
ghost moves: the smile and the `^` arcs bend over more than one row, the hearts keep their
notch, the open mouth and the "o" are filled, and from 80×24 up no mouth slips between two
rows and vanishes.

Some faces were tried and dropped because they looked odd in motion at terminal
resolution: surprised, winks (`o ^`, `o -`), closed eyes `- -` (kept only for the sleeping
ghost), a cat mouth (`ω`, `:3`) and a tongue. Other characters (owl, cat, jellyfish,
slime, bat) didn't make it either. The ghost stays.

## Credits

Inspired by the ghost on [ghostty.org](https://ghostty.org). This is a fan project and is
not affiliated with Ghostty.

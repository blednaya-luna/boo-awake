// boo — a tiny ghost that keeps your Mac awake (caffeinate) while it floats in the terminal.
//
// build:  swiftc -O -swift-version 5 boo.swift -o boo

import Foundation

let VERSION = "0.1.2"

let USAGE = """
boo — a tiny ghost that keeps your Mac awake (caffeinate) while it floats in the terminal.

usage:
  boo              stay awake until you press q, Esc or Ctrl+C
  boo 90           stay awake for 90 minutes
  boo 2h           also: 45m, 1h30m, 30s; up to 7 days

options:
  --color=MODE     full (24-bit), 256 or mono (no color). By default: mono if NO_COLOR
                   is set, otherwise full if COLORTERM is truecolor or 24bit, otherwise 256.
  -h, --help       print this help
  -v, --version    print the version
"""

// MARK: - Tuning
//
// The ghost is drawn in its own coordinates: u runs left to right over [-U_EXTENT, U_EXTENT],
// v runs top to bottom over [-V_EXTENT, V_EXTENT]. Distances below are in these units.
// Shapes of the individual eyes and mouths stay as literals in their functions.

// Timing, in seconds
let FPS = 60.0
let SLEEP_FPS = 20.0                  // a sleeping ghost barely moves, so save battery
let FACE_PERIOD = 6.0
let FACE_MORPH = 0.5
let FALL_ASLEEP = 0.9
let BLINK_PERIOD = 4.3
let BLINK_LENGTH = 0.2
let BLINK_DEPTH = 0.9                 // 1 would shut the eyes completely
let MAX_DURATION = 7 * 24 * 3600
let ESC_WAIT_MS: Int32 = 30           // how long a lone Esc waits for the rest of a sequence

// Motion
let BOB = (amplitude: 0.07, speed: 1.6)
let SWAY = (amplitude: 0.05, speed: 0.7)
let HEAD_TURN = (angle: 0.4, speed: 0.33, snap: 2.5)  // higher snap: faster turn, longer hold
let SLEEP_BOB_DAMPING = 0.8

// Layout, in terminal cells
let MIN_SCENE = (cols: 12, rows: 8)   // smaller windows get only the status line
let MAX_SCENE = (cols: 2000, rows: 600)  // larger ones get a scene this big in the top left
let GHOST_ROWS = (min: 8, max: 30, margin: 6)
let GHOST_MIN_ROWS_NARROW = 4
let GHOST_SIDE_MARGIN = 2
let CELL_ASPECT = 2.1                 // cells are about twice as tall as they are wide
let U_EXTENT = 1.05
let V_EXTENT = 1.1
let OUTLINE_SEARCH = (cols: 7, rows: 4)

// Body and head
let HEAD_RADIUS = 0.78
let HEAD_TURN_NARROWING = 0.04
let HEAD_CENTER_V = -0.15
let TAIL_LAG = 0.08
let HEM = (v: 0.93, amplitude: 0.12, waves: 8.0, speed: 4.0)

// Face, placed on a sphere so it can turn with the head
let FACE_SCALE = 1.3
let FACE_SPHERE_RADIUS = 0.8
let MIN_FEATURE_SQUEEZE = 0.22
let EYES = (longitude: 0.42, v: -0.24)
let MOUTH_V = 0.2
let BLUSH = (longitude: 0.66, v: 0.0, width: 0.12, height: 0.06)
let SLEEP_SPARE = 0.02                // the sleeping eyes and smile are at least a row tall, plus this

// Edges
let EDGE_SOFTNESS = 2.4               // divided by the ghost width: a bit over one cell
let HOLE_EDGE_SCALE = 0.8             // face holes get a slightly crisper edge than the body
let MIN_COVERAGE = 0.04
let FACE_REACH = 0.05                 // farther outside the body there is no face to draw
let OUTLINE_GAP = 0.15
let OUTLINE_REACH = 0.3
let STAR_CLEARANCE = 0.08             // keeps stars out of the gap between body and outline
let GRADIENT_STEP = 0.01

// Light and color
struct RGB { let r, g, b: Double }

struct Wave {
    let u, v, speed: Double
    @inline(__always) func phase(_ u: Double, _ v: Double, _ t: Double) -> Double {
        return u * self.u + v * self.v + t * speed
    }
}

let LIGHT = (base: 0.64, shimmer: 0.18, sweep: 0.3, turnShade: 0.3)
let BRIGHTNESS = (base: 0.55, gain: 0.45)
let EDGE_DIMMING = (base: 0.45, gain: 0.55)
let SHIMMER = Wave(u: 3.1, v: 2.3, speed: -2.5)
let HUE_SHIFT = Wave(u: 1.0, v: 1.5, speed: 0.8)
let SWEEP = (speed: 0.7, range: 4.0, slant: 0.6, sharpness: 6.0)
let BODY_BLUE = RGB(r: 90, g: 140, b: 255)
let BODY_VIOLET = RGB(r: 200, g: 120, b: 255)
let SWEEP_TINT = RGB(r: 60, g: 80, b: 0)
let BLUSH_TINT = RGB(r: 140, g: -40, b: -60)
let OUTLINE_BLUE = RGB(r: 70, g: 95, b: 245)
let OUTLINE_PATTERN = Wave(u: 9, v: 7, speed: 2)
let OUTLINE_PULSE = Wave(u: 4, v: -3, speed: 2)
let OUTLINE_PULSE_RANGE = (base: 0.85, depth: 0.15)
let STATUS_GRAY = 244                 // xterm 256-color palette index
let MONO_BLUSH = (threshold: 0.3, char: UInt32(UInt8(ascii: "/")))  // blush hatching without color

// The xterm 256-color palette: a 6x6x6 color cube from index 16, then 24 grays from 232
let XTERM_CUBE_LEVELS = [0, 95, 135, 175, 215, 255]
let XTERM_CUBE_START = 16
let XTERM_GRAYS = (start: 232, count: 24, first: 8, step: 10)

// Stars
let CELLS_PER_STAR = 110
let MIN_STARS = 8
let STAR_SPEED = 0.004...0.02         // screen widths per second
let STAR_TWINKLE_SPEED = 2.5
let STAR_GRAY = (base: 60.0, range: 120.0)
let STAR_BLUE_TINT = 40

// z z Z while asleep
let Z_DELAY = 1.0
let Z_STAGGER = 0.6
let Z_CYCLE = 4.0
let Z_FADE = 3.0
let Z_DRIFT = (cols: 4.0, rows: 1.0)  // per second
let Z_STEP = (cols: 3.0, rows: 1.0)   // between the three letters
let Z_ANCHOR = (u: 0.85, v: -0.8)     // top right of the head
let Z_GRAY = (base: 120.0, range: 135.0)

// Glyphs
let RAMP: [UInt8] = Array(" .:-=+*o#%&@$".utf8)         // dark to bright
let OUTLINE_CHARS: [UInt8] = Array("+=*x+=+*".utf8)
let STAR_CHARS: [UInt32] = [0x20, 0x2E, 0xB7, 0x2B, 0x2A]  // " . · + *", dim to bright
let Z_CHARS: [UInt8] = Array("zzZ".utf8)
let SPACE: UInt32 = 0x20

// Terminal
let ESC = "\u{1B}"
let HOME = Array("\(ESC)[H".utf8)
let CLEAR = "\(ESC)[2J"
let RESET = "\(ESC)[0m"
let RESET_NEWLINE = Array("\(RESET)\n".utf8)
let TRUECOLOR_PREFIX = Array("\(ESC)[38;2;".utf8)
let PALETTE_PREFIX = Array("\(ESC)[38;5;".utf8)
let STATUS_COLOR = Array("\(ESC)[38;5;\(STATUS_GRAY)m".utf8)
let SYNC_BEGIN = Array("\(ESC)[?2026h".utf8)  // synchronized output: no half-drawn frames
let SYNC_END = Array("\(ESC)[?2026l".utf8)
let ENTER_SCREEN = "\(ESC)[?1049h\(ESC)[?25l"
let LEAVE_SCREEN = "\(RESET)\(ESC)[?25h\(ESC)[?1049l"
let PUSH_TITLE = "\(ESC)[22;0t"
let POP_TITLE = "\(ESC)[23;0t"
// SYNC_END first, in case the last frame was cut off in the middle of an escape sequence
let EXIT_SCREEN = SYNC_END + Array("\(LEAVE_SCREEN)\(ESC)]0;\u{07}\(POP_TITLE)".utf8)
let ESC_BYTE: UInt8 = 0x1B
let QUIT_KEYS: Set<UInt8> = [UInt8(ascii: "q"), UInt8(ascii: "Q")]
let INPUT_CHUNK = 64
let CAFFEINATE_PATH = "/usr/bin/caffeinate"
let DEFAULT_TERM_SIZE = (cols: 80, rows: 24)
let FRAME_BUFFER_CAPACITY = 1 << 20

// MARK: - Math helpers

@inline(__always) func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let k = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return k * k * (3 - 2 * k)
}

@inline(__always) func posmod(_ a: Double, _ m: Double) -> Double {
    let r = a.truncatingRemainder(dividingBy: m)
    return r < 0 ? r + m : r
}

@inline(__always) func posmodInt(_ a: Int, _ m: Int) -> Int {
    let r = a % m
    return r < 0 ? r + m : r
}

/// A sine wave remapped to 0...1.
@inline(__always) func unitWave(_ x: Double) -> Double {
    return 0.5 + 0.5 * sin(x)
}

/// Approximate signed distance into an ellipse (positive = inside).
@inline(__always) func ellD(_ u: Double, _ v: Double, _ cx: Double, _ cy: Double,
                            _ rx: Double, _ ry: Double) -> Double {
    let k = hypot((u - cx) / rx, (v - cy) / ry)
    return (1.0 - k) * min(rx, ry)
}

@inline(__always) func segD(_ px: Double, _ py: Double, _ ax: Double, _ ay: Double,
                            _ bx: Double, _ by: Double) -> Double {
    let dx = bx - ax, dy = by - ay
    let k = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return hypot(px - ax - k * dx, py - ay - k * dy)
}

// MARK: - Face parts (signed distance, positive = hole)

/// An eye at local coordinates; `blink` is how open the eyes are (1 = open). Not every eye
/// blinks. `row` is the height of one terminal row in the same units, for features that must
/// not get thinner than a row can show.
typealias Eye = (_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double
/// A mouth at local coordinates; `t` is the time, for mouths that move; `row` as for eyes.
typealias Mouth = (_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double

func eyeOval(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    return ellD(lu, lv, 0, 0, 0.1, max(0.02, 0.15 * blink))
}

func eyeHappy(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    // a nearly half-round arc: shallower ones flatten to one row as the ghost moves
    let d = 0.035 - abs(hypot(lu, lv - 0.04) - 0.105)
    return min(d, 0.05 - lv)
}

func eyeGt(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    let d = min(segD(lu, lv, -0.09, -0.11, 0.09, 0.0), segD(lu, lv, -0.09, 0.11, 0.09, 0.0))
    return 0.035 - d
}

func eyeLt(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    return eyeGt(-lu, lv, blink, row)
}

func eyeClosed(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    // asleep the ghost barely moves: keep the line taller than a row, like the sleeping smile
    let half = max(0.035, (row + SLEEP_SPARE) / 2)
    return min(half - abs(lv - 0.02), 0.16 - abs(lu))
}

func eyeHeart(_ lu: Double, _ lv: Double, _ blink: Double, _ row: Double) -> Double {
    // the lobes overlap only a little, so the notch between them survives the grid
    let c = max(0.075 - hypot(lu + 0.073, lv + 0.045), 0.075 - hypot(lu - 0.073, lv + 0.045))
    let tri = min((0.15 - lv) * 0.72 - abs(lu) * 0.7, lv + 0.04)
    return max(c, tri)
}

func mouthO(_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double {
    // pulses, but never below the height that still shows at 80x24
    return ellD(lu, lv, 0, 0, 0.08, max(0.06, 0.05 + 0.02 * sin(t * 2.0)))
}

/// The same "o", holding still: a pulse reads as jitter next to heart eyes.
func mouthStillO(_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double {
    return ellD(lu, lv, 0, 0, 0.08, 0.06)
}

/// An open mouth: a filled half ellipse, flat on top. Filled shapes hold up in motion.
func mouthD(_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double {
    return min(ellD(lu, lv, 0, -0.04, 0.1, 0.22), lv + 0.04)
}

func mouthSmile(_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double {
    // a nearly half-round arc, like the ^ eyes
    let d = 0.03 - abs(hypot(lu, lv + 0.035) - 0.095)
    return min(d, lv + 0.025)
}

func mouthSmallSmile(_ lu: Double, _ lv: Double, _ t: Double, _ row: Double) -> Double {
    // Asleep the ghost barely moves, so a stroke shorter than a row can sit between two rows
    // for good. Thicken it until the smile, 0.035 from the cut to the bottom of the arc,
    // is taller than a row.
    let d = max(0.028, row + SLEEP_SPARE - 0.035) - abs(hypot(lu, lv + 0.06) - 0.09)
    return min(d, lv + 0.005)
}

struct Face {
    let leftEye: Eye
    let rightEye: Eye
    let mouth: Mouth
    let blush: Double
}

let FACES: [Face] = [
    Face(leftEye: eyeOval, rightEye: eyeOval, mouth: mouthO, blush: 0.0),
    Face(leftEye: eyeHappy, rightEye: eyeHappy, mouth: mouthSmile, blush: 0.5),
    Face(leftEye: eyeGt, rightEye: eyeLt, mouth: mouthD, blush: 0.5),
    Face(leftEye: eyeHeart, rightEye: eyeHeart, mouth: mouthStillO, blush: 0.5),
]
let SLEEP_FACE = Face(leftEye: eyeClosed, rightEye: eyeClosed, mouth: mouthSmallSmile, blush: 0.0)

/// Local coordinates of a face feature painted on the head sphere at longitude phi.
/// Features squeeze as they turn away, which is what makes the head look round.
@inline(__always) func feature(_ u: Double, _ v: Double, _ phi: Double, _ fv: Double,
                               _ theta: Double) -> (Double, Double) {
    let a = phi + theta
    let squeeze = max(MIN_FEATURE_SQUEEZE, cos(a))
    return ((u - FACE_SPHERE_RADIUS * sin(a)) / squeeze / FACE_SCALE, (v - fv) / FACE_SCALE)
}

func face(_ u: Double, _ v: Double, _ t: Double, _ blink: Double, _ theta: Double,
          _ row: Double, _ f: Face) -> (holes: Double, pink: Double) {
    let l = feature(u, v, -EYES.longitude, EYES.v, theta)
    let r = feature(u, v, EYES.longitude, EYES.v, theta)
    let m = feature(u, v, 0.0, MOUTH_V, theta)
    let holes = FACE_SCALE * max(f.leftEye(l.0, l.1, blink, row), f.rightEye(r.0, r.1, blink, row),
                                 f.mouth(m.0, m.1, t, row))
    var pink = 0.0
    if f.blush > 0 {
        let c1 = feature(u, v, -BLUSH.longitude, BLUSH.v, theta)
        let c2 = feature(u, v, BLUSH.longitude, BLUSH.v, theta)
        let a1 = c1.0 / BLUSH.width, d1 = c1.1 / BLUSH.height
        let a2 = c2.0 / BLUSH.width, d2 = c2.1 / BLUSH.height
        pink = exp(-(a1 * a1 + d1 * d1)) + exp(-(a2 * a2 + d2 * d2))
    }
    return (holes, pink * f.blush)
}

/// Signed distance to the ghost silhouette. Positive = inside.
@inline(__always) func bodyD(_ u: Double, _ v: Double, _ t: Double, _ theta: Double) -> Double {
    let r = HEAD_RADIUS - HEAD_TURN_NARROWING * abs(sin(theta))
    if v < HEAD_CENTER_V {
        return r - hypot(u, v - HEAD_CENTER_V)
    }
    let ub = u + TAIL_LAG * sin(theta) * (v - HEAD_CENTER_V)
    let bottom = HEM.v + HEM.amplitude * sin(ub * HEM.waves - t * HEM.speed)
    return min(r - abs(ub), bottom - v)
}

/// Holes are nil this far outside the body: there is no face to cut out. `row` is the
/// height of one terminal row in v units.
func ghost(_ u: Double, _ v: Double, _ t: Double, _ p: Pose,
           _ row: Double) -> (body: Double, holes: Double?, pink: Double) {
    let body = bodyD(u, v, t, p.theta)
    if body < -FACE_REACH {
        return (body, nil, 0.0)
    }
    let a = face(u, v, t, p.blink, p.theta, row / FACE_SCALE, p.faceA)
    if p.mix > 0 {
        let b = face(u, v, t, p.blink, p.theta, row / FACE_SCALE, p.faceB)
        return (body, a.holes + (b.holes - a.holes) * p.mix, a.pink + (b.pink - a.pink) * p.mix)
    }
    return (body, a.holes, a.pink)
}

// MARK: - Pose

struct Pose {
    var theta: Double       // head turn
    var bob: Double
    var sway: Double
    var blink: Double       // eye openness, 1 = open
    var faceA: Face
    var faceB: Face
    var mix: Double         // 0 = faceA, 1 = faceB
}

/// Where the ghost is and what it looks like at time t; `asleepFor` is the time since
/// the timer ended, if it has.
func pose(_ t: Double, asleepFor ending: Double?) -> Pose {
    let bt = posmod(t, BLINK_PERIOD)
    let half = BLINK_LENGTH / 2
    let blink = bt < BLINK_LENGTH ? 1.0 - BLINK_DEPTH * max(0.0, 1.0 - abs(bt - half) / half) : 1.0
    // tanh flattens the sine: look one way, hold, turn, hold
    let theta = HEAD_TURN.angle * tanh(HEAD_TURN.snap * sin(t * HEAD_TURN.speed))
        / tanh(HEAD_TURN.snap)
    let i = Int(t / FACE_PERIOD)
    var p = Pose(theta: theta,
                 bob: BOB.amplitude * sin(t * BOB.speed),
                 sway: SWAY.amplitude * sin(t * SWAY.speed),
                 blink: blink,
                 faceA: FACES[i % FACES.count],
                 faceB: FACES[(i + 1) % FACES.count],
                 mix: smooth(FACE_PERIOD - FACE_MORPH, FACE_PERIOD, posmod(t, FACE_PERIOD)))
    var asleep = 0.0
    if let e = ending {
        asleep = smooth(0.0, FALL_ASLEEP, e)
        p.faceB = SLEEP_FACE
        p.mix = asleep
    }
    // falling asleep also turns the ghost to face the viewer and calms it down
    p.theta *= 1.0 - asleep
    p.bob *= 1.0 - SLEEP_BOB_DAMPING * asleep
    p.sway *= 1.0 - asleep
    return p
}

// MARK: - Output buffer helpers

@inline(__always) func appendInt(_ buf: inout [UInt8], _ n: Int) {
    let zero = UInt8(ascii: "0")
    if n >= 100 { buf.append(zero + UInt8(n / 100)) }
    if n >= 10 { buf.append(zero + UInt8((n / 10) % 10)) }
    buf.append(zero + UInt8(n % 10))
}

enum ColorMode: String {
    case full, palette256 = "256", mono
}

/// The nearest color in the xterm 256-color palette, from the cube or the gray ramp.
func xterm256(_ r: Int, _ g: Int, _ b: Int) -> Int {
    func nearestLevel(_ c: Int) -> Int {
        let levels = XTERM_CUBE_LEVELS
        return levels.indices.min { abs(levels[$0] - c) < abs(levels[$1] - c) }!
    }
    func distance(_ x: Int, _ y: Int, _ z: Int) -> Int {
        return (x - r) * (x - r) + (y - g) * (y - g) + (z - b) * (z - b)
    }
    let qr = nearestLevel(r), qg = nearestLevel(g), qb = nearestLevel(b)
    let cube = distance(XTERM_CUBE_LEVELS[qr], XTERM_CUBE_LEVELS[qg], XTERM_CUBE_LEVELS[qb])
    let avg = (r + g + b) / 3
    let gi = max(0, min(XTERM_GRAYS.count - 1,
                        (avg - XTERM_GRAYS.first + XTERM_GRAYS.step / 2) / XTERM_GRAYS.step))
    let gray = XTERM_GRAYS.first + gi * XTERM_GRAYS.step
    if distance(gray, gray, gray) < cube { return XTERM_GRAYS.start + gi }
    return XTERM_CUBE_START + 36 * qr + 6 * qg + qb
}

/// The key used to skip repeated color codes, or -1 for no color. In full color, dropping
/// the two low bits lets neighbouring cells share a code, which cuts the bytes per frame.
@inline(__always) func colorKey(_ r: Int, _ g: Int, _ b: Int, _ mode: ColorMode) -> Int {
    switch mode {
    case .full: return ((r & ~3) << 16) | ((g & ~3) << 8) | (b & ~3)
    case .palette256: return xterm256(r, g, b)
    case .mono: return -1
    }
}

@inline(__always) func appendColor(_ buf: inout [UInt8], _ key: Int, _ mode: ColorMode) {
    if mode == .palette256 {
        buf.append(contentsOf: PALETTE_PREFIX)
        appendInt(&buf, key); buf.append(UInt8(ascii: "m"))
        return
    }
    buf.append(contentsOf: TRUECOLOR_PREFIX)
    appendInt(&buf, (key >> 16) & 0xFF); buf.append(UInt8(ascii: ";"))
    appendInt(&buf, (key >> 8) & 0xFF); buf.append(UInt8(ascii: ";"))
    appendInt(&buf, key & 0xFF); buf.append(UInt8(ascii: "m"))
}

/// UTF-8 for the one- and two-byte characters boo draws.
@inline(__always) func appendScalar(_ buf: inout [UInt8], _ c: UInt32) {
    if c < 0x80 {
        buf.append(UInt8(c))
    } else {
        buf.append(UInt8(0xC0 | (c >> 6)))
        buf.append(UInt8(0x80 | (c & 0x3F)))
    }
}

@inline(__always) func clampByte(_ x: Double) -> Int {
    return Int(max(0.0, min(255.0, x)))
}

/// Writes all of `bytes`, but gives up once boo is quitting or suspending, unless `finish` is
/// set: the exit cleanup has to reach the terminal whole.
///
/// A terminal that stops reading must not keep boo from quitting. screenFd is non-blocking,
/// so write() never sleeps; boo waits only in poll(), which the signal handlers wake through
/// the wake pipe even if the signal came just before the wait.
func writeAll(_ bytes: [UInt8], finish: Bool = false) {
    bytes.withUnsafeBufferPointer { p in
        guard let base = p.baseAddress else { return }
        var off = 0
        var fds = [pollfd(fd: screenFd, events: Int16(POLLOUT), revents: 0),
                   pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0)]
        while off < p.count {
            if (quitFlag != 0 || suspendFlag != 0) && !finish { return }
            let n = write(screenFd, base + off, p.count - off)
            if n > 0 {
                off += n
            } else if n < 0 && errno == EAGAIN {
                _ = poll(&fds, finish ? 1 : 2, -1)
                if fds[1].revents != 0 { drainWakePipe() }
            } else if n < 0 && errno != EINTR {
                quitFlag = 1  // the terminal is gone; drawing for nobody would never end
                return
            }
        }
    }
}

func writeStr(_ s: String) { writeAll(Array(s.utf8)) }

// MARK: - Stars

struct Star { var x: Double; var y: Double; var speed: Double; var phase: Double }

func makeStars(_ cols: Int, _ rows: Int) -> [Star] {
    let n = max(MIN_STARS, cols * rows / CELLS_PER_STAR)
    return (0..<n).map { _ in
        Star(x: Double.random(in: 0..<1), y: Double.random(in: 0..<1),
             speed: Double.random(in: STAR_SPEED), phase: Double.random(in: 0...(2 * .pi)))
    }
}

// MARK: - Render one frame

func render(_ buf: inout [UInt8], _ cols: Int, _ rows: Int, _ t: Double, _ dt: Double,
            _ stars: inout [Star], _ status: String, _ ending: Double?, _ mode: ColorMode) {
    let h = rows - 1
    buf.append(contentsOf: HOME)

    if cols >= MIN_SCENE.cols && h >= MIN_SCENE.rows {
        var gh = max(GHOST_ROWS.min, min(h - GHOST_ROWS.margin, GHOST_ROWS.max))
        var gw = Int(Double(gh) * CELL_ASPECT)
        if gw > cols - GHOST_SIDE_MARGIN {
            gw = cols - GHOST_SIDE_MARGIN
            gh = max(GHOST_MIN_ROWS_NARROW, Int(Double(gw) / CELL_ASPECT))
        }
        let ox = (cols - gw) / 2, oy = (h - gh) / 2
        let dgw = Double(gw), dgh = Double(gh)
        let p = pose(t, asleepFor: ending)
        let sinTh = sin(p.theta)
        let aa = EDGE_SOFTNESS / dgw
        let cu = 2 * U_EXTENT / dgw, cv = 2 * V_EXTENT / dgh  // one cell in u / v units
        let sweepPos = posmod(t * SWEEP.speed, SWEEP.range) - SWEEP.range / 2

        var skyCh = [Int](repeating: 0, count: cols * h)
        var skyGray = [Int](repeating: 0, count: cols * h)
        for k in stars.indices {
            stars[k].x = posmod(stars[k].x - stars[k].speed * dt, 1.0)
            let tw = unitWave(t * STAR_TWINKLE_SPEED + stars[k].phase)
            let ci = min(STAR_CHARS.count - 1, Int(tw * Double(STAR_CHARS.count)))
            if ci != 0 {
                let sx = min(cols - 1, Int(stars[k].x * Double(cols)))
                let sy = min(h - 1, Int(stars[k].y * Double(h)))
                skyCh[sy * cols + sx] = ci
                skyGray[sy * cols + sx] = Int(STAR_GRAY.base + STAR_GRAY.range * tw)
            }
        }

        var zCh = [UInt8](repeating: 0, count: cols * h)
        var zGray = [Int](repeating: 0, count: cols * h)
        if let e = ending {
            for (j, zc) in Z_CHARS.enumerated() {
                var age = e - Z_DELAY - Double(j) * Z_STAGGER
                if age <= 0 { continue }
                age = posmod(age, Z_CYCLE)
                let hx = Double(ox) + ((Z_ANCHOR.u + p.sway) / U_EXTENT + 1) / 2 * dgw
                let hy = Double(oy) + (Z_ANCHOR.v + V_EXTENT + p.bob) / (2 * V_EXTENT) * dgh
                let zx = Int(hx + age * Z_DRIFT.cols + Double(j) * Z_STEP.cols)
                let zy = Int(hy - age * Z_DRIFT.rows - Double(j) * Z_STEP.rows)
                if zx >= 0 && zx < cols && zy >= 0 && zy < h {
                    let fade = max(0.0, 1.0 - age / Z_FADE)
                    zCh[zy * cols + zx] = zc
                    zGray[zy * cols + zx] = Int(Z_GRAY.base + Z_GRAY.range * fade)
                }
            }
        }

        for y in 0..<h {
            var last = -1
            let v = (Double(y - oy) / dgh) * (2 * V_EXTENT) - V_EXTENT - p.bob
            for x in 0..<cols {
                var key = -1
                var ch = SPACE
                var near = false
                if x >= ox - OUTLINE_SEARCH.cols && x <= ox + gw + OUTLINE_SEARCH.cols
                    && y >= oy - OUTLINE_SEARCH.rows && y <= oy + gh + OUTLINE_SEARCH.rows {
                    let u = (Double(x - ox) / dgw * 2 - 1) * U_EXTENT - p.sway
                    let g = ghost(u, v, t, p, cv)
                    var cov = smooth(-aa * 0.5, aa, g.body)
                    if let holes = g.holes {
                        cov *= 1.0 - smooth(-aa * 0.5, aa * HOLE_EDGE_SCALE, holes)
                    }
                    if cov > MIN_COVERAGE {
                        let shimmer = unitWave(SHIMMER.phase(u, v, t))
                        let sd = (u + v * SWEEP.slant) - sweepPos
                        let sweep = exp(-sd * sd * SWEEP.sharpness)
                        let side = 1.0 + LIGHT.turnShade * u * sinTh  // the far side is darker
                        let val = min(1.0, (LIGHT.base + LIGHT.shimmer * shimmer + LIGHT.sweep * sweep)
                                      * side) * cov
                        let ri = max(1, min(RAMP.count - 1, Int(val * Double(RAMP.count))))
                        ch = mode == .mono && g.pink > MONO_BLUSH.threshold
                            ? MONO_BLUSH.char : UInt32(RAMP[ri])
                        let hue = unitWave(HUE_SHIFT.phase(u, v, t))
                        let br = (BRIGHTNESS.base + BRIGHTNESS.gain * val)
                            * (EDGE_DIMMING.base + EDGE_DIMMING.gain * cov)
                        func channel(_ blue: Double, _ violet: Double, _ sweepTint: Double,
                                     _ blushTint: Double) -> Int {
                            let base = (blue + (violet - blue) * hue) * br
                            return clampByte(base + sweepTint * sweep * cov + blushTint * g.pink)
                        }
                        key = colorKey(
                            channel(BODY_BLUE.r, BODY_VIOLET.r, SWEEP_TINT.r, BLUSH_TINT.r),
                            channel(BODY_BLUE.g, BODY_VIOLET.g, SWEEP_TINT.g, BLUSH_TINT.g),
                            channel(BODY_BLUE.b, BODY_VIOLET.b, SWEEP_TINT.b, BLUSH_TINT.b), mode)
                    } else if g.body > -OUTLINE_REACH && g.body < -FACE_REACH {
                        // Measure the ring along the surface normal so it stays about one cell
                        // thick on curves as well as on straight edges.
                        let e = GRADIENT_STEP
                        let gu = bodyD(u + e, v, t, p.theta) - bodyD(u - e, v, t, p.theta)
                        let gv = bodyD(u, v + e, t, p.theta) - bodyD(u, v - e, t, p.theta)
                        var n = hypot(gu, gv)
                        if n == 0 { n = 1 }
                        let half = 0.5 * (abs(gu) / n * cu + abs(gv) / n * cv)
                        if abs(g.body + OUTLINE_GAP) < half {
                            let k = posmodInt(Int(OUTLINE_PATTERN.phase(u, v, t)), OUTLINE_CHARS.count)
                            let pulse = OUTLINE_PULSE_RANGE.base
                                + OUTLINE_PULSE_RANGE.depth * sin(OUTLINE_PULSE.phase(u, v, t))
                            ch = UInt32(OUTLINE_CHARS[k])
                            key = colorKey(Int(OUTLINE_BLUE.r * pulse), Int(OUTLINE_BLUE.g * pulse),
                                           Int(OUTLINE_BLUE.b * pulse), mode)
                        }
                    }
                    near = g.body > -OUTLINE_GAP - STAR_CLEARANCE
                }
                let idx = y * cols + x
                if zCh[idx] != 0 {
                    ch = UInt32(zCh[idx])
                    key = colorKey(zGray[idx], zGray[idx], 255, mode)
                } else if ch == SPACE && !near && skyCh[idx] != 0 {
                    ch = STAR_CHARS[skyCh[idx]]
                    let gray = skyGray[idx]
                    key = colorKey(gray, gray, min(255, gray + STAR_BLUE_TINT), mode)
                }
                if key >= 0 && key != last {
                    appendColor(&buf, key, mode)
                    last = key
                }
                appendScalar(&buf, ch)
            }
            buf.append(contentsOf: RESET_NEWLINE)
        }
    } else {
        for _ in 0..<max(0, h) { buf.append(UInt8(ascii: "\n")) }
    }

    let chars = Array(status)
    let pad = max(0, (cols - chars.count) / 2)
    var line = Array(repeating: Character(" "), count: pad) + chars
    if line.count > cols { line = Array(line.prefix(cols)) }
    if line.count < cols { line += Array(repeating: Character(" "), count: cols - line.count) }
    if mode != .mono { buf.append(contentsOf: STATUS_COLOR) }
    buf.append(contentsOf: Array(String(line).utf8))
    buf.append(contentsOf: Array(RESET.utf8))
}

// MARK: - CLI

/// Seconds for "90" (minutes), "45m", "2h", "1h30m", "30s"; units must go h, m, s.
/// Returns nil if it can't be read. Amounts too big for Int come back as Int.max, so the
/// caller rejects them as too long rather than as unreadable.
func parseDuration(_ raw: String) -> Int? {
    let s = raw.lowercased().trimmingCharacters(in: .whitespaces)
    func isDigit(_ c: Character) -> Bool { return c.isASCII && c.isNumber }
    func seconds(_ digits: String, _ unit: Int) -> Int {
        guard let n = Int(digits) else { return .max }  // digits only, so nil means overflow
        let (r, overflow) = n.multipliedReportingOverflow(by: unit)
        return overflow ? .max : r
    }
    if s.isEmpty { return nil }
    if s.allSatisfy(isDigit) { return seconds(s, 60) }
    let units: [Character: (order: Int, seconds: Int)] = ["h": (0, 3600), "m": (1, 60), "s": (2, 1)]
    var total = 0, num = "", lastUnit = -1
    for ch in s {
        if isDigit(ch) {
            num.append(ch)
        } else {
            guard !num.isEmpty, let unit = units[ch], unit.order > lastUnit else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(seconds(num, unit.seconds))
            total = overflow ? .max : sum
            lastUnit = unit.order
            num = ""
        }
    }
    if !num.isEmpty || lastUnit < 0 { return nil }
    return total
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("boo: \(message)\n".utf8))
    exit(1)
}

func clock(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
}

func termSize() -> (Int, Int) {
    var w = winsize()
    if ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0 && w.ws_col > 0 && w.ws_row > 0 {
        // every frame costs time and memory per cell; a huge window would freeze boo
        return (min(Int(w.ws_col), MAX_SCENE.cols), min(Int(w.ws_row), MAX_SCENE.rows))
    }
    return DEFAULT_TERM_SIZE
}

/// caffeinate watches our pid (-w), so it exits with boo even if boo crashes. There is no -t:
/// boo's timer stops it, and a second timer of caffeinate's own could run out first after
/// the Mac slept with the lid closed (boo's clock doesn't run during sleep).
/// Returns nil if it can't start; without it boo would keep nothing awake, so callers quit.
/// `stderr` is boo's own one: on screen fd 2 is a pipe that only gets shown when boo leaves.
func startCaffeinate(stderr: Int32 = STDERR_FILENO) -> Process? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CAFFEINATE_PATH)
    p.arguments = ["-dims", "-w", String(getpid())]
    p.standardError = FileHandle(fileDescriptor: stderr, closeOnDealloc: false)
    do { try p.run() } catch { return nil }
    return p
}

let CAFFEINATE_MISSING = "can't start \(CAFFEINATE_PATH), so there is nothing to keep your Mac awake"

// Set from signal handlers, so they have to be plain globals.
nonisolated(unsafe) var quitFlag: sig_atomic_t = 0
nonisolated(unsafe) var suspendFlag: sig_atomic_t = 0
// Both ends are non-blocking: a handler never waits, and draining stops when it is empty.
nonisolated(unsafe) var wakeRead: Int32 = -1
nonisolated(unsafe) var wakeWrite: Int32 = -1
// The terminal opened again for boo alone. O_NONBLOCK on stdout would be shared with the
// shell and stay set if boo were killed; on this one it is boo's own. stdout if that fails
// (say the tty belongs to another user); write() can block there, and a signal that comes
// just before it still waits until the terminal reads again.
nonisolated(unsafe) var screenFd: Int32 = STDOUT_FILENO

func wakeUp() {
    let saved = errno  // the interrupted code may be about to read errno
    var byte: UInt8 = 0
    _ = write(wakeWrite, &byte, 1)
    errno = saved
}
func drainWakePipe() {
    var chunk = [UInt8](repeating: 0, count: 64)
    while read(wakeRead, &chunk, chunk.count) > 0 {}
}
func onSignal(_ sig: Int32) { quitFlag = 1; wakeUp() }
func onSuspend(_ sig: Int32) { suspendFlag = 1; wakeUp() }

// MARK: - Keys

/// Appends whatever stdin has within `waitMs`. Returns false once stdin is closed.
func readAvailable(_ bytes: inout [UInt8], waitMs: Int32) -> Bool {
    var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    if poll(&pfd, 1, waitMs) <= 0 { return true }
    var chunk = [UInt8](repeating: 0, count: INPUT_CHUNK)
    let n = read(STDIN_FILENO, &chunk, chunk.count)
    if n > 0 {
        bytes += chunk[0..<n]
        return true
    }
    return n < 0 && (errno == EINTR || errno == EAGAIN)
}

/// Index just past the escape sequence starting at bytes[i], or nil if it is cut off.
func escapeSequenceEnd(_ bytes: [UInt8], _ i: Int) -> Int? {
    let j = i + 1
    guard j < bytes.count else { return nil }
    switch bytes[j] {
    case UInt8(ascii: "["):  // CSI: arrows, function keys, mouse; ends with a byte in @...~
        guard let end = bytes[(j + 1)...].firstIndex(where: { (0x40...0x7E).contains($0) }) else {
            return nil
        }
        return end + 1
    case UInt8(ascii: "O"):  // SS3: arrows and F1-F4 in application mode
        return j + 2 <= bytes.count ? j + 2 : nil
    default:                 // Alt+key
        return j + 1
    }
}

/// True if the user asked to quit: q, Esc on its own, or stdin closed. Escape sequences
/// are skipped whole, so arrows and Alt+q don't quit.
func quitRequested() -> Bool {
    var bytes = [UInt8]()
    guard readAvailable(&bytes, waitMs: 0) else { return true }
    var i = 0
    while i < bytes.count {
        guard bytes[i] == ESC_BYTE else {
            if QUIT_KEYS.contains(bytes[i]) { return true }
            i += 1
            continue
        }
        if i + 1 < bytes.count && bytes[i + 1] == ESC_BYTE {
            // ESC ESC [ or ESC ESC O is Alt+arrow from terminals that send Alt as an Esc
            // prefix; any other ESC ESC is Esc pressed twice
            if i + 2 == bytes.count {
                guard readAvailable(&bytes, waitMs: ESC_WAIT_MS) else { return true }
            }
            guard i + 2 < bytes.count,
                  bytes[i + 2] == UInt8(ascii: "[") || bytes[i + 2] == UInt8(ascii: "O") else {
                return true
            }
            i += 1
            continue
        }
        var end = escapeSequenceEnd(bytes, i)
        if end == nil {
            // terminals may send a sequence in pieces; only silence means a lone Esc
            guard readAvailable(&bytes, waitMs: ESC_WAIT_MS) else { return true }
            end = escapeSequenceEnd(bytes, i)
        }
        guard let e = end else { return i + 1 == bytes.count }
        i = e
    }
    return false
}

// MARK: - Main

/// Follows https://no-color.org: NO_COLOR wins over everything but the --color flag.
func detectColorMode(_ env: [String: String]) -> ColorMode {
    if let noColor = env["NO_COLOR"], !noColor.isEmpty { return .mono }
    if let ct = env["COLORTERM"]?.lowercased(), ct == "truecolor" || ct == "24bit" { return .full }
    return .palette256
}

var durationArg: String? = nil
var chosenMode: ColorMode? = nil
for arg in CommandLine.arguments.dropFirst() {
    switch arg {
    case "-h", "--help":
        print(USAGE)
        exit(0)
    case "-v", "--version":
        print("boo \(VERSION)")
        exit(0)
    case "--color":
        fail("--color needs a value after '=': --color=full, --color=256 or --color=mono")
    case _ where arg.hasPrefix("--color="):
        let value = String(arg.dropFirst("--color=".count))
        guard let m = ColorMode(rawValue: value) else {
            fail("unknown color mode '\(value)'; use --color=full, --color=256 or --color=mono")
        }
        chosenMode = m
    case _ where arg.hasPrefix("-"):
        fail("unknown option '\(arg)' (see boo --help)")
    default:
        if durationArg != nil { fail("expected one duration (see boo --help)") }
        durationArg = arg
    }
}
let colorMode = chosenMode ?? detectColorMode(ProcessInfo.processInfo.environment)

var duration: Int? = nil
if let arg = durationArg {
    guard let d = parseDuration(arg) else {
        fail("can't read duration '\(arg)' (try 90, 45m, 2h, 1h30m)")
    }
    if d == 0 { fail("duration '\(arg)' is zero (try 90, 45m, 2h, 1h30m)") }
    if d > MAX_DURATION {
        fail("'\(arg)' is longer than 7 days; to stay awake with no time limit, run boo without a timer")
    }
    duration = d
}

// Without a terminal there is no one to see the ghost or to press q, so boo would never stop.
if isatty(STDIN_FILENO) == 0 || isatty(STDOUT_FILENO) == 0 {
    fail("needs an interactive terminal; stdin and stdout must not be redirected")
}

if let name = ttyname(STDOUT_FILENO) {
    let fd = open(name, O_WRONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
    if fd >= 0 { screenFd = fd }
}
var wakePipe: [Int32] = [-1, -1]
if pipe(&wakePipe) != 0 { fail("can't create a pipe") }
for fd in wakePipe {
    _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
}
(wakeRead, wakeWrite) = (wakePipe[0], wakePipe[1])

guard var caffeinate = startCaffeinate() else { fail(CAFFEINATE_MISSING) }
var caffeinateDied = false

// signal() on macOS sets SA_RESTART, which would restart a blocked write() forever.
func handle(_ signals: [Int32], with handler: @escaping @convention(c) (Int32) -> Void) {
    var action = sigaction()
    action.__sigaction_u.__sa_handler = handler
    sigemptyset(&action.sa_mask)
    action.sa_flags = 0
    for sig in signals { sigaction(sig, &action, nil) }
}
handle([SIGINT, SIGQUIT, SIGTERM, SIGHUP], with: onSignal)
handle([SIGTSTP], with: onSuspend)

var oldTerm = termios()
tcgetattr(STDIN_FILENO, &oldTerm)
nonisolated(unsafe) var onScreen = false  // read by the crash handler, like quitFlag

// While boo is on screen, stderr goes into a pipe: what lands there, a Swift fatal error say,
// would go to the alternate screen and vanish with it. It is shown once boo leaves the screen.
let realStderr = dup(STDERR_FILENO)
var errPipe: [Int32] = [-1, -1]
let catchesStderr = realStderr >= 0 && pipe(&errPipe) == 0
let (errRead, errWrite) = (errPipe[0], errPipe[1])
let errChunk = UnsafeMutableRawPointer.allocate(byteCount: 4096, alignment: 1)
if catchesStderr {
    for fd in [errRead, errWrite] {  // a full pipe drops the rest instead of blocking the writer
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }
    for fd in [errRead, errWrite, realStderr] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
}

/// Puts stderr back and shows what was written to it on screen. Only plain system calls and
/// memory allocated up front: the crash handler calls it too.
func releaseStderr() {
    guard catchesStderr else { return }
    dup2(realStderr, STDERR_FILENO)
    while true {
        let n = read(errRead, errChunk, 4096)
        if n <= 0 { break }
        _ = write(STDERR_FILENO, errChunk, n)
    }
}

// A crash would leave the terminal raw and on the alternate screen. The handler may only make
// plain system calls, so what it needs is copied into raw memory up front.
let crashTerm = UnsafeMutablePointer<termios>.allocate(capacity: 1)
crashTerm.initialize(to: oldTerm)
let crashScreen = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: EXIT_SCREEN.count)
_ = crashScreen.initialize(from: EXIT_SCREEN)
var crashAction = sigaction()
crashAction.__sigaction_u.__sa_handler = { sig in
    // Off screen (suspended, or already cleaned up) the terminal is the shell's: leave it be.
    // Touching it from the background would also stop boo on SIGTTOU instead of crashing.
    if onScreen {
        tcflush(STDOUT_FILENO, TCOFLUSH)
        _ = write(STDOUT_FILENO, crashScreen.baseAddress, crashScreen.count)
        tcsetattr(STDIN_FILENO, TCSANOW, crashTerm)
        releaseStderr()
    }
    // SA_RESETHAND doesn't cover SIGILL and SIGTRAP, so put the default back by hand
    signal(sig, SIG_DFL)
    raise(sig)  // delivered on return, so boo still crashes with the original signal
}
sigemptyset(&crashAction.sa_mask)
// A stack overflow has no stack left to run the handler on, so it gets one of its own.
var crashStack = stack_t()
crashStack.ss_size = Int(SIGSTKSZ)
crashStack.ss_sp = UnsafeMutableRawPointer.allocate(byteCount: crashStack.ss_size, alignment: 16)
sigaltstack(&crashStack, nil)
crashAction.sa_flags = SA_ONSTACK
for sig in [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP] { sigaction(sig, &crashAction, nil) }

/// Raw input, alternate screen, title. Run again after a resume, since the shell may have
/// changed the terminal settings in the meantime.
func enterScreen() {
    // Resumed with `bg`, tcsetattr stops boo on SIGTTOU and fails with EINTR after `fg`.
    // Read the settings again then: the ones read in the background were the shell's.
    var rawTerm = termios()
    repeat {
        tcgetattr(STDIN_FILENO, &oldTerm)
        crashTerm.pointee = oldTerm
        rawTerm = oldTerm
        rawTerm.c_lflag &= ~tcflag_t(ICANON | ECHO)
        // Without IXON, Ctrl+S is just a key: it can't pause the output and freeze the ghost.
        rawTerm.c_iflag &= ~tcflag_t(IXON)
    } while tcsetattr(STDIN_FILENO, TCSADRAIN, &rawTerm) != 0 && errno == EINTR
    writeStr("\(PUSH_TITLE)\(ESC)]0;boo\u{07}")
    writeStr(ENTER_SCREEN)
    if catchesStderr { dup2(errWrite, STDERR_FILENO) }
    onScreen = true
}

func leaveScreen() {
    guard onScreen else { return }
    // If the terminal stopped reading, drop the unread frame so the cleanup fits in the buffer.
    tcflush(STDOUT_FILENO, TCOFLUSH)
    tcsetattr(STDIN_FILENO, TCSANOW, &oldTerm)
    writeAll(EXIT_SCREEN, finish: true)
    releaseStderr()
    onScreen = false
}

enterScreen()

let pinfo = ProcessInfo.processInfo
let start = pinfo.systemUptime
var pausedFor = 0.0  // time spent suspended with Ctrl+Z; neither the timer nor the clock runs
var lastFrame = start
var nextFrame = start
var size = (0, 0)
var stars: [Star] = []
var timeUp: (at: Double, length: Int)? = nil  // set when the timer runs out
var buf = [UInt8]()
buf.reserveCapacity(FRAME_BUFFER_CAPACITY)

/// Ctrl+Z: hand the terminal back and let the Mac sleep while boo is stopped. After fg, boo
/// takes the terminal again first, so a boo resumed with bg stops right there (SIGTTOU)
/// instead of keeping the Mac awake from the background.
func suspend() {
    suspendFlag = 0
    let stoppedAt = pinfo.systemUptime
    let wasAwake = timeUp == nil
    if caffeinate.isRunning {
        caffeinate.terminate()
        caffeinate.waitUntilExit()
    }
    leaveScreen()
    signal(SIGTSTP, SIG_DFL)
    raise(SIGTSTP)  // boo stops here until fg
    handle([SIGTSTP], with: onSuspend)
    if quitFlag != 0 { return }  // killed while stopped; the terminal is already restored
    enterScreen()
    size = (0, 0)  // redraw everything
    let paused = pinfo.systemUptime - stoppedAt
    pausedFor += paused
    lastFrame += paused
    if wasAwake {
        guard let c = startCaffeinate(stderr: catchesStderr ? realStderr : STDERR_FILENO) else {
            leaveScreen()
            fail(CAFFEINATE_MISSING)
        }
        caffeinate = c
    }
}

while quitFlag == 0 {
    if suspendFlag != 0 {
        suspend()
        continue
    }
    let now = pinfo.systemUptime
    let t = now - start - pausedFor
    let dt = now - lastFrame
    lastFrame = now

    if timeUp == nil && !caffeinate.isRunning {
        caffeinateDied = true
        break
    }
    if let d = duration, t >= Double(d), timeUp == nil {
        timeUp = (t, d)
        // time's up: let the Mac sleep, but keep the ghost on screen until q
        if caffeinate.isRunning { caffeinate.terminate() }
    }
    let ending: Double? = timeUp.map { t - $0.at }

    if quitRequested() { break }

    let cur = termSize()
    if cur != size {
        size = cur
        stars = makeStars(cur.0, cur.1)
        writeStr(CLEAR)
    }

    var status: String
    if let up = timeUp {
        status = "caffeinate off  ·  sleep allowed  ·  was awake \(clock(Double(up.length)))  ·  q to quit"
    } else {
        status = "caffeinate on  ·  \(clock(t))"
        if let d = duration { status += "  ·  left \(clock(Double(d) - t))" }
        status += "  ·  q to stop"
    }

    buf.removeAll(keepingCapacity: true)
    buf.append(contentsOf: SYNC_BEGIN)
    render(&buf, size.0, size.1, t, dt, &stars, status, ending, colorMode)
    buf.append(contentsOf: SYNC_END)
    writeAll(buf)

    // Pace by deadline: usleep oversleeps by a few ms, and counting each pause from the end
    // of the frame added that up to about 50 FPS instead of 60.
    let period = 1.0 / (ending == nil ? FPS : SLEEP_FPS)
    nextFrame += period
    let done = pinfo.systemUptime
    if nextFrame > done {
        usleep(useconds_t((nextFrame - done) * 1_000_000))
    } else if nextFrame < done - period {
        nextFrame = done  // far behind (a slow frame, a resume): don't rush to catch up
    }
}

if caffeinate.isRunning { caffeinate.terminate() }
leaveScreen()
let awakeFor = timeUp.map { Double($0.length) } ?? pinfo.systemUptime - start - pausedFor
if caffeinateDied {
    fail("caffeinate stopped on its own after \(clock(awakeFor)); your Mac can sleep again")
}
print("boo: kept awake for \(clock(awakeFor)) — sleep is allowed again")

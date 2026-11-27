// boo — a tiny ghost that keeps your Mac awake (caffeinate) while it floats in the terminal.
//
// build:  swiftc -O -swift-version 5 boo.swift -o boo
//
// usage:
//   boo              stay awake until you press q / Ctrl+C
//   boo 90           stay awake for 90 minutes
//   boo 2h           also: 45m, 1h30m, 30s

import Foundation

let VERSION = "0.1.0"

let USAGE = """
boo — a tiny ghost that keeps your Mac awake (caffeinate) while it floats in the terminal.

usage:
  boo              stay awake until you press q / Ctrl+C
  boo 90           stay awake for 90 minutes
  boo 2h           also: 45m, 1h30m, 30s
  boo --version    print the version
"""

// MARK: - Config

let RAMP: [UInt8] = Array(" .:-=+*o#%&@$".utf8)
let OUTLINE_CHARS: [UInt8] = Array("+=*x+=+*".utf8)
let STAR_CHARS: [UInt32] = [0x20, 0x2E, 0xB7, 0x2B, 0x2A]  // " " "." "·" "+" "*"
let FPS = 60.0
let SLEEP_FPS = 20.0       // sleeping ghost: save battery
let FACE_SCALE = 1.3
let OUTLINE_GAP = 0.15     // distance from body to the outline ring
let ENDING_LEN = 4.0       // seconds of "falling asleep" after the timer runs out
let PERIOD = 6.0           // seconds per expression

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

@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int {
    return Int((Double(a) / Double(b)).rounded(.down))
}

/// Approx. signed distance into an ellipse (positive = inside).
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

typealias Part = (Double, Double, Double) -> Double  // (lu, lv, blink-or-time)

func eyeOval(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {
    return ellD(lu, lv, 0, 0, 0.1, max(0.02, 0.15 * blink))
}

func eyeHappy(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {  // ^
    let d = 0.035 - abs(hypot(lu, lv - 0.08) - 0.12)
    return min(d, 0.02 - lv)
}

func eyeGt(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {  // >
    let d = min(segD(lu, lv, -0.09, -0.11, 0.09, 0.0), segD(lu, lv, -0.09, 0.11, 0.09, 0.0))
    return 0.035 - d
}

func eyeLt(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {  // <
    return eyeGt(-lu, lv, blink)
}

func eyeClosed(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {  // -
    return min(0.035 - abs(lv - 0.02), 0.16 - abs(lu))
}

func eyeHeart(_ lu: Double, _ lv: Double, _ blink: Double) -> Double {
    let c = max(0.08 - hypot(lu + 0.068, lv + 0.04), 0.08 - hypot(lu - 0.068, lv + 0.04))
    let tri = min((0.15 - lv) * 0.72 - abs(lu) * 0.7, lv + 0.04)
    return max(c, tri)
}

func mouthO(_ lu: Double, _ lv: Double, _ t: Double) -> Double {
    return ellD(lu, lv, 0, 0, 0.08, 0.05 + 0.02 * sin(t * 2.0))
}

func mouthSmile(_ lu: Double, _ lv: Double, _ t: Double) -> Double {
    let d = 0.03 - abs(hypot(lu, lv + 0.1) - 0.13)
    return min(d, lv + 0.01)
}

func mouthSmallSmile(_ lu: Double, _ lv: Double, _ t: Double) -> Double {
    let d = 0.028 - abs(hypot(lu, lv + 0.06) - 0.09)
    return min(d, lv + 0.005)
}

struct Face {
    let el: Part
    let er: Part
    let mouth: Part
    let blush: Double
    let front: Bool  // look straight at the viewer and hold still
}

let FACES: [Face] = [
    Face(el: eyeOval, er: eyeOval, mouth: mouthO, blush: 0.0, front: false),       // neutral
    Face(el: eyeHappy, er: eyeHappy, mouth: mouthSmile, blush: 0.5, front: false), // ^ ^
    Face(el: eyeGt, er: eyeLt, mouth: mouthSmile, blush: 0.5, front: false),       // > <
    Face(el: eyeHeart, er: eyeHeart, mouth: mouthSmile, blush: 0.5, front: false), // hearts
]
let SLEEP_FACE = Face(el: eyeClosed, er: eyeClosed, mouth: mouthSmallSmile, blush: 0.0, front: true)

/// Local coords of a face feature painted on the head 'sphere' at longitude phi.
@inline(__always) func feat(_ u: Double, _ v: Double, _ phi: Double, _ ey: Double,
                            _ theta: Double) -> (Double, Double) {
    let a = phi + theta
    let sx = max(0.22, cos(a))
    return ((u - 0.8 * sin(a)) / sx / FACE_SCALE, (v - ey) / FACE_SCALE)
}

func face(_ u: Double, _ v: Double, _ t: Double, _ blink: Double, _ theta: Double,
          _ f: Face) -> (holes: Double, pink: Double) {
    let l = feat(u, v, -0.42, -0.24, theta)
    let r = feat(u, v, 0.42, -0.24, theta)
    let m = feat(u, v, 0.0, 0.2, theta)
    let holes = FACE_SCALE * max(f.el(l.0, l.1, blink), f.er(r.0, r.1, blink), f.mouth(m.0, m.1, t))
    var b = 0.0
    if f.blush > 0 {
        let c1 = feat(u, v, -0.66, 0.0, theta), c2 = feat(u, v, 0.66, 0.0, theta)
        let a1 = c1.0 / 0.12, d1 = c1.1 / 0.06, a2 = c2.0 / 0.12, d2 = c2.1 / 0.06
        b = exp(-(a1 * a1 + d1 * d1)) + exp(-(a2 * a2 + d2 * d2))
    }
    return (holes, b * f.blush)
}

/// Signed distance to the ghost silhouette. Positive = inside.
@inline(__always) func bodyD(_ u: Double, _ v: Double, _ t: Double, _ theta: Double) -> Double {
    let r = 0.78 - 0.04 * abs(sin(theta)), cy = -0.15
    if v < cy {
        return r - hypot(u, v - cy)
    }
    let ub = u + 0.08 * sin(theta) * (v - cy)  // tail lags behind the turn
    let bottom = 0.93 + 0.12 * sin(ub * 8.0 - t * 4.0)
    return min(r - abs(ub), bottom - v)
}

func ghost(_ u: Double, _ v: Double, _ t: Double, _ blink: Double, _ theta: Double,
           _ fa: Face, _ fb: Face, _ mix: Double) -> (body: Double, holes: Double, pink: Double) {
    let body = bodyD(u, v, t, theta)
    if body < -0.05 {
        return (body, -1.0, 0.0)
    }
    let a = face(u, v, t, blink, theta, fa)
    if mix > 0 {
        let b = face(u, v, t, blink, theta, fb)
        return (body, a.holes + (b.holes - a.holes) * mix, a.pink + (b.pink - a.pink) * mix)
    }
    return (body, a.holes, a.pink)
}

// MARK: - Output buffer helpers

@inline(__always) func appendInt(_ buf: inout [UInt8], _ n: Int) {
    if n >= 100 { buf.append(UInt8(48 + n / 100)) }
    if n >= 10 { buf.append(UInt8(48 + (n / 10) % 10)) }
    buf.append(UInt8(48 + n % 10))
}

/// Truecolor foreground; returns the packed key used to skip repeated codes.
@inline(__always) func colorKey(_ r: Int, _ g: Int, _ b: Int) -> Int {
    return ((r & ~3) << 16) | ((g & ~3) << 8) | (b & ~3)
}

@inline(__always) func appendColor(_ buf: inout [UInt8], _ key: Int) {
    buf.append(contentsOf: [0x1B, 0x5B, 0x33, 0x38, 0x3B, 0x32, 0x3B])  // ESC[38;2;
    appendInt(&buf, (key >> 16) & 0xFF); buf.append(0x3B)
    appendInt(&buf, (key >> 8) & 0xFF); buf.append(0x3B)
    appendInt(&buf, key & 0xFF); buf.append(0x6D)
}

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

func writeAll(_ bytes: [UInt8]) {
    bytes.withUnsafeBufferPointer { p in
        guard let base = p.baseAddress else { return }
        var off = 0
        while off < p.count {
            let n = write(STDOUT_FILENO, base + off, p.count - off)
            if n < 0 {
                if errno == EINTR { continue }
                return
            }
            off += n
        }
    }
}

func writeStr(_ s: String) { writeAll(Array(s.utf8)) }

// MARK: - Stars

struct Star { var x: Double; var y: Double; var speed: Double; var phase: Double }

func makeStars(_ cols: Int, _ rows: Int) -> [Star] {
    let n = max(8, cols * rows / 110)
    return (0..<n).map { _ in
        Star(x: Double.random(in: 0..<1), y: Double.random(in: 0..<1),
             speed: Double.random(in: 0.004...0.02), phase: Double.random(in: 0...6.3))
    }
}

// MARK: - Render one frame

func render(_ buf: inout [UInt8], _ cols: Int, _ rows: Int, _ t: Double, _ dt: Double,
            _ stars: inout [Star], _ status: String, _ ending: Double?) {
    let h = rows - 1
    buf.append(contentsOf: [0x1B, 0x5B, 0x48])  // ESC[H

    if cols >= 12 && h >= 8 {
        var gh = max(8, min(h - 6, 30))
        var gw = Int(Double(gh) * 2.1)
        if gw > cols - 2 {
            gw = cols - 2
            gh = max(4, Int(Double(gw) / 2.1))
        }
        let ox = floorDiv(cols - gw, 2), oy = floorDiv(h - gh, 2)
        let dgw = Double(gw), dgh = Double(gh)
        var bob = 0.07 * sin(t * 1.6)
        var sway = 0.05 * sin(t * 0.7)
        let bt = posmod(t, 4.3)  // smooth blink: close and open over ~0.2s
        let blink = bt < 0.2 ? 1.0 - 0.9 * max(0.0, 1.0 - abs(bt - 0.1) / 0.1) : 1.0
        let aa = 2.4 / dgw  // ~1 cell wide soft edge
        let cu = 2.1 / dgw, cv = 2.2 / dgh  // size of one cell in u / v units
        // head turn: look left, hold, look right, hold
        var theta = 0.4 * tanh(2.5 * sin(t * 0.33)) / tanh(2.5)
        // expressions: PERIOD seconds each, 0.5s morph
        let i = Int(t / PERIOD)
        let fa = FACES[i % FACES.count]
        var fb = FACES[(i + 1) % FACES.count]
        let tm = posmod(t, PERIOD)
        var mix = smooth(PERIOD - 0.5, PERIOD, tm)
        let turn = smooth(PERIOD - 1.2, PERIOD, tm)  // start turning before the morph
        var fw = (fa.front ? 1.0 : 0.0) * (1.0 - turn) + (fb.front ? 1.0 : 0.0) * turn
        if let e = ending {  // timer is over: close eyes, face front, fall asleep
            let k = smooth(0.0, 0.9, e)
            fb = SLEEP_FACE
            mix = k
            fw = max(fw, k)
        }
        theta *= 1.0 - fw
        let sinTh = sin(theta)
        bob *= 1.0 - 0.8 * fw
        sway *= 1.0 - fw
        let sweepPos = posmod(t * 0.7, 4.0) - 2.0

        // background stars
        var skyCh = [Int](repeating: 0, count: cols * h)
        var skyGray = [Int](repeating: 0, count: cols * h)
        for k in stars.indices {
            stars[k].x = posmod(stars[k].x - stars[k].speed * dt, 1.0)
            let tw = 0.5 + 0.5 * sin(t * 2.5 + stars[k].phase)
            let ci = min(4, Int(tw * 5))
            if ci != 0 {
                let sx = min(cols - 1, Int(stars[k].x * Double(cols)))
                let sy = min(h - 1, Int(stars[k].y * Double(h)))
                skyCh[sy * cols + sx] = ci
                skyGray[sy * cols + sx] = Int(60 + 120 * tw)
            }
        }

        // z z Z while sleeping
        var zCh = [UInt8](repeating: 0, count: cols * h)
        var zGray = [Int](repeating: 0, count: cols * h)
        if let e = ending {
            for (j, zc) in [UInt8(0x7A), 0x7A, 0x5A].enumerated() {
                var p = e - 1.0 - Double(j) * 0.6
                if p <= 0 { continue }
                p = posmod(p, 4.0)  // keep snoring: zzz repeat every 4s
                let hx = Double(ox) + ((0.85 + sway) / 1.05 + 1) / 2 * dgw  // top-right of the head
                let hy = Double(oy) + (-0.8 + 1.1 + bob) / 2.2 * dgh
                let zx = Int(hx + p * 4 + Double(j) * 3), zy = Int(hy - p * 1.0 - Double(j))
                if zx >= 0 && zx < cols && zy >= 0 && zy < h {
                    let fade = max(0.0, 1.0 - p / 3.0)
                    zCh[zy * cols + zx] = zc
                    zGray[zy * cols + zx] = Int(120 + 135 * fade)
                }
            }
        }

        for y in 0..<h {
            var last = -1
            let v = (Double(y - oy) / dgh) * 2.2 - 1.1 - bob
            for x in 0..<cols {
                var key = -1
                var ch: UInt32 = 0x20
                var near = false
                if x >= ox - 7 && x <= ox + gw + 7 && y >= oy - 4 && y <= oy + gh + 4 {
                    let u = (Double(x - ox) / dgw * 2 - 1) * 1.05 - sway
                    let g = ghost(u, v, t, blink, theta, fa, fb, mix)
                    let cov = smooth(-aa * 0.5, aa, g.body) * (1.0 - smooth(-aa * 0.5, aa * 0.8, g.holes))
                    if cov > 0.04 {
                        let shimmer = 0.5 + 0.5 * sin(u * 3.1 + v * 2.3 - t * 2.5)
                        let sd = (u + v * 0.6) - sweepPos
                        let sweep = exp(-sd * sd * 6)
                        let side = 1.0 + 0.3 * u * sinTh  // side turning away gets darker
                        let val = min(1.0, (0.64 + 0.18 * shimmer + 0.3 * sweep) * side) * cov
                        let ri = max(1, min(RAMP.count - 1, Int(val * Double(RAMP.count))))
                        ch = UInt32(RAMP[ri])
                        let cm = 0.5 + 0.5 * sin(v * 1.5 + u + t * 0.8)
                        let br = (0.55 + 0.45 * val) * (0.45 + 0.55 * cov)
                        let r = (90 + 110 * cm) * br + 60 * sweep * cov + 140 * g.pink
                        let gg = (140 - 20 * cm) * br + 80 * sweep * cov - 40 * g.pink
                        let b = 255 * br - 60 * g.pink
                        key = colorKey(clampByte(r), clampByte(gg), clampByte(b))
                    } else if g.body > -0.3 && g.body < -0.05 {
                        // outline ring ~1 cell thick, measured along the surface normal
                        let e = 0.01
                        let gu = bodyD(u + e, v, t, theta) - bodyD(u - e, v, t, theta)
                        let gv = bodyD(u, v + e, t, theta) - bodyD(u, v - e, t, theta)
                        var n = hypot(gu, gv)
                        if n == 0 { n = 1 }
                        let half = 0.5 * (abs(gu) / n * cu + abs(gv) / n * cv)
                        if abs(g.body + OUTLINE_GAP) < half {
                            let k = posmodInt(Int(u * 9 + v * 7 + t * 2), OUTLINE_CHARS.count)
                            let pulse = 0.85 + 0.15 * sin(u * 4 - v * 3 + t * 2)
                            ch = UInt32(OUTLINE_CHARS[k])
                            key = colorKey(Int(70 * pulse), Int(95 * pulse), Int(245 * pulse))
                        }
                    }
                    near = g.body > -OUTLINE_GAP - 0.08
                }
                let idx = y * cols + x
                if zCh[idx] != 0 {
                    ch = UInt32(zCh[idx])
                    key = colorKey(zGray[idx], zGray[idx], 255)
                } else if ch == 0x20 && !near && skyCh[idx] != 0 {
                    ch = STAR_CHARS[skyCh[idx]]
                    let gray = skyGray[idx]
                    key = colorKey(gray, gray, min(255, gray + 40))
                }
                if key >= 0 && key != last {
                    appendColor(&buf, key)
                    last = key
                }
                appendScalar(&buf, ch)
            }
            buf.append(contentsOf: [0x1B, 0x5B, 0x30, 0x6D, 0x0A])  // ESC[0m \n
        }
    } else {
        for _ in 0..<max(0, h) { buf.append(0x0A) }
    }

    // status line, centered
    let chars = Array(status)
    let pad = max(0, (cols - chars.count) / 2)
    var line = Array(repeating: Character(" "), count: pad) + chars
    if line.count > cols { line = Array(line.prefix(cols)) }
    if line.count < cols { line += Array(repeating: Character(" "), count: cols - line.count) }
    buf.append(contentsOf: Array("\u{1B}[38;5;244m".utf8))
    buf.append(contentsOf: Array(String(line).utf8))
    buf.append(contentsOf: Array("\u{1B}[0m".utf8))
}

// MARK: - CLI

func parseDuration(_ raw: String) -> Int? {
    let s = raw.lowercased().trimmingCharacters(in: .whitespaces)
    if s.isEmpty { return nil }
    if s.allSatisfy({ $0.isASCII && $0.isNumber }) { return Int(s).map { $0 * 60 } }
    let units: [Character: (Int, Int)] = ["h": (0, 3600), "m": (1, 60), "s": (2, 1)]
    var total = 0, num = "", lastUnit = -1
    for ch in s {
        if ch.isASCII && ch.isNumber {
            num.append(ch)
        } else {
            guard let n = Int(num), let unit = units[ch], unit.0 > lastUnit else { return nil }
            total += n * unit.1
            lastUnit = unit.0
            num = ""
        }
    }
    if !num.isEmpty || lastUnit < 0 { return nil }
    return total
}

func fmt(_ sec: Double) -> String {
    let s = max(0, Int(sec))
    return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
}

func termSize() -> (Int, Int) {
    var w = winsize()
    if ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0 && w.ws_col > 0 && w.ws_row > 0 {
        return (Int(w.ws_col), Int(w.ws_row))
    }
    return (80, 24)
}

nonisolated(unsafe) var quitFlag: sig_atomic_t = 0
func onSignal(_ sig: Int32) { quitFlag = 1 }

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
if let first = args.first, first == "-h" || first == "--help" {
    print(USAGE)
    exit(0)
}
if let first = args.first, first == "-v" || first == "--version" {
    print("boo \(VERSION)")
    exit(0)
}
var dur: Int? = nil
if let first = args.first {
    guard let d = parseDuration(first), d > 0 else {
        print("boo: can't read duration '\(first)' (try 90, 45m, 2h, 1h30m)")
        exit(1)
    }
    dur = d
}

// caffeinate is tied to our pid with -w, so it dies with us even if we crash
var caf: Process? = Process()
caf!.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
var cafArgs = ["-dims", "-w", String(ProcessInfo.processInfo.processIdentifier)]
if let d = dur { cafArgs += ["-t", String(d + Int(ENDING_LEN) + 5)] }
caf!.arguments = cafArgs
do { try caf!.run() } catch { caf = nil }  // not macOS: animation only

signal(SIGINT, onSignal)
signal(SIGTERM, onSignal)
signal(SIGHUP, onSignal)

var oldTerm = termios()
tcgetattr(STDIN_FILENO, &oldTerm)
var rawTerm = oldTerm
rawTerm.c_lflag &= ~tcflag_t(ICANON | ECHO)
tcsetattr(STDIN_FILENO, TCSADRAIN, &rawTerm)

writeStr("\u{1B}[22;0t\u{1B}]0;boo\u{07}")  // save old title, set new
writeStr("\u{1B}[?1049h\u{1B}[?25l\u{1B}[2J")

let pinfo = ProcessInfo.processInfo
let start = pinfo.systemUptime
var lastFrame = start
var size = (0, 0)
var stars: [Star] = []
var endT: Double? = nil
var buf = [UInt8]()
buf.reserveCapacity(1 << 20)

mainLoop: while quitFlag == 0 {
    let now = pinfo.systemUptime
    let t = now - start
    let dt = now - lastFrame
    lastFrame = now

    if endT == nil, let c = caf, !c.isRunning {
        break mainLoop  // caffeinate died on its own
    }
    if let d = dur, t >= Double(d), endT == nil {
        endT = t
        if let c = caf, c.isRunning { c.terminate() }  // time's up: let the Mac sleep, keep the ghost
    }
    let ending: Double? = endT.map { t - $0 }

    var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    if poll(&pfd, 1, 0) > 0 {
        var b: UInt8 = 0
        if read(STDIN_FILENO, &b, 1) == 1 && (b == 0x71 || b == 0x51 || b == 0x1B) {  // q Q Esc
            break mainLoop
        }
    }

    let cur = termSize()
    if cur != size {
        size = cur
        stars = makeStars(cur.0, cur.1)
        writeStr("\u{1B}[2J")
    }

    var status: String
    if ending != nil {
        status = "caffeinate off  ·  sleep allowed  ·  was awake \(fmt(Double(dur ?? 0)))  ·  q to quit"
    } else {
        status = "\(caf != nil ? "caffeinate on" : "caffeinate not found")  ·  \(fmt(t))"
        if let d = dur { status += "  ·  left \(fmt(Double(d) - t))" }
        status += "  ·  q to stop"
    }

    // ?2026 = synchronized output: terminal shows the frame only when complete
    buf.removeAll(keepingCapacity: true)
    buf.append(contentsOf: Array("\u{1B}[?2026h".utf8))
    render(&buf, size.0, size.1, t, dt, &stars, status, ending)
    buf.append(contentsOf: Array("\u{1B}[?2026l".utf8))
    writeAll(buf)

    let fps = ending == nil ? FPS : SLEEP_FPS
    let spent = pinfo.systemUptime - now
    if spent < 1.0 / fps {
        usleep(useconds_t((1.0 / fps - spent) * 1_000_000))
    }
}

tcsetattr(STDIN_FILENO, TCSADRAIN, &oldTerm)
writeStr("\u{1B}[0m\u{1B}[?25h\u{1B}[?1049l")
writeStr("\u{1B}]0;\u{07}\u{1B}[23;0t")  // clear ours, restore old title
if let c = caf, c.isRunning { c.terminate() }
let awakeFor = endT != nil ? Double(dur ?? 0) : pinfo.systemUptime - start
print("boo: kept awake for \(fmt(awakeFor)) — sleep is allowed again")


// Frame hash harness for tests/frames.py: appended to boo.swift cut off at "// MARK: - Main".
// Renders fixed-seed frames over many window sizes, moments and stages of falling asleep,
// and prints one FNV-1a hash of all the bytes per color mode.

var rng: UInt64 = 0x9E3779B97F4A7C15
func rnd() -> Double {
    rng = rng &* 6364136223846793005 &+ 1442695040888963407
    return Double(rng >> 11) / Double(1 << 53)
}
func fixedStars(_ cols: Int, _ rows: Int) -> [Star] {
    let n = max(MIN_STARS, cols * rows / CELLS_PER_STAR)
    return (0..<n).map { _ in
        Star(x: rnd(), y: rnd(), speed: 0.004 + 0.016 * rnd(), phase: rnd() * 2 * .pi)
    }
}

let sizes = [(1, 1), (11, 9), (12, 9), (13, 8), (20, 10), (40, 15), (80, 24), (100, 30),
             (133, 41), (200, 60), (300, 100), (500, 150)]
var times: [Double] = [0, 0.004, 0.1, 0.13, 2.15, 4.3, 4.35, 5.5, 5.6, 5.8, 5.95, 6.0, 11.75,
                       17.9, 23.99, 47.3, 100.3, 1234.5, 86399.9]
for k in 0..<120 { times.append(Double(k) / 60.0 * 7.0) }
let endings: [Double?] = [nil, 0.0, 0.3, 0.9, 1.2, 1.7, 2.6, 5.0, 30.0]
let statuses = ["caffeinate on  ·  00:01:02  ·  left 00:00:58  ·  q to stop",
                "caffeinate off  ·  sleep allowed  ·  was awake 00:00:20  ·  q to quit"]

for mode in [ColorMode.full, .palette256, .mono] {
    var h: UInt64 = 0xcbf29ce484222325
    var total = 0
    for (cols, rows) in sizes {
        var stars = fixedStars(cols, rows)
        for (ti, t) in times.enumerated() {
            for (ei, e) in endings.enumerated() where (ti + ei) % 3 == 0 || cols <= 100 {
                var buf = [UInt8]()
                render(&buf, cols, rows, t, 1.0 / 60.0, &stars, statuses[e == nil ? 0 : 1], e, mode)
                total += buf.count
                for b in buf { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            }
        }
    }
    print(mode.rawValue, String(h, radix: 16), total)
}

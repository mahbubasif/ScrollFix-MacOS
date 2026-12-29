// Run with ./test.sh

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}

/// Feeds (direction, time) ticks and returns the directions that got through.
func run(_ name: String, _ ticks: [(Int, Double)]) -> (out: [Int], blocked: Int) {
    var f = WheelFilter<Int>(strength: strengths.first { $0.name == name }!)
    var out: [Int] = []
    for (dir, t) in ticks { out += f.feed(dir, direction: dir, now: t) }
    return (out, f.blocked)
}

print("Glitches while scrolling down, one wrong tick in six")
for name in ["Normal", "Strong", "Maximum"] {
    for gap in [0.02, 0.06, 0.15, 0.3, 0.45, 0.7, 1.5, 5.0] {
        let ticks = (1...600).map { ($0 % 6 == 0 ? 1 : -1, Double($0) * gap) }
        let r = run(name, ticks)
        // The very last tick is a glitch that is still being held, hence 99.
        check(r.out == Array(repeating: -1, count: 500) && r.blocked == 99,
              "\(name), a tick every \(Int(gap * 1000)) ms: none leak, no good tick lost")
    }
}

print("Real reversals")
for s in strengths {
    let down = (0..<10).map { (-1, Double($0) * 0.05) }
    let quick = down + (0..<6).map { (1, 0.5 + Double($0) * 0.05) }
    check(run(s.name, quick).out == Array(repeating: -1, count: 10) + Array(repeating: 1, count: 6),
          "\(s.name): mid-scroll reversal keeps every tick")
    let slow = down + (0..<6).map { (1, 3 + Double($0) * 1.5) }
    let ups = run(s.name, slow).out.filter { $0 == 1 }.count
    check(ups == 6 - (s.confirmAfterPause - 1), "\(s.name): very slow reversal is never locked out")
}

print("Glide")
for fps in [60.0, 120.0] {
    for px in [90.0, -90.0, 50.4, 700.0] {
        var g = Glide(timeConstant: 0.1)
        g.add(px)
        var total = 0, frames = 0, wrongWay = false
        while g.isMoving && frames < 10_000 {
            let d = g.step(1 / fps)
            if Double(d) * px < 0 { wrongWay = true }
            total += d
            frames += 1
        }
        check(total == Int(px.rounded()) && !wrongWay && Double(frames) / fps < 1,
              "\(px) px at \(Int(fps)) Hz: lands on \(total) in \(Int(Double(frames) / fps * 1000)) ms")
    }
}
var g = Glide(timeConstant: 0.1)
g.add(-500)
_ = g.step(1 / 60)
g.add(90)
check(g.remaining == 90, "reversing drops what was left of the old glide")

print("Distance per tick")
check(glideDistance(points: 1, direction: -1, notch: 90) == -90, "a slow tick moves one full notch")
check(glideDistance(points: 65, direction: 1, notch: 90) == 180, "fast spinning goes further")

print(failures == 0 ? "\nAll passed" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)

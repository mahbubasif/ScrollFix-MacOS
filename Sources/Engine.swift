// Engine — the scroll logic, free of any macOS event plumbing so it can be tested (see Tests/).

import Foundation

// MARK: - Settings

struct Strength {
    let name: String
    let window: Double         // seconds; a reversal within this time of the last good tick is "mid-scroll"
    let confirm: Int           // consecutive opposite ticks that prove a reversal mid-scroll
    let confirmAfterPause: Int // same, once the wheel has been still for longer than `window`
}

let strengths: [Strength] = [
    Strength(name: "Light",   window: 0.150, confirm: 2, confirmAfterPause: 1),
    Strength(name: "Normal",  window: 0.250, confirm: 2, confirmAfterPause: 2),
    Strength(name: "Strong",  window: 0.400, confirm: 3, confirmAfterPause: 2),
    Strength(name: "Maximum", window: 0.650, confirm: 4, confirmAfterPause: 3),
]

// MARK: - Glitch filter

/// Holds back ticks that go against the current direction until enough of them agree.
///
/// The direction is remembered however long the wheel rests, so a glitch during slow reading is
/// caught just like one mid-scroll. A confirmed reversal gives the held ticks back, so nothing the
/// user scrolled is lost.
struct WheelFilter<Tick> {
    var strength: Strength
    private(set) var blocked = 0

    private var direction = 0
    private var lastAccepted = -Double.infinity
    private var held: [(tick: Tick, time: Double)] = []
    private var needed = 0

    /// Held ticks older than this still count as evidence, but are too old to replay.
    private let replayLimit = 1.0

    init(strength: Strength) { self.strength = strength }

    /// Returns the ticks to scroll now, oldest first. Empty means this one is being held.
    mutating func feed(_ tick: Tick, direction dir: Int, now: Double) -> [Tick] {
        if direction == 0 || dir == direction {
            blocked += held.count   // the wheel carried on as before: the held ticks were glitches
            held.removeAll()
            direction = dir
            lastAccepted = now
            return [tick]
        }

        if held.isEmpty {
            let paused = now - lastAccepted > strength.window
            needed = paused ? strength.confirmAfterPause : strength.confirm
        }
        held.append((tick, now))
        guard held.count >= needed else { return [] }

        let replay = held.filter { now - $0.time <= replayLimit }.map(\.tick)
        held.removeAll()
        direction = dir
        lastAccepted = now
        return replay
    }
}

// MARK: - Smooth scrolling

/// Turns wheel notches into a decelerating glide, measured in whole pixels.
struct Glide {
    /// Seconds for the remaining distance to shrink to about a third. Higher = longer glide.
    var timeConstant: Double

    /// Pixels per second below which the glide stops slowing down, so it ends instead of crawling.
    private let minSpeed = 60.0

    private(set) var remaining = 0.0
    private var fraction = 0.0

    var isMoving: Bool { remaining != 0 }

    init(timeConstant: Double) { self.timeConstant = timeConstant }

    mutating func add(_ pixels: Double) {
        if remaining * pixels < 0 { stop() }   // reversing: don't fight the old glide
        remaining += pixels
    }

    mutating func stop() {
        remaining = 0
        fraction = 0
    }

    /// Advances by `dt` seconds and returns the pixels to scroll in this frame.
    mutating func step(_ dt: Double) -> Int {
        guard isMoving else { return 0 }
        let eased = abs(remaining) * (1 - exp(-dt / timeConstant))
        let distance = min(abs(remaining), max(eased, minSpeed * dt))
        let move = remaining < 0 ? -distance : distance

        remaining -= move
        if abs(remaining) < 0.001 { remaining = 0 }
        fraction += move
        let whole = fraction.rounded(isMoving ? .towardZero : .toNearestOrAwayFromZero)
        fraction = isMoving ? fraction - whole : 0
        return Int(whole)
    }
}

/// Distance for one wheel tick. Slow ticks always move one full notch; faster spinning adds
/// macOS's own acceleration on top once it reports more than `knee` points.
func glideDistance(points: Double, direction: Int, notch: Double) -> Double {
    let knee = 32.5
    return Double(direction) * notch * max(1, abs(points) / knee)
}

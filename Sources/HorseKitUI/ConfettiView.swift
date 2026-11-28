import SwiftUI

/// A short burst after a purchase (`behavior.successAnimation: "confetti"`): pieces thrown up from
/// the bottom that tumble down and fade, drawn in one Canvas. Never shown under Reduce Motion.
struct ConfettiView: View {
    let colors: [Color]
    @State private var start = Date()

    private struct Piece { let x, vx, vy, spin, size: Double; let color: Int; let round: Bool }
    private let pieces: [Piece] = (0..<90).map { i in
        var g = SeededRandom(seed: UInt64(i + 1) &* 2_654_435_761)
        return Piece(x: g.next(0.1, 0.9), vx: g.next(-0.35, 0.35), vy: g.next(-1.5, -0.9), spin: g.next(-8, 8), size: g.next(6, 11), color: Int(g.next(0, 6)), round: g.next(0, 1) > 0.7)
    }

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSince(start)
                for p in pieces {
                    // Thrown up, pulled down by "gravity", in fractions of the screen per second.
                    let x = (p.x + p.vx * t) * size.width
                    let y = (1 + p.vy * t + 0.9 * t * t) * size.height
                    let fade = max(0, 1 - t / 1.6)
                    guard fade > 0, y < size.height + 20 else { continue }
                    var piece = ctx
                    piece.opacity = fade
                    piece.translateBy(x: x, y: y)
                    piece.rotate(by: .radians(p.spin * t))
                    let rect = CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.round ? p.size : p.size / 2)
                    piece.fill(p.round ? Path(ellipseIn: rect) : Path(rect), with: .color(colors[p.color % max(1, colors.count)]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = Date() }
    }
}

/// The same "random" confetti every time: a burst should look designed, not noisy.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9 : seed }
    mutating func next(_ lo: Double, _ hi: Double) -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return lo + Double(state % 10_000) / 10_000 * (hi - lo)
    }
}

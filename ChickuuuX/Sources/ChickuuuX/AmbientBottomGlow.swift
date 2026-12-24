import SwiftUI

/// Breathing purple glow in the CX logo colours. The bright centre drifts
/// smoothly right and left while the whole glow rises and falls.
struct AmbientBottomGlow: View {
    var isKeyboardOpen = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                // -1...1, one full centre > right > centre > left trip every 8 s
                let sway = sin(t * 2 * .pi / 8)
                // 0...1, one breath every 6 s
                let breath = reduceMotion ? 1 : 0.5 - 0.5 * cos(t * 2 * .pi / 6)

                // Much calmer while typing.
                let drift = isKeyboardOpen ? 0.07 : 0.32
                let rise = isKeyboardOpen ? 0.02 : 0.1
                let fade = isKeyboardOpen ? 0.07 : 0.25

                glow(centre: Float(0.5 + drift * sway))
                    .scaleEffect(x: 1, y: 1 - rise * (1 - breath), anchor: .bottom)
                    .opacity((isKeyboardOpen ? 0.5 : 1) * (1 - fade * (1 - breath)))
            }
            // Keyboard open: stay lit right down to the keyboard, then fade out
            // behind its rounded top corners, so there is no black band.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.75), location: 0.3),
                            .init(color: .black.opacity(0.25), location: 0.7),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: isKeyboardOpen ? 40 : 0)
                }
            }
            .padding(.bottom, isKeyboardOpen ? -32 : 0)
            // Only the container edges, so the glow rides up with the keyboard.
            .ignoresSafeArea(.container)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glow(centre: Float) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            MeshGradient(
                width: 3,
                height: 7,
                points: [0, 0.55, 0.66, 0.76, 0.85, 0.93, 1].flatMap { (y: Float) in
                    // The top and bottom rows stay put so the edges never move.
                    let x: Float = (y == 0 || y == 1) ? 0.5 : centre
                    return [SIMD2<Float>(0, y), SIMD2<Float>(x, y), SIMD2<Float>(1, y)]
                },
                // Left and right columns match, so neither side is heavier.
                colors: ([
                    ((0, 0, 0), (0, 0, 0)),
                    ((0, 0, 0), (0, 0, 0)),
                    ((0, 0, 0), (9, 6, 32)),
                    ((9, 6, 32), (56, 38, 132)),
                    ((45, 30, 105), (150, 118, 232)),
                    ((80, 58, 165), (197, 168, 245)),
                    ((56, 38, 132), (125, 98, 215)),
                ] as [((Double, Double, Double), (Double, Double, Double))]).flatMap { side, middle in
                    let edge = rgb(side.0, side.1, side.2)
                    return [edge, rgb(middle.0, middle.1, middle.2), edge]
                }
            )
        } else {
            RadialGradient(
                colors: [rgb(197, 168, 245), rgb(56, 38, 132), .clear],
                center: UnitPoint(x: CGFloat(centre), y: 1),
                startRadius: 0,
                endRadius: 380
            )
        }
    }

    private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}

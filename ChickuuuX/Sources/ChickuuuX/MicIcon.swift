import SwiftUI

/// Material "mic" symbol, converted from its SVG.
struct MicIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - (0)) * scale, y: rect.minY + (y - (0)) * scale)
        }

        var path = Path()
        path.move(to: p(9.88, 13.13))
        path.addQuadCurve(to: p(9, 11), control: p(9, 12.25))
        path.addLine(to: p(9, 5))
        path.addQuadCurve(to: p(9.88, 2.88), control: p(9, 3.75))
        path.addQuadCurve(to: p(12, 2), control: p(10.76, 2.01))
        path.addQuadCurve(to: p(14.13, 2.88), control: p(13.24, 1.99))
        path.addQuadCurve(to: p(15, 5), control: p(15.02, 3.77))
        path.addLine(to: p(15, 11))
        path.addQuadCurve(to: p(14.12, 13.13), control: p(15, 12.25))
        path.addQuadCurve(to: p(12, 14), control: p(13.24, 14.01))
        path.addQuadCurve(to: p(9.88, 13.13), control: p(10.76, 13.99))
        path.closeSubpath()
        path.move(to: p(12, 8))
        path.closeSubpath()
        path.move(to: p(11, 21))
        path.addLine(to: p(11, 17.93))
        path.addQuadCurve(to: p(6.7, 15.6), control: p(8.4, 17.58))
        path.addQuadCurve(to: p(5, 11), control: p(5, 13.62))
        path.addLine(to: p(7, 11))
        path.addQuadCurve(to: p(8.46, 14.54), control: p(7, 13.07))
        path.addQuadCurve(to: p(12, 16), control: p(9.92, 16.01))
        path.addQuadCurve(to: p(15.54, 14.54), control: p(14.08, 15.99))
        path.addQuadCurve(to: p(17, 11), control: p(17, 13.09))
        path.addLine(to: p(19, 11))
        path.addQuadCurve(to: p(17.3, 15.6), control: p(19, 13.63))
        path.addQuadCurve(to: p(13, 17.93), control: p(15.6, 17.57))
        path.addLine(to: p(13, 21))
        path.addLine(to: p(11, 21))
        path.closeSubpath()
        path.move(to: p(12.71, 11.71))
        path.addQuadCurve(to: p(13, 11), control: p(13, 11.43))
        path.addLine(to: p(13, 5))
        path.addQuadCurve(to: p(12.71, 4.29), control: p(13, 4.57))
        path.addQuadCurve(to: p(12, 4), control: p(12.42, 4.01))
        path.addQuadCurve(to: p(11.29, 4.29), control: p(11.58, 3.99))
        path.addQuadCurve(to: p(11, 5), control: p(11, 4.59))
        path.addLine(to: p(11, 11))
        path.addQuadCurve(to: p(11.29, 11.71), control: p(11, 11.42))
        path.addQuadCurve(to: p(12, 12), control: p(11.58, 12))
        path.addQuadCurve(to: p(12.71, 11.71), control: p(12.42, 12))
        path.closeSubpath()
        return path
    }
}

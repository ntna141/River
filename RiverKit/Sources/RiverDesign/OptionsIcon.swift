import SwiftUI

public struct OptionsIcon: View {
    private struct Outline: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: 7.2, y: 14.4))
            path.addLine(to: CGPoint(x: 5, y: 14.4))
            path.addArc(tangent1End: CGPoint(x: 1.6, y: 14.4), tangent2End: CGPoint(x: 1.6, y: 8), radius: 3.4)
            path.addArc(tangent1End: CGPoint(x: 1.6, y: 1.6), tangent2End: CGPoint(x: 8, y: 1.6), radius: 3.4)
            path.addArc(tangent1End: CGPoint(x: 14.4, y: 1.6), tangent2End: CGPoint(x: 14.4, y: 8), radius: 3.4)
            path.addLine(to: CGPoint(x: 14.4, y: 7.6))
            path.move(to: CGPoint(x: 5, y: 5.9))
            path.addLine(to: CGPoint(x: 11, y: 5.9))
            path.move(to: CGPoint(x: 9.8, y: 11.3))
            path.addLine(to: CGPoint(x: 12.3, y: 13.8))
            path.addLine(to: CGPoint(x: 14.8, y: 11.3))
            return path
                .applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
                .offsetBy(dx: rect.minX, dy: rect.minY)
        }
    }

    private let size: CGFloat

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        Outline()
            .stroke(style: StrokeStyle(lineWidth: size * 0.094, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

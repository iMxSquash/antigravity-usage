import SwiftUI

/// The Antigravity logo mark, traced from the one-color icon published on antigravity.google/press
/// (a single 180x180 path). Drawn as a Shape so it scales crisply and takes any fill, including a
/// template tint in the menu bar. Trademark of Google: kept for this personal app, not for distribution.
struct AntigravityMark: Shape {
    /// The path in the source SVG's coordinates.
    private static let sourcePath: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 144.248, y: 149.062))
        path.addCurve(to: CGPoint(x: 152.685, y: 140.625), control1: CGPoint(x: 151.748, y: 154.688), control2: CGPoint(x: 162.998, y: 150.938))
        path.addCurve(to: CGPoint(x: 89.8727, y: 28.125), control1: CGPoint(x: 121.748, y: 110.625), control2: CGPoint(x: 128.31, y: 28.125))
        path.addCurve(to: CGPoint(x: 27.0602, y: 140.625), control1: CGPoint(x: 51.4352, y: 28.125), control2: CGPoint(x: 57.9977, y: 110.625))
        path.addCurve(to: CGPoint(x: 35.4977, y: 149.062), control1: CGPoint(x: 15.8102, y: 151.875), control2: CGPoint(x: 27.9977, y: 154.688))
        path.addCurve(to: CGPoint(x: 89.8727, y: 94.6875), control1: CGPoint(x: 64.5602, y: 129.375), control2: CGPoint(x: 62.6852, y: 94.6875))
        path.addCurve(to: CGPoint(x: 144.248, y: 149.062), control1: CGPoint(x: 117.06, y: 94.6875), control2: CGPoint(x: 115.185, y: 129.375))
        path.closeSubpath()
        return path
    }()

    /// Measured on the curves themselves (not their control points), so the mark centers exactly.
    private static let sourceBounds = sourcePath.cgPath.boundingBoxOfPath

    func path(in rect: CGRect) -> Path {
        let bounds = Self.sourceBounds
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -bounds.midX, y: -bounds.midY)
        return Self.sourcePath.applying(transform)
    }
}

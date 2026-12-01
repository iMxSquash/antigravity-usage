// Renders the app icon (dark and light 1024 px masters) from the same geometry as the menu bar ring.
// Usage: swift scripts/make-icon.swift <output-dir>
// The Antigravity mark is a Google trademark: this icon is for a personal build only.
import AppKit
import SwiftUI

/// Apple's macOS icon grid: an 824 px rounded-square body centered on a 1024 px canvas.
enum Grid {
    static let canvas: CGFloat = 1024
    static let body: CGFloat = 824
    static let cornerRadius: CGFloat = 185.4
    /// Ring proportions copied from the approved symbol (radius 100, track 8, arc 24, mark 108 on 256).
    static let ringRadius: CGFloat = 300
    static let trackWidth: CGFloat = ringRadius * 0.08
    static let arcWidth: CGFloat = ringRadius * 0.24
    static let markWidth: CGFloat = ringRadius * 1.08
    /// Same optical lift as the symbol: the mark is wide at the bottom, so its center reads low.
    static let markLift: CGFloat = ringRadius * 0.04
    /// Two thirds remaining: reads as a gauge, not as full or empty.
    static let arcFraction: CGFloat = 2.0 / 3.0
}

struct Palette {
    let backgroundTop: Color
    let backgroundBottom: Color
    let track: Color
    let arcStart: Color
    let arcEnd: Color
    let mark: Color

    static let dark = Palette(
        backgroundTop: hex(0x2A2C33), backgroundBottom: hex(0x121317),
        track: .white.opacity(0.16), arcStart: hex(0x4285F4), arcEnd: hex(0x8AB4F8), mark: hex(0xF8F9FC)
    )
    static let light = Palette(
        backgroundTop: hex(0xFFFFFF), backgroundBottom: hex(0xE6EAF0),
        track: hex(0x121317).opacity(0.10), arcStart: hex(0x1A73E8), arcEnd: hex(0x4285F4), mark: hex(0x121317)
    )

    static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// The one-color Antigravity mark from antigravity.google/press, fitted to its exact bounds.
struct Mark: Shape {
    private static let bounds = CGRect(x: 22.5, y: 28.125, width: 134.334, height: 123.75)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 144.248, y: 149.062))
        path.addCurve(to: CGPoint(x: 152.685, y: 140.625), control1: CGPoint(x: 151.748, y: 154.688), control2: CGPoint(x: 162.998, y: 150.938))
        path.addCurve(to: CGPoint(x: 89.8727, y: 28.125), control1: CGPoint(x: 121.748, y: 110.625), control2: CGPoint(x: 128.31, y: 28.125))
        path.addCurve(to: CGPoint(x: 27.0602, y: 140.625), control1: CGPoint(x: 51.4352, y: 28.125), control2: CGPoint(x: 57.9977, y: 110.625))
        path.addCurve(to: CGPoint(x: 35.4977, y: 149.062), control1: CGPoint(x: 15.8102, y: 151.875), control2: CGPoint(x: 27.9977, y: 154.688))
        path.addCurve(to: CGPoint(x: 89.8727, y: 94.6875), control1: CGPoint(x: 64.5602, y: 129.375), control2: CGPoint(x: 62.6852, y: 94.6875))
        path.addCurve(to: CGPoint(x: 144.248, y: 149.062), control1: CGPoint(x: 117.06, y: 94.6875), control2: CGPoint(x: 115.185, y: 129.375))
        path.closeSubpath()
        let b = Self.bounds
        let scale = min(rect.width / b.width, rect.height / b.height)
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -b.midX, y: -b.midY)
        return path.applying(transform)
    }
}

struct AppIcon: View {
    let palette: Palette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Grid.cornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [palette.backgroundTop, palette.backgroundBottom], startPoint: .top, endPoint: .bottom))
                .frame(width: Grid.body, height: Grid.body)
            Circle()
                .stroke(palette.track, lineWidth: Grid.trackWidth)
                .frame(width: Grid.ringRadius * 2, height: Grid.ringRadius * 2)
            Circle()
                .trim(from: 0, to: Grid.arcFraction)
                .stroke(
                    AngularGradient(
                        colors: [palette.arcStart, palette.arcEnd],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * Grid.arcFraction)
                    ),
                    style: StrokeStyle(lineWidth: Grid.arcWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: Grid.ringRadius * 2, height: Grid.ringRadius * 2)
            Mark()
                .fill(palette.mark)
                .frame(width: Grid.markWidth, height: Grid.markWidth)
                .offset(y: -Grid.markLift)
        }
        .frame(width: Grid.canvas, height: Grid.canvas)
    }
}

@MainActor
func write(_ palette: Palette, to url: URL) throws {
    let renderer = ImageRenderer(content: AppIcon(palette: palette))
    renderer.scale = 1
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: url)
}

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try MainActor.assumeIsolated {
    try write(.dark, to: output.appending(path: "AppIcon-dark-1024.png"))
    try write(.light, to: output.appending(path: "AppIcon-light-1024.png"))
}
print("Wrote icons to \(output.path)")

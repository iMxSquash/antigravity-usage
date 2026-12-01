import AppKit
import OSLog
import SwiftUI

/// Menu bar icon: a ring whose arc is the remaining (or used) share of the headline limit, around the
/// Antigravity mark, with an optional tick showing how much of the window's time has elapsed.
struct QuotaRing: View {
    /// Matches the visual size of system menu bar extras (the bar is 22 pt tall).
    static let diameter: CGFloat = 18

    /// Remaining percent of the headline limit; nil while there is no data, which leaves the arc empty.
    let remainingPercent: Int?
    /// Fill the arc with the used share instead of the remaining one.
    let showsUsed: Bool
    /// Elapsed percent of the window's time, drawn as a tick across the ring; nil hides it.
    let elapsedPercent: Int?
    let arcColor: Color
    /// Track and mark color.
    let neutralColor: Color

    private static let lineWidth: CGFloat = 2
    /// The app icon's proportions: the track is a third of the arc's width, on the same center line.
    private static let trackWidth: CGFloat = lineWidth / 3
    /// Higher than before: a thin track at 30% vanishes at menu bar size.
    private static let trackOpacity = 0.5
    private static let markWidth: CGFloat = 9
    /// The mark is wide at the bottom and narrow at the top, so its geometric center reads low:
    /// lifting it half a point (one pixel at 2x, so it stays crisp) makes it look centered.
    private static let markOpticalLift: CGFloat = 0.5
    private static let fullPercent = 100.0
    /// Few, well separated dashes: at 18 pt more of them blur together once rasterized.
    private static let exhaustedDashCount = 8
    /// Share of each angular step covered by a dash's arc; the round caps add a line width on top.
    private static let exhaustedDashRatio = 0.2
    /// Circle paths start at 3 o'clock; the arc starts at 12.
    private static let arcStartAngle = Angle.degrees(-90)
    /// The tick runs from the outer edge inward, past the ring band, and stops short of the mark.
    private static let markerLength: CGFloat = 3
    private static let markerWidth: CGFloat = 1.5
    /// A transparent gap on each side of the tick, so it stays readable over an arc of the same color
    /// (the template image is all black).
    private static let markerGap: CGFloat = 1
    private static let markerGapWidth = markerWidth + 2 * markerGap
    private static let markerGapLength = lineWidth + markerGap

    var body: some View {
        ZStack {
            track
            if fraction > 0 {
                // Trimmed after the inset, so the stroke stays inside the 16 pt frame.
                Circle()
                    .inset(by: Self.lineWidth / 2)
                    .trim(from: 0, to: fraction)
                    .stroke(arcColor, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                    .rotationEffect(Self.arcStartAngle)
            }
            if let elapsedPercent {
                let elapsed = Double(elapsedPercent) / Self.fullPercent
                RingTick(fraction: elapsed, length: Self.markerGapLength)
                    .stroke(.black, lineWidth: Self.markerGapWidth)
                    .blendMode(.destinationOut)
                RingTick(fraction: elapsed, length: Self.markerLength)
                    .stroke(neutralColor, lineWidth: Self.markerWidth)
            }
            AntigravityMark()
                .fill(neutralColor)
                .frame(width: Self.markWidth, height: Self.markWidth)
                .offset(y: -Self.markOpticalLift)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        // Limits the tick's gap to this ring instead of whatever the image is drawn over.
        .compositingGroup()
    }

    /// An exhausted limit has an empty arc, like loading; the dashed track tells them apart without color.
    @ViewBuilder
    private var track: some View {
        if isExhausted {
            // Full opacity: in "Ring" style this dashed ring is the only visual sign of a reached
            // limit, and graphics need 3:1 contrast against the menu bar.
            DashedRing(count: Self.exhaustedDashCount, coverage: Self.exhaustedDashRatio, inset: Self.lineWidth / 2)
                .stroke(arcColor, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
        } else {
            // Inset by the arc's half width, not the track's, so both strokes share one center line.
            Circle()
                .inset(by: Self.lineWidth / 2)
                .stroke(neutralColor.opacity(Self.trackOpacity), lineWidth: Self.trackWidth)
        }
    }

    private var isExhausted: Bool {
        remainingPercent.map(QuotaLevel.init(remainingPercent:)) == .exhausted
    }

    /// Empty when exhausted in both modes: the dashed track alone tells a reached limit.
    private var fraction: Double {
        guard let remainingPercent, !isExhausted else { return 0 }
        let remaining = Double(remainingPercent) / Self.fullPercent
        return showsUsed ? 1 - remaining : remaining
    }
}

/// A radial line from the ring's outer edge toward the center, at a clockwise share of the turn from 12 o'clock.
private struct RingTick: Shape {
    let fraction: Double
    let length: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerRadius = min(rect.width, rect.height) / 2
        // Clockwise in SwiftUI's y-down space, like the arc.
        let angle = -Double.pi / 2 + 2 * Double.pi * fraction
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        var path = Path()
        path.move(to: CGPoint(x: center.x + outerRadius * direction.x, y: center.y + outerRadius * direction.y))
        let innerRadius = outerRadius - length
        path.addLine(to: CGPoint(x: center.x + innerRadius * direction.x, y: center.y + innerRadius * direction.y))
        return path
    }
}

/// Dashes drawn as separate arcs at exact, equal angles. A stroke dash pattern drifts along the
/// circumference and leaves a seam where the circle closes, which shows at menu bar size.
private struct DashedRing: Shape {
    let count: Int
    /// Share of each angular step covered by a dash.
    let coverage: Double
    /// Distance from the frame edge to the stroke's center line, so the stroke stays inside the frame.
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - inset
        let step = 2 * Double.pi / Double(count)
        let dashAngle = step * coverage
        // The first dash is centered on 12 o'clock, so the pattern is symmetric left and right.
        let firstStart = -Double.pi / 2 - dashAngle / 2
        var path = Path()
        for index in 0..<count {
            let start = firstStart + Double(index) * step
            // A short polyline instead of addArc: addArc picks its sweep direction from angle order and
            // flips in SwiftUI's y-down space, which drew one dash as a wedge.
            let points = (0...Self.pointsPerDash).map { point in
                let angle = start + dashAngle * Double(point) / Double(Self.pointsPerDash)
                return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            }
            path.addLines(points)
        }
        return path
    }

    /// Segments per dash: plenty for a curve this short to look round.
    private static let pointsPerDash = 6
}

/// Renders `QuotaRing` to an NSImage, because MenuBarExtra labels only display Text and Image reliably.
@MainActor
enum QuotaRingImage {
    /// The level, and so the color, derives from the percent, so these values alone identify an image.
    private struct Key: Hashable {
        let remainingPercent: Int?
        let showsUsed: Bool
        let elapsedPercent: Int?
        let isColored: Bool
    }

    private static var cache: [Key: NSImage] = [:]
    /// The elapsed tick moves over time, so the cache is bounded instead of growing for as long as the app runs.
    private static let cacheLimit = 256
    /// Retina menu bars are 2x; a 1x screen downsamples the same bitmap.
    private static let renderScale: CGFloat = 2
    private static let size = NSSize(width: QuotaRing.diameter, height: QuotaRing.diameter)
    private static let logger = Logger(subsystem: "dev.elwen.antigravity-usage", category: "QuotaRingImage")

    static func image(remainingPercent: Int?, showsUsed: Bool, elapsedPercent: Int?, isColored: Bool) -> NSImage {
        let key = Key(remainingPercent: remainingPercent, showsUsed: showsUsed, elapsedPercent: elapsedPercent, isColored: isColored)
        if let cached = cache[key] { return cached }
        let image = isColored ? coloredImage(key) : templateImage(key)
        if cache.count >= cacheLimit { cache.removeAll() }
        cache[key] = image
        return image
    }

    /// Drawn in black only: as a template, macOS tints it for light and dark menu bars like system icons.
    private static func templateImage(_ key: Key) -> NSImage {
        let image = render(ring(key, arcColor: .black, neutralColor: .black))
        image.isTemplate = true
        return image
    }

    /// Status colors rule out a template, and the menu bar's appearance can differ from the app's, so one
    /// bitmap is rendered per appearance and the menu bar picks one at draw time, like a dynamic NSColor.
    private static func coloredImage(_ key: Key) -> NSImage {
        let light = render(coloredRing(key, appearance: .aqua))
        let dark = render(coloredRing(key, appearance: .darkAqua))
        return appearanceAwareImage(light: light, dark: dark, size: size)
    }

    private static func coloredRing(_ key: Key, appearance: NSAppearance.Name) -> QuotaRing {
        ring(
            key,
            arcColor: resolve(statusColor(for: key.remainingPercent), in: appearance),
            neutralColor: resolve(Theme.primaryTextNS, in: appearance)
        )
    }

    private static func ring(_ key: Key, arcColor: Color, neutralColor: Color) -> QuotaRing {
        QuotaRing(
            remainingPercent: key.remainingPercent,
            showsUsed: key.showsUsed,
            elapsedPercent: key.elapsedPercent,
            arcColor: arcColor,
            neutralColor: neutralColor
        )
    }

    private static func statusColor(for remainingPercent: Int?) -> NSColor {
        switch remainingPercent.map(QuotaLevel.init(remainingPercent:)) {
        case .exhausted: Theme.statusExhaustedNS
        case .low: Theme.statusLowNS
        case .normal, nil: Theme.statusNormalNS
        }
    }

    /// Resolved by hand: ImageRenderer would resolve dynamic colors against the app's appearance, not the menu bar's.
    private static func resolve(_ color: NSColor, in appearanceName: NSAppearance.Name) -> Color {
        var cgColor = color.cgColor
        NSAppearance(named: appearanceName)?.performAsCurrentDrawingAppearance {
            cgColor = color.cgColor
        }
        return Color(cgColor: cgColor)
    }

    private static func render(_ ring: QuotaRing) -> NSImage {
        let renderer = ImageRenderer(content: ring)
        renderer.scale = renderScale
        guard let cgImage = renderer.cgImage else {
            logger.error("Could not render the menu bar ring")
            return NSImage(size: size)
        }
        return NSImage(cgImage: cgImage, size: size)
    }

    /// Nonisolated so the drawing handler is too: AppKit may draw images off the main thread.
    private nonisolated static func appearanceAwareImage(light: NSImage, dark: NSImage, size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (isDark ? dark : light).draw(in: rect)
            return true
        }
    }
}

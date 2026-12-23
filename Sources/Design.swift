import SwiftUI

/// The case is light or dark, the screen is always black. Orange means recording or active.
struct Palette {
    let body, key, keyEdge, ink, label, line: Color

    static let accent = Color(hex: 0xFF4B0A)
    static let screen = Color(hex: 0x0B0B0C)
    static let screenInk = Color(hex: 0xF3F1EA)
    static let screenLabel = Color(hex: 0x9A9892)
    static let screenDim = Color(hex: 0x2A2A2C)

    init(_ scheme: ColorScheme) {
        if scheme == .dark {
            body = Color(hex: 0x222224); key = Color(hex: 0x343437); keyEdge = Color(hex: 0x101011)
            ink = Color(hex: 0xEFEDE6); label = Color(hex: 0xA9A7A1); line = Color(hex: 0x3B3B3E)
        } else {
            body = Color(hex: 0xDEDDD8); key = Color(hex: 0xF4F3EF); keyEdge = Color(hex: 0xB3B1AA)
            ink = Color(hex: 0x161617); label = Color(hex: 0x575650); line = Color(hex: 0xC4C2BB)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    static let tiny = Font.system(size: 11, weight: .medium)
}

/// A key that really presses in: a flat face with a hard edge below it, no soft shadow.
struct KeyStyle<S: InsettableShape>: ButtonStyle {
    let shape: S
    var fill: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme)
        let travel: CGFloat = configuration.isPressed ? 2 : 0
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isEnabled ? 1 : 0.45)
            .background(shape.fill(fill ?? palette.key))
            .offset(y: travel)
            .background(shape.fill(palette.keyEdge).offset(y: 3))
            .contentShape(shape)
    }
}

/// Time as thin line segments. Unlit segments stay faintly visible, like on a real display.
struct SegmentClock: View {
    let seconds: Int
    let isLit: Bool

    //  0 top, 1 top right, 2 bottom right, 3 bottom, 4 bottom left, 5 top left, 6 middle
    private static let digits: [Set<Int>] = [
        [0, 1, 2, 3, 4, 5], [1, 2], [0, 1, 6, 4, 3], [0, 1, 6, 2, 3], [5, 6, 1, 2],
        [0, 5, 6, 2, 3], [0, 5, 4, 3, 2, 6], [0, 1, 2], [0, 1, 2, 3, 4, 5, 6], [0, 1, 2, 3, 5, 6],
    ]

    var body: some View {
        Canvas { context, size in
            let values = [seconds / 36000 % 10, seconds / 3600 % 10, seconds / 600 % 6,
                          seconds / 60 % 10, seconds / 10 % 6, seconds % 10]
            let height = size.height - 4
            let width = height * 0.52, gap = height * 0.24, colon = height * 0.3
            var x = (size.width - (6 * width + 7 * gap + 2 * colon)) / 2
            let on = isLit ? Palette.screenInk : Palette.screenLabel
            let stroke = StrokeStyle(lineWidth: 2.5, lineCap: .round)

            for (index, value) in values.enumerated() {
                let left = x, right = x + width, top = 2.0, middle = 2 + height / 2, bottom = 2 + height
                let inset = 3.5
                let lines: [(CGPoint, CGPoint)] = [
                    (CGPoint(x: left + inset, y: top), CGPoint(x: right - inset, y: top)),
                    (CGPoint(x: right, y: top + inset), CGPoint(x: right, y: middle - inset)),
                    (CGPoint(x: right, y: middle + inset), CGPoint(x: right, y: bottom - inset)),
                    (CGPoint(x: left + inset, y: bottom), CGPoint(x: right - inset, y: bottom)),
                    (CGPoint(x: left, y: middle + inset), CGPoint(x: left, y: bottom - inset)),
                    (CGPoint(x: left, y: top + inset), CGPoint(x: left, y: middle - inset)),
                    (CGPoint(x: left + inset, y: middle), CGPoint(x: right - inset, y: middle)),
                ]
                for (segment, line) in lines.enumerated() {
                    var path = Path()
                    path.move(to: line.0)
                    path.addLine(to: line.1)
                    context.stroke(path, with: .color(Self.digits[value].contains(segment) ? on : Palette.screenDim),
                                   style: stroke)
                }
                x += width + gap
                if index == 1 || index == 3 {
                    for y in [0.32, 0.68] {
                        let dot = CGRect(x: x + colon / 2 - 2, y: 2 + height * y - 2, width: 4, height: 4)
                        context.fill(Path(ellipseIn: dot), with: .color(on))
                    }
                    x += colon + gap
                }
            }
        }
    }
}

/// Timeline with a dot that moves along. Click or drag to go to another moment.
struct Timeline: View {
    let position: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @GestureState private var dragged: Double?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let shown = dragged ?? position
        HStack(spacing: 10) {
            Text(Self.text(shown)).foregroundStyle(palette.ink)
            GeometryReader { proxy in
                let dot: CGFloat = dragged == nil ? 11 : 15
                let travel = max(proxy.size.width - 11, 1)
                let x = travel * (duration > 0 ? min(max(shown / duration, 0), 1) : 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.label.opacity(0.45)).frame(height: 2)
                    Capsule().fill(Palette.accent).frame(width: x + 5.5, height: 2)
                    Circle().fill(Palette.accent).frame(width: dot, height: dot).offset(x: x + 5.5 - dot / 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragged) { value, dragged, _ in dragged = time(at: value.location.x, travel) }
                    .onEnded { onSeek(time(at: $0.location.x, travel)) })
            }
            Text(Self.text(duration)).foregroundStyle(palette.label)
        }
        .font(.tiny.monospacedDigit())
        .accessibilityElement()
        .accessibilityLabel(L("Playback position"))
        .accessibilityValue(L("%@ of %@", Self.text(position), Self.text(duration)))
        .accessibilityAdjustableAction { onSeek(position + ($0 == .increment ? 5 : -5)) }
    }

    private func time(at x: CGFloat, _ travel: CGFloat) -> Double {
        min(max((x - 5.5) / travel, 0), 1) * duration
    }

    private static func text(_ seconds: Double) -> String {
        let total = Int(seconds)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The last nine seconds of sound as a ring. The needle goes round and the oldest samples fade.
/// The core is orange while recording and white during playback.
struct SoundRing: View {
    enum Mode { case still, recording, playing }

    let trace: [Double]
    let sweep: Int
    let mode: Mode
    private var isMoving: Bool { mode != .still }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) / 2
            let base = outer * 0.6
            let count = trace.count
            let head = (sweep - 1 + count) % count

            for index in 0..<count {
                let angle = Double(index) / Double(count) * 2 * .pi - .pi / 2
                let level = trace[index]
                let age = isMoving ? Double((head - index + count) % count) / Double(count) : 0.25
                let direction = CGPoint(x: cos(angle), y: sin(angle))
                func point(_ radius: Double) -> CGPoint {
                    CGPoint(x: center.x + direction.x * radius, y: center.y + direction.y * radius)
                }
                // Swing outwards and, shorter, inwards.
                let swing = level * level * (outer - base)
                var path = Path()
                path.move(to: point(base - swing * 0.45 - 1))
                path.addLine(to: point(base + swing + 1))
                let isHot = isMoving && sweep > 0 && age < 0.05
                let color = isHot ? Palette.accent
                    : level == 0 ? Palette.screenDim : Palette.screenInk.opacity(1 - age * 0.75)
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }

            let radius = isMoving ? 9.0 + (sweep > 0 ? trace[head] : 0) * 14 : 9
            let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                              width: radius * 2, height: radius * 2))
            if isMoving {
                context.fill(disc, with: .color(mode == .recording ? Palette.accent : Palette.screenInk))
            } else {
                context.stroke(disc, with: .color(Palette.screenLabel), lineWidth: 1.6)
            }
        }
    }
}

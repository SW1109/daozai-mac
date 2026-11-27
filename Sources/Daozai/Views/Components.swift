import SwiftUI
import AppKit

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.ink.opacity(0.12)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(Color.ink.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// 收起时右侧翅膀里的律动条。暂停时停住，不占用刷新。
struct EqualizerBars: View {
    var playing: Bool
    var color: Color = Color.ink

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    let speed = 5.0 + Double(index) * 1.3
                    let level = playing ? 0.35 + 0.65 * abs(sin(t * speed + Double(index))) : 0.25
                    Capsule()
                        .fill(color.opacity(0.9))
                        .frame(width: 2.5, height: max(3, 14 * level))
                }
            }
            .frame(height: 14)
        }
    }
}

struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: size + 16, height: size + 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressHighlightStyle())
    }
}

/// 按下时浮出圆形底色并轻微缩小。由 ButtonStyle 提供按压状态，不需要 @State。
struct PressHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(Color.ink.opacity(configuration.isPressed ? 0.18 : 0)))
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct BatteryGlyph: View {
    let level: Int
    let charging: Bool

    var body: some View {
        Image(systemName: Self.symbol(level: level, charging: charging))
            .font(.system(size: 13))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color)
    }

    private var color: Color {
        if charging { return .green }
        return level <= 20 ? .red : Color.ink
    }

    static func symbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

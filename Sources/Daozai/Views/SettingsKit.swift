import AppKit
import SwiftUI

// 设置窗口的统一样式，配色和尺寸取自岛仔 extras.rs 的 settings_* 系列：
// 侧栏 + 正文两块底色、圆角 10 的卡片、绿色开关、灰底分段选择器、功能页顶部卡片。
// 颜色随窗口外观（浅色 / 深色）自动切换。

enum SettingsPalette {
    private static func dynamic(_ dark: (Double, Double, Double), _ light: (Double, Double, Double), alpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: alpha)
        })
    }

    static let sidebar = dynamic((29, 29, 32), (237, 239, 243))
    static let sidebarSelected = dynamic((43, 43, 46), (214, 221, 232))
    static let sidebarHover = dynamic((34, 34, 37), (225, 230, 238))
    static let canvas = dynamic((25, 25, 27), (246, 247, 249))
    static let card = dynamic((35, 35, 38), (255, 255, 255))
    static let cardStroke = dynamic((46, 46, 51), (229, 232, 237))
    static let primary = dynamic((255, 255, 255), (30, 34, 41))
    static let secondary = dynamic((185, 185, 185), (82, 82, 82))
    static let hint = dynamic((160, 160, 160), (100, 100, 104))
    static let groupLabel = dynamic((150, 150, 150), (105, 105, 105))
    static let separator = dynamic((52, 52, 57), (233, 235, 240))
    static let control = dynamic((50, 50, 54), (228, 231, 236))
    static let controlHover = dynamic((65, 65, 71), (216, 222, 231))
    static let segmentTrack = dynamic((28, 28, 30), (230, 233, 238))
    static let segmentSelected = dynamic((72, 72, 76), (255, 255, 255))
    static let switchOff = dynamic((82, 82, 87), (203, 207, 214))
    static let green = Color(red: 48 / 255, green: 184 / 255, blue: 92 / 255)
    static let chipOnText = dynamic((127, 214, 155), (29, 122, 60))
    static let chipOnFill = dynamic((28, 51, 36), (227, 244, 232))
    static let chipOffText = dynamic((160, 160, 160), (105, 105, 105))
    static let chipOffFill = dynamic((44, 44, 48), (232, 235, 240))
    static let warning = dynamic((238, 181, 91), (139, 88, 12))
    static let accentFill = dynamic((45, 105, 165), (209, 226, 248))
}

/// 侧栏和功能卡片用的彩色方块图标（与岛仔 settings-icons 同一套底色）。
struct SettingsIconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [color, color.opacity(0.86)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

/// 一页设置的内容：纵向堆叠的卡片。外层的滚动由设置窗口统一提供。
struct SettingsStack<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(SettingsPalette.green)
        .toggleStyle(.switch)
        .buttonStyle(SettingsButtonStyle())
        .textFieldStyle(.roundedBorder)
    }
}

/// 卡片：圆角 10、内边距 16 × 12。
struct SettingsCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SettingsPalette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.cardStroke, lineWidth: 0.5)
        )
    }
}

/// 卡片上方的小标题 + 卡片。
struct SettingsSection<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsPalette.secondary)
                    .padding(.leading, 4)
                    .padding(.top, 8)
            }
            SettingsCard { content }
        }
    }
}

/// 卡片里的细分隔线。
struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(SettingsPalette.separator)
            .frame(height: 1)
    }
}

/// 设置项下方的说明文字。
struct SettingsHint: View {
    let text: String
    var color: Color = SettingsPalette.hint

    init(_ text: String, color: Color = SettingsPalette.hint) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 绿色开关（34 × 20），按住时圆钮微微拉长。
struct SettingsSwitch: View {
    @Binding var isOn: Bool
    var enabled: Bool = true

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? SettingsPalette.green : SettingsPalette.switchOff)
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                    .frame(width: 16, height: 16)
                    .padding(2)
            }
            .frame(width: 34, height: 20)
            .contentShape(Capsule())
        }
        .buttonStyle(SettingsSwitchPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isOn)
    }
}

private struct SettingsSwitchPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// 开关行：标题 + 说明（自动换行）在左，开关在右，长说明也不会把开关挤出卡片。
struct SettingToggle: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var enabled: Bool = true

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>, enabled: Bool = true) {
        self.title = title
        self.detail = detail
        _isOn = isOn
        self.enabled = enabled
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(SettingsPalette.primary)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsSwitch(isOn: $isOn, enabled: enabled)
        }
        .opacity(enabled ? 1 : 0.6)
        .contentShape(Rectangle())
    }
}

/// 选项行：左侧固定宽度的标签列，控件紧跟其后，同一张卡片里控件左缘对齐。
struct SettingsRow<Content: View>: View {
    let title: String
    var labelWidth: CGFloat = 96
    let content: Content

    init(_ title: String, labelWidth: CGFloat = 96, @ViewBuilder content: () -> Content) {
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(SettingsPalette.primary)
                .frame(width: labelWidth, alignment: .leading)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 灰底分段选择器，选中块浮起一点。
struct SettingsSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var minItemWidth: CGFloat = 64

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.0 == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { selection = option.0 }
                } label: {
                    Text(option.1)
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? SettingsPalette.primary : SettingsPalette.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(minWidth: minItemWidth, minHeight: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? SettingsPalette.segmentSelected : Color.clear)
                                .shadow(color: .black.opacity(selected ? 0.18 : 0), radius: 2, y: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SettingsPalette.segmentTrack))
        .fixedSize()
    }
}

/// 统一按钮：高 28、圆角 7、无描边；prominent 为强调色。
struct SettingsButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Color.white : SettingsPalette.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(prominent ? Color.accentColor.opacity(configuration.isPressed ? 0.8 : 1)
                                    : (configuration.isPressed ? SettingsPalette.controlHover : SettingsPalette.control))
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// 「已开启 / 已隐藏」小标签。
struct SettingsStateChip: View {
    let on: Bool
    var onText = "已开启"
    var offText = "已隐藏"

    var body: some View {
        Text(on ? onText : offText)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(on ? SettingsPalette.chipOnText : SettingsPalette.chipOffText)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(on ? SettingsPalette.chipOnFill : SettingsPalette.chipOffFill))
    }
}

/// 卡片底部可折叠的「高级」区：整条可点，右侧箭头表示展开状态。
struct SettingsDisclosure<Content: View>: View {
    let title: String
    @Binding var isOpen: Bool
    let content: Content

    init(_ title: String = "高级", isOpen: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        _isOpen = isOpen
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isOpen.toggle() }
            } label: {
                HStack {
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(SettingsPalette.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SettingsPalette.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                content
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

import SwiftUI

// 命令行开发工具未附带新版 SwiftUIMacros，明确使用系统原有的 State 属性包装器。
typealias LocalState<Value> = SwiftUI.State<Value>

enum Paint {
    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { style in
            let code = style.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((code >> 16) & 255)/255, green: Double((code >> 8) & 255)/255,
                           blue: Double(code & 255)/255, alpha: 1)
        })
    }
    static let blue = adaptive(0x1B65D9, 0x69ACFF)
    static let indigo = adaptive(0x7254D3, 0xBCA3FF)
    static let teal = adaptive(0x028681, 0x5ADDD0)
    static let green = adaptive(0x11784A, 0x59DE9D)
    static let amber = adaptive(0xA35709, 0xFFBA63)
    static let red = adaptive(0xB82C37, 0xFF8487)
    static let canvas = adaptive(0xF5F7FA, 0x191B20)
    static let panel = adaptive(0xFFFFFF, 0x25282E)
    static let muted = adaptive(0x586679, 0xB4BECE)
    static let text = adaptive(0x192637, 0xF1F4F8)
    static let line = adaptive(0xE1E6EC, 0x3B4049)
}

extension Level {
    var color: Color {
        switch self {
        case .good: return Paint.green
        case .neutral, .unknown: return Paint.muted
        case .warning: return Paint.amber
        case .bad: return Paint.red
        }
    }
}

struct Panel<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var inset: CGFloat = 18
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Paint.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(contrast == .increased ? Paint.muted : Paint.line.opacity(0.78), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.025), radius: 4, y: 2)
    }
}

struct StatusPill: View {
    let level: Level
    var label: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: level.symbol).font(.system(size: 11, weight: .medium))
            Text(label ?? level.title).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .foregroundStyle(level.color)
        .background(level.color.opacity(0.10), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct Glyph: View {
    let symbol: String
    var color: Color = Paint.blue
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(color).frame(width: size, height: size)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct TitleRow<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.trailing = trailing()
    }
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Paint.text)
            Spacer(minLength: 4)
            trailing
        }
    }
}

struct Note: View {
    let text: String
    var icon: String = "info.circle"
    init(_ text: String, icon: String = "info.circle") { self.text = text; self.icon = icon }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Paint.muted).font(.system(size: 12)).lineSpacing(3)
    }
}

struct Stat: View {
    let name: String, value: String
    var color: Color = Paint.text
    var size: CGFloat = 19
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.system(size: 12)).foregroundStyle(Paint.muted)
            Text(value).font(.system(size: size, weight: .semibold)).monospacedDigit()
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.76)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PairRow: View {
    let title: String
    let value: String
    init(_ title: String, _ value: String) { self.title = title; self.value = value }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(title).foregroundStyle(Paint.muted)
            Spacer(minLength: 6)
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
                .foregroundStyle(Paint.text).textSelection(.enabled)
        }
        .font(.system(size: 13)).frame(minHeight: 22)
    }
}

struct MetricTile: View {
    let title: String
    let amount: Double
    let detail: String
    let tint: Color
    let symbol: String
    var whole = false
    var body: some View {
        Panel(inset: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(tint)
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.muted)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 4) {
                    HStack(alignment: .lastTextBaseline, spacing: 2) {
                        Text(String(format: whole ? "%.0f" : "%.1f", amount))
                            .font(.system(size: 31, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("%").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(Paint.muted)
                    }.lineLimit(1).minimumScaleFactor(0.76)
                    Spacer(minLength: 1)
                    ZStack {
                        Circle().stroke(tint.opacity(0.13), lineWidth: 5)
                        Circle().trim(from: 0, to: min(1, max(0, amount / 100)))
                            .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 36, height: 36).padding(.trailing, 3)
                }
                Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(Paint.muted)
                    .lineLimit(1).minimumScaleFactor(0.88)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct IssueCallout: View {
    let title, message: String
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = Paint.amber
    var button: String? = nil
    var action: () -> Void = {}
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(tint)
                Text(message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Paint.text)
            }
            Spacer(minLength: 6)
            if let button { Button(button, action: action).fixedSize() }
        }.padding(14).background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct InlineLink: View {
    let title: String
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.blue)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(Paint.blue.opacity(hover ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

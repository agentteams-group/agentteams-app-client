import SwiftUI

extension Color {
    static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static func paired(_ light: Int, _ dark: Int) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in UIColor(rgb(traits.userInterfaceStyle == .dark ? dark : light)) })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light))
        })
        #endif
    }
    static let ink = paired(0x22252A, 0xEEEFF3)
    static let muted = paired(0x5E646D, 0xA5AAB4)
    static let canvas = paired(0xF1F2F4, 0x1B1D22)
    static let selected = paired(0xECEEF1, 0x2D3037)
    static let surface = paired(0xFFFFFF, 0x22252B)
    static let line = paired(0xE5E7EB, 0x34373E)
    static let lime = rgb(0xDAEE7B)
    static let actionPrimary = rgb(0x1BC67B)
    static let actionPrimaryPressed = rgb(0x16A868)
    static let actionPrimaryInk = rgb(0x092B20)
    static let tabIndicator = paired(0x098554, 0x1BC67B)
    static let running = paired(0x007833, 0x62E89A)
    static let success = paired(0x006D2C, 0x6CDC90)
    static let danger = paired(0xAC0216, 0xFF696D)
    static let waiting = paired(0x87510B, 0xF6C36B)
}

extension Font {
    static let chatBody = Font.system(.subheadline)
    static let copy = Font.system(.footnote)
    static let meta = Font.system(.caption)
    static let section = Font.system(.callout).weight(.medium)
    static let heading = Font.custom("Helvetica Neue", size: 19, relativeTo: .headline).weight(.semibold)
    static let bar = Font.system(.subheadline).weight(.medium)
}

struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Font.copy.weight(primary ? .medium : .regular))
            .foregroundStyle(enabled ? (primary ? Color.actionPrimaryInk : .ink) : .muted)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(minWidth: 44, minHeight: 28)
            .background(primary ? (enabled ? (configuration.isPressed ? Color.actionPrimaryPressed : .actionPrimary) : .selected) : .surface,
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay { if !primary { RoundedRectangle(cornerRadius: 6).stroke(Color.line) } }
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct ComposerToolTarget: ViewModifier {
    @Environment(\.dynamicTypeSize) private var textSize
    let width: CGFloat
    let accessibilityWidth: CGFloat

    func body(content: Content) -> some View {
        content.frame(width: textSize.isAccessibilitySize ? accessibilityWidth : width, height: 44)
            .contentShape(Rectangle())
    }
}

struct WorkspaceSearchField: View {
    let title: String
    let shortTitle: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Image(systemName:"magnifyingglass").foregroundStyle(Color.muted)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true)
            TextField(title,text:$text,prompt:Text(shortTitle).foregroundColor(.muted))
                .textFieldStyle(.plain).accessibilityLabel(title).focused($focused)
        }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            .onTapGesture { focused = true }
    }
}

struct Tabs: View {
    let labels: [String]
    @Binding var selected: Int
    var body: some View {
        HStack(spacing: 4) {
            ForEach(labels.indices, id: \.self) { index in
                Button { selected = index } label: {
                    Text(labels[index]).font(Font.copy.weight(index == selected ? .medium : .regular))
                        .foregroundStyle(index == selected ? Color.ink : .muted)
                        .padding(.horizontal, 9).frame(minWidth: 44, minHeight: 44)
                        .overlay(alignment: .bottom) { if selected == index { Color.tabIndicator.frame(height: 2) } }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(index == selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }.background(alignment: .bottom) { Color.line.frame(height: 0.5) }
    }
}

extension View {
    func composerToolTarget(width: CGFloat = 30, accessibilityWidth: CGFloat = 36) -> some View {
        modifier(ComposerToolTarget(width: width, accessibilityWidth: accessibilityWidth))
    }

    func detailBar(_ title: String, loading: Bool = false) -> some View {
        self.toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.bar)
                    .overlay(alignment: .trailing) {
                        if loading {
                            ProgressView().controlSize(.small)
                                .accessibilityLabel("正在加载")
                                .alignmentGuide(.trailing) { _ in -8 }
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
    func panel(waiting: Bool = false) -> some View {
        self.padding(.vertical, 7).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(waiting ? Color.waiting.opacity(0.05) : .surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).stroke(waiting ? Color.waiting.opacity(0.36) : .line) }
    }
    func addressInput() -> some View {
        self.autocorrectionDisabled()
        #if os(iOS)
            .keyboardType(.URL).textInputAutocapitalization(.never)
        #endif
    }
}

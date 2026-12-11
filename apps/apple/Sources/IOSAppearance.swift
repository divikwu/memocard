import CoreText
import SwiftUI

struct IOSSoftTopScrollEdge: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else { content }
    }
}

struct IOSSheetNavigationStack<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack { content.modifier(IOSSoftTopScrollEdge()) }
    }
}

extension UIScrollView {
    func hideScrollIndicators() {
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
    }
}

enum IOSTypography {
    static let fontSize: CGFloat = 16
    static let lineHeight: CGFloat = 24
    static let bodyColumnWidth: CGFloat = 720
    static let paragraphGap: CGFloat = 12
    static let tagHorizontalPadding: CGFloat = 8
    static let tagHorizontalSpacing: CGFloat = 4
    static let tagVerticalSpacing: CGFloat = 4

    static func height(forFontSize size: CGFloat) -> CGFloat { size * lineHeight / fontSize }

    static func noteFont(_ choice: String, size: CGFloat, bold: Bool = false, weight: UIFont.Weight = .regular) -> UIFont {
        if choice == "serif" { return serifFont(size: size, traits: bold ? .traitBold : []) }
        let weight: UIFont.Weight = bold ? .bold : weight
        return choice == "mono" ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    static func emphasizing(_ font: UIFont, bold: Bool = false, italic: Bool = false) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        guard traits != font.fontDescriptor.symbolicTraits else { return font }
        if font.familyName == "Noto Serif" { return serifFont(size: font.pointSize, traits: traits) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    private static func serifFont(size: CGFloat, traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        let chinese = UIFontDescriptor(name: traits.contains(.traitBold) ? "NotoSerifSC-Bold" : "NotoSerifSC-Regular", size: size)
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "Noto Serif", .traits: [UIFontDescriptor.TraitKey.symbolic: traits.rawValue],
            .cascadeList: [chinese],
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    /// Core Text includes fallback glyphs when a label mixes scripts.
    static func glyphInkBounds(_ label: NSAttributedString) -> CGRect {
        CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(label), .useGlyphPathBounds)
    }

    static func glyphInkCenter(_ label: NSAttributedString) -> CGFloat {
        let bounds = glyphInkBounds(label)
        return bounds.isEmpty || bounds.isInfinite ? 0 : bounds.midY
    }

    @MainActor static func configureNavigationText() {
        let sizes: [UIContentSizeCategory] = [.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
            .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
        for size in sizes {
            let traits = UITraitCollection(preferredContentSizeCategory: size)
            let metrics = UIFontMetrics(forTextStyle: .body)
            let title = metrics.scaledFont(for: .systemFont(ofSize: fontSize, weight: .semibold), compatibleWith: traits)
            let bar = UINavigationBar.appearance(for: traits)
            let attributes: [NSAttributedString.Key: Any] = [.font: title]
            bar.titleTextAttributes = attributes
            bar.largeTitleTextAttributes = attributes
            let button = metrics.scaledFont(for: .systemFont(ofSize: fontSize), compatibleWith: traits)
            UIBarButtonItem.appearance(for: traits).setTitleTextAttributes([.font: button], for: .normal)
        }
    }

    static func tagLineSpacing(forFontSize size: CGFloat) -> CGFloat { tagVerticalSpacing * size / fontSize }

    static func paragraph(for font: UIFont) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height(forFontSize: font.pointSize)
        style.maximumLineHeight = style.minimumLineHeight
        style.lineSpacing = tagLineSpacing(forFontSize: font.pointSize)
        return style
    }
}

struct IOSGlyphCenteredLine: Layout {
    var height: CGFloat? = nil
    let inkCenter: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        return CGSize(width: size.width, height: height ?? size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let label = subviews[0]
        let size = ProposedViewSize(width: bounds.width, height: nil)
        let baseline = label.dimensions(in: size)[.firstTextBaseline]
        label.place(at: CGPoint(x: bounds.minX, y: bounds.midY + inkCenter - baseline), anchor: .topLeading, proposal: size)
    }
}

struct IOSProductText: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var size = IOSTypography.fontSize

    func body(content: Content) -> some View {
        content.font(.system(size: size))
    }
}

struct IOSAppearance: Equatable {
    static let minimalThemeTitle = "经典"
    private static let typography = ["bodyMargin", "lineSpacing"]
    private static let choices: [(String, String, [(String, String)])] = [
        ("interfaceTheme", "界面主题", [("minimal", minimalThemeTitle), ("classic", "轻简")]),
        ("theme", "颜色模式", [("light", "浅色"), ("dark", "深色"), ("system", "跟随系统")]),
        (
            "palette", "主题色",
            [
                ("mono", "黑白"), ("lime", "青柠"), ("green", "绿色"), ("emerald", "翠绿"), ("teal", "青绿"), ("cyan", "青色"),
                ("sky", "天蓝"), ("blue", "蓝色"),
            ]
        ),
        ("neutralPalette", "中性色", [("neutral", "中性灰"), ("slate", "冷灰")]),
        ("headingFont", "标题字体", fonts), ("bodyFont", "正文字体", fonts),
        ("bodyMargin", "左右边距", [("12", "窄"), ("16", "标准"), ("24", "宽")]),
        ("lineSpacing", "行距", [("compact", "紧凑"), ("standard", "标准"), ("loose", "宽松")]),
    ]
    static let fonts = [("system", "无衬线体"), ("serif", "衬线体"), ("mono", "等宽体")]
    private var values = UserDefaults.standard.dictionary(forKey: "ios.appearance") as? [String: String] ?? [:]
    subscript(_ key: String) -> String {
        if let value = values[key] { return value }
        switch key {
        case "bodyMargin": return "16"
        case "lineSpacing": return "standard"
        default: return Self.choices.first { $0.0 == key }?.2.first?.0 ?? ""
        }
    }
    var bodyMargin: CGFloat { CGFloat(Int(self["bodyMargin"]) ?? 16) }
    var bodyLineHeight: CGFloat {
        switch self["lineSpacing"] {
        case "compact": 22
        case "loose": 28
        default: IOSTypography.lineHeight
        }
    }
    func bodyTextAttributes(for font: UIFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        let height = bodyLineHeight * font.pointSize / IOSTypography.fontSize
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        return [.font: font, .paragraphStyle: paragraph, .baselineOffset: (height - font.lineHeight) / 2]
    }
    func fields(typography: Bool) -> [NativeField] {
        Self.choices.filter { Self.typography.contains($0.0) == typography }.map { id, label, options in
            NativeField(
                id: id, title: label, value: self[id],
                options: options.map { NativeAction(id: $0.0, title: $0.1) })
        }
    }
    func applyingNoteOverrides(_ overrides: [String: String]) -> Self {
        var result = self
        for (key, _, options) in Self.choices where key == "headingFont" || key == "bodyFont" || Self.typography.contains(key) {
            if let value = overrides[key], options.contains(where: { $0.0 == value }) {
                result.values[key] = value
            }
        }
        return result
    }
    mutating func change(_ key: String, _ value: String?) {
        values.removeValue(forKey: "measure")
        values.removeValue(forKey: "flow")
        if key == "resetAppearance" {
            for field in fields(typography: false) { values.removeValue(forKey: field.id) }
        } else if let value {
            values[key] = value
        }
        UserDefaults.standard.set(values, forKey: "ios.appearance")
    }
    private var prefersMinimal: Bool { self["interfaceTheme"] == "minimal" }
    func usesMinimalTheme(in scheme: ColorScheme) -> Bool { scheme == .dark || prefersMinimal }
    func listModuleInset(in scheme: ColorScheme) -> CGFloat { usesMinimalTheme(in: scheme) ? 8 : 0 }
    var corners: IOSCornerRadii {
        IOSCornerRadii(element: CGFloat(SidebarPreviewPalette.rowRadius))
    }
    var foreground: IOSForegroundColors { self["neutralPalette"] == "slate" ? .slate : .neutral }
    var accent: IOSAccentColors { accent(for: self["palette"]) }
    func accent(for palette: String) -> IOSAccentColors {
        let neutral = self["neutralPalette"] == "slate" ? "mono-slate" : "mono-neutral"
        return IOSAccentColors.palettes[palette] ?? IOSAccentColors.palettes[neutral]!
    }
    var tint: Color { Color(uiColor: accent.text) }
    var primaryText: Color { Color(uiColor: foreground.text) }
    var secondaryText: Color { Color(uiColor: foreground.secondary) }
    var controlText: Color { Color(uiColor: foreground.controlText) }
    var primaryIcon: Color { Color(uiColor: foreground.icon) }
    var secondaryIcon: Color { Color(uiColor: foreground.secondaryIcon) }
    var errorText: Color { Color(uiColor: foreground.error) }

    private var surfaces: IOSThemeSurfaces {
        let slate = self["neutralPalette"] == "slate"
        if prefersMinimal { return slate ? .minimalSlate : .minimalNeutral }
        return slate ? .classicSlate : .classicNeutral
    }
    var background: Color { Color(uiColor: surfaces.background) }
    var card: Color { Color(uiColor: surfaces.card) }
    var collection: Color { Color(uiColor: surfaces.collection) }
    var action: Color { Color(uiColor: surfaces.action) }
    var control: Color { Color(uiColor: surfaces.control) }
    var controlSelected: Color { Color(uiColor: surfaces.controlSelected) }
    var muted: Color { Color(uiColor: surfaces.muted) }
    static let groupedFill = paletteColor("grouped")!
    static let inlineCodeFill = paletteColor("tag-default-bg")!
    static let highlightFill = paletteColor("callout-yellow")!
    func calloutFill(_ key: String?) -> UIColor {
        guard let key else { return surfaces.muted }
        if key == "default" { return .clear }
        if key == "brown" { return surfaces.calloutBrown }
        return Self.paletteColor("callout-" + key) ?? surfaces.muted
    }
    func calloutText(_ key: String?) -> UIColor {
        guard let key, key != "default" else { return foreground.text }
        if key == "brown" { return surfaces.calloutBrownText }
        return Self.paletteColor("tag-" + (key == "gray" ? "default" : key) + "-fg") ?? foreground.text
    }
    static func tagFill(_ key: String?) -> Color {
        Color(uiColor: paletteColor("tag-\(key ?? "default")-bg") ?? paletteColor("tag-default-bg")!)
    }
    static func tagColor(_ key: String?) -> Color {
        Color(uiColor: paletteColor("tag-\(key ?? "default")-fg") ?? paletteColor("tag-default-fg")!)
    }
    private static func paletteColor(_ token: String) -> UIColor? {
        guard let light = SidebarPreviewPalette.light[token], let dark = SidebarPreviewPalette.dark[token] else { return nil }
        return UIColor { traits in
            let rgba = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgba[0] / 255, green: rgba[1] / 255, blue: rgba[2] / 255, alpha: rgba[3] / 255)
        }
    }
}

extension Color {
    static let iosPhotoBadgeFill = Color.black.opacity(0.62)
    static let iosDivider = Color(uiColor: IOSSemanticColors.divider)
}

struct IOSDivider: View {
    var body: some View { Divider().hidden().overlay(Color.iosDivider) }
}

struct IOSPhotoBadge<Content: View>: View {
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 24
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(minWidth: height, minHeight: height)
            .background(Color.iosPhotoBadgeFill, in: Capsule())
            .padding(6)
    }
}

struct IOSRowHighlightStyle: ButtonStyle {
    let radius: CGFloat?
    var selectedFill = Color.clear

    func makeBody(configuration: Configuration) -> some View {
        let shape = radius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .circular)) } ?? AnyShape(Capsule(style: .circular))
        configuration.label.background {
            shape.fill(selectedFill).overlay {
                if configuration.isPressed {
                    shape.fill(Color(uiColor: IOSSemanticColors.pressed))
                }
            }
        }
    }
}

enum IOSGroupedList {
    static let rowInset: CGFloat = 16
    static let rowHeight: CGFloat = 52
    static let formRowHeight: CGFloat = 48
    static let iconSize: CGFloat = 17
    static let iconColumn: CGFloat = 22
    static let labelSpacing: CGFloat = 12
    static let categoryTextInset = rowInset + iconColumn + labelSpacing
}

struct IOSGroupedSection<Content: View>: View {
    @Environment(\.iosAppearance) private var theme
    let heading: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let heading {
                Text(heading).font(.subheadline).foregroundStyle(theme.secondaryText)
                    .padding(.leading, IOSGroupedList.rowInset)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
    }
}

struct IOSGroupedCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.iosAppearance) private var theme
    @ScaledMetric(relativeTo: .body) private var lineHeight = IOSTypography.lineHeight
    var singleLineHeight: CGFloat
    var verticalPadding: CGFloat = 8

    func body(content: Content) -> some View {
        content.background(colorScheme == .light && theme.usesMinimalTheme(in: colorScheme) ? theme.card : Color(uiColor: IOSAppearance.groupedFill))
            .clipShape(Outline(singleLineHeight: max(singleLineHeight, lineHeight + 2 * verticalPadding)))
    }

    private struct Outline: Shape {
        let singleLineHeight: CGFloat

        func path(in rect: CGRect) -> Path {
            if rect.height <= ceil(singleLineHeight) {
                return Capsule(style: .circular).path(in: rect)
            }
            return RoundedRectangle(cornerRadius: 24, style: .continuous).path(in: rect)
        }
    }
}

struct IOSGroupedDivider: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.iosAppearance) private var theme
    var leadingInset = IOSGroupedList.rowInset

    var body: some View {
        Group {
            if theme.usesMinimalTheme(in: colorScheme) {
                IOSDivider()
                    .padding(.leading, leadingInset)
                    .padding(.trailing, IOSGroupedList.rowInset)
            } else {
                Rectangle().fill(theme.collection).frame(height: 1)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct IOSForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        IOSGroupedSheetList(spacing: 16) { content }
            .modifier(IOSProductText())
            .scrollDismissesKeyboard(.interactively)
    }
}

struct IOSFormSection<Content: View>: View {
    var heading: String?
    @ViewBuilder let content: Content

    var body: some View {
        IOSGroupedSection(heading: heading) {
            LazyVStack(alignment: .leading, spacing: 0) { content }
                .modifier(IOSGroupedCard(singleLineHeight: IOSGroupedList.formRowHeight))
        }
    }
}

extension View {
    func iosFormRow(verticalPadding: CGFloat = 8) -> some View {
        padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, minHeight: IOSGroupedList.formRowHeight, alignment: .leading)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .contentShape(Rectangle())
    }
}

struct IOSFormActionStyle: ButtonStyle {
    @Environment(\.iosAppearance) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.iosFormRow()
            .foregroundStyle(configuration.role == .destructive ? theme.errorText : theme.primaryText)
            .background(configuration.isPressed ? Color(uiColor: IOSSemanticColors.pressed) : .clear)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

struct IOSList<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { List { content.modifier(IOSProductText()).listRowSeparatorTint(.iosDivider) } }
}

private struct IOSAppearanceKey: EnvironmentKey {
    static let defaultValue = IOSAppearance()
}

extension EnvironmentValues {
    var iosAppearance: IOSAppearance {
        get { self[IOSAppearanceKey.self] }
        set { self[IOSAppearanceKey.self] = newValue }
    }
}

extension NativeHost {
    var settingsSurface: NativeSurface {
        let fields =
            status.map { info in
                [
                    NativeField(id: "indexed", title: "已索引笔记", value: String(info.coverage.indexed)),
                    NativeField(id: "pending", title: "待读取文件", value: String(info.coverage.pending)),
                    NativeField(id: "issues", title: "需要处理的文件", value: String(info.coverage.issues)),
                    NativeField(id: "indexedAt", title: "最近索引时间", value: libraryDate(info.coverage.indexedAt ?? "")),
                ]
            } ?? []
        return NativeSurface(
            id: "settings", instance: "settings", kind: "settings", title: "设置", presented: true,
            sections: [
                NativeSection(
                    id: "vault", title: "笔记库",
                    actions: [
                        NativeAction(
                            id: "choose", title: status == nil ? "打开笔记库" : "切换笔记库", subtitle: status?.vaultName ?? "尚未连接")
                    ], fields: fields),
                NativeSection(
                    id: "appearance", title: "外观", actions: [NativeAction(id: "resetAppearance", title: "恢复默认外观")],
                    fields: appearance.fields(typography: false)),
                NativeSection(id: "typography", title: "内容风格", fields: appearance.fields(typography: true)),
            ])
    }
}

func noteDate(_ value: String) -> Date? {
    (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(value, strategy: .iso8601))
}

func libraryDate(_ value: String) -> String {
    guard let date = noteDate(value) else { return value }
    return date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day())
}

func listDate(_ value: String) -> String {
    guard let date = noteDate(value) else { return "时间未知" }
    return date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month(.wide).day().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
}

func recentSearchGroup(_ value: String, today: Date) -> String {
    let calendar = Calendar.current
    guard let date = noteDate(value), let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day
    else { return "更早" }
    switch days {
    case ...0: return "今天"
    case 1: return "昨天"
    case 2...7: return "过去 7 天"
    default: return "更早"
    }
}

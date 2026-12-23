#if os(iOS)
import SwiftUI

struct NativeSettingsPage: View {
    let surface: NativeSurface
    let appIcon: IOSAppIconSelection
    let vault: IOSVault?
    let send: (String, String?) -> Void

    @Environment(\.iosAppearance) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var statusExpanded = false

    private var minimal: Bool { theme.usesMinimalTheme(in: colorScheme) }

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var rowHeight = IOSGroupedList.rowHeight
    private static let labelSpacing: CGFloat = 14
    static let rowIcons = [
        "choose": "Sidebar-tag-folder", "reauthorize": "Sidebar-tag-shield", "refresh": "Settings-Refresh01",
        "photoRecovery": "Sidebar-tag-image", "status": "Sidebar-tag-database", "indexed": "Sidebar-tag-files", "pending": "Sidebar-tag-clock",
        "issues": "Settings-AlertCircle", "indexedAt": "Sidebar-tag-calendar",
        "interfaceTheme": "Settings-Layout01", "theme": "Settings-DarkMode", "palette": "Settings-PaintBoard",
        "neutralPalette": "Settings-Colors",
        "headingFont": "Settings-Heading", "bodyFont": "Settings-TextFont",
        "bodyMargin": "Settings-HorizontalResize", "lineSpacing": "Settings-ParagraphSpacing",
        "appIcon": "Sidebar-emoji-smile", "resetAppearance": "Settings-Refresh01",
        "retryTheme": "Settings-Refresh01", "retryFont": "Settings-Refresh01",
    ]

    @ViewBuilder private func rowLabel(_ title: String, id: String) -> some View {
        if let asset = Self.rowIcons[id] {
            let icon = Image(asset).renderingMode(.template).resizable().scaledToFit().accessibilityHidden(true)
            if !minimal {
                IOSGroupedRowLabel(title: title) {
                    icon.frame(width: IOSGroupedList.iconSize, height: IOSGroupedList.iconSize)
                }
            } else {
                HStack(spacing: Self.labelSpacing) {
                    icon.frame(width: iconSize, height: iconSize).foregroundStyle(theme.secondaryIcon)
                        .frame(width: iconColumn)
                    Text(title).foregroundStyle(theme.primaryText)
                }
            }
        } else {
            Text(title).foregroundStyle(theme.primaryText)
        }
    }

    var body: some View {
        IOSGroupedSheetList(spacing: minimal ? 32 : 24, topInset: minimal ? 12 : 24) {
            if surface.loading == true { ProgressView("正在读取笔记库…") }
            ForEach(surface.sections ?? []) { section in
                IOSGroupedSection(heading: section.title) {
                    sectionRows(section).modifier(IOSGroupedCard(singleLineHeight: rowHeight))
                    if let message = section.message {
                        Text(message).font(.footnote).foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, IOSGroupedList.rowInset)
                    }
                }
            }
        }
        .accessibilityIdentifier("settings-form")
    }

    private func sectionRows(_ section: NativeSection) -> some View {
        let fields = section.fields ?? []
        return VStack(spacing: 0) {
            if section.id == "vault" {
                actions(section, followedByStatus: !fields.isEmpty)
                if !fields.isEmpty { fileStatus(fields) }
                if let vault {
                    rowDivider
                    NavigationLink {
                        IOSPhotoRecoveryBatch(vault: vault)
                            .id(vault.binding)
                    } label: {
                        row {
                            HStack {
                                rowLabel("补全历史照片信息", id: "photoRecovery")
                                Spacer()
                                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                                    .foregroundStyle(theme.controlText).accessibilityHidden(true)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings-photo-recovery")
                }
            } else {
                ForEach(fields) { field in
                    fieldRow(field)
                    if field.id != fields.last?.id || section.actions?.isEmpty == false { rowDivider }
                }
                if section.id == "appearance", UIApplication.shared.supportsAlternateIcons {
                    NavigationLink {
                        IOSAppIconPicker(selection: appIcon)
                    } label: {
                        row {
                            LabeledContent {
                                HStack(spacing: 6) {
                                    Text(appIcon.current.title)
                                    Image(systemName: "chevron.forward")
                                        .font(.footnote.weight(.semibold)).accessibilityHidden(true)
                                }
                                .foregroundStyle(theme.controlText)
                            } label: {
                                rowLabel("App 图标与形象", id: "appIcon")
                            }
                        }
                    }
                    .accessibilityLabel("App 图标与形象")
                    .accessibilityValue(appIcon.current.title)
                    .accessibilityIdentifier("settings-appIcon")
                    rowDivider
                }
                actions(section)
            }
        }
        .buttonStyle(IOSRowHighlightStyle(radius: 0))
    }

    @ViewBuilder private func fileStatus(_ fields: [NativeField]) -> some View {
        Button {
            statusExpanded.toggle()
        } label: {
            row {
                HStack {
                    rowLabel("本机文件状态", id: "status")
                    Spacer()
                    Image(systemName: statusExpanded ? "chevron.down" : "chevron.forward")
                        .font(.footnote.weight(.semibold)).foregroundStyle(theme.controlText).accessibilityHidden(true)
                }
            }
        }
        .accessibilityValue(statusExpanded ? "已展开" : "已收起")
        if statusExpanded {
            ForEach(fields) { field in
                if !minimal { rowDivider }
                statusDetail(field)
                    .padding(.leading, minimal ? IOSGroupedList.rowInset : 0)
            }
        }
    }

    private func statusDetail(_ field: NativeField) -> some View {
        row {
            LabeledContent {
                Text(field.value).foregroundStyle(theme.secondaryText)
            } label: {
                rowLabel(field.title, id: field.id)
            }
        }
    }

    @ViewBuilder private func fieldRow(_ field: NativeField) -> some View {
        if field.id == "interfaceTheme" && colorScheme == .dark {
            row {
                LabeledContent {
                    Text(IOSAppearance.minimalThemeTitle).foregroundStyle(theme.controlText)
                } label: {
                    rowLabel(field.title, id: field.id)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(field.title)
            .accessibilityValue(IOSAppearance.minimalThemeTitle)
            .accessibilityIdentifier("settings-interfaceTheme")
        } else if field.kind == "toggle" {
            row {
                Toggle(isOn: Binding(get: { field.value == "true" }, set: { send(field.id, String($0)) })) {
                    rowLabel(field.title, id: field.id)
                }
            }
        } else {
            IOSChoiceMenuRow(title: field.title, options: field.options ?? [],
                             selection: Binding(get: { field.value }, set: { send(field.id, $0) }),
                             optionSwatch: field.id == "palette" ? { Color(uiColor: theme.accent(for: $0).fill) } : nil) {
                rowLabel(field.title, id: field.id)
            }
            .accessibilityIdentifier("settings-" + field.id)
        }
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var rowDivider: some View {
        if !minimal {
            IOSGroupedDivider().frame(height: 0, alignment: .top).zIndex(1)
        } else {
            IOSGroupedDivider(leadingInset: IOSGroupedList.rowInset + iconColumn + Self.labelSpacing)
        }
    }

    @ViewBuilder private func actions(_ section: NativeSection, followedByStatus: Bool = false) -> some View {
        let actions = section.actions ?? []
        ForEach(actions) { item in
            Button {
                send(item.id, nil)
            } label: {
                row {
                    if let subtitle = item.subtitle {
                        LabeledContent {
                            if item.id == "choose" {
                                HStack(spacing: 6) {
                                    Text(subtitle).lineLimit(1).truncationMode(.tail)
                                    Image(systemName: "chevron.forward")
                                        .font(.footnote.weight(.semibold)).fixedSize().accessibilityHidden(true)
                                }
                                .foregroundStyle(theme.controlText)
                            } else {
                                Text(subtitle).foregroundStyle(theme.controlText)
                            }
                        } label: {
                            rowLabel(item.title, id: item.id)
                        }
                    } else {
                        rowLabel(item.title, id: item.id)
                    }
                }
            }
            .tint(theme.controlText)
            .disabled(item.disabled == true)
            if item.id != actions.last?.id || followedByStatus { rowDivider }
        }
    }
}

struct IOSChoiceMenuRow<Label: View>: View {
    @Environment(\.iosAppearance) private var theme
    @ScaledMetric(relativeTo: .body) private var rowHeight = IOSGroupedList.rowHeight
    let title: String
    let options: [NativeAction]
    @Binding var selection: String
    var minimumHeight: CGFloat?
    var optionSwatch: ((String) -> Color)?
    @ViewBuilder let label: Label

    var body: some View {
        let value = options.first { $0.id == selection }?.title ?? selection
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options) { option in
                    if let color = optionSwatch?(option.id) ?? option.color.map(IOSAppearance.tagColor) {
                        SwiftUI.Label {
                            Text(option.title)
                        } icon: {
                            Image(size: CGSize(width: 20, height: 20)) { context in
                                let dot = Path(ellipseIn: CGRect(x: 5, y: 5, width: 10, height: 10))
                                context.fill(dot, with: .color(color))
                            }.renderingMode(.original)
                        }.tag(option.id)
                    } else {
                        Text(option.title).tag(option.id)
                    }
                }
            }
        } label: {
            LabeledContent {
                HStack(spacing: 4) {
                    Text(value)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
                }
                .foregroundStyle(theme.controlText)
            } label: {
                label
            }
            .frame(maxWidth: .infinity, minHeight: minimumHeight ?? rowHeight, alignment: .leading)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
#endif

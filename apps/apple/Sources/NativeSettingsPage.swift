#if os(iOS)
import SwiftUI

struct NativeSettingsPage: View {
    let surface: NativeSurface
    let send: (String, String?) -> Void

    @Environment(\.iosAppearance) private var theme

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 52
    private static let rowIcons = [
        "choose": "Sidebar-tag-folder", "reauthorize": "Sidebar-tag-shield", "refresh": "Settings-Refresh01",
        "status": "Sidebar-tag-database", "indexed": "Sidebar-tag-files", "pending": "Sidebar-tag-clock",
        "issues": "Settings-AlertCircle", "indexedAt": "Sidebar-tag-calendar",
        "interfaceTheme": "Settings-Layout01", "theme": "Settings-DarkMode", "palette": "Settings-PaintBoard",
        "neutralPalette": "Settings-Colors", "radius": "Settings-SquareRoundCorner",
        "headingFont": "Settings-Heading", "bodyFont": "Settings-TextFont",
        "measure": "Settings-HorizontalResize", "flow": "Settings-ParagraphSpacing",
        "resetAppearance": "Settings-Refresh01", "resetTypography": "Settings-Refresh01",
        "retryTheme": "Settings-Refresh01", "retryFont": "Settings-Refresh01",
    ]

    @ViewBuilder private func rowLabel(_ title: String, id: String) -> some View {
        if let asset = Self.rowIcons[id] {
            Label {
                Text(title).foregroundStyle(theme.primaryText)
            } icon: {
                Image(asset).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .foregroundStyle(theme.secondaryIcon)
                    .accessibilityHidden(true)
            }
        } else {
            Text(title).foregroundStyle(theme.primaryText)
        }
    }

    var body: some View {
        IOSForm {
            if surface.loading == true { ProgressView("正在读取笔记库…") }
            ForEach(surface.sections ?? []) { section in
                let fields = section.fields ?? []
                Section {
                    VStack(spacing: 0) {
                        if section.id == "vault" {
                            actions(section, followedByStatus: !fields.isEmpty)
                            if !fields.isEmpty {
                                DisclosureGroup {
                                    ForEach(fields) { field in
                                        row {
                                            LabeledContent {
                                                Text(field.value).foregroundStyle(theme.secondaryText)
                                            } label: {
                                                rowLabel(field.title, id: field.id)
                                            }
                                        }
                                    }
                                } label: {
                                    row { rowLabel("本机文件状态", id: "status") }
                                }
                                .padding(.trailing, 8)
                            }
                        } else {
                            ForEach(fields) { field in
                                fieldRow(field)
                                if field.id != fields.last?.id || section.actions?.isEmpty == false { rowDivider }
                            }
                            actions(section)
                        }
                    }
                    .padding(.horizontal, 8)
                    .background(theme.card, in: RoundedRectangle(cornerRadius: theme.corners.card))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                } header: {
                    if let title = section.title { Text(title).foregroundStyle(theme.secondaryText) }
                } footer: {
                    if let message = section.message { Text(message).foregroundStyle(theme.secondaryText) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("settings-form")
    }

    @ViewBuilder private func fieldRow(_ field: NativeField) -> some View {
        if field.kind == "toggle" {
            row {
                Toggle(isOn: Binding(get: { field.value == "true" }, set: { send(field.id, String($0)) })) {
                    rowLabel(field.title, id: field.id)
                }
            }
        } else {
            let value = field.options?.first(where: { $0.id == field.value })?.title ?? field.value
            Menu {
                Picker(field.title, selection: Binding(get: { field.value }, set: { send(field.id, $0) })) {
                    ForEach(field.options ?? []) { Text($0.title).tag($0.id) }
                }
            } label: {
                row {
                    LabeledContent {
                        HStack(spacing: 4) {
                            Text(value)
                            Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
                        }
                        .foregroundStyle(theme.controlText)
                    } label: {
                        rowLabel(field.title, id: field.id)
                    }
                }
            }
            .buttonStyle(IOSRowHighlightStyle(radius: theme.corners.element))
            .accessibilityLabel(field.title)
            .accessibilityValue(value)
            .accessibilityIdentifier("settings-" + field.id)
        }
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        IOSDivider().padding(.leading, 46).padding(.trailing, 8).accessibilityHidden(true)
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
                            Text(subtitle).foregroundStyle(theme.controlText)
                        } label: {
                            rowLabel(item.title, id: item.id)
                        }
                    } else {
                        rowLabel(item.title, id: item.id)
                    }
                }
            }
            .buttonStyle(IOSRowHighlightStyle(radius: theme.corners.element))
            .tint(theme.controlText)
            .disabled(item.disabled == true)
            if item.id != actions.last?.id || followedByStatus { rowDivider }
        }
    }
}
#endif

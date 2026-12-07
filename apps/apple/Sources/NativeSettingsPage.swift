#if os(iOS)
import SwiftUI

struct NativeSettingsPage: View {
    let surface: NativeSurface
    let send: (String, String?) -> Void

    @Environment(\.iosAppearance) private var theme
    @State private var statusExpanded = false

    private var usesFilterLayout: Bool { theme["interfaceTheme"] == "classic" }

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var rowHeight = IOSGroupedList.rowHeight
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
            let icon = Image(asset).renderingMode(.template).resizable().scaledToFit().accessibilityHidden(true)
            if usesFilterLayout {
                IOSGroupedRowLabel(title: title) {
                    icon.frame(width: IOSGroupedList.iconSize, height: IOSGroupedList.iconSize)
                }
            } else {
                Label {
                    Text(title).foregroundStyle(theme.primaryText)
                } icon: {
                    icon.frame(width: iconSize, height: iconSize).foregroundStyle(theme.secondaryIcon)
                }
            }
        } else {
            Text(title).foregroundStyle(theme.primaryText)
        }
    }

    var body: some View {
        Group {
            if usesFilterLayout {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if surface.loading == true { ProgressView("正在读取笔记库…") }
                        ForEach(surface.sections ?? []) { section in
                            IOSGroupedSection(heading: section.title) {
                                sectionRows(section).modifier(IOSGroupedCard())
                                if let message = section.message {
                                    Text(message).font(.footnote).foregroundStyle(theme.secondaryText)
                                        .padding(.horizontal, IOSGroupedList.rowInset)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
            } else {
                IOSForm {
                    if surface.loading == true { ProgressView("正在读取笔记库…") }
                    ForEach(surface.sections ?? []) { section in
                        Section {
                            sectionRows(section)
                                .modifier(IOSGroupedCard())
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
            } else {
                ForEach(fields) { field in
                    fieldRow(field)
                    if field.id != fields.last?.id || section.actions?.isEmpty == false { rowDivider }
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
                if usesFilterLayout { rowDivider }
                statusDetail(field)
                    .padding(.leading, usesFilterLayout ? 0 : IOSGroupedList.rowInset)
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
        if field.kind == "toggle" {
            row {
                Toggle(isOn: Binding(get: { field.value == "true" }, set: { send(field.id, String($0)) })) {
                    rowLabel(field.title, id: field.id)
                }
            }
        } else {
            IOSChoiceMenuRow(title: field.title, options: field.options ?? [],
                             selection: Binding(get: { field.value }, set: { send(field.id, $0) })) {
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
        if usesFilterLayout {
            IOSGroupedDivider().frame(height: 0, alignment: .top).zIndex(1)
        } else {
            IOSGroupedDivider(leadingInset: 54)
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
                            Text(subtitle).foregroundStyle(theme.controlText)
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
    @ViewBuilder let label: Label

    var body: some View {
        let value = options.first { $0.id == selection }?.title ?? selection
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options) { Text($0.title).tag($0.id) }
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
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
#endif

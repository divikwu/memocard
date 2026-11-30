#if os(iOS)
import SwiftUI

struct NativeSettingsPage: View {
    let surface: NativeSurface
    let card: Color
    let send: (String, String?) -> Void

    @Environment(\.iosAppearance) private var theme

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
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
                Section {
                    if section.id == "vault" {
                        actions(section)
                        if let fields = section.fields, !fields.isEmpty {
                            DisclosureGroup {
                                ForEach(fields) { field in
                                    LabeledContent {
                                        Text(field.value).foregroundStyle(theme.secondaryText)
                                    } label: {
                                        rowLabel(field.title, id: field.id)
                                    }
                                }
                            } label: {
                                rowLabel("本机文件状态", id: "status")
                            }
                        }
                    } else {
                        ForEach(section.fields ?? []) { field in
                            if field.kind == "toggle" {
                                Toggle(isOn: Binding(get: { field.value == "true" }, set: { send(field.id, String($0)) })) {
                                    rowLabel(field.title, id: field.id)
                                }
                            } else {
                                Picker(selection: Binding(get: { field.value }, set: { send(field.id, $0) })) {
                                    ForEach(field.options ?? []) { Text($0.title).tag($0.id) }
                                } label: {
                                    rowLabel(field.title, id: field.id)
                                }
                                .pickerStyle(.menu)
                                .tint(theme.controlText)
                                .accessibilityIdentifier("settings-" + field.id)
                            }
                        }
                        actions(section)
                    }
                } header: {
                    if let title = section.title { Text(title).foregroundStyle(theme.secondaryText) }
                } footer: {
                    if let message = section.message { Text(message).foregroundStyle(theme.secondaryText) }
                }
                .listRowBackground(card)
            }
        }
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("settings-form")
    }

    @ViewBuilder private func actions(_ section: NativeSection) -> some View {
        ForEach(section.actions ?? []) { item in
            Button {
                send(item.id, nil)
            } label: {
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
            .tint(theme.controlText)
            .disabled(item.disabled == true)
        }
    }
}
#endif

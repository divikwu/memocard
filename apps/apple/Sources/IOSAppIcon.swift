import SwiftUI
import UIKit

enum IOSAppIcon: String, CaseIterable, Identifiable {
    case standard = "AppIcon", devin = "Devin", mia = "Mia", coco = "Coco"
    case max = "Max", kiki = "Kiki", kai = "Kai", momo = "Momo"

    var id: String { rawValue }
    var alternateName: String? { self == .standard ? nil : rawValue }
    var logo: String { self == .standard ? "MemoCardLogo" : rawValue + "Portrait" }
    var title: String {
        switch self {
        case .standard: "默认"
        case .devin: "阿迪 Devin"
        case .mia: "米娅 Mia"
        case .coco: "可可 Coco"
        case .max: "大麦 Max"
        case .kiki: "琪琪 Kiki"
        case .kai: "阿凯 Kai"
        case .momo: "桃桃 Momo"
        }
    }
}

@MainActor @Observable
final class IOSAppIconSelection {
    private(set) var current = IOSAppIcon(rawValue: UIApplication.shared.alternateIconName ?? "") ?? .standard
    private(set) var pending: IOSAppIcon?

    func select(_ icon: IOSAppIcon) async throws {
        guard pending == nil, icon != current else { return }
        pending = icon
        defer { pending = nil }
        try await UIApplication.shared.setAlternateIconName(icon.alternateName)
        current = icon
    }
}

struct IOSAppIconPicker: View {
    let selection: IOSAppIconSelection
    @Environment(\.iosAppearance) private var theme
    @State private var errorMessage: String?

    var body: some View {
        IOSGroupedSheetList {
            IOSGroupedRows(items: IOSAppIcon.allCases, dividerInset: IOSGroupedList.rowInset + 60) { icon in
                let selected = (selection.pending ?? selection.current) == icon
                Button {
                    Task {
                        do { try await selection.select(icon) }
                        catch { errorMessage = error.localizedDescription }
                    }
                } label: {
                    HStack(spacing: 16) {
                        Image(icon == .devin ? "DevinIconPreview" : icon.logo)
                            .renderingMode(.original).resizable().scaledToFit()
                            .frame(width: 44, height: 44).background(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityHidden(true)
                        Text(icon.title).foregroundStyle(theme.primaryText)
                        Spacer(minLength: 0)
                        if selected {
                            Image(systemName: "checkmark").fontWeight(.semibold)
                                .foregroundStyle(Color.blue).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, IOSGroupedList.rowInset)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IOSRowHighlightStyle(radius: 0))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("app-icon-" + icon.id)
            }
            .disabled(selection.pending != nil)
            Text("同时更换主屏幕上的 App 图标和应用内的角色形象。")
                .font(.footnote).foregroundStyle(theme.secondaryText)
                .padding(.horizontal, IOSGroupedList.rowInset)
        }
        .navigationTitle("App 图标与形象")
        .navigationBarTitleDisplayMode(.inline)
        .alert("无法更换 App 图标", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }
}

import SwiftUI
import UIKit

@main
struct MemoCardApp: App {
    @StateObject private var host: NativeHost

    init() {
        UserDefaults.standard.register(defaults: ["ios.collection.adaptiveGridHeight": true])
        IOSTypography.configureNavigationText()
        let host = NativeHost()
        _host = StateObject(wrappedValue: host)
        host.restoreBookmarkOnLaunch()
    }
    var body: some Scene {
        WindowGroup {
            NativeChrome(host: host)
                .onOpenURL { host.openNote($0) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in host.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in host.protectEdits() }
        }
    }
}

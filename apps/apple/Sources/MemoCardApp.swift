import SwiftUI
import UniformTypeIdentifiers

@main
struct MemoCardApp: App {
    #if os(iOS)
    @StateObject private var host: NativeHost

    init() {
        IOSTypography.configureNavigationText()
        let host = NativeHost()
        _host = StateObject(wrappedValue: host)
        host.restoreBookmarkOnLaunch()
    }
    #else
    @StateObject private var host = NativeHost()
    #endif

    var body: some Scene {
        WindowGroup {
            #if os(iOS)
            NativeChrome(host: host)
                .onOpenURL { host.openNote($0) }
                .onReceive(NotificationCenter.default.publisher(for: foregroundNotification)) { _ in host.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in host.protectEdits() }
            #else
            WebView(host: host)
                .fileImporter(isPresented: $host.showPicker, allowedContentTypes: host.pickerTypes) { result in host.finishPicker(result) }
                .onOpenURL { host.openNote($0) }
                .onReceive(NotificationCenter.default.publisher(for: foregroundNotification)) { _ in host.notify("statusChanged") }
                #if os(macOS)
                .frame(minWidth: 680, minHeight: 500)
                #endif
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 780)
        #endif
    }
    private var foregroundNotification: Notification.Name {
        #if os(macOS)
        return NSApplication.didBecomeActiveNotification
        #else
        return UIApplication.willEnterForegroundNotification
        #endif
    }
}

import SwiftUI
import WebKit
#if os(iOS)
import Combine
#endif

#if os(macOS)
typealias PlatformWebRepresentable = NSViewRepresentable
#else
typealias PlatformWebRepresentable = UIViewRepresentable
#endif

struct WebView: PlatformWebRepresentable {
    let host: NativeHost
    var scrollInsets = EdgeInsets()
    func makeCoordinator() -> Coordinator { Coordinator(host: host) }
    private func make(_ coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        #if os(iOS)
        configuration.userContentController.addUserScript(WKUserScript(source: "window.__memocardNativeChrome = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #endif
        configuration.userContentController.addScriptMessageHandler(coordinator, contentWorld: .page, name: "memocard")
        configuration.setURLSchemeHandler(coordinator, forURLScheme: "memocard-ui")
        configuration.setURLSchemeHandler(coordinator, forURLScheme: "memocard-asset")
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        #if os(iOS)
        coordinator.installInlineSegments(in: view)
        if #available(iOS 26.0, *) {
            view.scrollView.topEdgeEffect.style = .soft
            view.scrollView.bottomEdgeEffect.style = .soft
        }
        #endif
        view.navigationDelegate = coordinator
        #if DEBUG
        view.isInspectable = true
        #endif
        host.webView = view
        view.load(URLRequest(url: URL(string: "memocard-ui://app/index.html")!))
        return view
    }
    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    #else
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {
        if #available(iOS 26.0, *), context.coordinator.scrollInsets != scrollInsets {
            context.coordinator.scrollInsets = scrollInsets
            context.coordinator.applyScrollInsets(view)
        }
    }
    #endif

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKURLSchemeHandler {
        let host: NativeHost
        var loading: [ObjectIdentifier: Task<Void, Never>] = [:]
        #if os(iOS)
        private var segmentsSubscription: AnyCancellable?
        private var segmentsView: (UIView & UIContentView)?

        func installInlineSegments(in webView: WKWebView) {
            let store = host.nativeSurfaceStore
            segmentsSubscription = store.state(for: "page-segments").$surface
                .combineLatest(store.presentation.$value.map(\.webDialogOpen).removeDuplicates())
                .sink { [weak self, weak webView] surface, dialogOpen in
                    guard let self, let webView else { return }
                    guard !dialogOpen, let surface, let anchor = surface.anchor,
                          let items = surface.sections?.first?.actions,
                          let selected = items.first(where: { $0.selected == true }) else {
                        segmentsView?.removeFromSuperview()
                        segmentsView = nil
                        return
                    }
                    let scale: CGFloat = 1.125
                    let configuration = UIHostingConfiguration {
                        Picker(surface.title, selection: Binding(get: { selected.id }, set: { [weak host = self.host] id in
                            host?.nativeAction(surface, id)
                        })) {
                            ForEach(items) { Text($0.title).tag($0.id) }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: anchor.width / scale)
                        .scaleEffect(scale)
                    }.margins(.all, 0)
                    let view: UIView & UIContentView
                    if let existing = segmentsView {
                        existing.configuration = configuration
                        view = existing
                    } else {
                        view = configuration.makeContentView()
                        segmentsView = view
                        webView.scrollView.addSubview(view)
                    }
                    view.frame = CGRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height)
                }
        }

        var scrollInsets = EdgeInsets()
        func applyScrollInsets(_ webView: WKWebView) {
            webView.callAsyncJavaScript("document.documentElement.style.setProperty('--ios-top', top + 'px'); document.documentElement.style.setProperty('--ios-bottom', bottom + 'px');", arguments: ["top": scrollInsets.top, "bottom": scrollInsets.bottom], in: nil, in: .page, completionHandler: nil)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { applyScrollInsets(webView) }
        #endif
        init(host: NativeHost) { self.host = host }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            host.webContentWillLoad()
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
                  url.scheme == "memocard-ui", url.host == "app", let request = message.body as? [String: Any] else {
                replyHandler(nil, "Untrusted bridge caller"); return
            }
            Task { replyHandler(await host.handle(request), nil) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            decisionHandler(url?.scheme == "memocard-ui" && url?.host == "app" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
            let identifier = ObjectIdentifier(urlSchemeTask as AnyObject)
            loading[identifier] = Task { [weak self] in
                guard let self else { return }
                defer { loading.removeValue(forKey: identifier) }
                do {
                    guard let url = urlSchemeTask.request.url else { throw URLError(.badURL) }
                    let data: Data
                    if url.scheme == "memocard-ui", url.host == "app" {
                        let root = Bundle.main.resourceURL!.appendingPathComponent("Web", isDirectory: true).standardizedFileURL
                        let resource = root.appendingPathComponent(url.path == "/" ? "index.html" : String(url.path.dropFirst())).standardizedFileURL.resolvingSymlinksInPath()
                        guard resource.path.hasPrefix(root.path + "/") else { throw URLError(.noPermissionsToReadFile) }
                        data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: resource) }.value
                    } else if url.scheme == "memocard-asset", url.host == "vault" {
                        data = try await host.store.webImage(relativePath: String(url.path.dropFirst()))
                    } else { throw URLError(.badURL) }
                    guard !Task.isCancelled else { return }
                    let mime = ["html":"text/html", "js":"text/javascript", "css":"text/css", "json":"application/json", "woff2":"font/woff2", "svg":"image/svg+xml", "png":"image/png", "jpg":"image/jpeg", "jpeg":"image/jpeg", "webp":"image/webp", "gif":"image/gif", "heic":"image/heic", "heif":"image/heif", "dng":"image/jpeg"][url.pathExtension.lowercased()] ?? "application/octet-stream"
                    let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: ["html", "js", "css"].contains(url.pathExtension) ? "utf-8" : nil)
                    urlSchemeTask.didReceive(response); urlSchemeTask.didReceive(data); urlSchemeTask.didFinish()
                } catch { if !Task.isCancelled { urlSchemeTask.didFailWithError(error) } }
            }
        }
        func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) { loading.removeValue(forKey: ObjectIdentifier(urlSchemeTask as AnyObject))?.cancel() }
    }
}

import Foundation
import SwiftUI
import WebKit
import UniformTypeIdentifiers
import MemoCardCore
#if os(macOS)
import AppKit
#else
import UIKit
import PhotosUI
#endif

@MainActor
final class NativeHost: ObservableObject {
    @Published var showPicker = false
    #if os(iOS)
    let nativeSurfaceStore = NativeSurfaceStore()
    var nativeSurfaces: [String: NativeSurface] { nativeSurfaceStore.values }
    var nativeSearchPosition: [String: String] = [:]
    private var photoPickerDelegate: PhotoPickerDelegate?
    #if DEBUG
    private(set) var isPreview = false
    var previewAction: ((NativeSurface, String, String?) -> Void)?
    var previewAssets: [String: Data] = [:]
    #endif

    func nativeAction(_ surface: NativeSurface, _ action: String, value: String? = nil) {
        guard let current = nativeSurfaces[surface.id], current.instance == surface.instance else { return }
        if action != "close" {
            guard current.kind == "chrome" || current.presented == true else { return }
            if value != nil {
                guard current.sections?.flatMap({ $0.fields ?? [] }).contains(where: { $0.id == action && $0.disabled != true }) == true else { return }
            } else {
                var controls: [NativeAction] = current.sections?.flatMap { $0.actions ?? [] } ?? []
                controls.append(contentsOf: current.menu ?? [])
                controls.append(contentsOf: current.titleMenu ?? [])
                controls.append(contentsOf: current.bottom ?? [])
                controls.append(contentsOf: [current.primary, current.leading, current.pin].compactMap { $0 })
                guard controls.contains(where: { $0.id == action && $0.disabled != true }) else { return }
            }
        }
        var detail = ["surface": surface.id, "instance": surface.instance, "action": action]
        if surface.kind == "search", action == "query" { nativeSearchPosition.removeValue(forKey: surface.instance) }
        if let value { detail["value"] = value }
        #if DEBUG
        if let previewAction { previewAction(current, action, value); return }
        #endif
        webView?.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('memocard:native-action', {detail: detail}))", arguments: ["detail": detail], in: nil, in: .page, completionHandler: nil)
    }
    #endif
    var pickerTypes: [UTType] = [.folder]
    private var pickerContinuation: CheckedContinuation<URL, Error>?
    private let core: Result<VaultStore, Error>
    var store: VaultStore { get throws { try core.get() } }
    weak var webView: WKWebView?
    private var vaultURL: URL?
    private var configURL: URL?
    private var server: LocalReadServer?
    private var startingServer: LocalReadServer?
    private var mcpAllowsWrites = false
    private var activeMCP: MCPBinding?
    private var mcpGeneration = UUID()
    private var vaultGeneration = UUID()
    private var vaultID: String?
    private var openingVault = false
    private var selectingVault = false
    private var uiReady = false
    private var pendingNoteURL: URL?
    private var presenter: VaultPresenter?
    private var startTask: Task<Void, Never>?
    private var startupError: Error?
    var vaultOpenCheckpoint: (@MainActor (VaultStore) async throws -> Void)?
    private let defaults: UserDefaults
    private let mcpOperations: Set<String> = ["getStatus", "queryNotes", "getNote", "listTags", "getTrash", "getTrashedNote", "createNote", "updateNote", "deleteNote", "restoreNote"]
    private struct MCPBinding: Equatable {
        let generation: UUID
        let vaultGeneration: UUID
        let vaultID: String
        let instanceID: String
    }

    #if DEBUG && os(iOS)
    // Layout previews use fixed surfaces without opening a vault or starting services.
    init(previewSurfaces: [String: NativeSurface]) {
        defaults = .standard
        core = .failure(CocoaError(.featureUnsupported))
        isPreview = true
        for surface in previewSurfaces.values { nativeSurfaceStore.update(surface) }
    }
    #endif

    init(defaults: UserDefaults = .standard, localDataURL: URL? = nil) {
        self.defaults = defaults
        #if DEBUG && os(iOS)
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            core = .failure(CocoaError(.featureUnsupported))
            isPreview = true
            return
        }
        #endif
        let local = localDataURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MemoCard", isDirectory: true)
        core = Result { try VaultStore(localDataURL: local) }
        startTask = Task { [weak self] in
            guard let self, let bookmark = defaults.data(forKey: "vaultBookmark") else { return }
            let generation = beginVaultOpen()
            var restored: URL?
            do {
                let url = try restore(bookmark)
                restored = url
                try await store.open(url: url, create: false, binding: generation)
                try await vaultOpenCheckpoint?(store)
                let info = try await coreStatus()
                guard vaultGeneration == generation else { throw fault("CANCELLED", "笔记库选择已变化") }
                guard let id = info["vaultId"] as? String else { throw fault("STORE_UNAVAILABLE", "笔记库身份不可用") }
                vaultURL = url; vaultID = id; openingVault = false
                restored = nil
                watch(url)
                #if os(macOS)
                if defaults.bool(forKey: "mcpEnabled") { try? await enableServer(allowPicker: false) }
                #endif
            } catch {
                restored?.stopAccessingSecurityScopedResource()
                if vaultGeneration == generation { startupError = error; openingVault = false }
            }
        }
    }

    var platform: String {
        #if os(macOS)
        return "mac"
        #else
        return "ios"
        #endif
    }
    var hostCapabilities: [String] {
        var operations = ["selectVault", "pickImage", "openExternal", "uiReady"]
        #if os(macOS)
        operations += ["setMCPEnabled", "openWeb"]
        #endif
        return operations
    }

    func handle(_ request: [String: Any]) async -> [String: Any] {
        do {
            guard request["version"] as? Int == 1, request["requestId"] as? String != nil,
                  let operation = request["operation"] as? String,
                  let params = request["params"] as? [String: Any] else { throw fault("INVALID_ARGUMENT", "请求格式不正确") }
            #if os(iOS)
            if operation == "updateNativeSurface" {
                if params["remove"] as? Bool == true {
                    if let id = params["id"] as? String, let instance = params["instance"] as? String,
                       let current = nativeSurfaceStore.remove(id: id, instance: instance) {
                        nativeSearchPosition.removeValue(forKey: current.instance)
                    }
                } else {
                    let surface = try JSONDecoder().decode(NativeSurface.self, from: JSONSerialization.data(withJSONObject: params))
                    nativeSurfaceStore.update(surface)
                }
                return ["ok": true, "data": [:]]
            }
            #endif
            await startTask?.value
            let data: Any
            switch operation {
            case "getEnvironment": data = ["platform": platform, "phase": "M1", "storage": "native", "mcpEnabled": server != nil, "mcpWritesEnabled": mcpAllowsWrites, "vaultBinding": vaultGeneration.uuidString.lowercased(), "capabilities": hostCapabilities]
            case "uiReady":
                uiReady = true
                await deliverPendingNote()
                data = ["ready": true]
            case "selectVault":
                guard !selectingVault else { throw fault("BUSY", "请先完成当前笔记库选择") }
                selectingVault = true
                defer { selectingVault = false }
                let create = params["create"] as? Bool ?? false
                guard !create || platform == "mac" else { throw fault("INVALID_ARGUMENT", "请先在 Mac 创建笔记库") }
                let url = try await pick(types: [.folder], title: create ? "选择用于创建测试笔记库的空文件夹" : "选择 MemoCard 笔记库", createDirectories: create)
                let bookmark = try authorize(url)
                let generation = beginVaultOpen()
                defaults.removeObject(forKey: "vaultBookmark")
                do {
                    try await store.open(url: url, create: create, binding: generation)
                    try await vaultOpenCheckpoint?(store)
                    let info = try await coreStatus()
                    guard vaultGeneration == generation else { throw fault("CANCELLED", "笔记库选择已变化") }
                    guard let id = info["vaultId"] as? String else { throw fault("STORE_UNAVAILABLE", "笔记库身份不可用") }
                    vaultURL = url; vaultID = id; openingVault = false
                } catch {
                    url.stopAccessingSecurityScopedResource()
                    if vaultGeneration == generation { startupError = error; openingVault = false }
                    throw error
                }
                defaults.set(bookmark, forKey: "vaultBookmark")
                startupError = nil
                watch(url)
                #if os(macOS)
                if defaults.bool(forKey: "mcpEnabled") { try? await enableServer(allowPicker: false) }
                #endif
                data = try await status()
                await deliverPendingNote()
                notify("statusChanged")
            case "getStatus": data = try await status(background: params["background"] as? Bool ?? false)
            case "pickImage":
                guard vaultURL != nil, !openingVault else { throw fault("STORE_UNAVAILABLE", "请先选择笔记库") }
                if let binding = params["vaultBinding"] as? String, UUID(uuidString: binding) != vaultGeneration { throw fault("VAULT_CHANGED", "笔记库已切换，请重新选择图片") }
                let generation = vaultGeneration
                let multiple = params["multiple"] as? Bool == true
                #if os(iOS)
                let photo = try await pickPhoto()
                defer { try? FileManager.default.removeItem(at: photo.deletingLastPathComponent()) }
                let urls = [photo]
                #else
                let urls = await pickFiles(types: [.png, .jpeg, .gif, .webP, .heic, .heif, UTType(importedAs: "com.adobe.raw-image")],
                                           title: "选择图片", multiple: multiple)
                #endif
                var attachments: [Any] = []
                var errors: [String] = []
                for url in urls {
                    guard generation == vaultGeneration, !openingVault else { throw fault("CANCELLED", "笔记库已变化，请重新选择图片") }
                    do { attachments.append(try await importImage(url, params: params, generation: generation)) }
                    catch {
                        guard multiple else { throw error }
                        errors.append(url.lastPathComponent + "：" + error.localizedDescription)
                    }
                }
                guard generation == vaultGeneration, !openingVault else { throw fault("CANCELLED", "笔记库已变化，请重新选择图片") }
                if multiple { data = ["attachments": attachments, "errors": errors] as [String: Any] }
                else { data = attachments.first ?? NSNull() }
            case "setMCPEnabled":
                #if os(macOS)
                let enabled = params["enabled"] as? Bool == true
                defaults.set(enabled, forKey: "mcpEnabled")
                if enabled { try await enableServer(allowPicker: true, authorizeWrites: true) } else { MCPAuthorization.revokeWrites(in: defaults); stopServer() }
                data = ["enabled": server != nil, "writesEnabled": mcpAllowsWrites]
                notify("statusChanged")
                #else
                throw fault("INVALID_ARGUMENT", "MCP 只在 Mac 上提供")
                #endif
            case "openWeb":
                #if os(macOS)
                try await openLocalWebService()
                data = ["opened": true]
                #else
                throw fault("INVALID_ARGUMENT", "本机 Web 只在 Mac 上提供")
                #endif
            case "openExternal":
                guard let raw = params["url"] as? String, let url = URL(string: raw), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { throw fault("INVALID_ARGUMENT", "不支持此链接") }
                #if os(macOS)
                NSWorkspace.shared.open(url)
                #else
                await UIApplication.shared.open(url)
                #endif
                data = ["opened": true]
            default:
                data = try await invoke(operation, params)
                if ["saveNote", "updateNoteProperty", "setNotePinned", "setTagPreferences", "setPropertyLayout", "importAttachment"].contains(operation) { notify("notesChanged") }
            }
            return ["ok": true, "data": data]
        } catch {
            #if os(iOS)
            let cocoa = error as NSError
            if cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSUserCancelledError {
                if request["operation"] as? String == "selectVault" { return ["ok": true, "data": ["cancelled": true]] }
                if request["operation"] as? String == "pickImage" { return ["ok": true, "data": NSNull()] }
            }
            #endif
            return failure(error)
        }
    }

    func invoke(_ operation: String, _ params: [String: Any], expectedBinding: UUID? = nil) async throws -> Any {
        guard !openingVault else { throw fault("BUSY", "正在打开笔记库，请稍后重试") }
        if let startupError { throw fault("STORE_UNAVAILABLE", "笔记库授权无法恢复，请重新选择。\(startupError.localizedDescription)") }
        let encoded = try JSONSerialization.data(withJSONObject: params)
        return try JSONSerialization.jsonObject(with: await store.perform(operation: operation, params: encoded, expectedBinding: expectedBinding))
    }
    private func coreStatus() async throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: await store.perform(operation: "getStatus", params: Data("{\"background\":true}".utf8))) as? [String: Any] ?? [:]
    }
    private func beginVaultOpen() -> UUID {
        // Revoke the network capability synchronously, before yielding to the core actor.
        vaultGeneration = UUID()
        openingVault = true
        vaultID = nil
        startupError = nil
        stopServer()
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter); self.presenter = nil }
        vaultURL?.stopAccessingSecurityScopedResource()
        vaultURL = nil
        return vaultGeneration
    }
    func status(background: Bool = true) async throws -> [String: Any] {
        var value = (try await invoke("getStatus", ["background": background])) as? [String: Any] ?? [:]
        value["capabilities"] = (value["capabilities"] as? [String] ?? []) + hostCapabilities
        value["mcpEnabled"] = server != nil
        value["mcpWritesEnabled"] = mcpAllowsWrites
        return value
    }
    func failure(_ error: Error) -> [String: Any] {
        if let e = error as? VaultError { return ["ok": false, "error": ["code": e.code, "message": e.message, "retryable": e.retryable]] }
        let e = error as NSError
        if ["INVALID_ARGUMENT", "UNAUTHORIZED", "NOT_FOUND", "CANCELLED", "BUSY", "STORE_UNAVAILABLE"].contains(e.domain) {
            return ["ok": false, "error": ["code": e.domain, "message": e.localizedDescription, "retryable": e.domain == "STORE_UNAVAILABLE" || e.domain == "BUSY"]]
        }
        return ["ok": false, "error": ["code": "STORE_UNAVAILABLE", "message": error.localizedDescription, "retryable": true]]
    }
    func fault(_ code: String, _ message: String) -> NSError { NSError(domain: code, code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }

    func notify(_ type: String) {
        webView?.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('memocard:event', {detail: detail}))", arguments: ["detail": ["type": type]], in: nil, in: .page, completionHandler: nil)
    }
    func openNote(_ url: URL) {
        #if os(macOS)
        if url.scheme == "memocard", url.host == "web", url.path.isEmpty || url.path == "/" {
            Task {
                await startTask?.value
                do { try await openLocalWebService() }
                catch {
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = "暂时无法打开本机 Web"
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            }
            return
        }
        #endif
        guard url.scheme == "memocard", url.host == "note", let id = url.pathComponents.last, UUID(uuidString: id) != nil else { return }
        pendingNoteURL = url
        Task {
            await startTask?.value
            await deliverPendingNote()
        }
    }
    func webContentWillLoad() {
        uiReady = false
        #if os(iOS)
        nativeSurfaceStore.removeAll()
        nativeSearchPosition = [:]
        #endif
    }
    private func deliverPendingNote() async {
        guard uiReady, !openingVault, let url = pendingNoteURL, let webView else { return }
        let generation = vaultGeneration
        let linkedVault = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "vault" })?.value
        guard let current = try? await status(), let currentID = current["vaultId"] as? String,
              currentID == linkedVault, uiReady, !openingVault, generation == vaultGeneration,
              pendingNoteURL == url, let id = url.pathComponents.last else { return }
        webView.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('memocard:open-note', {detail: {id}}))", arguments: ["id": id], in: nil, in: .page) { [weak self] result in
            guard case .success = result, let self, self.pendingNoteURL == url,
                  self.vaultGeneration == generation, self.uiReady else { return }
            self.pendingNoteURL = nil
        }
    }
    private func watch(_ url: URL) {
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        let watcher = VaultPresenter(url: url) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let store = try? self.store { await store.invalidateSnapshot() }
                self.notify("notesChanged")
            }
        }
        presenter = watcher
        NSFileCoordinator.addFilePresenter(watcher)
    }

    #if os(macOS)
    private func openLocalWebService() async throws {
        let command = URL(string: "memocard-service://open-web")!
        guard NSWorkspace.shared.open(command) else {
            throw fault("STORE_UNAVAILABLE", "无法打开 MemoCard 本机服务，请确认已完成安装")
        }
    }
    #endif
    private func authorize(_ url: URL) throws -> Data {
        guard url.startAccessingSecurityScopedResource() else { throw fault("UNAUTHORIZED", "无法访问所选文件夹，请重新授权") }
        do {
            #if os(macOS)
            return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            #else
            return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            #endif
        } catch { url.stopAccessingSecurityScopedResource(); throw error }
    }
    private func restore(_ bookmark: Data) throws -> URL {
        var stale = false
        #if os(macOS)
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
        guard !stale, url.startAccessingSecurityScopedResource() else { throw fault("UNAUTHORIZED", "文件夹授权已失效") }
        return url
    }
    private func importImage(_ url: URL, params: [String: Any], generation: UUID) async throws -> Any {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let imageData = try await Self.readImage(url)
        guard generation == vaultGeneration, !openingVault else { throw fault("CANCELLED", "笔记库已变化，请重新选择图片") }
        if url.pathExtension.lowercased() == "dng" {
            let imported = try await store.importDNG(imageData, params: JSONSerialization.data(withJSONObject: params), expectedBinding: generation)
            guard generation == vaultGeneration, !openingVault else { throw fault("CANCELLED", "笔记库已变化，请重新选择图片") }
            return try JSONSerialization.jsonObject(with: imported)
        }
        var attachment: [String: Any] = ["name": url.lastPathComponent, "base64": imageData.base64EncodedString()]
        if let noteID = params["noteId"] { attachment["noteId"] = noteID }
        if let notePath = params["notePath"] { attachment["notePath"] = notePath }
        if let vaultID = params["vaultId"] { attachment["vaultId"] = vaultID }
        if let binding = params["vaultBinding"] { attachment["vaultBinding"] = binding }
        return try await invoke("importAttachment", attachment, expectedBinding: generation)
    }

    private func pick(types: [UTType], title: String, createDirectories: Bool = false) async throws -> URL {
        #if os(macOS)
        guard let url = await pickFiles(types: types, title: title, createDirectories: createDirectories, multiple: false).first else {
            throw fault("CANCELLED", "已取消选择")
        }
        return url
        #else
        guard pickerContinuation == nil, photoPickerDelegate == nil else { throw fault("BUSY", "请先完成当前选择") }
        return try await withCheckedThrowingContinuation { continuation in
            pickerTypes = types; pickerContinuation = continuation; showPicker = true
        }
        #endif
    }
    #if os(macOS)
    private func pickFiles(types: [UTType], title: String, createDirectories: Bool = false, multiple: Bool) async -> [URL] {
        await withCheckedContinuation { continuation in
            let panel = NSOpenPanel()
            panel.title = title; panel.canChooseDirectories = types.contains(.folder); panel.canChooseFiles = !panel.canChooseDirectories
            panel.canCreateDirectories = createDirectories; panel.allowsMultipleSelection = multiple
            if !panel.canChooseDirectories { panel.allowedContentTypes = types }
            panel.begin { response in continuation.resume(returning: response == .OK ? panel.urls : []) }
        }
    }
    #endif

    func finishPicker(_ result: Result<URL, Error>) {
        showPicker = false
        pickerContinuation?.resume(with: result)
        pickerContinuation = nil
    }

    #if os(iOS)
    private func pickPhoto() async throws -> URL {
        guard pickerContinuation == nil, photoPickerDelegate == nil else { throw fault("BUSY", "请先完成当前选择") }
        guard var presenter = webView?.window?.rootViewController else { throw fault("STORE_UNAVAILABLE", "无法打开相册，请重试") }
        while let presented = presenter.presentedViewController { presenter = presented }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoPickerDelegate { [weak self] result in
                self?.photoPickerDelegate = nil
                continuation.resume(with: result)
            }
            photoPickerDelegate = delegate
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.selectionLimit = 1
            configuration.preferredAssetRepresentationMode = .compatible
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = delegate
            presenter.present(picker, animated: true) { picker.presentationController?.delegate = delegate }
        }
    }
    #endif

    private func stopServer() {
        mcpGeneration = UUID()
        activeMCP = nil
        mcpAllowsWrites = false
        server?.stop(); server = nil
        startingServer?.stop(); startingServer = nil
        configURL?.stopAccessingSecurityScopedResource(); configURL = nil
    }
    private func requireEnableAttempt(_ generation: UUID, vaultGeneration: UUID) throws {
        guard generation == mcpGeneration, vaultGeneration == self.vaultGeneration,
              defaults.bool(forKey: "mcpEnabled"), !openingVault, vaultURL != nil else {
            throw fault("CANCELLED", "MCP 启用请求已取消或笔记库已变化")
        }
    }
    private func validatedMCPDirectory(_ directory: URL, vaultURL: URL) throws -> URL {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let vaultRoot = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        guard root.path != vaultRoot.path, !root.path.hasPrefix(vaultRoot.path + "/") else {
            throw fault("INVALID_ARGUMENT", "连接配置必须保存在笔记库之外")
        }
        let metadata: URLResourceValues
        do { metadata = try root.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey]) }
        catch { throw fault("INVALID_ARGUMENT", "无法验证配置目录，请重新选择本机文件夹") }
        // Foundation omits this resource value for ordinary local directories.
        // Resource lookup errors still throw; the dedicated iCloud query supplies the local fallback.
        guard metadata.isDirectory == true, metadata.isUbiquitousItem != true,
              !FileManager.default.isUbiquitousItem(at: root),
              !root.path.contains("/Library/Mobile Documents/") else {
            throw fault("INVALID_ARGUMENT", "无法确认所选目录是本机目录，请选择 iCloud 之外的本机文件夹")
        }
        var ancestor = root
        while ancestor.path != "/" {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) {
                throw fault("INVALID_ARGUMENT", "连接配置不能放在 Git 仓库中")
            }
            ancestor.deleteLastPathComponent()
        }
        return root
    }
    private func restoredMCPDirectory(vaultURL: URL) -> URL? {
        guard let bookmark = defaults.data(forKey: "mcpDirectoryBookmark") else { return nil }
        var directory: URL?
        do {
            let restored = try restore(bookmark)
            directory = restored
            _ = try validatedMCPDirectory(restored, vaultURL: vaultURL)
            return restored
        } catch {
            directory?.stopAccessingSecurityScopedResource()
            defaults.removeObject(forKey: "mcpDirectoryBookmark")
            return nil
        }
    }
    private func enableServer(allowPicker: Bool, authorizeWrites: Bool = false) async throws {
        guard !openingVault, let vaultURL, let selectedID = vaultID else {
            throw fault("STORE_UNAVAILABLE", "请先完成笔记库选择")
        }
        let allowsWrites = authorizeWrites || MCPAuthorization.allowsWrites(in: defaults)
        stopServer()
        let generation = mcpGeneration, selectedGeneration = vaultGeneration
        try requireEnableAttempt(generation, vaultGeneration: selectedGeneration)
        let info = try await coreStatus()
        try requireEnableAttempt(generation, vaultGeneration: selectedGeneration)
        guard info["vaultId"] as? String == selectedID else { throw fault("UNAUTHORIZED", "笔记库身份已变化") }
        let directory: URL
        var newBookmark: Data?
        if let restored = restoredMCPDirectory(vaultURL: vaultURL) { directory = restored }
        else {
            guard allowPicker else { throw fault("UNAUTHORIZED", "请在 MCP 设置中重新选择本机配置目录") }
            directory = try await pick(types: [.folder], title: "选择 MCP 配置目录（笔记库和代码仓库之外）", createDirectories: true)
            try requireEnableAttempt(generation, vaultGeneration: selectedGeneration)
            newBookmark = try authorize(directory)
        }
        var service: LocalReadServer?
        do {
            try requireEnableAttempt(generation, vaultGeneration: selectedGeneration)
            _ = try validatedMCPDirectory(directory, vaultURL: vaultURL)
            let candidate = LocalReadServer(vaultId: selectedID, allowsWrites: allowsWrites) { [weak self] operation, params in
                guard let self else { return ["ok": false, "error": ["code": "APP_NOT_RUNNING", "message": "应用已退出", "retryable": true]] }
                return await self.mcpRequest(operation, params, generation: generation, vaultGeneration: selectedGeneration, vaultID: selectedID)
            }
            service = candidate; startingServer = candidate
            let configuration = try await candidate.start()
            try requireEnableAttempt(generation, vaultGeneration: selectedGeneration)
            guard configuration.vaultId == selectedID else { throw fault("UNAUTHORIZED", "连接配置身份无效") }
            let instanceID = configuration.instanceId
            let root = try validatedMCPDirectory(directory, vaultURL: vaultURL)
            let file = root.appendingPathComponent("connection.json")
            let temporary = root.appendingPathComponent(".connection-\(UUID().uuidString).tmp")
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(configuration)
                guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw fault("STORE_UNAVAILABLE", "无法写入连接配置") }
                if FileManager.default.fileExists(atPath: file.path) {
                    guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                        throw fault("INVALID_ARGUMENT", "连接配置不能使用符号链接")
                    }
                    _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary, options: .usingNewMetadataOnly)
                } else { try FileManager.default.moveItem(at: temporary, to: file) }
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                if generation == mcpGeneration { defaults.removeObject(forKey: "mcpDirectoryBookmark") }
                throw error
            }
            // No suspension between persistence and publication of this exact server binding.
            if let newBookmark { defaults.set(newBookmark, forKey: "mcpDirectoryBookmark") }
            if authorizeWrites { MCPAuthorization.grantWrites(in: defaults) }
            server = candidate; startingServer = nil; configURL = directory
            mcpAllowsWrites = allowsWrites
            activeMCP = MCPBinding(generation: generation, vaultGeneration: selectedGeneration, vaultID: selectedID, instanceID: instanceID)
        } catch {
            service?.stop()
            if startingServer === service { startingServer = nil }
            directory.stopAccessingSecurityScopedResource()
            // Do not leave a rejected directory bookmark trapping the next explicit enable attempt.
            if (error as NSError).domain == "INVALID_ARGUMENT" { defaults.removeObject(forKey: "mcpDirectoryBookmark") }
            throw error
        }
    }
    private func requireActiveMCP(generation: UUID, vaultGeneration: UUID, vaultID: String) throws -> MCPBinding {
        guard let binding = activeMCP, server != nil, !openingVault,
              binding.generation == generation, generation == mcpGeneration,
              binding.vaultGeneration == vaultGeneration, vaultGeneration == self.vaultGeneration,
              binding.vaultID == vaultID, self.vaultID == vaultID,
              defaults.bool(forKey: "mcpEnabled") else { throw fault("UNAUTHORIZED", "MCP 连接授权已失效") }
        return binding
    }
    private func mcpRequest(_ operation: String, _ params: [String: Any], generation: UUID, vaultGeneration: UUID, vaultID: String) async -> [String: Any] {
        guard mcpOperations.contains(operation), params["deleted"] as? Bool != true else { return failure(fault("UNAUTHORIZED", "不允许此 MCP 操作")) }
        do {
            let binding = try requireActiveMCP(generation: generation, vaultGeneration: vaultGeneration, vaultID: vaultID)
            if ["createNote", "updateNote", "deleteNote", "restoreNote"].contains(operation) {
                guard mcpAllowsWrites, MCPAuthorization.allowsWrites(in: defaults) else { throw VaultError(code: "WRITE_DISABLED", message: "请先明确开启 MCP 写入权限。") }
                guard let expected = params["binding"] as? [String: Any],
                      expected["vaultId"] as? String == binding.vaultID,
                      expected["instanceId"] as? String == binding.instanceID else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库实例已变化，请重新读取后再写入。") }
            }
            var data = try await invoke(operation, params, expectedBinding: vaultGeneration)
            let current = try requireActiveMCP(generation: generation, vaultGeneration: vaultGeneration, vaultID: vaultID)
            guard current == binding else { throw fault("UNAUTHORIZED", "MCP 实例已变化，请重新连接") }
            if operation == "getNote", let note = data as? [String: Any], note["deletedAt"] != nil && !(note["deletedAt"] is NSNull) { throw fault("NOT_FOUND", "笔记已删除") }
            if operation == "getStatus", var status = data as? [String: Any] {
                status["capabilities"] = mcpOperations.filter { mcpAllowsWrites || !["createNote", "updateNote", "deleteNote", "restoreNote"].contains($0) }.sorted()
                data = status
            }
            if ["createNote", "updateNote", "deleteNote", "restoreNote"].contains(operation) { notify("notesChanged") }
            return ["ok": true, "data": data]
        } catch { return failure(error) }
    }
    private nonisolated static func readImage(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let maximum = 20 * 1024 * 1024
            func invalidImage() -> NSError {
                NSError(domain: "INVALID_ARGUMENT", code: 1, userInfo: [NSLocalizedDescriptionKey: "请选择 20 MB 以内的普通图片文件"])
            }
            var result: Result<Data, Error>?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, error: &coordinationError) { coordinated in
                result = Result {
                    let metadata = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    if url.pathExtension.lowercased() == "dng" {
                        guard metadata.isRegularFile == true else { throw CocoaError(.fileReadInvalidFileName) }
                        return try Data(contentsOf: coordinated, options: .alwaysMapped)
                    }
                    guard metadata.isRegularFile == true, let size = metadata.fileSize, size > 0, size <= maximum else { throw invalidImage() }
                    let handle = try FileHandle(forReadingFrom: coordinated)
                    defer { try? handle.close() }
                    var bytes = Data()
                    // Bound the read itself, even if another writer grows the file after metadata inspection.
                    while bytes.count <= maximum {
                        let chunk = try handle.read(upToCount: min(64 * 1024, maximum + 1 - bytes.count)) ?? Data()
                        if chunk.isEmpty { break }
                        bytes.append(chunk)
                    }
                    guard !bytes.isEmpty, bytes.count <= maximum else { throw invalidImage() }
                    return bytes
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw invalidImage() }
            return try result.get()
        }.value
    }
}

#if os(iOS)
@MainActor
private final class PhotoPickerDelegate: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private var completion: ((Result<URL, Error>) -> Void)?
    init(completion: @escaping (Result<URL, Error>) -> Void) { self.completion = completion }

    private func finish(_ result: Result<URL, Error>) {
        guard let completion else {
            if case .success(let url) = result { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            return
        }
        self.completion = nil
        completion(result)
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(.failure(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)))
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true) { self.finish(.failure(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))) }
            return
        }
        picker.isModalInPresentation = true
        provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
            let result = Result<URL, Error> {
                if let error { throw error }
                guard let url else { throw NSError(domain: "INVALID_ARGUMENT", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取所选照片，请重试"]) }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                do {
                    let destination = directory.appendingPathComponent(url.lastPathComponent)
                    try FileManager.default.copyItem(at: url, to: destination)
                    return destination
                } catch { try? FileManager.default.removeItem(at: directory); throw error }
            }
            Task { @MainActor in
                picker.dismiss(animated: true) { self.finish(result) }
            }
        }
    }
}
#endif

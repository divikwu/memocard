import AppKit
import Foundation
import MapKit
import MemoCardCore
import MemoCardLocalWeb
import OSLog

@MainActor
final class ServiceHost {
    private static let vaultLogger = Logger(subsystem: "dev.divikwu.memocard.service", category: "VaultSelection")
    private static let reselectVault = "请通过「切换笔记库…」或「打开已有笔记库」重新选择原文件夹。"
    private static let cardThumbnailCacheURL = URL.cachesDirectory.appending(path: "MemoCardCardThumbnails-v1", directoryHint: .isDirectory)

    private let defaults: UserDefaults
    private let localDataURL: URL
    private let mcpDirectoryPicker: @MainActor (String, MCPAccess) async throws -> URL
    private let emptyStore: VaultStore
    private var webVault: ServiceVaultSession?
    private var store: VaultStore { webVault?.store ?? emptyStore }
    private var vaultURL: URL? { webVault?.url }
    private var vaultID: String? { webVault?.id }
    private var vaultGeneration: UUID { webVault?.binding ?? webBinding }
    private var webBinding = UUID()
    private var vaultAttempt = UUID()
    private var webServer: LocalWebServer?
    private var startingWebServer: LocalWebServer?
    private var webStartTask: Task<Void, Error>?
    private var webAuthorizationEpoch = 0
    private var selectingVault = false
    private var restoreTask: Task<Void, Never>?
    private var vaultRegistry: VaultRegistry
    private let mcp: ServiceMCPVaults
    private(set) var mcpDirectory: URL?
    private var mcpAttempt = UUID()
    private var mcpSelection = UUID()
    // Tests can suspend a host start without depending on actor or listener timing.
    var mcpStartCheckpoint: (@MainActor () async -> Void)?
    var vaultRestoreCheckpoint: (@MainActor (VaultStore) async throws -> Void)?
    var stateChanged: (() -> Void)?
    var openMapItem: (MKMapItem) -> Bool = { $0.openInMaps(launchOptions: nil) }
    var lookupPhotoPlace: @MainActor (CLLocation) async throws -> String? = { location in
        if #available(macOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location),
                  let item = try await request.mapItems.first else { return nil }
            return PhotoInfo.placeName(city: item.addressRepresentations?.cityName, detail: item.name ?? item.address?.shortAddress)
        }
        let result = try await CLGeocoder().reverseGeocodeLocation(location).first
        return PhotoInfo.placeName(city: result?.locality, detail: result?.areasOfInterest?.first ?? result?.name ?? result?.thoroughfare)
    }

    init(defaults: UserDefaults = .standard, localDataURL: URL? = nil,
         mcpDirectoryPicker: (@MainActor (String, MCPAccess) async throws -> URL)? = nil) throws {
        self.defaults = defaults
        self.mcpDirectoryPicker = mcpDirectoryPicker ?? Self.pickMCPDirectory
        self.localDataURL = localDataURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoCard", isDirectory: true)
        mcp = ServiceMCPVaults(defaults: defaults)
        emptyStore = try VaultStore(localDataURL: self.localDataURL, cardThumbnailCacheURL: Self.cardThumbnailCacheURL)
        let records = (defaults.data(forKey: "vaultBookmarks").flatMap { try? JSONDecoder().decode([StoredVaultRecord].self, from: $0) }) ?? []
        vaultRegistry = VaultRegistry(records: records, activeID: defaults.string(forKey: "activeVaultID"))
        let attempt = vaultAttempt, restore = mcpAttempt
        restoreTask = Task { [weak self] in
            guard let self else { return }
            await self.restoreVault(attempt: attempt)
            guard self.mcpAttempt == restore else { return }
            self.mcp.migrateLegacy(attempt == self.vaultAttempt ? self.webVault : nil)
            await self.restoreMCP()
        }
    }

    var currentVaultName: String { vaultURL?.lastPathComponent ?? "未选择笔记库" }
    var webRunning: Bool { webServer != nil }
    var mcpRunning: Bool { mcp.running }
    var mcpWritesEnabled: Bool { mcp.writesEnabled }
    var mcpWriteConsent: Bool { mcp.hasWriteConsent }
    var mcpOnlineCount: Int { mcp.onlineCount }
    var mcpGrantCount: Int { mcp.grantCount }
    func mcpAccess(for id: String) -> MCPAccess { mcp.access(for: id) }
    func mcpOnline(_ id: String) -> Bool { mcp.session(for: id) != nil }
    var mcpEnabled: Bool { defaults.bool(forKey: "mcpEnabled") }
    var registeredVaults: [(id: String, name: String, active: Bool)] { vaultRegistry.listed }
    // An independent MCP grant must remain manageable after its Web shortcut is removed.
    var mcpVaults: [StoredVaultRecord] {
        vaultRegistry.records + mcp.grantedRecords.filter { vaultRegistry.record(id: $0.id) == nil }
    }
    private var webRestartFile: URL { localDataURL.appendingPathComponent("LocalWeb/restart.json") }

    func waitUntilRestored() async { await restoreTask?.value }

    func openWeb() async throws {
        try openBrowser(try await launchURL())
    }

    func openNote(_ link: URL) async throws {
        if let url = try await noteLaunchURL(for: link) { try openBrowser(url) }
    }

    private func openBrowser(_ url: URL) throws {
        guard NSWorkspace.shared.open(url) else { throw fault("STORE_UNAVAILABLE", "无法打开浏览器，请重试") }
        stateChanged?()
    }

    func copyWebLink() async throws {
        let url = try await launchURL()
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(url.absoluteString, forType: .string) else {
            throw fault("STORE_UNAVAILABLE", "无法复制访问链接，请重试")
        }
        stateChanged?()
    }

    func stopWeb(preservingSessions: Bool = false) {
        webAuthorizationEpoch &+= 1
        webServer?.stop(preservingSessions: preservingSessions)
        startingWebServer?.stop(preservingSessions: preservingSessions)
        webServer = nil
        startingWebServer = nil
        webStartTask = nil
        stateChanged?()
    }

    func shutdown() {
        vaultAttempt = UUID()
        stopMCP()
        stopWeb(preservingSessions: true)
        webVault = nil
    }

    func chooseVault(create: Bool) async throws {
        _ = try await selectVault(create: create, reconnect: false)
    }

    func chooseRegisteredVault(id: String) async throws {
        _ = try await activateVault(id: id, reconnect: false)
    }

    func removeVaultRecord(id: String) throws {
        guard !selectingVault else { throw fault("BUSY", "请先完成当前笔记库选择") }
        guard id != vaultID, id != vaultRegistry.activeID else {
            throw fault("INVALID_ARGUMENT", "请先切换到其他笔记库，再移除当前笔记库的记录。")
        }
        var next = vaultRegistry
        guard next.removeInactive(id: id) else { throw fault("NOT_FOUND", "找不到这条笔记库记录。") }
        defaults.set(try JSONEncoder().encode(next.records), forKey: "vaultBookmarks")
        vaultRegistry = next
        stateChanged?()
    }

    private func restoreVault(attempt: UUID) async {
        guard attempt == vaultAttempt else { return }
        let record = vaultRegistry.activeID.flatMap { vaultRegistry.record(id: $0) }
        let bookmark = record?.bookmark ?? defaults.data(forKey: "vaultBookmark")
        guard let bookmark else { return }
        var restored: URL?
        var pendingStore: VaultStore?
        do {
            let (url, updatedBookmark) = try restore(bookmark, renewIfStale: true)
            restored = url
            let candidate = try VaultStore(localDataURL: localDataURL, cardThumbnailCacheURL: Self.cardThumbnailCacheURL)
            pendingStore = candidate
            let resumedBinding = record.flatMap { LocalWebServer.restoredBinding(from: webRestartFile, vaultID: $0.id) }
            let generation = resumedBinding ?? UUID()
            try await candidate.open(url: url, create: false, binding: generation, expectedVaultID: record?.id)
            try await vaultRestoreCheckpoint?(candidate)
            guard attempt == vaultAttempt else { throw fault("CANCELLED", "笔记库恢复已被新的选择取代") }
            let status = try await status(of: candidate, binding: generation)
            guard attempt == vaultAttempt else { throw fault("CANCELLED", "笔记库恢复已被新的选择取代") }
            guard let id = status["vaultId"] as? String else { throw fault("STORE_UNAVAILABLE", "笔记库身份不可用") }
            guard let scope = status["draftScope"] as? String else { throw fault("STORE_UNAVAILABLE", "笔记库目录身份不可用") }
            webVault = ServiceVaultSession(store: candidate, url: url, id: id, scope: scope, binding: generation, bookmark: updatedBookmark)
            pendingStore = nil
            webBinding = generation
            rememberVault(id: id, name: url.lastPathComponent, bookmark: updatedBookmark)
            restored = nil
            stateChanged?()
        } catch {
            if let pendingStore { await pendingStore.close() }
            restored?.stopAccessingSecurityScopedResource()
            guard attempt == vaultAttempt else { return }
            defaults.removeObject(forKey: "vaultBookmark")
            defaults.removeObject(forKey: "activeVaultID")
            vaultRegistry.clearActive()
            stateChanged?()
        }
    }

    func startWeb() async throws {
        await waitUntilRestored()
        if webServer != nil { return }
        if let webStartTask { return try await webStartTask.value }
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("Web", isDirectory: true) else {
            throw fault("STORE_UNAVAILABLE", "应用内的网页资源不可用，请重新安装")
        }
        let scope = vaultID.map { LocalWebServer.VaultScope(id: $0, binding: webBinding) }
        let candidate = LocalWebServer(resourceRoot: root, authorizationEpoch: webAuthorizationEpoch,
                                       restartFile: webRestartFile, vaultScope: scope, handler: { [weak self] request in
            guard let self else { return Self.failure(Self.fault("APP_NOT_RUNNING", "菜单栏服务已退出")) }
            return await self.webRequest(request)
        }, assetHandler: { [weak self] path in
            guard let self else { throw Self.fault("APP_NOT_RUNNING", "菜单栏服务已退出") }
            return try await self.webAsset(path)
        }, coverHandler: { [weak self] path, resource in
            guard let self else { throw Self.fault("APP_NOT_RUNNING", "菜单栏服务已退出") }
            do { return try await self.webCoverPreview(path, resource: resource) }
            catch let error as VaultError where error.code == "FILE_PENDING" { throw LocalWebServer.AssetError.pendingDownload }
        })
        startingWebServer = candidate
        let task = Task { @MainActor in
            defer {
                if startingWebServer === candidate {
                    startingWebServer = nil
                    webStartTask = nil
                }
            }
            do {
                _ = try await candidate.start()
                guard startingWebServer === candidate else { throw fault("APP_NOT_RUNNING", "本机 Web 已停止") }
                webServer = candidate
                stateChanged?()
            } catch {
                candidate.stop()
                throw error
            }
        }
        webStartTask = task
        try await task.value
    }

    private func launchURL() async throws -> URL {
        try await startWeb()
        guard let webServer else { throw fault("STORE_UNAVAILABLE", "本机 Web 尚未启动") }
        return try await webServer.makeLaunchURL()
    }

    func noteLaunchURL(for link: URL) async throws -> URL? {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme == "memocard", parts.host == "note", parts.user == nil,
              parts.password == nil, parts.port == nil, parts.fragment == nil,
              let noteID = UUID(uuidString: String(parts.path.dropFirst())),
              parts.queryItems?.count == 1, let vault = parts.queryItems?.first,
              vault.name == "vault", let value = vault.value, let linkedVault = UUID(uuidString: value)
        else { return nil }

        try await startWeb()
        guard let webServer, !selectingVault, let vaultID, UUID(uuidString: vaultID) == linkedVault else {
            throw fault("VAULT_CHANGED", "请在菜单栏切换到链接对应的笔记库，再打开这篇笔记。")
        }
        return try await webServer.makeLaunchURL(note: (noteID, .init(id: vaultID, binding: webBinding)))
    }

    private let webOperations: Set<String> = [
        "getPhotoMap", "getPhotoPlace", "openPhotoMap",
        "getEnvironment", "getStatus", "selectVault", "listVaults", "activateVault", "removeVaultRecord", "listProposals", "reviewProposal", "listHistory", "getRevision", "restoreRevision", "listNotes", "queryNotes", "getNote", "listTags", "listFolders",
        "resolveLink", "getPhotoInfo", "getDrafts", "saveDraft", "dismissDraftReminder", "deleteDraft", "deleteNote", "getTrash", "getTrashedNote", "restoreNote", "permanentlyDeleteNote", "saveNote", "getNotePins", "setNotePinned", "getTagPreferences", "setTagPreferences", "getNoteProperties", "updateNoteProperty", "setNoteCreatedAt", "getPropertyLabels", "renamePropertyLabel", "getPropertyLayout", "setPropertyLayout", "getPropertyIcons", "setPropertyIcon", "importAttachment",
    ]

    private func webRequest(_ request: [String: Any]) async -> [String: Any] {
        do {
            guard request["version"] as? Int == 1, request["requestId"] as? String != nil,
                  let operation = request["operation"] as? String, webOperations.contains(operation),
                  var params = request["params"] as? [String: Any],
                  let requestEpoch = request["_authorizationEpoch"] as? Int else {
                throw fault("INVALID_ARGUMENT", "本机 Web 不支持此操作")
            }
            guard requestEpoch == webAuthorizationEpoch else { throw fault("UNAUTHORIZED", "本机 Web 授权已失效，请重新连接") }
            if operation == "selectVault" {
                let create = params["create"] as? Bool ?? false
                return ["ok": true, "data": try await selectVault(create: create, reconnect: true)]
            }
            if operation == "listVaults" || operation == "removeVaultRecord" {
                if operation == "removeVaultRecord" {
                    guard let id = params["vaultId"] as? String, !id.isEmpty else { throw fault("INVALID_ARGUMENT", "请选择笔记库") }
                    try removeVaultRecord(id: id)
                }
                return ["ok": true, "data": ["vaults": registeredVaults.map { ["vaultId": $0.id, "name": $0.name, "active": $0.active] }]]
            }
            if operation == "activateVault" {
                guard let id = params["vaultId"] as? String else { throw fault("INVALID_ARGUMENT", "请选择笔记库") }
                return ["ok": true, "data": try await activateVault(id: id, reconnect: true)]
            }
            if operation == "getEnvironment" {
                return ["ok": true, "data": [
                    "platform": "web", "phase": "M1", "storage": "local-web", "mcpEnabled": vaultID.map { mcp.session(for: $0) === webVault } ?? false,
                    "mcpWritesEnabled": vaultID.map { mcp.session(for: $0) === webVault && mcp.writesEnabled(for: $0) } ?? false,
                    "webEnabled": true, "vaultBinding": webBinding.uuidString.lowercased(), "capabilities": ["selectVault", "createVault", "listVaults", "activateVault", "removeVaultRecord", "pickImage", "openExternal"],
                ]]
            }
            let selectedStore = store
            let generation = vaultGeneration
            // An MCP-retained store survives A → B → A. Web callers still
            // receive a fresh binding on each activation of that directory.
            if let supplied = params["vaultBinding"] as? String {
                guard UUID(uuidString: supplied) == webBinding else {
                    throw fault("UNAUTHORIZED", "笔记库授权已变化，请重新连接")
                }
                params["vaultBinding"] = generation.uuidString.lowercased()
            }
            let data: Any
            if operation == "getPhotoMap" || operation == "getPhotoPlace" || operation == "openPhotoMap" {
                data = try await photoMap(params, operation: operation, epoch: requestEpoch)
            } else if operation == "importAttachment", let original = request["_dng"] as? Data {
                let imported = try await selectedStore.importDNG(original, params: JSONSerialization.data(withJSONObject: params), expectedBinding: generation)
                data = try JSONSerialization.jsonObject(with: imported)
            } else if operation == "getStatus" {
                var value = try await status(of: selectedStore, binding: vaultURL == nil ? nil : generation, background: params["background"] as? Bool ?? false)
                value["capabilities"] = (value["capabilities"] as? [String] ?? []).filter { webOperations.contains($0) }
                    + ["selectVault", "createVault", "listVaults", "activateVault", "removeVaultRecord", "pickImage", "openExternal"]
                data = value
            } else {
                let encoded = try JSONSerialization.data(withJSONObject: params)
                data = try JSONSerialization.jsonObject(with: await selectedStore.perform(operation: operation, params: encoded, expectedBinding: vaultURL == nil ? nil : generation))
            }
            guard selectedStore === store, generation == vaultGeneration, requestEpoch == webAuthorizationEpoch else {
                throw fault("UNAUTHORIZED", "笔记库已切换，请重新连接")
            }
            return ["ok": true, "data": data]
        } catch { return Self.failure(error) }
    }

    private func photoMap(_ params: [String: Any], operation: String, epoch: Int) async throws -> [String: Any] {
        let generation = vaultGeneration
        guard vaultURL != nil, params["vaultBinding"] as? String == generation.uuidString.lowercased() else {
            throw fault("UNAUTHORIZED", "笔记库授权已变化，请重新打开照片")
        }
        guard let path = params["path"] as? String else { throw fault("INVALID_ARGUMENT", "请选择照片") }
        // Use only the current attachment's coordinates, including any verified supplement.
        let info = try await store.photoInfo(relativePath: path, expectedBinding: generation)
        guard generation == vaultGeneration, epoch == webAuthorizationEpoch else {
            throw fault("UNAUTHORIZED", "笔记库授权已变化，请重新打开照片")
        }
        guard let latitude = info.latitude, let longitude = info.longitude,
              let lat = params["latitude"] as? Double, let lon = params["longitude"] as? Double,
              abs(latitude - lat) < 1e-7, abs(longitude - lon) < 1e-7 else {
            throw fault("INVALID_ARGUMENT", "拍摄坐标不可用或已变化，请重新打开照片")
        }
        let point = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(point) else { throw fault("INVALID_ARGUMENT", "拍摄坐标无效") }
        if operation == "getPhotoPlace" {
            if let place = info.place?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty {
                return ["place": place]
            }
            // Only ask Apple for a display name. Never adopt the returned map item's coordinates.
            let place = try? await lookupPhotoPlace(CLLocation(latitude: latitude, longitude: longitude))
            guard generation == vaultGeneration, epoch == webAuthorizationEpoch else {
                throw fault("UNAUTHORIZED", "笔记库授权已变化，请重新打开照片")
            }
            guard let place, !place.isEmpty else { return [:] }
            return ["place": place]
        }
        if operation == "openPhotoMap" {
            let item: MKMapItem
            if #available(macOS 26, *) {
                item = MKMapItem(location: CLLocation(latitude: latitude, longitude: longitude), address: nil)
            } else {
                item = MKMapItem(placemark: MKPlacemark(coordinate: point))
            }
            item.name = info.place ?? "拍摄地点"
            guard openMapItem(item) else { throw fault("STORE_UNAVAILABLE", "无法打开地图") }
            return [:]
        }

        let options = MKMapSnapshotter.Options()
        let configuration = MKStandardMapConfiguration()
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        options.region = MKCoordinateRegion(center: point, latitudinalMeters: 750, longitudinalMeters: 750)
        options.size = CGSize(width: min(640, max(240, params["width"] as? Int ?? 400)), height: 160)
        options.appearance = NSAppearance(named: params["dark"] as? Bool == true ? .darkAqua : .aqua)
        let snapshot = try await MKMapSnapshotter(options: options).start()
        guard generation == vaultGeneration, epoch == webAuthorizationEpoch else {
            throw fault("UNAUTHORIZED", "笔记库授权已变化，请重新打开照片")
        }
        guard let tiff = snapshot.image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw fault("STORE_UNAVAILABLE", "地图预览暂不可用")
        }
        return ["image": png.base64EncodedString()]
    }

    private func webAsset(_ path: String) async throws -> Data {
        let selectedStore = store
        let generation = vaultGeneration
        let data = try await selectedStore.webImage(relativePath: path, expectedBinding: vaultURL == nil ? nil : generation)
        guard selectedStore === store, generation == vaultGeneration else {
            throw fault("UNAUTHORIZED", "笔记库已切换，请重新连接")
        }
        return data
    }

    private func webCoverPreview(_ path: String, resource: LocalWebServer.CoverResource) async throws -> (Data, String) {
        let selectedStore = store
        let generation = vaultGeneration
        let data: (Data, String)
        func thumbnail(_ edge: Int, crop: CGSize? = nil, fitWidth: Bool = false) async throws -> (Data, String) {
            guard let preview = try await selectedStore.webCardThumbnail(relativePath: path, maxPixels: edge, crop: crop, fitWidth: fitWidth, expectedBinding: generation) else {
                throw fault("NOT_FOUND", "封面预览不可用")
            }
            return preview
        }
        switch resource {
        case .viewerVersion:
            let version = try await selectedStore.webImageVersion(relativePath: path, expectedBinding: generation)
            data = (try JSONEncoder().encode(version), "application/json")
        case .viewerOriginal:
            data = try await selectedStore.webCoverOriginal(relativePath: path, forViewer: true, expectedBinding: generation)
        case .viewerPreview:
            data = try await thumbnail(2560)
        case .bodyAnimation:
            data = try await selectedStore.webCoverOriginal(relativePath: path, forBodyAnimation: true, expectedBinding: generation)
        case .bodyInfo:
            let info = try await selectedStore.webCoverDimensions(relativePath: path, forBody: true, expectedBinding: generation)
            data = (try JSONEncoder().encode(info), "application/json")
        case let .body(width):
            data = try await thumbnail(width, fitWidth: true)
        case .original:
            data = try await selectedStore.webCoverOriginal(relativePath: path, expectedBinding: generation)
        case let .dimensions(crops):
            let dimensions = try await selectedStore.webCoverDimensions(relativePath: path, crops: crops, expectedBinding: generation)
            data = (try JSONEncoder().encode(dimensions), "application/json")
        case let .thumbnail(edge):
            data = try await thumbnail(edge)
        case let .crop(width, height):
            data = try await thumbnail(max(width, height), crop: CGSize(width: width, height: height))
        }
        guard selectedStore === store, generation == vaultGeneration else {
            throw fault("UNAUTHORIZED", "笔记库已切换，请重新连接")
        }
        return data
    }

    private func selectVault(create: Bool, reconnect: Bool) async throws -> [String: Any] {
        guard !selectingVault else { throw fault("BUSY", "请先完成当前笔记库选择") }
        selectingVault = true
        defer { selectingVault = false }

        let selected: URL
        do { selected = try await pickVault(create: create) }
        catch let error as NSError where error.domain == "CANCELLED" { return ["cancelled": true] }

        let name = selected.lastPathComponent
        let bookmark: Data
        do { bookmark = try authorize(selected) }
        catch {
            logVaultFailure("authorize folder", error)
            throw fault("UNAUTHORIZED", "无法取得「\(name)」的文件夹访问权限。请确认文件夹可读写，然后重新选择它。")
        }
        return try await switchVault(to: selected, bookmark: bookmark, create: create, reconnect: reconnect)
    }

    private func activateVault(id: String, reconnect: Bool) async throws -> [String: Any] {
        guard id != vaultID else { return ["vaultId": id] }
        guard !selectingVault else { throw fault("BUSY", "请先完成当前笔记库选择") }
        guard let record = vaultRegistry.record(id: id) else {
            throw fault("NOT_FOUND", "找不到这条笔记库记录。\(Self.reselectVault)")
        }
        selectingVault = true
        defer { selectingVault = false }

        let selected: URL, bookmark: Data
        do { (selected, bookmark) = try restore(record.bookmark, renewIfStale: true) }
        catch {
            logVaultFailure("restore folder authorization", error)
            if let cocoa = error as? CocoaError, [.fileNoSuchFile, .fileReadNoSuchFile].contains(cocoa.code) {
                throw fault("NOT_FOUND", "找不到「\(record.name)」原先授权的文件夹。请先连接磁盘或等同步目录可用，再重试。\(Self.reselectVault)")
            }
            throw fault("UNAUTHORIZED", "无法恢复「\(record.name)」保存的文件夹授权。\(Self.reselectVault)")
        }
        return try await switchVault(to: selected, bookmark: bookmark, create: false, reconnect: reconnect, expectedVaultID: id)
    }

    private func switchVault(to selected: URL, bookmark: Data, create: Bool, reconnect: Bool, expectedVaultID: String? = nil) async throws -> [String: Any] {
        let attempt = UUID()
        vaultAttempt = attempt
        let session = try await openSession(at: selected, bookmark: bookmark, create: create, expectedVaultID: expectedVaultID)
        guard attempt == vaultAttempt else { throw fault("CANCELLED", "笔记库选择已取消。请重新选择笔记库。") }
        let nextBinding = UUID()
        let reconnectURL = try await rotateAuthorization(reconnect: reconnect, vaultID: session.id, binding: nextBinding)
        guard attempt == vaultAttempt else { throw fault("CANCELLED", "笔记库选择已取消。请重新选择笔记库。") }
        webVault = session
        webBinding = nextBinding
        rememberVault(id: session.id, name: selected.lastPathComponent, bookmark: bookmark)
        stateChanged?()
        if let reconnectURL { return ["reconnectUrl": reconnectURL.absoluteString] }
        return ["vaultId": session.id]
    }

    // Takes ownership of the caller's security-scoped access, even on failure.
    private func openSession(at selected: URL, bookmark: Data, create: Bool, expectedVaultID: String?, expectedScope: String? = nil) async throws -> ServiceVaultSession {
        var transferred = false
        defer { if !transferred { selected.stopAccessingSecurityScopedResource() } }
        if !create {
            let existing = mcpVaults.compactMap { mcp.session(for: $0.id) } + [webVault].compactMap { $0 }
            if let session = existing.first(where: {
                (expectedVaultID == nil || $0.id == expectedVaultID) && $0.url.standardizedFileURL == selected.standardizedFileURL
            }) {
                try await session.store.validateDirectory(expectedBinding: session.binding,
                                                          expectedDirectoryScope: expectedScope ?? session.scope)
                return session
            }
        }
        let candidate: VaultStore
        do { candidate = try VaultStore(localDataURL: localDataURL, cardThumbnailCacheURL: Self.cardThumbnailCacheURL) }
        catch {
            logVaultFailure("initialize local vault data", error)
            throw VaultError(code: "STORE_UNAVAILABLE", message: "无法准备本机笔记库数据。请检查 Mac 的可用空间和本机资料夹权限，然后再切换。")
        }
        let binding = UUID()
        do {
            let id = try await openVaultCandidate(candidate, at: selected, create: create, binding: binding, expectedVaultID: expectedVaultID, expectedScope: expectedScope)
            let scope = try await candidate.homeIndexScope(expectedBinding: binding)
            transferred = true
            return ServiceVaultSession(store: candidate, url: selected, id: id, scope: scope, binding: binding, bookmark: bookmark)
        } catch {
            await candidate.close()
            throw error
        }
    }

    private func openVaultCandidate(_ candidate: VaultStore, at url: URL, create: Bool, binding: UUID, expectedVaultID: String?, expectedScope: String?) async throws -> String {
        let name = "「\(url.lastPathComponent)」"
        let id: String?
        do {
            try await candidate.open(url: url, create: create, binding: binding, expectedVaultID: expectedVaultID, expectedDirectoryScope: expectedScope)
            id = try await status(of: candidate, binding: binding)["vaultId"] as? String
        } catch let error as VaultError {
            let recovery: String
            switch error.code {
            case "VAULT_METADATA_MISSING", "INVALID_VAULT", "INVALID_ID":
                recovery = "请确认所选的是原笔记库文件夹。如果元数据或目录结构受损，请从备份恢复后重试。"
            case "UNSUPPORTED_FORMAT":
                recovery = "请用支持此格式的 MemoCard 版本打开该笔记库。"
            case "INVALID_LOCAL_DATA":
                recovery = "请检查本机数据目录权限与可用空间，保留本机草稿后再重试。"
            case "VAULT_NOT_EMPTY":
                recovery = "请选择一个空文件夹再创建。"
            default:
                recovery = Self.reselectVault
            }
            throw VaultError(code: error.code, message: "\(name)\(error.message)\(recovery)", retryable: error.retryable)
        } catch {
            logVaultFailure("open vault folder", error)
            let system = error as NSError
            switch (system.domain, system.code) {
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError), (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
                throw fault("UNAUTHORIZED", "MemoCard 无权读写\(name)。请检查文件夹权限。\(Self.reselectVault)")
            case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError):
                throw fault("NOT_FOUND", "\(name)的文件夹或库文件已不可用。请先在 Finder 确认文件夹可访问，再重新选择。")
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
                throw VaultError(code: "STORE_UNAVAILABLE", message: "打开\(name)时磁盘空间不足。请释放空间后重试。")
            default:
                throw VaultError(code: "STORE_UNAVAILABLE", message: "无法读取\(name)的文件夹或库文件。请在 Finder 确认磁盘已连接、同步已完成且文件可读，再重新选择。")
            }
        }
        guard let id else {
            throw VaultError(code: "STORE_UNAVAILABLE", message: "无法读取\(name)的笔记库身份。\(Self.reselectVault)")
        }
        return id
    }

    private func rotateAuthorization(reconnect: Bool, vaultID: String, binding: UUID) async throws -> URL? {
        do {
            if let webStartTask { try await webStartTask.value }
            guard let webServer else { return nil }
            let scope = LocalWebServer.VaultScope(id: vaultID, binding: binding)
            let reconnectURL: URL?
            if reconnect { reconnectURL = try await webServer.makeLaunchURL(revokingSessions: true, vaultScope: scope) }
            else { try await webServer.revokeSessions(vaultScope: scope); reconnectURL = nil }
            webAuthorizationEpoch &+= 1
            return reconnectURL
        } catch {
            logVaultFailure("update Web session", error)
            throw VaultError(code: "STORE_UNAVAILABLE", message: "无法更新本机网页会话。请从菜单栏退出并重启 MemoCard 服务后再切换。如果仍失败，请检查 Mac 的可用空间。")
        }
    }

    private func logVaultFailure(_ stage: String, _ error: Error) {
        let system = error as NSError
        Self.vaultLogger.error("Vault selection could not \(stage, privacy: .public): \(system.domain, privacy: .public) (\(system.code, privacy: .public))")
    }

    private func rememberVault(id: String, name: String, bookmark: Data) {
        vaultRegistry.remember(StoredVaultRecord(id: id, name: name, bookmark: bookmark))
        if let data = try? JSONEncoder().encode(vaultRegistry.records) { defaults.set(data, forKey: "vaultBookmarks") }
        defaults.set(id, forKey: "activeVaultID")
        defaults.removeObject(forKey: "vaultBookmark")
    }

    // The URL entry point still requires an explicit directory selection for
    // the Web vault that was visible when the picker opened.
    func enableMCP() async throws {
        await waitUntilRestored()
        guard let id = vaultID else { throw fault("STORE_UNAVAILABLE", "请先选择笔记库") }
        try await setMCPAccess(for: id, to: .readWrite, pickDirectory: true)
    }

    func mcpRules(for id: String) -> String { mcp.rules(for: id) }

    func setMCPRules(for id: String, rules: String) async throws {
        await waitUntilRestored()
        guard mcpVaults.contains(where: { $0.id == id }) else { throw fault("NOT_FOUND", "找不到这条笔记库记录。") }
        try mcp.replaceRules(for: id, with: rules)
        mcpSelection = UUID()
        mcpAttempt = UUID()
        defer { stateChanged?() }
        guard mcp.access(for: id) != .off else { return }
        guard let directory = mcpDirectory else { throw fault("VAULT_UNAVAILABLE", "范围已保存，MCP 尚未连接。") }
        try await startMCP(directory: directory, bookmark: nil, change: nil)
        guard mcpOnline(id) else { throw fault("VAULT_UNAVAILABLE", "规则已保存，笔记库尚未连接。") }
    }

    func setMCPAccess(for id: String, to access: MCPAccess, pickDirectory: Bool = false) async throws {
        await waitUntilRestored()
        guard let record = mcpVaults.first(where: { $0.id == id }) else { throw fault("NOT_FOUND", "找不到这条笔记库记录。") }
        mcpSelection = UUID()
        let selection = mcpSelection, selectedVault = vaultAttempt
        defer { stateChanged?() }
        let directory: URL, bookmark: Data?
        if access == .off || (access == .readOnly && mcp.access(for: id) == .readWrite) {
            mcpAttempt = UUID()
            mcp.restrictAccess(for: id, to: access)
            if mcp.grantCount == 0 { disableMCP(); return }
        }
        if pickDirectory || (mcpDirectory == nil && access != .off) {
            directory = try await mcpDirectoryPicker(record.name, access)
            guard selection == mcpSelection, selectedVault == vaultAttempt else {
                throw fault("CANCELLED", "笔记库或 MCP 设置已变化，请重新启用")
            }
            bookmark = try authorize(directory)
        } else {
            guard let current = mcpDirectory else { return }
            directory = current
            bookmark = nil
        }
        try await startMCP(directory: directory, bookmark: bookmark, change: access == .off ? nil : (record, access),
                           selectedVault: pickDirectory ? selectedVault : nil)
    }

    private static func pickMCPDirectory(name: String, access: MCPAccess) async throws -> URL {
        NSApp.activate(ignoringOtherApps: true)
        return try await withCheckedThrowingContinuation { continuation in
            let panel = NSOpenPanel()
            panel.title = "选择 MCP 配置目录"
            panel.message = "请选择笔记库、iCloud 和 Git 仓库之外的本机目录。使用此配置的客户端将能" +
                (access == .readWrite ? "读写" : "读取") + "「\(name)」中的笔记。"
            panel.prompt = access == .readWrite ? "允许读写" : "允许读取"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.begin { response in
                if response == .OK, let url = panel.url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: Self.fault("CANCELLED", "已取消选择")) }
            }
        }
    }

    func disableMCP() {
        mcp.disable()
        stopMCP()
        stateChanged?()
    }

    func copyMCPConfigurationPath() {
        guard mcp.running, let mcpDirectory else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(mcpDirectory.appendingPathComponent(ServiceMCPServer.fileName).path, forType: .string)
    }

    private func stopMCP() {
        mcpSelection = UUID()
        mcpAttempt = UUID()
        mcp.stop()
        mcpDirectory?.stopAccessingSecurityScopedResource()
        mcpDirectory = nil
    }

    private func restoreMCP() async {
        guard mcpEnabled, mcp.grantCount > 0,
              let bookmark = defaults.data(forKey: "mcpDirectoryBookmark") else { return }
        do {
            let (directory, renewed) = try restore(bookmark, renewIfStale: true)
            try await startMCP(directory: directory, bookmark: renewed, change: nil)
        } catch { stateChanged?() }
    }

    private func startMCP(directory: URL, bookmark: Data?, change: (StoredVaultRecord, MCPAccess)?, selectedVault: UUID? = nil) async throws {
        mcpAttempt = UUID()
        let attempt = mcpAttempt
        do {
            let root = directory.resolvingSymlinksInPath().standardizedFileURL
            if let vaultURL { _ = try ServiceMCPServer.validatedDirectory(directory, vaultURL: vaultURL) }
            await mcpStartCheckpoint?()
            let moving = mcpDirectory.map { $0.standardizedFileURL != directory.standardizedFileURL } ?? false
            try await mcp.configure(in: root, change: change, movingDirectory: moving, open: { record, scope in
                let (url, renewed) = try self.restore(record.bookmark, renewIfStale: true)
                return try await self.openSession(at: url, bookmark: renewed, create: false, expectedVaultID: record.id, expectedScope: scope)
            }, isCurrent: {
                self.mcpAttempt == attempt && (selectedVault == nil || selectedVault == self.vaultAttempt)
                    && directory.resolvingSymlinksInPath().standardizedFileURL == root
            })
            if let bookmark {
                mcpDirectory?.stopAccessingSecurityScopedResource()
                mcpDirectory = directory
                defaults.set(bookmark, forKey: "mcpDirectoryBookmark")
            }
            stateChanged?()
        } catch {
            if bookmark != nil { directory.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    private func pickVault(create: Bool) async throws -> URL {
        NSApp.activate(ignoringOtherApps: true)
        return try await withCheckedThrowingContinuation { continuation in
            let panel = NSOpenPanel()
            panel.title = create ? "选择用于创建笔记库的空文件夹" : "选择 MemoCard 笔记库"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = create
            panel.allowsMultipleSelection = false
            panel.begin { response in
                if response == .OK, let url = panel.url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: Self.fault("CANCELLED", "已取消选择")) }
            }
        }
    }

    private func authorize(_ url: URL) throws -> Data {
        guard url.startAccessingSecurityScopedResource() else { throw fault("UNAUTHORIZED", "无法访问所选文件夹，请重新授权") }
        do { return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) }
        catch { url.stopAccessingSecurityScopedResource(); throw error }
    }

    private func restore(_ bookmark: Data, renewIfStale: Bool = false) throws -> (URL, Data) {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard (!stale || renewIfStale), url.startAccessingSecurityScopedResource() else { throw fault("UNAUTHORIZED", "文件夹授权已失效") }
        guard stale else { return (url, bookmark) }
        do { return (url, try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)) }
        catch { url.stopAccessingSecurityScopedResource(); throw error }
    }

    private func status(of store: VaultStore, binding: UUID?, background: Bool = true) async throws -> [String: Any] {
        let params = try JSONSerialization.data(withJSONObject: ["background": background])
        let data = try await store.perform(operation: "getStatus", params: params, expectedBinding: binding)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private func fault(_ code: String, _ message: String) -> NSError { Self.fault(code, message) }
    nonisolated private static func fault(_ code: String, _ message: String) -> NSError {
        NSError(domain: code, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    nonisolated static func failure(_ error: Error) -> [String: Any] {
        if let value = error as? VaultError {
            return ["ok": false, "error": ["code": value.code, "message": value.message, "retryable": value.retryable]]
        }
        let value = error as NSError
        let known = ["INVALID_ARGUMENT", "UNAUTHORIZED", "NOT_FOUND", "CANCELLED", "BUSY", "STORE_UNAVAILABLE", "APP_NOT_RUNNING"]
        let code = known.contains(value.domain) ? value.domain : "STORE_UNAVAILABLE"
        return ["ok": false, "error": ["code": code, "message": value.localizedDescription, "retryable": code == "STORE_UNAVAILABLE" || code == "BUSY"]]
    }
}

final class ServiceVaultPresenter: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let changed: () -> Void
    init(url: URL, changed: @escaping () -> Void) {
        presentedItemURL = url
        self.changed = changed
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }
    func presentedItemDidChange() { changed() }
    func presentedSubitemDidAppear(at url: URL) { changed() }
    func presentedSubitemDidChange(at url: URL) { changed() }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { changed() }
    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        changed()
        completionHandler(nil)
    }
}

import Foundation
import Network
import Security
import CryptoKit

// Listener, peers, bootstrap tokens and sessions are confined to queue.
public final class LocalWebServer: @unchecked Sendable {
    public typealias Handler = ([String: Any]) async -> [String: Any]
    public typealias AssetHandler = (String) async throws -> Data
    public enum AssetError: Error { case pendingDownload }
    public enum CoverResource: Sendable {
        case original
        case viewerVersion
        case viewerOriginal
        case viewerPreview
        case bodyAnimation
        case bodyInfo
        case body(width: Int)
        case dimensions([CGSize])
        case thumbnail(Int)
        case crop(width: Int, height: Int)

        fileprivate init?(selector: Substring) {
            let edges = [320, 640, 960, 1280, 1920]
            if selector == "viewer-version" { self = .viewerVersion; return }
            if selector == "viewer-original" { self = .viewerOriginal; return }
            if selector == "viewer-preview" { self = .viewerPreview; return }
            if selector == "body-animation" { self = .bodyAnimation; return }
            if selector == "body-info" { self = .bodyInfo; return }
            if selector.hasPrefix("body-"), let width = Int(selector.dropFirst(5)),
               edges.contains(width), selector == "body-\(width)" { self = .body(width: width); return }
            if selector == "original" { self = .original; return }
            if selector == "dimensions" { self = .dimensions([]); return }
            if let edge = Int(selector), edges.contains(edge), String(edge) == selector { self = .thumbnail(edge); return }
            let sides = selector.split(separator: "x", maxSplits: 1)
            guard sides.count == 2, let w = Int(sides[0]), let h = Int(sides[1]), min(w, h) > 0,
                  edges.contains(max(w, h)), "\(w)x\(h)" == selector else { return nil }
            self = .crop(width: w, height: h)
        }
    }
    public typealias CoverHandler = (String, CoverResource) async throws -> (data: Data, mime: String)
    public struct VaultScope: Codable, Equatable, Sendable {
        public let id: String
        public let binding: UUID
        public init(id: String, binding: UUID) { self.id = id; self.binding = binding }
    }
    private struct RestartState: Codable {
        let port: UInt16
        let cookieID: UUID
        let scope: VaultScope?
        let sessionDigests: Set<Data>

        static func read(_ file: URL?) -> Self? {
            guard let file, let data = try? Data(contentsOf: file), data.count < 4096,
                  let state = try? JSONDecoder().decode(Self.self, from: data),
                  state.port > 0, state.sessionDigests.count <= LocalWebServer.maximumSessions,
                  state.sessionDigests.allSatisfy({ $0.count == 32 }) else { return nil }
            return state
        }
    }
    public static func restoredBinding(from file: URL, vaultID: String) -> UUID? {
        guard let scope = RestartState.read(file)?.scope, scope.id == vaultID else { return nil }
        return scope.binding
    }
    private let resourceRoot: URL
    private let handler: Handler
    private let assetHandler: AssetHandler
    private let coverHandler: CoverHandler?
    private let queue = DispatchQueue(label: "dev.memocard.local-web")
    private let restartFile: URL?
    private var vaultScope: VaultScope?
    private var cookieID = UUID()
    private var cookieName: String { "memocard_" + cookieID.uuidString.replacingOccurrences(of: "-", with: "") }
    private var listener: NWListener?
    private var origin: String?
    private var peers: [UUID: NWConnection] = [:]
    private var bootstraps: [String: Date] = [:]
    private var sessionDigests: Set<Data> = []
    private var authorizationEpoch: Int
    private var awaitingCompletion: Set<UUID> = []
    public static let maximumSessions = 16
    private let maximumDNGBytes = 512 * 1024 * 1024
    private let maximumBodyBytes = 32 * 1024 * 1024
    private let maximumResponseBytes = 64 * 1024 * 1024
    private let maximumHeaderBytes = 16 * 1024
    private final class StartState: @unchecked Sendable { var resumed = false }
    private static let operations: Set<String> = ["getEnvironment", "getStatus", "selectVault", "listVaults", "activateVault", "removeVaultRecord", "listProposals", "reviewProposal", "listHistory", "getRevision", "restoreRevision", "listNotes", "queryNotes", "getNote", "getNoteProperties", "updateNoteProperty", "setNoteCreatedAt", "getPropertyLabels", "renamePropertyLabel", "getPropertyLayout", "setPropertyLayout", "getPropertyIcons", "setPropertyIcon", "getNotePins", "setNotePinned", "getTagPreferences", "setTagPreferences", "listTags", "listFolders", "resolveLink", "getPhotoInfo", "getPhotoMap", "getPhotoPlace", "openPhotoMap", "getDrafts", "saveDraft", "dismissDraftReminder", "deleteDraft", "deleteNote", "getTrash", "getTrashedNote", "restoreNote", "permanentlyDeleteNote", "saveNote", "importAttachment"]
    // Once dispatched, a write can still commit even if its HTTP connection is closed.
    private static let completionOperations: Set<String> = ["reviewProposal", "restoreRevision", "selectVault", "saveDraft", "saveNote", "updateNoteProperty", "setNoteCreatedAt", "renamePropertyLabel", "setPropertyLayout", "setPropertyIcon", "importAttachment", "deleteNote", "restoreNote", "permanentlyDeleteNote"]

    public init(resourceRoot: URL, authorizationEpoch: Int = 0, restartFile: URL? = nil,
                vaultScope: VaultScope? = nil, handler: @escaping Handler, assetHandler: @escaping AssetHandler,
                coverPreviewHandler: AssetHandler? = nil, coverHandler: CoverHandler? = nil) {
        self.resourceRoot = resourceRoot.standardizedFileURL.resolvingSymlinksInPath()
        self.authorizationEpoch = authorizationEpoch
        self.restartFile = restartFile
        self.vaultScope = vaultScope
        self.handler = handler
        self.assetHandler = assetHandler
        self.coverHandler = coverHandler ?? coverPreviewHandler.map { preview in
            { path, resource in
                guard case .thumbnail(40) = resource else { throw CocoaError(.fileNoSuchFile) }
                return (try await preview(path), "image/png")
            }
        }
    }

    public func start() async throws -> URL {
        let saved = RestartState.read(restartFile)
        do { return try await listen(restoring: saved) }
        catch NWError.posix(.EADDRINUSE) where saved != nil {
            // A different process owns the old origin. Never reuse its sessions on another port.
            return try await listen(restoring: nil)
        }
    }

    private func listen(restoring saved: RestartState?) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard listener == nil else { continuation.resume(throwing: failure("ALREADY_RUNNING")); return }
                do {
                    let parameters = NWParameters.tcp
                    let port = saved.flatMap { NWEndpoint.Port(rawValue: $0.port) } ?? .any
                    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
                    let service = try NWListener(using: parameters)
                    listener = service
                    let startState = StartState()
                    service.stateUpdateHandler = { [weak self] state in
                        guard let self else { return }
                        switch state {
                        case .ready:
                            guard !startState.resumed, let port = service.port else { return }
                            guard self.listener === service else { startState.resumed = true; continuation.resume(throwing: self.failure("APP_NOT_RUNNING")); return }
                            startState.resumed = true
                            if let saved, port.rawValue == saved.port, let scope = self.vaultScope, scope == saved.scope {
                                self.cookieID = saved.cookieID
                                self.sessionDigests = saved.sessionDigests
                            }
                            let address = "http://127.0.0.1:\(port.rawValue)"
                            self.origin = address
                            do {
                                try self.saveRestartState()
                                continuation.resume(returning: URL(string: address + "/")!)
                            } catch {
                                self.invalidate(service)
                                continuation.resume(throwing: error)
                            }
                        case .failed(let error):
                            self.invalidate(service)
                            if !startState.resumed { startState.resumed = true; continuation.resume(throwing: error) }
                        case .cancelled:
                            if !startState.resumed { startState.resumed = true; continuation.resume(throwing: self.failure("APP_NOT_RUNNING")) }
                            self.invalidate(service)
                        default: break
                        }
                    }
                    service.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                    service.start(queue: queue)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    public func makeLaunchURL(revokingSessions: Bool = false, vaultScope: VaultScope? = nil,
                              note: (id: UUID, scope: VaultScope)? = nil) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let origin, listener != nil else { continuation.resume(throwing: failure("APP_NOT_RUNNING")); return }
                let launchScope = revokingSessions ? vaultScope : self.vaultScope
                if let note, note.scope != launchScope {
                    let error = NSError(domain: "VAULT_CHANGED", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "笔记库已切换，请切回原笔记库后再打开笔记。",
                    ])
                    continuation.resume(throwing: error)
                    return
                }
                bootstraps = bootstraps.filter { $0.value > Date() }
                // A newly requested launch supersedes unused launch links.
                bootstraps.removeAll()
                if revokingSessions {
                    do { try rotateSessions(to: vaultScope) }
                    catch { continuation.resume(throwing: error); return }
                }
                let token = Self.randomToken()
                bootstraps[token] = Date().addingTimeInterval(120)
                let noteParameter = note.map { "&note=" + $0.id.uuidString.lowercased() } ?? ""
                continuation.resume(returning: URL(string: origin + "/#/connect?token=" + token + noteParameter)!)
            }
        }
    }

    public func revokeSessions(vaultScope: VaultScope? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                bootstraps.removeAll()
                do { try rotateSessions(to: vaultScope); continuation.resume() }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func rotateSessions(to scope: VaultScope?) throws {
        try saveRestartState(scope: scope, digests: [])
        vaultScope = scope
        sessionDigests.removeAll()
        authorizationEpoch &+= 1
    }

    public func stop(preservingSessions: Bool = false) {
        queue.sync {
            if !preservingSessions, origin != nil {
                do { try saveRestartState(scope: vaultScope, digests: []) }
                catch { if let restartFile { try? FileManager.default.removeItem(at: restartFile) } }
            }
            let service = listener
            listener = nil; origin = nil
            bootstraps.removeAll(); sessionDigests.removeAll()
            awaitingCompletion.removeAll()
            peers.values.forEach { $0.cancel() }; peers.removeAll()
            service?.cancel()
        }
    }

    private func invalidate(_ service: NWListener) {
        guard listener === service else { return }
        listener = nil; origin = nil
        bootstraps.removeAll(); sessionDigests.removeAll()
        awaitingCompletion.removeAll()
        peers.values.forEach { $0.cancel() }; peers.removeAll()
        service.cancel()
    }

    private func accept(_ connection: NWConnection) {
        guard origin != nil, peers.count < 24 else { connection.cancel(); return }
        let id = UUID()
        peers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.awaitingCompletion.remove(id); self?.peers.removeValue(forKey: id); connection.cancel() }
            if case .cancelled = state { self?.awaitingCompletion.remove(id); self?.peers.removeValue(forKey: id) }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, !self.awaitingCompletion.contains(id) else { return }
            self.peers.removeValue(forKey: id)?.cancel()
        }
        receive(id, buffer: Data())
    }

    private struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }
    private enum ParseResult {
        case incomplete
        case invalid(Int)
        case ready(Request)
        case dng(headers: [String: String], metadata: Data, length: Int, first: Data)
    }

    private func receive(_ id: UUID, buffer: Data) {
        guard let connection = peers[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] bytes, _, complete, error in
            guard let self, self.peers[id] != nil else { return }
            guard error == nil else { self.peers.removeValue(forKey: id)?.cancel(); return }
            var accumulated = buffer
            if let bytes { accumulated.append(bytes) }
            switch self.parse(accumulated) {
            case .invalid(let status): self.reply(id, status: status)
            case .incomplete:
                if complete { self.reply(id, status: 400) }
                else { self.receive(id, buffer: accumulated) }
            case let .dng(headers, metadata, length, first):
                do {
                    let upload = try DNGUpload()
                    self.receiveDNG(id, upload: upload, bytes: first, remaining: length, headers: headers, metadata: metadata, epoch: self.authorizationEpoch)
                } catch { self.reply(id, status: 503) }
            case .ready(let request): self.route(request, id: id)
            }
        }
    }

    private func parse(_ data: Data) -> ParseResult {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maximumHeaderBytes ? .invalid(431) : .incomplete
        }
        guard separator.lowerBound <= maximumHeaderBytes,
              let head = String(data: data[..<separator.lowerBound], encoding: .ascii) else { return .invalid(400) }
        let lines = head.components(separatedBy: "\r\n")
        guard lines.count <= 65, let first = lines.first else { return .invalid(400) }
        let fields = first.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[2] == "HTTP/1.1", fields[1].hasPrefix("/"), !fields[1].hasPrefix("//") else { return .invalid(400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            let name = String(line[..<colon]).lowercased()
            guard !name.isEmpty, name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }), headers[name] == nil else { return .invalid(400) }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard value.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return .invalid(400) }
            headers[name] = value
        }
        guard headers["transfer-encoding"] == nil, headers["expect"] == nil else { return .invalid(400) }
        guard let origin, headers["host"] == String(origin.dropFirst("http://".count)) else { return .invalid(403) }
        let method = String(fields[0])
        guard method == "GET" || method == "POST" else { return .invalid(405) }
        let isDNGUpload = method == "POST" && fields[1] == "/api/dng"
        let length: Int
        if let declared = headers["content-length"] {
            guard !declared.isEmpty, declared.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(declared) else { return .invalid(400) }
            guard value <= (isDNGUpload ? maximumDNGBytes : maximumBodyBytes) else { return .invalid(413) }
            length = value
        } else {
            guard method == "GET" else { return .invalid(411) }
            length = 0
        }
        guard method != "GET" || length == 0 else { return .invalid(400) }
        if method == "POST" {
            guard headers["origin"] == origin, sameOriginFetch(headers) else { return .invalid(403) }
            let mime = headers["content-type"]?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
            if isDNGUpload {
                guard authorized(headers) else { return .invalid(401) }
                guard mime == "application/octet-stream", length > 0,
                      data.count - separator.upperBound <= length,
                      let header = headers["x-memocard-import"]?.removingPercentEncoding else { return .invalid(400) }
                let metadata = Data(header.utf8)
                guard (try? JSONSerialization.jsonObject(with: metadata)) is [String: Any] else { return .invalid(400) }
                return .dng(headers: headers, metadata: metadata, length: length, first: Data(data[separator.upperBound...]))
            }
            guard mime == "application/json" else { return .invalid(403) }
        }
        let actual = data.count - separator.upperBound
        guard actual <= length else { return .invalid(400) }
        guard actual == length else { return .incomplete }
        let target = String(fields[1])
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard !target.contains("#"), let path = String(parts[0]).removingPercentEncoding,
              !path.contains("\\"), !path.contains("\0"),
              path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().allSatisfy({ !$0.isEmpty || path == "/" }) else { return .invalid(400) }
        let segments = path.split(separator: "/")
        guard !segments.contains("."), !segments.contains(".."), !path.hasPrefix("//") else { return .invalid(400) }
        if parts.count == 2 {
            let query = String(parts[1])
            guard method == "GET" else { return .invalid(400) }
            let key: String
            if path.hasPrefix("/api/cover-images/body-") || path.hasPrefix("/api/cover-images/viewer-") {
                key = "v="
            } else if path.hasPrefix("/assets/"), ["woff", "woff2"].contains((path as NSString).pathExtension.lowercased()) {
                key = "font-retry="
            } else if path.range(of: #"^/assets/[A-Za-z0-9_-]+-[A-Za-z0-9_-]{8,}\.js$"#, options: .regularExpression) != nil {
                key = "module-retry="
            } else {
                return .invalid(400)
            }
            guard query.hasPrefix(key), let attempt = Int(query.dropFirst(key.count)), attempt > 0,
                  query == key + String(attempt) else { return .invalid(400) }
        }
        return .ready(Request(method: method, path: path, headers: headers, body: Data(data[separator.upperBound...])))
    }

    private func route(_ request: Request, id: UUID) {
        if request.method == "POST", request.path == "/api/session" {
            guard let params = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], let token = params["token"] as? String,
                  let expires = bootstraps.removeValue(forKey: token), expires > Date() else { reply(id, status: 401); return }
            // Bound independently authorized browser sessions; existing sessions stay valid.
            let existingSession = authenticatedSession(request.headers)
            guard existingSession != nil || sessionDigests.count < Self.maximumSessions else { reply(id, status: 429); return }
            let session = existingSession ?? Self.randomToken()
            if existingSession == nil {
                let digest = Self.sessionDigest(session)
                sessionDigests.insert(digest)
                do { try saveRestartState() }
                catch { sessionDigests.remove(digest); reply(id, status: 503); return }
            }
            replyJSON(id, value: ["ok": true], headers: ["Set-Cookie": "\(cookieName)=\(session); Path=/; HttpOnly; SameSite=Strict"])
            return
        }
        if request.path.hasPrefix("/api/") {
            guard authorized(request.headers), sameOriginFetch(request.headers) else { reply(id, status: 401); return }
            if request.method == "POST", request.path == "/api/bridge" {
                guard let message = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                      message["version"] as? Int == 1, let requestID = message["requestId"] as? String, !requestID.isEmpty, requestID.count <= 256,
                      let operation = message["operation"] as? String, Self.operations.contains(operation), message["params"] is [String: Any] else {
                    replyJSON(id, status: 400, value: ["ok": false, "error": ["code": "INVALID_ARGUMENT", "message": "Unsupported browser operation", "retryable": false]])
                    return
                }
                dispatch(message, operation: operation, requestID: requestID, id: id)
                return
            }
            if request.method == "GET" {
                let load: () async throws -> (data: Data, mime: String)
                if request.path.hasPrefix("/api/assets/") {
                    let path = String(request.path.dropFirst("/api/assets/".count))
                    let mime = path.hasSuffix(".livephoto/motion.mp4") ? "video/mp4" : Self.imageMIME(URL(fileURLWithPath: path).pathExtension)
                    guard let mime else { reply(id, status: 404); return }
                    load = { [assetHandler] in (try await assetHandler(path), mime) }
                } else if let coverHandler {
                    let path: String
                    let resource: CoverResource
                    if request.path.hasPrefix("/api/cover-previews/") {
                        path = String(request.path.dropFirst("/api/cover-previews/".count))
                        resource = .thumbnail(40)
                    } else if request.path.hasPrefix("/api/cover-images/") {
                        let parts = request.path.dropFirst("/api/cover-images/".count).split(separator: "/", maxSplits: 1)
                        guard parts.count == 2, let parsed = CoverResource(selector: parts[0]) else { reply(id, status: 404); return }
                        if case .dimensions = parsed, let sizes = request.headers["x-memocard-cover-sizes"] {
                            let selectors = sizes.split(separator: ",")
                            let crops = selectors.compactMap { selector -> CGSize? in
                                guard case let .crop(w, h) = CoverResource(selector: selector) else { return nil }
                                return CGSize(width: Double(w), height: Double(h))
                            }
                            guard crops.count == selectors.count, crops.count <= 5 else { reply(id, status: 400); return }
                            resource = .dimensions(crops)
                        } else { resource = parsed }
                        path = String(parts[1])
                    } else { reply(id, status: 404); return }
                    guard Self.imageMIME(URL(fileURLWithPath: path).pathExtension) != nil else { reply(id, status: 404); return }
                    load = { try await coverHandler(path, resource) }
                } else { reply(id, status: 404); return }
                let epoch = authorizationEpoch
                Task { [self] in
                    do {
                        let (bytes, mime) = try await load()
                        queue.async { [self] in
                            guard epoch == authorizationEpoch else { reply(id, status: 401); return }
                            guard bytes.count <= maximumResponseBytes else { reply(id, status: 413); return }
                            reply(id, status: 200, body: bytes, mime: mime)
                        }
                    } catch AssetError.pendingDownload { queue.async { [self] in reply(id, status: epoch == authorizationEpoch ? 409 : 401) } }
                    catch { queue.async { [self] in reply(id, status: 404) } }
                }
                return
            }
            reply(id, status: 404); return
        }
        guard request.method == "GET" else { reply(id, status: 404); return }
        let relative = request.path == "/" ? "index.html" : String(request.path.dropFirst())
        let url = resourceRoot.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(resourceRoot.path + "/"),
              let mime = Self.resourceMIME(url.pathExtension), url.pathExtension.lowercased() != "html" || relative == "index.html" else { reply(id, status: 404); return }
        Task { [self] in
            var bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
            if relative == "index.html", let data = bytes, var html = String(data: data, encoding: .utf8) {
                // Vite HTML-escapes CSP values. Remove the standalone Web meta policy;
                // the HTTP response supplies the complete browser policy instead.
                html = html.replacingOccurrences(of: #"(?i)<meta\b(?=[^>]*\bhttp-equiv\s*=\s*["']content-security-policy["'])[^>]*>"#, with: "", options: .regularExpression)
                html = html.replacingOccurrences(of: "<head>", with: "<head><meta name=\"memocard-local-web\" content=\"1\">")
                bytes = Data(html.utf8)
            }
            let payload = bytes
            queue.async { [self] in
                guard let payload, payload.count <= maximumResponseBytes else { reply(id, status: 404); return }
                let hashedAsset = relative.hasPrefix("assets/") && relative.range(of: #"-[A-Za-z0-9_-]{8,}\.(?:js|css|woff2?|svg|png|jpe?g)$"#, options: .regularExpression) != nil
                reply(id, status: 200, body: payload, mime: mime, headers: hashedAsset ? ["Cache-Control": "private, max-age=31536000, immutable"] : [:])
            }
        }
    }

    // Spool authenticated binary uploads outside the vault. The mapped bytes remain
    // valid after unlinking the staging file, including while the store awaits its index.
    // The connection receives and writes on the server queue.
    private final class DNGUpload: @unchecked Sendable {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let handle: FileHandle
        init() throws {
            try Data().write(to: url, options: .withoutOverwriting)
            do { handle = try FileHandle(forWritingTo: url) }
            catch { try? FileManager.default.removeItem(at: url); throw error }
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private func receiveDNG(_ id: UUID, upload: DNGUpload, bytes: Data, remaining: Int,
                            headers: [String: String], metadata: Data, epoch: Int) {
        guard let connection = peers[id] else { return }
        guard epoch == authorizationEpoch, authorized(headers) else { reply(id, status: 401); return }
        do {
            try upload.handle.write(contentsOf: bytes)
            let left = remaining - bytes.count
            if left == 0 {
                try upload.handle.close()
                let original = try Data(contentsOf: upload.url, options: .alwaysMapped)
                guard let params = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else {
                    reply(id, status: 400); return
                }
                let requestID = id.uuidString
                let message: [String: Any] = ["version": 1, "requestId": requestID, "operation": "importAttachment", "params": params, "_dng": original]
                dispatch(message, operation: "importAttachment", requestID: requestID, id: id)
                return
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: min(left, 256 * 1024)) { [weak self] chunk, _, _, error in
                guard error == nil, let chunk, !chunk.isEmpty else { self?.reply(id, status: 400); return }
                self?.receiveDNG(id, upload: upload, bytes: chunk, remaining: left, headers: headers, metadata: metadata, epoch: epoch)
            }
        } catch { reply(id, status: 503) }
    }

    private func dispatch(_ message: sending [String: Any], operation: String, requestID: String, id: UUID) {
        var dispatched = message
        dispatched["_authorizationEpoch"] = authorizationEpoch
        if Self.completionOperations.contains(operation) { awaitingCompletion.insert(id) }
        Task { [self] in
            var response = await handler(dispatched)
            response["requestId"] = requestID
            let bytes = try? JSONSerialization.data(withJSONObject: response)
            queue.async { [self] in
                guard let bytes, bytes.count <= maximumResponseBytes else { reply(id, status: 413); return }
                reply(id, status: 200, body: bytes, mime: "application/json; charset=utf-8")
            }
        }
    }

    private func authorized(_ headers: [String: String]) -> Bool { authenticatedSession(headers) != nil }
    private func authenticatedSession(_ headers: [String: String]) -> String? {
        guard let cookie = headers["cookie"] else { return nil }
        let values = cookie.split(separator: ";").compactMap { field -> String? in
            let pair = field.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return pair.count == 2 && pair[0] == cookieName ? String(pair[1]) : nil
        }
        return values.count == 1 && values[0].utf8.count == 64 && sessionDigests.contains(Self.sessionDigest(values[0])) ? values[0] : nil
    }
    private static func sessionDigest(_ session: String) -> Data { Data(SHA256.hash(data: Data(session.utf8))) }

    private func saveRestartState() throws {
        try saveRestartState(scope: vaultScope, digests: sessionDigests)
    }

    private func saveRestartState(scope: VaultScope?, digests: Set<Data>) throws {
        guard let restartFile, let port = listener?.port?.rawValue else { return }
        let directory = restartFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let state = RestartState(port: port, cookieID: cookieID, scope: scope, sessionDigests: scope == nil ? [] : digests)
        try JSONEncoder().encode(state).write(to: restartFile, options: .atomic)
    }
    private func sameOriginFetch(_ headers: [String: String]) -> Bool {
        headers["sec-fetch-site"] == nil || headers["sec-fetch-site"] == "same-origin"
    }
    private func replyJSON(_ id: UUID, status: Int = 200, value: [String: Any], headers: [String: String] = [:]) {
        reply(id, status: status, body: (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), mime: "application/json; charset=utf-8", headers: headers)
    }
    private func reply(_ id: UUID, status: Int, body: Data = Data(), mime: String = "text/plain; charset=utf-8", headers: [String: String] = [:]) {
        guard let connection = peers[id], origin != nil else { return }
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 411: "Length Required", 413: "Content Too Large", 429: "Too Many Requests", 431: "Request Header Fields Too Large", 503: "Service Unavailable"][status] ?? "Error"
        var fields = [
            "Content-Type": mime, "Content-Length": String(body.count), "Connection": "close",
            "Cache-Control": "no-store, private", "X-Content-Type-Options": "nosniff", "Cross-Origin-Resource-Policy": "same-origin", "Referrer-Policy": "no-referrer",
            "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self'; connect-src 'self'; media-src blob:; object-src 'none'; frame-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
        ]
        fields.merge(headers) { _, new in new }
        let head = "HTTP/1.1 \(status) \(reason)\r\n" + fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\r\n" }.joined() + "\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [weak self] _ in
            self?.awaitingCompletion.remove(id)
            self?.peers.removeValue(forKey: id)?.cancel()
        })
    }
    private static func imageMIME(_ suffix: String) -> String? {
        ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif", "heic": "image/heic", "heif": "image/heif", "dng": "image/jpeg"][suffix.lowercased()]
    }
    private static func resourceMIME(_ suffix: String) -> String? {
        ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "woff": "font/woff", "woff2": "font/woff2", "svg": "image/svg+xml"][suffix.lowercased()] ?? imageMIME(suffix)
    }
    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
    private func failure(_ code: String) -> Error { NSError(domain: code, code: 1) }
}

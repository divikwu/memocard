import Foundation

// Each authorized vault has its own revocable credentials. One private file
// publishes the complete set to a single stdio adapter.
@MainActor
final class ServiceMCPServer {
    typealias Handler = @MainActor (String, [String: Any]) async -> [String: Any]
    static let fileName = "service-connection.json"
    private static let operations = LocalReadServer.operations
    struct Export: Encodable {
        let vaultId: String
        let name: String
        let access: String
        let connection: LocalReadConfiguration?
    }

    private var server: LocalReadServer?
    private var generation = UUID()
    private(set) var configuration: LocalReadConfiguration?
    private(set) var writesEnabled = false
    var running: Bool { configuration != nil }
    private var requests: [UUID: Task<Void, Never>] = [:]

    func stop() {
        generation = UUID()
        configuration = nil
        writesEnabled = false
        server?.stop()
        server = nil
        for task in requests.values { task.cancel() }
        requests.removeAll()
    }

    func start(vaultID: String, writable: Bool, excluded: Set<String> = [], handler: @escaping Handler) async throws {
        stop()
        let attempt = generation
        let candidate = LocalReadServer(vaultId: vaultID, allowsWrites: writable) { [weak self] operation, params in
            guard let self else { return Self.failure("APP_NOT_RUNNING", "后台服务已退出") }
            return await self.respond(operation, params, generation: attempt, excluded: excluded, handler: handler)
        }
        server = candidate
        do {
            let config = try await candidate.start()
            guard generation == attempt else { throw Self.fault("CANCELLED", "MCP 启用已取消") }
            configuration = config
            writesEnabled = writable
        } catch {
            candidate.stop()
            if server === candidate { server = nil }
            throw error
        }
    }

    private func respond(_ operation: String, _ params: [String: Any], generation expected: UUID, excluded: Set<String>,
                         handler: @escaping Handler) async -> [String: Any] {
        guard generation == expected, running,
              let config = configuration else { return Self.failure("UNAUTHORIZED", "MCP 实例已失效") }
        guard Self.operations.contains(operation), params["deleted"] as? Bool != true else {
            return Self.failure("UNAUTHORIZED", "不允许此 MCP 操作")
        }
        // A derived or multi-vault result may outlive its first response.
        // Confirm this live listener without reading the vault a second time.
        if operation == "getStatus", params["validateBindingOnly"] as? Bool == true {
            return ["ok": true, "data": ["connected": true, "vaultId": config.vaultId]]
        }
        if LocalReadServer.writes.contains(operation) {
            guard writesEnabled else { return Self.failure("WRITE_DISABLED", "请明确启用后台服务 MCP 写入") }
            guard let binding = params["binding"] as? [String: Any],
                  binding["vaultId"] as? String == config.vaultId,
                  binding["instanceId"] as? String == config.instanceId else {
                return Self.failure("VAULT_CHANGED", "请重新读取当前笔记库实例")
            }
        }
        // Also cancel operations queued in a shared Web store, including writes
        // waiting for indexing. A revoked response cannot escape this listener.
        let id = UUID()
        var reply: [String: Any] = [:]
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            reply = await handler(operation, params)
        }
        requests[id] = task
        await task.value
        requests[id] = nil
        guard generation == expected, running else {
            return Self.failure("UNAUTHORIZED", "MCP 实例已变化")
        }
        if operation == "getNote", let note = reply["data"] as? [String: Any],
           let deleted = note["deletedAt"], !(deleted is NSNull) {
            return Self.failure("NOT_FOUND", "笔记已删除")
        }
        if operation == "getStatus", var status = reply["data"] as? [String: Any] {
            status["capabilities"] = Self.operations.subtracting(excluded).filter { writesEnabled || !LocalReadServer.writes.contains($0) }.sorted()
            reply["data"] = status
        }
        return reply
    }

    static func validatedDirectory(_ directory: URL, vaultURL: URL) throws -> URL {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let vault = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        guard root.path != vault.path, !root.path.hasPrefix(vault.path + "/") else {
            throw fault("INVALID_ARGUMENT", "MCP 配置必须放在笔记库之外")
        }
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey])
        guard values.isDirectory == true, values.isUbiquitousItem != true,
              !FileManager.default.isUbiquitousItem(at: root), !root.path.contains("/Library/Mobile Documents/") else {
            throw fault("INVALID_ARGUMENT", "请选择 iCloud 之外的本机配置目录")
        }
        var ancestor = root
        while ancestor.path != "/" {
            guard !FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) else {
                throw fault("INVALID_ARGUMENT", "MCP 配置不能放在 Git 仓库内")
            }
            ancestor.deleteLastPathComponent()
        }
        return root
    }

    static func publish(_ vaults: [Export], directory: URL, vaultURLs: [URL]) throws {
        struct Manifest: Encodable {
            let version = 2
            let vaults: [Export]
        }
        guard let first = vaultURLs.first, !vaults.isEmpty else { throw fault("STORE_UNAVAILABLE", "没有可用的 MCP 笔记库") }
        let root = try validatedDirectory(directory, vaultURL: first)
        for url in vaultURLs.dropFirst() {
            guard try validatedDirectory(directory, vaultURL: url) == root else { throw fault("INVALID_ARGUMENT", "配置目录已变化") }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes: Data
        if vaults.count == 1, let config = vaults[0].connection {
            bytes = try encoder.encode(config)
        } else {
            bytes = try encoder.encode(Manifest(vaults: vaults))
        }
        guard bytes.count <= 256 * 1024 else { throw fault("INVALID_ARGUMENT", "MCP 配置过大，请减少授权的笔记库数量") }
        try publish(bytes, directory: root)
    }

    private static func publish(_ bytes: Data, directory: URL) throws {
        let file = directory.appendingPathComponent(fileName)
        let temporary = directory.appendingPathComponent(".service-connection-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw fault("STORE_UNAVAILABLE", "无法写入 MCP 配置")
        }
        if FileManager.default.fileExists(atPath: file.path) {
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink == false, values.isRegularFile == true else {
                throw fault("INVALID_ARGUMENT", "MCP 配置必须是普通文件，不能使用符号链接")
            }
            _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary, options: .usingNewMetadataOnly)
        } else { try FileManager.default.moveItem(at: temporary, to: file) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static func fault(_ code: String, _ message: String) -> NSError {
        NSError(domain: code, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    nonisolated private static func failure(_ code: String, _ message: String) -> [String: Any] {
        ["ok": false, "error": ["code": code, "message": message, "retryable": false]]
    }
}

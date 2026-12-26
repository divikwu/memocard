import Foundation
import MemoCardCore
import MemoCardLocalWeb

// Web and MCP retain the same store when they open the same directory.
// Each owner releases its reference independently, including during a switch.
final class ServiceVaultSession {
    let store: VaultStore
    let url: URL
    let id: String
    let scope: String
    let binding: UUID
    let bookmark: Data
    private let presenter: ServiceVaultPresenter

    init(store: VaultStore, url: URL, id: String, scope: String, binding: UUID, bookmark: Data) {
        self.store = store
        self.url = url
        self.id = id
        self.scope = scope
        self.binding = binding
        self.bookmark = bookmark
        presenter = ServiceVaultPresenter(url: url) {
            Task { await store.invalidateSnapshot() }
        }
        NSFileCoordinator.addFilePresenter(presenter)
    }

    deinit {
        NSFileCoordinator.removeFilePresenter(presenter)
        let store = store, url = url
        Task {
            await store.close()
            url.stopAccessingSecurityScopedResource()
        }
    }
}

enum MCPAccess: String, Codable, CaseIterable {
    case off, readOnly, readWrite
}

@MainActor
final class ServiceMCPVaults {
    private struct Grant: Codable {
        let id: String
        let name: String
        let bookmark: Data
        let scope: String
        var access: MCPAccess

        init(_ session: ServiceVaultSession, access: MCPAccess) {
            id = session.id
            name = session.url.lastPathComponent
            bookmark = session.bookmark
            scope = session.scope
            self.access = access
        }
    }

    private struct Connection {
        let session: ServiceVaultSession
        let server: ServiceMCPServer
    }

    private static let grantsKey = "mcpVaultGrantsV1"
    private let defaults: UserDefaults
    private var grants: [Grant] = []
    private var connections: [String: Connection] = [:]
    var running: Bool { !connections.isEmpty }
    var writesEnabled: Bool { connections.values.contains { $0.server.writesEnabled } }
    var onlineCount: Int { connections.count }
    var grantCount: Int { grants.count }
    var grantedRecords: [StoredVaultRecord] {
        grants.map { StoredVaultRecord(id: $0.id, name: $0.name, bookmark: $0.bookmark) }
    }
    var hasWriteConsent: Bool { grants.contains { $0.access == .readWrite } }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        guard defaults.bool(forKey: "mcpEnabled"), let data = defaults.data(forKey: Self.grantsKey),
              let saved = try? JSONDecoder().decode([Grant].self, from: data),
              Set(saved.map(\.id)).count == saved.count, saved.allSatisfy({ $0.access != .off }) else { return }
        grants = saved
    }

    func migrateLegacy(_ original: ServiceVaultSession?) {
        guard defaults.bool(forKey: "mcpEnabled"), defaults.object(forKey: Self.grantsKey) == nil else { return }
        let access: MCPAccess = MCPAuthorization.allowsWrites(in: defaults) ? .readWrite : .readOnly
        save(original.map { [Grant($0, access: access)] } ?? [])
    }

    private func save(_ next: [Grant]) {
        grants = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.grantsKey)
        defaults.set(!next.isEmpty, forKey: "mcpEnabled")
        // The old global flag must never authorize another vault.
        MCPAuthorization.revokeWrites(in: defaults)
    }

    func access(for id: String) -> MCPAccess { grants.first { $0.id == id }?.access ?? .off }
    func session(for id: String) -> ServiceVaultSession? { connections[id]?.session }

    func stop() {
        for connection in connections.values { connection.server.stop() }
        connections.removeAll()
    }

    func disable() {
        stop()
        save([])
    }

    // Revocation takes effect even if the configuration disk is now unavailable.
    func restrictAccess(for id: String, to access: MCPAccess) {
        guard let index = grants.firstIndex(where: { $0.id == id }),
              access == .off || (access == .readOnly && grants[index].access == .readWrite) else { return }
        connections.removeValue(forKey: id)?.server.stop()
        var next = grants
        if access == .off { next.remove(at: index) }
        else { next[index].access = access }
        save(next)
    }

    func configure(in directory: URL, change: (StoredVaultRecord, MCPAccess)?, movingDirectory: Bool,
                   open: (StoredVaultRecord, String?) async throws -> ServiceVaultSession,
                   isCurrent: () -> Bool) async throws {
        guard isCurrent() else { throw Self.cancelled }
        var next = grants
        var selected: ServiceVaultSession?
        if let (record, access) = change {
            let session = try await open(record, grants.first { $0.id == record.id }?.scope)
            selected = session
            let grant = Grant(session, access: access)
            if let index = next.firstIndex(where: { $0.id == record.id }) {
                next[index] = grant
            } else { next.append(grant) }
        }
        var ready: [String: Connection] = [:]
        var pending: [ServiceMCPServer] = []
        defer { for server in pending { server.stop() } }
        for (index, grant) in next.enumerated() {
            guard isCurrent() else { throw Self.cancelled }
            if !movingDirectory, let current = connections[grant.id], change?.0.id != grant.id {
                ready[grant.id] = current
                continue
            }
            do {
                let record = StoredVaultRecord(id: grant.id, name: grant.name, bookmark: grant.bookmark)
                let session: ServiceVaultSession
                if let selected, selected.id == record.id { session = selected }
                else { session = try await open(record, grant.scope) }
                guard session.id == grant.id, session.scope == grant.scope else { throw Self.cancelled }
                let server = ServiceMCPServer()
                pending.append(server)
                try await server.start(vaultID: grant.id, writable: grant.access == .readWrite) { operation, params in
                    do {
                        let encoded = try JSONSerialization.data(withJSONObject: params)
                        let data = try await session.store.perform(operation: operation, params: encoded,
                            expectedBinding: session.binding, mcpDirectoryScope: session.scope)
                        return ["ok": true, "data": try JSONSerialization.jsonObject(with: data)]
                    } catch { return ServiceHost.failure(error) }
                }
                ready[grant.id] = Connection(session: session, server: server)
                next[index] = Grant(session, access: grant.access)
            } catch {
                // A disconnected drive must not take the remaining vaults offline.
                if grant.id == change?.0.id { throw error }
            }
        }
        guard isCurrent() else { throw Self.cancelled }
        let entries = next.map { grant in
            ServiceMCPServer.Export(vaultId: grant.id, name: grant.name, access: grant.access.rawValue,
                                    connection: ready[grant.id]?.server.configuration)
        }
        try ServiceMCPServer.publish(entries, directory: directory, vaultURLs: ready.values.map { $0.session.url })
        // Publish and commit without suspension. Keep unrelated instances alive.
        for (id, old) in connections where ready[id]?.server !== old.server { old.server.stop() }
        connections = ready
        pending.removeAll()
        save(next)
    }

    private static var cancelled: NSError {
        NSError(domain: "UNAUTHORIZED", code: 1, userInfo: [NSLocalizedDescriptionKey: "笔记库或 MCP 授权已变化。"])
    }
}

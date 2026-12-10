import Foundation

private actor RequestCounter {
    private var count = 0
    func next() -> Int { count += 1; return count }
}

@main
struct LocalWebServerHarness {
    static func main() async throws {
        guard [3, 6].contains(CommandLine.arguments.count) else { exit(2) }
        let configurationURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let resources = URL(fileURLWithPath: CommandLine.arguments[2])
        let counter = RequestCounter()
        let restartFile = CommandLine.arguments.count == 6 ? URL(fileURLWithPath: CommandLine.arguments[3]) : nil
        let scope = restartFile.flatMap { _ in UUID(uuidString: CommandLine.arguments[5]).map {
            LocalWebServer.VaultScope(id: CommandLine.arguments[4], binding: $0)
        } }
        let server = LocalWebServer(resourceRoot: resources, restartFile: restartFile, vaultScope: scope, handler: { message in
            let params = message["params"] as? [String: Any] ?? [:]
            if let delay = params["delayMilliseconds"] as? Int { try? await Task.sleep(for: .milliseconds(delay)) }
            return ["ok": true, "data": ["operation": message["operation"] ?? "", "echo": params["echo"] ?? "", "count": await counter.next()]]
        }, assetHandler: { path in
            if path == "assets/test.livephoto/motion.mp4" { return Data("movie".utf8) }
            guard ["assets/image.png", "assets/photo%test.png"].contains(path) else { throw NSError(domain: "NOT_FOUND", code: 1) }
            return Data([137, 80, 78, 71])
        }, coverHandler: { path, resource in
            if path == "assets/pending.jpg" { throw LocalWebServer.AssetError.pendingDownload }
            guard path == "assets/photo%test.jpg" else { throw CocoaError(.fileNoSuchFile) }
            switch resource {
            case .viewerVersion: return (Data("1".utf8), "application/json")
            case .viewerPreview: return (Data("2560".utf8), "image/jpeg")
            case .bodyInfo: return (Data(#"{"width":1800,"height":1200,"maxWidth":1800}"#.utf8), "application/json")
            case let .body(width): return (Data(String(width).utf8), "image/jpeg")
            case .original, .viewerOriginal, .bodyAnimation: return (Data([0xff, 0xd8]), "image/jpeg")
            case .dimensions: return (Data(#"{"width":1800,"height":1200}"#.utf8), "application/json")
            case .thumbnail(40): return (Data([137, 80, 78, 71]), "image/png")
            case let .thumbnail(edge): return (Data(String(edge).utf8), "image/jpeg")
            case let .crop(width, height): return (Data("\(width)x\(height)".utf8), "image/jpeg")
            }
        })
        func publish() async throws {
            let launch = try await server.makeLaunchURL()
            let config: [String: Any] = ["baseURL": launch.absoluteString.components(separatedBy: "#")[0], "launchURL": launch.absoluteString]
            let bytes = try JSONSerialization.data(withJSONObject: config)
            guard FileManager.default.createFile(atPath: configurationURL.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else { exit(3) }
        }
        _ = try await server.start()
        try await publish()
        FileHandle.standardOutput.write(Data("READY\n".utf8))
        while let command = await Task.detached(operation: { readLine() }).value {
            if command == "stop" {
                server.stop()
                do { _ = try await server.makeLaunchURL(); exit(4) } catch { }
                FileHandle.standardOutput.write(Data("STOPPED\n".utf8))
            } else if command == "restart" {
                _ = try await server.start()
                try await publish()
                FileHandle.standardOutput.write(Data("RESTARTED\n".utf8))
            } else if command == "launch" {
                try await publish()
                FileHandle.standardOutput.write(Data("LAUNCH\n".utf8))
            } else if command == "rotate" {
                let launch = try await server.makeLaunchURL(revokingSessions: true)
                let config: [String: Any] = ["baseURL": launch.absoluteString.components(separatedBy: "#")[0], "launchURL": launch.absoluteString]
                let bytes = try JSONSerialization.data(withJSONObject: config)
                try bytes.write(to: configurationURL, options: .atomic)
                FileHandle.standardOutput.write(Data("ROTATE\n".utf8))
            }
        }
        server.stop()
    }
}

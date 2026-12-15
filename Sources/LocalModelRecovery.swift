import Foundation

enum LocalModelRecovery {
    struct Ready { let info: LocalModelInfo; let instance: String; let loaded: Bool }
    static func selected(in models: [LocalModelInfo], key: String, instance: String) -> LocalModelInfo? {
        if !key.isEmpty { return models.first { $0.key == key } }
        return models.first { $0.instances.contains(instance) }
    }
    static func serverUnavailable(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSURLErrorDomain && [NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost].contains(e.code)
    }
    static func recover(key: String, instance: String,
                        list: () async throws -> [LocalModelInfo],
                        start: () async throws -> Void,
                        load: (String) async throws -> String) async throws -> Ready {
        let models: [LocalModelInfo]
        do { models = try await list() }
        catch {
            guard serverUnavailable(error) else { throw error }
            try Task.checkCancellation()
            try await start()
            try Task.checkCancellation()
            models = try await list()
        }
        guard let info = selected(in: models, key: key, instance: instance) else {
            throw NSError(domain: "DesktopPet.Model", code: 3, userInfo: [NSLocalizedDescriptionKey: "找不到已選的本機模型；保留設定，請在 LM Studio 確認模型檔案。"])
        }
        if let running = info.instances.first(where: { $0 == instance }) ?? info.instances.first {
            return Ready(info: info, instance: running, loaded: false)
        }
        let id = try await load(info.key)
        return Ready(info: info, instance: id, loaded: true)
    }
    static func startServer() async throws {
        try await Task.detached(priority: .utility) { try startServerBlocking() }.value
    }
    private static func startServerBlocking() throws {
        let executable = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/bin/lms")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw NSError(domain: "DesktopPet.Model", code: 4, userInfo: [NSLocalizedDescriptionKey: "找不到 LM Studio CLI；請開啟 LM Studio 的本機伺服器。"])
        }
        let process = Process(), output = Pipe()
        process.executableURL = executable
        process.arguments = ["server", "start", "--port", "1234", "--bind", "127.0.0.1"]
        process.standardOutput = output; process.standardError = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + 20) == .timedOut {
            process.terminate()
            throw URLError(.timedOut)
        }
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "DesktopPet.Model", code: 5, userInfo: [NSLocalizedDescriptionKey: "LM Studio 本機伺服器啟動失敗；保留模型設定。"])
        }
    }
}

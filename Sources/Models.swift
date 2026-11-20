import Foundation
import Security

struct SwitchError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Provider: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var base: String
    var credential: UUID
    var models: [String]
    var selected: [String]
    var route: String { "relay_switch_" + id.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
}

struct Library: Codable {
    var providers: [Provider] = []
    var official: [String: String]?
}

enum VaultError: LocalizedError {
    case authorizationNeeded
    var errorDescription: String? { "这个厂商的密钥需要钥匙串授权，也可以在连接设置中重新填写 API Key。" }
}

enum Vault {
    private static func run(_ action: String, id: UUID, input: Data? = nil, process: Process = Process()) throws -> Data {
        let app = Bundle.main.bundleURL
        let tool = app.pathExtension == "app"
            ? app.appendingPathComponent("Contents/Helpers/RelayKeychain")
            : Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("RelayKeychain")
        process.executableURL = tool
        process.arguments = [action, id.uuidString]
        let output = Pipe()
        let errors = Pipe()
        let stdin = Pipe()
        process.standardInput = stdin
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        if Task.isCancelled && process.isRunning { process.terminate() }
        if let input { try stdin.fileHandleForWriting.write(contentsOf: input) }
        try stdin.fileHandleForWriting.close()
        // Drain stdout before waiting so longer tokens cannot fill the pipe.
        let result = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let code = Int32(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            if action == "read" && (code == errSecInteractionNotAllowed || code == errSecAuthFailed || code == errSecInteractionRequired) {
                throw VaultError.authorizationNeeded
            }
            if code == errSecUserCanceled { throw SwitchError("已取消钥匙串授权。") }
            if code == errSecItemNotFound { throw SwitchError("找不到已保存的密钥，请在连接设置中重新填写。") }
            let detail = code.flatMap { SecCopyErrorMessageString($0, nil) as String? } ?? "凭据组件未能完成操作。"
            throw SwitchError("无法访问钥匙串：\(detail)")
        }
        return result
    }
    static func put(_ secret: String, id: UUID, label: String) throws {
        let payload = try JSONEncoder().encode(["key": secret, "label": label])
        _ = try run("put", id: id, input: payload)
    }
    static func read(_ id: UUID) throws -> String {
        try decode(run("read", id: id))
    }
    static func readForEditor(_ id: UUID, authorize: Bool) async throws -> String {
        let process = Process()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try decode(run(authorize ? "authorize" : "read", id: id, process: process))
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
    private static func decode(_ data: Data) throws -> String {
        guard let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw SwitchError("钥匙串中的密钥为空。") }
        return key
    }
    static func requireItem(_ id: UUID) throws { _ = try run("exists", id: id) }
    static func remove(_ id: UUID) throws { _ = try run("remove", id: id) }
}

enum Endpoint {
    static func normalize(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: trimmed), let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              !trimmed.contains(where: { $0.isWhitespace }),
              c.scheme?.lowercased() == "https" ||
                (c.scheme?.lowercased() == "http" && ["127.0.0.1","localhost","[::1]","::1"].contains(host.lowercased()))
        else { throw SwitchError("请输入完整的 HTTPS API 地址。本机服务也可以使用 HTTP。") }
        while c.path.hasSuffix("/") { c.path.removeLast() }
        for suffix in ["/models", "/responses"] where c.path.hasSuffix(suffix) { c.path.removeLast(suffix.count); break }
        guard let url = c.url else { throw SwitchError("API 地址格式有误。") }
        return url
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum Discovery {
    private struct Page: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
        let has_more: Bool?
        let last_id: String?
    }

    static func load(base: URL, key: String) async throws -> [String] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 35
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let url = base.appendingPathComponent("models")
        var cursor: String?
        var cursors = Set<String>()
        var ids = Set<String>()
        for _ in 0..<100 {
            try Task.checkCancellation()
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            if let cursor { parts.queryItems = [URLQueryItem(name: "after", value: cursor)] }
            var request = URLRequest(url: parts.url!)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw SwitchError("厂商返回了无效的响应。") }
            switch http.statusCode {
            case 200..<300: break
            case 301...399: throw SwitchError("该地址要求跳转，请填写厂商最终的 API 地址。")
            case 401,403: throw SwitchError("厂商拒绝了密钥，请检查 API Key 和模型列表权限。")
            case 404: throw SwitchError("找不到模型列表，请检查 API 地址是否需要包含 /v1。")
            case 429: throw SwitchError("请求过于频繁，请稍后重新加载。")
            default: throw SwitchError("加载失败，厂商返回 HTTP \(http.statusCode)。")
            }
            var payload = Data()
            for try await byte in bytes {
                guard payload.count < 4_194_304 else { throw SwitchError("模型列表超过 4 MB，无法加载。") }
                payload.append(byte)
            }
            guard let page = try? JSONDecoder().decode(Page.self, from: payload) else {
                throw SwitchError("模型列表格式不兼容，需要包含 data 和模型 id 的 JSON。")
            }
            for m in page.data where !m.id.isEmpty && m.id.utf8.count <= 512 && !m.id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                ids.insert(m.id)
            }
            if page.has_more != true {
                guard !ids.isEmpty else { throw SwitchError("厂商未返回可用模型，请检查密钥权限。") }
                return ids.sorted()
            }
            guard let next = page.last_id ?? page.data.last?.id, cursors.insert(next).inserted else {
                throw SwitchError("厂商返回了重复的分页，请重新加载。")
            }
            cursor = next
        }
        throw SwitchError("模型列表分页过多，请检查厂商接口。")
    }
}

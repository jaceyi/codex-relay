import Foundation
import CryptoKit
import Darwin

struct ParsedConfig: Decodable {
    var values: [String: String] = [:]
    var ranges: [String: [Int]] = [:]
    var blocks: [String: [[Int]]] = [:]

    static func parse(_ text: String) throws -> Self {
        guard !text.utf8.contains(0), let ptr = text.withCString({ relay_inspect_toml($0) }) else {
            throw SwitchError("Codex 配置包含无效字符。")
        }
        defer { free(ptr) }
        let data = Data(String(cString: ptr).utf8)
        if let error = try? JSONDecoder().decode([String: String].self, from: data)["error"] {
            throw SwitchError(error)
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }
    var isOfficial: Bool {
        (values["model_provider"] ?? "openai") == "openai" &&
        ["model_catalog_json", "profile", "openai_base_url"].allSatisfy { values[$0] == nil } &&
        values["forced_login_method"] != "api"
    }
}

enum Files {
    static let fm = FileManager.default
    static func folder(_ u: URL) throws {
        try fm.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    static func bytes(_ u: URL) throws -> Data? {
        do { return try Data(contentsOf: u) }
        catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError { return nil }
    }
    static func write(_ data: Data, to u: URL, beforeCommit: () throws -> Void = {}) throws {
        try folder(u.deletingLastPathComponent())
        let temp = u.deletingLastPathComponent().appendingPathComponent(".relay-" + UUID().uuidString)
        let fd = Darwin.open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { unlink(temp.path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        try beforeCommit()
        guard Darwin.rename(temp.path, u.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}

struct Settings {
    let codex: URL
    let support: URL
    static var live: Self {
        let home = Files.fm.homeDirectoryForCurrentUser
        let dir = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        return Self(codex: dir.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? home.appendingPathComponent(".codex"),
                    support: home.appendingPathComponent("Library/Application Support/RelaySwitch"))
    }
    var config: URL { codex.appendingPathComponent("config.toml").resolvingSymlinksInPath() }
    var libraryURL: URL { support.appendingPathComponent("providers.json") }
    func keyFile(_ id: UUID) -> URL {
        support.appendingPathComponent("credentials").appendingPathComponent(id.uuidString)
    }
    func hasKey(_ id: UUID) -> Bool {
        Files.fm.fileExists(atPath: keyFile(id).path)
    }
    func readKey(_ id: UUID) throws -> String {
        guard let data = try Files.bytes(keyFile(id)), let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw SwitchError("请在厂商的连接设置中重新填写并保存 API Key，以启用本机文件存储。")
        }
        return key
    }
    private func removeKey(_ id: UUID) throws {
        do { try Files.fm.removeItem(at: keyFile(id)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError { }
    }
    // Decode only the auth mode. Old Codex files can identify API-key login by field presence.
    // Keychain-backed accounts have no reliable file hint and are left to Codex.
    private struct LoginHint: Decodable {
        let apiOnly: Bool
        enum Keys: String, CodingKey { case mode = "auth_mode", api = "OPENAI_API_KEY", tokens }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            if let mode = try c.decodeIfPresent(String.self, forKey: .mode) {
                apiOnly = ["apikey", "api_key", "api"].contains(mode.lowercased())
            } else {
                let hasAPI = c.contains(.api) && (try? c.decodeNil(forKey: .api)) == false
                let hasTokens = c.contains(.tokens) && (try? c.decodeNil(forKey: .tokens)) == false
                apiOnly = hasAPI && !hasTokens
            }
        }
    }
    func usesAPIKeyFile(_ parsed: ParsedConfig) -> Bool {
        guard ["file", nil].contains(parsed.values["cli_auth_credentials_store"]),
              let data = try? Data(contentsOf:codex.appendingPathComponent("auth.json")),
              let hint = try? JSONDecoder().decode(LoginHint.self, from:data) else { return false }
        return hint.apiOnly
    }
    func readLibrary() throws -> Library {
        guard let data = try Files.bytes(libraryURL) else { return Library() }
        do { return try JSONDecoder().decode(Library.self, from: data) }
        catch { throw SwitchError("无法读取已保存的厂商。请检查 Relay 数据目录中的 providers.json。") }
    }
    func readConfig() throws -> (Data?, String, ParsedConfig) {
        let data = try Files.bytes(config)
        guard let text = String(data: data ?? Data(), encoding: .utf8) else { throw SwitchError("Codex 配置需要使用 UTF-8 编码。") }
        return (data, text, try ParsedConfig.parse(text))
    }

    func locked<T>(_ body: () throws -> T) throws -> T {
        try Files.folder(support)
        let fd = Darwin.open(support.appendingPathComponent("settings.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw SwitchError("无法写入 Relay 的数据目录。") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw SwitchError("另一个 Relay 窗口正在保存，请稍后重试。") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    static func quoted(_ value: String) throws -> String {
        // JSON escapes are also basic-string escapes in TOML, except an escaped slash.
        let data = try JSONEncoder().encode(value)
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }

    // Only use OpenAI metadata for models served by the official API.
    private func modelCapabilities(_ provider: Provider) -> [String: [String: Any]] {
        guard let endpoint = URL(string: provider.base),
              endpoint.scheme?.lowercased() == "https", endpoint.host?.lowercased() == "api.openai.com",
              endpoint.port == nil || endpoint.port == 443, endpoint.path == "/v1" else { return [:] }
        let fields = ["input_modalities", "supported_reasoning_levels", "default_reasoning_level",
                      "supports_reasoning_effort_updates", "supports_image_detail_original"]
        var result: [String: [String: Any]] = [:]
        for file in ["models_cache.codex_work_desktop.json", "models_cache.json"] {
            guard let data = try? Data(contentsOf: codex.appendingPathComponent(file)),
                  let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = catalog["models"] as? [[String: Any]] else { continue }
            for model in models {
                guard let id = model["slug"] as? String, result[id] == nil,
                      model["input_modalities"] is [String], model["supported_reasoning_levels"] is [[String: String]]
                else { continue }
                result[id] = model.filter { fields.contains($0.key) }
            }
        }
        // Fresh API-only installations may have no Codex model cache yet.
        if result["gpt-6.2-astra"] == nil {
            result["gpt-6.2-astra"] = [
                "input_modalities": ["text", "image"], "default_reasoning_level": "low",
                "supported_reasoning_levels": ["low", "medium", "high", "xhigh", "max"].map {
                    ["effort": $0, "description": $0]
                }
            ]
        }
        return result
    }

    private func catalog(_ p: Provider) throws -> URL {
        let capabilities = modelCapabilities(p)
        let rows: [[String: Any]] = p.selected.enumerated().map { index, id in
            let row: [String: Any] = ["slug": id, "display_name": id, "description": p.name,
             "visibility": "list", "supported_in_api": true, "priority": index,
             "supported_reasoning_levels": [], "shell_type": "shell_command",
             "base_instructions": "You are Codex, a coding assistant working with the user in a shared workspace. Use available tools to complete the user's task.",
             "supports_reasoning_summaries": false, "support_verbosity": false,
             "truncation_policy": ["mode": "tokens", "limit": 10000],
             "experimental_supported_tools": [], "input_modalities": ["text"]]
            return row.merging(capabilities[id] ?? [:]) { _, capability in capability }
        }
        let data = try JSONSerialization.data(withJSONObject: ["models":rows], options: [.sortedKeys])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let path = support.appendingPathComponent("catalogs/\(digest).json")
        if try Files.bytes(path) != data { try Files.write(data, to: path) }
        return path
    }

    private static let preferences = ["model", "service_tier", "model_reasoning_effort", "review_model", "forced_login_method"]
    private static let routing = ["model_provider", "model_catalog_json", "profile", "openai_base_url"] + preferences

    // Prepare independent data first. The last atomic rename selects a complete configuration.
    // Caller holds the library lock. Model files are immutable while old clients may use them.
    func apply(_ provider: Provider?, library: inout Library) throws {
        let (old, original, parsed) = try readConfig()
        if parsed.isOfficial && !usesAPIKeyFile(parsed) {
            library.official = parsed.values.filter { Self.preferences.contains($0.key) }
        }
        var newValues: [String: String]
        var definition: String?
        if let p = provider {
            guard let model = p.selected.first, Set(p.selected).isSubset(of: Set(p.models)) else {
                throw SwitchError("请先加载列表并至少选择一个模型。")
            }
            newValues = ["model_provider":p.route, "model":model, "model_catalog_json":try catalog(p).path]
            let auth = try "auth = { command = \"/bin/cat\", args = [\(Self.quoted(keyFile(p.credential).path))], timeout_ms = 30000 }"
            definition = try ["[model_providers.\(p.route)]", "name = " + Self.quoted(p.name), "base_url = " + Self.quoted(p.base),
                              "wire_api = \"responses\"", auth].joined(separator: "\n")
        } else {
            newValues = library.official ?? [:]
            // Prefer the existing ChatGPT login when another switcher selected API-key login.
            if parsed.values["forced_login_method"] == "api" || usesAPIKeyFile(parsed) { newValues["forced_login_method"] = "chatgpt" }
        }
        var remove = IndexSet()
        var additions: [String] = []
        for key in Self.routing where parsed.values[key] != newValues[key] {
            if let r = parsed.ranges[key] { remove.insert(integersIn: r[0]..<r[1]) }
            if let v = newValues[key] { additions.append(try key + " = " + Self.quoted(v)) }
        }
        let managed = Set(library.providers.map(\.route))
        for (id, spans) in parsed.blocks where managed.contains(id) {
            if spans.isEmpty && id == provider?.route {
                throw SwitchError("这个厂商的配置已被其他工具修改。请先在 Codex 配置中核对同名条目。")
            }
            for r in spans { remove.insert(integersIn: r[0]..<r[1]) }
        }
        var lines = original.components(separatedBy: "\n").enumerated().compactMap { remove.contains($0.offset) ? nil : $0.element }
        lines.insert(contentsOf: additions, at: 0)
        if let definition {
            if lines.last == "" { lines.removeLast() }
            lines.append(definition)
            lines.append("")
        }
        let updated = lines.joined(separator: "\n")
        let check = try ParsedConfig.parse(updated)
        guard Self.routing.allSatisfy({ check.values[$0] == newValues[$0] }),
              provider.map({ !(check.blocks[$0.route] ?? []).isEmpty }) ?? true else {
            throw SwitchError("未能验证模型设置，原配置已保留。")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let old, original != updated {
            try Files.write(old, to: support.appendingPathComponent("previous-config.toml"))
        }
        try Files.write(try encoder.encode(library), to: libraryURL)
        if original != updated {
            try Files.write(Data(updated.utf8), to: config) {
                guard try Files.bytes(config) == old else { throw SwitchError("Codex 刚刚修改了配置，请再切换一次。") }
            }
        }
    }

    func activate(id: UUID?) throws {
        try locked {
            var book = try readLibrary()
            let provider = book.providers.first { $0.id == id }
            if id != nil && provider == nil { throw SwitchError("厂商已被移除，请重新选择。") }
            if let provider { _ = try readKey(provider.credential) }
            try apply(provider, library: &book)
        }
    }

    func save(_ draft: Provider, key: String?, previous: Provider?) throws {
        try locked {
            var book = try readLibrary()
            let stored = book.providers.first { $0.id == draft.id }
            guard stored == previous else { throw SwitchError("厂商设置已在其他窗口更改，请重新打开编辑。") }
            var p = draft
            if let key {
                p.credential = UUID()
                guard !key.isEmpty, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                    throw SwitchError("请填写有效的单行 API Key。")
                }
                try Files.write(Data(key.utf8), to: keyFile(p.credential))
            } else {
                guard let stored, stored.base == p.base, stored.credential == p.credential else {
                    throw SwitchError("请填写这个 API 地址对应的 API Key。")
                }
                _ = try readKey(p.credential)
            }
            if let i = book.providers.firstIndex(where: { $0.id == p.id }) { book.providers[i] = p }
            else { book.providers.append(p) }
            do { try apply(p, library: &book) }
            catch {
                // A failure after writing the library can leave a saved, inactive provider.
                // Keep both credentials if either the old config or new library references them.
                if key != nil, let persisted = try? readLibrary(),
                   !persisted.providers.contains(where: { $0.credential == p.credential }) { try? removeKey(p.credential) }
                throw error
            }
            if let stored, stored.credential != p.credential { try removeKey(stored.credential) }
        }
    }

    func delete(_ p: Provider) throws {
        try locked {
            var book = try readLibrary()
            guard book.providers.first(where: { $0.id == p.id }) == p else { throw SwitchError("厂商设置已更改，请重新选择。") }
            if try readConfig().2.values["model_provider"] == p.route { try apply(nil, library: &book) }
            book.providers.removeAll { $0.id == p.id }
            try Files.write(try JSONEncoder().encode(book), to: libraryURL)
            try removeKey(p.credential)
        }
    }
}

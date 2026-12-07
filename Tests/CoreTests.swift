import Foundation
// Run only with a fresh temporary directory. Never import production settings or credentials.
@main struct CoreTests {
    static func main() async throws {
        let scratch = URL(fileURLWithPath:CommandLine.arguments[1])
        let settings = Settings(codex:scratch.appendingPathComponent("codex"),support:scratch.appendingPathComponent("support"))
        let base = CommandLine.arguments[2]
        let models = try await Discovery.load(base:Endpoint.normalize(base+"/models/"),key:"fixture-key")
        precondition(models == ["alpha","beta","gamma"])
        do {
            _ = try await Discovery.load(base:Endpoint.normalize(base),key:"invalid")
            fatalError("Unexpected success with rejected key")
        } catch let e as SwitchError { precondition(e.message.contains("密钥")) }
        let p = Provider(name:"测试 \"厂商\"",base:base,credential:UUID(),models:models,selected:["gamma","alpha"])
        let q = Provider(name:"第二家",base:base,credential:UUID(),models:models,selected:["beta"])
        let unrelated = """
        # 外部工具的设置
        notify = ["my-program", "含中文"]
        note = \"\"\"
        [model_providers.fake]
        model = "an example"
        \"\"\"
        [projects."/tmp/演示"]
        trust_level = "trusted"
        [model_providers.other]
        name = "Other"
        base_url = "http://127.0.0.1:8080/v1"
        """
        let official = "model = 'official-choice' # preference\nservice_tier = \"fast\"\nmodel_reasoning_effort = \"high\"\n" + unrelated + "\n"
        let auth = settings.codex.appendingPathComponent("auth.json")
        let marker = Data(#"{"test":"untouched"}"#.utf8)
        try Files.write(marker,to:auth)
        try Files.write(Data(official.utf8),to:settings.config)
        var book = Library(providers:[p,q])
        try settings.apply(p,library:&book)
        let first = try settings.readConfig()
        precondition(first.2.values["model"] == "gamma")
        precondition(first.1.contains(unrelated))
        precondition(first.2.values["service_tier"] == nil)
        let backup = try Data(contentsOf:settings.support.appendingPathComponent("previous-config.toml"))
        precondition(backup == Data(official.utf8))
        try settings.apply(q,library:&book)
        let second = try settings.readConfig()
        precondition(second.2.blocks.keys.sorted() == [q.route])
        try settings.apply(nil,library:&book)
        let restored = try settings.readConfig()
        precondition(restored.2.isOfficial && restored.2.values["model"]=="official-choice")
        precondition(restored.2.values["service_tier"]=="fast" && restored.2.values["model_reasoning_effort"]=="high")
        precondition(restored.2.blocks.isEmpty && restored.1.contains(unrelated))
        let stillAuth = try Data(contentsOf:auth)
        precondition(stillAuth == marker)
        // First launch under another switcher's custom route must not treat it as ChatGPT.
        try Files.write(Data(("model_provider='other'\nmodel='foreign'\n" + unrelated).utf8),to:settings.config)
        var fresh = Library(providers:[p])
        try settings.apply(nil,library:&fresh)
        let clean = try settings.readConfig()
        precondition(clean.2.isOfficial && clean.2.values["model"] == nil && clean.1.contains(unrelated))
        // Another switcher may leave a legacy API key in the login file. Ask Codex for
        // ChatGPT login in that case, without deleting or rewriting its authentication.
        let legacy = Data(#"{"OPENAI_API_KEY":"fixture-not-real","tokens":null}"#.utf8)
        try Files.write(legacy,to:auth)
        try settings.apply(nil,library:&fresh)
        let login = try settings.readConfig().2
        precondition(login.values["forced_login_method"]=="chatgpt")
        let untouched = try Data(contentsOf:auth)
        precondition(untouched == legacy)
        try Files.write(marker,to:auth)
        // Reject malformed input without touching it.
        let broken = Data("[bad\n".utf8); try Files.write(broken,to:settings.config)
        do { try settings.apply(p,library:&book); fatalError("Expected parse error") } catch is SwitchError {}
        let stillBroken = try Data(contentsOf:settings.config); precondition(stillBroken==broken)
        try Files.write(Data("# fixture\n".utf8), to: settings.config)
        let astra = "gpt-6.2-astra"
        var api = Provider(name: "OpenAI", base: "https://api.openai.com/v1", credential: UUID(),
                           models: [astra, "alpha"], selected: [astra, "alpha"])
        // The old library has only a Keychain UUID. A failed switch must preserve the active config.
        var existing = Library(providers: [api, q])
        try settings.apply(nil, library: &existing)
        do { try settings.activate(id: api.id); fatalError("Expected a request to re-enter the legacy key") }
        catch let error as SwitchError { precondition(error.message.contains("重新填写")) }
        try settings.delete(q)
        try settings.save(api, key: "first-fixture-key", previous: api)
        api = try settings.readLibrary().providers[0]
        let firstKey = settings.keyFile(api.credential)
        let permissions = try FileManager.default.attributesOfItem(atPath: firstKey.path)
        precondition(permissions[.posixPermissions] as? Int == 0o600)
        let folder = try FileManager.default.attributesOfItem(atPath: firstKey.deletingLastPathComponent().path)
        precondition(folder[.posixPermissions] as? Int == 0o700)
        func catalogRows() throws -> [[String: Any]] {
            let path = try settings.readConfig().2.values["model_catalog_json"]!
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            return json["models"] as! [[String: Any]]
        }
        let fallback = try catalogRows()
        precondition(fallback[0]["input_modalities"] as? [String] == ["text", "image"])
        precondition((fallback[0]["supported_reasoning_levels"] as? [[String: String]])!.contains { $0["effort"] == "high" })
        let cached = ["models": [["slug": astra, "default_reasoning_level": "high", "input_modalities": ["text", "image"],
                                  "supported_reasoning_levels": [["effort": "low", "description": "Low"], ["effort": "high", "description": "High"]]]]]
        try Files.write(try JSONSerialization.data(withJSONObject: cached), to: settings.codex.appendingPathComponent("models_cache.json"))
        try settings.save(api, key: "fixture-key", previous: api)
        precondition(!FileManager.default.fileExists(atPath: firstKey.path))
        api = try settings.readLibrary().providers[0]
        try settings.activate(id: nil)
        try settings.activate(id: api.id)
        let rows = try catalogRows()
        precondition(rows[0]["default_reasoning_level"] as? String == "high")
        precondition(rows[1]["input_modalities"] as? [String] == ["text"])
        for file in [settings.config, settings.libraryURL, settings.support.appendingPathComponent("previous-config.toml")] {
            let content = try String(contentsOf: file, encoding: .utf8)
            precondition(!content.contains("fixture-key"))
        }
        // Exercise delete with an active file-backed provider, then re-create it for RPC.
        try settings.delete(api)
        precondition(!settings.hasKey(api.credential))
        api.name = "Company gateway"
        api.base = base
        try settings.save(api, key: "fixture-key", previous: nil)
        let gatewayRows = try catalogRows()
        precondition(gatewayRows[0]["supported_reasoning_levels"] as? [[String: String]] == rows[0]["supported_reasoning_levels"] as? [[String: String]])
        precondition((gatewayRows[1]["supported_reasoning_levels"] as? [[String: String]])?.isEmpty == true)
        print("PASS — model discovery, switching, restore, legacy migration, file permissions, rotation and catalog capabilities")
    }
}

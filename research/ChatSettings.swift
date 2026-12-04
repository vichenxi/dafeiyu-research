import Foundation
import Security

struct ChatIssue: LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? { message }
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
}

struct ChatSettings: Codable {
    var base = "https://api.deepseek.com"
    var model = "deepseek-flash"
    var key = ""
    var enabled = false
    var metadata = false
    var instruction = ""
    var ready: Bool { enabled && !key.isEmpty }
    var publicFields: [String:Any] {
        ["base":base, "model":model, "hasKey":!key.isEmpty, "enabled":enabled,
         "metadata":metadata, "instruction":instruction]
    }

    func applying(_ input: [String:Any]) throws -> ChatSettings {
        guard let raw = input["base"] as? String,
              let parts = URLComponents(string:raw.trimmingCharacters(in:.whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let address = parts.url, let model = input["model"] as? String,
              model.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,95}$"#, options:.regularExpression) != nil,
              let typed = input["key"] as? String, let enabled = input["enabled"] as? Bool,
              let metadata = input["metadata"] as? Bool, let instruction = input["instruction"] as? String,
              instruction.count <= 600 else {
            throw ChatIssue("invalid_settings","请检查 HTTPS 服务地址、模型名称和补充设定。")
        }
        var next = self
        next.base = address.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn:"/"))
        if next.base.hasSuffix("/chat/completions") { next.base.removeLast("/chat/completions".count) }
        if next.base != base { next.key = "" }
        let replacement = typed.trimmingCharacters(in:.whitespacesAndNewlines)
        if !replacement.isEmpty {
            guard replacement.utf8.count <= 512, replacement.utf8.allSatisfy({ (33...126).contains($0) }) else {
                throw ChatIssue("invalid_key","密钥格式不正确，请重新粘贴。")
            }
            next.key = replacement
        }
        guard !enabled || !next.key.isEmpty else {
            throw ChatIssue("missing_key","启用联网需要密钥。更换服务地址时请重新填写该服务的密钥。")
        }
        next.model = model
        next.enabled = enabled
        next.metadata = metadata
        next.instruction = instruction.trimmingCharacters(in:.whitespacesAndNewlines)
        return next
    }
}

// All configuration is one item so replacing the destination and credential is atomic.
final class ChatSettingsStore {
    private let temporary: Bool
    private var memory = ChatSettings()
    private let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"org.localresearch.dafeiyu.chat",
        kSecAttrAccount as String:"provider"
    ]
    init(temporary: Bool = false) { self.temporary = temporary }
    private func failure() -> ChatIssue { ChatIssue("keychain","无法访问登录钥匙串。请解锁后重试。") }
    func read() throws -> ChatSettings {
        if temporary { return memory }
        var spec = query
        spec[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(spec as CFDictionary, &result)
        if status == errSecItemNotFound { return ChatSettings() }
        guard status == errSecSuccess, let data = result as? Data,
              let settings = try? JSONDecoder().decode(ChatSettings.self, from:data) else { throw failure() }
        return settings
    }
    func save(_ value: ChatSettings) throws {
        if temporary { memory = value; return }
        let data = try JSONEncoder().encode(value)
        let updated = SecItemUpdate(query as CFDictionary,[kSecValueData:data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw failure() }
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = data
        guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw failure() }
    }
    func remove() throws {
        if temporary { memory = ChatSettings(); return }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure() }
    }
}

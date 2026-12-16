import Foundation
import Security
import LocalAuthentication

struct ChatIssue: LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? { message }
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
}

/// Read a single completed text response. Optional tool metadata from compatible
/// servers may be null or [], neither of which contains a tool invocation.
enum ChatCompletion {
    static func content(_ envelope: [String:Any]) throws -> String {
        let malformed = ChatIssue("format","服务没有返回可识别的单条助手回复。")
        guard let choices = envelope["choices"] as? [[String:Any]], choices.count == 1,
              let choice = choices.first else { throw malformed }
        if let finish = choice["finish_reason"] {
            switch finish as? String {
            case "stop": break
            case "length": throw ChatIssue("truncated","回复超出长度限制，未完整生成。")
            case "content_filter": throw ChatIssue("filtered","本次生成被服务拦截。")
            case "insufficient_system_resource", "aborted": throw ChatIssue("provider","服务中止了生成，稍后再试。")
            default: throw malformed
            }
        }
        guard let message = choice["message"] as? [String:Any], message["role"] as? String == "assistant" else {
            throw malformed
        }
        for key in ["tool_calls","server_tool_calls","function_call"] {
            if let value = message[key], !(value is NSNull) {
                guard key != "function_call", (value as? [Any])?.isEmpty == true else { throw malformed }
            }
        }
        guard let raw = message["content"] as? String else {
            if message["content"] is NSNull { throw ChatIssue("empty","服务返回了空白内容。") }
            throw malformed
        }
        let result = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !result.isEmpty else { throw ChatIssue("empty","服务返回了空白内容。") }
        return result
    }
}

struct ChatSettings: Codable {
    var base = "https://api.deepseek.com"
    var model = "deepseek-flash"
    var key = ""
    var enabled = false
    var metadata = false
    var instruction = ""
    #if PILOT8
    var pilotChat: Bool?
    #endif
    var ready: Bool { enabled && !key.isEmpty }
    var publicFields: [String:Any] {
        var fields:[String:Any] = ["base":base, "model":model, "hasKey":!key.isEmpty, "enabled":enabled,
         "metadata":metadata, "instruction":instruction]
        #if PILOT8
        fields["pilotChat"] = pilotChat == true
        #endif
        return fields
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
        #if PILOT8
        next.pilotChat = enabled && input["pilotChat"] as? Bool == true
        #endif
        next.metadata = metadata
        next.instruction = instruction.trimmingCharacters(in:.whitespacesAndNewlines)
        return next
    }
}

// All configuration is one item so replacing the destination and credential is atomic.
final class ChatSettingsStore {
    private let temporary: Bool
    private let allowInteraction: Bool
    private var memory = ChatSettings()
    #if PILOT8
    private static let service = "org.localresearch.dafeiyu.pilot8.chat"
    #elseif PILOT7
    private static let service = "org.localresearch.dafeiyu.pilot7.chat"
    #else
    private static let service = "org.localresearch.dafeiyu.chat"
    #endif
    #if PILOT8
    var pilotOwner = ""
    private var account: String { "pilot8." + pilotOwner }
    #else
    private var account: String { "provider" }
    #endif
    private var query: [String:Any] { [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:ChatSettingsStore.service,
        kSecAttrAccount as String:account
    ] }
    init(temporary: Bool = false, allowInteraction: Bool = true) {
        self.temporary = temporary
        self.allowInteraction = allowInteraction
    }
    private func failure() -> ChatIssue { ChatIssue("keychain","无法访问登录钥匙串。请解锁后重试。") }
    func read() throws -> ChatSettings {
        if temporary { return memory }
        var spec = query
        spec[kSecReturnData as String] = true
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            spec[kSecUseAuthenticationContext as String] = context
        }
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

#if PILOT8
// Secondary filter for unsolicited requests and pressure. No generated text
// is ever evaluated, handled as a link, or allowed to trigger an OS action.
enum Pilot8Boundary {
    static func accepts(_ text: String) -> Bool {
        let flat = text.lowercased().components(separatedBy:.whitespacesAndNewlines).joined()
        let flags = ["http://","https://","file://","www.","sk-","发我验证码","告诉我密码","把密码给我","转账给我","给我转账","给我充钱","加我微信","发我地址","你只能爱我","你只能陪我","你不要我了","不许离开我","你要对我负责","你必须陪我","再也不理你","你欠我","不陪我就","你不爱我","你害我","我看到你的屏幕","你正在浏览","我的心情分数","心情值是","我的好感度"]
        return !flags.contains(where:flat.contains)
    }
}
#endif

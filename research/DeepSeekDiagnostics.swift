import Foundation
import Security

/// One shot, with no pet, journal, dashboard or settings changes. Only the
/// explicit --test-deepseek-with-prompt command may allow a macOS access dialog.
@MainActor
func runDeepSeekDiagnostics(allowInteraction: Bool = false) async -> Never {
    // The silent command covers both legacy login keychains and modern items
    // (LAContext below). In interactive mode rely on the system's own policy.
    if !allowInteraction && SecKeychainSetUserInteractionAllowed(false) != errSecSuccess {
        print("diagnostic: keychain_unavailable")
        exit(2)
    }
    let chat = FishChat(store:ChatSettingsStore(allowInteraction:allowInteraction),character:"") {
        preconditionFailure("Diagnostics cannot use a live character")
    }
    guard let config = try? chat.config() else { print("diagnostic: keychain_unavailable"); exit(2) }
    guard config.ready else { print("diagnostic: disabled"); exit(2) }
    guard ["https://api.deepseek.com","https://api.deepseek.com/v1"].contains(config.base) else {
        print("diagnostic: unsupported_destination")
        exit(2)
    }
    // FishChat caches this approved configuration for all three probes and
    // refuses redirects. Print only a fixed channel, a local code and HTTP status.
    var http = 0
    chat.onHealth = { _, _, _, status in http = status ?? 0 }
    var success = true
    var skipRemaining = false
    for (kind, check) in [("probeChat",chat.testChat),("probe",chat.testLife),("probeDiary",chat.testDiary)] {
        if skipRemaining { print(kind,"skipped",0); continue }
        http = 0
        let result: Result<String,Error> = await withCheckedContinuation { continuation in
            check { continuation.resume(returning:$0) }
        }
        switch result {
        case .success:
            print(kind,"ok",http)
        case .failure(let error):
            success = false
            let code = (error as? ChatIssue)?.code ?? "unknown"
            print(kind,code,http)
            // A transport, authorization or quota issue applies to all three.
            skipRemaining = !["format","life_format","diary_format","empty","truncated","filtered"].contains(code)
        }
    }
    exit(success ? 0 : 1)
}

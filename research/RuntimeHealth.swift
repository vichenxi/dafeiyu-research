import Foundation

/// Local diagnostics for this run. Neither inputs, credentials nor model output are accepted.
struct RuntimeHealth {
    struct Sample {
        let code: String
        let at: Date
        let milliseconds: Int
        let http: Int?
        let lastSuccess: Date?
        let recoveredFrom: String?

        var fields: [String:String] {
            var values = ["request_result":code, "request_ms":String(milliseconds)]
            if let http { values["http_status"] = String(http) }
            return values
        }

        var summary: [String:Any] {
            ["code":code,"at":at.timeIntervalSince1970,"ms":milliseconds,
             "http":http ?? 0,"lastSuccess":lastSuccess?.timeIntervalSince1970 ?? 0,
             "recoveredFrom":recoveredFrom ?? ""]
        }
    }
    private var samples = [String:Sample]()
    var snapshot: [String:[String:Any]] { samples.mapValues { $0.summary } }
    var lifeFields: [String:String] { samples["life"]?.fields ?? [:] }

    mutating func record(_ channel: String, _ code: String, _ ms: Int, _ http: Int?, at time: Date = Date()) {
        guard ["chat","life","diary","probe","probeChat","probeDiary","models"].contains(channel),
              code != "cancelled" else { return }
        let result = code.range(of:#"^[a-z_]{1,40}$"#,options:.regularExpression) == nil ? "unknown" : code
        let prior = samples[channel]
        samples[channel] = Sample(code:result,at:time,milliseconds:max(0,ms),http:http,
                                  lastSuccess:result == "ok" ? time : prior?.lastSuccess,
                                  recoveredFrom:result == "ok" && prior?.code != "ok" ? prior?.code : nil)
    }
}

/// Transient errors bring the next awake tick forward at most twice.
/// Never replay an earlier moment, resend a saved request or poll a sleeping device.
struct LifeRecovery {
    private var attempts = 0
    private(set) var blockedCode: String?
    mutating func delay(for code: String) -> TimeInterval? {
        let configuration = ["unauthorized","balance","not_found","request","rejected","disabled","changed","keychain"]
        blockedCode = configuration.contains(code) ? code : nil
        guard ["network","timeout","limited","provider","empty"].contains(code) else {
            attempts = 0
            return nil
        }
        guard attempts < 2 else { return nil }
        attempts += 1
        return attempts == 1 ? 120 : 300
    }
}

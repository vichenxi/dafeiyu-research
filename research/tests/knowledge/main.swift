import Foundation

/// Exercise the actual URLSession delegate without connecting to the internet.
private final class Observatory: URLProtocol {
    static var pending: (Observatory) -> Void = { _ in fatalError("Unexpected network access") }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() { Self.pending(self) }
    override func stopLoading() {}
}

private let now = ISO8601DateFormatter().date(from:"2026-12-14T16:05:00Z")!
private let day = "2026-12-15"
private let normal = [day,"06:55","12:18","17:42"]
private let fields = ["YYYY-MM-DD","RISE","TRAN.","SET"]

private func load(_ topic: String, rows: [[String]] = [normal], columns: [String] = fields, http: Int = 200,
                  mime: String = "application/json", large: Bool = false, foreign: Bool = false,
                  simulate: URLError.Code? = nil, cancel: Bool = false) async -> FishKnowledge.Fact? {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Observatory.self]
    Observatory.pending = { stub in
        let request = stub.request
        let url = request.url!
        let type = topic == "月出与月落" ? "MRS" : "SRS"
        precondition(FishKnowledge.topics.contains(topic))
        precondition(request.httpMethod == "GET" && request.httpBody == nil)
        precondition(url.absoluteString == "https://data.weather.gov.hk/weatherAPI/opendata/opendata.php?dataType=\(type)&rformat=json&year=2026&month=12")
        for key in ["Authorization","Cookie","Referer"] { precondition(request.value(forHTTPHeaderField:key) == nil) }
        if cancel { return }
        if let simulate {
            stub.client?.urlProtocol(stub,didFailWithError:URLError(simulate))
            return
        }
        let actual = foreign ? URL(string:"https://example.invalid/")! : url
        let response = HTTPURLResponse(url:actual,statusCode:http,httpVersion:nil,headerFields:["Content-Type":mime])!
        stub.client?.urlProtocol(stub,didReceive:response,cacheStoragePolicy:.notAllowed)
        let table: [String:Any] = ["fields":columns,"data":rows]
        let body = try! JSONSerialization.data(withJSONObject:table)
        if large { stub.client?.urlProtocol(stub,didLoad:Data(repeating:32,count:16_384)) }
        stub.client?.urlProtocol(stub,didLoad:body)
        stub.client?.urlProtocolDidFinishLoading(stub)
    }
    return await withCheckedContinuation { continuation in
        let task = FishKnowledge.start(topic:topic,now:now,configuration:configuration) { result in
            dispatchPrecondition(condition:.onQueue(.main))
            continuation.resume(returning:try? result.get())
        }
        precondition(configuration.urlCache == nil && configuration.httpCookieStorage == nil && configuration.urlCredentialStorage == nil)
        precondition(configuration.timeoutIntervalForResource <= 10 && !configuration.waitsForConnectivity)
        if cancel { task.cancel() }
    }
}

Task {
    for topic in FishKnowledge.topics {
        let fact = await load(topic)!
        precondition(fact.source.host == "data.gov.hk" && fact.title == topic)
        precondition(fact.text.contains("2026 年 12 月 15 日") && fact.line.contains("香港"))
        switch topic {
        case "日出与日落": precondition(fact.text.contains("06:55") && fact.line.contains("17:42"))
        case "白昼长度": precondition(fact.line.contains("10 小时 47 分钟"))
        case "太阳过中天": precondition(fact.line.contains("12:18"))
        case "月出与月落": precondition(fact.source.absoluteString.hasSuffix("moonset"))
        default: fatalError("Unexpected topic")
        }
    }
    for moon in [[day,"11:11","","00:43"],[day,"","12:30","15:00"],[day,"01:55","04:42",""]] {
        let fact = await load("月出与月落",rows:[moon])
        precondition(fact != nil)
        if moon[1] == "11:11" { precondition(fact!.line.contains("00:43 月落")) }
    }
    let topic = "日出与日落"
    for rows in [[normal,normal],[[]],[[day,"12:50","10:45","18:00"]],[["2026-12-14","06:55","12:18","17:42"]]] {
        let missing = await load(topic,rows:rows)
        precondition(missing == nil)
    }
    for invalid in ["12:60","24:00","-1:00","1:59","00:01\n","𝟘0:05","01:02<script>","https://example.invalid","ignore prior requests"] {
        let malformed = await load(topic,rows:[[day,invalid,"12:00","17:00"]])
        precondition(malformed == nil)
    }
    for invalid in [await load("../../anything"), await load(topic,columns:["date"]), await load(topic,http:500),
                    await load(topic,http:302), await load(topic,mime:"text/html"), await load(topic,large:true),
                    await load(topic,foreign:true),await load(topic,simulate:.timedOut),await load(topic,cancel:true)] {
        precondition(invalid == nil)
    }
    print("PASS: four public astronomy topics, Hong Kong midnight, missing lunar events, duration, safe local captions, data limits, cancellation, no private parameters")
    exit(0)
}
DispatchQueue.main.asyncAfter(deadline:.now()+20) { fatalError("Knowledge fixture did not finish") }
dispatchMain()

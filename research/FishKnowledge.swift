import Foundation

/// Only the caller can enable this activity. The outbound query contains a public
/// month on the Hong Kong calendar and one of two Observatory dataset IDs.
/// No raw web content, local settings, position, or chat passes through this type.
enum FishKnowledge {
    static let provider = "香港天文台"
    static let attribution = "香港特别行政区政府香港天文台 · DATA.GOV.HK · 香港时间"
    static let topics = Topic.allCases.map(\.rawValue)

    struct Fact {
        let title: String
        let text: String
        let source: URL
        var line = ""
    }

    private enum Topic: String, CaseIterable {
        case sunrise = "日出与日落", daytime = "白昼长度", transit = "太阳过中天", moon = "月出与月落"
        var source: URL {
            let id = self == .moon ? "moonrise-moontransit-moonset" : "sunrise-suntransit-sunset"
            return URL(string:"https://data.gov.hk/sc-data/dataset/hk-hko-rss-times-of-" + id)!
        }
    }

    enum Failure: Error { case invalidTopic, invalidData, unavailable, cancelled }

    static func fetch(topic: String, completion: @escaping (Result<Fact,Error>) -> Void) -> URLSessionDataTask {
        start(topic:topic, now:Date(), configuration:.ephemeral, completion:completion)
    }

    // Injected clock and protocol are used by offline tests.
    static func start(topic: String, now: Date, configuration: URLSessionConfiguration,
                      completion: @escaping (Result<Fact,Error>) -> Void) -> URLSessionDataTask {
        let query = Query(name:topic,now:now)
        let reader = Reader(query:query,completion:completion)
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 7
        configuration.timeoutIntervalForResource = 10
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = [
            "Accept":"application/json", "Accept-Language":"zh-Hans", "User-Agent":"DafeiyuResearch/0.14"
        ]
        let session = URLSession(configuration:configuration,delegate:reader,delegateQueue:nil)
        let task = session.dataTask(with:query?.url ?? Query.endpoint)
        if query == nil { task.cancel() } else { task.resume() }
        session.finishTasksAndInvalidate()
        return task
    }

    private struct Query {
        static let endpoint = URL(string:"https://data.weather.gov.hk/weatherAPI/opendata/opendata.php")!
        let topic: Topic
        let url: URL
        let day: String
        let dateLabel: String

        init?(name: String, now: Date) {
            guard let topic = Topic(rawValue:name) else { return nil }
            self.topic = topic
            var calendar = Calendar(identifier:.gregorian)
            calendar.timeZone = TimeZone(identifier:"Asia/Hong_Kong")!
            let year = calendar.component(.year,from:now)
            let month = calendar.component(.month,from:now)
            let date = calendar.component(.day,from:now)
            day = String(format:"%04d-%02d-%02d",year,month,date)
            dateLabel = "\(year) 年 \(month) 月 \(date) 日"
            var components = URLComponents(url:Self.endpoint,resolvingAgainstBaseURL:false)!
            components.queryItems = [
                .init(name:"dataType",value:topic == .moon ? "MRS" : "SRS"),
                .init(name:"rformat",value:"json"),
                .init(name:"year",value:String(year)),
                .init(name:"month",value:String(month))
            ]
            url = components.url!
        }

        private struct Table: Decodable {
            let fields: [String]
            let data: [[String]]
        }

        // Parse exactly two ASCII digits per field. Never echo an API string.
        private static func minutes(_ value: String) -> Int? {
            let bytes = Array(value.utf8)
            guard bytes.count == 5, bytes[2] == 58,
                  [0,1,3,4].allSatisfy({ (48...57).contains(bytes[$0]) }) else { return nil }
            let hour = Int(bytes[0]-48)*10 + Int(bytes[1]-48)
            let minute = Int(bytes[3]-48)*10 + Int(bytes[4]-48)
            return hour < 24 && minute < 60 ? hour*60 + minute : nil
        }

        func parse(_ data: Data) throws -> Fact {
            guard let table = try? JSONDecoder().decode(Table.self,from:data),
                  table.fields == ["YYYY-MM-DD","RISE","TRAN.","SET"], table.data.count <= 31 else {
                throw Failure.invalidData
            }
            let rows = table.data.filter { $0.first == day }
            guard rows.count == 1, let row = rows.first, row.count == 4,
                  row.dropFirst().allSatisfy({ (topic == .moon && $0.isEmpty) || Self.minutes($0) != nil }) else {
                throw Failure.invalidData
            }
            let rise = Self.minutes(row[1]), transit = Self.minutes(row[2]), set = Self.minutes(row[3])
            func clock(_ minutes: Int) -> String { String(format:"%02d:%02d",minutes/60,minutes%60) }
            func fact(_ text: String, _ line: String) -> Fact {
                Fact(title:topic.rawValue,text:dateLabel + "，" + text,source:topic.source,line:line)
            }
            if topic == .moon {
                // Moonset can precede moonrise. On some days one event is absent.
                var events: [(Int,String)] = []
                if let rise { events.append((rise,"月出")) }
                if let set { events.append((set,"月落")) }
                events.sort { $0.0 < $1.0 }
                guard let first = events.first else { throw Failure.invalidData }
                let list = events.map { clock($0.0) + " " + $0.1 }.joined(separator:"，")
                return fact("香港的月亮在 " + list + "。","香港今天 " + clock(first.0) + " " + first.1 + "。")
            }
            guard let rise, let transit, let set, rise < transit, transit < set else { throw Failure.invalidData }
            switch topic {
            case .sunrise:
                return fact("香港日出时间为 \(clock(rise))，日落时间为 \(clock(set))。","香港今天 \(clock(set)) 日落。")
            case .daytime:
                let span = set - rise
                let length = "\(span/60) 小时 \(span%60) 分钟"
                return fact("香港从 \(clock(rise)) 日出到 \(clock(set)) 日落，约有 \(length) 的白昼。","香港今天白昼约 \(length)。")
            case .transit:
                return fact("香港的太阳在 \(clock(transit)) 经过当地子午线，这一刻叫日中天。","香港今天 \(clock(transit)) 日中天。")
            case .moon: throw Failure.invalidData
            }
        }
    }

    // One session per lookup. URLSession delivers the chunks and final callback
    // on one serial delegate queue. Refuse redirects and bound decoded bytes too.
    private final class Reader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let query: Query?
        private let completion: (Result<Fact,Error>) -> Void
        private let limit = 16_384
        private var bytes = Data()
        private var accepted = false

        init(query: Query?, completion: @escaping (Result<Fact,Error>) -> Void) {
            self.query = query
            self.completion = completion
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            accepted = response.url == query?.url && (response as? HTTPURLResponse)?.statusCode == 200
                && response.mimeType == "application/json" && response.expectedContentLength <= limit
            completionHandler(accepted ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard accepted, data.count <= limit - bytes.count else {
                accepted = false
                dataTask.cancel()
                return
            }
            bytes.append(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let result: Result<Fact,Error> = Result {
                guard let query else { throw Failure.invalidTopic }
                if (error as? URLError)?.code == .cancelled { throw Failure.cancelled }
                guard error == nil, accepted else { throw Failure.unavailable }
                return try query.parse(bytes)
            }
            DispatchQueue.main.async { [completion] in completion(result) }
        }
    }
}

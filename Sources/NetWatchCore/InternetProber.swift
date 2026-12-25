import Foundation

final class InternetProber: @unchecked Sendable {
    struct Endpoint: Sendable {
        let name: String
        let url: URL
        let expectedStatus: Int
        let requiredBody: String?
    }

    static let endpoints = [
        Endpoint(name: "Apple", url: URL(string: "https://www.apple.com/library/test/success.html")!,
                 expectedStatus: 200, requiredBody: "<BODY>Success</BODY>"),
        Endpoint(name: "Google", url: URL(string: "https://www.gstatic.com/generate_204")!, expectedStatus: 204, requiredBody: nil),
        Endpoint(name: "Cloudflare", url: URL(string: "https://cp.cloudflare.com/generate_204")!, expectedStatus: 204, requiredBody: nil)
    ]

    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private let redirectBlocker = RedirectBlocker()

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 4
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    func check(pathAvailable: Bool?) async -> ProbeBatch {
        let start = Date()
        if pathAvailable == false {
            return ProbeBatch(startedAt: start, completedAt: Date(), pathAvailable: false,
                              results: Self.endpoints.map { ProbeResult(endpoint: $0.name, latencyMS: nil, error: "No network path") })
        }
        let results = await withTaskGroup(of: ProbeResult.self, returning: [ProbeResult].self) { group in
            for endpoint in Self.endpoints { group.addTask { await self.probe(endpoint) } }
            var results: [ProbeResult] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.endpoint < $1.endpoint }
        }
        return ProbeBatch(startedAt: start, completedAt: Date(), pathAvailable: pathAvailable, results: results)
    }

    func probe(_ endpoint: Endpoint) async -> ProbeResult {
        let start = DispatchTime.now().uptimeNanoseconds
        var request = URLRequest(url: endpoint.url)
        request.httpMethod = "GET"
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("NetWatch/1.0", forHTTPHeaderField: "User-Agent")
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request, delegate: redirectBlocker)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.statusCode == endpoint.expectedStatus else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                return ProbeResult(endpoint: endpoint.name, latencyMS: nil, error: "Unexpected HTTP \(code)")
            }
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 4_096 else {
                    return ProbeResult(endpoint: endpoint.name, latencyMS: nil, error: "Unexpected response size")
                }
                data.append(byte)
            }
            guard Self.validBody(data, endpoint: endpoint) else {
                return ProbeResult(endpoint: endpoint.name, latencyMS: nil, error: "Unexpected response (possible captive portal)")
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            return ProbeResult(endpoint: endpoint.name, latencyMS: elapsed, error: nil)
        } catch {
            return ProbeResult(endpoint: endpoint.name, latencyMS: nil, error: error.localizedDescription)
        }
    }

    static func validBody(_ data: Data, endpoint: Endpoint) -> Bool {
        if let required = endpoint.requiredBody {
            return String(data: data, encoding: .utf8)?.contains(required) == true
        }
        return data.isEmpty
    }
}

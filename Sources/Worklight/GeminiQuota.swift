import Foundation
import WorklightCore

// The Gemini CLI Code Assist quota API is read-only. Use the cached access token
// until it expires; never initiate login, refresh credentials, or invoke the CLI.
final class GeminiQuota: NSObject, URLSessionTaskDelegate {
    private let home: URL
    private let timeout: Double

    init(home: URL, timeout: Double) {
        self.home = home
        self.timeout = timeout
    }

    func probe(now: Double) -> ProbeResult {
        guard let token = geminiAccessToken(home: home, now: now) else { return .unavailable }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let environment = ProcessInfo.processInfo.environment
        var project = environment["GOOGLE_CLOUD_PROJECT"] ?? environment["GOOGLE_CLOUD_PROJECT_ID"]
        if project == nil {
            let result = request("loadCodeAssist", body: ["metadata": ["ideType": "IDE_UNSPECIFIED",
                                  "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"]],
                                 token: token, session: session)
            guard let data = result,
                  let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unavailable }
            project = response["cloudaicompanionProject"] as? String
        }
        guard let project = project, !project.isEmpty,
              let data = request("retrieveUserQuota", body: ["project": project], token: token, session: session),
              let usage = parseGeminiQuota(data, now: now) else { return .unavailable }
        return .snapshot(usage)
    }

    private func request(_ method: String, body: [String: Any], token: String, session: URLSession) -> Data? {
        let endpoint = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:" + method)!
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("GeminiCLI", forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let done = DispatchSemaphore(value: 0)
        let result = Response()
        let task = session.dataTask(with: request) { data, response, error in
            if error == nil, (response as? HTTPURLResponse)?.statusCode == 200 { result.data = data }
            done.signal()
        }
        task.resume()
        guard done.wait(timeout: .now() + timeout) == .success else { task.cancel(); return nil }
        return result.data
    }

    private final class Response {
        var data: Data?
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

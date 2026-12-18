import Foundation
import WorklightCore

final class ProviderStatusPoller: NSObject, URLSessionTaskDelegate {
    private enum FeedKind {
        case statuspage
        case googleCloud
    }

    private struct Feed {
        let providers: [UsageProvider]
        let endpoint: URL
        let pageURL: String
        let kind: FeedKind
    }

    private static let feeds: [Feed] = [
        Feed(providers: [.codex],
             endpoint: URL(string: "https://status.openai.com/api/v2/summary.json")!,
             pageURL: "https://status.openai.com",
             kind: .statuspage),
        Feed(providers: [.claude],
             endpoint: URL(string: "https://status.claude.com/api/v2/summary.json")!,
             pageURL: "https://status.claude.com",
             kind: .statuspage),
        Feed(providers: [.grok],
             endpoint: URL(string: "https://status.x.ai/api/v2/summary.json")!,
             pageURL: "https://status.x.ai",
             kind: .statuspage),
        Feed(providers: [.gemini, .antigravity],
             endpoint: URL(string: "https://status.cloud.google.com/incidents.json")!,
             pageURL: "https://status.cloud.google.com",
             kind: .googleCloud),
    ]

    private let queue = DispatchQueue(label: "Worklight.status.poller", qos: .utility)
    private let fetchQueue = DispatchQueue(label: "Worklight.status.fetch", qos: .utility, attributes: .concurrent)
    private let pollInterval: Double
    private let timeout: Double
    private var timer: DispatchSourceTimer?
    private var enabled = false
    private var polling = false
    private var lastFetchAt: Double?
    private var incidents: [UsageProvider: ProviderIncident] = [:]
    var onUpdate: (([UsageProvider: ProviderIncident]) -> Void)?

    init(pollInterval: Double = 600, timeout: Double = 5.0) {
        self.pollInterval = pollInterval
        self.timeout = timeout
        super.init()
    }

    func setEnabled(_ isEnabled: Bool) {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard self.enabled != isEnabled else { return }
            self.enabled = isEnabled
            if isEnabled {
                self.startTimerIfNeeded()
                self.fetchIfNeeded(force: false)
            } else {
                self.timer?.cancel()
                self.timer = nil
                self.lastFetchAt = nil
                if !self.incidents.isEmpty {
                    self.incidents = [:]
                    self.publish()
                }
            }
        }
    }

    func refreshNow() {
        queue.async { [weak self] in
            self?.fetchIfNeeded(force: true)
        }
    }

    func wake() {
        queue.async { [weak self] in
            guard let self = self, self.enabled else { return }
            self.lastFetchAt = nil
            self.fetchIfNeeded(force: false)
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 5, repeating: .seconds(Int(pollInterval)), leeway: .seconds(60))
        t.setEventHandler { [weak self] in
            self?.fetchIfNeeded(force: false)
        }
        timer = t
        t.resume()
    }

    private func fetchIfNeeded(force: Bool) {
        guard enabled, !polling else { return }
        let now = Date().timeIntervalSince1970
        if !force, let last = lastFetchAt, now - last < pollInterval * 0.5 {
            return
        }
        polling = true
        lastFetchAt = now

        fetchQueue.async { [weak self] in
            guard let self = self else { return }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForRequest = self.timeout
            configuration.timeoutIntervalForResource = self.timeout
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            defer { session.invalidateAndCancel() }

            var results: [UsageProvider: ProviderIncident] = [:]
            let group = DispatchGroup()
            let lock = NSLock()

            for feed in Self.feeds {
                group.enter()
                var request = URLRequest(url: feed.endpoint, timeoutInterval: self.timeout)
                request.httpMethod = "GET"
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue("Worklight", forHTTPHeaderField: "User-Agent")

                session.dataTask(with: request) { data, response, error in
                    defer { group.leave() }
                    guard error == nil,
                          let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let data = data, !data.isEmpty else {
                        return
                    }
                    let incident: ProviderIncident?
                    switch feed.kind {
                    case .statuspage:
                        incident = parseStatuspageSummary(data, fallbackURL: feed.pageURL)
                    case .googleCloud:
                        incident = parseGoogleCloudIncidents(data, fallbackURL: feed.pageURL)
                    }
                    if let incident = incident {
                        lock.lock()
                        for provider in feed.providers {
                            results[provider] = incident
                        }
                        lock.unlock()
                    }
                }.resume()
            }

            _ = group.wait(timeout: .now() + self.timeout + 1.0)

            self.queue.async {
                self.polling = false
                guard self.enabled else { return }
                if self.incidents != results {
                    self.incidents = results
                    self.publish()
                }
            }
        }
    }

    private func publish() {
        let copy = incidents
        DispatchQueue.main.async { self.onUpdate?(copy) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    deinit {
        timer?.cancel()
    }
}

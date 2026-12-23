import AppKit
import WorklightCore

enum AppVersion {
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
}

final class UpdateCheck: NSObject, URLSessionTaskDelegate {
    let version = AppVersion.current
    private var checking = false

    func check() {
        guard !checking else { return }
        checking = true

        let url = URL(string: "https://api.github.com/repos/creekandstream/worklight/releases/latest")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Worklight/\(version)", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        session.dataTask(with: request) { [self] data, response, error in
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            let result = error == nil ? LatestRelease.parse(statusCode: statusCode, data: data, currentVersion: version) : .failure
            DispatchQueue.main.async {
                self.present(result)
                self.checking = false
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func present(_ result: LatestRelease) {
        let alert = NSAlert()
        switch result {
        case .upToDate:
            alert.messageText = "Worklight is up to date"
        case let .updateAvailable(version, url):
            alert.messageText = "Worklight \(version) is available"
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
            return
        case .noReleases:
            alert.messageText = "No Worklight releases have been published yet"
        case .failure:
            alert.messageText = "Couldn’t check for Worklight updates"
            alert.informativeText = "Try again later."
        }
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

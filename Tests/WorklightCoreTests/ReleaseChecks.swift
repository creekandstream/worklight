import Foundation
import WorklightCore
#if SWIFT_PACKAGE
@testable import Worklight
#endif

func checkDoneSoundDefault() throws {
    let suite = "Worklight.DoneSoundDefault.\(UUID())"
    guard let defaults = UserDefaults(suiteName: suite) else {
        throw CheckError.failed("Done sound test setup", #line)
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    _ = Settings(defaults: defaults)
    guard defaults.string(forKey: "doneSound") == "Funk",
          defaults.persistentDomain(forName: suite)?["doneSound"] == nil else {
        throw CheckError.failed("Funk is registered without saving a preference", #line)
    }
    defaults.set("None", forKey: "doneSound")
    _ = Settings(defaults: defaults)
    guard defaults.string(forKey: "doneSound") == "None" else {
        throw CheckError.failed("a saved Done sound takes precedence", #line)
    }
}

func checkLatestRelease() throws {
    let url = URL(string: "https://github.com/creekandstream/worklight/releases/tag/v1.10")!
    func payload(_ tag: String, page: String = url.absoluteString) -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"\#(page)"}"#.utf8)
    }
    let fixtures: [(status: Int?, data: Data?, expected: LatestRelease)] = [
        (200, payload("v1.10"), .updateAvailable(version: "1.10", url: url)),
        (200, payload("1.10"), .updateAvailable(version: "1.10", url: url)),
        (200, payload("v1.9"), .upToDate),
        (200, payload("v1.9.0"), .upToDate),
        (200, payload("v1.8.9"), .upToDate),
        (200, payload("v1.9.1"), .updateAvailable(version: "1.9.1", url: url)),
        (200, payload("v1..10"), .failure),
        (200, payload("v1.10", page: "file:///tmp/release"), .failure),
        (200, Data("{}".utf8), .failure),
        (404, nil, .noReleases),
        (302, nil, .failure),
        (403, nil, .failure),
        (500, nil, .failure),
        (nil, nil, .failure)
    ]
    for (index, fixture) in fixtures.enumerated() {
        let result = LatestRelease.parse(statusCode: fixture.status, data: fixture.data, currentVersion: "1.9")
        guard result == fixture.expected else {
            throw CheckError.failed("latest-release fixture \(index + 1): \(result)", #line)
        }
    }
}

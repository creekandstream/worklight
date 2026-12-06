import Foundation

public enum LatestRelease: Equatable {
    case upToDate
    case updateAvailable(version: String, url: URL)
    case noReleases
    case failure

    public static func parse(statusCode: Int?, data: Data?, currentVersion: String) -> Self {
        if statusCode == 404 { return .noReleases }
        guard statusCode == 200, let data = data,
              let release = try? JSONDecoder().decode(Payload.self, from: data) else { return .failure }

        let version = withoutPrefix(release.tag_name)
        guard let latest = components(version),
              let current = components(withoutPrefix(currentVersion)) else { return .failure }
        guard current.lexicographicallyPrecedes(latest) else { return .upToDate }
        guard let url = URL(string: release.html_url), url.scheme == "https", url.host == "github.com",
              url.user == nil, url.password == nil else { return .failure }
        return .updateAvailable(version: version, url: url)
    }

    private struct Payload: Decodable {
        let tag_name: String
        let html_url: String
    }

    private static func withoutPrefix(_ version: String) -> String {
        version.hasPrefix("v") ? String(version.dropFirst()) : version
    }

    private static func components(_ version: String) -> [Int]? {
        var numbers: [Int] = []
        for part in version.split(separator: ".", omittingEmptySubsequences: false) {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(part) else { return nil }
            numbers.append(number)
        }
        while numbers.last == 0 { numbers.removeLast() }
        return numbers
    }
}

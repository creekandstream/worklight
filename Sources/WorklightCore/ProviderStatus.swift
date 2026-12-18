import Foundation

public enum ProviderIncidentSeverity: String, Equatable, Codable, Comparable {
    case degraded
    case majorOutage
    case criticalOutage

    private var rank: Int {
        switch self {
        case .degraded: return 1
        case .majorOutage: return 2
        case .criticalOutage: return 3
        }
    }

    public static func < (lhs: ProviderIncidentSeverity, rhs: ProviderIncidentSeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    public var badgeLabel: String {
        switch self {
        case .degraded: return "Degraded"
        case .majorOutage: return "Major outage"
        case .criticalOutage: return "Critical outage"
        }
    }

    public var isSevere: Bool {
        self != .degraded
    }
}

public struct ProviderIncident: Equatable, Codable {
    public let severity: ProviderIncidentSeverity
    public let summary: String
    public let statusPageURL: String

    public init(severity: ProviderIncidentSeverity, summary: String, statusPageURL: String) {
        self.severity = severity
        self.summary = summary
        self.statusPageURL = statusPageURL
    }
}

private struct StatuspageSummary: Decodable {
    struct Page: Decodable {
        let name: String?
        let url: String?
    }
    struct Status: Decodable {
        let indicator: String?
        let description: String?
    }
    struct Incident: Decodable {
        let name: String?
        let status: String?
        let impact: String?
        let shortlink: String?
    }
    let page: Page?
    let status: Status?
    let incidents: [Incident]?
}

private func severityFromStatuspage(_ value: String?) -> ProviderIncidentSeverity? {
    switch (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "minor": return .degraded
    case "major": return .majorOutage
    case "critical": return .criticalOutage
    default: return nil
    }
}

private func isResolvedStatus(_ status: String?) -> Bool {
    switch (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "resolved", "postmortem", "completed":
        return true
    default:
        return false
    }
}

private func validHTTPSURL(_ candidate: String?) -> String? {
    guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
          !raw.isEmpty,
          let url = URL(string: raw),
          url.scheme?.lowercased() == "https",
          let host = url.host, !host.isEmpty else {
        return nil
    }
    return url.absoluteString
}

public func parseStatuspageSummary(_ data: Data, fallbackURL: String) -> ProviderIncident? {
    guard let decoded = try? JSONDecoder().decode(StatuspageSummary.self, from: data) else {
        return nil
    }
    guard decoded.status != nil || decoded.incidents != nil else {
        return nil
    }

    let statusSeverity = severityFromStatuspage(decoded.status?.indicator)
    let activeIncidents = (decoded.incidents ?? []).filter { !isResolvedStatus($0.status) }

    var worstSeverity = statusSeverity
    var primaryIncident: StatuspageSummary.Incident?

    for incident in activeIncidents {
        let incSeverity = severityFromStatuspage(incident.impact) ?? .degraded
        if worstSeverity == nil || incSeverity > worstSeverity! {
            worstSeverity = incSeverity
            primaryIncident = incident
        } else if primaryIncident == nil {
            primaryIncident = incident
        }
    }

    guard let severity = worstSeverity else {
        return nil
    }

    let incidentName = primaryIncident?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    let statusDesc = decoded.status?.description?.trimmingCharacters(in: .whitespacesAndNewlines)
    let summary: String
    if let name = incidentName, !name.isEmpty {
        summary = name
    } else if let desc = statusDesc, !desc.isEmpty {
        summary = desc
    } else {
        summary = severity.badgeLabel
    }

    let url = validHTTPSURL(primaryIncident?.shortlink)
        ?? validHTTPSURL(decoded.page?.url)
        ?? fallbackURL

    return ProviderIncident(severity: severity, summary: summary, statusPageURL: url)
}

private struct GoogleCloudIncident: Decodable {
    struct Product: Decodable {
        let title: String?
        let id: String?
    }
    let end: String?
    let external_desc: String?
    let severity: String?
    let status_impact: String?
    let uri: String?
    let affected_products: [Product]?
}

private func isGoogleAIRelated(_ incident: GoogleCloudIncident) -> Bool {
    let keywords = ["gemini", "vertex ai", "generative", "ai studio", "code assist", "cloud ai", "antigravity"]
    let productText = (incident.affected_products ?? [])
        .compactMap { $0.title?.lowercased() }
        .joined(separator: " ")
    let descText = (incident.external_desc ?? "").lowercased()
    let combined = productText + " " + descText
    return keywords.contains { combined.contains($0) }
}

private func severityFromGoogleCloud(_ incident: GoogleCloudIncident) -> ProviderIncidentSeverity? {
    let impact = (incident.status_impact ?? "").uppercased()
    let sev = (incident.severity ?? "").lowercased()
    if impact == "SERVICE_OUTAGE" || sev == "high" {
        return .majorOutage
    }
    if impact == "SERVICE_DISRUPTION" || sev == "medium" || sev == "low" {
        return .degraded
    }
    return nil
}

public func parseGoogleCloudIncidents(_ data: Data, fallbackURL: String) -> ProviderIncident? {
    if let statuspage = parseStatuspageSummary(data, fallbackURL: fallbackURL) {
        return statuspage
    }
    guard let incidents = try? JSONDecoder().decode([GoogleCloudIncident].self, from: data) else {
        return nil
    }

    var worst: (severity: ProviderIncidentSeverity, incident: GoogleCloudIncident)?
    for incident in incidents {
        let ended = !(incident.end?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        guard !ended, isGoogleAIRelated(incident), let severity = severityFromGoogleCloud(incident) else {
            continue
        }
        if worst == nil || severity > worst!.severity {
            worst = (severity, incident)
        }
    }

    guard let match = worst else { return nil }
    let rawDesc = match.incident.external_desc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let summary = rawDesc.isEmpty ? match.severity.badgeLabel : rawDesc
    var url = fallbackURL
    if let uri = match.incident.uri?.trimmingCharacters(in: .whitespacesAndNewlines), !uri.isEmpty {
        if let direct = validHTTPSURL(uri) {
            url = direct
        } else if let base = URL(string: fallbackURL), let resolved = URL(string: uri, relativeTo: base)?.absoluteString {
            url = resolved
        }
    }
    return ProviderIncident(severity: match.severity, summary: summary, statusPageURL: url)
}
